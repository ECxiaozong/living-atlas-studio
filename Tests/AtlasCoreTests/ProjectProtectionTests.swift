import Foundation
import GRDB
import PDFKit
import Testing

@testable import AtlasCore

@Suite struct ProjectProtectionTests {
  private let root: URL
  private let sample: URL
  init() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("验证/R3原生写作/样本 Atlas")
  }
  private func workspace() throws -> AtlasStore {
    let to = root.appendingPathComponent("写作")
    try FileManager.default.copyItem(at: sample, to: to)
    return try AtlasStore(directory: to)
  }
  @Test func snapshotWhileWritingReopensAsAnIndependentInterruptedCopy() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let s = try workspace()
    let out = root.appendingPathComponent("Archive.latlas")
    let chat = try ChatArchiveParser.pasted("用户：我保存哪一条？\n助手：先保留依据。", namespace: "fixture")
    let selected = Set(chat.conversations.map(\.id))
    let receipt = try s.saveChatImport(chat, selected: selected)
    let source = try #require(s.chatSources(archiveID: receipt.archiveID, selected: selected).first)
    let active = try s.start(question: "尚未结束")
    _ = try s.append("已持久化的首段", to: active.id)
    let before = try s.atlasMap().entries
    try s.moveMapEntries(Array(before.prefix(2)), dx: 35, dy: 14)
    let positions = try s.atlasMap().entries
    let original = s.workspaceID
    let assets = try s.projectArchiveSummary()
    try s.database.write { db in
      try db.execute(
        sql:
          "INSERT INTO workspace_settings VALUES('cli.auth.probe','\"fixture-device-only-token\"',1,'now')"
      )
    }
    var later: String?
    let exported = try s.exportProject(to: out) { stage in
      if stage == CoreL10n.Status.校验附件("1", String(assets.assets)), later == nil {
        later = try s.start(question: "快照之后才有的问题").id
        _ = try s.append("后续段", to: active.id)
      }
    }
    #expect(exported.assets == assets.assets && exported.originalArchives == 1)
    let zip = try ChatExportZIP(Data(contentsOf: out))
    let dbMember = try #require(zip.members.first(where: { $0.name == "workspace.sqlite" }))
    #expect(try zip.bytes(dbMember).range(of: Data("fixture-device-only-token".utf8)) == nil)
    let dest = root.appendingPathComponent("恢复副本")
    let id = try AtlasStore.restoreProject(from: out, to: dest)
    defer { try? AtlasSearchIndex.removeCache(for: dest, workspaceID: id) }
    let restored = try AtlasStore(directory: dest)
    #expect(try restored.atlasMap().entries == positions)
    #expect(id != original && id == restored.workspaceID)
    #expect(try restored.run(active.id).status == .interrupted)
    #expect(try restored.run(active.id).answer == "已持久化的首段")
    #expect(try restored.runs().allSatisfy { $0.id != later })
    #expect(try restored.chatOriginal(versionID: source.id) == s.chatOriginal(versionID: source.id))
    #expect(try restored.readViewState(Bool.self, key: "restore.needs-model-confirmation") == true)
    #expect(
      try restored.database.read { db in
        try String.fetchOne(db, sql: "SELECT origin_workspace_id FROM workspace")
      } == original)
    let md = try #require(restored.writings().first(where: { $0.kind == .markdown }))
    #expect(try restored.writingVersions(md).count == 2)
    let surface = try #require(restored.inkSurfaces(document: md.id).first)
    #expect(try restored.inkPaths(surface: surface.id).count == 1)
    #expect(try restored.snapshotData(surface) == s.snapshotData(surface))
    #expect(try s.run(active.id).answer == "已持久化的首段后续段")
    if let path = ProcessInfo.processInfo.environment["ATLAS_R7_REVIEW"] {
      let folder = URL(fileURLWithPath: path, isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try FileManager.default.copyItem(
        at: out, to: folder.appendingPathComponent("混合材料恢复样本.latlas"))
      let versions = try restored.exportVersions()
      try restored.exportContent(
        try #require(versions.first(where: { $0.isPDF })),
        to: folder.appendingPathComponent("阅读批注副本.pdf"))
      try restored.exportContent(
        try #require(
          versions.first(where: { $0.kind == .document && !$0.isPDF && $0.ordinal == 1 })),
        to: folder.appendingPathComponent("状态恢复笔记-版本1.md"))
      let result: [String: Any] = [
        "source_workspace": original, "restored_workspace": id, "asset_count": exported.assets,
        "original_chat_archives": exported.originalArchives,
        "snapshot_answer": try restored.run(active.id).answer,
        "source_answer_after_snapshot": try s.run(active.id).answer,
        "restored_run_status": try restored.run(active.id).status.rawValue,
        "selected_assets_verified": true, "ink_surface": surface.id,
        "map_entries": positions.count, "actual_chat_source": "合成的两条消息，以原生粘贴导入路径创建",
        "hidden_device_authorization_excluded": true,
      ]
      try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        .write(to: folder.appendingPathComponent("恢复核对.json"))
    }

  }

  @Test func originalV09ContractWorkspaceRestoresWithItsSourceAssets() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let historical = try ChatExportZIP(
      Data(
        contentsOf: repo.appendingPathComponent("01_产品资料/历史版本/Living_Atlas_PRD_v0.9_开发规格包.zip"),
        options: .mappedIfSafe))
    let archived = "Living_Atlas_v0.9/contracts/"
    let legacy = root.appendingPathComponent("v0.9")
    try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
    let db = try DatabaseQueue(path: legacy.appendingPathComponent("workspace.sqlite").path)
    for name in ["schema.sql", "seed.sql"] {
      let entry = try #require(historical.members.first(where: { $0.name == archived + name }))
      try db.writeWithoutTransaction { conn in
        try conn.execute(sql: String(decoding: try historical.bytes(entry), as: UTF8.self))
      }
    }
    try db.close()
    let prefix = archived + "fixtures/"
    for e in historical.members where !e.directory && e.name.hasPrefix(prefix + "assets/") {
      let dest = legacy.appendingPathComponent(String(e.name.dropFirst(prefix.count)))
      try FileManager.default.createDirectory(
        at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
      try historical.bytes(e).write(to: dest)
    }
    let original = try AtlasStore(directory: legacy)
    let backup = root.appendingPathComponent("legacy.latlas")
    let counts = try original.exportProject(to: backup)
    let dest = root.appendingPathComponent("legacy-copy")
    let id = try AtlasStore.restoreProject(from: backup, to: dest)
    defer { try? AtlasSearchIndex.removeCache(for: dest, workspaceID: id) }
    let copy = try AtlasStore(directory: dest)
    let restored = try copy.projectArchiveSummary()
    #expect(original.workspaceID != copy.workspaceID && counts.assets > 0)
    #expect(restored.assets == counts.assets && restored.bytes == counts.bytes)
    #expect(
      try copy.database.read { db in try String.fetchOne(db, sql: "PRAGMA integrity_check") }
        == "ok")
  }

  private func unpack(_ archive: URL, into folder: URL) throws {
    let zip = try ChatExportZIP(Data(contentsOf: archive))
    for m in zip.members where !m.directory {
      let file = folder.appendingPathComponent(m.name)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try zip.bytes(m).write(to: file)
    }
  }
  @Test func rejectBadPackagesWithoutPublishingAndPreserveOptionalExtensions() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try workspace()
    let original = root.appendingPathComponent("good.latlas")
    let changed = root.appendingPathComponent("changed.latlas")
    let dest = root.appendingPathComponent("new")
    try store.exportProject(to: original)
    let raw = try Data(contentsOf: original)
    try raw.dropLast(12).write(to: changed)
    #expect(throws: (any Error).self) { _ = try AtlasStore.restoreProject(from: changed, to: dest) }
    let parts = root.appendingPathComponent("parts")
    try unpack(original, into: parts)
    let meta = parts.appendingPathComponent("manifest.json")
    let old = try JSONSerialization.jsonObject(with: Data(contentsOf: meta)) as! [String: Any]
    func rebuild(_ values: [String: Any]) throws {
      try JSONSerialization.data(withJSONObject: values).write(to: meta)
      try ChatExportZIP.directorySnapshot(parts).write(to: changed)
    }
    var bad = old
    bad["required_features"] = ["future.volume"]
    try rebuild(bad)
    #expect(throws: AtlasStoreError.self) {
      _ = try AtlasStore.restoreProject(from: changed, to: dest)
    }
    bad = old
    bad["schema_version"] = 99
    try rebuild(bad)
    #expect(throws: AtlasStoreError.self) {
      _ = try AtlasStore.restoreProject(from: changed, to: dest)
    }
    bad = old
    var entries = old["assets"] as! [[String: Any]]
    entries[0]["path"] = "../escape"
    bad["assets"] = entries
    try rebuild(bad)
    #expect(throws: AtlasStoreError.self) {
      _ = try AtlasStore.restoreProject(from: changed, to: dest)
    }
    let files = old["assets"] as! [[String: Any]]
    let asset = parts.appendingPathComponent(files[0]["path"] as! String)
    let bytes = try Data(contentsOf: asset)
    var mutated = bytes
    mutated[0] ^= 1
    try mutated.write(to: asset)
    try rebuild(old)
    #expect(throws: AtlasStoreError.self) {
      _ = try AtlasStore.restoreProject(from: changed, to: dest)
    }
    #expect(!FileManager.default.fileExists(atPath: dest.path))
    try FileManager.default.removeItem(at: asset)
    try rebuild(old)
    #expect(throws: AtlasStoreError.self) {
      _ = try AtlasStore.restoreProject(from: changed, to: dest)
    }
    try bytes.write(to: asset)
    var ext = old
    ext["extensions"] = ["future.layout": ["title": "保留我", "mode": 3]]
    try rebuild(ext)
    let copyID = try AtlasStore.restoreProject(from: changed, to: dest)
    defer { try? AtlasSearchIndex.removeCache(for: dest, workspaceID: copyID) }
    let restored = try AtlasStore(directory: dest)
    let again = root.appendingPathComponent("again.latlas")
    try restored.saveDraft("修改一项后再导出")
    try restored.exportProject(to: again)
    let zipped = try ChatExportZIP(Data(contentsOf: again))
    let m = try #require(zipped.members.first(where: { $0.name == "manifest.json" }))
    let obj = try JSONSerialization.jsonObject(with: zipped.bytes(m)) as! [String: Any]
    #expect(
      ((obj["extensions"] as? [String: Any])?["future.layout"] as? [String: Any])?["title"]
        as? String == "保留我")
    #expect(throws: AtlasStoreError.self) {
      _ = try AtlasStore.restoreProject(from: original, to: dest)
    }
    #expect(try Data(contentsOf: original) == raw)
  }

  @Test func diskFullInWriterAndLateRestoreFailureKeepExistingData() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try workspace()
    let archive = root.appendingPathComponent("last.latlas")
    try source.saveDraft("已保存的草稿")
    try source.exportProject(to: archive)
    let before = try Data(contentsOf: archive)
    try source.database.writeWithoutTransaction { db in
      let used = try Int.fetchOne(db, sql: "PRAGMA page_count")!
      try db.execute(sql: "PRAGMA max_page_count=\(used)")
    }
    do {
      try source.saveDraft(String(repeating: "超", count: 2_000_000))
      Issue.record("超额写入应当失败")
    } catch let e as DatabaseError { #expect(e.resultCode == .SQLITE_FULL) }
    #expect(try source.loadDraft().text == "已保存的草稿")
    let dest = root.appendingPathComponent("late")
    #expect(throws: POSIXError.self) {
      _ = try AtlasStore.restoreProject(from: archive, to: dest) { stage in
        if stage == CoreL10n.Status.登记恢复副本 { throw POSIXError(.ENOSPC) }
      }
    }
    #expect(!FileManager.default.fileExists(atPath: dest.path))
    #expect(try Data(contentsOf: archive) == before)
  }

  @Test func recycleUndoAndPortableContentUseTheSelectedRevision() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let s = try workspace()
    let files = try s.exportVersions()
    let v1 = try #require(
      files.first(where: { $0.kind == .document && !$0.isPDF && $0.ordinal == 1 }))
    let md = root.appendingPathComponent("阅读.md")
    try s.exportContent(v1, to: md)
    let text = try String(contentsOf: md, encoding: .utf8)
    #expect(text.contains("进程结束后") && text.contains(CoreL10n.Status.版本("1")) && !text.contains("二、回到依据"))
    let pdf = try #require(files.first(where: { $0.isPDF }))
    let chosen = try s.pdf(versionID: pdf.id)
    let original = try Data(contentsOf: chosen.url)
    let exported = root.appendingPathComponent("批注.pdf")
    try s.exportContent(pdf, to: exported)
    #expect(throws: AtlasStoreError.self) { try s.exportContent(pdf, to: chosen.url) }
    let doc = try #require(PDFDocument(url: exported))
    #expect(doc.pageCount == 2)
    #expect(
      doc.page(at: 0)?.annotations.contains(where: { $0.contents?.contains("对照 Markdown") == true })
        == true)
    #expect(doc.page(at: 1)?.annotations.contains(where: { $0.type == "Ink" }) == true)
    #expect(try Data(contentsOf: chosen.url) == original)
    let item = try #require(
      s.recyclableObjects().first(where: { $0.kind == .document && $0.objectID == chosen.id }))
    let before = try s.atlasMap().entries
    try s.setRecycled(item, deleted: true)
    #expect(try s.pdfs().isEmpty)
    #expect(try s.atlasMap().entries.allSatisfy { $0.target != chosen.id })
    let deleted = try #require(
      s.recyclableObjects().first(where: { $0.id == item.id && $0.deleted }))
    try s.setRecycled(deleted, deleted: false)
    #expect(try s.atlasMap().entries == before)
    #expect(try s.pdfs().first?.id == chosen.id)
  }

  @Test func failedRecoveryPointAndPurgeAreConfinedToManagedWorkspace() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let s = try workspace()
    let backup = root.appendingPathComponent("restore")
    let outside = root.appendingPathComponent("independent.latlas")
    let first = try #require(try s.saveRecoveryPoint(at: backup))
    let firstBytes = try Data(contentsOf: first)
    #expect(try s.saveRecoveryPoint(at: backup) == nil)
    try s.saveDraft("需要保存的修改")
    #expect(throws: POSIXError.self) {
      _ = try s.saveRecoveryPoint(at: backup, force: true) { stage in
        if stage == CoreL10n.Status.正在保存已核验的备份 { throw POSIXError(.ENOSPC) }
      }
    }
    #expect(try Data(contentsOf: first) == firstBytes)
    #expect(try s.recoveryPoints(at: backup) == [first])
    let replacement = try #require(try s.saveRecoveryPoint(at: backup))
    #expect(replacement != first && !FileManager.default.fileExists(atPath: first.path))
    try s.exportProject(to: outside)
    let untouched = try Data(contentsOf: outside)
    let summary = try s.projectArchiveSummary()
    let sentinel = s.directory.appendingPathComponent("user-owned.txt")
    try Data("保留".utf8).write(to: sentinel)
    #expect(throws: AtlasStoreError.self) {
      try s.permanentlyErase(confirming: summary.title, recoveryRoot: backup)
    }
    #expect(try String(contentsOf: sentinel, encoding: .utf8) == "保留")
    try FileManager.default.removeItem(at: sentinel)
    #expect(throws: AtlasStoreError.self) {
      try s.permanentlyErase(confirming: "wrong", recoveryRoot: backup)
    }
    try s.permanentlyErase(confirming: summary.title, recoveryRoot: backup)
    #expect(!FileManager.default.fileExists(atPath: s.directory.path))
    #expect(!FileManager.default.fileExists(atPath: replacement.path))
    #expect(try Data(contentsOf: outside) == untouched)
  }
}
