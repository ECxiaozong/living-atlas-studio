import AppKit
import SwiftUI
import GRDB
import Testing
@testable import AtlasCore
@testable import LivingAtlas

func nativeHostResidentMiB() throws -> Double {
  var info = proc_taskinfo()
  let size = Int32(MemoryLayout.size(ofValue: info))
  try #require(proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, size) == size)
  return Double(info.pti_resident_size) / 1_048_576
}

/// Tools/soak-canvas owns the isolated project, the restart schedule and the independent ledger.
@Suite @MainActor struct CanvasSoakTests {
  struct Camera: Codable, Equatable { let x, y, zoom: Double; let overview: Bool }
  struct Origin: Codable {
    let document, version, entrance: String
    let camera: Camera
  }
  struct Checkpoint: Codable {
    let phase, sequence: Int
    let document, version, mark, token: String
    let savedMS, indexMS, residentMiB, uptime: Double
    var quote: String { "关闭后仍然能找到 " + token }
    var comment: String { "核对来源 " + token }
    var draft: String { "尚未发布的阅读笔记 · " + token }
  }
  private func verify(_ records: [Checkpoint], origin: Origin, store: AtlasStore) throws {
    let item = try store.writing(id: origin.document)
    try #require(item.currentVersionID == origin.version)
    if let last = records.last { try #require(item.draft == last.draft) }
    let camera = try store.readViewState(Camera.self, key: "map.camera")
    try #require(camera == origin.camera)
    let entrance = try #require(store.atlasMap().entries.first { $0.id == origin.entrance })
    try #require(entrance.target == origin.document && entrance.expanded)
    for r in records {
      let imported = try store.writing(id: r.document)
      try #require(imported.currentVersionID == r.version)
      let version = try #require(store.writingVersions(imported).first)
      try #require(version.body == r.quote)
      let mark = try #require(store.textMarks(documentID: r.document).first { $0.id == r.mark })
      try #require(mark.quote == r.quote && mark.text == r.comment && mark.versionID == r.version)
    }
  }
  private func editor(in view: NSView, id: String) -> CanvasTextView? {
    if let field = view as? CanvasTextView, field.placementID == id { return field }
    for child in view.subviews {
      if let field = editor(in: child, id: id) { return field }
    }
    return nil
  }
  private func now() -> Double { ProcessInfo.processInfo.systemUptime }
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_SOAK_DIR"] != nil))
  func mixedCanvasDurability() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["ATLAS_SOAK_DIR"]))
    let phase = try #require(Int(env["ATLAS_SOAK_PHASE"] ?? ""))
    let duration = try #require(Double(env["ATLAS_SOAK_SECONDS"] ?? ""))
    let interval = try #require(Double(env["ATLAS_SOAK_INTERVAL"] ?? ""))
    let ledger = root.appendingPathComponent("执行.jsonl")
    let decoder = JSONDecoder(), encoder = JSONEncoder()
    var records = try Data(contentsOf: ledger).split(separator: 10).map { try decoder.decode(Checkpoint.self, from: $0) }
    let home = try #require(UserDefaults(suiteName: "soak." + UUID().uuidString))
    home.set(root.appendingPathComponent("恢复点").path, forKey: RecoveryPolicy.rootKey)
    let session = Session(defaults: home) { _ in nil }
    try session.open(root.appendingPathComponent("测试 Atlas"), creating: false)
    let store = try #require(session.store)
    let config = root.appendingPathComponent("阅读位置.json")
    let origin: Origin
    if phase == 0 {
      try #require(records.isEmpty && !FileManager.default.fileExists(atPath: config.path))
      let map = try store.atlasMap()
      if env["ATLAS_DAILY_DURABILITY"] == "1" {
        try #require((1...25).contains(map.entries.count))
      } else if env["ATLAS_CORE_DURABILITY"] == "1" {
        try #require(map.entries.count == 300 && map.edges.count >= 4 && map.topics.count >= 3)
      } else {
        try #require(map.entries.count == 3000 && map.edges.count == 6000 && map.topics.count == 100)
      }
      let item = try #require(store.writings().first { $0.kind == .markdown && $0.draft == nil })
      let e = try #require(map.entries.first { $0.target == item.id && $0.regionID == nil })
      if !e.expanded { try store.toggleMapEntry(e) }
      origin = Origin(document: item.id, version: try #require(item.currentVersionID), entrance: e.id,
                      camera: Camera(x: 30-e.x, y: 30-e.y, zoom: 1, overview: false))
      try store.saveViewState(origin.camera, key: "map.camera")
      try store.saveViewState(CanvasWritingState(editing: true), key: CanvasWritingState.key(e.id))
      try encoder.encode(origin).write(to: config, options: .atomic)
    } else {
      origin = try decoder.decode(Origin.self, from: Data(contentsOf: config))
    }
    try verify(records, origin: origin, store: store)
    let host = NSHostingView(rootView: MapOverview(s: session, store: store))
    let window = NSWindow(contentRect: NSRect(x: 45, y: 55, width: 1100, height: 700), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.title = "Living Atlas · 混合画布耐久回放"
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let timeout = now() + 12
    while editor(in: host, id: origin.entrance) == nil && now() < timeout {
      try await Task.sleep(for: .milliseconds(60))
    }
    let field = try #require(editor(in: host, id: origin.entrance))
    if let previous = records.last { try #require(field.string == previous.draft) }
    let index = try AtlasSearchIndex(store: store, cacheDirectory: root.appendingPathComponent("索引"))
    if let previous = records.last {
      let hits = try index.matches(previous.token)
      try #require(hits.contains { $0.objectID == previous.document && $0.versionID == previous.version })
      try #require(hits.contains { $0.objectID == previous.mark })
    }
    if phase == 3 {
      try await store.database.read { db in
        try #require(String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
        try #require(Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
      }
      try Data(String(records.count).utf8).write(to: root.appendingPathComponent("最终核对"), options: .atomic)
      return
    }
    let file = try FileHandle(forWritingTo: ledger)
    defer { try? file.close() }
    _ = try file.seekToEnd()
    let start = now()
    while true {
      let began = now()
      let n = records.count + 1
      let token = String(format: "RecoverNote%06d", n)
      let draft = "尚未发布的阅读笔记 · " + token
      let quote = "关闭后仍然能找到 " + token
      let edit = now()
      field.insertText(draft, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
      let persisted = try store.writing(id: origin.document).draft
      try #require(field.string == draft && persisted == draft)
      let saved = (now()-edit)*1000
      let url = root.appendingPathComponent("材料.md")
      let bytes = Data(quote.utf8)
      try bytes.write(to: url, options: .atomic)
      let input = try Data(contentsOf: url)
      let blocks = try WrittenMarkdown.parse(String(decoding: input, as: UTF8.self)).blocks.map(\.content)
      let doc = try store.importMarkdown(from: url, original: input, blocks: blocks)
      let version = try #require(doc.currentVersionID)
      let mark = try store.markWriting(versionID: version, selection: [
        WritingSelection(block: 0, start: 0, end: quote.unicodeScalars.count, quote: quote)
      ], kind: .text, text: "核对来源 " + token)
      let committed = now()
      let hits = try index.matches(token, limit: 20)
      try #require(hits.contains { $0.objectID == mark && $0.kind == .annotation })
      let hit = try #require(hits.first { $0.objectID == doc.id && $0.versionID == version })
      let indexed = (now()-committed)*1000
      try #require(store.searchSource(hit, scope: .init()).fullText == quote)
      let r = Checkpoint(phase: phase, sequence: n, document: doc.id, version: version, mark: mark, token: token,
                         savedMS: saved, indexMS: indexed, residentMiB: try nativeHostResidentMiB(), uptime: now())
      try file.write(contentsOf: encoder.encode(r) + Data([10]))
      try file.synchronize()
      records.append(r)
      if now()-start >= duration { break }
      let remaining = min(interval-(now()-began), duration-(now()-start))
      if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
    }
    let marker = root.appendingPathComponent("阶段-\(phase)-就绪")
    let count = Data(String(records.count).utf8)
    if phase == 1 {
      // Deliberately stage a replacement in an open transaction after the last acknowledged draft.
      // The supervisor owns this test process and interrupts it before the commit can occur.
      try await store.database.write { db in
        try db.execute(sql: "UPDATE draft SET body_text=? WHERE document_id=?",
                       arguments: ["未提交的故障注入", origin.document])
        try #require(db.changesCount == 1)
        try #require(String.fetchOne(db, sql: "SELECT body_text FROM draft WHERE document_id=?",
                                     arguments: [origin.document]) == "未提交的故障注入")
        try count.write(to: marker, options: .atomic)
        Thread.sleep(forTimeInterval: 45)
        throw AtlasStoreError.invalid("测试进程没有按计划收到中断。")
      }
    }
    try count.write(to: marker, options: .atomic)
    session.saveRecoveryPointsOnClose()
    try #require(session.error.isEmpty)
  }
}
