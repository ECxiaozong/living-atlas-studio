import Foundation
import GRDB
import Testing

@testable import AtlasCore

@Suite struct OrganizationTests {
  @Test func undoingAnEntranceMovePreservesOutputReceivedAfterApplyingIt() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let quote = "进程结束后，ViewModel 中的对象也随之释放。"
    let note = try store.createWriting(.markdown, canvasOrigin: .zero, initialText: quote)
    let published = try store.publishWriting(note, blocks: [
      WrittenBlock(kind: "paragraph", start: 0, end: quote.unicodeScalars.count, text: quote)
    ])
    let version = try #require(published.currentVersionID)
    let sourceID = "map.document." + note.id
    let selection = WritingSelection(block: 0, start: 0, end: quote.unicodeScalars.count, quote: quote)
    let question = "查询词应怎样保存？"
    let draft = try store.editCanvasQuestion(store.beginCanvasQuestion(x: 500, y: 0,
      sourcePlacementID: sourceID, markdown: (version, [selection])), text: question)
    let profile = try ProviderProfile(address: "http://127.0.0.1:8080/v1/chat/completions", model: "canvas-test")
    let live = try store.start(question: question, referenceID: draft.referenceID, requestProfile: profile, canvas: draft)
    let answerID = "map.turn." + live.turnID
    let original = try #require(store.atlasMap().entries.first { $0.id == sourceID })
    let answer = try #require(store.atlasMap().entries.first { $0.id == answerID })
    let frozen = try store.frozenBody(for: live.id)
    #expect(try store.append("保存查询键。", to: live.id))
    let scope = try store.organizationScope(placements: [sourceID, answerID], allowed: [.move])
    let plan = try store.previewOrganization(scope, edits: [.init(action: .move, target: sourceID,
      reason: "分开两项材料", x: original.x, y: original.y + 460)], title: "局部排开")
    #expect(try store.atlasMap().entries.contains(original))
    _ = try store.applyOrganization(plan.id)
    #expect(try store.atlasMap().entries.first { $0.id == sourceID }?.y == original.y + 460)
    #expect(try store.append("按键重新取结果。", to: live.id))
    _ = try store.undoOrganization(plan.id)
    let restored = try #require(store.atlasMap().entries.first { $0.id == sourceID })
    #expect(restored.x == original.x && restored.y == original.y && restored.target == original.target)
    #expect(try store.atlasMap().entries.contains(answer))
    #expect(try store.frozenBody(for: live.id) == frozen)
    #expect(try store.append("最后核对来源。", to: live.id))
    _ = try store.finish(live.id, status: .completed)
    let completed = try #require(store.runs().first { $0.id == live.id })
    #expect(completed.answer == "保存查询键。按键重新取结果。最后核对来源。")
  }

  @Test func frozenQuestionAndManualMoveSurviveAnOrganizationConflict() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let question = "主动离开后要恢复上次的搜索吗？"
    let (planID, runID, placed) = try { () throws -> (String, String, MapEntry) in
      let store = try AtlasStore(directory: root)
      let run = try store.start(question: question)
      _ = try store.append("取决于用户对这个入口的预期。", to: run.id)
      _ = try store.finish(run.id, status: .completed)
      let id = "map.turn." + run.turnID
      _ = try store.atlasMap()
      let scope = try store.organizationScope(placements: [id], allowed: [.move])
      #expect(scope.objects.first?.title == question)
      #expect(try store.organizationChoices().first { $0.id == id }?.title == question)
      let object = try #require(scope.objects.first)
      let edit = OrganizationEdit(id: "move", action: .move, target: id, reason: "并列阅读",
                                  x: object.x + 80, y: object.y)
      let plan = try store.previewOrganization(scope, edits: [edit], title: "移近来源")
      _ = try store.applyOrganization(plan.id)
      let placed = try #require(store.atlasMap().entries.first { $0.id == id })
      try store.moveMapEntries([placed], dx: 29, dy: 13)
      return (plan.id, run.id, placed)
    }()
    let reopened = try AtlasStore(directory: root)
    #expect(try reopened.organizationConflicts(planID).map(\.id) == ["move"])
    #expect(throws: AtlasStoreError.self) { try reopened.undoOrganization(planID) }
    let kept = try #require(reopened.atlasMap().entries.first { $0.id == placed.id })
    #expect(kept.x == placed.x + 29 && kept.y == placed.y + 13)
    #expect(try reopened.run(runID).question == question)
  }

  @Test func organizationRelationKeepsChosenEntrancesThroughReopenAndRemoval() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let reason = "同一材料分别放在两处，只在比较地域建立关系。"
    let (left, right, copy, relation, version, plan) = try { () throws -> (String, String, String, String, String, String) in
      let store = try AtlasStore(directory: root)
      let ids = try freeze("A", store)
      let left = try #require(ids["A02"]), right = try #require(ids["A03"])
      let region = try store.addMapTopic("比较地域")
      let copy = try store.copyMapEntrance(placementID: right, regionID: region)
      let scope = try store.organizationScope(placements: [left, right, copy], allowed: [.relate])
      let plan = try store.previewOrganization(scope, edits: [.init(action: .relate, target: left,
        reason: reason, peer: copy, relation: "compares")], title: "按入口比较")
      _ = try store.applyOrganization(plan.id)
      let edge = try #require(store.atlasMap().edges.first { $0.explanation == reason })
      #expect(edge.fromEntrance?.id == left && edge.toEntrance?.id == copy)
      let version = try #require(edge.relationVersion)
      let source = try store.canvasRelationSource(version: version)
      #expect(try store.relationEntrances(source)[source.to.id] == copy)
      #expect(try store.organizationScope(placements: [left, right], allowed: [.move]).links.isEmpty)
      // Simulate a previous release, which saved the reviewed operation but omitted the entrance pair.
      try store.database.write { db in
        try db.execute(sql: "DELETE FROM workspace_settings WHERE key IN (?,?)",
          arguments: ["view.map.relation-pair." + edge.id, "migration.organization-relation-entrances.1"])
      }
      return (left, right, copy, edge.id, version, plan.id)
    }()
    if let path = ProcessInfo.processInfo.environment["ATLAS_ORGANIZATION_PAIR_SAMPLE"] {
      try FileManager.default.copyItem(at: root, to: URL(fileURLWithPath: path, isDirectory: true))
    }
    let store = try AtlasStore(directory: root)
    let all = try store.organizationScope(placements: [left, right, copy], allowed: [.move])
    let link = try #require(all.links.first { $0.id == relation })
    #expect(link.from == left && link.to == copy)
    #expect(try store.organizationScope(placements: [left, right], allowed: [.move]).links.isEmpty)
    let map = try store.atlasMap()
    let entry = try #require(map.entries.first { $0.id == copy })
    try store.removeMapEntries([entry])
    let after = try store.atlasMap()
    let edge = try #require(after.edges.first { $0.id == relation })
    let defaults = Dictionary(after.entries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
    #expect(defaults[edge.to]?.id == right && edge.entrances(defaults: defaults) == nil)
    let source = try store.canvasRelationSource(version: version)
    #expect(try store.relationEntrances(source) == [source.from.id: left])
    #expect(source.explanation == reason && !source.to.quote.isEmpty)
    #expect(try store.organizationScope(placements: [left, right], allowed: [.move]).links.isEmpty)
    #expect(try store.undoOrganization(plan).status == "rolled_back")
    #expect(try store.atlasMap().edges.allSatisfy { $0.id != relation })
    #expect(try store.canvasRelationSource(version: version).to.quote == source.to.quote)
  }

  @Test func organizationRangeFreezesTheVersionDisplayedAtEachEntrance() async throws {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("验证/R3同画布写作")
    struct IDs: Decodable {
      let historyPlacement, historyRegion, followPlacement, historicalVersion, currentVersion, pdf, deepseekTurn, deepseekRun: String
    }
    let ids = try JSONDecoder().decode(IDs.self, from: Data(contentsOf: fixture.appendingPathComponent("样本定位.json")))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.copyItem(at: fixture.appendingPathComponent("样本 Atlas"), to: root)
    let store = try AtlasStore(directory: root)
    let historical = ids.historyPlacement, current = ids.followPlacement
    let pdf = "map.document." + ids.pdf, turn = "map.turn." + ids.deepseekTurn
    let turns = try store.runs().filter { $0.turnID == ids.deepseekTurn }
    let pinned = try store.run(ids.deepseekRun), visit = try #require(turns.first { $0.version == 2 })
    let pdfV1 = try #require(try await store.database.read {
      try String.fetchOne($0, sql: "SELECT id FROM document_version WHERE document_id=? AND ordinal=1", arguments: [ids.pdf])
    })
    try store.saveViewState([pdf: PDFAnchor(versionID: pdfV1, quote: "", segments: [])], key: "map.source-highlights")
    let entries: Set<String> = [historical, current, pdf, turn]
    func objects() throws -> [String: OrganizationObject] {
      Dictionary(uniqueKeysWithValues: try store.organizationScope(placements: entries, allowed: [.move]).objects.map { ($0.id, $0) })
    }
    let saved = try objects()
    #expect(saved[historical]?.version == ids.historicalVersion && saved[current]?.version == ids.currentVersion)
    #expect(saved[pdf]?.version == pdfV1 && saved[turn]?.version == pinned.versionID && saved[turn]?.body == pinned.answer)
    try store.saveViewState([String: String](), key: "map.pdf-versions")
    #expect(try objects()[pdf]?.version == store.pdfs().first { $0.id == ids.pdf }?.versionID)
    try store.saveViewState([pdf: pdfV1], key: "map.pdf-versions")
    try store.renameMapRegion(ids.historyRegion, title: "只改地域名")
    let scope = try store.organizationScope(placements: [turn, pdf, historical], regions: [ids.historyRegion], allowed: [.relate],
                                            displayedRuns: [turn: visit.id])
    #expect(scope.regions.first?.title == "只改地域名" && scope.regions.first?.id == ids.historyRegion)
    let picker = try store.organizationChoices(displayedRuns: [turn: visit.id])
    #expect(picker.first { $0.id == pdf }?.versionOrdinal == 1 && picker.first { $0.id == turn }?.versionOrdinal == 2)
    let captured = try #require(scope.objects.first { $0.id == turn })
    #expect(captured.body == visit.answer && captured.version == visit.versionID && captured.displayedRunID == visit.id)
    let input = try await OrganizationModelEnvelope.input(store.organizationScopeWithPDFText(scope))
    #expect(input.contains(ids.historicalVersion) && !input.contains(ids.currentVersion))
    let plan = try store.previewOrganization(scope, edits: [.init(action: .relate, target: turn,
      reason: "对照当时打开的两份材料。", peer: historical, relation: "compares")], title: "临时阅读版本")
    #expect(try store.applyOrganization(plan.id).status == "applied")
    #expect(try objects()[turn]?.version == pinned.versionID)
    #expect(throws: AtlasStoreError.self) {
      try store.organizationScope(placements: [pdf], allowed: [.move], displayedRuns: [pdf: visit.id])
    }
  }

  @Test func organizationDescriptionSelectsActualVersionsAcrossNestedRegions() async throws {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("验证/R3同画布写作")
    struct IDs: Decodable { let historyPlacement, followPlacement, historyRegion, region, markdown: String }
    let ids = try JSONDecoder().decode(IDs.self, from: Data(contentsOf: fixture.appendingPathComponent("样本定位.json")))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.copyItem(at: fixture.appendingPathComponent("样本 Atlas"), to: root)
    let store = try AtlasStore(directory: root)
    try store.setRegionParent(ids.region, parentID: ids.historyRegion)
    let choices = try store.organizationChoices()
    let tree = CanvasRegionTree(try store.canvasRegions())
    let paths = Dictionary(uniqueKeysWithValues: tree.regions.keys.map { ($0,tree.path(to: $0) { $0.title }) })
    let selected = try #require(choices.first { $0.id == ids.historyPlacement })
    let both: Set<String> = [ids.historyPlacement, ids.followPlacement]
    #expect(OrganizationRangeDescription.literal(selected.title, choices: choices, paths: paths) == both)
    let region = try #require(tree.regions[ids.historyRegion]?.title)
    let descendants = choices.filter { tree.belongsToSelection($0.regionID, selected: [ids.historyRegion]) }
    #expect(OrganizationRangeDescription.literal(region, choices: choices, paths: paths) == Set(descendants.map(\.id)))
    let phrase = "追加了重开时的核对项"
    func match(_ output: String) async throws -> Set<String> {
      try await OrganizationRangeDescription.resolve(output, description: "\(region)里的 Markdown，正文含或排除\(phrase)，版本 1 或 2",
        choices: choices, paths: paths, store: store)
    }
    let body = #"{"include":[{"region":"\#(region)","type":"markdown","body":"\#(phrase)"}],"exclude":[]}"#
    let negative = #"{"include":[{"type":"markdown"}],"exclude":[{"body":"\#(phrase)"}]}"#
    #expect(try await match(body) == [ids.followPlacement])
    #expect(try await match(negative) == [ids.historyPlacement])
    #expect(try await match(#"{"include":[{"type":"markdown","version":1},{"type":"markdown","version":2}],"exclude":[]}"#) == both)
    for invalid in [#"{"unsupported":true}"#, #"{"include":[],"exclude":[]}"#,
      #"{"include":[{}],"exclude":[]}"#, #"{"include":[{"title":"无依据的标题"}],"exclude":[]}"#,
      #"{"include":[{"id":"untrusted"}],"exclude":[]}"#, #"{"include":[{"version":0}],"exclude":[]}"#] {
      await #expect(throws: AtlasStoreError.self) { try await match(invalid) }
    }
    try store.excludeSearchObject(ids.markdown)
    #expect(try await match(body).isEmpty)
    #expect(try await match(negative).isEmpty)
  }

  private func freeze(_ group: String, _ store: AtlasStore) throws -> [String: String] {
    let files = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("验证/R6整理对照")
    struct Fixture: Decodable {
      struct Record: Decodable {
        let id, body: String
        let question: String?
      }
      let records: [Record]
    }
    let input = try JSONDecoder().decode(
      Fixture.self, from: Data(contentsOf: files.appendingPathComponent(group + "-冻结输入.json")))
    var map: [String: String] = [:]
    for r in input.records {
      let raw = [r.question, r.body].compactMap { $0 }.joined(separator: "\n")
      let p = try ChatArchiveParser.pasted(raw, namespace: "R6冻结候选" + group)
      let a = try store.saveChatImport(p, selected: [p.conversations[0].id])
      let m = try #require(
        store.chatSources(archiveID: a.archiveID, selected: Set(a.completed)).first)
      let e = try ChatArchiveExcerpt.capture(
        m, range: NSRange(location: 0, length: (m.body as NSString).length))
      let item = ChatProjectionItem(kind: .excerpt, title: r.id, body: e.exact, sources: [e])
      let plan = try store.proposeChatProjection([item], permittedVersionIDs: [m.id])
      let applied = try store.applyChatProjection(plan.id)
      map[r.id] = "map.content." + applied.changes[0].nodeID
      if r.id == "A03" {
        let summary = ChatProjectionItem(
          kind: .interpretation, title: "保存责任 · 待修订", body: "先分析恢复条件。", sources: [e])
        let p = try store.proposeChatProjection([summary], permittedVersionIDs: [m.id])
        map["N-A1"] = "map.content." + (try store.applyChatProjection(p.id)).changes[0].nodeID
      }
    }
    return map
  }
  @Test func twoFrozenScopesApplyAndRollbackWithoutChangingOriginals() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let finished: String = try { () throws -> String in
      let db = try AtlasStore(directory: root)
      let a = try freeze("A", db)
      let b = try freeze("B", db)
      let origin = try #require(db.atlasMap().entries.first { $0.id == a["A04"] })
      let temporary = try db.addMapTopic("暂存对照")
      try db.addMapEntrance(origin, to: temporary)
      let extra = try #require(
        db.atlasMap().entries.first { $0.target == origin.target && $0.topic == temporary })
      let region = try db.addMapTopic("不同数据应该保留多久")
      let scope = try db.organizationScope(
        placements: Set(a.values).union([extra.id]), regions: [region],
        allowed: OrganizationAction.allCases)
      let target = a["A03"]!
      let derived = a["N-A1"]!
      let edits = [
        OrganizationEdit(
          id: "m", action: .move, target: target, reason: "将进程条件放在比较位置", x: 450, y: 480),
        OrganizationEdit(
          id: "t", action: .rewrite, target: derived, reason: "保留条件与寿命两条维度",
          body: "先区分变化事件，再决定状态的寿命和恢复责任。"),
        OrganizationEdit(
          id: "e", action: .addEntrance, target: a["A05"]!, reason: "一个材料可从长期数据责任阅读", region: region
        ),
        OrganizationEdit(
          id: "r", action: .relate, target: a["A02"]!, reason: "比较配置变化与系统结束进程的条件", peer: target,
          relation: "compares", requires: ["m"]),
        OrganizationEdit(
          id: "d", action: .removeEntrance, target: extra.id, reason: "移除临时重复入口，在原处保留 A04 的反例"),
      ]
      #expect(throws: AtlasStoreError.self) {
        try db.previewOrganization(
          scope, edits: [.init(action: .move, target: b["B-Q1"]!, reason: "越界", x: 1, y: 1)],
          title: "越界")
      }
      #expect(throws: AtlasStoreError.self) {
        try db.previewOrganization(scope, edits: [edits[3]], title: "孤立依赖")
      }
      let p = try db.previewOrganization(scope, edits: edits, title: "事件与寿命", requestID: "review-A")
      #expect(
        try db.previewOrganization(scope, edits: edits, title: "事件与寿命", requestID: "review-A").id
          == p.id)
      #expect(try db.organizationScope(placements: [target], allowed: []).objects[0].x != 450)
      _ = try db.applyOrganization(p.id)
      _ = try db.applyOrganization(p.id)
      let items = try db.atlasMap().entries
      #expect(items.contains(where: { $0.id == target && $0.x == 450 }))
      #expect(!items.contains(where: { $0.id == extra.id }))
      #expect(Set(a.values).isSubset(of: Set(items.map(\.id))))
      let bScope = try db.organizationScope(placements: Set(b.values), allowed: [.relate])
      let bEdit = OrganizationEdit(
        action: .relate, target: b["B-Q2"]!, reason: "分区只能作为待检验方案，仍需观察冲突是否转移。", peer: b["B-A2"]!,
        relation: "critiques")
      let other = try db.previewOrganization(bScope, edits: [bEdit], title: "开放空间里的安静")
      _ = try db.applyOrganization(other.id)
      let old = try db.organizationReference(plan: p.id, placement: derived)
      #expect(try db.chatOrigins(referenceID: old).count == 1)
      let current = try db.chatProjectionReference(
        nodeID: scope.objects.first { $0.id == derived }!.target)
      let run = try db.start(question: "恢复条件还有什么限制？")
      try db.database.write {
        try $0.execute(
          sql:
            "INSERT INTO inquiry_reference(turn_id,reference_id,role,ordinal) VALUES(?,?,'actual_trigger',0)",
          arguments: [run.turnID, current])
      }
      let blocked = try db.organizationConflicts(p.id)
      #expect(blocked.map(\.id) == ["t"])
      #expect(throws: AtlasStoreError.self) { try db.undoOrganization(p.id) }
      #expect(throws: AtlasStoreError.self) { try db.undoOrganization(p.id, selected: ["m"]) }
      let corrected = try db.undoOrganization(p.id, selected: ["m", "e", "r", "d"])
      #expect(corrected.status == "applied")
      #expect(try db.remainingOrganizationEdits(p.id).map(\.id) == ["t"])
      #expect(try db.atlasMap().entries.contains(where: { $0.id == extra.id }))
      #expect(try db.undoOrganization(other.id).status == "rolled_back")
      return p.id
    }()
    let reopened = try AtlasStore(directory: root)
    #expect(try reopened.organizationConflicts(finished).map(\.id) == ["t"])
    #expect(
      try reopened.database.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check").isEmpty })
  }

  @Test func activeDraftAndChangesToAffectedFacetsOnly() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let db = try AtlasStore(directory: root)
    let a = try freeze("A", db)
    let s = try db.organizationScope(
      placements: [a["N-A1"]!, a["A01"]!], allowed: [.move, .rewrite])
    let derived = s.objects.first { $0.id == a["N-A1"]! }!
    let object = s.objects.first { $0.id == a["A01"]! }!
    let m = OrganizationEdit(
      id: "1", action: .move, target: object.id, reason: "留出比较空间", x: 500, y: 20)
    let t = OrganizationEdit(
      id: "2", action: .rewrite, target: derived.id, reason: "说明来源", body: "这是一个待检验的解释。")
    let both = try db.previewOrganization(s, edits: [m, t], title: "尚待决定")
    let short = try db.reviseOrganization(both.id, edits: [m])
    try db.database.write {
      try $0.execute(
        sql:
          "INSERT INTO draft(id,owner_kind,content_id,base_content_version_id,edit_serial,body_text,saved_at) VALUES('local','content',?,?,1,'正在写','2026-11-20')",
        arguments: [derived.target, derived.version])
    }
    let edited = try db.previewOrganization(s, edits: [m, t], title: "原子性")
    #expect(throws: AtlasStoreError.self) { try db.applyOrganization(edited.id) }
    #expect(try db.organizationPlans().first(where: { $0.id == edited.id })?.status == "stale")
    #expect(try db.organizationScope(placements: [object.id], allowed: []).objects[0].x == object.x)
    #expect(try db.applyOrganization(short.id).status == "applied")
    #expect(try db.undoOrganization(short.id).status == "rolled_back")
  }
  @Test func overlapPreviewUsesMeasuredPapersAndChecksTheStationaryAnchor() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let ids = try freeze("A", store)
    let anchor = try #require(ids["A01"]), first = try #require(ids["A02"])
    let second = try #require(ids["A03"]), obstacle = try #require(ids["A04"])
    let origin = CGPoint(x: -8400, y: -1200)
    for (id, dx) in [(anchor, 0.0), (first, 50.0), (second, 90.0), (obstacle, 536.0)] {
      let e = try #require(store.atlasMap().entries.first { $0.id == id })
      try store.moveMapEntries([e], dx: origin.x + dx - e.x, dy: origin.y - e.y)
    }
    let sizes = [anchor: CGSize(width: 500, height: 940), first: CGSize(width: 350, height: 270),
                 second: CGSize(width: 400, height: 390), obstacle: CGSize(width: 420, height: 610)]
    let baseline = try store.atlasMap().entries
    func preview() throws -> OrganizationPlan {
      try store.previewOverlap(anchor: anchor, neighbours: [first, second], sizes: sizes,
                               cameraOrigin: CGPoint(x: 7000, y: 900), zoom: 0.82)
    }
    let plan = try preview()
    #expect(plan.scope.presentationSizes == sizes.filter { $0.key != obstacle })
    #expect(plan.scope.cameraX == 7000 && plan.scope.cameraY == 900 && plan.scope.zoom == 0.82)
    #expect(Set(plan.edits.map(\.target)) == [first, second])
    var occupied = [CGRect(origin: origin, size: sizes[anchor]!),
                    CGRect(origin: CGPoint(x: origin.x + 536, y: origin.y), size: sizes[obstacle]!)]
    for edit in plan.edits {
      let rect = CGRect(x: try #require(edit.x), y: try #require(edit.y),
                        width: sizes[edit.target]!.width, height: sizes[edit.target]!.height)
      #expect(occupied.allSatisfy { !$0.intersects(rect) })
      occupied.append(rect)
    }
    #expect(try store.atlasMap().entries == baseline)
    let entry = try #require(baseline.first { $0.id == anchor })
    try store.moveMapEntries([entry], dx: 1, dy: 0)
    #expect(try store.organizationConflicts(plan.id).count == 2)
    #expect(throws: AtlasStoreError.self) { try store.applyOrganization(plan.id) }
    let changed = try store.atlasMap().entries
    #expect(changed.filter { $0.id != anchor } == baseline.filter { $0.id != anchor })
    try store.database.write { db in
      try db.execute(sql: "UPDATE placement SET reader_state_json=? WHERE id=?", arguments: [#"{"pinned":true}"#, first])
    }
    #expect(throws: AtlasStoreError.self) { try preview() }
  }

  @Test func explicitGrantSplitsOnlyIndependentOperationsAndCanBeRevoked() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let db = try AtlasStore(directory: root)
    let a = try freeze("A", db)
    let allowed = OrganizationAction.allCases
    let ids = Set(a.values)
    let pre = try db.organizationScope(placements: ids, allowed: allowed)
    try db.setOrganizationGrant(pre, actions: [.move, .relate])
    let s = try db.organizationScope(placements: ids, allowed: allowed)
    let hints = [
      OrganizationEdit(id: "m", action: .move, target: a["A03"]!, reason: "比较事件", peer: a["A02"]!),
      OrganizationEdit(id: "d", action: .removeEntrance, target: a["A05"]!, reason: "等待人审"),
      OrganizationEdit(
        id: "r", action: .relate, target: a["A01"]!, reason: "依赖尚未授权的修订", peer: a["A06"]!,
        relation: "related_to", requires: ["d"]),
    ]
    let edits = try db.layoutOrganizationIntents(hints, within: s)
    #expect(edits[0].x != nil && edits[0].y != nil)
    #expect(try db.layoutOrganizationIntents(hints, within: s) == edits)
    #expect(throws: AtlasStoreError.self) { try db.layoutOrganizationIntents(edits, within: s) }
    let p = try db.previewOrganization(s, edits: edits, title: "按授权拆分")
    let outcome = try db.applyAuthorizedOrganization(p.id)
    let applied = try #require(outcome.applied)
    let pending = try #require(outcome.pending)
    #expect(applied != pending)
    #expect(try db.applyAuthorizedOrganization(p.id) == outcome)
    let plans = try db.organizationPlans()
    #expect(plans.first { $0.id == applied }?.edits.map(\.id) == ["m"])
    #expect(plans.first { $0.id == pending }?.edits.map(\.id) == ["d", "r"])
    #expect(try db.atlasMap().entries.contains { $0.id == a["A05"]! })
    try db.setOrganizationGrant(nil)
    #expect(try db.organizationGrant() == nil)
    #expect(throws: AtlasStoreError.self) { try db.applyOrganization(pending) }
    #expect(try db.organizationPlans().first { $0.id == pending }?.status == "stale")
    #expect(try db.undoOrganization(applied).status == "rolled_back")
  }
  @Test func modelEnvelopeUsesOnlySelectedVersionedMaterialsAndRetainsOpenQuestions() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let db = try AtlasStore(directory: root)
    let b = try freeze("B", db)
    let s = try db.organizationScope(
      placements: [b["B-D2"]!, b["B-D3"]!, b["B-Q3"]!], allowed: [.relate])
    let sent = try OrganizationModelEnvelope.input(s)
    #expect(sent.contains(b["B-Q3"]!) && !sent.contains(b["B-Q2"]!))
    let op: [String: Any] = [
      "id": "r", "op": "create_relation", "target": b["B-D2"]!, "peer": b["B-D3"]!,
      "relation": "compares", "reason": "两条笔记分别说明安静与交流需求。",
    ]
    func response(_ operation: [String: Any]) throws -> String {
      let root: [String: Any] = [
        "schema_version": "organize-plan/1", "summary": "并列两种阅读需要", "operations": [operation],
        "coverage": ["两种需求均有来源"], "open_questions": ["谁来决定优先次序？"],
      ]
      return String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
    }
    let protected = try db.organizationScope(placements: Set(s.objects.map(\.id)), allowed: [.move, .relate],
                                             readOnlyPlacements: [b["B-D3"]!])
    #expect(throws: AtlasStoreError.self) { try OrganizationModelEnvelope.decode(response(op), within: protected) }
    #expect(throws: AtlasStoreError.self) {
      try db.previewOrganization(protected, edits: [.init(action: .move, target: b["B-D3"]!, reason: "越权", x: 12, y: 24)], title: "拒绝")
    }
    let move = try OrganizationModelEnvelope.decode(response(["id": "m", "op": "layout_intent", "target": b["B-D2"]!,
      "peer": b["B-D3"]!, "reason": "以只读材料作对照"]), within: protected)
    #expect(move.edits.count == 1)
    let derived = try OrganizationModelEnvelope.decode(response(op), within: s)
    let plan = try db.previewOrganization(
      s, edits: db.layoutOrganizationIntents(derived.edits, within: s), title: derived.summary,
      assessment: derived.assessment)
    #expect(plan.assessment?.openQuestions == ["谁来决定优先次序？"])
    var bad = op
    bad["peer"] = b["B-Q2"]!
    #expect(throws: AtlasStoreError.self) {
      try OrganizationModelEnvelope.decode(response(bad), within: s)
    }
    bad = op
    bad["x"] = 300
    #expect(throws: AtlasStoreError.self) {
      try OrganizationModelEnvelope.decode(response(bad), within: s)
    }
    #expect(try db.organizationPlans().count == 1)
  }
}
