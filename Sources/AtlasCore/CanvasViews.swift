import Foundation
import GRDB

/// Bound inside the queue callback, so concurrent callers and delayed writes retain their own canvas.
enum CanvasScope {
  @TaskLocal static var id = "atlas"
  static func key(_ key: String) -> String { id == "atlas" ? key : "canvas." + id + "." + key }
}

struct CanvasDatabase {
  let queue: DatabaseQueue
  let id: String

  func read<T>(_ work: (Database) throws -> T) throws -> T {
    try queue.read { db in try CanvasScope.$id.withValue(id) { try work(db) } }
  }

  func write<T>(_ work: (Database) throws -> T) throws -> T {
    try queue.write { db in
      if id != "atlas" { try AtlasStore.requireCanvas(db, id) }
      return try CanvasScope.$id.withValue(id) { try work(db) }
    }
  }
}

public struct AtlasCanvasView: Identifiable, Equatable, Sendable {
  public let id, title: String
  public let cardCount, regionCount, order: Int
  public var blackboardMode = false
  public var zoomLocked = false
  public var isDefault: Bool { id == "atlas" }
}

extension AtlasStore {
  static func requireCanvas(_ db: Database, _ id: String) throws {
    guard id != "reading", try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM canvas_view WHERE id=?)", arguments: [id]) == true
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布视图不存在) }
  }

  static func canvasViews(_ db: Database) throws -> [AtlasCanvasView] {
    try Row.fetchAll(db, sql: """
      SELECT c.id,c.title,c.rowid AS sequence,
        (SELECT count(*) FROM placement p
         LEFT JOIN document d ON d.id=p.document_id
         LEFT JOIN inquiry_turn t ON t.id=p.turn_id
         LEFT JOIN content_node n ON n.id=coalesce(t.question_node_id,p.content_id)
         WHERE p.view_id=c.id AND n.deleted_at IS NULL AND d.deleted_at IS NULL) AS cards,
        (SELECT count(*) FROM region r WHERE r.view_id=c.id) AS regions
      FROM canvas_view c WHERE c.id<>'reading' ORDER BY c.id='atlas' DESC,c.rowid
      """).map { row in
        let settings = try BlackboardSettings.read(db, row["id"])
        return .init(id: row["id"], title: row["title"], cardCount: row["cards"], regionCount: row["regions"],
          order: row["sequence"], blackboardMode: settings.enabled, zoomLocked: settings.zoomLocked)
      }
  }

  public func canvasViews() throws -> [AtlasCanvasView] { try database.read(Self.canvasViews) }

  static func canvasTitle(_ raw: String) throws -> String {
    let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name.count <= 240 else { throw AtlasStoreError.invalid(CoreL10n.Boards.name) }
    return name
  }

  static func createCanvas(_ db: Database, id: String, title: String) throws {
    try db.execute(sql: "INSERT INTO canvas_view(id,title) VALUES (?,?)", arguments: [id, try canvasTitle(title)])
  }

  public func createCanvasView(title: String, blackboardMode: Bool = false) throws -> AtlasCanvasView {
    try database.write { db in
      let id = writingID(), name = try Self.canvasTitle(title)
      try Self.createCanvas(db, id: id, title: name)
      let order = Int(db.lastInsertedRowID)
      if blackboardMode { try Self.writeViewState(db, key: BlackboardSettings.key(id), json: writingJSON(BlackboardSettings(true))) }
      return .init(id: id, title: name, cardCount: 0, regionCount: 0, order: order, blackboardMode: blackboardMode, zoomLocked: false)
    }
  }

  public func renameCanvasView(id: String, title: String) throws {
    try database.write { db in
      try Self.requireCanvas(db, id)
      try db.execute(sql: "UPDATE canvas_view SET title=?,state_revision=state_revision+1 WHERE id=?", arguments: [try Self.canvasTitle(title), id])
    }
  }

  public func deleteCanvasView(id: String) throws {
    try database.write { db in
      try Self.requireCanvas(db, id)
      guard id != "atlas" else { throw AtlasStoreError.invalid(CoreL10n.Boards.keep) }
      if try Self.activeCanvasID(db) == id { try Self.writeViewState(db, key: "activeCanvas", json: try writingJSON("atlas")) }
      try db.execute(sql: "DELETE FROM placement WHERE view_id=?", arguments: [id])
      try db.execute(sql: "DELETE FROM workspace_settings WHERE key IN (SELECT 'region.pin.' || id FROM region WHERE view_id=?)", arguments: [id])
      try db.execute(sql: "DELETE FROM region WHERE view_id=?", arguments: [id])
      try db.execute(sql: "DELETE FROM canvas_view WHERE id=?", arguments: [id])
      try Self.pruneDeletedCanvases(db)
    }
  }

  static func activeCanvasID(_ db: Database) throws -> String {
    try String.fetchOne(db, sql: """
      SELECT c.id FROM workspace_settings w JOIN canvas_view c ON c.id=json_extract(w.value_json,'$')
      WHERE w.key='view.activeCanvas' AND c.id<>'reading'
      """) ?? "atlas"
  }

  public func activeCanvasID() throws -> String { try database.read(Self.activeCanvasID) }

  public func activateCanvas(_ id: String) throws {
    try database.write { db in
      try Self.requireCanvas(db, id)
      if try Self.activeCanvasID(db) != id { try Self.writeViewState(db, key: "activeCanvas", json: try writingJSON(id)) }
    }
  }

  public func atlasMap(viewID: String) throws -> AtlasMap { try canvas(viewID).atlasMap() }

  public func putCanvasEntries(_ entries: [MapEntry], viewID: String) throws {
    try canvas(viewID).putCanvasEntries(entries)
  }

  @discardableResult public func placeLibraryItem(id: String, kind: String) throws -> MapEntry {
    try canvasDatabase.write { db in
      let entries = try Self.mapEntries(db)
      let obstacles = entries.map { CanvasFootprint.reserved($0) } + (try Self.boardRegions(db).values)
      let origin = CanvasFootprint.available(near: CGPoint(x: 64, y: 72), size: CanvasFootprint.preview,
        obstacles: obstacles, viewport: CGSize(width: 1200, height: 800))
      let entry = MapEntry(id: writingID(), kind: kind, target: id, x: origin.x, y: origin.y, expanded: false)
      try Self.putCanvasEntries(db, [entry])
      if canvasID == "atlas" { try Self.markSeeded(db, kind: kind, target: id) }
      return entry
    }
  }
}

/// A proposal freezes its destination before review. Canvas creation/rename commits with the cards.
struct BoardDestination: Codable, Equatable, Sendable {
  enum Action: String, Codable { case use, create, renameEmpty }
  let id, title: String
  let action: Action
  var previousTitle: String? = nil

  static func existing(_ db: Database, board: String?, fallback: String) throws -> Self {
    let id = try board.flatMap { try String.fetchOne(db, sql: "SELECT view_id FROM placement WHERE json_extract(reader_state_json,'$.board_id')=? LIMIT 1", arguments: [$0]) } ?? fallback
    try AtlasStore.requireCanvas(db, id)
    guard let title = try String.fetchOne(db, sql: "SELECT title FROM canvas_view WHERE id=?", arguments: [id])
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布视图不存在) }
    return .init(id: id, title: title, action: .use)
  }

  func plan(_ make: () throws -> BoardSyncPlan) rethrows -> BoardSyncPlan {
    var plan = try CanvasScope.$id.withValue(id, operation: make)
    plan.destination = self
    return plan
  }

  func prepare(_ db: Database) throws {
    switch action {
    case .create: try AtlasStore.createCanvas(db, id: id, title: title)
    case .use: try AtlasStore.requireCanvas(db, id)
    case .renameEmpty:
      guard let canvas = try AtlasStore.canvasViews(db).first(where: { $0.id == id }),
            canvas.cardCount == 0, canvas.regionCount == 0, previousTitle == nil || previousTitle == canvas.title else { throw AtlasStoreError.invalid(CoreL10n.Errors.当前画板已改变) }
      try db.execute(sql: "UPDATE canvas_view SET title=?,state_revision=state_revision+1 WHERE id=?", arguments: [title,id])
    }
  }
}

public struct CanvasDirectoryItem: Sendable {
  public let id, title: String
  public let isRegion: Bool
}

extension AtlasStore {
  public func canvasDirectory(viewID: String) throws -> [CanvasDirectoryItem] {
    try database.read { db in
      try Row.fetchAll(db, sql: """
        SELECT r.id,coalesce(json_extract(s.value_json,'$'),t.title,?) AS title,1 AS is_region
        FROM region r LEFT JOIN topic t ON t.id=r.topic_id LEFT JOIN workspace_settings s ON s.key='region.title.'||r.id
        WHERE r.view_id=?
        UNION ALL
        SELECT p.id,coalesce(nullif(d.title,''),nullif(n.title,''),substr(qv.plain_text,1,80),nullif(substr(draft.body_text,1,80),''),?),0
        FROM placement p LEFT JOIN document d ON d.id=p.document_id LEFT JOIN inquiry_turn q ON q.id=p.turn_id
        LEFT JOIN content_node n ON n.id=coalesce(p.content_id,q.question_node_id)
        LEFT JOIN content_version qv ON qv.id=q.question_version_id
        LEFT JOIN draft ON draft.document_id=d.id OR draft.content_id=n.id
        WHERE p.view_id=? AND d.deleted_at IS NULL AND n.deleted_at IS NULL
        """, arguments: [CoreL10n.Titles.未命名分组, viewID, CoreL10n.Titles.未命名内容, viewID]).map {
          .init(id: $0["id"], title: $0["title"], isRegion: $0["is_region"])
        }
    }
  }
}
