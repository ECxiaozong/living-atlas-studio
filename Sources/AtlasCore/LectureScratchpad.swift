import Foundation
import GRDB

/// Temporary ink is view state. Only an explicit commit enters board history.
public struct LectureScratchpad {
  public let store: AtlasStore
  public init(store: AtlasStore) { self.store = store }
  var key: String { "canvas." + store.canvasID + ".lecture_scratch.v1" }

  // The original v1 array is a checkpoint. Each gesture appends only the
  // changed range, in the same SQLite transaction as the revision counter.
  // A stale UI writer must rebase on the latest CLI/other-window revision.
  public struct Snapshot {
    public fileprivate(set) var strokes: [CanvasSketchElement]
    fileprivate let revision: Int
    fileprivate let identity: String
  }

  public struct Change {
    let index: Int
    let before, after: [CanvasSketchElement]
    public func replay(_ strokes: inout [CanvasSketchElement], redo: Bool) {
      let count = redo ? before.count : after.count
      strokes.replaceSubrange(index..<(index + count), with: redo ? after : before)
    }
  }

  private struct Patch: Codable {
    let index, removed: Int
    let added: [CanvasSketchElement]
  }

  private var prefix: String { key + ".edits." }
  private var head: String { key + ".generation" }
  private var identity: String { store.workspaceID + "/" + store.canvasID }
  private func revision(_ db: Database) throws -> Int {
    try Int.fetchOne(db, sql: "SELECT revision FROM workspace_settings WHERE key=?", arguments: ["view." + head]) ?? 0
  }

  public func load() throws -> [CanvasSketchElement] { try snapshot().strokes }
  public func snapshot() throws -> Snapshot {
    try store.canvasDatabase.read { db in
      try Snapshot(strokes: read(db), revision: revision(db), identity: identity)
    }
  }

  func read(_ db: Database) throws -> [CanvasSketchElement] {
    let raw = try Data.fetchOne(db, sql: "SELECT CAST(value_json AS BLOB) FROM workspace_settings WHERE key=?",
      arguments: ["view." + key]) ?? Data("[]".utf8)
    let decoder = JSONDecoder()
    var strokes = try decoder.decode([CanvasSketchElement].self, from: raw)
    let start = "view." + prefix
    let rows = try Data.fetchCursor(db, sql: """
      SELECT CAST(value_json AS BLOB) FROM workspace_settings
      WHERE key >= ? AND key < ? ORDER BY key
      """, arguments: [start, start + ":"])
    while let data = try rows.next() {
      let patch = try decoder.decode(Patch.self, from: data)
      guard patch.index >= 0, patch.index <= strokes.count, patch.removed >= 0,
        patch.removed <= strokes.count - patch.index else { throw AtlasStoreError.invalid(CoreL10n.Errors.操作未完成) }
      strokes.replaceSubrange(patch.index..<(patch.index + patch.removed), with: patch.added)
    }
    return strokes
  }

  func replace(_ db: Database, json: String) throws {
    let start = "view." + prefix
    try db.execute(sql: "DELETE FROM workspace_settings WHERE key >= ? AND key < ?", arguments: [start, start + ":"])
    try AtlasStore.writeViewState(db, key: key, json: json)
    try AtlasStore.writeViewState(db, key: head, json: "0")
  }

  public func checkpoint() throws {
    try store.canvasDatabase.write { db in
      let start = "view." + prefix
      if try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM workspace_settings WHERE key >= ? AND key < ?)",
        arguments: [start, start + ":"]) == true {
        try replace(db, json: writingJSON(read(db)))
      }
    }
  }

  public func updating(_ cached: Snapshot?, _ edit: (inout [CanvasSketchElement], Bool) -> Void) throws
    -> (snapshot: Snapshot, change: Change?, rebased: Bool) {
    try store.canvasDatabase.write { db in
      let version = try revision(db)
      let stale = cached?.revision != version || cached?.identity != identity
      let before: [CanvasSketchElement]
      if !stale, let cached { before = cached.strokes } else { before = try read(db) }
      var next = before
      edit(&next, stale)
      var start = 0, end = 0
      while start < min(before.count, next.count), before[start] == next[start] { start += 1 }
      while end < min(before.count, next.count) - start,
        before[before.count - 1 - end] == next[next.count - 1 - end] { end += 1 }
      if start == before.count && start == next.count {
        return (Snapshot(strokes: before, revision: version, identity: identity), nil, stale)
      }
      let added = Array(next[start..<(next.count - end)])
      guard added.allSatisfy(\.isValid), Set(next.map(\.id)).count == next.count else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.操作未完成)
      }
      let removed = Array(before[start..<(before.count - end)])
      let change = Change(index: start, before: removed, after: added)
      let patch = Patch(index: start, removed: removed.count, added: added)
      if next.isEmpty {
        try replace(db, json: "[]")
      } else {
        try AtlasStore.writeViewState(db, key: prefix + String(format: "%020lld", Int64(version + 1)), json: writingJSON(patch))
        try AtlasStore.writeViewState(db, key: head, json: "0")
      }
      return (Snapshot(strokes: next, revision: version + 1, identity: identity), change, stale)
    }
  }

  @discardableResult
  public func edit(_ change: (inout [CanvasSketchElement]) -> Void) throws -> [CanvasSketchElement] {
    try updating(nil) { strokes, _ in change(&strokes) }.snapshot.strokes
  }

  public func clear() throws { try store.canvasDatabase.write { db in try replace(db, json: "[]") } }

  public func commit() throws {
    try store.canvasDatabase.write { db in
      let strokes = try read(db)
      guard !strokes.isEmpty else { return }
      let combined = try AtlasStore.canvasSketches(db) + strokes
      guard Set(combined.map(\.id)).count == combined.count else { throw AtlasStoreError.invalid(CoreL10n.Errors.操作未完成) }
      let edits = try BoardSpatialLayout.setting(db, key: AtlasStore.scopedSketchesKey, value: writingJSON(combined))
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.sketch)
      try replace(db, json: "[]")
    }
  }
}
