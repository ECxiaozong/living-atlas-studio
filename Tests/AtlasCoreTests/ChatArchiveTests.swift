import Foundation
import GRDB
import Testing

@testable import AtlasCore

@Suite struct ChatArchiveTests {
  private var samples: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("首版设计原型/资料/样本")
  }

  @Test func selectedZIPAndIncrementKeepImmutableVersionsAndOriginalMembers() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var store: AtlasStore? = try AtlasStore(directory: root)
    let file = samples.appendingPathComponent("聊天导出样本.zip")
    let preview = try ChatArchiveParser.preview(file: file, namespace: "项目合成材料")
    #expect(preview.conversations.count == 2)
    #expect(
      preview.diagnostics.count == 1 && preview.diagnostics[0].contains("conversations-003.json"))
    let c = try #require(preview.conversations.first(where: { $0.externalID == "state-01" }))
    #expect(c.branchCount == 1 && c.messages.count == 5)
    let receipt = try store!.saveChatImport(preview, selected: [c.id])
    #expect(receipt.changes.new == 5 && receipt.changedVersionIDs.count == 5)
    let sources = try store!.chatSources(
      archiveID: receipt.archiveID, selected: Set(preview.conversations.map(\.id)))
    #expect(sources.map(\.externalID) == ["m1", "m2", "m3", "m4", "m5"])
    let saved = try #require(sources.first(where: { $0.externalID == "m4" }))
    #expect(saved.parent == "m3" && saved.location.member == "export/conversations-001.json")
    #expect(UUID(uuidString: saved.messageID) != nil)
    let original = try store!.chatOriginal(versionID: saved.id)
    #expect(original.contains("对照每次启动的进程标识"))
    let whole = try ChatArchiveExcerpt.capture(
      saved, range: NSRange(location: 0, length: (saved.body as NSString).length))
    let again = try store!.saveChatImport(preview, selected: [c.id])
    #expect(
      again.archiveID == receipt.archiveID && again.changes.unchanged == 5
        && again.changedVersionIDs.isEmpty)
    let update = try ChatArchiveParser.preview(
      file: samples.appendingPathComponent("conversations-update.json"), namespace: "项目合成材料")
    let predicted = try #require(store!.chatImportChanges(update)[c.id])
    #expect(predicted.new == 1 && predicted.changed == 1 && predicted.unchanged == 4)
    let up = try store!.saveChatImport(update, selected: [c.id])
    #expect(up.changedVersionIDs.count == 2)
    let updated = try store!.chatSources(archiveID: up.archiveID, selected: [c.id])
    let m4 = try #require(updated.first(where: { $0.externalID == "m4" }))
    let m6 = try #require(updated.first(where: { $0.externalID == "m6" }))
    #expect(m4.version == 2 && m4.body.contains("时区") && m6.timestamp == nil)
    store = nil
    let reopened = try AtlasStore(directory: root)
    #expect(try reopened.chatArchives().count == 2)
    #expect(try reopened.reopenChatArchive(receipt.archiveID).sha256 == preview.sha256)
    #expect(try reopened.chatOriginal(versionID: saved.id) == original)
    #expect(try whole.resolve(in: reopened).0.id == saved.id)
    #expect(
      try reopened.chatSources(archiveID: receipt.archiveID, selected: [c.id]).first(where: {
        $0.externalID == "m4"
      })?.version == 1)
    #expect(try reopened.saveChatImport(preview, selected: [c.id]).changedVersionIDs.isEmpty)
    #expect(try reopened.chatSource(versionID: m4.id).body.contains("时区"))
    let index = try AtlasSearchIndex(store: reopened)
    var archive = AtlasSearchScope(permittedObjects: [saved.messageID])
    archive.kinds = [.message]
    let latest = try index.matches("时区", scope: archive)
    #expect(latest.map(\.versionID) == [m4.id])
    archive.includeHistory = true
    let historical = try index.matches("对照每次启动的进程标识", scope: archive)
    let oldHit = try #require(historical.first { $0.versionID == saved.id })
    #expect(try reopened.searchSource(oldHit, scope: archive).fullText == saved.body)
    let oldReference = try reopened.chatReference(whole)
    let profile = try ProviderProfile(address: "https://example.invalid", model: "import-test")
    let followup = try reopened.start(
      question: "旧消息建议怎样对照进程？", referenceID: oldReference, requestProfile: profile)
    let packet = try reopened.frozenBody(for: followup.id)
    let request = String(decoding: packet, as: UTF8.self)
    #expect(request.contains(saved.body))
    #expect(!request.contains(m4.body))
    #expect(try whole.resolve(in: reopened).0.id == saved.id)
    let other = try ChatArchiveParser.preview(file: file, namespace: "另一合成来源")
    #expect(try reopened.chatImportChanges(other).values.map(\.new).reduce(0, +) == 7)
    let check = try reopened.database.read { db in
      try String.fetchAll(db, sql: "PRAGMA foreign_key_check")
    }
    #expect(check.isEmpty)
  }

  @Test func cancellationCommitsCompletedUnitsAndReopensSelectedScope() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var store: AtlasStore? = try AtlasStore(directory: root)
    let p = try ChatArchiveParser.preview(
      file: samples.appendingPathComponent("conversations.json"), namespace: "中断合成样本")
    final class Stop: @unchecked Sendable {
      private let lock = NSLock()
      private var flag = false
      func mark() { lock.withLock { flag = true } }
      func check() -> Bool { lock.withLock { flag } }
    }
    let stop = Stop()
    let scope = Set(p.conversations.map(\.id))
    let partial = try store!.saveChatImport(
      p, selected: scope, cancelled: { stop.check() }, progress: { _, _ in stop.mark() })
    #expect(partial.completed.count == 1 && partial.pending.count == 1)
    store = nil
    let restored = try AtlasStore(directory: root)
    let a = try #require(restored.chatArchives().first)
    #expect(a.status == "partial" && a.savedConversations == 1 && Set(a.selection) == scope)
    let complete = try restored.saveChatImport(
      restored.reopenChatArchive(a.id), selected: Set(a.selection))
    #expect(
      complete.pending.isEmpty && complete.changes.new == 2 && complete.changes.unchanged == 5)
  }

  @Test func textIsExactAndUnknownFieldsSurviveOriginalLookup() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let input = "A😀e\u{0301}中\r\n下一行"
    let pasted = try ChatArchiveParser.pasted(input, namespace: "笔记")
    let one = pasted.conversations[0]
    let receipt = try store.saveChatImport(pasted, selected: [one.id])
    let source = try #require(
      store.chatSources(archiveID: receipt.archiveID, selected: [one.id]).first)
    #expect(source.role == "unknown" && source.timestamp == nil && source.body.contains("中\n"))
    let range = NSRange(location: 1, length: 4)
    let part = try ChatArchiveExcerpt.capture(source, range: range)
    let resolved = try part.resolve(in: store)
    #expect(part.start == 1 && part.end == 4 && resolved.1 == range)
    #expect(throws: ChatImportError.self) {
      try ChatArchiveExcerpt.capture(source, range: NSRange(location: 1, length: 1))
    }
    #expect(try store.chatOriginal(versionID: source.id) == input)
    let similar = try ChatArchiveParser.pasted(input + "。", namespace: "笔记")
    #expect(try store.chatImportChanges(similar)[similar.conversations[0].id]?.new == 1)
    let raw =
      #"{"id":"x","mapping":{"a~/b":{"message":{"id":"s","author":{"role":"custom"},"content":{"parts":["quote",{"content_type":"image_asset_pointer","asset_pointer":"absent.png"}]},"extension":{"flag":"keep"}}}}}"#
    let json = try ChatArchiveParser.preview(
      bytes: Data(raw.utf8), filename: "other-shape.json", namespace: "边界")
    let rr = try store.saveChatImport(json, selected: [json.conversations[0].id])
    let m = try #require(
      store.chatSources(archiveID: rr.archiveID, selected: Set(rr.completed)).first)
    #expect(
      m.role == "unknown" && m.rawRole == "custom" && m.parts.last?.status == "unavailable"
        && m.location.pointer.contains("a~0~1b"))
    #expect(try store.chatOriginal(versionID: m.id).contains("keep"))
  }
  @Test func directorySnapshotsKeepMembersAndAttachmentsAndReopen() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("selected/export")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let fixture =
      #"{"id":"x","title":"目录样本","mapping":{"m":{"message":{"id":"m","create_time":"2026-11-15T08:41:12.123Z","author":{"role":"assistant"},"content":{"parts":["证据",{"content_type":"image_asset_pointer","asset_pointer":"part.png"}]}}}}}"#
    let img = Data([0, 1, 3, 255, 10])
    try Data(fixture.utf8).write(to: folder.appendingPathComponent("part-1.json"))
    try img.write(to: folder.appendingPathComponent("part.png"))
    try Data(#"{"optional":"keep"}"#.utf8).write(
      to: folder.appendingPathComponent("extension.json"))
    let selected = folder.deletingLastPathComponent()
    let p = try ChatArchiveParser.preview(file: selected, namespace: "目录验证")
    #expect(p.diagnostics.contains(where: { $0.contains("extension.json") }))
    #expect(try ChatArchiveParser.preview(file: selected, namespace: "目录验证").sha256 == p.sha256)
    let store = try AtlasStore(directory: root.appendingPathComponent("Atlas"))
    let r = try store.saveChatImport(p, selected: [p.conversations[0].id])
    let list = try store.chatSources(archiveID: r.archiveID, selected: Set(r.completed))
    let message = try #require(list.first)
    #expect(
      message.parts.last?.archiveMember == "export/part.png"
        && message.parts.last?.attachmentSHA256 == atlasHash(img))
    #expect(message.timestamp == "2026-11-15T08:41:12.123Z")
    try FileManager.default.removeItem(at: folder)
    #expect(try store.chatOriginal(versionID: message.id).contains("part.png"))
    #expect(try store.reopenChatArchive(r.archiveID).sha256 == p.sha256)
  }

}
