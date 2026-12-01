import Foundation
import GRDB
import Testing

@testable import AtlasCore

@Suite struct CanvasQuestionTests {
  @Test func offlineQuestionsBranchEditRelateAndRestoreWithoutGeneration() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root.appendingPathComponent("项目"))
    let first = try store.editCanvasQuestion(store.beginCanvasQuestion(x: 40, y: 35), text: "离线研究的问题")
    let parent = try store.keepCanvasQuestion(first)
    #expect(try store.keepCanvasQuestion(first).id == parent.id)
    let parentEntry = "map.content." + parent.id
    let original = try #require(parent.currentVersionID)
    let reference = try store.referenceWriting(parent)
    let next = try store.beginCanvasQuestion(x: 400, y: 40, sourcePlacementID: parentEntry, reference: reference)
    let child = try store.keepCanvasQuestion(store.editCanvasQuestion(next, text: "怎样核对保存的依据？"))
    let childVersion = try #require(child.currentVersionID)
    let childEntry = "map.content." + child.id
    try store.relate(.writing(id: parent.id, version: original), .writing(id: child.id, version: childVersion),
                     as: .compares, reason: "比较两个问题", entrances: (parentEntry, childEntry))
    let draft = try store.saveWritingDraft(parent, body: "离线研究的第二版")
    let revised = try store.publishWriting(draft, blocks: [.init(kind:"paragraph", start:0, end:"离线研究的第二版".unicodeScalars.count, text:"离线研究的第二版", images:[])])
    #expect(try store.writingVersions(revised).count == 2)
    let updatedMap = try store.atlasMap()
    let placement = try #require(updatedMap.entries.first { $0.id == childEntry })
    try store.moveMapEntries([placement], dx: 75, dy: 22)
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().entries == updatedMap.entries)
    let index = try AtlasSearchIndex(store: store)
    _ = try index.rebuild()
    let hits = try index.matches("离线研究")
    #expect(!hits.isEmpty)
    let archive = root.appendingPathComponent("离线.atlas")
    _ = try store.exportProject(to: archive)
    let target = root.appendingPathComponent("恢复")
    _ = try AtlasStore.restoreProject(from: archive, to: target)
    let restored = try AtlasStore(directory: target)
    #expect(try restored.runs().isEmpty)
    #expect(try restored.canvasDrafts().isEmpty)
    let map = try restored.atlasMap()
    #expect(map.entries == updatedMap.entries)
    #expect(map.edges.contains { $0.history && $0.fromVersion == original && $0.to == child.id })
    #expect(map.edges.contains { !$0.history && $0.explanation == "比较两个问题" })
  }

  @Test func followUpBindsShortSelectionToItsOriginalQuestionAndAnswer() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let profile = try ProviderProfile(address: "http://localhost:8765", model: "test")
    let parentQuestion = "什么是快乐星球？"
    let parent = try store.start(question: parentQuestion)
    let prefix = "🌎 如果你指的是某部作品或网络梗，这里没有提供出处，"
    let quote = "还不能确定"
    let original = prefix + quote + "。"
    _ = try store.append(original, to: parent.id)
    let excerpt = try AnswerExcerpt(runID: parent.id, body: original,
      start: prefix.unicodeScalars.count, end: (prefix + quote).unicodeScalars.count)
    func ask() throws -> AtlasRun {
      let draft = try store.beginCanvasQuestion(x: 10, y: 20, excerpt: excerpt)
      let edited = try store.editCanvasQuestion(draft, text: "为什么不能确定？")
      return try store.start(question: edited.text, referenceID: edited.referenceID,
        requestProfile: profile, canvas: edited)
    }
    let child = try ask()
    _ = try store.append("不属于当时的回答", to: parent.id)
    let frozen = try store.frozenBody(for: child.id)
    let wire = try #require(JSONSerialization.jsonObject(with: frozen) as? [String: Any])
    let messages = try #require(wire["messages"] as? [[String: String]])
    let contents = messages.dropFirst().compactMap { $0["content"] }
    #expect(contents.count == 4)
    #expect(zip(contents, [parentQuestion, original, quote, "为什么不能确定？"]).allSatisfy { $0.hasSuffix($1) })
    #expect(messages.dropFirst().compactMap { $0["role"] } == ["user", "assistant", "user", "user"])
    #expect(try store.parentExcerpt(of: child)?.quote == quote)
    let manifest = try #require(try store.materialManifest(child.id))
    let records = try #require(JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? [String: Any])
    let materials = try #require(records["materials"] as? [[String: Any]])
    let versionIDs = Set(materials.compactMap { ($0["source"] as? [String: Any])?["version_id"] as? String })
    let labels = try store.materialVersionLabels(versionIDs)
    #expect(!versionIDs.isEmpty && Set(labels.keys) == versionIDs)
    #expect(labels.values.allSatisfy { $0.contains("版本 ") })
    try store.setContextSettings(.init(includePath: false))
    let selectionOnly = try store.frozenBody(for: ask().id)
    #expect(!String(decoding: selectionOnly, as: UTF8.self).contains(parentQuestion))
    #expect(!String(decoding: selectionOnly, as: UTF8.self).contains(prefix))
  }

  @Test func oldScopeAndFrozenRetriesCannotExpandAuthorization() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let profile = try ProviderProfile(address: "http://localhost:8750", model: "test")
    let parent = try store.start(question: "母问题仅在直接语境中可见")
    _ = try store.append("上下文中的选段。", to: parent.id)
    _ = try store.finish(parent.id, status: .completed)
    let child = try store.start(question: "解释这段", excerpt: AnswerExcerpt(runID: parent.id,
      body: "上下文中的选段。", start: 5, end: 7), requestProfile: profile)
    _ = try store.finish(child.id, status: .cancelled)
    let old = try JSONDecoder().decode(ContextSettings.self, from: Data(#"{"inputBudget":16000,"includePath":false}"#.utf8))
    #expect(old.scope == .selection)
    try store.setContextSettings(old)
    #expect(throws: (any Error).self) { try store.retry(child.id, requestProfile: profile) }
    let scoped = try store.retry(child.id, requestProfile: profile, reusingContext: false)
    let body = try store.frozenBody(for: scoped.id)
    #expect(!String(decoding: body, as: UTF8.self).contains(parent.question))
    _ = try store.finish(scoped.id, status: .cancelled)
    try store.setContextSettings(old)
    let same = try store.retry(scoped.id, requestProfile: profile)
    #expect(try store.frozenBody(for: same.id) == body)
  }

  @Test func legacyCLIRetryRequiresExplicitRebuildWhenOuterInputIsMissing() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let profile = try ProviderProfile(codexModel: "example")
    let old = try store.start(question: "解释这句", requestProfile: profile)
    _ = try store.finish(old.id, status: .cancelled)
    try store.database.write { db in
      try db.execute(sql: "UPDATE generation_run SET config_json=json_remove(config_json,'$.cli_input') WHERE id=?", arguments: [old.id])
    }
    #expect(throws: (any Error).self) { try store.retry(old.id, requestProfile: profile) }
    #expect(try store.runs().count == 1)
    let fresh = try store.retry(old.id, requestProfile: profile, reusingContext: false)
    #expect(try store.frozenCLIInput(for: fresh.id) != nil)
  }

  @Test func historicalMarkdownSelectionAndDraftCommitTogether() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    func publish(_ item: WritingItem, _ text: String) throws -> WritingItem {
      try store.publishWriting(store.saveWritingDraft(item, body: text), blocks: [
        WrittenBlock(kind: "paragraph", start: 0, end: text.unicodeScalars.count, text: text)
      ])
    }
    let doc = try publish(store.createWriting(.markdown), "🗺旧版原句。")
    let v1 = try #require(doc.currentVersionID)
    let latest = try publish(doc, "新版材料。")
    let selection = WritingSelection(block: 0, start: 1, end: 5, quote: "旧版原句")
    let draft = try store.beginCanvasQuestion(x: 20, y: 35, markdown: (v1, [selection]))
    let ref = try #require(draft.referenceID)
    let info = try #require(try store.writingSourceInfo(ref))
    #expect(info.versionID == v1 && info.ordinal == 1)
    #expect(draft.quote == selection.quote && info.versionID != latest.currentVersionID)
    func referenceCount() throws -> Int {
      try store.database.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM reference_snapshot") ?? 0 }
    }
    let before = try referenceCount()
    let invalid = WritingSelection(block: 1, start: 0, end: 2, quote: "缺段")
    #expect(throws: (any Error).self) {
      try store.beginCanvasQuestion(x: 20, y: 35, markdown: (v1, [selection, invalid]))
    }
    #expect(try referenceCount() == before)
    #expect(try store.canvasDrafts() == [draft])
  }
  @Test func frozenDuringStreaming_commitsOnceAtWorldPosition() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let excerpt: AnswerExcerpt
    var draft: CanvasQuestionDraft
    let other: CanvasQuestionDraft
    do {
      let store = try AtlasStore(directory: dir)
      let parent = try store.start(question: "如何恢复状态？")
      let body = "甲。原句。"
      _ = try store.append(body, to: parent.id)
      let source = try #require(store.atlasMap().entries.first)
      excerpt = try AnswerExcerpt(runID: parent.id, body: body, start: 2, end: 5)
      draft = try store.beginCanvasQuestion(
        x: -520, y: 420, sourcePlacementID: source.id, excerpt: excerpt)
      #expect(try store.referenceQuote(#require(draft.referenceID)) == "原句。")
      _ = try store.append("后来新增。", to: parent.id)
      _ = try store.finish(parent.id, status: .completed)
      other = try store.beginCanvasQuestion(x: 120, y: -60)
      draft = try store.editCanvasQuestion(draft, text: "为什么？")
    }
    let store2 = try AtlasStore(directory: dir)
    #expect(try store2.canvasDrafts().contains(draft))
    let profile = try ProviderProfile(address: "https://api.deepseek.com", model: "deepseek-flash")
    try store2.setContextSettings(.init(includePath: false, inputBudget: 1))
    #expect(throws: (any Error).self) {
      try store2.start(
        question: draft.text, referenceID: draft.referenceID, requestProfile: profile, canvas: draft
      )
    }
    #expect(try store2.canvasDrafts().contains(draft))
    #expect(try store2.runs().count == 1)
    try store2.setContextSettings(.init(includePath: false, inputBudget: 16000))
    let run = try store2.start(
      question: draft.text, referenceID: draft.referenceID, requestProfile: profile, canvas: draft)
    #expect(
      try store2.start(
        question: draft.text, referenceID: draft.referenceID, requestProfile: profile, canvas: draft
      ).id == run.id)
    #expect(try store2.canvasDrafts() == [other])
    #expect(try store2.parentExcerpt(of: run) == excerpt)
    let entry = try #require(store2.atlasMap().entries.first { $0.target == run.turnID })
    #expect(entry.x == -520 && entry.y == 420 && entry.expanded)
    #expect(try store2.atlasMap().entries.count == 2)
    try store2.resizeMapEntry(entry, width: 543, height: 354)
    #expect(try store2.atlasMap().entries.first { $0.id == entry.id }?.readingWidth == 543)
    try store2.replayMapEdit(redo: false)
    #expect(try store2.atlasMap().entries.first { $0.id == entry.id } == entry)
  }
}
