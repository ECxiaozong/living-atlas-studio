import Foundation
import GRDB
import Testing

@testable import AtlasCore

@Suite struct ChatProjectionTests {
  @Test func previewApplyOriginUndoAndDependencies() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    func save(_ text: String) throws -> ChatArchiveSource {
      let p = try ChatArchiveParser.pasted(text, namespace: "项目自建验证")
      let r = try store.saveChatImport(p, selected: [p.conversations[0].id])
      return try #require(
        store.chatSources(archiveID: r.archiveID, selected: Set(r.completed)).first)
    }
    let one = try save("旋转后输入保留。进程结束后另行重建。")
    let two = try save("收藏记录需要长期存储。")
    let first = try ChatArchiveExcerpt.capture(
      one, range: (one.body as NSString).range(of: "旋转后输入保留。"))
    let second = try ChatArchiveExcerpt.capture(
      one, range: (one.body as NSString).range(of: "进程结束后另行重建。"))
    let third = try ChatArchiveExcerpt.capture(
      two, range: NSRange(location: 0, length: (two.body as NSString).length))
    _ = try store.chatReference(third)  // Older snapshots can be reused in a different evidence order.
    let items = [
      ChatProjectionItem(kind: .excerpt, title: "旋转", body: first.exact, sources: [first]),
      ChatProjectionItem(
        kind: .interpretation, title: "保存责任", body: "恢复输入和长期记录承担不同责任。", sources: [second, third]),
    ]
    #expect(throws: ChatImportError.self) {
      try store.proposeChatProjection(items, permittedVersionIDs: [one.id])
    }
    let plan = try store.proposeChatProjection(items, permittedVersionIDs: [one.id, two.id])
    #expect(try store.chatProjection(nodeID: plan.changes[0].nodeID) == nil)
    #expect(try store.atlasMap().entries.isEmpty)
    let applied = try store.applyChatProjection(plan.id)
    #expect(applied.status == "applied")
    #expect(try store.applyChatProjection(plan.id).changes.count == 2)
    #expect(
      try store.proposeChatProjection(items, permittedVersionIDs: [one.id, two.id]).id == plan.id)
    #expect(try store.atlasMap().entries.count == 2)
    let key = applied.changes[1].nodeID
    let fetched = try store.chatProjection(nodeID: key)
    let node = try #require(fetched)
    #expect(node.sources.count == 2)
    let ref = try store.chatProjectionReference(nodeID: key)
    #expect(try store.chatOrigins(referenceID: ref) == [second, third])
    let direct = try store.chatReference(first)
    #expect(try store.chatOrigins(referenceID: direct) == [first])
    try store.undoChatProjection(plan.id)
    try store.undoChatProjection(plan.id)
    #expect(try store.atlasMap().entries.isEmpty)
    #expect(try second.resolve(in: store).0.body == one.body)
    // A new explicit preview after reversal is separate; abandoning it leaves the archive intact.
    let abandoned = try store.proposeChatProjection(items, permittedVersionIDs: [one.id, two.id])
    try store.discardChatProjection(abandoned.id)
    #expect(throws: ChatImportError.self) { try store.applyChatProjection(abandoned.id) }
    let next = try store.proposeChatProjection(items, permittedVersionIDs: [one.id, two.id])
    _ = try store.applyChatProjection(next.id)
    let follow = try store.chatProjectionReference(nodeID: next.changes[0].nodeID)
    let run = try store.start(question: "在哪些条件下成立？")
    try store.database.write { db in
      try db.execute(
        sql:
          "INSERT INTO inquiry_reference(turn_id,reference_id,role,ordinal) VALUES(?,?,'actual_trigger',0)",
        arguments: [run.turnID, follow])
    }
    #expect(throws: ChatImportError.self) { try store.undoChatProjection(next.id) }
    #expect(try store.chatProjection(nodeID: next.changes[0].nodeID)?.title == "旋转")
    #expect(try store.chatOriginal(versionID: one.id) == one.body)
    #expect(
      try store.database.read { db in try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty
      })
  }
}
