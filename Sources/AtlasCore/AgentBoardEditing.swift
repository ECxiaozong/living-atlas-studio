import AtlasIPC
import Foundation
import GRDB

struct AgentBoardSelection {
  let regions: [CanvasRegion]
  let entries: [MapEntry]
  let cards: [String: BoardCard]
  let resolver: BoardTargetResolver

  init(_ db: Database) throws {
    regions = try AtlasStore.canvasRegions(db, viewID: CanvasScope.id)
    entries = try AtlasStore.mapEntries(db)
    cards = try AtlasStore.boardSnapshotCards(db, entries: entries, fullText: true)
    resolver = BoardTargetResolver(regions: regions, entries: entries, cards: cards)
  }
  private func match(_ key: String, _ selector: String) throws -> String {
    guard !key.isEmpty else { throw AgentFault.invalid }
    let matches = resolver.matches(key, selector: selector)
    guard matches.count == 1, let match = matches.first else { throw AgentFault.invalid }
    return match.id
  }
  func region(_ key: String) throws -> CanvasRegion {
    let id = try match(key, "region")
    guard let region = regions.first(where: { $0.id == id }) else { throw AgentFault.invalid }
    return region
  }
  func entry(_ key: String) throws -> MapEntry {
    let id = try match(key, "card")
    guard let entry = entries.first(where: { $0.id == id }) else { throw AgentFault.invalid }
    return entry
  }
  func get(_ key: String) throws -> AgentValue {
    let e = try entry(key)
    guard let card = cards[e.target] else { throw AgentFault.invalid }
    let state = e.primaryStatusTag.flatMap { BoardTagsReport.Status(name: $0.name) }
    return .object([
      "id": .string(e.id), "placement_id": .string(e.id), "content_id": .string(e.target),
      "key": e.board?.sourceKey.map(AgentValue.string) ?? .null, "canvas_id": .string(CanvasScope.id),
      "title": .string(card.title), "body": .string(card.body),
      "status": .string(state == .final ? "approved" : state?.rawValue ?? "none"),
      "tags": .list(e.placementTags.filter { !$0.isStatus }.map { .string($0.name) }),
      "material_role": .optional(e.board?.materialRole?.rawValue), "problem_group_id": .optional(e.board?.problemGroupID),
      "presentation": .optional(e.board?.presentation.rawValue), "ink": .optional(e.board?.inkHex),
      "font_size": e.board?.lectureSize.map(AgentValue.number) ?? .null, "x": .number(e.x), "y": .number(e.y), "width": .number(e.readingWidth ?? 248), "height": .number(e.readingHeight ?? 116),
      "region_id": e.regionID.map(AgentValue.string) ?? .null, "pinned": .bool(e.board?.pinnedByUser ?? false),
      "folded": .bool(!e.expanded)
    ])
  }
}

private struct BoardMutation {
  var target: String
  var label: String
  var edits: [RegionEdit]
  var kind: DirectAgentBatch.Kind = .boardEdit
  var result: [String: AgentValue] = [:]
}

extension AtlasAgentService {
  func editBoard(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let target = store.canvas(p["canvas"]?.text ?? store.canvasID)
    if req.method == "card.get" {
      return try target.canvasDatabase.read { db in
        try AtlasStore.requireCanvas(db, target.canvasID)
        return try AgentBoardSelection(db).get(p["id"]?.text ?? "")
      }
    }
    let apply = p["apply"] == .bool(true) || req.method == "canvas.switch" || req.method == "canvas.mode"
    for key in ["x","y","width","height"] {
      if case .number(let value) = p[key], abs(value) >= 1e12 || (["width","height"].contains(key) && value <= 0) {
        throw AgentFault.invalid
      }
    }
    func run(_ db: Database) throws -> AgentValue {
      let batch = writingID()
      var change: BoardMutation
      if req.method.hasPrefix("canvas.") {
        change = try canvasMutation(db, req)
      } else {
        let selection = try AgentBoardSelection(db)
        change = try req.method.hasPrefix("region.") ? regionMutation(db, req, selection) : cardMutation(db, req, selection)
      }
      try saveRegionBatch(db, change.edits, title: change.label, id: batch, actor: "cli")
      let changed = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM change_batch WHERE id=?)", arguments: [batch]) == true
      if !apply {
        change.result["changes"] = .object(p.filter { !["id", "canvas", "apply"].contains($0.key) })
        change.result["would_change"] = .bool(changed)
      }
      if apply && changed {
        try DirectAgentBatch(kind: change.kind, target: change.target, canvas: target.canvasID).save(db, id: batch)
        change.result["batch_id"] = .string(batch)
      }
      change.result["id"] = .string(change.target)
      change.result["canvas_id"] = .string(req.method.hasPrefix("canvas.") ? change.target : target.canvasID)
      change.result["status"] = .string(!apply ? "preview" : changed ? "applied" : "unchanged")
      if req.method.hasPrefix("canvas.") { change.result["focus_canvas"] = .string(try AtlasStore.activeCanvasID(db)) }
      return .object(change.result)
    }
    if apply { return try mutate(req, target, run) }
    // Exercise the same version, placement and history invariants, including immutable-version
    // creation, without committing a preview or reserving the caller's request ID.
    return try target.canvasDatabase.write { db in
      var value = AgentValue.null
      try db.inSavepoint { value = try run(db); return .rollback }
      return value
    }
  }

  private func regionMutation(_ db: Database, _ req: AgentRequest, _ selection: AgentBoardSelection) throws -> BoardMutation {
    let p = req.params
    let existing = try p["id"]?.text.map(selection.region)
    let parent = try p["parent"]?.text.map(selection.region)
    let title = try AtlasStore.canvasTitle(p["title"]?.text ?? existing?.title ?? "")
    var rect = existing?.frame ?? CGRect(x: (parent?.frame.minX ?? 0) + 32, y: (parent?.frame.minY ?? 0) + 64,
                                         width: 600, height: 400)
    if case .number(let x) = p["x"] { rect.origin.x = x }
    if case .number(let y) = p["y"] { rect.origin.y = y }
    if case .number(let w) = p["width"] { rect.size.width = w }
    if case .number(let h) = p["height"] { rect.size.height = h }
    if existing == nil && p["x"] == nil && p["y"] == nil {
      rect = CanvasFootprint.belowObstacles(rect, obstacles: selection.regions.filter { $0.parentID == parent?.id }.map(\.frame))
    }
    let id = existing?.id ?? writingID()
    var edits: [RegionEdit] = []
    if let existing {
      var fields = try AtlasStore.regionGeometry(rect).filter { p[$0.key] != nil }
      if case .bool(let collapsed) = p["collapsed"] { fields["collapsed"] = collapsed ? 1 : 0 }
      if !fields.isEmpty { edits.append(try .patch(db, .region, id, fields)) }
      let dx = rect.minX - existing.frame.minX, dy = rect.minY - existing.frame.minY
      if dx != 0 || dy != 0 {
        let tree = CanvasRegionTree(selection.regions)
        for r in selection.regions where r.id != id && tree.belongsToSelection(r.id, selected: [id]) {
          edits.append(try .patch(db, .region, r.id, ["x": r.frame.minX + dx, "y": r.frame.minY + dy]))
        }
        for e in selection.entries where tree.belongsToSelection(e.regionID, selected: [id]) {
          edits.append(try .patch(db, .placement, e.id, ["x": e.x + dx, "y": e.y + dy]))
        }
      }
      if p["title"] != nil { edits += try BoardSpatialLayout.setting(db, key: "region.title." + id, value: writingJSON(title)) }
      if case .bool(let pin) = p["pinned"] { edits += try BoardSpatialLayout.setting(db, key: "region.pin." + id, value: pin ? "true" : nil) }
    } else {
      edits = try AtlasStore.addBoardRegion(id: id, topic: writingID(), title: title, frame: rect, parent: parent?.id)
    }
    return BoardMutation(target: id, label: CoreL10n.Status.编辑分组名称与边界, edits: edits,
      result: ["region_id": .string(id), "title": .string(title), "bounds": BoardSpatialLayout.boundsValue(rect)])
  }

  private func cardMutation(_ db: Database, _ req: AgentRequest, _ selection: AgentBoardSelection) throws -> BoardMutation {
    let p = req.params
    func tags(_ previous: [BoardTag]) throws -> [BoardTag] {
      var tags = previous
      if let names = try p["tags"]?.decoded([String].self) {
        tags = previous.filter(\.isStatus) + names.map { BoardTag($0, .sage) }
      }
      if let state = p["status"]?.text {
        tags.removeAll { BoardTagsReport.Status(name: $0.name) != nil }
        if state != "none" {
          guard let tag = BoardTag.statuses.first(where: {
            let status = BoardTagsReport.Status(name: $0.name)
            return status == .final ? state == "approved" : status?.rawValue == state
          }) else { throw AgentFault.invalid }
          tags.append(tag)
        }
      }
      guard tags.count <= 12, Set(tags.map(\.name)).count == tags.count,
        tags.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 40 })
      else { throw AgentFault.invalid }
      return tags
    }
    if req.method == "card.create" {
      let name = try AtlasStore.canvasTitle(p["title"]?.text ?? "")
      let body = p["body"]?.text ?? ""
      let region = try p["region"]?.text.map(selection.region)
      var meta = BoardPlacement(presentation: region == nil ? .stickyNote : .standard)
      guard p["image"] == nil else { throw AgentFault.invalid }
      let settings = try BlackboardSettings.read(db, CanvasScope.id)
      if settings.enabled || p["presentation"] == .string("blackboard_text") {
        let size = p["font-size"]?.integer ?? 24
        guard [18,24,32,42].contains(size) else { throw AgentFault.invalid }
        meta.presentation = .blackboardText
        meta.materialRole = p["role"]?.text.flatMap(BlackboardMaterialRole.init)
        meta.problemGroupID = try p["problem"]?.text.map { try AtlasStore.problemGroup(db, $0) }
        meta.lectureSize = Double(size)
        meta.inkHex = p["ink"]?.text ?? BlackboardSettings.inks[0]
      } else if p["font-size"] != nil || p["ink"] != nil || p["problem"] != nil || p["role"] != nil { throw AgentFault.invalid }
      meta.tags = try tags([])
      meta.role = .note
      var size = BoardReadingText(title: name, body: body).size(for: .note, tags: meta.tags)
      if let font = meta.lectureSize {
        let lines = (body.isEmpty ? name : body).components(separatedBy: "\n")
        size = CGSize(width: min(1200, max(180, Double(lines.map(\.count).max() ?? 1) * font + 20)),
          height: Double(lines.reduce(0) { $0 + 1 + Int(Double($1.count) * font / 1160) }) * font * 1.7 + 24)
      }
      var point = CGPoint(x: (region?.frame.minX ?? 0) + BoardLayoutEngine.padding, y: (region?.frame.minY ?? 0) + BoardLayoutEngine.header)
      if case .number(let x) = p["x"] { point.x = x }
      if case .number(let y) = p["y"] { point.y = y }
      if p["x"] == nil && p["y"] == nil {
        let obstacles = selection.entries.filter { $0.regionID == region?.id }.map { CanvasFootprint.reserved($0) }
          + selection.regions.filter { $0.parentID == region?.id }.map(\.frame)
        point = CanvasFootprint.belowObstacles(CGRect(origin: point, size: size), obstacles: obstacles).origin
      }
      let (entry, edits) = try AtlasStore.prepareManualBoardEntry(db, meta: meta, title: name, body: body,
        at: point, size: size, region: region?.id)
      return BoardMutation(target: entry.id, label: CoreL10n.CardLinks.capture, edits: edits, kind: .placementChange,
        result: ["placement_id": .string(entry.id), "content_id": .string(entry.target), "title": .string(name)])
    }
    if req.method == "card.align" {
      let actions: [String: CanvasAlignment] = ["left": .alignLeft, "right": .alignRight, "top": .alignTop,
        "bottom": .alignBottom, "center-x": .alignCenterX, "center-y": .alignCenterY,
        "distribute-h": .distributeHorizontally, "distribute-v": .distributeVertically]
      guard let action = actions[p["mode"]?.text ?? ""], let keys = try p["ids"]?.decoded([String].self),
            keys.count >= (action.distribution ? 3 : 2) else { throw AgentFault.invalid }
      var frames = [String: CGRect]()
      for key in keys {
        let e = try selection.entry(key)
        guard frames[e.id] == nil else { throw AgentFault.invalid }
        frames[e.id] = CanvasFootprint.displayed(e)
      }
      return BoardMutation(target: CanvasScope.id, label: CoreL10n.Craft.align,
        edits: try AtlasStore.alignmentEdits(db, action, frames: frames, groups: false), result: ["ids": try .encoded(frames.keys.sorted())])
    }
    let e = try selection.entry(p["id"]?.text ?? "")
    var change = BoardMutation(target: e.id, label: CoreL10n.Status.移动卡片, edits: [],
      result: ["placement_id": .string(e.id), "content_id": .string(e.target)])
    switch req.method {
    case "card.remove":
      change.label = CoreL10n.Status.移出画布
      change.kind = .placementChange
      change.edits = try entranceRemoval(db, [e.id], [])
    case "card.edit":
      guard let card = selection.cards[e.target] else { throw AgentFault.invalid }
      change.label = CoreL10n.Status.编辑画布条目
      change.edits = try AtlasStore.boardCardEdits(db, entry: e, title: p["title"]?.text ?? card.title,
        body: p["body"]?.text ?? card.body, tags: tags(e.placementTags), actor: "cli").0
    case "card.move":
      var fields = Fields()
      for key in ["x","y","width","height"] { if case .number(let n) = p[key] { fields[key] = n } }
      if let key = p["region"]?.text {
        if key == "none" { fields["parent_region_id"] = NSNull() }
        else { fields["parent_region_id"] = try selection.region(key).id }
      }
      if case .bool(let folded) = p["folded"] { fields["display_mode"] = folded ? "overview" : "reading" }
      if case .bool(let pinned) = p["pinned"] {
        let raw = try AtlasStore.placementState(db, e.id)["reader_state_json"] as? String ?? "{}"
        fields["reader_state_json"] = try String.fetchOne(db, sql: """
          SELECT json_remove(json_set(?, '$.pinned_by_user', json(?)), '$.layout_pin_only')
          """, arguments: [raw, pinned ? "true" : "false"])
      }
      guard !fields.isEmpty else { throw AgentFault.invalid }
      change.edits = [try .patch(db, .placement, e.id, fields)]
    default: throw AgentFault.invalid
    }
    return change
  }
}

private extension AtlasAgentService {
  func canvasMutation(_ db: Database, _ req: AgentRequest) throws -> BoardMutation {
    guard let id = req.params["id"]?.text,
          let source = try AtlasStore.canvasViews(db).first(where: { $0.id == id }) else { throw AgentFault.invalid }
    var change = BoardMutation(target: id, label: CoreL10n.Status.设计画板, edits: [], kind: .canvas)
    switch req.method {
    case "canvas.mode":
      let settings = BlackboardSettings(req.params["mode"] == .string("blackboard"))
      change.edits = try settings.edits(db, id)
      change.result["mode"] = req.params["mode"]
      change.result["zoom_locked"] = .bool(settings.zoomLocked)
    case "canvas.switch":
      change.edits = try BoardSpatialLayout.setting(db, key: "view.activeCanvas", value: writingJSON(id))
    case "canvas.rename":
      let title = try AtlasStore.canvasTitle(req.params["title"]?.text ?? "")
      change.edits = [try .patch(db, .canvas_view, id, ["title": title])]
      change.result["title"] = .string(title)
    case "canvas.delete":
      guard !source.isDefault, let before = try RegionTable.canvas_view.image(db, id: id, keys: RegionTable.canvas_view.columns)
      else { throw AgentFault.invalid }
      if try AtlasStore.activeCanvasID(db) == id {
        change.edits = try BoardSpatialLayout.setting(db, key: "view.activeCanvas", value: writingJSON("atlas"))
      }
      change.edits += try CanvasScope.$id.withValue(id) {
        let placements = try String.fetchAll(db, sql: "SELECT id FROM placement WHERE view_id=?", arguments: [id])
        let regions = try String.fetchAll(db, sql: "SELECT id FROM region WHERE view_id=?", arguments: [id])
        return try entranceRemoval(db, placements, regions)
      }
      change.edits.append(.init(.canvas_view, id, before, nil))
    case "canvas.duplicate":
      let title = try AtlasStore.canvasTitle(req.params["title"]?.text ?? CoreL10n.Status.canvasCopy(String(source.title.prefix(220))))
      let copy = writingID()
      change.target = copy
      change.label = CoreL10n.Craft.duplicate
      change.result["title"] = .string(title)
      change.edits = try duplicateLayout(db, source: id, copy: copy, title: title)
    default: throw AgentFault.invalid
    }
    return change
  }

  func entranceRemoval(_ db: Database, _ placements: [String], _ regions: [String]) throws -> [RegionEdit] {
    // Reuse review and region cleanup, preserving every underlying content node.
    var edits = try AtlasStore.boardRemovalEdits(db, placements: placements, regions: regions, force: false, recycleContent: false)
    for link in try AtlasStore.linksForBoardRemoval(db, placements: placements, deletedContents: []) {
      edits.append(try .patch(db, .semantic_relation, link["id"], ["deleted_at": writingDate()]))
    }
    let ids = try writingJSON(placements)
    for child in try String.fetchAll(db, sql: """
      SELECT id FROM placement WHERE view_id=atlas_canvas_id() AND id NOT IN (SELECT value FROM json_each(?))
      AND json_extract(reader_state_json,'$.board_parent') IN (SELECT value FROM json_each(?))
      """, arguments: [ids, ids]) {
      let raw = try String.fetchOne(db, sql: "SELECT json_remove(reader_state_json,'$.board_parent') FROM placement WHERE id=?", arguments: [child])
      if let raw { edits.append(try .patch(db, .placement, child, ["reader_state_json": raw])) }
    }
    return edits
  }

  func duplicateLayout(_ db: Database, source: String, copy: String, title: String) throws -> [RegionEdit] {
    var edits = [RegionEdit(.canvas_view, copy, nil, ["id": copy, "title": title])]
    let settings = try BlackboardSettings.read(db, source)
    if settings.enabled || settings.zoomLocked { edits += try settings.edits(db, copy) }
    let regions = try AtlasStore.canvasRegions(db, viewID: source)
    let placements = try String.fetchAll(db, sql: "SELECT id FROM placement WHERE view_id=? ORDER BY rowid", arguments: [source])
    let groups = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, writingID()) })
    let entries = Dictionary(uniqueKeysWithValues: placements.map { ($0, writingID()) })
    var boards = [String: String]()
    for region in regions {
      guard let id = groups[region.id],
        var state = try RegionTable.region.image(db, id: region.id, keys: RegionTable.region.columns) else { throw AgentFault.invalid }
      state["id"] = id
      state["view_id"] = copy
      if let parent = region.parentID { state["parent_region_id"] = groups[parent] }
      edits.append(.init(.region, id, nil, state))
      for prefix in ["region.title.", "region.pin."] {
        if let value = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: [prefix + region.id]) {
          edits += try BoardSpatialLayout.setting(db, key: prefix + id, value: value)
        }
      }
    }
    for original in placements {
      guard let id = entries[original],
        var state = try RegionTable.placement.image(db, id: original, keys: RegionTable.placement.columns),
        let raw = state["reader_state_json"] as? String else { throw AgentFault.invalid }
      state["id"] = id
      state["view_id"] = copy
      if let parent = state["parent_region_id"] as? String { state["parent_region_id"] = groups[parent] }
      if var meta = try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8)) {
        meta.parent = meta.parent.flatMap { entries[$0] }
        if let board = meta.boardID {
          let next = boards[board] ?? writingID()
          boards[board] = next
          meta.boardID = next
        }
        state["reader_state_json"] = try AtlasStore.mergedBoardState(raw, meta)
      }
      edits.append(.init(.placement, id, nil, state))
    }
    return edits
  }
}
