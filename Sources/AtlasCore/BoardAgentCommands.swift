import AtlasIPC
import Foundation
import GRDB

struct BoardAgentBatch: Codable {
  static let prefix = "board.batch."
  let board, source: String
  var destination: BoardDestination? = nil
  let originObjects: Set<String>

  static func load(_ db: Database, id: String) throws -> Self? {
    let text = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: [prefix + id])
    return try text.map { try JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
  }

  func save(_ db: Database, id: String) throws {
    try db.execute(sql: "INSERT INTO workspace_settings VALUES (?,?,1,?)",
      arguments: [Self.prefix + id, try writingJSON(self), writingDate()])
  }

  func rollback(_ db: Database, id: String, actor: String = "cli") throws -> AgentValue {
    let status = try String.fetchOne(db, sql: "SELECT status FROM change_batch WHERE id=?", arguments: [id])
    if status == "rolled_back" {
      let undo = try String.fetchOne(db, sql: "SELECT id FROM change_batch WHERE rollback_of_batch_id=? AND status='applied' ORDER BY rowid DESC LIMIT 1",
        arguments: [id])
      return reply(id, undo: undo)
    }
    guard status == "applied" else {
      throw AgentFault("approval_required", CoreL10n.Errors.请先在LivingAtlas中应用画板提案)
    }
    let previousCanvas = try AtlasStore.activeCanvasID(db)
    let undo = try Self.reverseOperations(db, id: id, actor: actor)
    var focus: String?
    if let destination, destination.action != .use,
       let view = try AtlasStore.canvasViews(db).first(where: { $0.id == destination.id }),
       view.title == destination.title, view.cardCount == 0, view.regionCount == 0 {
      if destination.action == .create {
        // A later hidden placement or pending draft still belongs to this canvas.
        let occupied = try Bool.fetchOne(db, sql: """
          SELECT EXISTS(SELECT 1 FROM placement WHERE view_id=?)
          OR EXISTS(SELECT 1 FROM workspace_settings WHERE key GLOB 'canvas.question.*' AND json_extract(value_json,'$.canvasID')=?)
          OR EXISTS(SELECT 1 FROM workspace_settings WHERE key GLOB 'board.pending.*' AND json_extract(value_json,'$.destination.id')=?)
          """, arguments: [view.id,view.id,view.id]) == true
        if !occupied {
          if try AtlasStore.activeCanvasID(db) == view.id {
            focus = "atlas"
            try AtlasStore.writeViewState(db, key: "activeCanvas", json: try writingJSON("atlas"))
          }
          try db.execute(sql: "DELETE FROM canvas_view WHERE id=?", arguments: [view.id])
        }
      } else if let previousTitle = destination.previousTitle {
        try db.execute(sql: "UPDATE canvas_view SET title=?,state_revision=state_revision+1 WHERE id=?", arguments: [previousTitle, view.id])
      }
    }
    let activeCanvas = try AtlasStore.activeCanvasID(db)
    return reply(id, undo: undo, focus: focus ?? (activeCanvas != previousCanvas ? activeCanvas : nil))
  }

  static func reverseOperations(_ db: Database, id: String, actor: String = "cli") throws -> String {
    let rows = try Row.fetchAll(db, sql: "SELECT * FROM change_operation WHERE batch_id=? ORDER BY ordinal DESC", arguments: [id])
    let disappearing = Set(rows.compactMap { row -> String? in
      guard let kind: String = row["target_kind"], ["placement", "region"].contains(kind),
        (row["before_json"] as String?) == nil else { return nil }
      return row["target_id"]
    })
    let conflict = AgentFault("VERSION_CONFLICT", CoreL10n.Errors.画板条目有后续修改)
    guard try !AtlasStore.boardReviewMarks(db).contains(where: { disappearing.contains($0.targetID) }) else {
      throw conflict
    }
    let targets = try writingJSON(disappearing)
    for row in rows where (row["target_kind"] as String) == "content_node" {
      guard let raw: String = row["before_json"],
        let before = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
        before["deleted_at"] is String else { continue }
      let node: String = row["target_id"]
      let depends = try Bool.fetchOne(db, sql: """
        SELECT EXISTS(SELECT 1 FROM reference_snapshot rs JOIN content_version cv ON cv.id=rs.content_version_id
          WHERE cv.node_id=? AND (EXISTS(SELECT 1 FROM inquiry_reference i WHERE i.reference_id=rs.id)
          OR EXISTS(SELECT 1 FROM semantic_relation r JOIN relation_version rv ON rv.id=r.current_version_id
          WHERE r.deleted_at IS NULL AND (rv.from_reference_id=rs.id OR rv.to_reference_id=rs.id)
          AND NOT EXISTS(SELECT 1 FROM change_operation o WHERE o.batch_id=? AND o.target_kind='semantic_relation' AND o.target_id=r.id))))
        OR EXISTS(SELECT 1 FROM workspace_settings WHERE key GLOB 'view.map.source.*'
          AND json_extract(value_json,'$') IN (SELECT value FROM json_each(?)))
        OR EXISTS(SELECT 1 FROM workspace_settings WHERE key GLOB 'canvas.question.*'
          AND json_extract(value_json,'$.sourcePlacementID') IN (SELECT value FROM json_each(?)))
        OR EXISTS(SELECT 1 FROM draft WHERE content_id=?)
        OR EXISTS(SELECT 1 FROM placement WHERE content_id=? AND id NOT IN (SELECT value FROM json_each(?)))
        """, arguments: [node, id, targets, targets, node, node, targets])
      if depends == true { throw conflict }
    }
    for row in rows where (row["target_kind"] as String) == "placement" && (row["after_json"] as String?) == nil {
      let id: String = row["target_id"]
      let snapshot: String? = row["before_json"]
      let reused = try Bool.fetchOne(db, sql: """
        WITH original(meta) AS (SELECT json_extract(?,'$.reader_state_json'))
        SELECT EXISTS(SELECT 1 FROM placement p,original WHERE p.id<>? AND p.view_id=atlas_canvas_id()
          AND json_extract(p.reader_state_json,'$.board_id')=json_extract(meta,'$.board_id')
          AND json_extract(p.reader_state_json,'$.source_key')=json_extract(meta,'$.source_key'))
        """, arguments: [snapshot, id])
      if reused == true { throw conflict }
    }
    var reversed: [(RegionEdit, Int)] = []
    for row in rows {
      do {
        let edit = try AtlasStore.regionOperation(row, redo: false)
        let revision = try Int.fetchOne(db, sql: "SELECT \(edit.table.revision) FROM \(edit.table.rawValue) WHERE \(edit.table.idKey)=?",
          arguments: [edit.id]) ?? 0
        try edit.apply(db)
        reversed.append((edit, revision))
      } catch { throw conflict }
    }
    // A reverse operation may not remove a region that gained new members.
    if try !db.checkForeignKeysDeferred() { throw conflict }
    var history = try MapHistory.read(db)
    history.applied.removeAll { $0 == id }
    history.undone.removeAll()
    try history.save(db)
    let now = writingDate(), undo = writingID()
    try db.execute(sql: """
      INSERT INTO change_batch(id,status,actor_kind,read_scope_json,write_scope_json,base_revisions_json,
        policy_revision_at_plan,summary,created_at,applied_at,rollback_of_batch_id)
      SELECT ?,'applied',?,read_scope_json,write_scope_json,base_revisions_json,
        policy_revision_at_plan,?,?,?,id FROM change_batch WHERE id=?
      """, arguments: [undo, actor, CoreL10n.Boards.rollback, now, now, id])
    try recordCanvasOperations(db, reversed, in: undo, startingAt: 0)
    try db.execute(sql: "UPDATE change_batch SET status='rolled_back' WHERE id=?", arguments: [id])
    return undo
  }

  private func reply(_ id: String, undo: String? = nil, focus: String? = nil) -> AgentValue {
    .object(["id": .string(id), "status": .string("rolled_back"), "board_id": .string(board),
      "focus_canvas": focus.map(AgentValue.string) ?? .null, "rollback_id": undo.map(AgentValue.string) ?? .null])
  }
}

private extension Database {
  func checkForeignKeysDeferred() throws -> Bool {
    try Row.fetchOne(self, sql: "PRAGMA foreign_key_check") == nil
  }
}

struct AgentBoardMaterial {
  let body: String
  let structure: BoardStructure
  let replacesRelations: Bool

  init(params: [String: AgentValue], title: String, moduleLevel: Int, images: [String: String]) throws {
    let supplied = params["structure"]
    let body: String
    var model: AgentValue?
    var replaceLinks = false
    switch (params["markdown"]?.text, supplied) {
    case (let markdown?, nil):
      body = markdown
    case (nil, let json?):
      guard let fields = json.fields else { throw AgentFault.invalid }
      if let markdown = fields["markdown"]?.text {
        guard Set(fields.keys).isSubset(of: ["markdown", "structure"]) else { throw AgentFault.invalid }
        body = markdown
        model = fields["structure"]
        replaceLinks = model != nil
      } else {
        guard Set(fields.keys).isSubset(of: ["nodes", "relations"]),
          case .list(let nodes) = fields["nodes"], !nodes.isEmpty, nodes.count <= 1200 else { throw AgentFault.invalid }
        // Generate a Markdown source for structured input. Every node anchors to its own title line.
        var lines = [String]()
        var anchored = [AgentValue]()
        for node in nodes {
          guard var values = node.fields, let name = values["title"]?.text, !name.isEmpty,
            !name.contains(where: \.isNewline) else { throw AgentFault.invalid }
          values["anchor"] = .object(["heading": .string(name), "line": .number(Double(lines.count)), "quote": .string(name)])
          values["tags"] = values["tags"] ?? .list([])
          values["body"] = values["body"] ?? .string("")
          let body = (values["body"]?.text ?? "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
          lines.append((values["parent"]?.text == nil ? "# " : "## ") + name)
          lines.append(contentsOf: body.components(separatedBy: "\n"))
          lines.append("")
          anchored.append(.object(values))
        }
        body = lines.joined(separator: "\n")
        replaceLinks = fields["relations"] != nil
        model = .object(["nodes": .list(anchored), "relations": fields["relations"] ?? .list([])])
      }
    default: throw AgentFault.invalid
    }
    replacesRelations = replaceLinks
    self.body = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    guard !self.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, self.body.utf8.count <= 750_000
    else { throw AgentFault.invalid }
    let source = BoardSource(id: "", version: "", title: title, body: self.body, images: images)
    do {
      structure = try model.map { try BoardStructure.decodeModel(JSONEncoder().encode($0), source: source) }
        ?? BoardDocumentParser.parse(source, moduleHeadingLevel: moduleLevel)
    } catch let error as AtlasStoreError {
      throw AgentFault("INVALID_BOARD", error.localizedDescription)
    } catch { throw AgentFault.invalid }
  }
}
