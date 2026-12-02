import Foundation
import GRDB

struct BoardRevisionState {
  private static let tables: [RegionTable] = [.placement, .region, .content_node, .topic, .semantic_relation, .workspace_settings]
  private var rows: [RegionTable: [String: Fields]] = [:]

  init(_ db: Database) throws {
    for table in Self.tables {
      let filter = table == .workspace_settings ? """
         WHERE key GLOB 'region.title.*' OR key GLOB 'edge.label.*' OR key GLOB 'view.map.relation-pair.*'
        """ : ""
      let columns = table.columns.union([table.idKey]).sorted().joined(separator: ",")
      rows[table] = try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: "SELECT \(columns) FROM \(table.rawValue)\(filter)").map { row in
        (row[table.idKey] as String, RegionTable.fields(row, keys: table.columns))
      })
    }
  }

  static func fields(_ json: String?) -> Fields? {
    json.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? Fields }
  }

  func edits(_ row: Row, canvasHints: [String: String]) throws -> [RegionEdit] {
    let operation: String = row["operation_type"], kind: String = row["target_kind"]
    let target: String = row["target_id"]
    switch operation {
    case "canvas_region_edit", "canvas_relation_edit":
      guard let table = RegionTable(rawValue: kind), Self.tables.contains(table),
        table != .workspace_settings || target.hasPrefix("region.title.") || target.hasPrefix("edge.label.")
          || target.hasPrefix("view.map.relation-pair.") else { return [] }
      return [try AtlasStore.regionOperation(row, redo: true)]
    case "map_placement":
      let view = rows[.placement]?[target]?["view_id"] as? String ?? canvasHints[target] ?? "atlas"
      func entry(_ column: String) throws -> Fields? {
        guard let raw: String = row[column] else { return nil }
        let value = try organizationDecode(MapEntry.self, raw)
        return try Self.placement(view: view, kind: value.kind, target: value.target,
          region: value.regionID, x: value.x, y: value.y, width: value.readingWidth ?? 248,
          height: value.readingHeight ?? 116, reader: value.board.map(writingJSON) ?? "{}")
      }
      return [try .init(.placement, target, entry("before_json"), entry("after_json"))]
    case "move" where kind == "placement":
      // The legacy reading table records the previous position in its own view.
      guard rows[.placement]?[target]?["view_id"] as? String != "reading" else { return [] }
      return [.init(.placement, target, Self.fields(row["before_json"]), Self.fields(row["after_json"]))]
    case "undo_organization":
      guard let original: String = row["rollback_of_batch_id"] else { return [] }
      return try organizationEdit(row, batch: original, undo: true, hints: canvasHints)
    case "move", "rewrite", "addEntrance", "removeEntrance", "relate":
      return try organizationEdit(row, batch: row["batch_id"], undo: false, hints: canvasHints)
    default:
      return []
    }
  }

  private static func placement(view: String, kind: String, target: String, region: String?, x: Double, y: Double,
                                width: Double, height: Double, reader: String) -> Fields {
    ["view_id": view, "target_kind": kind, "\(kind)_id": target,
      "parent_region_id": region as Any? ?? NSNull(), "x": x, "y": y, "width": width, "height": height, "reader_state_json": reader]
  }

  private func organizationEdit(_ row: Row, batch: String, undo: Bool, hints: [String: String]) throws -> [RegionEdit] {
    guard let objectJSON: String = row[undo ? "after_json" : "before_json"],
          let editJSON: String = row[undo ? "before_json" : "after_json"] else { return [] }
    let object = try organizationDecode(OrganizationObject.self, objectJSON)
    let edit = try organizationDecode(OrganizationEdit.self, editJSON)
    let view = hints[object.id] ?? rows[.placement]?[object.id]?["view_id"] as? String
      ?? object.region.flatMap { rows[.region]?[$0]?["view_id"] as? String } ?? "atlas"
    func key(_ part: String) -> String { organizationOperationID(batch, edit, part) }
    let change: RegionEdit
    switch edit.action {
    case .move:
      guard let x = edit.x, let y = edit.y else { return [] }
      change = .init(.placement, object.id, ["x": object.x, "y": object.y], ["x": x, "y": y])
    case .removeEntrance:
      change = .init(.placement, object.id, Self.placement(view: view, kind: object.kind, target: object.target,
        region: object.region, x: object.x, y: object.y, width: object.width, height: object.height, reader: object.reader), nil)
    case .rewrite:
      change = .init(.content_node, object.target, ["current_version_id": object.version], ["current_version_id": key("version")])
    case .addEntrance:
      change = .init(.placement, key("placement"), nil, Self.placement(view: view, kind: object.kind, target: object.target,
        region: edit.region, x: edit.x ?? object.x + 288, y: edit.y ?? object.y + 144,
        width: object.width, height: object.height, reader: object.reader))
    case .relate:
      change = .init(.semantic_relation, key("relation"), nil, ["current_version_id": key("relationVersion"), "deleted_at": NSNull()])
    }
    return [undo ? .init(change.table, change.id, change.after, change.before) : change]
  }

  mutating func apply(_ edit: RegionEdit, forward: Bool) {
    let patch = forward ? edit.after : edit.before
    let previous = forward ? edit.before : edit.after
    guard let patch else { rows[edit.table]?[edit.id] = nil; return }
    if previous == nil {
      rows[edit.table]?[edit.id] = patch
    } else {
      rows[edit.table]?[edit.id, default: [:]].merge(patch) { _, value in value }
    }
  }

  private struct Placement {
    let id, canvas, kind, target: String
    let location: BoardRevisionDiff.Location
    let region: String?
    let boardID: String?
    let tags: [BoardTag]

    init?(id: String, fields: Fields) {
      guard let canvas = fields["view_id"] as? String, canvas != "reading",
        let kind = fields["target_kind"] as? String, let target = fields["\(kind)_id"] as? String,
        let x = fields["x"] as? Double, let y = fields["y"] as? Double else { return nil }
      self.id = id
      self.canvas = canvas
      self.kind = kind
      self.target = target
      location = .init(x: x, y: y)
      region = fields["parent_region_id"] as? String
      let meta: BoardPlacement? = (fields["reader_state_json"] as? String).flatMap {
        try? organizationDecode(BoardPlacement.self, $0)
      }
      boardID = meta?.boardID
      tags = meta?.tags.filter(\.isStatus) ?? []
    }
  }

  private var placements: [String: Placement] {
    Dictionary(uniqueKeysWithValues: (rows[.placement] ?? [:]).compactMap { id, fields in
      Placement(id: id, fields: fields).map { (id, $0) }
    })
  }

  func boardCanvas(_ board: String) -> String? {
    placements.values.filter { $0.boardID == board }.map(\.canvas).min()
  }

  private func titleSetting(_ key: String) -> String? {
    (rows[.workspace_settings]?[key]?["value_json"] as? String).flatMap { try? organizationDecode(String.self, $0) }
  }

  private func region(_ id: String) -> BoardRevisionDiff.Region? {
    guard let fields = rows[.region]?[id], let canvas = fields["view_id"] as? String, canvas != "reading" else { return nil }
    let title = titleSetting("region.title." + id) ?? (fields["topic_id"] as? String)
      .flatMap { rows[.topic]?[$0]?["title"] as? String }
    return .init(id: id, canvasID: canvas, title: title ?? CoreL10n.Titles.未命名分组)
  }

  private func boardRegions(_ placements: [Placement]) -> Set<String> {
    var result = Set<String>()
    for placement in placements {
      var parent = placement.region
      while let id = parent, result.insert(id).inserted {
        parent = rows[.region]?[id]?["parent_region_id"] as? String
      }
    }
    return result
  }

  private func cardTitle(_ db: Database, _ placement: Placement) throws -> String? {
    let title: String?
    switch placement.kind {
    case "content":
      guard let node = rows[.content_node]?[placement.target], !(node["deleted_at"] is String) else { return nil }
      title = node["title"] as? String
    case "document":
      title = try String.fetchOne(db, sql: "SELECT title FROM document WHERE id=?", arguments: [placement.target])
    case "turn":
      title = try String.fetchOne(db, sql: """
        SELECT n.title FROM inquiry_turn t JOIN content_node n ON n.id=t.question_node_id WHERE t.id=?
        """, arguments: [placement.target])
    default: return nil
    }
    return title.flatMap { $0.isEmpty ? nil : $0 } ?? CoreL10n.RevisionDiff.untitledCard
  }

  private func card(_ db: Database, _ placement: Placement?, live: [String: Placement], current: Self) throws -> BoardRevisionDiff.Card? {
    guard let placement, let title = try cardTitle(db, placement) else { return nil }
    let currentPlacement = live[placement.id]
    let canLocate = currentPlacement?.canvas == placement.canvas && currentPlacement?.target == placement.target
      && current.isVisible(db, placement)
    return .init(id: placement.id, canvasID: placement.canvas, targetID: placement.target,
      title: title,
      statusTags: placement.tags, regionID: placement.region, location: placement.location, canLocate: canLocate)
  }

  private func isVisible(_ db: Database, _ placement: Placement) -> Bool {
    switch placement.kind {
    case "content": return rows[.content_node]?[placement.target].map { !($0["deleted_at"] is String) } ?? false
    case "document":
      return (try? Bool.fetchOne(db, sql: "SELECT deleted_at IS NULL FROM document WHERE id=?", arguments: [placement.target])) == true
    case "turn":
      return (try? Bool.fetchOne(db, sql: """
        SELECT n.deleted_at IS NULL FROM inquiry_turn t JOIN content_node n ON n.id=t.question_node_id WHERE t.id=?
        """, arguments: [placement.target])) == true
    default: return false
    }
  }

  private func version(_ placement: Placement?) -> String? {
    guard let placement, placement.kind == "content" else { return nil }
    return rows[.content_node]?[placement.target]?["current_version_id"] as? String
  }

  private func edges(_ db: Database, id: String, placements: [String: [Placement]], canvas: String?) throws -> [BoardRevisionDiff.Edge] {
    guard let relation = rows[.semantic_relation]?[id], !(relation["deleted_at"] is String),
      let version = relation["current_version_id"] as? String,
      let row = try Row.fetchOne(db, sql: """
        SELECT \(MapRelation.versionTypeSQL) AS relation_type,v.direction,v.explanation,
          coalesce(l.turn_id,x.node_id,dx.document_id) AS lhs,coalesce(h.turn_id,y.node_id,dy.document_id) AS rhs
        FROM relation_version v
        JOIN reference_snapshot a ON a.id=v.from_reference_id
        LEFT JOIN content_version x ON x.id=a.content_version_id
        LEFT JOIN document_version dx ON dx.id=a.document_version_id
        LEFT JOIN generation_run l ON l.answer_version_id=x.id
        JOIN reference_snapshot b ON b.id=v.to_reference_id
        LEFT JOIN content_version y ON y.id=b.content_version_id
        LEFT JOIN document_version dy ON dy.id=b.document_version_id
        LEFT JOIN generation_run h ON h.answer_version_id=y.id WHERE v.id=?
        """, arguments: [version]),
      let lhs: String = row["lhs"], let rhs: String = row["rhs"] else { return [] }
    let pair = Self.fields(rows[.workspace_settings]?["view.map.relation-pair." + version]?["value_json"] as? String)
      ?? Self.fields(rows[.workspace_settings]?["view.map.relation-pair." + id]?["value_json"] as? String)
    let from = placements[lhs] ?? [], to = placements[rhs] ?? []
    let kind: String = row["relation_type"]
    let label = titleSetting("edge.label." + id) ?? MapRelation(rawValue: kind)?.label ?? CoreL10n.Status.关系
    return try Set(from.map(\.canvas)).intersection(to.map(\.canvas)).sorted().compactMap { view in
      guard canvas == nil || view == canvas else { return nil }
      func endpoint(_ candidates: [Placement], _ pinned: String?) -> Placement? {
        if let pinned { return candidates.first { $0.id == pinned && $0.canvas == view } }
        return candidates.filter { $0.canvas == view }.min { $0.id < $1.id }
      }
      guard let start = endpoint(from, pair?["lhs"] as? String),
            let end = endpoint(to, pair?["rhs"] as? String),
            let startTitle = try cardTitle(db, start),
            let endTitle = try cardTitle(db, end) else { return nil }
      return .init(id: id, canvasID: view, from: start.id, to: end.id, fromTitle: startTitle, toTitle: endTitle, label: label,
        relationKind: kind, explanation: row["explanation"], directed: (row["direction"] as String) == "directed")
    }
  }

  func diff(to after: Self, live: Self, db: Database, edits: [RegionEdit], batch: BoardRevisionDiff.Batch,
            canvasID: String?, boardID: String?, range: Bool) throws -> BoardRevisionDiff {
    func matching(_ state: Self) -> [String: Placement] {
      state.placements.filter { _, value in
        (canvasID == nil || value.canvas == canvasID) && (boardID == nil || value.boardID == boardID)
      }
    }
    let beforePlacements = matching(self), afterPlacements = matching(after), livePlacements = live.placements
    let changes = Dictionary(grouping: edits, by: \.table).mapValues { Set($0.map(\.id)) }
    let content = changes[.content_node] ?? []
    let ids = (changes[.placement] ?? []).union((Array(beforePlacements.values) + Array(afterPlacements.values))
      .filter { $0.kind == "content" && content.contains($0.target) }.map(\.id))
    var addedCards: [BoardRevisionDiff.Card] = [], removedCards: [BoardRevisionDiff.Card] = []
    var modifiedCards: [BoardRevisionDiff.ModifiedCard] = []
    var bodies: [String: String] = [:]
    func body(_ version: String?) throws -> String {
      guard let version else { return "" }
      if let cached = bodies[version] { return cached }
      let value = try String.fetchOne(db, sql: "SELECT body_markdown FROM content_version WHERE id=?", arguments: [version]) ?? ""
      bodies[version] = value
      return value
    }
    for id in ids.sorted() {
      let left = beforePlacements[id], right = afterPlacements[id]
      let old = try card(db, left, live: livePlacements, current: live)
      let new = try after.card(db, right, live: livePlacements, current: live)
      switch (old, new) {
      case (nil, let item?): addedCards.append(item)
      case (let item?, nil): removedCards.append(item)
      case (let old?, let new?):
        let title = old.title == new.title ? nil : BoardRevisionDiff.Values(before: old.title, after: new.title)
        let tags = Set(old.statusTags) == Set(new.statusTags) ? nil : BoardRevisionDiff.Values(before: old.statusTags, after: new.statusTags)
        let move = old.location == new.location ? nil : BoardRevisionDiff.Movement(before: old.location, after: new.location)
        let region = old.regionID == new.regionID ? nil : BoardRevisionDiff.Values(before: old.regionID, after: new.regionID)
        let oldVersion = version(left), newVersion = after.version(right)
        var text: BoardRevisionDiff.Body?
        if oldVersion != newVersion {
          let oldBody = try body(oldVersion), newBody = try body(newVersion)
          if oldBody != newBody {
            let diff = BoardRevisionDiff.Body(before: oldBody, after: newBody)
            if diff.addedCount + diff.removedCount > 0 { text = diff }
          }
        }
        if title != nil || tags != nil || move != nil || region != nil || text != nil {
          modifiedCards.append(.init(card: new, title: title, statusTags: tags, body: text, movement: move, region: region))
        }
      case (nil, nil): break
      }
    }

    let settings = changes[.workspace_settings] ?? []
    let topics = changes[.topic] ?? []
    let regionIDs = (changes[.region] ?? []).union(settings.compactMap { key in
      key.hasPrefix("region.title.") ? String(key.dropFirst("region.title.".count)) : nil
    }).union([self, after].flatMap { state in
      (state.rows[.region] ?? [:]).compactMap { id, fields in
        (fields["topic_id"] as? String).map(topics.contains) == true ? id : nil
      }
    })
    let boardScope = boardID.map { _ in
      boardRegions(Array(beforePlacements.values)).union(after.boardRegions(Array(afterPlacements.values)))
    }
    var addedRegions: [BoardRevisionDiff.Region] = [], removedRegions: [BoardRevisionDiff.Region] = []
    var renamedRegions: [BoardRevisionDiff.RenamedRegion] = []
    for id in regionIDs.sorted() where boardScope?.contains(id) != false {
      let old = region(id).flatMap { canvasID == nil || $0.canvasID == canvasID ? $0 : nil }
      let new = after.region(id).flatMap { canvasID == nil || $0.canvasID == canvasID ? $0 : nil }
      switch (old, new) {
      case (nil, let item?): addedRegions.append(item)
      case (let item?, nil): removedRegions.append(item)
      case (let old?, let new?) where old.title != new.title:
        renamedRegions.append(.init(id: id, canvasID: new.canvasID, title: .init(before: old.title, after: new.title)))
      default: break
      }
    }

    let byTargetBefore = Dictionary(grouping: beforePlacements.values, by: \.target)
    let byTargetAfter = Dictionary(grouping: afterPlacements.values, by: \.target)
    let relations = (changes[.semantic_relation] ?? []).union(settings.compactMap { key in
      key.hasPrefix("edge.label.") ? String(key.dropFirst("edge.label.".count)) : nil
    })
    var addedEdges: [BoardRevisionDiff.Edge] = [], removedEdges: [BoardRevisionDiff.Edge] = []
    for id in relations.sorted() {
      let old = try edges(db, id: id, placements: byTargetBefore, canvas: canvasID)
      let new = try after.edges(db, id: id, placements: byTargetAfter, canvas: canvasID)
      addedEdges += new.filter { edge in !old.contains(where: edge.sameConnection) }
      removedEdges += old.filter { edge in !new.contains(where: edge.sameConnection) }
    }
    return .init(batch: batch, canvasID: canvasID, boardID: boardID, isRange: range,
      addedCards: addedCards, removedCards: removedCards, modifiedCards: modifiedCards,
      addedRegions: addedRegions, removedRegions: removedRegions, renamedRegions: renamedRegions,
      addedEdges: addedEdges, removedEdges: removedEdges,
      summaryCounts: .init(addedCards: addedCards.count, modifiedCards: modifiedCards.count, removedCards: removedCards.count,
        regionChanges: addedRegions.count + removedRegions.count + renamedRegions.count,
        edgeChanges: addedEdges.count + removedEdges.count))
  }
}
