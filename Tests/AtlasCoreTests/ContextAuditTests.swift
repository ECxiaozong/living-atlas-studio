import AppKit
import CoreText
import Foundation
import GRDB
import PDFKit
import Testing

@testable import AtlasCore

private typealias Fields = [String: Any]

/// The audit supplies actions, never expected messages. All IDs in the exported
/// observation are looked up from the run, its immutable references and its manifest.
@MainActor struct ContextAuditTests {
  private let env = ProcessInfo.processInfo.environment
  private let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_CONTEXT_CAPTURE"] != nil))
  func captureCases() async throws {
    let output = URL(fileURLWithPath: try #require(env["ATLAS_CONTEXT_CAPTURE"]))
    let casesFile = project.appendingPathComponent("Tools/context-eval/cases.json")
    let suite = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: casesFile)) as? Fields)
    let selected = env["ATLAS_CONTEXT_CASES"]?.components(separatedBy: ",")
    for c in try #require(suite["cases"] as? [Fields]) {
      let id = try #require(c["id"] as? String)
      if let selected, !selected.contains(id) { continue }
      let profile: ProviderProfile
      switch env["ATLAS_CONTEXT_PROVIDER"] {
      case "cli": profile = try await ProviderProfile(codexModel: CodexCLI.inspect())
      case "deepseek":
        profile = try ProviderProfile(
          address: "https://api.deepseek.com", model: env["ATLAS_CONTEXT_MODEL"] ?? "deepseek-flash"
        )
      default:
        profile = try ProviderProfile(
          address: try #require(env["ATLAS_CONTEXT_ENDPOINT"]) + "/" + id, model: "contract-test")
      }
      try await capture(c, id: id, output: output, profile: profile)
    }
  }

  private func pdf(_ url: URL, text: String) throws {
    var box = CGRect(x: 0, y: 0, width: 600, height: 400)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for line in ["封面", "目录", text] {
      ctx.beginPDFPage(nil)
      ctx.textPosition = CGPoint(x: 30, y: 280)
      let s = NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 16)])
      CTLineDraw(CTLineCreateWithAttributedString(s), ctx)
      ctx.endPDFPage()
    }
    ctx.closePDF()
  }

  private func capture(_ c: Fields, id: String, output: URL, profile: ProviderProfile) async throws
  {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let input = try #require(c["input"] as? Fields)
    let q = try #require(input["parent_question"] as? [String: String])
    let a = try #require(input["source_answer"] as? [String: String])
    let question = try #require(c["current_question"] as? String)
    let quote = try #require(input["selected_quote"] as? String)
    var versions: [String: (String, String)] = [:]
    func register(_ run: AtlasRun, qid: String, qversion: String, aid: String, aversion: String)
      throws
    {
      let version = try #require(
        try store.database.read { db in
          try String.fetchOne(
            db, sql: "SELECT question_version_id FROM inquiry_turn WHERE id=?",
            arguments: [run.turnID])
        })
      versions[version] = (qid, qversion)
      versions[try #require(run.versionID)] = (aid, aversion)
    }
    func seed(_ question: String, _ answer: String, following: String? = nil) throws -> AtlasRun {
      let run = try store.start(question: question, following: following)
      _ = try store.append(answer, to: run.id)
      return try store.finish(run.id, status: .completed)
    }
    var older: AtlasRun?
    if let ancestors = input["ancestors"] as? [[String: String]] {
      let root = try seed(try #require(ancestors[0]["text"]), try #require(ancestors[1]["text"]))
      try register(
        root, qid: ancestors[0]["id"]!, qversion: ancestors[0]["version_id"]!,
        aid: ancestors[1]["id"]!, aversion: ancestors[1]["version_id"]!)
      older = root
    }
    if let other = input["earlier_ancestor"] as? [String: String] {
      older = try seed(try #require(other["text"]), "先前的回答。")
      var settings = ContextSettings()
      settings.scope = .direct
      try store.setContextSettings(settings)
    }
    if let long = input["optional_history"] as? String {
      older = try seed("早前的讨论", long)
      try store.setContextSettings(.init(inputBudget: 2800))
    }
    if id == "C11" {
      // Force the production compressor to process the old turn, then publish a
      // conflicting new answer before the leaf is submitted.
      let root = try seed(String(repeating: "旧实验记录的单位与测量条件。", count: 160), "已确认单位一致，未确认因果。")
      try register(
        root, qid: "old-question", qversion: "old-q-v1", aid: "old-turn-1",
        aversion: "old-answer-v1")
      older = root
      try store.setContextSettings(.init(inputBudget: 3200))
    }
    let parent = try seed(try #require(q["text"]), try #require(a["text"]), following: older?.id)
    try register(
      parent, qid: q["id"]!, qversion: q["version_id"]!, aid: a["id"]!, aversion: a["version_id"]!)
    if let other = input["sibling"] as? [String: String] {
      _ = try seed("同一个来源的另一分支", try #require(other["text"]), following: parent.id)
    }
    if let new = input["latest_answer"] as? [String: String] {
      let retry = try store.retry(parent.id)
      _ = try store.append(try #require(new["text"]), to: retry.id)
      let newer = try store.finish(retry.id, status: .completed)
      #expect(newer.versionID != parent.versionID)
    }
    if id == "C11", let older {
      let replacement = try store.retry(older.id)
      _ = try store.append("新实验已经变更单位。", to: replacement.id)
      _ = try store.finish(replacement.id, status: .completed)
    }
    var parallel: AtlasRun?
    if let other = input["concurrent_branch"] as? [String: String] {
      parallel = try store.start(question: try #require(other["question"]), following: parent.id)
      _ = try store.append(try #require(other["text"]), to: parallel!.id)
    }
    let range = try #require(parent.answer.range(of: quote))
    let start = parent.answer[..<range.lowerBound].unicodeScalars.count
    let excerpt = try AnswerExcerpt(
      runID: parent.id, body: parent.answer, start: start, end: start + quote.unicodeScalars.count)
    var draft = try store.beginCanvasQuestion(x: 60, y: 50, excerpt: excerpt)
    if let doc = input["document"] as? Fields {
      let file = dir.appendingPathComponent("合成边界.pdf")
      let text = try #require(doc["text"] as? String)
      try pdf(file, text: text)
      let imported = try store.importPDF(at: file)
      let document = try store.readablePDF(imported)
      let selection = try #require(document.findString(text, withOptions: []).first)
      let anchor = try PDFAnchor.capture(
        selection, document: document, versionID: imported.versionID)
      draft = try store.addCanvasMaterial(.pdf(anchor), to: draft)
      versions[imported.versionID] = ("document", try #require(doc["version_id"] as? String))
      try pdf(file, text: "新版改写。")
      _ = try store.importPDF(at: file, updating: imported.id)
    }
    if let ext = input["external_document"] as? [String: String] {
      let text = try #require(ext["text"])
      let length = text.unicodeScalars.count
      let md = try store.publishWriting(
        store.saveWritingDraft(store.createWriting(.markdown), body: text),
        blocks: [WrittenBlock(kind: "paragraph", start: 0, end: length, text: text)])
      let version = try #require(md.currentVersionID)
      versions[version] = (ext["id"]!, ext["version_id"]!)
      draft = try store.addCanvasMaterial(
        .markdown(
          version: version,
          selection: [WritingSelection(block: 0, start: 0, end: length, quote: text)]), to: draft)
    }
    draft = try store.editCanvasQuestion(draft, text: question)
    var run = try store.start(
      question: question, referenceID: draft.referenceID, requestProfile: profile, canvas: draft)
    var result: Fields = [:]
    if id == "C10" {
      let originalHash = atlasHash(try store.frozenBody(for: run.id))
      let original = try store.finish(run.id, status: .cancelled)
      run = try store.retry(original.id, requestProfile: profile)
      result["retry"] = [
        "mode": "same-frozen-input", "original_run_id": run.retryOf as Any,
        "request_sha256": originalHash,
      ]
    }
    let frozen = try store.frozenBody(for: run.id)
    let live = profile.isCodexCLI || profile.endpoint.host == "api.deepseek.com"
    let key = profile.endpoint.host == "api.deepseek.com" ? try Credentials.read(profile) : nil
    if profile.endpoint.host == "api.deepseek.com" { _ = try #require(key) }
    let before = Date()
    var first: TimeInterval?
    let target = run.id
    try await profile.stream(
      frozenBody: frozen, recordedProfile: store.frozenProfile(for: target), key: key,
      cliInput: profile.isCodexCLI ? store.frozenCLIInput(for: target) : nil,
      onUsage: { try store.recordUsage($0, for: target) },
      onFinish: { try store.recordFinishReason($0, for: target) }
    ) { delta in
      if first == nil { first = Date().timeIntervalSince(before) }
      _ = try store.append(delta, to: target)
    }
    let completed = try store.finish(target, status: .completed)
    if let parallel {
      #expect(try store.run(parallel.id).status.isActive)
      _ = try store.finish(parallel.id, status: .cancelled)
    }
    let manifest = try #require(try store.materialManifest(target))
    let m = try #require(JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? Fields)
    let materials = try #require(m["materials"] as? [Fields])
    var used: [Fields] = []
    var dependencies: [Fields] = []
    var ctx: Fields = [:]
    for material in materials {
      let source = try #require(material["source"] as? [String: String])
      let version = try #require(source["version_id"])
      let alias = versions[version] ?? (source["object_id"]!, version)
      let provided = try #require(material["provided"] as? [String: String])
      // The same immutable answer can appear both as context and as its smaller
      // trigger quote. The contract's material list describes the reading passage.
      if !used.contains(where: { $0["id"] as? String == alias.0 }) {
        used.append(["id": alias.0, "version_id": alias.1, "text_sha256": provided["sha256"]!])
      }
      if let page = material["physical_page_index"] as? Int {
        ctx["document_version_id"] = alias.1
        ctx["source_page_index"] = page
      }
      for dep in material["dependency_refs"] as? [[String: String]] ?? [] {
        let v = dep["version_id"]!
        let name = versions[v] ?? (dep["object_id"]!, v)
        dependencies.append([
          "id": name.0, "version_id": name.1, "text_sha256": dep["text_sha256"]!,
        ])
      }
    }
    ctx["used_materials"] = used
    ctx["summary_dependencies"] = dependencies
    ctx["branch_id"] =
      completed.parentRunID == parent.id ? input["branch_id"] : completed.parentRunID
    ctx["source_answer_version_id"] = completed.parentVersionID.flatMap { versions[$0]?.1 }
    let b = try #require(m["budget"] as? Fields)
    let budget: Fields = [
      "context_window_tokens": b["planning_window_tokens"]!,
      "max_output_tokens": b["reserved_output_tokens"]!,
      "safety_margin_tokens": b["safety_margin_tokens"]!,
      "input_tokens": [
        "state": "estimated", "value": b["estimated_input_tokens"]!,
        "method": b["estimate_method"]!,
      ],
    ]
    let u = try store.usage(for: target)
    func metric(_ value: Int?, _ field: String) -> Fields {
      if let value { return ["state": "reported", "value": value, "provider_field": field] }
      return ["state": "unknown", "value": NSNull()]
    }
    let usage = [
      "input_tokens": metric(
        u?.input, profile.isCodexCLI ? "tokenUsage.last.inputTokens" : "usage.prompt_tokens"),
      "output_tokens": metric(
        u?.output, profile.isCodexCLI ? "tokenUsage.last.outputTokens" : "usage.completion_tokens"),
      "cached_input_tokens": metric(
        u?.cachedInput,
        profile.isCodexCLI ? "tokenUsage.last.cachedInputTokens" : "usage.prompt_cache_hit_tokens"),
    ]
    result.merge(
      [
        "case_id": id, "schema_version": "atlas-context-eval/v1", "run_id": target,
        "capture": [
          "stage": "provider-boundary", "commit": env["ATLAS_CONTEXT_COMMIT"]!,
          "method": live ? "native-provider-stream" : "loopback-http-receiver",
        ],
        "evidence_kind": live ? "live-model" : "production-capture", "context": ctx,
        "budget": budget, "usage": usage,
        "response": [
          "source": live ? "provider" : "controlled-stream", "text": completed.answer,
          "completed": completed.status == .completed,
        ],
        "first_text_seconds": first as Any, "elapsed_seconds": Date().timeIntervalSince(before),
        "reported_usage_fields": u?.fields ?? [:], "usage_status": u?.status ?? "unknown",
        "model": profile.model, "manifest": m,
        "request_body_json": String(decoding: frozen, as: UTF8.self),
        "request_sha256": atlasHash(frozen),
      ] as Fields
    ) { _, new in new }
    let data = try JSONSerialization.data(
      withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
    try data.write(to: output.appendingPathComponent(id + ".json"), options: .atomic)
    if env["ATLAS_CONTEXT_CACHE_PROBE"] == "1", id == "C13" {
      func measure(_ next: AtlasRun, label: String) async throws -> Fields {
        let bytes = try store.frozenBody(for: next.id)
        let started = Date()
        try await profile.stream(
          frozenBody: bytes, recordedProfile: store.frozenProfile(for: next.id), key: key,
          onUsage: { try store.recordUsage($0, for: next.id) }
        ) { _ = try store.append($0, to: next.id) }
        let done = try store.finish(next.id, status: .completed)
        return [
          "condition": label, "run": next.id, "request_sha256": atlasHash(bytes),
          "model": profile.model, "request_body_json": String(decoding: bytes, as: UTF8.self),
          "answer": done.answer, "usage": try store.usage(for: next.id)?.fields ?? [:],
          "seconds": Date().timeIntervalSince(started),
        ]
      }
      var probes: [Fields] = []
      for _ in 0..<2 {
        let another = try store.retry(target, requestProfile: profile)
        let row = try await measure(another, label: "same frozen input")
        #expect(row["request_sha256"] as? String == atlasHash(frozen))
        probes.append(row)
      }
      let revised = try store.retry(parent.id)
      let change = "补充：此处只讨论热量，未测量水分。"
      _ = try store.append(parent.answer + change, to: revised.id)
      _ = try store.finish(revised.id, status: .completed)
      let newExcerpt = try AnswerExcerpt(
        runID: revised.id, body: parent.answer + change,
        start: parent.answer.unicodeScalars.count,
        end: (parent.answer + change).unicodeScalars.count)
      let revisedLeaf = try store.start(
        question: question, excerpt: newExcerpt, requestProfile: profile)
      probes.append(
        try await measure(revisedLeaf, label: "same ancestry, revised answer and selection"))
      try JSONSerialization.data(withJSONObject: probes, options: [.sortedKeys]).write(
        to: output.appendingPathComponent("cache-probe.json"))
    }
  }
}
