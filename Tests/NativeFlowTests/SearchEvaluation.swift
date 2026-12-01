import AppKit
import CryptoKit
import Foundation
import GRDB
import Security
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

private struct SearchBenchmark: Decodable {
  struct File: Decodable { let path, sha256: String }
  struct Query: Decodable {
    let id, category, query: String
    let targets: [String]
  }
  let sources: [String: File], targets: [String: String], relations: [String: String],
    queries: [Query]
}
private struct SearchScore: Codable {
  let id, category: String
  let targetIDs: [String]
  let candidateIDs, topFive: [String]
  let candidateHit, topFiveHit: Bool
  let milliseconds: Double
  let status: String
  struct LocatedTarget: Codable {
    let rank: Int
    let object, version, locator, sourceSHA: String
    let start, end: Int
  }
  var firstTarget: LocatedTarget? = nil
}
private let frozenFingerprint = "8fa76fe7014a9e91dc93f47e0be903ecdf5e3e07387c2a101182bf145ca6135a"

@Suite struct SearchEvaluation {
  private let fm = FileManager.default
  private var project: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
  }
  private var repo: URL { project.deletingLastPathComponent().deletingLastPathComponent() }
  private var evidence: URL { project.appendingPathComponent("验证/R5本地检索") }
  private func sample() throws -> SearchBenchmark {
    let data = try Data(contentsOf: evidence.appendingPathComponent("冻结查询.json"))
    #expect(atlasHash(data) == frozenFingerprint)
    let doc = try JSONDecoder().decode(SearchBenchmark.self, from: data)
    #expect(doc.queries.count == 30)
    for s in doc.sources.values {
      #expect(atlasHash(try Data(contentsOf: repo.appendingPathComponent(s.path))) == s.sha256)
    }
    return doc
  }

  @MainActor private func populate(_ b: SearchBenchmark, at directory: URL) throws -> (
    AtlasStore, [String: String]
  ) {
    let r1 = repo.appendingPathComponent(b.sources["r1"]!.path).deletingLastPathComponent()
    try fm.copyItem(at: r1, to: directory)
    let store = try AtlasStore(directory: directory)
    let md = repo.appendingPathComponent(b.sources["markdown"]!.path)
    let bytes = try Data(contentsOf: md)
    func importMD(_ url: URL, _ data: Data) throws -> String {
      try store.importMarkdown(
        from: url, original: data,
        blocks: WrittenMarkdown.parse(String(decoding: data, as: UTF8.self)).blocks.map(\.content)
      ).id
    }
    let mdID = try importMD(md, bytes)
    let chat = try ChatArchiveParser.preview(
      file: repo.appendingPathComponent(b.sources["chat"]!.path), namespace: "R5 frozen fixture")
    let selected = Set(chat.conversations.map(\.id))
    let receipt = try store.saveChatImport(chat, selected: selected)
    let messages = try store.chatSources(archiveID: receipt.archiveID, selected: selected)
    let runs = try store.runs().filter { $0.versionID != nil }
    let parent = try #require(runs.first { $0.id == "f4219be2-fb1a-4dbc-8c91-8ce1f7629ea4" })
    let other = try #require(runs.first { $0.turnID != parent.turnID })
    for (key, type) in [("compare", MapRelation.compares), ("requires", MapRelation.depends_on)] {
      try store.relate(parent, other, as: type, reason: b.relations[key]!)
    }
    let edges = try store.atlasMap().edges
    // Each real PRD subsection provides a separate distractor; layout and source ranges are parsed by the native editor.
    let raw = try String(
      contentsOf: repo.appendingPathComponent(b.sources["distractors"]!.path), encoding: .utf8)
    var sections = [(String, [String])]()
    var heading = "产品规格"
    var lines = [String]()
    for line in raw.components(separatedBy: "\n") {
      if line.hasPrefix("#") {
        if !lines.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          sections.append((heading, lines))
        }
        heading = String(line.drop(while: { $0 == "#" || $0 == " " }))
        lines = []
      } else {
        lines.append(line)
      }
    }
    if !lines.isEmpty { sections.append((heading, lines)) }
    for (i, s) in sections.enumerated() {
      let url = directory.appendingPathComponent(
        "规格 " + String(i) + " " + s.0.replacingOccurrences(of: "/", with: "-") + ".md")
      _ = try importMD(url, Data(("# " + s.0 + "\n" + s.1.joined(separator: "\n")).utf8))
    }
    let nativePDF = try #require(try store.pdfs().first { $0.title == "进程恢复实验手册.pdf" })
    var aliases = [
      "md": mdID, "native-answer": "ec0f09a1-90d8-4dbd-a3e4-10811e8ea3f5", "pdf": nativePDF.id,
    ]
    for (key, target) in b.targets where target.hasPrefix("message:") {
      aliases[key] = try #require(messages.first { $0.externalID == String(target.dropFirst(8)) })
        .messageID
    }
    for key in ["compare", "requires"] {
      aliases[key] = try #require(edges.first { $0.explanation == b.relations[key] }).id
    }
    return (store, aliases)
  }

  @MainActor private func score(
    _ queries: [SearchBenchmark.Query], aliases: [String: String],
    index: AtlasSearchIndex, store: AtlasStore
  ) throws -> [SearchScore] {
    var scores = [SearchScore]()
    for q in queries {
      let start = Date()
      let hits = try index.matches(q.query, scope: .init())
      let target = q.targets.compactMap { aliases[$0] }
      let ids = hits.map(\.objectID)
      let top = Array(ids.prefix(5))
      scores.append(
        SearchScore(
          id: q.id, category: q.category, targetIDs: target, candidateIDs: ids, topFive: top,
          candidateHit: !Set(target).isDisjoint(with: ids),
          topFiveHit: !Set(target).isDisjoint(with: top),
          milliseconds: Date().timeIntervalSince(start) * 1000,
          status: hits.contains { $0.reason == "本机语义匹配" } ? "词法与本机语义" : "词法"))
      if let rank = hits.firstIndex(where: { target.contains($0.objectID) }) {
        let hit = hits[rank]
        let source = try store.searchSource(hit, scope: .init())
        let range = try #require(source.range)
        #expect((source.fullText as NSString).substring(with: range) == hit.text)
        scores[scores.count - 1].firstTarget = .init(rank: rank + 1, object: hit.objectID,
          version: hit.versionID, locator: hit.locator, sourceSHA: hit.sourceSHA, start: hit.start, end: hit.end)
      }
    }
    return scores
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R5_HOLDOUT_OUTPUT"] != nil))
  @MainActor func frozenHoldout() throws {
    try evaluateHoldout(file: "留出材料与查询.json",
      digest: "0b354b9e23eb453f602bdbf0fb3636a001372154188e2055688f04a2a7385bf1",
      outputKey: "ATLAS_R5_HOLDOUT_OUTPUT")
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R5_CAMP_OUTPUT"] != nil))
  @MainActor func frozenCampQueries() throws {
    try evaluateHoldout(file: "营地材料与查询.json",
      digest: "e7454c84528ee1c64c7416fc9946d8c2ec0f3d5378609c20b8bfe227ad9537fb",
      outputKey: "ATLAS_R5_CAMP_OUTPUT")
  }

  @MainActor private func evaluateHoldout(file: String, digest: String, outputKey: String) throws {
    struct Dataset: Decodable {
      struct Document: Decodable { let id, title, body: String }
      let documents: [Document]
      let queries: [SearchBenchmark.Query]
    }
    let data = try Data(contentsOf: evidence.appendingPathComponent(file))
    try #require(atlasHash(data) == digest)
    let fixture = try JSONDecoder().decode(Dataset.self, from: data)
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    let directory = temp.appendingPathComponent("Atlas")
    try fm.copyItem(at: evidence.appendingPathComponent("样本 Atlas"), to: directory)
    let store = try AtlasStore(directory: directory)
    var aliases = [String: String]()
    for document in fixture.documents {
      let text = "# " + document.title + "\n\n" + document.body
      let url = temp.appendingPathComponent(document.title + ".md")
      aliases[document.id] = try store.importMarkdown(
        from: url, original: Data(text.utf8), blocks: WrittenMarkdown.parse(text).blocks.map(\.content)
      ).id
    }
    try #require(fixture.queries.allSatisfy { $0.targets.allSatisfy { aliases[$0] != nil } })
    let index = try AtlasSearchIndex(store: store, cacheDirectory: temp.appendingPathComponent("cache"))
    _ = try index.matches("预热", scope: .init())
    let scores = try score(fixture.queries, aliases: aliases, index: index, store: store)
    #expect(scores.allSatisfy { $0.topFiveHit && $0.firstTarget != nil })
    if let offset = scores.firstIndex(where: { $0.status == "词法与本机语义" }) {
      let query = fixture.queries[offset].query
      let full = try index.matches(query)
      #expect(try index.matches(query, limit: 3).map(\.id) == Array(full.prefix(3)).map(\.id))
      let blocked = try #require(scores[offset].firstTarget?.object)
      try store.excludeSearchObject(blocked)
      #expect(try index.matches(query).allSatisfy { $0.objectID != blocked })
    }
    let output = try #require(ProcessInfo.processInfo.environment[outputKey])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(scores).write(to: URL(fileURLWithPath: output), options: .atomic)
  }

  @Test @MainActor func frozenLexicalAndPrivacy() async throws {
    let benchmark = try sample()
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    let directory = temp.appendingPathComponent("样本 Atlas")
    let existing = ProcessInfo.processInfo.environment["ATLAS_R5_REMEASURE"] == "1"
    let store: AtlasStore
    let aliases: [String: String]
    if existing {
      try fm.copyItem(at: evidence.appendingPathComponent("样本 Atlas"), to: directory)
      store = try AtlasStore(directory: directory)
      aliases = try JSONDecoder().decode(
        [String: String].self, from: Data(contentsOf: evidence.appendingPathComponent("目标映射.json")))
    } else {
      (store, aliases) = try populate(benchmark, at: directory)
    }
    let index = try AtlasSearchIndex(
      store: store, cacheDirectory: temp.appendingPathComponent("cache"))
    let full = AtlasSearchScope()
    _ = try index.matches("预热", scope: full)
    let scores = try score(benchmark.queries, aliases: aliases, index: index, store: store)
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    if ProcessInfo.processInfo.environment["ATLAS_R5_CAPTURE"] == "1" {
      let out = evidence.appendingPathComponent("样本 Atlas")
      guard !fm.fileExists(atPath: out.path) else {
        throw AtlasStoreError.invalid("同名评测样本已存在，避免覆盖。")
      }
      try fm.copyItem(at: directory, to: out)
      try e.encode(scores).write(to: evidence.appendingPathComponent("词法结果.json"), options: .atomic)
      try e.encode(aliases).write(
        to: evidence.appendingPathComponent("目标映射.json"), options: .atomic)
    }
    if existing {
      let output = ProcessInfo.processInfo.environment["ATLAS_R5_SCORE_OUTPUT"].map {
        URL(fileURLWithPath: $0)
      } ?? evidence.appendingPathComponent("词法结果.json")
      try e.encode(scores).write(to: output, options: .atomic)
    }
    // The same archive backs several messages. A warm index must follow file availability across queries.
    var archiveOnly = AtlasSearchScope()
    archiveOnly.kinds = [.message]
    let archiveHit = try #require(try index.matches("账户", scope: archiveOnly).first)
    let expanded = ["账户、项目和本地文件", "ViewModel"]
    let exact = try index.matches(queries: expanded, scope: archiveOnly, limit: 1)
    let supplemented = try index.matches(queries: expanded, scope: archiveOnly, limit: 7)
    #expect(exact.map(\.id) == [archiveHit.id])
    #expect(supplemented.first?.id == archiveHit.id)
    #expect(supplemented.dropFirst().contains { $0.text.contains("ViewModel") })
    let hash = try await store.database.read { db in
      try #require(try store.searchEntities(db, scope: archiveOnly, version: archiveHit.versionID).first?.asset)
    }
    let asset = directory.appendingPathComponent("assets/\(hash.prefix(2))/\(hash)")
    let held = temp.appendingPathComponent("暂存归档")
    try fm.moveItem(at: asset, to: held)
    #expect(try index.matches("账户", scope: archiveOnly).allSatisfy { $0.id != archiveHit.id })
    #expect(throws: AtlasStoreError.self) { try store.searchSource(archiveHit, scope: archiveOnly) }
    try fm.moveItem(at: held, to: asset)
    #expect(try index.matches("账户", scope: archiveOnly).contains { $0.id == archiveHit.id })
    let hit = try #require(try index.matches("getStateFlow").first { $0.objectID == aliases["md"] })
    let original = try store.searchSource(hit, scope: full)
    #expect(original.range != nil && original.fullText.contains("getStateFlow"))
    let ref = try store.searchReference(hit, scope: full)
    #expect(try store.searchSource(referenceID: ref)?.hit.text == hit.text)
    var relationsOnly = AtlasSearchScope()
    relationsOnly.kinds = [.relation]
    let edge = try #require(try index.matches("比较", scope: relationsOnly).first { $0.objectID == aliases["compare"] })
    let relationRef = try store.searchRelationReference(edge, scope: relationsOnly)
    let frozen = try #require(try store.canvasRelationSource(reference: relationRef))
    #expect(frozen.id == edge.versionID && frozen.kind == .compares)
    let limited = AtlasSearchScope(permittedObjects: [edge.objectID])
    #expect(throws: AtlasStoreError.self) { try store.searchRelationReference(edge, scope: limited) }
    let textOnly = try store.searchReference(edge, scope: limited)
    #expect(try store.canvasRelationSource(reference: textOnly) == nil)
    #expect(try store.searchSource(referenceID: textOnly, scope: limited)?.hit.text == edge.text)
    let restricted = AtlasSearchScope(permittedObjects: [aliases["account"]!])
    #expect(
      try index.matches("getStateFlow", scope: restricted).allSatisfy {
        $0.objectID == aliases["account"]
      })
    #expect(throws: AtlasStoreError.self) { try store.searchSource(hit, scope: restricted) }
    let before = try index.matches("getStateFlow").map(\.id)
    #expect(try index.rebuild() > 0)
    #expect(try index.matches("getStateFlow").map(\.id) == before)
    let corrupted = temp.appendingPathComponent("damaged")
    try fm.createDirectory(at: corrupted, withIntermediateDirectories: true)
    try Data("damaged disposable index".utf8).write(
      to: corrupted.appendingPathComponent("index.sqlite"))
    let repaired = try AtlasSearchIndex(store: store, cacheDirectory: corrupted)
    #expect(try repaired.matches("getStateFlow").map(\.id) == before)
    let local = try index.matches("getStateFlow", scope: full)
    var count = 0
    let denied = try await index.refine(
      "getStateFlow", scope: full, local: local, maySendSnippets: { false }
    ) { _, _ in
      count += 1
      return "[[\"输入\"]]"
    }
    #expect(!denied.ranked && count == 1)
    let fabricated = try await index.refine(
      "getStateFlow", scope: full, local: local, maySendSnippets: { true }
    ) { _, budget in
      budget == 512 ? "[[\"输入\"]]" : "[{\"id\":\"made-up\",\"reason\":\"fiction\"}]"
    }
    #expect(!fabricated.ranked && fabricated.status.contains("无法识别"))
    try store.excludeSearchObject(hit.objectID)
    #expect(try index.matches("getStateFlow").allSatisfy { $0.objectID != hit.objectID })
    #expect(throws: AtlasStoreError.self) { try store.searchSource(referenceID: ref) }
    let degraded = try await index.refine(
      "getStateFlow", scope: full, local: local, maySendSnippets: { false }
    ) { _, _ in throw URLError(.notConnectedToInternet) }
    #expect(
      !degraded.results.contains(where: { $0.objectID == hit.objectID })
        && degraded.status.contains("本地"))
  }

  @Test func originalSearchOffsetsSurviveWindowsLineEndingsAndEmoji() throws {
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: folder) }
    let project = folder.appendingPathComponent("Atlas")
    let quote = "原句在这里"
    let body = "第一行\r\n第二行 👩‍💻\r\n" + quote + "。"
    let reference: String
    do {
      let store = try AtlasStore(directory: project)
      let run = try store.start(question: "怎样定位历史回答？")
      _ = try store.append(body, to: run.id)
      _ = try store.finish(run.id, status: .completed)
      let index = try AtlasSearchIndex(store: store, cacheDirectory: folder.appendingPathComponent("cache"))
      let hit = try #require(try index.matches(quote).first)
      let read = try store.searchSource(hit, scope: .init())
      let match = try #require(read.matchRange)
      #expect((read.fullText as NSString).substring(with: match) == quote)
      #expect(read.fullText == body)
      reference = try store.searchReference(hit, scope: .init())

      let longQuote = String(repeating: "需要完整保留的匹配段落", count: 25)
      let second = try store.start(question: "长引文如何恢复？")
      _ = try store.append(String(repeating: "前文。", count: 40) + longQuote + "。", to: second.id)
      _ = try store.finish(second.id, status: .completed)
      let longHit = try #require(try index.matches(longQuote).first)
      #expect(longHit.text.contains(longQuote))
      let longSource = try store.searchSource(longHit, scope: .init())
      let range = try #require(longSource.matchRange)
      #expect((longSource.fullText as NSString).substring(with: range) == longQuote)
    }
    let opened = try AtlasStore(directory: project)
    let historical = try #require(try opened.searchSource(referenceID: reference))
    let exact = try #require(historical.range)
    #expect((historical.fullText as NSString).substring(with: exact) == body)
    let originalMatch = try #require(historical.matchRange)
    #expect((historical.fullText as NSString).substring(with: originalMatch) == quote)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R5_LIVE"] == "1"))
  func frozenRealModel() async throws {
    let benchmark = try sample()
    let env = ProcessInfo.processInfo.environment
    let profile: ProviderProfile
    let key: String?
    if let model = env["ATLAS_R5_CODEX_MODEL"] {
      profile = try ProviderProfile(codexModel: model)
      key = nil
    } else {
      profile = try ProviderProfile(address: "https://api.deepseek.com", model: "deepseek-flash")
      // Test binaries are independently signed. Refuse an interactive login-keychain ACL prompt.
      var prior = DarwinBoolean(true)
      _ = SecKeychainGetUserInteractionAllowed(&prior)
      SecKeychainSetUserInteractionAllowed(false)
      defer { SecKeychainSetUserInteractionAllowed(prior.boolValue) }
      var item: CFTypeRef?
      let status = SecItemCopyMatching(
        [
          kSecClass: kSecClassGenericPassword, kSecAttrService: "LivingAtlas.ModelCredential",
          kSecAttrAccount: profile.endpoint.absoluteString, kSecReturnData: true,
          kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
        ] as CFDictionary, &item)
      guard status == errSecSuccess, let keyData = item as? Data else {
        throw AtlasStoreError.invalid("无法无交互获取专属服务凭据，OSStatus \(status)。")
      }
      key = String(decoding: keyData, as: UTF8.self)
    }
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    let sample = temp.appendingPathComponent("Atlas")
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    try fm.copyItem(at: evidence.appendingPathComponent("样本 Atlas"), to: sample)
    let store = try AtlasStore(directory: sample)
    let aliases = try JSONDecoder().decode(
      [String: String].self, from: Data(contentsOf: evidence.appendingPathComponent("目标映射.json")))
    let index = try AtlasSearchIndex(store: store, cacheDirectory: temp.appendingPathComponent("index"))
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    let out = env["ATLAS_R5_SCORE_OUTPUT"].map { URL(fileURLWithPath: $0) }
      ?? evidence.appendingPathComponent(profile.isCodexCLI ? "Codex模型重排结果.json" : "模型重排结果.json")
    var scores = (try? JSONDecoder().decode([SearchScore].self, from: Data(contentsOf: out))) ?? []
    for q in benchmark.queries where !scores.contains(where: { $0.id == q.id }) {
      let start = Date()
      let targets = q.targets.compactMap { aliases[$0] }
      let local = try index.matches(q.query)
      let result = try await index.refine(
        q.query, scope: .init(), local: local, maySendSnippets: { true }
      ) { prompt, budget in
        let packet = try profile.prepare(question: prompt, materials: [], maxOutputTokens: budget)
        var text = ""
        try await profile.stream(prepared: packet, key: key) { text += $0 }
        return text
      }
      let ids = result.candidates.map(\.objectID)
      let top = Array(result.results.prefix(5).map(\.objectID))
      scores.append(
        SearchScore(
          id: q.id, category: q.category, targetIDs: targets, candidateIDs: ids, topFive: top,
          candidateHit: !Set(targets).isDisjoint(with: ids),
          topFiveHit: !Set(targets).isDisjoint(with: top),
          milliseconds: Date().timeIntervalSince(start) * 1000, status: result.status))
      if let rank = result.results.firstIndex(where: { targets.contains($0.objectID) }) {
        let hit = result.results[rank]
        let source = try store.searchSource(hit, scope: .init())
        let range = try #require(source.range)
        #expect((source.fullText as NSString).substring(with: range) == hit.text)
        scores[scores.count - 1].firstTarget = .init(rank: rank + 1, object: hit.objectID,
          version: hit.versionID, locator: hit.locator, sourceSHA: hit.sourceSHA, start: hit.start, end: hit.end)
      }
      try e.encode(scores).write(to: out, options: .atomic)
      if result.status.contains("HTTP 401") || result.status.contains("HTTP 402")
        || result.status.contains("HTTP 429")
      {
        break
      }
    }
  }
}

extension SearchEvaluation {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R5_WINDOW"] == "1"))
  @MainActor func nativeSearchWindow() async throws {
    let ui = Session(
      defaults: try #require(UserDefaults(suiteName: "r5.window." + UUID().uuidString)))
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.copyItem(at: evidence.appendingPathComponent("样本 Atlas"), to: temp)
    defer { try? fm.removeItem(at: temp) }
    let store = try AtlasStore(directory: temp)
    defer { try? AtlasSearchIndex.removeCache(for: temp, workspaceID: store.workspaceID) }
    let profile = try ProviderProfile(address: "https://api.deepseek.com", model: "deepseek-flash")
    let window = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 900, height: 590), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.title = "Living Atlas"
    var capturedReference: String?
    let content = NSHostingView(
      rootView: AtlasSearchPanel(
        store: store, profile: profile, onOpen: { _ in }, onAsk: { capturedReference = $0 }
      )
      .environmentObject(ui).preferredColorScheme(.light))
    window.contentView = content
    window.makeKeyAndOrderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    func all(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(all) }
    try await Task.sleep(nanoseconds: 400_000_000)
    let field = try #require(
      all(content).compactMap { $0 as? NSTextField }.first(where: { $0.isEditable }))
    window.makeFirstResponder(field)
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.insertText("getStateFlow", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await Task.sleep(nanoseconds: 900_000_000)
    #expect(field.stringValue == "getStateFlow")
    let list = try #require(all(content).compactMap { $0 as? NSTableView }.first)
    #expect(list.numberOfRows > 0 && list.selectedRow >= 0)
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = [
      "-x", "-o", "-l" + String(window.windowNumber),
      evidence.appendingPathComponent("原生检索窗口.png").path,
    ]
    try capture.run()
    capture.waitUntilExit()
    #expect(capture.terminationStatus == 0)
    var seen = Set<ObjectIdentifier>()
    func pressAsk(_ item: AnyObject) -> Bool {
      guard seen.insert(ObjectIdentifier(item)).inserted,
        let accessible = item as? NSAccessibilityProtocol
      else { return false }
      if accessible.accessibilityLabel() == "引用此段追问" || accessible.accessibilityTitle() == "引用此段追问"
        || accessible.accessibilityIdentifier() == "atlas.search.ask"
      {
        return accessible.accessibilityPerformPress()
      }
      return (accessible.accessibilityChildren() ?? []).contains { pressAsk($0 as AnyObject) }
    }
    if !pressAsk(window), !all(content).contains(where: { pressAsk($0) }) {
      let event = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "\r",
          charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
      _ = window.performKeyEquivalent(with: event)
    }
    try await Task.sleep(nanoseconds: 100_000_000)
    let reference = try #require(capturedReference)
    #expect(
      try store.searchSource(referenceID: reference)?.hit.text.contains("getStateFlow") == true)
  }
}

extension SearchEvaluation {
  /// Time the same frozen questions on both their source corpus and an existing scale fixture.
  /// All runs use a new project copy and an index outside the source directory.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_SEARCH_LATENCY_REVIEW"] != nil))
  @MainActor func repeatedLocalSearchLatency() throws {
    let env = ProcessInfo.processInfo.environment
    let benchmark = try sample()
    let input = env["ATLAS_SEARCH_LATENCY_SAMPLE"].map { URL(fileURLWithPath: $0) }
      ?? evidence.appendingPathComponent("样本 Atlas")
    let source = input.standardizedFileURL.resolvingSymlinksInPath()
    let root = URL(fileURLWithPath: try #require(env["ATLAS_SEARCH_LATENCY_REVIEW"]))
      .standardizedFileURL.resolvingSymlinksInPath()
    try #require(!root.path.hasPrefix(source.path + "/"))
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    let directory = root.appendingPathComponent("Atlas")
    try fm.copyItem(at: source, to: directory)
    let store = try AtlasStore(directory: directory)
    let index = try AtlasSearchIndex(store: store, cacheDirectory: root.appendingPathComponent("索引"))
    let chunks = try index.rebuild()
    let extras = [("单字", "复"), ("双字", "恢复"), ("代码", "SavedStateHandle")]
    let cases = benchmark.queries.map { ($0.id, $0.query) } + extras
    var times = [String: [Double]]()
    var original = [String: [AtlasSearchHit]]()
    for round in 0..<20 {
      for offset in cases.indices {
        let (id, query) = cases[(offset + round) % cases.count]
        let start = ProcessInfo.processInfo.systemUptime
        let found = try index.matches(query, limit: 20)
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        times[id, default: []].append(elapsed)
        if round == 0 { original[id] = found }
        try #require(found.count <= 20 && found == original[id])
        try #require(found.allSatisfy { $0.workspaceID == store.workspaceID })
      }
    }
    var rows = [[String: Any]]()
    for (id, query) in cases {
      let found = try #require(original[id])
      let allowed = Set(found.prefix(2).map(\.objectID))
      let scoped = try index.matches(query, scope: .init(permittedObjects: allowed), limit: 20)
      try #require(Set(scoped.map(\.objectID)) == allowed)
      try #require(try index.matches(query, scope: .init(permittedObjects: []), limit: 20).isEmpty)
      if extras.contains(where: { $0.0 == id }) {
        let first = try #require(found.first)
        let resolved = try store.searchSource(first, scope: .init(permittedObjects: allowed))
        let range = try #require(resolved.matchRange.flatMap { Range($0, in: resolved.fullText) })
        try #require(String(resolved.fullText[range]).caseInsensitiveCompare(query) == .orderedSame)
      }
      let raw = try #require(times[id]), sorted = raw.sorted()
      rows.append(["id": id, "query": query, "raw_ms": raw, "p50_ms": sorted[9], "p95_ms": sorted[18],
                   "max_ms": sorted[19], "result_ids": found.map(\.id), "scoped_ids": scoped.map(\.objectID)])
    }
    let report: [String: Any] = ["workspace_id": store.workspaceID, "indexed_chunks": chunks,
      "query_sha256": frozenFingerprint, "result_limit": 20, "rounds": 20, "rows": rows,
      "system": ProcessInfo.processInfo.operatingSystemVersionString]
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      .write(to: root.appendingPathComponent("查询耗时.json"), options: .atomic)
  }
}

extension SearchEvaluation {
  @Test @MainActor func paraphrasesReturnVisibleOriginalTextAndRespectScope() throws {
    let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    func note(_ title: String, _ body: String) throws -> String {
      try store.importMarkdown(from: directory.appendingPathComponent(title + ".md"),
        original: Data(body.utf8), blocks: WrittenMarkdown.parse(body).blocks.map(\.content)).id
    }
    let display = try note("展厅设备", "支架旋转后再校准投影。")
    let owners = try note("借阅设置", "账户之间需要隔离。")
    let index = try AtlasSearchIndex(store: store, cacheDirectory: directory.appendingPathComponent("索引"))
    for (query, target, highlight) in [
      ("显示器横过来以后怎样校准", display, "旋转"),
      ("多个用户的资料混用怎么办", owners, "隔离"),
    ] {
      let hit = try #require(index.matches(query).first { $0.objectID == target })
      let source = try store.searchSource(hit, scope: .init())
      let range = try #require(source.matchRange.flatMap { Range($0, in: source.fullText) })
      #expect(source.fullText[range] == highlight)
      #expect(hit.reason == "相关词项匹配")
    }
    let loan = try note("借阅凭据", "每个账户都会保存一份借阅记录。")
    let catalog = try note("全馆查询历史", "这个月的馆藏检索历史已经归档。")
    let collection = AtlasSearchScope(permittedObjects: [loan, catalog, owners])
    let combined = try index.matches("哪些帐号有查询历史", scope: collection)
    #expect(combined.first?.objectID == loan)
    #expect(combined.contains { $0.objectID == catalog })
    let limited = AtlasSearchScope(permittedObjects: [owners])
    #expect(try index.matches("显示器横过来以后怎样校准", scope: limited).allSatisfy { $0.objectID == owners })
    let literal = try note("复核记录", "显示器横过来以后怎样校准")
    #expect(try index.matches("显示器横过来以后怎样校准").first?.objectID == literal)
    #expect(AtlasSearchText.conceptGroups("手机转账方向填写有误").isEmpty)
    #expect(AtlasSearchText.conceptGroups("我和别人一起整理字符串常量").isEmpty)
  }

  @Test @MainActor func oneLongDocumentDoesNotDisplaceOtherMatchingSources() throws {
    let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    func importDocument(_ name: String, paragraphs: [String]) throws -> String {
      let text = paragraphs.joined(separator: "\n\n")
      let blocks = try WrittenMarkdown.parse(text).blocks.map(\.content)
      return try store.importMarkdown(from: directory.appendingPathComponent(name),
                                      original: Data(text.utf8), blocks: blocks).id
    }
    let long = try importDocument("手册.md", paragraphs: Array(repeating: "starlit", count: 700))
    let short = try (1...22).map { n in
      try importDocument("阅读笔记 \(n).md", paragraphs: ["这份材料第 \(n) 段也提到了 starlit 这个词，需要独立找回。"])
    }
    let index = try AtlasSearchIndex(store: store, cacheDirectory: directory.appendingPathComponent("索引"))
    for query in ["starlit", "starlit otherterm"] {
      let found = try index.matches(query, limit: 20)
      #expect(found.count == 20)
      #expect(Set(found.map(\.objectID)).count == 20)
      #expect(found.first?.objectID == long)
      let recovered = try #require(found.first { short.contains($0.objectID) })
      let source = try store.searchSource(recovered, scope: .init())
      let match = try #require(source.matchRange.flatMap { Range($0, in: source.fullText) })
      #expect(source.fullText[match] == "starlit")
      let allowed: Set<String> = [long, short[0], short[1]]
      let scoped = try index.matches(query, scope: .init(permittedObjects: allowed), limit: 20)
      #expect(Set(scoped.map(\.objectID)) == allowed)
    }
  }
}
