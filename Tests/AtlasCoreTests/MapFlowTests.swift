import Foundation
import Testing

@testable import AtlasCore

@Suite struct MapFlowTests {
  @Test func branchedAtlasReopensAtFrozenDuplicateAndRestoresGroup() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    var writer: AtlasStore? = try AtlasStore(directory: dir)
    let childID: String
    let entryID: String
    let topicID: String
    let expectedX: Double
    do {
      let s = try #require(writer)
      let parent = try s.start(question: "如何恢复状态？")
      let body = "🌐e\u{301}。保留搜索词。保留搜索词。\n重新查询。"
      _ = try s.append(body, to: parent.id)
      let text = body as NSString
      let range = text.range(of: "保留搜索词。", options: .backwards)
      let offset = text.substring(to: range.location).unicodeScalars.count
      let ex = try AnswerExcerpt(runID: parent.id, body: body, start: offset, end: offset + 6)
      try s.saveDraft("为什么？", excerpt: ex)
      _ = try s.append("此后到达的内容。", to: parent.id)
      _ = try s.finish(parent.id, status: .completed)
      let child = try s.start(question: "为什么？", excerpt: ex)
      childID = child.id
      #expect(try s.loadDraft().text.isEmpty)
      _ = try s.append("保存用户输入。", to: child.id)
      let first = try s.finish(child.id, status: .completed)
      let second = try s.start(
        question: "结果如何恢复？",
        excerpt: AnswerExcerpt(
          runID: parent.id, body: body, start: body.unicodeScalars.count - 5,
          end: body.unicodeScalars.count))
      _ = try s.append("通过仓库查询。", to: second.id)
      let other = try s.finish(second.id, status: .completed)
      #expect(first.parentVersionID == other.parentVersionID)
      #expect(first.parentVersionID != (try s.run(parent.id)).versionID)
      #expect(try s.parentExcerpt(of: first)?.start == offset)
      #expect(try s.retry(first.id).parentAnswer == ex.quote)
      try s.relate(first, other, as: .compares, reason: "比较可以恢复的输入与需要重新查询的结果。")
      var map = try s.atlasMap()
      #expect(map.entries.count == 3)
      #expect(map.edges.filter(\.history).count == 2)
      #expect(map.edges.filter { !$0.history && !$0.directed }.count == 1)
      let entry = try #require(map.entries.first { $0.target == first.turnID })
      topicID = try s.addMapTopic("搜索")
      try s.addMapEntrance(entry, to: topicID)
      try s.addMapEntrance(entry, to: s.addMapTopic("状态恢复"))
      map = try s.atlasMap()
      #expect(map.entries.filter { $0.target == first.turnID }.count == 3)
      let group = Array(map.entries.prefix(2))
      entryID = group[0].id
      expectedX = group[0].x + 98
      try s.moveMapEntries(group, dx: 98, dy: -230)
      #expect(throws: (any Error).self) { try s.moveMapEntries(group, dx: 3, dy: 3) }
      let moved = try s.atlasMap()
      try s.removeMapEntries(moved.entries.filter { $0.id == entryID || $0.topic == topicID })
      #expect(try s.atlasMap().entries.count == 3)
    }
    writer = nil
    let reopened = try AtlasStore(directory: dir)
    #expect(try reopened.parentExcerpt(of: reopened.run(childID))?.quote == "保留搜索词。")
    #expect(try reopened.atlasMap().entries.count == 3)
    try reopened.replayMapEdit(redo: false)
    #expect(try reopened.atlasMap().entries.first { $0.id == entryID }?.x == expectedX)
    try reopened.replayMapEdit(redo: false)
    #expect(try reopened.atlasMap().entries.first { $0.id == entryID }?.x == expectedX - 98)
    try reopened.replayMapEdit(redo: true)
    try reopened.replayMapEdit(redo: true)
    #expect(try reopened.atlasMap().entries.allSatisfy { $0.topic != topicID })
  }
}

extension MapFlowTests {
  @Test func budgetFailurePreservesDraftAndManifestMatchesActualBytes() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let s = try AtlasStore(directory: dir)
    let model = try ProviderProfile(address: "https://api.deepseek.com", model: "deepseek-flash")
    let root = try s.start(question: "原问题")
    _ = try s.append("甲段。乙段。", to: root.id)
    _ = try s.finish(root.id, status: .completed)
    let selected = try AnswerExcerpt(runID: root.id, body: "甲段。乙段。", start: 3, end: 6)
    try s.saveDraft("区分两者？", excerpt: selected)
    try s.setContextSettings(.init(includePath: false, inputBudget: 1))
    #expect(throws: (any Error).self) {
      try s.start(question: "区分两者？", excerpt: selected, requestProfile: model)
    }
    #expect(try s.runs().count == 1)
    #expect(try s.loadDraft().excerpt == selected)
    try s.setContextSettings(.init(includePath: false, inputBudget: 16000))
    let run = try s.start(question: "区分两者？", excerpt: selected, requestProfile: model)
    #expect(
      try s.frozenBody(for: run.id)
        == model.prepare(
          question: run.question, materials: [.history("乙段。")], maxOutputTokens: 4000, task: .selection
        ).body)
    #expect(try s.frozenProfile(for: run.id) == model)
    let manifest = try #require(try s.materialManifest(run.id))
    #expect(manifest.contains("乙段。"))
    #expect(!manifest.contains("甲段。"))
  }

  /// Builds a review copy only from the checked R1 sample, using clearly identified recorded output.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R2_REVIEW_COPY"] != nil))
  func prepareReviewCopy() throws {
    let path = try #require(ProcessInfo.processInfo.environment["ATLAS_R2_REVIEW_COPY"])
    let store = try AtlasStore(directory: URL(fileURLWithPath: path))
    let parent = try store.run("f4219be2-fb1a-4dbc-8c91-8ce1f7629ea4")
    let questions = ["哪些输入值得保存？", "为什么只恢复查询条件？"]
    let profile = try ProviderProfile(address: "http://127.0.0.1:1", model: "历史材料回放")
    let qs = [(45, 82), (171, 207)]
    var children: [AtlasRun] = []
    for (index, pos) in qs.enumerated() {
      let excerpt = try AnswerExcerpt(
        runID: parent.id, body: parent.answer, start: pos.0, end: pos.1)
      let child = try store.start(
        question: questions[index], excerpt: excerpt, provider: "录制样本回放", model: profile.model,
        requestProfile: profile)
      _ = try store.append(excerpt.quote!, to: child.id)
      children.append(try store.finish(child.id, status: .completed))
    }
    try store.relate(
      children[0], children[1], as: .compares, reason: "两条分支都谈恢复。用户输入可以保存，查询结果要重新取得。")
    let map = try store.atlasMap()
    let e = try #require(map.entries.first { $0.target == children[0].turnID })
    for name in ["状态恢复", "搜索体验"] { try store.addMapEntrance(e, to: store.addMapTopic(name)) }
    #expect(try store.atlasMap().entries.filter { $0.target == e.target }.count == 3)
  }
}
