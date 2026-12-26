import AtlasIPC
import Foundation
import GRDB

extension AtlasStore {
  /// Build reversible edits from the live database, including hidden placements.
  /// Regions are supplied deepest first so reverse replay restores parents first.
  static func boardRemovalEdits(_ db: Database, placements: [String], regions: [String],
                                force: Bool, recycleContent: Bool = true) throws -> [RegionEdit] {
    let targets = Set(placements + regions)
    guard !targets.isEmpty else { return [] }
    let marks = try boardReviewMarks(db).filter { targets.contains($0.targetID) }
    let unresolved = marks.filter { !$0.resolved }.count
    guard force || unresolved == 0 else {
      throw AgentFault("UNRESOLVED_MARKS", CoreL10n.Boards.unresolvedBeforeRemoval(unresolved))
    }
    var edits = [RegionEdit]()
    for mark in marks {
      edits += try BoardSpatialLayout.setting(db, key: BoardReviewMark.prefix + mark.id, value: nil)
    }
    let ids = try writingJSON(placements)
    // Board-generated material is recoverable. An entrance on another canvas keeps it live.
    let contents = try String.fetchAll(db, sql: """
      SELECT DISTINCT p.content_id FROM placement p JOIN content_node n ON n.id=p.content_id
      WHERE p.id IN (SELECT value FROM json_each(?)) AND n.deleted_at IS NULL
        AND json_type(p.reader_state_json,'$.board_id')='text'
        AND NOT EXISTS (SELECT 1 FROM placement other WHERE other.content_id=p.content_id
          AND other.id NOT IN (SELECT value FROM json_each(?)))
      ORDER BY p.content_id
      """, arguments: [ids, ids])
    for id in placements {
      edits.append(.init(.placement, id, try placementState(db, id), nil))
    }
    for id in contents where recycleContent {
      edits.append(try .patch(db, .content_node, id, ["deleted_at": writingDate()]))
    }
    for id in regions {
      edits += try BoardSpatialLayout.setting(db, key: "region.pin." + id, value: nil)
      edits += try BoardSpatialLayout.setting(db, key: "region.title." + id, value: nil)
      guard let before = try RegionTable.region.image(db, id: id, keys: RegionTable.region.columns) else {
        throw AgentFault.invalid
      }
      edits.append(.init(.region, id, before, nil))
    }
    return edits
  }

  /// Current relation versions can bind explicit entrances or just their source materials.
  static func linksForBoardRemoval(_ db: Database, placements: [String], deletedContents: [String]) throws -> [Row] {
    try Row.fetchAll(db, sql: """
      WITH endpoints AS (
        SELECT r.id,coalesce(v.value_json,p.value_json) AS pair,
          coalesce(a.node_id,da.document_id) AS from_object,coalesce(b.node_id,dbv.document_id) AS to_object
        FROM semantic_relation r JOIN relation_version rv ON rv.id=r.current_version_id
        JOIN reference_snapshot lhs ON lhs.id=rv.from_reference_id JOIN reference_snapshot rhs ON rhs.id=rv.to_reference_id
        LEFT JOIN content_version a ON a.id=lhs.content_version_id LEFT JOIN content_version b ON b.id=rhs.content_version_id
        LEFT JOIN document_version da ON da.id=lhs.document_version_id LEFT JOIN document_version dbv ON dbv.id=rhs.document_version_id
        LEFT JOIN workspace_settings v ON v.key='view.map.relation-pair.'||rv.id
        LEFT JOIN workspace_settings p ON p.key='view.map.relation-pair.'||r.id WHERE r.deleted_at IS NULL
      )
      SELECT id,json_extract(pair,'$.lhs') AS lhs,json_extract(pair,'$.rhs') AS rhs,from_object,to_object FROM endpoints
      WHERE lhs IN (SELECT value FROM json_each(:placements)) OR rhs IN (SELECT value FROM json_each(:placements))
         OR from_object IN (SELECT value FROM json_each(:contents)) OR to_object IN (SELECT value FROM json_each(:contents))
      ORDER BY id
      """, arguments: ["placements": try writingJSON(placements), "contents": try writingJSON(deletedContents)])
  }

  static func regionSubtree(_ db: Database, root: String) throws -> [String] {
    try String.fetchAll(db, sql: """
      WITH RECURSIVE subtree(id,depth) AS (
        SELECT id,0 FROM region WHERE id=? AND view_id=atlas_canvas_id()
        UNION ALL SELECT r.id,s.depth+1 FROM region r JOIN subtree s ON r.parent_region_id=s.id
      ) SELECT id FROM subtree ORDER BY depth DESC,id
      """, arguments: [root])
  }
}
