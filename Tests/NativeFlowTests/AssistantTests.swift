import AppKit
import AtlasCore
import Testing
@testable import LivingAtlas

@MainActor struct AssistantTests {
  private func sample(_ store: AtlasStore, at point: CGPoint = .zero) throws -> AtlasStore.OrganizationChoice {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let file = root.appendingPathComponent("验证/R7数据携带/状态恢复笔记-版本1.md")
    let data = try Data(contentsOf: file)
    let blocks = try WrittenMarkdown.parse(String(decoding: data, as: UTF8.self)).blocks.map(\.content)
    let item = try store.importMarkdown(from: file, original: data, blocks: blocks, canvasOrigin: point)
    return try #require(try store.organizationChoices().first { $0.targetID == item.id })
  }
  @Test func resolveArticleAndMoveOneEntranceWithUndo() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let a = try sample(store)
    let parsed = try #require(AssistantIntent.local("请帮我打开《状态恢复笔记》"))
    #expect(AssistantIntent.matches(parsed.object, in: try store.organizationChoices(), current: []).map(\.id) == [a.id])
    let b = try sample(store, at: CGPoint(x: 1800, y: 900))
    let choices = try store.organizationChoices()
    #expect(AssistantIntent.matches(parsed.object, in: choices, current: []).count == 2)
    #expect(AssistantIntent.matches("这篇文章", in: choices, current: [b.id]).map(\.id) == [b.id])
    #expect(AssistantIntent.matches("不存在的笔记", in: choices, current: []).isEmpty)
    let move = try #require(AssistantIntent.local("把这个节点移到《状态恢复笔记》的下面"))
    #expect(move.position == .below)
    #expect(AssistantIntent.matches(try #require(move.relativeTo), in: choices, current: []).count == 2)
    #expect(AssistantIntent.local("不要把这个节点移到另一个下面") == nil)
    let original = try store.atlasMap().entries
    let batch = try #require(try store.moveEntrance(a.id, relativeTo: b.id, position: .below))
    let after = try store.atlasMap().entries
    let peer = try #require(original.first { $0.id == b.id })
    let moved = try #require(after.first { $0.id == a.id })
    #expect(moved.x == peer.x && moved.y == CanvasFootprint.reserved(peer).maxY + CanvasFootprint.rowGap)
    #expect(original.filter { $0.id != a.id } == after.filter { $0.id != a.id })
    #expect(try store.moveEntrance(a.id, relativeTo: b.id, position: .below) == nil)
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: "unrelated") == false)
    #expect(try store.atlasMap().entries == after)
    try store.replayMapEdit(redo: false, expectedBatchID: batch)
    #expect(try store.atlasMap().entries == original)
    try store.replayMapEdit(redo: true, expectedBatchID: batch)
    #expect(try store.atlasMap().entries == after)
    #expect(throws: (any Error).self) { try store.moveEntrance(b.id, relativeTo: b.id, position: .above) }
    let c = try sample(store, at: CGPoint(x: 4200, y: 2400))
    let occupied = try store.atlasMap().entries
    #expect(throws: (any Error).self) { try store.moveEntrance(c.id, relativeTo: b.id, position: .below) }
    #expect(try store.atlasMap().entries == occupied)
    let result = try await assistantOrganizationPreview(store: store, choice: a) { scope in
      try #require(scope.objects.map(\.id) == [a.id])
      #expect(scope.objects[0].body.contains("ViewModel"))
      return try OrganizationModelEnvelope.decode("""
        {"schema_version":"organize-plan/1","summary":"保存查询条件，再读取结果","operations":[],"coverage":["区分进程状态与业务数据"],"open_questions":[]}
        """, within: scope)
    }
    #expect(result.detail.contains("查询条件") && result.plan == nil)
    #expect(try store.writing(id: a.targetID).currentVersionID == a.versionID)
  }

  @Test func revisionIsOnlyAppliedAfterReviewAndCanBeRolledBack() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let original = "保存筛选条件，稍后恢复。"
    let updated = "保存查询与筛选条件，恢复时重新取回结果。"
    let note = try store.publishWriting(store.createWriting(.idea, initialText: original),
      blocks: WrittenMarkdown.parse(original).blocks.map(\.content))
    let choice = try #require(try store.organizationChoices().first { $0.targetID == note.id })
    let result = try await assistantOrganizationPreview(store: store, choice: choice) { scope in
      try OrganizationModelEnvelope.decode("""
      {"schema_version":"organize-plan/1","summary":"区分条件与结果","operations":[{"id":"one","op":"revise_node","target":"\(choice.id)","reason":"说明哪些信息用于恢复","body":"\(updated)"}],"coverage":[],"open_questions":[]}
      """, within: scope)
    }
    let plan = try #require(result.plan)
    #expect(try store.writing(id: note.id).currentVersionID == note.currentVersionID)
    _ = try store.applyOrganization(plan.id)
    #expect(try store.writingVersions(store.writing(id: note.id)).first?.body == updated)
    _ = try store.undoOrganization(plan.id)
    let restored = try store.writing(id: note.id)
    #expect(try store.writingVersions(restored).first(where: { $0.id == restored.currentVersionID })?.body == original)
  }
  @Test func currentArticleIsScopedToVisibleVersionAndActiveWorkspace() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(dir.appendingPathComponent("A"), creating: true)
    let store = try #require(session.store)
    let a = try sample(store)
    let b = try sample(store, at: CGPoint(x: 1800, y: 900))
    let choices = try store.organizationChoices()
    session.area = .notes
    session.assistantNote = (a.targetID, a.versionID)
    #expect(session.assistantContext(in: choices, referringTo: "这篇文章") == [a.id])
    session.assistantNote = (a.targetID, "another-version")
    #expect(session.assistantContext(in: choices, referringTo: "这篇文章").isEmpty)
    session.area = .overview
    session.assistantSelectedEntrances = [b.id]
    #expect(session.assistantContext(in: choices, referringTo: "这个节点") == [b.id])
    try session.open(dir.appendingPathComponent("B"), creating: true)
    #expect(session.assistantSelectedEntrances.isEmpty && session.assistantNote.id == nil)
  }

  @Test func modelCannotChooseAnUnmentionedMaterialOrRunAnUnknownAction() throws {
    let phrase = "能把《甲》挪到《乙》的右侧吗"
    let valid = #"{"action":"move","object":"甲","relativeTo":"乙","position":"right"}"#
    #expect(try AssistantIntent.decoded(valid, phrase: phrase).position == .right)
    #expect(throws: (any Error).self) { try AssistantIntent.decoded(valid, phrase: "打开甲") }
    #expect(throws: (any Error).self) { try AssistantIntent.decoded(#"{"action":"delete","object":"甲"}"#, phrase: phrase) }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_ASSISTANT_LIVE"] == "1"))
  func liveCLIUnderstandsNavigationAndOrganizesOnlyTheSample() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(dir, creating: true)
    let store = try #require(session.store)
    let choice = try sample(store)
    let model = try await CodexCLI.inspect()
    try session.saveProfile(ProviderProfile(codexModel: model))
    let phrase = "带我去看一下状态恢复笔记"
    let raw = try await session.interpretRequest(phrase, instruction: AssistantIntent.instruction)
    print("公开样本的意图解析：" + raw)
    let parsed = try AssistantIntent.decoded(raw, phrase: phrase)
    #expect(parsed.action == .open)
    #expect(AssistantIntent.matches(parsed.object, in: [choice], current: []).count == 1)
    let result = try await assistantOrganizationPreview(store: store, choice: choice, generate: session.organizeArticle)
    #expect(result.detail.contains("查询") || result.detail.contains("恢复"))
    #expect(try store.writing(id: choice.targetID).currentVersionID == choice.versionID)
  }
}
