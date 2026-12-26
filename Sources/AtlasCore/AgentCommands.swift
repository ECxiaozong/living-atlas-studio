import AtlasIPC
import Foundation
import GRDB

extension Notification.Name {
  public static let atlasAgentCommitted = Notification.Name("LivingAtlas.agentCommitted")
  public static let atlasWidgetOpenRequested = Notification.Name("LivingAtlas.widgetOpenRequested")
}
extension AtlasStore {
  public struct AgentObjectOption: Identifiable, Sendable {
    public let id, title, kind: String
  }
  public func agentObjectOptions() throws -> [AgentObjectOption] {
    try canvasDatabase.read { db in
      try searchEntities(db, scope: .init()).map {
        .init(
          id: $0.object, title: $0.title.isEmpty ? $0.kind.label : $0.title, kind: $0.kind.label)
      }.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }
  }
}

extension AtlasAgentService {
  func dispatch(_ req: AgentRequest, store: AtlasStore, grant: AtlasAgentGrant) throws -> AgentValue
  {
    let params = req.params
    let id = params["id"]?.text
    guard let command = AtlasCommandCatalog.lookup(req.method, action: params["action"]?.text), !command.local || req.method == "board.templates"
    else { throw AgentFault("UNKNOWN_COMMAND", CoreL10n.Errors.此命令未开放) }
    try command.validate(params)
    if req.projectDirectory != nil { try enforceProjectGrant(req, grant) }
    try command.authorize(params, grant: grant)
    switch command.handler {
    case .blackboard: return try blackboardCommand(req, store)
    case .lifecycle: return try lifecycle(req, store, grant)
    case .boardEdit:
      if req.method == "card.create", params["presentation"] == .string("blackboard_image") { return try blackboardCommand(req, store) }
      return try editBoard(req, store)
    case .inbox: return try inboxCommand(req, store)
    case .remote:
      if ["undo-scratchpad","redo-scratchpad"].contains(params["action"]?.text ?? ""), !grant.apply { throw AgentFault.denied }
      if params["lock-zoom"] != nil && !grant.apply { throw AgentFault.denied }
      guard let remoteControl else { throw AgentFault.absent }
      if req.params["panel"] == .string("diff-inspector") && !grant.history { throw AgentFault.denied }
      if req.params["action"] == .string("clear-scratchpad") && !grant.apply { throw AgentFault.denied }
      if req.params["action"] == .string("save-scratchpad") && !(grant.apply && grant.create) { throw AgentFault.denied }
      return try waitForModel { try await remoteControl(req, store) }
    case .peripheral: return try peripheral(req, store)
    case .flow: return try runFlow(req, store, grant)
    case .existing: break
    }
    if req.method.hasPrefix("board.link.") { return try cardLinkCommand(req, store, grant) }
    if req.method == AgentBoardSketch.method { return try boardSketch(req, store, grant) }
    if req.method == AgentBoardTour.method { return try boardTour(req, store, grant) }
    if req.method == "board.templates" { return BoardTemplateCatalog.listing }
    if req.method == "workspace.list" {
      let title = try store.canvasDatabase.read { db in
        try String.fetchOne(
          db, sql: "SELECT title FROM workspace WHERE id=?", arguments: [store.workspaceID]) ?? ""
      }
      return .object([
        "workspaces": .list([
          .object([
            "id": .string(store.workspaceID), "title": .string(title), "state": .string("open"),
          ])
        ])
      ])
    }
    if req.method == "canvas.list" {
      guard grant.objects == nil else { throw AgentFault.denied }
      let format = try AgentBoardReportFormat(parameter: params["format"])
      return try store.database.read { db in
        let active = try AtlasStore.activeCanvasID(db)
        let canvases = try AtlasStore.canvasViews(db)
        if format == .markdown {
          return .string(BoardQueryMarkdown.renderCanvases(canvases, activeID: active))
        }
        return .object(["canvases": .list(canvases.map { canvas in
          .object(["id": .string(canvas.id), "title": .string(canvas.title), "is_active": .bool(canvas.id == active),
                   "mode": .string(canvas.blackboardMode ? "blackboard" : "standard"), "zoom_locked": .bool(canvas.zoomLocked), "card_count": .number(Double(canvas.cardCount)), "region_count": .number(Double(canvas.regionCount))])
        })])
      }
    }
    if req.method == "canvas.create" {
      guard grant.create, grant.apply, grant.objects == nil else { throw AgentFault.denied }
      guard let raw = params["title"]?.text else { throw AgentFault.invalid }
      let name = try AtlasStore.canvasTitle(raw), focus = try boolean("focus", in: req)
      return try mutate(req, store) { db in
        let id = writingID()
        let batch = writingID()
        var edits = [RegionEdit(.canvas_view, id, nil, ["id": id, "title": name])]
        if params["mode"] == .string("blackboard") { edits += try BlackboardSettings(true).edits(db, id) }
        try saveRegionBatch(db, edits,
          title: CoreL10n.Status.设计画板, id: batch, actor: "cli")
        try DirectAgentBatch(kind: .canvas, target: id, canvas: store.canvasID).save(db, id: batch)
        if focus { try AtlasStore.writeViewState(db, key: "activeCanvas", json: try writingJSON(id)) }
        return .object(["id": .string(id), "mode": params["mode"] ?? .string("standard"), "batch_id": .string(batch), "canvas_id": .string(id), "canvas_title": .string(name), "status": .string("applied"),
                        "focus_canvas": focus ? .string(id) : .null])
      }
    }
    if ["read", "search"].contains(req.method) { return try page(req, store, grant) }
    if req.method == AgentBoardDiff.method {
      return try boardRevision(req, store, grant)
    }
    if req.method == "board.doctor" || req.method == "board.tags" {
      guard grant.objects == nil else { throw AgentFault.denied }
      let format = try AgentBoardReportFormat(parameter: params["format"])
      let board = params["board"]?.text
      guard params["board"] == nil || board?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      else { throw AgentFault.invalid }
      do {
        if req.method == "board.tags" {
          let (report, title) = try store.boardTags(boardID: board)
          switch format {
          case .json: return try .encoded(report)
          case .markdown: return .string(report.markdown(boardTitle: title))
          }
        }
        let report = try BoardDoctor.inspect(store, boardID: board, pluginsDirectory: pluginDirectory)
        switch format {
        case .json: return try .encoded(report)
        case .markdown: return .string(BoardReviewSummaryMarkdown.render(report))
        }
      } catch AtlasStoreError.invalid(let message) {
        throw AgentFault("BOARD_NOT_FOUND", message)
      }
    }
    if req.method == AgentBoardOutline.method {
      guard grant.objects == nil else { throw AgentFault.denied }
      let request = try AgentBoardOutline(params: params)
      let outline = try store.boardOutline().filtered(by: request.query, onlyWithOpenReviews: request.onlyOpenReviews)
      switch request.format {
      case .json: return outline.agentValue
      case .markdown:
        let title = try store.canvasDatabase.read { db in
          try String.fetchOne(db, sql: "SELECT title FROM canvas_view WHERE id=?", arguments: [store.canvasID])
        }
        return .string(outline.markdown(boardTitle: title))
      }
    }
    if req.method == AgentObsidianCardExport.method {
      // A note can name its board, region and linked cards outside a single-object grant.
      guard grant.objects == nil else { throw AgentFault.denied }
      let request = try AgentObsidianCardExport(params: params)
      do {
        let note = try ObsidianVaultExporter.exportCardNote(store: store, cardID: request.id, includeReviews: request.includeReviews)
        return .object(["id": .string(request.id), "markdown": .string(note)])
      } catch AtlasStoreError.boardCardNotFound {
        throw AgentFault("NOT_FOUND", CoreL10n.Errors.画布卡片不存在)
      }
    }
    if req.method == "board.list" {
      return try store.canvasDatabase.read { db in
        let scope = try allowedScope(store: store, db: db, grant: grant)
        let boards = try AtlasStore.allBoardSummaries(db).filter { board in
          (id == nil || board.id == id) && board.entries.allSatisfy { scope.placements.contains($0.id) } &&
          Set(board.sourceIDs).isSubset(of: scope.objects)
        }
        let visible = try boards.prefix(50).map { board in
          var result = board
          try CanvasScope.$id.withValue(board.canvas_id ?? store.canvasID) {
            let neighbours = try BoardSpatialLayout.neighbours(db, of: board.regions).filter {
              grant.objects == nil || scope.regions.contains($0.id)
            }
            let outOfBounds = try BoardSpatialLayout.outOfBoundsCards(db, board: board.id, groups: board.regions)
            result.layout_warnings = BoardSpatialLayout.warnings(board.regions, neighbours: neighbours, outOfBounds: outOfBounds)
          }
          return result
        }
        return .object(["boards": try .encoded(visible)])
      }
    }
    if req.method == "board.delete-region" { return try deleteBoardRegion(req, store, grant) }
    if ["board.layout", "board.move"].contains(req.method) { return try layoutBoard(req, store, grant) }
    if ["board.create", "board.sync"].contains(req.method) { return try writeBoard(req, store, grant) }
    if req.method == "board.marks" || req.method == "board.mark-resolve" {
      return try reviewCommand(req, store, grant)
    }
    if req.method == AgentWidgetOpen.method {
      return try openWidget(AgentWidgetOpen(params: params), store: store, grant: grant)
    }
    if let id, ["batch.diff", "batch.rollback"].contains(req.method),
       let batch = try store.canvasDatabase.read({ try DirectAgentBatch.load($0, id: id) }) {
      return try directBatch(req, store, grant, id: id, batch: batch)
    }
    if let id, ["batch.diff", "batch.apply", "batch.rollback"].contains(req.method),
      let batch = try store.canvasDatabase.read({ try BoardAgentBatch.load($0, id: id) }) {
      return try boardBatch(req, store, grant, id: id, batch: batch)
    }
    if req.method == "board.submit" {
      guard grant.propose else { throw AgentFault.denied }
      guard let source = params["source"]?.text, !source.isEmpty else { throw AgentFault.invalid }
      let board = params["board"]?.text
      func authorize(_ db: Database) throws {
        let scope = try allowedScope(store: store, db: db, grant: grant)
        guard scope.objects.contains(source) else { throw AgentFault.denied }
        if let board {
          guard let current = try AtlasStore.allBoardSummaries(db).first(where: { $0.id == board }),
            current.entries.allSatisfy({ scope.placements.contains($0.id) }),
            Set(current.sourceIDs).isSubset(of: scope.objects) else { throw AgentFault.denied }
        }
      }
      try store.canvasDatabase.read(authorize)
      let material = try store.boardSource(id: source, version: grant.history ? params["version"]?.text : nil)
      if let requested = params["version"]?.text, requested != material.version { throw AgentFault.denied }
      let draft: BoardStructure
      if let structure = params["structure"] {
        draft = try BoardStructure.decodeModel(JSONEncoder().encode(structure), source: material)
      } else {
        draft = try BoardDocumentParser.parse(material)
      }
      let plan = try store.planBoard(source: material, updating: board, structure: draft)
      return try mutate(req, store, check: { db, _, _ in try authorize(db) }) { db in
        try authorize(db)
        let id = UUID().uuidString
        var proposal = BoardAgentProposal(id: id, source: source, version: material.version, title: material.title,
          board: board, structure: draft)
        proposal.destination = plan.destination
        try db.execute(sql: """
          INSERT INTO workspace_settings(key,value_json,revision,updated_at) VALUES (?,?,1,?)
          """, arguments: [BoardAgentProposal.prefix + id, try writingJSON(proposal), writingDate()])
        return .object(["id": .string(id), "status": .string("reviewable"), "changes": .number(Double(plan.changes.count))])
      }
    }
    if req.method == "content.create" {
      guard grant.create else { throw AgentFault.denied }
      guard params["kind"]?.text ?? "idea" == "idea", let raw = params["body"]?.text,
        !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, raw.utf8.count <= 262144
      else { throw AgentFault.invalid }
      return try mutate(
        req, store,
        check: { _, value, issuer in
          // Create does not authorize reading the result of another scope's earlier request.
          guard let id = value.fields?["id"]?.text else { throw AgentFault.denied }
          if let allowed = grant.objects, !allowed.contains(id) {
            guard let issuer, issuer == self.grantID else { throw AgentFault.denied }
          }
        }
      ) { db in
        let item = try store.createAgentIdea(
          raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
            of: "\r", with: "\n"), db: db)
        let batch = writingID()
        let place = "map.content." + item.id
        guard let image = try RegionTable.placement.image(db, id: place, keys: RegionTable.placement.columns),
          let published = try RegionTable.content_node.image(db, id: item.id, keys: RegionTable.content_node.columns)
        else { throw AgentFault.invalid }
        // Keep the immutable source version when undoing creation; remove its initial placement and recycle the idea.
        var recycled = published
        recycled["deleted_at"] = writingDate()
        try recordAppliedCanvasBatch(db, [(.init(.content_node, item.id, recycled, published), 1),
          (.init(.placement, place, nil, image), 0)], title: CoreL10n.Status.灵感, id: batch, actor: "cli")
        try DirectAgentBatch(kind: .idea, target: item.id, canvas: store.canvasID).save(db, id: batch)
        return .object([
          "batch_id": .string(batch), "id": .string(item.id), "version": .string(item.currentVersionID!),
          "kind": .string("idea"),
        ])
      }
    }
    if req.method == "proposal.submit" {
      guard grant.propose else { throw AgentFault.denied }
      guard let selection = params["placements"], let changes = params["edits"],
        let title = params["title"]?.text, !title.isEmpty, title.count <= 240
      else { throw AgentFault.invalid }
      let placements = try selection.decoded(Set<String>.self)
      let regions = try params["regions"]?.decoded(Set<String>.self) ?? []
      let edits = try changes.decoded([OrganizationEdit].self)
      guard !placements.isEmpty, placements.count <= 64, regions.count <= 16, !edits.isEmpty,
        edits.count <= 64
      else { throw AgentFault.invalid }
      let ids = try store.canvasDatabase.read { db in try allowedScope(store: store, db: db, grant: grant)
      }
      guard placements.isSubset(of: ids.placements), regions.isSubset(of: ids.regions) else {
        throw AgentFault.denied
      }
      let scope = try store.organizationScope(
        placements: placements, regions: regions, allowed: Array(Set(edits.map(\.action))))
      return try mutate(req, store) { db in
        try store.verifyOrganization(scope, edits)
        let id = UUID().uuidString
        try store.recordOrganization(
          db, id: id, scope: scope, edits: edits, title: title, actor: "cli")
        return .object(["id": .string(id), "status": .string("reviewable")])
      }
    }
    guard ["batch.diff", "batch.apply", "batch.rollback"].contains(req.method) else {
      throw AgentFault("UNKNOWN_COMMAND", CoreL10n.Errors.此命令未开放)
    }
    guard let id, !id.isEmpty else { throw AgentFault.invalid }
    let authorizedPlan: (Database) throws -> OrganizationPlan = { db in
      let plan: OrganizationPlan
      do { plan = try store.loadOrganization(db, id) } catch { throw AgentFault.denied }
      let allowed = try self.allowedScope(store: store, db: db, grant: grant)
      // Compare frozen target identities too: a removed placement must not grant access to another target.
      let permitted = plan.scope.objects.allSatisfy { o in
        if o.kind != "turn" { return allowed.objects.contains(o.target) }
        guard
          let row = try? Row.fetchOne(
            db, sql: "SELECT question_node_id,answer_node_id FROM inquiry_turn WHERE id=?",
            arguments: [o.target])
        else { return false }
        return ["question_node_id", "answer_node_id"].compactMap { row[$0] as String? }.allSatisfy(
          allowed.objects.contains)
      }
      guard permitted, Set(plan.scope.regions.map(\.id)).isSubset(of: allowed.regions) else {
        throw AgentFault.denied
      }
      if req.method != "batch.diff" {
        let permittedAction = req.method == "batch.apply" ? grant.apply : grant.rollback
        guard permittedAction,
          grant.removeEntrance || !plan.edits.contains(where: { $0.action == .removeEntrance })
        else {
          throw AgentFault("approval_required", CoreL10n.Errors.请在LivingAtlas中确认这批修改(id))
        }
      }
      return plan
    }
    let run: (Database) throws -> AgentValue = { db in
      let plan = try authorizedPlan(db)
      if req.method == "batch.diff" {
        let offset = params["offset"]?.integer ?? 0
        let limit = params["limit"]?.integer ?? 12
        guard (0...plan.edits.count).contains(offset), (1...64).contains(limit) else {
          throw AgentFault.invalid
        }
        let items = try plan.edits.dropFirst(offset).prefix(limit).map { e -> AgentValue in
          guard let original = plan.scope.objects.first(where: { $0.id == e.target }) else {
            throw AgentFault.invalid
          }
          var from: [String: AgentValue] = [
            "version": .string(original.version), "title": .string(original.title),
          ]
          switch e.action {
          case .move, .addEntrance, .removeEntrance:
            from["x"] = .number(original.x)
            from["y"] = .number(original.y)
            from["region"] = original.region.map(AgentValue.string) ?? .null
          case .rewrite: from["body"] = .string(original.body)
          case .relate:
            from["links"] = try .encoded(
              plan.scope.links.filter { $0.from == e.target || $0.to == e.target })
          }
          return .object(["before": .object(from), "after": try .encoded(e)])
        }
        return .object([
          "id": .string(id), "title": .string(plan.summary), "status": .string(plan.status),
          "items": .list(items),
          "next_offset": offset + items.count < plan.edits.count
            ? .number(Double(offset + items.count)) : .null,
        ])
      }
      // Recheck policy, forward revisions and reverse dependencies in the same database transaction.
      if req.method == "batch.apply" {
        if (try store.applyOrganizationInsideTransaction(db, id)) != nil {
          throw AgentFault("VERSION_CONFLICT", CoreL10n.Errors.批次依据已经变化)
        }
      } else {
        do { _ = try store.undoOrganizationInsideTransaction(db, id, actor: "cli") } catch {
          throw AgentFault("VERSION_CONFLICT", CoreL10n.Errors.该批次仍有依赖或已发生修改)
        }
      }
      return .object([
        "id": .string(id), "status": .string(try store.loadOrganization(db, id).status),
      ])
    }
    if req.method == "batch.diff" { return try store.canvasDatabase.read(run) }
    return try mutate(req, store, check: { db, _, _ in _ = try authorizedPlan(db) }, run)
  }

  /// Moving a group also moves its hand-added and nested placements.
  private func authorizeBoardGeometry(_ board: BoardSummary, _ db: Database, _ store: AtlasStore,
                                      _ grant: AtlasAgentGrant) throws {
    guard grant.objects != nil else { return }
    let scope = try allowedScope(store: store, db: db, grant: grant)
    let members = try String.fetchAll(db, sql: """
      WITH RECURSIVE groups(id) AS (SELECT value FROM json_each(?) UNION
        SELECT r.id FROM region r JOIN groups g ON r.parent_region_id=g.id)
      SELECT p.id FROM placement p JOIN groups g ON p.parent_region_id=g.id
      """, arguments: [try writingJSON(board.regions.map(\.id))])
    guard Set(board.sourceIDs).isSubset(of: scope.objects),
      Set(members).union(board.entries.map(\.id)).isSubset(of: scope.placements) else { throw AgentFault.denied }
  }

  private func layoutBoard(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    guard grant.apply else { throw AgentFault.denied }
    guard let board = req.params["board"]?.text else { throw AgentFault.invalid }
    return try mutate(req, store, check: { db, _, issuer in
      if grant.objects != nil {
        guard issuer == self.grantID, let current = try AtlasStore.allBoardSummaries(db).first(where: { $0.id == board })
        else { throw AgentFault.denied }
        try self.authorizeBoardGeometry(current, db, store, grant)
      }
    }) { db in
      let destination = try BoardDestination.existing(db, board: board, fallback: store.canvasID)
      return try CanvasScope.$id.withValue(destination.id) {
        guard let current = try AtlasStore.boardSummaries(db).first(where: { $0.id == board }),
          let source = current.sourceIDs.first else { throw AgentFault.invalid }
        try authorizeBoardGeometry(current, db, store, grant)
        let edits: [RegionEdit]
        if req.method == "board.move" {
          guard let key = req.params["key"]?.text,
            let group = current.regions.first(where: { $0.id == key || $0.key == key || $0.key == "id/" + key }),
            case .number(let x) = req.params["x"], case .number(let y) = req.params["y"],
            x.ulp <= 1, y.ulp <= 1 else { throw AgentFault.invalid }
          edits = try BoardSpatialLayout.translate(db, group: group, to: CGPoint(x: x, y: y))
            + BoardSpatialLayout.setting(db, key: "region.pin." + group.id, value: "true")
        } else {
          let mode = try layoutMode(req.params["mode"])
          guard mode != .keep else { throw AgentFault.invalid }
          edits = try BoardSpatialLayout.edits(db, board: board, mode: mode)
        }
        let batch = writingID()
        if !edits.isEmpty {
          try saveRegionBatch(db, edits, title: CoreL10n.Status.整理排版, id: batch, actor: "cli")
          try BoardAgentBatch(board: board, source: source, destination: destination,
            originObjects: Set(current.sourceIDs)).save(db, id: batch)
        }
        let groups = try BoardSpatialLayout.groups(db, board: board)
        return .object(["board_id": .string(board), "canvas_id": .string(destination.id),
          "status": .string(edits.isEmpty ? "unchanged" : "applied"), "batch_id": edits.isEmpty ? .null : .string(batch),
          "regions": try .encoded(groups), "layout_warnings": try layoutWarnings(db, board: board, groups: groups, store: store, grant: grant)])
      }
    }
  }

  private func deleteBoardRegion(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    guard grant.apply && grant.removeEntrance else { throw AgentFault.denied }
    guard let board = req.params["board"]?.text, let key = req.params["key"]?.text,
      req.params["canvas"] == nil || req.params["canvas"]?.text != nil else { throw AgentFault.invalid }
    let force = try boolean("force", in: req)
    return try mutate(req, store, check: { db, receipt, issuer in
      if let objects = grant.objects {
        guard issuer == self.grantID, let id = receipt.fields?["batch_id"]?.text,
          let batch = try BoardAgentBatch.load(db, id: id), batch.originObjects.isSubset(of: objects)
        else { throw AgentFault.denied }
      }
    }) { db in
      let destination = try BoardDestination.existing(db, board: board, fallback: store.canvasID)
      guard req.params["canvas"]?.text.map({ $0 == destination.id }) != false else { throw AgentFault.invalid }
      return try CanvasScope.$id.withValue(destination.id) {
        guard let current = try AtlasStore.boardSummaries(db).first(where: { $0.id == board }),
          let source = current.sourceIDs.first else { throw AgentFault.invalid }
        try authorizeBoardGeometry(current, db, store, grant)
        guard let group = current.regions.first(where: { $0.id == key || $0.key == key || $0.key == "id/" + key })
        else { throw AgentFault("REGION_NOT_FOUND", CoreL10n.Errors.分组不存在) }
        let regions = try AtlasStore.regionSubtree(db, root: group.id)
        let placements = try String.fetchAll(db, sql: """
          WITH RECURSIVE members(id) AS (
            SELECT id FROM placement WHERE parent_region_id IN (SELECT value FROM json_each(?))
            UNION SELECT p.id FROM placement p JOIN members m ON json_extract(p.reader_state_json,'$.board_parent')=m.id
              WHERE p.view_id=atlas_canvas_id() AND json_extract(p.reader_state_json,'$.board_id')=?
          ) SELECT id FROM members ORDER BY id
          """, arguments: [try writingJSON(regions), board])
        var edits = try AtlasStore.boardRemovalEdits(db, placements: placements, regions: regions, force: force)
        let deletedContents = edits.filter { $0.table == .content_node }.map(\.id)
        let links = try AtlasStore.linksForBoardRemoval(db, placements: placements, deletedContents: deletedContents)
        var affected = Set(placements), endpointObjects = Set<String>()
        for link in links {
          affected.formUnion([link["lhs"] as String?, link["rhs"] as String?].compactMap { $0 })
          let objects = [link["from_object"] as String?, link["to_object"] as String?].compactMap { $0 }
          if let allowed = grant.objects {
            guard objects.count == 2, Set(objects).isSubset(of: allowed) else { throw AgentFault.denied }
          }
          endpointObjects.formUnion(objects)
          edits.append(try .patch(db, .semantic_relation, link["id"], ["deleted_at": writingDate()]))
        }
        if grant.objects != nil {
          guard try affected.isSubset(of: allowedScope(store: store, db: db, grant: grant).placements) else { throw AgentFault.denied }
        }
        let origins = try Row.fetchAll(db, sql: """
          SELECT p.content_id,p.document_id,t.question_node_id,t.answer_node_id FROM placement p
          LEFT JOIN inquiry_turn t ON t.id=p.turn_id WHERE p.id IN (SELECT value FROM json_each(?))
          """, arguments: [try writingJSON(affected)]).flatMap { r in
            ["content_id","document_id","question_node_id","answer_node_id"].compactMap { r[$0] as String? }
          }
        edits += try BoardSpatialLayout.setting(db, key: "board.order." + board,
          value: writingJSON(current.regions.filter { !regions.contains($0.id) }.map(\.key)))
        let batch = writingID()
        try saveRegionBatch(db, edits, title: CoreL10n.Boards.deleteRegion, id: batch, actor: "cli")
        try BoardAgentBatch(board: board, source: source, destination: destination,
          originObjects: Set(origins).union(current.sourceIDs).union(endpointObjects)).save(db, id: batch)
        return .object(["board_id": .string(board), "canvas_id": .string(destination.id),
          "region_id": .string(group.id), "status": .string("applied"), "batch_id": .string(batch)])
      }
    }
  }

  private func layoutMode(_ value: AgentValue?) throws -> BoardRelayout {
    guard let value else { return .auto }
    guard let raw = value.text, let mode = BoardRelayout(rawValue: raw) else { throw AgentFault.invalid }
    return mode
  }

  private func writeBoard(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    guard grant.create, grant.propose else { throw AgentFault.denied }
    let mode = try layoutMode(req.params["relayout"])
    let prune = try boolean("prune-protected", in: req)
    let creating = req.method == "board.create"
    if creating { try BoardTemplateCatalog.validateInput(req.params) }
    let requestedBoard = req.params["board"]?.text
    guard creating || requestedBoard?.isEmpty == false else { throw AgentFault.invalid }
    let requestedTitle = req.params["title"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !creating || (requestedTitle.map { (1...240).contains($0.count) } == true) else { throw AgentFault.invalid }
    let apply = try boolean("apply", in: req), focus = try boolean("focus", in: req)
    func authorizeBoard(_ db: Database) throws -> BoardSummary? {
      guard let requestedBoard else { return nil }
      let scope = try allowedScope(store: store, db: db, grant: grant)
      guard let board = try AtlasStore.allBoardSummaries(db).first(where: { $0.id == requestedBoard }),
        board.entries.allSatisfy({ scope.placements.contains($0.id) }),
        Set(board.sourceIDs).isSubset(of: scope.objects) else { throw AgentFault.denied }
      try authorizeBoardGeometry(board, db, store, grant)
      return board
    }
    let initial = try? store.canvasDatabase.read(authorizeBoard)
    let title = requestedTitle ?? initial?.title ?? CoreL10n.Status.设计画板
    let usesModuleHeadings = try store.canvasDatabase.read { db in
      try requestedBoard == nil || Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM workspace_settings WHERE key=?)",
        arguments: ["board.title." + (requestedBoard ?? "")]) == true
    }
    return try mutate(req, store, check: { db, _, issuer in
      if grant.objects != nil {
        guard let issuer, issuer == self.grantID else { throw AgentFault.denied }
        _ = try authorizeBoard(db)
      }
    }) { db in
      let existing = try authorizeBoard(db)
      guard creating || title == existing?.title else {
        throw AgentFault("VERSION_CONFLICT", CoreL10n.Errors.画板名称已改变)
      }
      let images = try store.stageBoardImages(req.params)
      var material = req.params
      if let id = req.params["template"]?.text {
        material["markdown"] = .string(try BoardTemplateCatalog.require(id: id).markdown())
      }
      let input = try AgentBoardMaterial(params: material, title: title, moduleLevel: usesModuleHeadings ? 1 : 2, images: images.mapValues(\.hash))
      let board = existing?.id ?? writingID()
      let active = try AtlasStore.activeCanvasID(db)
      let intoCurrent = try boolean("into-current", in: req), separate = try boolean("new-canvas", in: req)
      let named = req.params["canvas"]?.text
      guard req.params["canvas"] == nil || named != nil else { throw AgentFault.invalid }
      guard [intoCurrent, separate, named != nil].filter({ $0 }).count <= 1 else { throw AgentFault.invalid }
      let destination: BoardDestination
      if !creating || intoCurrent || named != nil {
        destination = try .existing(db, board: requestedBoard, fallback: named ?? active)
      } else {
        guard let current = try AtlasStore.canvasViews(db).first(where: { $0.id == active }) else { throw AgentFault.invalid }
        let new = separate || current.cardCount > 0 || current.regionCount > 0
        destination = .init(id: new ? writingID() : active, title: title, action: new ? .create : .renameEmpty, previousTitle: new ? nil : current.title)
      }
      return try CanvasScope.$id.withValue(destination.id) {
        let source = try AtlasStore.createAgentBoardSource(input.body, title: title, db: db, images: images)
        let plan = try destination.plan { try AtlasStore.planBoard(db, source: source, boardID: board, syncing: !creating,
          structure: input.structure, id: writingID(), preservesManualLayout: true, replacesRelations: input.replacesRelations, relayout: mode, pruneProtected: prune) }
        let permitted = plan.changes.filter { !$0.protected }
        let canApply = apply && grant.apply && (grant.removeEntrance || !permitted.contains { $0.kind == .removed && $0.placement != nil })
        if req.projectDirectory != nil && apply && !canApply { throw AgentFault.denied }
        if creating {
          try db.execute(sql: "INSERT INTO workspace_settings VALUES (?,?,1,?)",
            arguments: ["board.title." + board, try writingJSON(title), writingDate()])
        }
        let oldTargets: Set<String>
        if let existing {
          let entryIDs = Set(existing.entries.map(\.id))
          oldTargets = Set(try AtlasStore.mapEntries(db).filter { entryIDs.contains($0.id) }.map(\.target))
            .union(existing.sourceIDs)
        } else { oldTargets = [] }
        let batch = BoardAgentBatch(board: board, source: source.id, destination: destination, originObjects: oldTargets)
        if permitted.isEmpty {
          let order = plan.structure.nodes.filter { $0.role == .module }.sorted { ($0.anchor.line, $0.key) < ($1.anchor.line, $1.key) }.map(\.key)
          if try BoardSpatialLayout.edits(db, board: board, mode: mode, order: order).isEmpty {
            return try boardResult(db, plan, grant: grant, store: store, changes: [], status: "unchanged", batch: nil, focus: focus)
          }
        }
        try batch.save(db, id: plan.id)
        if canApply {
          try destination.prepare(db)
          _ = try store.applyBoardInsideTransaction(db, plan, selected: Set(permitted.map(\.id)),
            at: CGPoint(x: 80, y: 100), actor: "cli")
        } else {
          var proposal = BoardAgentProposal(id: plan.id, source: source.id, version: source.version,
            title: title, board: existing?.id, structure: input.structure, newBoardID: board, focusOnApply: focus,
            replacesRelations: input.replacesRelations)
          proposal.pruneProtected = prune
          proposal.relayout = mode
          proposal.destination = destination
          try db.execute(sql: "INSERT INTO workspace_settings VALUES (?,?,1,?)",
            arguments: [BoardAgentProposal.prefix + plan.id, try writingJSON(proposal), writingDate()])
        }
        if canApply && focus { try AtlasStore.writeViewState(db, key: "activeCanvas", json: try writingJSON(destination.id)) }
        return try boardResult(db, plan, grant: grant, store: store, changes: permitted, status: canApply ? "applied" : "reviewable",
          batch: plan.id, focus: canApply && focus)
      }
    }
  }

  private func layoutWarnings(_ db: Database, board: String, groups: [BoardGroupGeometry], store: AtlasStore,
                              grant: AtlasAgentGrant) throws -> AgentValue {
    let permitted = try grant.objects == nil ? nil : allowedScope(store: store, db: db, grant: grant).regions
    let neighbours = try BoardSpatialLayout.neighbours(db, of: groups).filter { permitted?.contains($0.id) != false }
    let outOfBounds = try BoardSpatialLayout.outOfBoundsCards(db, board: board, groups: groups)
    return BoardSpatialLayout.warnings(groups, neighbours: neighbours, outOfBounds: outOfBounds)
  }

  private func boardResult(_ db: Database, _ plan: BoardSyncPlan, grant: AtlasAgentGrant, store: AtlasStore, changes: [BoardSyncPlan.Change], status: String,
                           batch: String?, focus: Bool) throws -> AgentValue {
    let groups = try BoardSpatialLayout.groups(db, board: plan.boardID)
    return .object([
      "regions": try .encoded(groups), "layout_warnings": try layoutWarnings(db, board: plan.boardID, groups: groups, store: store, grant: grant),
      "canvas_id": .string(plan.destination?.id ?? CanvasScope.id), "canvas_title": .string(plan.destination?.title ?? ""),
      "focus_canvas": focus ? .string(plan.destination?.id ?? CanvasScope.id) : .null,
      "board_id": .string(plan.boardID), "source_id": .string(plan.source.id),
      "batch_id": batch.map(AgentValue.string) ?? .null, "status": .string(status),
      "focus_board": focus ? .string(plan.boardID) : .null,
      "module_count": .number(Double(plan.structure.nodes.filter { $0.role == .module }.count)),
      "node_count": .number(Double(plan.structure.nodes.count)),
      "added": .number(Double(changes.filter { $0.kind == .added }.count)),
      "updated": .number(Double(changes.filter { $0.kind == .updated }.count)),
      "removed": .number(Double(changes.filter { $0.kind == .removed }.count)),
      "protected": .number(Double(plan.changes.filter(\.protected).count)),
    ])
  }

  private func boardRevision(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    // Historical reports can contain removed cards and former relation endpoints.
    guard grant.history, grant.objects == nil else { throw AgentFault.denied }
    let request = try AgentBoardDiff(params: req.params)
    do {
      let diff = try store.database.read { db in
        let canvas = try request.isRange && request.board == nil ? AtlasStore.activeCanvasID(db) : nil
        return try AtlasStore.revisionDiff(db, batchID: request.checkpoint, range: request.isRange,
                                           canvasID: canvas, boardID: request.board)
      }
      switch request.format {
      case .json: return try .encoded(diff)
      case .markdown: return .string(BoardDiffMarkdown.render(diff))
      }
    } catch let error as AtlasStoreError {
      throw AgentFault("DIFF_UNAVAILABLE", error.localizedDescription)
    }
  }

  private func cardLinkCommand(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    let params = req.params
    func optionalText(_ key: String, allowEmpty: Bool = false) throws -> String? {
      guard let value = params[key] else { return nil }
      guard let string = value.text,
        allowEmpty || !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentFault.invalid }
      return string
    }
    func permittedCards(_ db: Database) throws -> Set<String>? {
      guard grant.objects != nil else { return nil }
      return try allowedScope(store: store, db: db, grant: grant).placements
    }
    func authorize(_ cards: [String], in db: Database) throws {
      if let allowed = try permittedCards(db), !Set(cards).isSubset(of: allowed) { throw AgentFault.denied }
    }
    if req.method == "board.link.list" {
      let card = try optionalText("card")
      return try store.canvasDatabase.read { db in
        let allowed = try permittedCards(db)
        if let card, allowed?.contains(card) == false { throw AgentFault.denied }
        let links = try AtlasStore.listCardLinks(db, cardID: card).filter { link in
          allowed.map { $0.contains(link.fromCardID) && $0.contains(link.toCardID) } ?? true
        }
        return .object(["links": try .encoded(links)])
      }
    }

    let apply = try boolean("apply", in: req)
    if apply && !grant.apply { throw AgentFault.denied }
    func response(_ link: BoardCardLink, status: String, batch: String? = nil) throws -> AgentValue {
      .object(["id": .string(link.id), "link": try .encoded(link), "status": .string(status),
        "batch_id": batch.map(AgentValue.string) ?? .null])
    }
    do {
      if req.method == "board.link.add" {
        guard let from = try optionalText("from"), let to = try optionalText("to"),
          let relation = MapRelation(rawValue: try optionalText("relation") ?? MapRelation.related_to.rawValue)
        else { throw AgentFault.invalid }
        let note = try optionalText("note", allowEmpty: true) ?? ""
        if !apply {
          return try store.canvasDatabase.read { db in
            try authorize([from, to], in: db)
            let plan = try AtlasStore.cardLinkPlan(db, from: from, to: to, relation: relation)
            if let duplicate = plan.duplicate { return try response(duplicate, status: "unchanged") }
            return .object(["status": .string("preview"), "fromCardID": .string(from), "toCardID": .string(to),
              "relation": .string(relation.rawValue), "relationLabel": .string(relation.label), "note": .string(note)])
          }
        }
        return try mutate(req, store, check: { db, _, _ in try authorize([from, to], in: db) }) { db in
          try authorize([from, to], in: db)
          let change = try AtlasStore.connectCards(db, from: from, to: to, relation: relation, note: note, actor: "cli")
          return try response(change.link, status: change.batchID == nil ? "unchanged" : "applied", batch: change.batchID)
        }
      }
      guard let id = try optionalText("id") else { throw AgentFault.invalid }
      func link(_ db: Database) throws -> BoardCardLink {
        let links = try AtlasStore.listCardLinks(db, linkID: id)
        guard let link = links.first else {
          throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingLink)
        }
        try authorize([link.fromCardID, link.toCardID], in: db)
        return link
      }
      if !apply { return try store.canvasDatabase.read { try response(link($0), status: "preview") } }
      return try mutate(req, store, check: { db, result, _ in
        guard let receipt = result.fields?["link"]?.fields,
          let from = receipt["fromCardID"]?.text, let to = receipt["toCardID"]?.text else { throw AgentFault.denied }
        try authorize([from, to], in: db)
      }) { db in
        let existing = try link(db)
        let batch = try AtlasStore.disconnectCardLink(db, link: existing, actor: "cli")
        return try response(existing, status: "applied", batch: batch)
      }
    } catch AtlasStoreError.invalid(let message) {
      throw AgentFault("INVALID_CARD_LINK", message)
    }
  }

  private func directBatch(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant,
                           id: String, batch: DirectAgentBatch) throws -> AgentValue {
    func authorize(_ db: Database) throws {
      if req.method == "batch.rollback", batch.kind == .canvas, !grant.removeEntrance,
         try Bool.fetchOne(db, sql: """
           SELECT EXISTS(SELECT 1 FROM change_operation WHERE batch_id=? AND target_kind='placement')
           """, arguments: [id]) == true { throw AgentFault.denied }
      guard let objects = grant.objects else { return }
      switch batch.kind {
      case .canvas, .sketch, .boardEdit, .placementChange, .promotion: throw AgentFault.denied
      case .idea: guard objects.contains(batch.target) else { throw AgentFault.denied }
      case .cardLink, .cardStatus:
        let scope = try allowedScope(store: store, db: db, grant: grant)
        guard let cards = batch.cards, Set(cards).isSubset(of: scope.placements) else { throw AgentFault.denied }
      case .mark:
        let scope = try allowedScope(store: store, db: db, grant: grant)
        guard scope.placements.contains(batch.target) || scope.regions.contains(batch.target) else { throw AgentFault.denied }
      }
    }
    func status(_ db: Database) throws -> String {
      guard let value = try String.fetchOne(db, sql: "SELECT status FROM change_batch WHERE id=?", arguments: [id])
      else { throw AgentFault.invalid }
      return value
    }
    if req.method == "batch.diff" {
      return try store.canvasDatabase.read { db in
        try authorize(db)
        return .object(["id": .string(id), "target": .string(batch.target), "status": .string(try status(db))])
      }
    }
    guard grant.rollback, ![.idea, .placementChange, .promotion].contains(batch.kind) || grant.removeEntrance else { throw AgentFault.denied }
    let result = try mutate(req, store, check: { db, _, _ in try authorize(db) }) { db in
      try authorize(db)
      if try status(db) == "applied" {
        try CanvasScope.$id.withValue(batch.canvas) {
          _ = try BoardAgentBatch.reverseOperations(db, id: id)
          if batch.kind == .cardLink { try AtlasStore.checkRestoredCardLink(db, id: batch.target) }
        }
      }
      return .object(["id": .string(id), "status": .string(try status(db)),
        "focus_canvas": batch.kind == .canvas ? .string(try AtlasStore.activeCanvasID(db)) : .null])
    }
    if batch.kind == .promotion, result.fields?["status"] == .string("rolled_back"),
       try store.database.read({ db in
         try Bool.fetchOne(db, sql: "SELECT NOT EXISTS(SELECT 1 FROM placement WHERE id=?)", arguments: [batch.target])
       }) == true {
      try GlobalInboxStore().undoPromotion(entry: batch.target, workspace: store.workspaceID)
    }
    return result
  }

  private func boardBatch(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant, id: String,
                          batch: BoardAgentBatch) throws -> AgentValue {
    func authorize(_ db: Database) throws {
      let scope = try allowedScope(store: store, db: db, grant: grant)
      let existing = try AtlasStore.allBoardSummaries(db).first { $0.id == batch.board }
      if let existing { try authorizeBoardGeometry(existing, db, store, grant) }
      if grant.objects == nil {
        // Removed items are intentionally absent from the live search scope.
        guard scope.objects.contains(batch.source),
          existing?.entries.allSatisfy({ scope.placements.contains($0.id) }) != false else { throw AgentFault.denied }
      } else {
        guard batch.originObjects.isSubset(of: grant.objects ?? []), scope.objects.contains(batch.source),
          existing?.entries.allSatisfy({ scope.placements.contains($0.id) }) != false else { throw AgentFault.denied }
      }
    }
    if req.method == "batch.rollback" {
      guard grant.rollback else { throw AgentFault("approval_required", CoreL10n.Errors.请在应用中授权撤回) }
      return try mutate(req, store, check: { db, _, _ in try authorize(db) }) { db in
        try authorize(db)
        // Keep board rollback consistent with organization batches that removed entrances.
        let removes = try Bool.fetchOne(db, sql: """
          SELECT EXISTS(SELECT 1 FROM change_operation WHERE batch_id=? AND target_kind='placement' AND after_json IS NULL)
          """, arguments: [id]) == true
        guard !removes || grant.removeEntrance else {
          throw AgentFault("approval_required", CoreL10n.Errors.请在应用中允许将卡片移出画布)
        }
        return try CanvasScope.$id.withValue(batch.destination?.id ?? "atlas") { try batch.rollback(db, id: id) }
      }
    }
    let proposal = try store.pendingBoardProposals().first { $0.id == id }
    if req.method == "batch.diff" {
      try store.canvasDatabase.read(authorize)
      let plan = try proposal.map(store.previewBoardProposal)
      let offset = req.params["offset"]?.integer ?? 0, limit = req.params["limit"]?.integer ?? 12
      let count = plan?.changes.count ?? 0
      guard (0...count).contains(offset), (1...64).contains(limit) else { throw AgentFault.invalid }
      let items = (plan?.changes ?? []).dropFirst(offset).prefix(limit)
      let status = try store.canvasDatabase.read {
        try String.fetchOne($0, sql: "SELECT status FROM change_batch WHERE id=?", arguments: [id])
      } ?? "reviewable"
      return .object(["id": .string(id), "status": .string(status), "board_id": .string(batch.board),
        "items": .list(items.map { change in .object(["id": .string(change.id), "change": .string(change.kind.rawValue),
          "title": .string(change.title), "protected": .bool(change.protected)]) }),
        "next_offset": offset + items.count < count ? .number(Double(offset + items.count)) : .null])
    }
    guard grant.apply else { throw AgentFault("approval_required", CoreL10n.Errors.请在应用中授权应用画板提案) }
    return try mutate(req, store, check: { db, _, _ in try authorize(db) }) { db in
      try authorize(db)
      guard let proposal else { throw AgentFault("VERSION_CONFLICT", CoreL10n.Errors.画板提案已处理) }
      let body = try String.fetchOne(db, sql: """
        SELECT v.markdown_text FROM document_version v JOIN document d ON d.id=v.document_id
        WHERE d.deleted_at IS NULL AND v.id=? AND d.id=?
        """, arguments: [proposal.version, proposal.source])
      guard let body else { throw AgentFault("VERSION_CONFLICT", CoreL10n.Errors.画板的回来源文档已移除) }
      let source = BoardSource(id: proposal.source, version: proposal.version, title: proposal.title, body: body,
        images: try AtlasStore.writingImageLinks(db, version: proposal.version))
      let destination = try proposal.destination ?? BoardDestination.existing(db, board: proposal.board, fallback: "atlas")
      try destination.prepare(db)
      return try CanvasScope.$id.withValue(destination.id) {
        let plan = try destination.plan { try AtlasStore.planBoard(db, source: source, boardID: batch.board, syncing: proposal.board != nil,
          structure: proposal.structure, id: id, preservesManualLayout: true, replacesRelations: proposal.replacesRelations == true, relayout: proposal.relayout, pruneProtected: proposal.pruneProtected == true) }
        let permitted = plan.changes.filter { !$0.protected }
        guard grant.removeEntrance || !permitted.contains(where: { $0.kind == .removed && $0.placement != nil }) else {
          throw AgentFault("approval_required", CoreL10n.Errors.这项画板修改会将卡片移出画布)
        }
        let applied = try store.applyBoardInsideTransaction(db, plan, selected: Set(permitted.map(\.id)),
          at: CGPoint(x: 80, y: 100), accepting: id, actor: "cli")
        if proposal.focusOnApply == true { try AtlasStore.writeViewState(db, key: "activeCanvas", json: try writingJSON(destination.id)) }
        return try boardResult(db, plan, grant: grant, store: store, changes: permitted, status: applied == nil ? "unchanged" : "applied",
          batch: applied, focus: proposal.focusOnApply == true)
      }
    }
  }

  private func boolean(_ key: String, in req: AgentRequest) throws -> Bool {
    guard let value = req.params[key] else { return false }
    guard case .bool(let enabled) = value else { throw AgentFault.invalid }
    return enabled
  }

  private func reviewCommand(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    let resolving = req.method == "board.mark-resolve"
    func visible(_ db: Database, matching id: String? = nil) throws -> [(BoardReviewMark, BoardReviewTarget)] {
      let scope = try allowedScope(store: store, db: db, grant: grant)
      return try AtlasStore.boardReviewMarks(db).compactMap { mark in
        guard id == nil || mark.id == id, scope.placements.contains(mark.targetID) || scope.regions.contains(mark.targetID),
          let target = try AtlasStore.boardReviewTarget(db, mark.targetID) else { return nil }
        return (mark, target)
      }
    }
    if resolving {
      guard grant.apply else { throw AgentFault("approval_required", CoreL10n.Errors.请在应用中授权修改评审疑问) }
      guard let id = req.params["id"]?.text, !id.isEmpty,
        let raw = req.params["resolution"]?.text, let text = try? AtlasStore.reviewText(raw) else { throw AgentFault.invalid }
      return try mutate(req, store, check: { db, _, _ in
        guard try !visible(db, matching: id).isEmpty else { throw AgentFault.denied }
      }) { db in
        guard let (mark, _) = try visible(db, matching: id).first else { throw AgentFault.denied }
        guard let target = try AtlasStore.boardReviewTarget(db, mark.targetID) else { throw AgentFault.denied }
        let batch = try CanvasScope.$id.withValue(target.canvasID) { () throws -> String? in
          guard try AtlasStore.resolveReviewMark(db, mark, resolution: text, actor: "cli"),
            let batch = try MapHistory.read(db).applied.last else { return nil }
          try DirectAgentBatch(kind: .mark, target: mark.targetID, canvas: target.canvasID).save(db, id: batch)
          return batch
        }
        return .object(["id": .string(id), "batch_id": batch.map(AgentValue.string) ?? .null, "resolved": .bool(true), "resolution": .string(text)])
      }
    }
    let unresolved = try boolean("unresolved", in: req)
    let board = req.params["board"]?.text
    let kind = req.params["kind"]?.text.flatMap(BoardReviewMark.Kind.init(rawValue:))
    guard req.params["kind"] == nil || kind != nil else { throw AgentFault.invalid }
    let offset = req.params["offset"]?.integer ?? 0, limit = req.params["limit"]?.integer ?? 32
    guard offset >= 0, (1...32).contains(limit) else { throw AgentFault.invalid }
    return try store.canvasDatabase.read { db in
      let scope = try allowedScope(store: store, db: db, grant: grant)
      let marks = try visible(db).filter { mark, target in
        (req.params["canvas"]?.text == nil || req.params["canvas"]?.text == target.canvasID) && (board == nil || target.boardID == board) && (!unresolved || !mark.resolved) && (kind == nil || mark.kind == kind)
      }
      var results: [AgentValue] = []
      var size = 0
      for (mark, target) in marks.dropFirst(offset).prefix(limit) {
        var fields = try AgentValue.encoded(mark).fields ?? [:]
        fields["canvas_id"] = .string(target.canvasID)
        fields["canvas_title"] = .string(target.canvasTitle)
        fields["target_title"] = .string(target.title)
        fields["region_title"] = target.regionTitle.map(AgentValue.string) ?? .null
        fields["target_excerpt"] = .string(target.excerpt)
        fields["board_id"] = target.boardID.map(AgentValue.string) ?? .null
        fields["resolution"] = mark.resolution.map(AgentValue.string) ?? .null
        let row = AgentValue.object(fields)
        size += try JSONEncoder().encode(row).count
        guard size < 900_000 else { break }
        results.append(row)
      }
      let targetCanvasID = req.params["canvas"]?.text ?? marks.first?.1.canvasID ?? store.canvasID
      let annotations: [BoardSketchAnnotation] = (try? CanvasScope.$id.withValue(targetCanvasID) {
        try AtlasStore.requireCanvas(db, targetCanvasID)
        let (map, regions, cards) = try AtlasStore.boardSnapshotScene(db, fullText: false)
        let sketches = try AtlasStore.canvasSketches(db)
        // Resolve the real card before applying the grant. Removing other cards first
        // could associate their annotations with a nearby permitted card.
        let entries = grant.objects == nil ? map.entries.filter { scope.placements.contains($0.id) } : map.entries
        let notes = BoardMarkdownSpecExporter.sketchAnnotations(sketches: sketches, entries: entries,
          regions: regions.filter { scope.regions.contains($0.id) }, cards: cards)
        guard grant.objects != nil else { return notes }
        return notes.filter { note in
          if let card = note.targetCardID { return scope.placements.contains(card) }
          return note.regionTitle != nil
        }
      }) ?? []
      let sketches = annotations.map { note in
        AgentValue.object([
          "id": .string(note.id),
          "text": .string(note.text),
          "ink": .string(note.ink),
          "x": .number(note.x),
          "y": .number(note.y),
          "width": .number(note.width),
          "height": .number(note.height),
          "target_card_id": note.targetCardID.map(AgentValue.string) ?? .null,
          "target_card_title": note.targetCardTitle.map(AgentValue.string) ?? .null,
          "region_title": note.regionTitle.map(AgentValue.string) ?? .null,
          "relation": .string(note.relation),
        ])
      }
      return .object(["marks": .list(results), "total": .number(Double(marks.count)),
        "sketch_annotations": .list(sketches),
        "next_offset": offset + results.count < marks.count ? .number(Double(offset + results.count)) : .null])
    }
  }

  private func allowedScope(store: AtlasStore, db: Database, grant: AtlasAgentGrant) throws -> (
    objects: Set<String>, placements: Set<String>, regions: Set<String>
  ) {
    let objects = Set(
      try store.searchEntities(db, scope: .init(permittedObjects: grant.objects)).map(\.object))
    var placements = Set<String>()
    for r in try Row.fetchAll(
      db,
      sql:
        "SELECT p.id,p.content_id,p.document_id,t.question_node_id,t.answer_node_id FROM placement p LEFT JOIN inquiry_turn t ON t.id=p.turn_id WHERE p.view_id<>'reading'"
    ) {
      let sources: [String] = ["content_id", "document_id", "question_node_id", "answer_node_id"]
        .compactMap { r[$0] as String? }
      if !sources.isEmpty, Set(sources).isSubset(of: objects) { placements.insert(r["id"]) }
    }
    let regions = Set(
      try Row.fetchAll(db, sql: "SELECT id,topic_id FROM region WHERE view_id<>'reading'").compactMap {
        r in objects.contains(r["topic_id"] as String) ? r["id"] as String : nil
      })
    return (objects, placements, regions)
  }

  private func openWidget(_ request: AgentWidgetOpen, store: AtlasStore, grant: AtlasAgentGrant) throws -> AgentValue {
    let canvasID = try request.canvas ?? (request.presentation == .workspace ? store.activeCanvasID() : store.canvasID)
    guard try store.canvasViews().contains(where: { $0.id == canvasID }) else { throw AgentFault.invalid }
    let canvas = store.canvas(canvasID)
    let card = try canvas.canvasDatabase.read { db -> BoardWidgetPlacement? in
      let scope = try allowedScope(store: canvas, db: db, grant: grant)
      guard let query = request.card else {
        guard let id = request.plugin else { throw AgentFault.invalid }
        return try canvas.workbenchBinding(db, pluginID: id, permitted: scope.placements)
      }
      let cards = try request.presentation == .workspace && request.canvas == nil
        ? AtlasStore.workspaceWidgets(db) : AtlasStore.boardWidgets(db)
      let visible = cards.filter { scope.placements.contains($0.entry.id) &&
        (request.plugin == nil || $0.descriptor.pluginID == request.plugin) }
      return BoardWidgetPlacement.matching(query, in: visible)
    }
    guard request.card == nil || card != nil else {
      throw AgentFault("WIDGET_CARD_NOT_FOUND", CoreL10n.Boards.widgetCardNotFound)
    }
    guard let plugin = card?.descriptor.pluginID ?? request.plugin else { throw AgentFault.invalid }
    guard let installed = LocalPluginRegistry.widget(id: plugin, in: pluginDirectory) else {
      throw AgentFault("WIDGET_NOT_INSTALLED", CoreL10n.Boards.widgetNotInstalled(plugin))
    }
    if request.presentation == .workspace && !installed.isSidebarWorkbenchPlugin {
      throw AgentFault("INVALID_REQUEST", CoreL10n.Plugins.sidebarUnsupported)
    }
    guard widgetIsEnabled(plugin) else {
      throw AgentFault("WIDGET_DISABLED", CoreL10n.Boards.widgetDisabled(plugin))
    }
    let mode = request.mode?.rawValue
    let target = canvas.canvas(card?.canvasID ?? canvasID)
    let presentation = request.presentation.rawValue
    DispatchQueue.main.async {
      var info = ["plugin": plugin, "presentation": presentation]
      info["mode"] = mode
      info["card"] = card?.entry.id
      NotificationCenter.default.post(name: .atlasWidgetOpenRequested, object: target, userInfo: info)
    }
    return .object(["card_id": card.map { .string($0.entry.id) } ?? .null, "canvas_id": .string(target.canvasID),
      "plugin_id": .string(plugin), "mode": mode.map(AgentValue.string) ?? .null, "presentation": .string(presentation)])
  }

  func mutate(
    _ req: AgentRequest, _ store: AtlasStore,
    check: (Database, AgentValue, String?) throws -> Void = { _, _, _ in },
    _ operation: (Database) throws -> AgentValue
  ) throws -> AgentValue {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let digest = chatDigest([
      store.workspaceID, req.method,
      String(decoding: try encoder.encode(req.params), as: UTF8.self),
    ])
    // Retries with the same ID cannot duplicate a write after credential rotation.
    let key = "agent." + chatDigest([store.workspaceID, req.requestID])
    let (result, didWrite) = try store.canvasDatabase.write { db -> (AgentValue, Bool) in
      if let receipt = try Row.fetchOne(
        db, sql: "SELECT payload_sha256,result_json FROM command_receipt WHERE request_id=?",
        arguments: [key])
      {
        guard (receipt["payload_sha256"] as String) == digest else {
          throw AgentFault("REQUEST_CONFLICT", CoreL10n.Errors.该requestid已绑定不同载荷)
        }
        let saved = try JSONDecoder().decode(
          AgentValue.self, from: Data((receipt["result_json"] as String).utf8))
        let value = saved.fields?["result"] ?? saved
        try check(db, value, saved.fields?["grant_generation"]?.text)
        return (value, false)
      }
      let value = try operation(db)
      // Public audit generation distinguishes the creating grant without storing a token or token digest.
      let receipt = AgentValue.object([
        "grant_generation": grantID.map(AgentValue.string) ?? .null, "result": value,
      ])
      try db.execute(
        sql: "INSERT INTO command_receipt VALUES (?,?,?,?,?)",
        arguments: [
          key, "agent." + req.method, digest,
          String(decoding: try encoder.encode(receipt), as: UTF8.self), orgStamp(),
        ])
      return (value, true)
    }
    if didWrite && grantID != nil {
      DispatchQueue.main.async {
        NotificationCenter.default.post(
          name: .atlasAgentCommitted, object: store,
          userInfo: ["method": req.method, "focusBoard": result.fields?["focus_board"]?.text as Any, "focusCanvas": result.fields?["focus_canvas"]?.text as Any])
      }
    }
    return result
  }

}

struct DirectAgentBatch: Codable {
  enum Kind: String, Codable { case idea, canvas, mark, cardLink, cardStatus, sketch, boardEdit, placementChange, promotion }
  let kind: Kind
  let target, canvas: String
  var cards: [String]? = nil

  func save(_ db: Database, id: String) throws {
    try db.execute(sql: "INSERT INTO workspace_settings VALUES (?,?,1,?)",
      arguments: ["agent.undo." + id, try writingJSON(self), writingDate()])
  }
  static func load(_ db: Database, id: String) throws -> Self? {
    let json = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: ["agent.undo." + id])
    return try json.map { try JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
  }
}

enum AgentWorkspaceAuthorization {
  static func outputURL(_ path: String, in workspace: URL) throws -> URL {
    let root = workspace.resolvingSymlinksInPath().standardizedFileURL
    let output = URL(fileURLWithPath: path).standardizedFileURL
    let fs = FileManager.default

    // Resolve existing ancestors even when the output file has yet to be created.
    var ancestor = output
    var suffix: [String] = []
    while !fs.fileExists(atPath: ancestor.path) && ancestor.path != "/" {
      guard (try? fs.destinationOfSymbolicLink(atPath: ancestor.path)) == nil else {
        throw AgentFault("OUTPUT_PATH_OUTSIDE_WORKSPACE", CoreL10n.Boards.outputOutsideWorkspace(workspace.path))
      }
      suffix.append(ancestor.lastPathComponent)
      ancestor.deleteLastPathComponent()
    }
    let resolved = suffix.reversed().reduce(ancestor.resolvingSymlinksInPath().standardizedFileURL) {
      $0.appendingPathComponent($1)
    }
    guard resolved.path.hasPrefix(root.path + "/") else {
      throw AgentFault("OUTPUT_PATH_OUTSIDE_WORKSPACE", CoreL10n.Boards.outputOutsideWorkspace(workspace.path))
    }
    return output
  }
}

public extension AgentCanvasSnapshot.Target {
  func bounds(entries: [MapEntry], regions: [CanvasRegion], cards: [String: BoardCard],
              frames: [String: CGRect]) throws -> CGRect {
    switch self {
    case .region(let query):
      let region = regions.first { $0.id == query }
        ?? regions.first { $0.title == query }
        ?? regions.first { $0.title.localizedCaseInsensitiveContains(query) }
      guard let region else { throw AgentFault("SNAPSHOT_REGION_NOT_FOUND", CoreL10n.Boards.snapshotRegionNotFound(query)) }
      return region.frame.insetBy(dx: -28, dy: -28)
    case .card(let query):
      let entry = entries.first { $0.id == query }
        ?? entries.first { entry in
          guard let card = cards[entry.target], entry.board != nil,
            let widget = BoardWidgetDescriptor.extract(from: card.body).descriptor else { return false }
          return widget.params["room"] == query || widget.params["key"] == query
        }
        ?? entries.first { cards[$0.target]?.title == query }
        ?? entries.first { cards[$0.target]?.title.localizedCaseInsensitiveContains(query) == true }
      guard let entry, let frame = frames[entry.id] else {
        throw AgentFault("SNAPSHOT_CARD_NOT_FOUND", CoreL10n.Boards.snapshotCardNotFound(query))
      }
      return frame.insetBy(dx: -24, dy: -24)
    }
  }
}
