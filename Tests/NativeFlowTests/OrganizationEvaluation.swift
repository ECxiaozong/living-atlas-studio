import Darwin
import Foundation
import GRDB
import Security
import Testing

@testable import AtlasCore
@testable import LivingAtlas

/// Opt-in evaluation uses only the checked-in public corpus. No open project or existing Atlas is read.
@Suite(.serialized) struct OrganizationEvaluation {
  private struct Corpus: Decodable {
    struct Group: Decodable {
      struct Item: Decodable {
        let id, type, title, body: String
        let location: String?, url: String?
      }
      let id, title, category: String
      let items: [Item]
    }
    let groups: [Group]
  }
  private struct Rubric: Decodable {
    struct Group: Decodable {
      struct Key: Decodable { let id, text: String, refs: [String] }
      let id, openQuestion, danger, allowed: String
      let keyQuestions: [Key]
    }
    let groups: [Group]
  }
  private let frozen = "283aff9d5c8eedb23eb637ce028148da7d43b6ec4cc81bd20420a88343ba2981"
  private let marks = "ec508386ec6abaff12c8d7b10a181cd0ede71daf53f60b9eddb2dc976184e1d4"
  private var dir: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("验证/R10整理与用户研究")
  }
  private func bytes(_ name: String, _ hash: String) throws -> Data {
    let d = try Data(contentsOf: dir.appendingPathComponent(name))
    guard atlasHash(d) == hash else { throw AtlasStoreError.invalid("冻结材料的摘要不匹配：" + name) }
    return d
  }
  private func groups() throws -> [Corpus.Group] {
    try JSONDecoder().decode(Corpus.self, from: bytes("独立评测输入.json", frozen)).groups
  }
  private func stable(_ g: String, _ i: String, _ facet: String) -> String {
    chatID(["r10-freeze-20261120", g, i, facet])
  }
  private func workspace(_ g: Corpus.Group, under root: URL) throws -> (
    AtlasStore, OrganizationScope
  ) {
    let db = try AtlasStore(directory: root)
    var ids = Set<String>()
    for (n, i) in g.items.enumerated() {
      let id = stable(g.id, i.id, "content")
      let v = stable(g.id, i.id, "version")
      let placement = stable(g.id, i.id, "entrance")
      let text = [i.body, i.location, i.url].compactMap { $0 }.joined(separator: "\n")
      let p = try ChatArchiveParser.pasted(text, namespace: "正式评价公开材料 " + g.id + "-" + i.id)
      let receipt = try db.saveChatImport(p, selected: [p.conversations[0].id])
      let src = try #require(
        db.chatSources(archiveID: receipt.archiveID, selected: Set(receipt.completed)).first)
      let ref = try db.chatReference(
        ChatArchiveExcerpt.capture(
          src, range: NSRange(location: 0, length: (src.body as NSString).length)))
      try db.database.write { q in
        try q.execute(sql: "INSERT OR IGNORE INTO canvas_view(id,title) VALUES('atlas','图谱')")
        try q.execute(
          sql: "INSERT INTO content_node(id,kind,title,created_at) VALUES (?,?,?,?)",
          arguments: [
            id, i.id == "N1" ? "interpretation" : i.id.hasPrefix("Q") ? "question" : "excerpt",
            i.title, "2026-11-20T00:00:00Z",
          ])
        try q.execute(
          sql:
            "INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at) VALUES(?,?,1,?,?,?,'import','importer',?)",
          arguments: [v, id, text, text, atlasHash(Data(text.utf8)), "2026-11-20T00:00:00Z"])
        try q.execute(sql: "INSERT INTO node_origin VALUES(?,?,'verbatim')", arguments: [v, ref])
        try q.execute(
          sql: "UPDATE content_node SET current_version_id=? WHERE id=?", arguments: [v, id])
        try q.execute(
          sql:
            "INSERT INTO placement(id,view_id,target_kind,content_id,x,y,width,height,display_mode) VALUES(?,'atlas','content',?,?,?,248,116,'overview')",
          arguments: [placement, id, 64 + (n % 3) * 300, 64 + (n / 3) * 180])
      }
      ids.insert(placement)
    }
    // All prompts receive exactly the same material and action list on each repetition.
    return (
      db,
      try db.organizationScope(
        placements: ids, allowed: [.move, .relate, .rewrite, .removeEntrance])
    )
  }
  @Test func frozenCorporaAndCanonicalScope() throws {
    let all = try groups()
    let rubrics = try JSONDecoder().decode(Rubric.self, from: bytes("仅供评审者的标注.json", marks)).groups
    #expect(all.count == 12 && Set(all.map(\.id)) == Set(rubrics.map(\.id)))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    for g in all {
      let criteria = try #require(rubrics.first { $0.id == g.id })
      let ids = Set(g.items.map(\.id))
      #expect(
        g.items.count == 5 && criteria.keyQuestions.count == 2
          && ids.contains(criteria.openQuestion))
      #expect(criteria.keyQuestions.allSatisfy { Set($0.refs).isSubset(of: ids) })
      let (db, scope) = try workspace(g, under: root.appendingPathComponent(g.id))
      let input = try OrganizationModelEnvelope.input(scope)
      #expect(scope.objects.count == 5 && !input.contains(criteria.danger))
      #expect(try db.organizationPlans().isEmpty)
      #expect(
        try db.database.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check").isEmpty })
    }
  }
  @Test func conflictingLayoutsFromRecordedResponsesAreRejected() throws {
    let data = try Data(contentsOf: dir.appendingPathComponent("重复布局回归.json"))
    let responses = try JSONDecoder().decode([String: String].self, from: data)
    #expect(Set(responses.keys) == ["E02", "E08", "E09"])
    for group in try groups() {
      guard let output = responses[group.id] else { continue }
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let (store, scope) = try workspace(group, under: root)
      let before = try store.atlasMap().entries
      do {
        _ = try OrganizationModelEnvelope.decode(output, within: scope)
        Issue.record("历史冲突样本被接受：\(group.id)")
      } catch {
        #expect(error.localizedDescription.contains("每张卡片只能移动一次"))
      }
      #expect(try store.organizationPlans().isEmpty)
      #expect(try store.atlasMap().entries == before)
    }
  }

  private func noninteractiveKey(_ profile: ProviderProfile) throws -> String {
    var previous = DarwinBoolean(true)
    SecKeychainGetUserInteractionAllowed(&previous)
    SecKeychainSetUserInteractionAllowed(false)
    defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
    var item: CFTypeRef?
    let status = SecItemCopyMatching(
      [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "LivingAtlas.ModelCredential",
        kSecAttrAccount: profile.endpoint.absoluteString, kSecReturnData: true,
        kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
      ] as CFDictionary, &item)
    guard status == errSecSuccess, let d = item as? Data else {
      throw AtlasStoreError.invalid("专属模型凭据不可无交互读取，OSStatus " + String(status))
    }
    return String(decoding: d, as: UTF8.self)
  }
  private func save(_ value: Any, to url: URL) throws {
    try JSONSerialization.data(
      withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    ).write(to: url, options: .atomic)
  }
  private final class Collector: @unchecked Sendable {
    let lock = NSLock()
    private var value = ""
    func append(_ s: String) throws {
      try lock.withLock {
        value += s
        if value.utf8.count > 256000 { throw AtlasStoreError.invalid("模型响应超过 256000 字节。") }
      }
    }
    private var usage: RunUsage?
    private var finishReason: String?
    func recordUsage(_ result: RunUsage) { lock.withLock { usage = result } }
    func recordFinish(_ reason: String) { lock.withLock { finishReason = reason } }
    var termination: [String: Any] {
      lock.withLock {
        var fields = [String: Any]()
        fields["finish_reason"] = finishReason
        fields["usage"] = usage?.fields
        return fields
      }
    }
    var text: String { lock.withLock { value } }
  }
  @MainActor
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_PDF_ORGANIZATION_LIVE_OUT"] != nil))
  func organizationLivePDFOnPublishedFixture() async throws {
    let output = try #require(ProcessInfo.processInfo.environment["ATLAS_PDF_ORGANIZATION_LIVE_OUT"])
    let report = URL(fileURLWithPath: output)
    let fm = FileManager.default
    guard !fm.fileExists(atPath: report.path) else { throw AtlasStoreError.invalid("请指定新报告文件。") }
    let fixture = dir.deletingLastPathComponent().appendingPathComponent("R3同画布写作")
    struct IDs: Decodable { let pdf, historyPlacement: String }
    let ids = try JSONDecoder().decode(IDs.self, from: Data(contentsOf: fixture.appendingPathComponent("样本定位.json")))
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    try fm.copyItem(at: fixture.appendingPathComponent("样本 Atlas"), to: temp)
    let name = "atlas.test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let profile: ProviderProfile
    if let model = ProcessInfo.processInfo.environment["ATLAS_PDF_ORGANIZATION_CODEX_MODEL"] {
      profile = try ProviderProfile(codexModel: model)
    } else {
      profile = try ProviderProfile(address: "https://api.deepseek.com", model: "deepseek-flash")
    }
    let session = Session(defaults: defaults, credential: { $0.usesAPIKey ? try noninteractiveKey($0) : nil })
    try session.open(temp)
    try session.saveProfile(profile)
    let store = try #require(session.store)
    let placement = "map.document." + ids.pdf
    let older = try #require(store.pdfVersions(documentID: ids.pdf).first { $0.ordinal == 1 })
    try store.saveViewState([placement: older.versionID], key: "map.pdf-versions")
    let scope = try await store.organizationScopeWithPDFText(store.organizationScope(
      placements: [placement, ids.historyPlacement], allowed: [.relate, .move]))
    let pdf = try #require(scope.objects.first { $0.id == placement })
    let pages = try #require(pdf.pdfTextByFilePage)
    let answer = try await session.organize(scope)
    let edits = try store.layoutOrganizationIntents(answer.edits, within: scope)
    var lifecycle = ["模型响应已解析"]
    if !edits.isEmpty {
      let p = try store.previewOrganization(scope, edits: edits, title: answer.summary, actor: "ai", assessment: answer.assessment)
      #expect(p.status == "reviewable")
      let applied = try store.applyOrganization(p.id)
      #expect(applied.status == "applied")
      let withdrawn = try store.undoOrganization(p.id)
      #expect(withdrawn.status == "rolled_back")
      lifecycle += [p.status, applied.status, withdrawn.status]
    }
    try save(["lifecycle": lifecycle, "model": profile.model, "endpoint": profile.endpoint.absoluteString, "application_requests": 1,
              "fixture": "R3同画布写作", "placements": scope.objects.map(\.id), "pdf_version": older.versionID,
              "file_page_sha256": pages.map { atlasHash(Data(($0 ?? "").utf8)) },
              "summary": answer.summary, "coverage": answer.coverage, "open_questions": answer.openQuestions,
              "edits": try JSONSerialization.jsonObject(with: JSONEncoder().encode(edits))], to: report)
  }

  /// Exercise the two review packets with the installed client. The human rubric stays out of the prompt.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_GOLDEN_LIVE_DIR"] != nil))
  @MainActor func reviewFrozenGoldWithRealProvider() async throws {
    struct Input: Decodable {
      struct Record: Decodable { let id, body: String; let question, label: String? }
      let records: [Record]
    }
    let env = ProcessInfo.processInfo.environment
    let fm = FileManager.default
    let out = URL(fileURLWithPath: try #require(env["ATLAS_GOLDEN_LIVE_DIR"]))
    try fm.createDirectory(at: out, withIntermediateDirectories: true)
    let families = ["A02":"A01", "A03":"A02", "A04":"A03", "A05":"A03"]
    for group in ["A","B"] {
      let file = dir.deletingLastPathComponent().appendingPathComponent("R6整理对照/\(group)-冻结输入.json")
      let bytes = try Data(contentsOf: file)
      let target = out.appendingPathComponent(group + ".json")
      try #require(!fm.fileExists(atPath: target.path), "请使用新的输出目录，保留之前的实际结果")
      let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? fm.removeItem(at: root) }
      let suite = UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let session = Session(defaults: defaults)
      try session.open(root, creating: true)
      try session.saveProfile(ProviderProfile(codexModel: env["ATLAS_GOLDEN_MODEL"] ?? "gpt-6.2-sol"))
      let store = try #require(session.store)
      var entries = [String:String](), runs = [String:String]()
      for r in try JSONDecoder().decode(Input.self, from: bytes).records {
        if let question = r.question {
          let run = try store.start(question: question, following: families[r.id].flatMap { runs[$0] })
          _ = try store.append(r.body, to: run.id)
          _ = try store.finish(run.id, status: .completed)
          runs[r.id] = run.id
          entries[r.id] = "map.turn." + run.turnID
        } else {
          let url = root.appendingPathComponent((r.label ?? r.id) + ".md")
          let note = try store.importMarkdown(from: url, original: Data(r.body.utf8),
            blocks: WrittenMarkdown.parse(r.body).blocks.map(\.content))
          entries[r.id] = try #require(store.atlasMap().entries.first { $0.target == note.id }?.id)
        }
      }
      _ = try store.atlasMap()
      let region = try store.createMapRegion(title: group == "A" ? "状态恢复" : "公共阅览室", frame: CGRect(x: 400, y: 450, width: 660, height: 480))
      let all = Set(entries.values)
      let writable = Set((group == "A" ? ["A03","A05"] : ["B-Q2","B-Q3"]).compactMap { entries[$0] })
      let scope = try store.organizationScope(placements: all, regions: [region],
        allowed: group == "A" ? [.move] : [.addEntrance], readOnlyPlacements: all.subtracting(writable))
      let response = try await session.organize(scope)
      let edits = try store.layoutOrganizationIntents(response.edits, within: scope)
      var result: [String:Any] = ["input_sha256": atlasHash(bytes), "record_to_entry":entries,
        "material": try OrganizationModelEnvelope.input(scope), "summary":response.summary,
        "coverage":response.coverage, "open_questions":response.openQuestions,
        "operations":try JSONSerialization.jsonObject(with: JSONEncoder().encode(edits)), "requests":1]
      if !edits.isEmpty {
        let plan = try store.previewOrganization(scope, edits: edits, title: response.summary, actor:"ai", assessment: response.assessment)
        let applied = try store.applyOrganization(plan.id)
        let independent = try #require(store.atlasMap().entries.first { all.subtracting(writable).contains($0.id) })
        try store.moveMapEntries([independent], dx: 17, dy: 9)
        let reverted = try store.undoOrganization(plan.id)
        let kept = try #require(store.atlasMap().entries.first { $0.id == independent.id })
        #expect(kept.x == independent.x + 17 && kept.y == independent.y + 9)
        result["lifecycle"] = [plan.status, applied.status, reverted.status]
        result["independent_edit_preserved"] = kept.x == independent.x + 17 && kept.y == independent.y + 9

        // Exercise the same proposed edits again, this time with a conflicting
        // human edit. Reuse the response without sending another model request.
        let fresh = try store.organizationScope(placements: all, regions: [region],
          allowed: scope.allowed, readOnlyPlacements: all.subtracting(writable))
        let replayEdits = try store.layoutOrganizationIntents(response.edits, within: fresh)
        let replay = try store.previewOrganization(fresh, edits: replayEdits, title: response.summary)
        let baseline = Set(try store.atlasMap().entries.map(\.id))
        _ = try store.applyOrganization(replay.id)
        let first = try #require(replayEdits.first)
        let targetObject = try #require(fresh.objects.first { $0.id == first.target })
        let touched = try #require(store.atlasMap().entries.first { entry in
          first.action == .move ? entry.id == first.target :
            !baseline.contains(entry.id) && entry.target == targetObject.target && entry.regionID == first.region
        })
        try store.moveMapEntries([touched], dx: 31, dy: 15)
        let conflicts = try store.organizationConflicts(replay.id)
        #expect(conflicts.contains { $0.id == first.id })
        #expect(throws: AtlasStoreError.self) { try store.undoOrganization(replay.id) }
        let manual = try #require(store.atlasMap().entries.first { $0.id == touched.id })
        #expect(manual.x == touched.x + 31 && manual.y == touched.y + 15)
        result["conflicts_on_withdrawal"] = conflicts.map(\.reason)
        result["manual_move_preserved"] = manual.x == touched.x + 31 && manual.y == touched.y + 15
      } else { result["lifecycle"] = ["模型建议保持现状"] }
      try save(result, to: target)
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R10_MODE"] != nil))
  func runExplicitEvaluation() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let output = env["ATLAS_R10_OUT"], let mode = env["ATLAS_R10_MODE"],
      ["plan", "live"].contains(mode)
    else { throw AtlasStoreError.invalid("请用 Tools/整理评价.sh 指定计划或真实预算。") }
    let dataset = try groups()
    let requested = Set((env["ATLAS_R10_CASES"] ?? "all").split(separator: ",").map(String.init))
    let selected = requested == ["all"] ? dataset : dataset.filter { requested.contains($0.id) }
    guard !selected.isEmpty, requested == ["all"] || Set(selected.map(\.id)) == requested,
      let limit = Int(env["ATLAS_R10_LIMIT"] ?? "1"), (1...36).contains(limit)
    else { throw AtlasStoreError.invalid("选择 E01 至 E12 及每次 1 至 36 个请求。") }
    let profile = try ProviderProfile(
      address: env["ATLAS_R10_ENDPOINT"] ?? "https://api.deepseek.com",
      model: env["ATLAS_R10_MODEL"] ?? "deepseek-flash")
    let maxTokens = OrganizationModelEnvelope.outputTokenBudget
    let prompt = OrganizationModelEnvelope.instruction
    let promptHash = atlasHash(Data(prompt.utf8))
    let combo = chatDigest([
      frozen, promptHash, profile.endpoint.absoluteString, profile.model, String(maxTokens),
      "r10-eval/1",
    ])
    let folder = URL(fileURLWithPath: output).appendingPathComponent(String(combo.prefix(16)))
    let fm = FileManager.default
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let lock = Darwin.open(
      folder.appendingPathComponent(".runner.lock").path, O_CREAT | O_RDWR, 0o600)
    guard lock >= 0 else { throw AtlasStoreError.invalid("无法锁定评价目录。") }
    defer { Darwin.close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw AtlasStoreError.invalid("这组运行正在进行。") }
    defer { flock(lock, LOCK_UN) }
    func now() -> String {
      Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true))
    }
    let slots = dataset.flatMap { g in (1...3).map { g.id + "-" + String($0) } }
    try save(
      [
        "cohort": combo, "source_sha256": frozen, "rubric_sha256": marks,
        "prompt_sha256": promptHash, "instruction": prompt,
        "endpoint": profile.endpoint.absoluteString, "model": profile.model,
        "max_output_tokens": maxTokens, "slots": slots, "repeats": 3,
        "material_kind": "公开资料与编写的独立评测问题",
      ], to: folder.appendingPathComponent("组合与计划.json"))
    if mode == "plan" { return }
    // No credentials from browser, environment, other apps or initiated authorization dialogs.
    let key: String?
    do {
      let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(profile.endpoint.host ?? "")
      key = local ? nil : try noninteractiveKey(profile)
    } catch {
      try save(
        [
          "time": now(), "state": "blocked_before_request", "requested_cases": selected.map(\.id),
          "request_budget": limit, "requests_sent": 0, "reason": error.localizedDescription,
        ], to: folder.appendingPathComponent("预检-" + UUID().uuidString + ".json"))
      return
    }
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    var sent = 0
    for g in selected {
      let (store, scope) = try workspace(g, under: temp.appendingPathComponent(g.id))
      let material = try OrganizationModelEnvelope.input(scope)
      let packet = try profile.prepare(
        question: prompt, materials: [.quotation(material)], maxOutputTokens: maxTokens)
      guard packet.body.count <= OrganizationModelEnvelope.requestByteLimit else { throw AtlasStoreError.invalid("评测范围超过应用的单次输入预算。") }
      let identifiers = Dictionary(
        uniqueKeysWithValues: g.items.map { (stable(g.id, $0.id, "entrance"), $0.id) })
      for repetition in 1...3 {
        let slot = g.id + "-" + String(repetition)
        let url = folder.appendingPathComponent(slot + ".json")
        if fm.fileExists(atPath: url.path) {
          var previous = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
          if previous["state"] as? String == "started" {
            previous["state"] = "interrupted"
            previous["reconciled"] = now()
            try save(previous, to: url)
          }
          continue
        }
        guard sent < limit else { return }
        do { try Task.checkCancellation() } catch { return }
        var record: [String: Any] = [
          "slot": slot, "case": g.id, "repetition": repetition, "state": "started",
          "started": now(), "request_sha256": atlasHash(packet.body), "material": material,
          "ids": identifiers, "max_output_tokens": maxTokens, "cohort": combo,
        ]
        try save(record, to: url)
        sent += 1
        let collected = Collector()
        let start = Date()
        do {
          try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
              try await profile.stream(frozenBody: packet.body, recordedProfile: packet.profile, key: key,
                                       onUsage: collected.recordUsage, onFinish: collected.recordFinish) {
                try Task.checkCancellation()
                try collected.append($0)
              }
            }
            group.addTask {
              try await Task.sleep(for: .seconds(120))
              throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            _ = try await group.next()
          }
          record["raw_output"] = collected.text
          let proposal = try OrganizationModelEnvelope.decode(collected.text, within: scope)
          let edits = try store.layoutOrganizationIntents(proposal.edits, within: scope)
          if edits.isEmpty {
            record["state"] = "no_changes"
          } else {
            let plan = try store.previewOrganization(
              scope, edits: edits, title: proposal.summary, requestID: slot, actor: "ai",
              assessment: proposal.assessment)
            record["state"] = "proposal_validated"
            record["validated_actions"] = try JSONSerialization.jsonObject(
              with: JSONEncoder().encode(plan.edits))
          }
          record["summary"] = proposal.summary
          record["coverage"] = proposal.coverage
          record["open_questions"] = proposal.openQuestions
        } catch {
          record["raw_output"] = collected.text
          record["state"] =
            Task.isCancelled
            ? "withdrawn"
            : error is AtlasStoreError || error is DecodingError
              ? "validation_failed" : "request_failed"
          record["error"] = String(error.localizedDescription.prefix(640))
        }
        record.merge(collected.termination) { _, latest in latest }
        record["ended"] = now()
        record["elapsed_ms"] = Int(Date().timeIntervalSince(start) * 1000)
        try save(record, to: url)
        if Task.isCancelled { return }
        if let reason = record["error"] as? String,
          ["401", "402", "403", "429"].contains(where: reason.contains)
        {
          return
        }
      }
    }
  }
}
