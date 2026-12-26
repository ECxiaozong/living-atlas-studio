import Foundation
import GRDB

/// A region is a placement container. Several independent regions can display one topic.
public struct CanvasRegion: Identifiable, Equatable, Codable, Sendable {
  public let id, viewID, title: String
  public let topicID, parentID: String?
  public let frame: CGRect
  public var collapsed: Bool
  public let revision: Int
}

extension MapEntry {
  /// Stored under the historical Codable key "topic" by early builds.
  public var regionID: String? { topic }
}

typealias Fields = [String: Any]

private func json(_ value: Any) throws -> String {
  String(
    decoding: try JSONSerialization.data(
      withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
}

enum RegionTable: String {
  case region, placement, topic, topic_membership, workspace_settings, semantic_relation, content_node, canvas_view, draft

  var idKey: String { self == .workspace_settings ? "key" : "id" }
  var revision: String {
    switch self {
    case .canvas_view: "state_revision"
    case .placement: "layout_revision"
    case .content_node: "content_revision"
    case .draft: "edit_serial"
    default: "revision"
    }
  }
  var columns: Set<String> {
    switch self {
    case .canvas_view: ["id", "title", "camera_x", "camera_y", "zoom", "ui_state_json"]
    case .semantic_relation: ["current_version_id", "deleted_at"]
    case .draft: ["id", "owner_kind", "document_id", "base_document_version_id", "body_text", "saved_at"]
    case .content_node: ["title", "current_version_id", "deleted_at"]
    case .region:
      ["id", "view_id", "topic_id", "parent_region_id", "x", "y", "width", "height", "collapsed"]
    case .placement:
      [
        "id", "view_id", "target_kind", "turn_id", "content_id", "document_id", "parent_region_id",
        "x", "y", "width", "height", "display_mode", "reader_state_json",
      ]
    case .topic: ["id", "title", "description", "created_at", "deleted_at"]
    case .topic_membership:
      ["id", "topic_id", "target_kind", "turn_id", "content_id", "document_id"]
    case .workspace_settings: ["key", "value_json", "updated_at"]
    }
  }

  var facet: String {
    switch self {
    case .semantic_relation: "relation"
    case .content_node, .draft: "content"
    case .region, .placement, .canvas_view: "layout"
    case .topic_membership: "membership"
    case .workspace_settings, .topic: "metadata"
    }
  }

  func image(_ db: Database, id: String, keys: Set<String>) throws -> Fields? {
    guard keys.isSubset(of: columns), !keys.isEmpty else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.分组操作字段无效)
    }
    // SQLite's JSON formatter rounds REAL values before writing JSON text. Read typed
    // columns so fractional geometry survives exact conflict checks and undo/redo.
    let columns = keys.sorted().joined(separator: ",")
    guard let row = try Row.fetchOne(db, sql: "SELECT \(columns) FROM \(rawValue) WHERE \(idKey)=?", arguments: [id]) else { return nil }
    return Self.fields(row, keys: keys)
  }

  static func fields(_ row: Row, keys: Set<String>) -> Fields {
    var values: Fields = [:]
    for key in keys {
      switch key {
      case "x", "y", "width", "height", "camera_x", "camera_y", "zoom": values[key] = (row[key] as Double?) as Any? ?? NSNull()
      case "collapsed": values[key] = (row[key] as Int?) as Any? ?? NSNull()
      default: values[key] = (row[key] as String?) as Any? ?? NSNull()
      }
    }
    return values
  }
}

struct RegionEdit {
  let table: RegionTable
  let id: String
  let before, after: Fields?

  init(_ table: RegionTable, _ id: String, _ before: Fields?, _ after: Fields?) {
    self.table = table
    self.id = id
    self.before = before
    self.after = after
  }

  static func patch(_ db: Database, _ table: RegionTable, _ id: String, _ values: Fields) throws
    -> Self
  {
    guard let old = try table.image(db, id: id, keys: Set(values.keys)) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.画布卡片已移除)
    }
    return Self(table, id, old, values)
  }

  func apply(_ db: Database, reverse: Bool = false) throws {
    let previous = reverse ? after : before
    let next = reverse ? before : after
    guard let keys = (previous ?? next)?.keys else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组操作为空) }
    let actual = try table.image(db, id: id, keys: Set(keys))
    guard (actual as NSDictionary?) == (previous as NSDictionary?) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.相关内容已变更)
    }
    if let next {
      if table == .region, let parentID = next["parent_region_id"] as? String {
        let cycle = try Bool.fetchOne(
          db,
          sql: """
            WITH RECURSIVE ancestry(id) AS (SELECT ? UNION SELECT r.parent_region_id FROM region r JOIN ancestry a ON a.id=r.id WHERE r.parent_region_id IS NOT NULL)
            SELECT EXISTS(SELECT 1 FROM ancestry WHERE id=?)
            """, arguments: [parentID, id])
        guard cycle != true else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组不能包含自己或祖先) }
      }
      let names = next.keys.sorted()
      guard Set(names).isSubset(of: table.columns) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.分组操作字段无效)
      }
      let value = try json(next)
      if previous == nil {
        guard next[table.idKey] as? String == id else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组操作标识无效) }
        try db.execute(
          sql:
            "INSERT INTO \(table.rawValue)(\(table.revision),\(names.joined(separator:","))) VALUES (1,\(names.map { "json_extract(:image,'$.\($0)')" }.joined(separator:",")))",
          arguments: ["image": value])
      } else {
        guard Set(names) == Set(keys), !names.contains(table.idKey) else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.分组操作更新范围无效)
        }
        let assign = names.map { "\($0)=json_extract(:image,'$.\($0)')" }.joined(separator: ",")
        try db.execute(
          sql:
            "UPDATE \(table.rawValue) SET \(assign),\(table.revision)=\(table.revision)+1 WHERE \(table.idKey)=:id",
          arguments: ["image": value, "id": id])
      }
    } else {
      if table == .canvas_view {
        guard id != "atlas", id != "reading",
          try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM placement WHERE view_id=?)
              OR EXISTS(SELECT 1 FROM region WHERE view_id=?)
              OR EXISTS(SELECT 1 FROM workspace_settings WHERE
                (key GLOB 'canvas.question.*' AND json_extract(value_json,'$.canvasID')=?)
                OR (key GLOB 'board.pending.*' AND json_extract(value_json,'$.destination.id')=?))
            """, arguments: [id, id, id, id]) == false else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.该批次仍有依赖或已发生修改)
        }
        if try AtlasStore.activeCanvasID(db) == id {
          try AtlasStore.writeViewState(db, key: "activeCanvas", json: try writingJSON("atlas"))
        }
      }
      try db.execute(sql: "DELETE FROM \(table.rawValue) WHERE \(table.idKey)=?", arguments: [id])
    }
    if table == .content_node {
      let visible = next?["deleted_at"] is NSNull || next?["deleted_at"] == nil
      try db.execute(sql: """
        INSERT INTO index_outbox(entity_kind,entity_id,version_id,operation,created_at)
        SELECT 'content',id,current_version_id,?,? FROM content_node WHERE id=?
        """, arguments: [visible ? "upsert" : "delete", writingDate(), id])
    }
  }
}

func saveRegionBatch(_ db: Database, _ edits: [RegionEdit], title: String, id: String = UUID().uuidString,
                     actor: String = "user", following: (() throws -> [RegionEdit])? = nil) throws {
  var operations: [(RegionEdit, Int)] = []
  try applyCanvasOperations(db, edits, into: &operations)
  if let following { try applyCanvasOperations(db, following(), into: &operations) }
  try recordAppliedCanvasBatch(db, operations, title: title, id: id, actor: actor)
}

func recordAppliedCanvasBatch(_ db: Database, _ operations: [(RegionEdit, Int)], title: String,
                              id: String, actor: String) throws {
  guard !operations.isEmpty else { return }
  var history = try MapHistory.read(db)
  let stamp = writingDate()
  try db.execute(
    sql: """
      INSERT INTO change_batch(id,status,actor_kind,read_scope_json,write_scope_json,base_revisions_json,policy_revision_at_plan,summary,created_at,applied_at)
      SELECT ?,'applied',?,'[]','[]','{}',policy_revision,?,?,? FROM workspace WHERE singleton=1
      """, arguments: [id, actor, title, stamp, stamp])
  try recordCanvasOperations(db, operations, in: id, startingAt: 0)
  history.applied.append(id)
  history.undone.removeAll()
  try history.save(db)
}

func appendCanvasOperations(_ db: Database, _ edits: [RegionEdit], to batch: String) throws {
  var operations: [(RegionEdit, Int)] = []
  try applyCanvasOperations(db, edits, into: &operations)
  let next = try Int.fetchOne(db, sql: "SELECT coalesce(max(ordinal) + 1, 0) FROM change_operation WHERE batch_id=?",
    arguments: [batch]) ?? 0
  try recordCanvasOperations(db, operations, in: batch, startingAt: next)
}

private func applyCanvasOperations(_ db: Database, _ edits: [RegionEdit], into operations: inout [(RegionEdit, Int)]) throws {
  for edit in edits where (edit.before as NSDictionary?) != (edit.after as NSDictionary?) {
    let revision = try Int.fetchOne(db, sql: "SELECT \(edit.table.revision) FROM \(edit.table.rawValue) WHERE \(edit.table.idKey)=?",
      arguments: [edit.id]) ?? 0
    try edit.apply(db)
    operations.append((edit, revision))
  }
}

func recordCanvasOperations(_ db: Database, _ operations: [(RegionEdit, Int)], in batch: String, startingAt: Int) throws {
  for (index, operation) in operations.enumerated() {
    let (edit, revision) = operation
    try db.execute(
      sql: """
        INSERT INTO change_operation(id,batch_id,ordinal,operation_type,target_kind,target_id,facet,expected_revision,before_json,after_json)
        VALUES (?,?,?,?,?,?,?,?,?,?)
        """,
      arguments: [
        UUID().uuidString, batch, startingAt + index, edit.table == .semantic_relation ? "canvas_relation_edit" : "canvas_region_edit",
        edit.table.rawValue, edit.id, edit.table.facet, revision, try edit.before.map(json), try edit.after.map(json),
      ])
  }
  // Keep the history scope and initial revisions accurate when a growing answer extends the batch.
  let rows = try Row.fetchAll(db, sql: "SELECT target_kind,target_id,expected_revision FROM change_operation WHERE batch_id=? ORDER BY ordinal",
    arguments: [batch])
  var revisions = [String: Int]()
  var scope = [[String: String]]()
  for row in rows {
    let id: String = row["target_id"], kind: String = row["target_kind"]
    if revisions[id] == nil { revisions[id] = row["expected_revision"] }
    scope.append(["id": id, "kind": kind])
  }
  let encodedScope = try json(scope)
  try db.execute(sql: "UPDATE change_batch SET read_scope_json=?,write_scope_json=?,base_revisions_json=? WHERE id=?",
    arguments: [encodedScope, encodedScope, try json(revisions), batch])
}

extension AtlasStore {
  /// Only the visible relation head changes. Evidence, version rows and past questions remain addressable.
  static func changeRelationHead(_ db: Database, id: String, from old: String, to next: String,
                                 wasArchived: String? = nil, archived: String? = nil, title: String) throws {
    let before: Fields = ["current_version_id": old, "deleted_at": wasArchived as Any? ?? NSNull()]
    let after: Fields = ["current_version_id": next, "deleted_at": archived as Any? ?? NSNull()]
    try saveRegionBatch(db, [RegionEdit(.semantic_relation, id, before, after)], title: title)
  }

  static func replayRegionOperation(_ db: Database, row: Row, redo: Bool) throws {
    try regionOperation(row, redo: redo).apply(db)
  }

  static func regionOperation(_ row: Row, redo: Bool) throws -> RegionEdit {
    guard let table = RegionTable(rawValue: row["target_kind"]) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.分组操作类型无效)
    }
    func fields(_ key: String) throws -> Fields? {
      guard let value: String = row[key] else { return nil }
      guard let fields = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? Fields else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.分组操作快照无效)
      }
      return fields
    }
    let before = try fields("before_json"), after = try fields("after_json")
    return RegionEdit(table, row["target_id"], redo ? before : after, redo ? after : before)
  }

  public func canvasRegions() throws -> [CanvasRegion] { try canvasRegions(viewID: canvasID) }

  public func canvasRegions(viewID: String) throws -> [CanvasRegion] {
    try canvasDatabase.read { db in try Self.canvasRegions(db, viewID: viewID) }
  }

  static func canvasRegions(_ db: Database, viewID: String) throws -> [CanvasRegion] {
    try Row.fetchAll(
      db,
      sql: """
        SELECT r.*,coalesce(json_extract(s.value_json,'$'),t.title) AS region_title
        FROM region r LEFT JOIN topic t ON t.id=r.topic_id LEFT JOIN workspace_settings s ON s.key='region.title.' || r.id
        WHERE r.view_id=? ORDER BY r.rowid
        """, arguments: [viewID]
    ).map { r in
      .init(
        id: r["id"], viewID: viewID, title: (r["region_title"] as String?) ?? CoreL10n.Titles.未命名分组, topicID: r["topic_id"],
        parentID: r["parent_region_id"],
        frame: CGRect(
          x: r["x"] as Double, y: r["y"] as Double, width: r["width"] as Double,
          height: r["height"] as Double),
        collapsed: r["collapsed"], revision: r["revision"])
    }
  }

  /// A nil topic creates a topic with its first region. Supplying a topic creates another instance.
  @discardableResult public func createMapRegion(
    title: String, topicID: String? = nil, parentID: String? = nil, frame: CGRect,
    viewID: String? = nil, placementIDs: Set<String> = []
  ) throws -> String {
    try canvas(viewID ?? canvasID).insertMapRegion(title: title, topicID: topicID, parentID: parentID, frame: frame, viewID: viewID ?? canvasID, placementIDs: placementIDs)
  }

  func insertMapRegion(title: String, topicID: String?, parentID: String?, frame: CGRect?, viewID: String, placementIDs: Set<String> = []) throws -> String {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Errors.请输入分组名) }
    return try canvasDatabase.write { db in
      let bounds: CGRect
      if let frame { bounds = frame }
      else {
        let occupied = try Row.fetchAll(db, sql: "SELECT x,y,width,height FROM region WHERE view_id=?", arguments: [viewID]).map {
          CGRect(x: $0["x"] as Double, y: $0["y"] as Double, width: $0["width"] as Double, height: $0["height"] as Double)
        }
        let size = CGSize(width: 600, height: 400)
        bounds = CGRect(origin: CanvasFootprint.available(near: .zero, size: size, obstacles: occupied, viewport: size), size: size)
      }
      let geom = try Self.regionGeometry(bounds)

      guard
        try Bool.fetchOne(
          db, sql: "SELECT EXISTS(SELECT 1 FROM canvas_view WHERE id=?)", arguments: [viewID])
          == true
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布视图不存在) }
      if let parentID { try Self.requireRegion(db, parentID, in: viewID) }
      let id = UUID().uuidString
      let topic = topicID ?? UUID().uuidString
      let now = Date.now.ISO8601Format()
      var edits = [RegionEdit]()
      if topicID == nil {
        edits.append(
          .init(
            .topic, topic, nil,
            [
              "id": topic, "title": name, "description": "", "created_at": now,
              "deleted_at": NSNull(),
            ]))
      } else if try Bool.fetchOne(
        db, sql: "SELECT EXISTS(SELECT 1 FROM topic WHERE id=? AND deleted_at IS NULL)",
        arguments: [topic]) != true
      {
        throw AtlasStoreError.invalid(CoreL10n.Errors.分组不存在)
      }
      var state: Fields = [
        "id": id, "view_id": viewID, "topic_id": topic,
        "parent_region_id": parentID as Any? ?? NSNull(), "collapsed": 0,
      ]
      state.merge(geom) { _, value in value }
      edits.append(.init(.region, id, nil, state))
      let key = "region.title." + id
      edits.append(
        .init(
          .workspace_settings, key, nil,
          ["key": key, "value_json": try json(name), "updated_at": now]))
      var groupedTargets = Set<String>()
      for entrance in placementIDs.sorted() {
        let placement = try Self.placementState(db, entrance)
        guard placement["view_id"] as? String == viewID else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.所选卡片已离开当前图谱)
        }
        let target = try Self.targetOf(placement)
        if groupedTargets.insert(target.kind + ":" + target.id).inserted {
          edits += try Self.joinEdits(db, placement: placement, topic: topic)
        }
        edits.append(try .patch(db, .placement, entrance, ["parent_region_id": id]))
      }
      try saveRegionBatch(db, edits, title: CoreL10n.Titles.新建分组("\(name)"))
      return id
    }
  }

  private static func requireRegion(_ db: Database, _ id: String, in view: String) throws {
    guard
      try Bool.fetchOne(
        db, sql: "SELECT EXISTS(SELECT 1 FROM region WHERE id=? AND view_id=?)",
        arguments: [id, view]) == true
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组与画布不匹配) }
  }

  static func regionGeometry(_ frame: CGRect) throws -> Fields {
    guard frame.origin.x.isFinite, frame.origin.y.isFinite, frame.size.width.isFinite,
      frame.size.height.isFinite, frame.size.width > 0, frame.size.height > 0
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组边界无效) }
    return [
      "x": Double(frame.minX), "y": Double(frame.minY), "width": Double(frame.width),
      "height": Double(frame.height),
    ]
  }

  public func renameMapRegion(_ id: String, title: String) throws {
    try editMapRegion(id, title: title, frame: nil)
  }

  /// Finishing the inline name is part of the group creation while that command is still current.
  @discardableResult public func nameNewMapRegion(_ id: String, title: String, creationBatch: String) throws -> Bool {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Errors.请输入分组名称) }
    return try canvasDatabase.write { db in
      guard try MapHistory.read(db).applied.last == creationBatch else { return false }
      let key = "region.title." + id
      let rows = try Row.fetchAll(db, sql: """
        SELECT id,target_kind,target_id,after_json FROM change_operation
        WHERE batch_id=? AND before_json IS NULL
        AND ((target_kind='workspace_settings' AND target_id=?) OR
             (target_kind='topic' AND target_id=(SELECT topic_id FROM region WHERE id=?)))
        """, arguments: [creationBatch, key, id])
      guard rows.contains(where: { ($0["target_id"] as String) == key }) else { return false }
      for row in rows {
        let kind: String = row["target_kind"]
        let target: String = row["target_id"]
        let raw: String = row["after_json"]
        guard let table = RegionTable(rawValue: kind),
          var after = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Fields,
          try (table.image(db, id: target, keys: Set(after.keys)) as NSDictionary?) == (after as NSDictionary)
        else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组已改变) }
        let field = table == .topic ? "title" : "value_json"
        let value = table == .topic ? name : try json(name)
        try RegionEdit.patch(db, table, target, [field: value]).apply(db)
        after[field] = value
        try db.execute(sql: "UPDATE change_operation SET after_json=? WHERE id=?", arguments: [try json(after), row["id"] as String])
      }
      try db.execute(sql: "UPDATE change_batch SET summary=? WHERE id=?", arguments: [CoreL10n.Titles.新建分组(name), creationBatch])
      return true
    }
  }

  public func editMapRegion(_ id: String, title: String, frame: CGRect?) throws {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Errors.请输入分组名) }
    try canvasDatabase.write { db in
      guard try String.fetchOne(db, sql: "SELECT id FROM region WHERE id=? AND view_id=atlas_canvas_id()", arguments: [id]) != nil
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组不存在) }
      let key = "region.title." + id
      let edit: RegionEdit
      if try RegionTable.workspace_settings.image(db, id: key, keys: ["key"]) != nil {
        edit = try .patch(db, .workspace_settings, key, ["value_json": try json(name)])
      } else {
        edit = .init(
          .workspace_settings, key, nil,
          ["key": key, "value_json": try json(name), "updated_at": Date.now.ISO8601Format()])
      }
      var edits = [edit]
      if let frame { edits += try Self.manualRegionResize(db, id, fields: Self.regionGeometry(frame)) }
      try saveRegionBatch(db, edits, title: CoreL10n.Status.编辑分组名称与边界)
    }
  }

  public func deleteMapRegion(_ id: String) throws {
    try canvasDatabase.write { db in
      try Self.requireRegion(db, id, in: canvasID)
      guard let original = try RegionTable.region.image(db, id: id, keys: RegionTable.region.columns)
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组不存在) }
      var edits = [RegionEdit]()
      for table in [RegionTable.placement, .region] {
        let children = try String.fetchAll(db, sql: "SELECT id FROM \(table.rawValue) WHERE view_id=? AND parent_region_id=?", arguments: [canvasID,id])
        for child in children {
          edits.append(try .patch(db, table, child, ["parent_region_id": original["parent_region_id"] ?? NSNull()]))
        }
      }
      edits += try BoardSpatialLayout.setting(db, key: "region.pin." + id, value: nil)
      edits.append(.init(.region, id, original, nil))
      try saveRegionBatch(db, edits, title: CoreL10n.Boards.ungroup)
    }
  }

  private static func manualRegionResize(_ db: Database, _ id: String, fields: Fields) throws -> [RegionEdit] {
    let resize = try RegionEdit.patch(db, .region, id, fields)
    guard (resize.before as NSDictionary?) != (resize.after as NSDictionary?) else { return [] }
    return try [resize] + BoardSpatialLayout.setting(db, key: "region.pin." + id, value: "true")
  }

  public func resizeMapRegion(_ id: String, frame: CGRect) throws {
    let fields = try Self.regionGeometry(frame)
    try canvasDatabase.write { db in
      try Self.requireRegion(db, id, in: canvasID)
      try saveRegionBatch(db, Self.manualRegionResize(db, id, fields: fields), title: CoreL10n.Status.调整分组边界)
    }
  }

  public func setRegionCollapsed(_ id: String, collapsed: Bool) throws {
    try canvasDatabase.write { db in
      try Self.requireRegion(db, id, in: canvasID)
      try saveRegionBatch(
        db, [.patch(db, .region, id, ["collapsed": collapsed ? 1 : 0])],
        title: collapsed ? CoreL10n.Status.折叠分组 : CoreL10n.Status.展开分组) {
        guard !collapsed else { return [] }
        return try Self.canvasNudge(db, regions: [id])
      }
    }
  }

  public func setRegionParent(_ id: String, parentID: String?) throws {
    try canvasDatabase.write { db in
      guard
        let view = try String.fetchOne(
          db, sql: "SELECT view_id FROM region WHERE id=? AND view_id=atlas_canvas_id()", arguments: [id])
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组不存在) }
      if let parentID {
        try Self.requireRegion(db, parentID, in: view)

      }
      try saveRegionBatch(
        db, [.patch(db, .region, id, ["parent_region_id": parentID as Any? ?? NSNull()])],
        title: CoreL10n.Status.改变分组嵌套)
    }
  }

  public func moveCanvasSelection(
    regionIDs: Set<String>, placementIDs: Set<String>, dx: Double, dy: Double,
    viewID: String? = nil, batchID: String = UUID().uuidString
  ) throws {
    if let viewID, viewID != canvasID {
      return try canvas(viewID).moveCanvasSelection(regionIDs: regionIDs, placementIDs: placementIDs, dx: dx, dy: dy, batchID: batchID)
    }
    let viewID = canvasID
    guard dx.isFinite, dy.isFinite else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布位移无效) }
    guard dx != 0 || dy != 0 else { return }
    try canvasDatabase.write { db in
      let selected = try json(regionIDs.sorted())
      let placements = try json(placementIDs.sorted())
      let regions = try Row.fetchAll(
        db,
        sql: """
          WITH RECURSIVE owned(id) AS (SELECT r.id FROM region r JOIN json_each(?) j ON j.value=r.id WHERE view_id=?
            UNION SELECT r.id FROM region r JOIN owned o ON r.parent_region_id=o.id WHERE r.view_id=?)
          SELECT r.id,r.x,r.y FROM owned JOIN region r USING(id)
          """, arguments: [selected, viewID, viewID])
      let ids = Set(regions.map { $0["id"] as String })
      let members = try Row.fetchAll(
        db,
        sql:
          "SELECT id,x,y,reader_state_json FROM placement WHERE view_id=? AND (id IN (SELECT value FROM json_each(?)) OR parent_region_id IN (SELECT value FROM json_each(?)))",
        arguments: [viewID, placements, try json(ids.sorted())])
      guard regionIDs.isSubset(of: ids),
        placementIDs.isSubset(of: Set(members.map { $0["id"] as String }))
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.选中的分组或卡片已改变) }
      var edits = [RegionEdit]()
      for (table, rows) in [(RegionTable.region, regions), (.placement, members)] {
        for row in rows {
          let x: Double = row["x"]
          let y: Double = row["y"]
          var values: Fields = ["x": x + dx, "y": y + dy]
          if table == .placement, placementIDs.contains(row["id"]), let state: String = row["reader_state_json"],
             var board = try? JSONDecoder().decode(BoardPlacement.self, from: Data(state.utf8)) {
            board.pinLayout()
            values["reader_state_json"] = try Self.mergedBoardState(state, board)
          }
          edits.append(try .patch(db, table, row["id"], values))
        }
      }
      for id in regionIDs.sorted() { edits += try BoardSpatialLayout.setting(db, key: "region.pin." + id, value: "true") }
      try saveRegionBatch(db, edits, title: CoreL10n.Status.整体移动分组与卡片, id: batchID)
    }
  }
}

extension AtlasStore {
  static func placementState(_ db: Database, _ id: String) throws -> Fields {
    guard
      let state = try RegionTable.placement.image(db, id: id, keys: RegionTable.placement.columns),
      state["view_id"] as? String == CanvasScope.id
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布卡片不存在) }
    return state
  }

  private static func targetOf(_ p: Fields) throws -> (kind: String, id: String) {
    guard let kind = p["target_kind"] as? String, ["turn", "content", "document"].contains(kind),
      let id = p[kind + "_id"] as? String
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.卡片引用无效) }
    return (kind, id)
  }

  private static func joinEdits(_ db: Database, placement p: Fields, region: String) throws
    -> [RegionEdit]
  {
    guard let view = p["view_id"] as? String else { throw AtlasStoreError.invalid(CoreL10n.Errors.卡片视图无效) }
    try requireRegion(db, region, in: view)
    guard
      let topic = try String.fetchOne(
        db, sql: "SELECT topic_id FROM region WHERE id=?", arguments: [region])
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.这个分组缺少归属信息) }
    return try joinEdits(db, placement: p, topic: topic)
  }

  private static func joinEdits(_ db: Database, placement p: Fields, topic: String) throws -> [RegionEdit] {
    let t = try targetOf(p)
    if try String.fetchOne(
      db,
      sql: "SELECT id FROM topic_membership WHERE topic_id=? AND target_kind=? AND \(t.kind)_id=?",
      arguments: [topic, t.kind, t.id]) != nil
    {
      return []
    }
    let id = UUID().uuidString
    var values: Fields = [
      "id": id, "topic_id": topic, "target_kind": t.kind, "turn_id": NSNull(),
      "content_id": NSNull(), "document_id": NSNull(),
    ]
    values[t.kind + "_id"] = t.id
    return [.init(.topic_membership, id, nil, values)]
  }

  public func assignPlacementRegion(placementID: String, regionID: String?) throws {
    try canvasDatabase.write { db in
      let state = try Self.placementState(db, placementID)
      guard state["parent_region_id"] as? String != regionID else { return }
      let entries = try Self.mapEntries(db)
      guard let entry = entries.first(where: { $0.id == placementID }) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.画布卡片不存在)
      }
      let regions = try Self.canvasRegions(db, viewID: CanvasScope.id)
      var edits: [RegionEdit] = []
      let size = CanvasFootprint.reserved(entry).size
      let point: CGPoint
      if let regionID {
        edits = try Self.joinEdits(db, placement: state, region: regionID)
        guard let region = regions.first(where: { $0.id == regionID }) else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.分组不存在)
        }
        let origin = CGPoint(x: region.frame.minX + BoardLayoutEngine.padding, y: region.frame.minY + BoardLayoutEngine.header)
        let members = entries.filter { $0.regionID == regionID }.map { CanvasFootprint.reserved($0) }
        point = CanvasFootprint.belowObstacles(CGRect(origin: origin, size: size),
          obstacles: members + regions.filter { $0.parentID == regionID }.map(\.frame)).origin
      } else {
        point = CanvasFootprint.available(near: CGPoint(x: entry.x, y: entry.y), size: size,
          obstacles: entries.filter { $0.id != placementID }.map { CanvasFootprint.reserved($0) } + regions.map(\.frame),
          viewport: CGSize(width: 1200, height: 800))
      }
      var patch: Fields = ["parent_region_id": regionID as Any? ?? NSNull(), "x": point.x, "y": point.y]
      if let raw = state["reader_state_json"] as? String, var board = entry.board {
        board.pinLayout()
        patch["reader_state_json"] = try Self.mergedBoardState(raw, board)
      }
      edits.append(try .patch(db, .placement, placementID, patch))
      try saveRegionBatch(db, edits, title: regionID == nil ? CoreL10n.Status.移出分组 : CoreL10n.Status.移入分组) {
        try Self.canvasNudge(db, cards: [placementID], regions: Set(regionID.map { [$0] } ?? []))
      }
    }
  }

  public func joinMapRegion(placementID: String, regionID: String, x: Double, y: Double, batchID: String = UUID().uuidString) throws {
    guard x.isFinite, y.isFinite else { throw AtlasStoreError.invalid(CoreL10n.Errors.卡片位置无效) }
    try canvasDatabase.write { db in
      let p = try Self.placementState(db, placementID)
      var changes = try Self.joinEdits(db, placement: p, region: regionID)
      var patch: Fields = ["parent_region_id": regionID, "x": x, "y": y]
      if let raw = p["reader_state_json"] as? String,
         var meta = try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8)) {
        meta.pinLayout()
        patch["reader_state_json"] = try Self.mergedBoardState(raw, meta)
      }
      changes.append(try .patch(db, .placement, placementID, patch))
      try saveRegionBatch(db, changes, title: CoreL10n.Status.移入分组, id: batchID)
    }
  }

  public func joinMapRegion(placementIDs: Set<String>, regionID: String, origin: CGPoint) throws {
    guard origin.x.isFinite, origin.y.isFinite, !placementIDs.isEmpty else { return }
    try canvasDatabase.write { db in
      let entries = try Self.mapEntries(db).filter { placementIDs.contains($0.id) }
      guard entries.count == placementIDs.count else { throw AtlasStoreError.invalid(CoreL10n.Errors.所选卡片已改变) }
      let left = entries.map(\.x).min() ?? 0
      let top = entries.map(\.y).min() ?? 0
      var grouped = Set<String>()
      var changes: [RegionEdit] = []
      for entry in entries {
        let placement = try Self.placementState(db, entry.id)
        if grouped.insert(entry.kind + ":" + entry.target).inserted {
          changes += try Self.joinEdits(db, placement: placement, region: regionID)
        }
        var patch: Fields = ["parent_region_id": regionID, "x": entry.x - left + origin.x, "y": entry.y - top + origin.y]
        if let raw = placement["reader_state_json"] as? String,
          var board = entry.board {
          board.pinLayout()
          patch["reader_state_json"] = try Self.mergedBoardState(raw, board)
        }
        changes.append(try .patch(db, .placement, entry.id, patch))
      }
      try saveRegionBatch(db, changes, title: CoreL10n.Status.归入分组)
    }
  }

  public func leaveMapRegion(placementID: String) throws {
    try leaveMapRegions(placementIDs: [placementID])
  }

  public func leaveMapRegions(placementIDs: Set<String>) throws {
    try canvasDatabase.write { db in
      let edits = try placementIDs.sorted().map {
        try RegionEdit.patch(db, .placement, $0, ["parent_region_id": NSNull()])
      }
      try saveRegionBatch(db, edits, title: CoreL10n.Status.移出分组)
    }
  }

  /// Read all context-menu memberships once per canvas refresh.
  public func placementTopics() throws -> [String: Set<String>] {
    try canvasDatabase.read { db in
      let rows = try Row.fetchAll(db, sql: """
        WITH targets AS MATERIALIZED (
          SELECT id, target_kind, coalesce(content_id, document_id, turn_id) AS target
          FROM placement WHERE view_id=atlas_canvas_id()
        )
        SELECT p.id, m.topic_id FROM topic_membership m JOIN targets p
          ON p.target_kind=m.target_kind AND p.target=coalesce(m.content_id, m.document_id, m.turn_id)
        """)
      var result = [String: Set<String>]()
      for row in rows { result[row["id"], default: []].insert(row["topic_id"]) }
      return result
    }
  }

  public func topicIDsForPlacement(_ id: String) throws -> Set<String> {
    try canvasDatabase.read { db in
      let t = try Self.targetOf(Self.placementState(db, id))
      return Set(
        try String.fetchAll(
          db, sql: "SELECT topic_id FROM topic_membership WHERE target_kind=? AND \(t.kind)_id=?",
          arguments: [t.kind, t.id]))
    }
  }

  public func departurePlacements(placementID: String, topicID: String) throws -> [String] {
    try canvasDatabase.read { db in try Self.departures(db, placementID, topicID).entrances }
  }

  private static func departures(_ db: Database, _ placement: String, _ topic: String) throws -> (
    member: String?, entrances: [String]
  ) {
    let t = try targetOf(placementState(db, placement))
    let m = try String.fetchOne(
      db, sql: "SELECT id FROM topic_membership WHERE topic_id=? AND \(t.kind)_id=?",
      arguments: [topic, t.id])
    let entries = try String.fetchAll(
      db,
      sql:
        "SELECT p.id FROM placement p JOIN region r ON r.id=p.parent_region_id AND r.view_id=p.view_id WHERE p.\(t.kind)_id=? AND r.topic_id=? ORDER BY p.view_id,p.id",
      arguments: [t.id, topic])
    return (m, entries)
  }

  public func leaveMapTopic(
    placementID: String, topicID: String, expectedEntrances: Set<String>? = nil
  ) throws {
    try canvasDatabase.write { db in
      let (member, ids) = try Self.departures(db, placementID, topicID)
      if let expectedEntrances, Set(ids) != expectedEntrances {
        throw AtlasStoreError.invalid(CoreL10n.Errors.卡片范围已发生变化)
      }
      var edits = try ids.map {
        try RegionEdit.patch(db, .placement, $0, ["parent_region_id": NSNull()])
      }
      if let member,
        let old = try RegionTable.topic_membership.image(
          db, id: member, keys: RegionTable.topic_membership.columns)
      {
        edits.append(.init(.topic_membership, member, old, nil))
      }
      try saveRegionBatch(db, edits, title: CoreL10n.Status.移出分组并保留卡片)
    }
  }

  @discardableResult public func copyMapEntrance(placementID: String, regionID: String) throws
    -> String
  {
    try canvasDatabase.write { db in try Self.copyEntrance(db, placementID, regionID, existing: nil) }
  }

  static func copyEntrance(_ db: Database, _ entry: String, _ region: String, existing: MapEntry?)
    throws -> String
  {
    var state = try placementState(db, entry)
    let target = try targetOf(state)
    if let existing {
      guard existing.target == target.id, existing.kind == target.kind,
        (state["parent_region_id"] as? String) == existing.regionID,
        (state["x"] as? Double) == existing.x, (state["y"] as? Double) == existing.y,
        (state["display_mode"] as? String == "reading") == existing.expanded
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.原卡片已变更) }
    }
    var edits = try joinEdits(db, placement: state, region: region)
    let id = UUID().uuidString
    guard let r = try RegionTable.region.image(db, id: region, keys: ["x", "y"]) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.目标分组不存在)
    }
    let entries = try mapEntries(db)
    guard let source = entries.first(where: { $0.id == entry }) else { throw AtlasStoreError.invalid(CoreL10n.Errors.找不到原卡片) }
    let point = CanvasFootprint.available(near: CGPoint(x: (r["x"] as? Double ?? 0) + 24, y: (r["y"] as? Double ?? 0) + 48),
      size: CanvasFootprint.reserved(source).size, obstacles: entries.map { CanvasFootprint.reserved($0) },
      viewport: CGSize(width: 1200, height: 800))
    state["id"] = id
    state["parent_region_id"] = region
    state["x"] = Double(point.x)
    state["y"] = Double(point.y)
    // Each entrance starts with its own reader, while preserving the user's chosen card size.
    state["display_mode"] = "overview"
    if let raw = state["reader_state_json"] as? String,
      var board = try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8)) {
      board.boardID = nil
      board.sourceKey = nil
      board.parent = nil
      board.moduleKey = nil
      board.pinLayout()
      state["reader_state_json"] = try mergedBoardState(raw, board)
    } else {
      state["reader_state_json"] = "{}"
    }
    edits.append(.init(.placement, id, nil, state))
    try saveRegionBatch(db, edits, title: CoreL10n.Status.在分组中添加引用卡片)
    return id
  }

  /// Paste placements at the destination without assigning topic membership by geometry.
  public func pasteCanvasReferences(_ references: [CanvasReference], at origin: CGPoint) throws -> [String] {
    try pasteCanvasObjects(references, at: origin).cards
  }

  /// Roots precede children in the insertion batch, so reverse replay removes children first.
  public func pasteCanvasObjects(_ references: [CanvasReference], regions: [CanvasRegion] = [],
                                 at origin: CGPoint, duplicate: Bool = false, exact: Bool = false) throws -> (cards: [String], regions: [String]) {
    guard references.first != nil || !regions.isEmpty else { return ([], []) }
    return try canvasDatabase.write { db in
      var edits: [RegionEdit] = []
      var ids: [String] = []
      let group = (references.map { CanvasFootprint.reserved($0.entry) } + regions.map(\.frame))
        .reduce(CGRect.null) { $0.union($1) }
      let anchor = regions.first?.frame.origin ?? CGPoint(x: references[0].entry.x, y: references[0].entry.y)
      let requested = CGPoint(x: origin.x + group.minX - anchor.x, y: origin.y + group.minY - anchor.y)
      let saved = Dictionary(uniqueKeysWithValues: try Self.mapEntries(db).map { ($0.id, $0) })
      let destination = duplicate || exact || !regions.isEmpty ? requested : CanvasFootprint.available(near: requested, size: group.size,
        obstacles: saved.values.map { CanvasFootprint.reserved($0) }, viewport: CGSize(width: 1200, height: 800))
      let dx = destination.x - group.minX, dy = destination.y - group.minY
      var groupIDs = [String: String]()
      for r in regions {
        let id = writingID()
        guard groupIDs[r.id] == nil else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组已改变) }
        var state = try Self.regionGeometry(r.frame.offsetBy(dx: dx, dy: dy))
        state["id"] = id
        state["view_id"] = CanvasScope.id
        state["topic_id"] = r.topicID as Any? ?? NSNull()
        state["parent_region_id"] = r.parentID.flatMap { groupIDs[$0] ?? (duplicate ? $0 : nil) } as Any? ?? NSNull()
        state["collapsed"] = r.collapsed ? 1 : 0
        edits.append(.init(.region, id, nil, state))
        edits += try BoardSpatialLayout.setting(db, key: "region.title." + id, value: writingJSON(r.title))
        edits += try BoardSpatialLayout.setting(db, key: "region.pin." + id, value: "true")
        groupIDs[r.id] = id
      }
      let sourceIDs = references.map { $0.entry.id }
      guard Set(sourceIDs).count == sourceIDs.count else { throw AtlasStoreError.invalid(CoreL10n.Errors.选中的画布卡片已改变) }
      let cardIDs = Dictionary(uniqueKeysWithValues: sourceIDs.map { ($0, writingID()) })
      var versionPins = [String: [String: String]]()
      for ref in references {
        let entry = ref.entry
        let id = cardIDs[entry.id]!
        var target = entry.target
        let x = destination.x + (entry.x - group.minX), y = destination.y + (entry.y - group.minY)
        guard abs(x) < 1e12, abs(y) < 1e12 else { throw AtlasStoreError.invalid(CoreL10n.Errors.粘贴位置超出画布) }
        let table: String
        switch entry.kind {
        case "document": table = "document"
        case "content": table = "content_node"
        case "turn": table = "inquiry_turn"
        default: throw AtlasStoreError.invalid(CoreL10n.Errors.未知的画布卡片)
        }
        let query = entry.kind == "turn"
          ? "SELECT 1 FROM inquiry_turn t JOIN content_node q ON q.id=t.question_node_id WHERE t.id=? AND q.deleted_at IS NULL"
          : "SELECT 1 FROM " + table + " WHERE id=? AND deleted_at IS NULL"
        guard try Int.fetchOne(db, sql: query, arguments: [entry.target]) != nil else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.引用的材料已移除)
        }
        if let pin = ref.pin {
          let setting: String?
          switch entry.kind {
          case "turn":
            guard try Int.fetchOne(db, sql: "SELECT 1 FROM generation_run WHERE id=? AND turn_id=?", arguments: [pin, entry.target]) != nil
            else { throw AtlasStoreError.invalid(CoreL10n.Errors.引用的回答版本无法打开) }
            setting = "map.shown-runs"
          default:
            let sql = entry.kind == "document"
              ? "SELECT d.kind FROM document_version v JOIN document d ON d.id=v.document_id WHERE v.id=? AND d.id=?"
              : "SELECT 'idea' FROM content_version WHERE id=? AND node_id=?"
            guard let kind = try String.fetchOne(db, sql: sql, arguments: [pin, entry.target]) else {
              throw AtlasStoreError.invalid(CoreL10n.Errors.引用的材料版本无法打开)
            }
            setting = kind == "pdf" ? "map.pdf-versions" : nil
          }
          if let setting {
            let key = "view." + CanvasScope.key(setting)
            if versionPins[key] == nil {
              let raw = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: [key]) ?? "{}"
              versionPins[key] = try JSONDecoder().decode([String: String].self, from: Data(raw.utf8))
            }
            versionPins[key]?[id] = pin
          } else {
            edits += try BoardSpatialLayout.setting(db, key: "view.map.writing." + id,
              value: json(["pinnedVersion": pin, "editing": false] as Fields))
          }
        }
        var readerState = "{}"
        if var board = entry.board, try Self.matchesBoardReference(db, entry: entry, local: saved[entry.id]) {
          board.boardID = nil
          board.sourceKey = nil
          board.parent = board.parent.flatMap { cardIDs[$0] }
          board.moduleKey = nil
          board.pinLayout()
          if duplicate, entry.kind == "content", let content = try Row.fetchOne(db, sql: """
            SELECT n.title,v.body_markdown FROM content_node n JOIN content_version v ON n.current_version_id=v.id WHERE n.id=?
            """, arguments: [target]) {
            target = writingID()
            try Self.newBoardContent(db, id: target)
            edits.append(try Self.boardContentEdit(db, id: target, title: content["title"], body: content["body_markdown"],
              imageAsset: board.imageAsset))
          }
          readerState = try Self.mergedBoardState("{}", board)
        }
        if let page = entry.page {
          guard try String.fetchOne(db, sql: "SELECT document_id FROM document_version WHERE id=?", arguments: [page.version]) == entry.target
          else { throw AtlasStoreError.invalid(CoreL10n.Errors.无法复制这一页的来源版本) }
          readerState = String(decoding: try JSONEncoder().encode(["pdf_page": page]), as: UTF8.self)
        }
        let parent = entry.regionID.flatMap { groupIDs[$0] ?? (duplicate && regions.isEmpty ? $0 : nil) }
        let state: Fields = ["id": id, "view_id": CanvasScope.id, "target_kind": entry.kind, entry.kind + "_id": target,
          "parent_region_id": parent as Any? ?? NSNull(), "x": x, "y": y, "width": entry.readingWidth ?? 248,
          "height": entry.readingHeight ?? 116, "display_mode": entry.page != nil || (duplicate && entry.expanded) ? "reading" : "overview", "reader_state_json": readerState]
        if duplicate, target != entry.target, let region = entry.regionID,
          let topic = try String.fetchOne(db, sql: "SELECT topic_id FROM region WHERE id=? AND view_id=atlas_canvas_id()", arguments: [region]) {
          edits += try Self.joinEdits(db, placement: state, topic: topic)
        }
        edits.append(.init(.placement, id, nil, state))
        ids.append(id)
      }
      for (key, pins) in versionPins.sorted(by: { $0.key < $1.key }) {
        edits += try BoardSpatialLayout.setting(db, key: key, value: writingJSON(pins))
      }
      try saveRegionBatch(db, edits, title: duplicate ? CoreL10n.Craft.duplicate : CoreL10n.Status.粘贴卡片引用)
      return (ids, regions.filter { $0.parentID.flatMap { groupIDs[$0] } == nil }.compactMap { groupIDs[$0.id] })
    }
  }

  private static func matchesBoardReference(_ db: Database, entry: MapEntry, local: MapEntry?) throws -> Bool {
    if let local { return local.target == entry.target && local.board == entry.board }
    // Pasting between boards of the same project must retain the verified source artwork.
    guard let raw = try String.fetchOne(db, sql: """
      SELECT reader_state_json FROM placement WHERE id=? AND coalesce(turn_id,content_id,document_id)=?
      """, arguments: [entry.id, entry.target]) else { return false }
    return (try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8))) == entry.board
  }

  static func removeCanvasEntrances(_ db: Database, _ entries: [MapEntry]) throws {
    var changes = [RegionEdit]()
    for e in entries {
      let full = try placementState(db, e.id)
      guard (full["x"] as? Double) == e.x, (full["y"] as? Double) == e.y,
        (full["parent_region_id"] as? String) == e.regionID
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.卡片布局已发生变化) }
      changes.append(.init(.placement, e.id, full, nil))
    }
    try saveRegionBatch(db, changes, title: CoreL10n.Status.移出画布)
  }
}

/// Presentation only. Proxy endpoints are region IDs; semantic edges keep their original IDs.
public struct CanvasRegionTree: Sendable {
  public let regions: [String: CanvasRegion]
  private let parents: [String: String]
  private let proxyParents: [String: String]
  public init(_ source: [CanvasRegion]) {
    regions = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
    let byID = regions
    parents = Dictionary(
      uniqueKeysWithValues: source.compactMap { r in r.parentID.map { (r.id, $0) } })
    var proxies = [String: String]()
    for r in source {
      var cursor = Optional(r.id)
      var visited = Set<String>()
      var visibleCollapsed: String?
      while let id = cursor, visited.insert(id).inserted, let region = byID[id] {
        if region.collapsed { visibleCollapsed = id }
        cursor = region.parentID
      }
      proxies[r.id] = visibleCollapsed
    }
    proxyParents = proxies
  }
  public func collapsedOwner(of regionID: String?) -> String? {
    regionID.flatMap { proxyParents[$0] }
  }
  public func hides(_ region: CanvasRegion) -> Bool { collapsedOwner(of: region.parentID) != nil }
  public func path(to regionID: String?, naming: (CanvasRegion) -> String) -> String {
    var names: [String] = [], seen = Set<String>(), next = regionID
    while let id = next, seen.insert(id).inserted, let region = regions[id] {
      names.append(naming(region))
      next = region.parentID
    }
    return names.isEmpty ? CoreL10n.Status.未分组 : names.reversed().joined(separator: " › ")
  }
  public func belongsToSelection(_ regionID: String?, selected: Set<String>) -> Bool {
    guard !selected.isEmpty else { return false }
    var id = regionID
    var seen = Set<String>()
    while let current = id, seen.insert(current).inserted {
      if selected.contains(current) { return true }
      id = parents[current]
    }
    return false
  }
}

public struct RegionDepartureEntry: Identifiable, Sendable {
  public let id, viewTitle, regionTitle: String
  public let x, y: Double
}
extension AtlasStore {
  public func previewTopicDeparture(placementID: String, topicID: String) throws
    -> [RegionDepartureEntry]
  {
    try canvasDatabase.read { db in
      let ids = try Self.departures(db, placementID, topicID).entrances
      return try Row.fetchAll(
        db,
        sql: """
          SELECT p.id,v.title AS view_title,coalesce(json_extract(s.value_json,'$'),t.title) AS region_title,p.x,p.y
          FROM placement p JOIN canvas_view v ON v.id=p.view_id JOIN region r ON r.id=p.parent_region_id
          LEFT JOIN topic t ON t.id=r.topic_id LEFT JOIN workspace_settings s ON s.key='region.title.' || r.id
          WHERE p.id IN (SELECT value FROM json_each(?)) ORDER BY p.view_id,p.id
          """, arguments: [try json(ids)]
      ).map { row in
        RegionDepartureEntry(
          id: row["id"], viewTitle: row["view_title"], regionTitle: (row["region_title"] as String?) ?? CoreL10n.Titles.未命名分组,
          x: row["x"], y: row["y"])
      }
    }
  }
}
