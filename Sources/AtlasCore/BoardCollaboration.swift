import Foundation
import GRDB

/// The preview holds the same snapshot that was sent to the model. IDs in a reply
/// can only refer to this canvas and to a writable member of the captured selection.
public struct CollaboratorContext: Codable, Sendable {
  public struct Card: Codable, Sendable {
    public let id, title: String
    public internal(set) var body: String
    public let version: String
    public let group, parent: String?
    public internal(set) var quote: String?
    public let tags: [BoardTag]
    public let editable, supportsTags, inScope: Bool
    let layoutRevision: Int
  }
  public let workspace, canvas, title: String
  public let selected: [String]
  public let group: String?
  public let groups: [String: String]
  struct Connection: Hashable, Codable {
    let from, to, label: String
  }
  var connections: [Connection] = []
  let groupRevisions: [String: Int]
  public internal(set) var cards: [Card]
}

public struct CollaboratorEdit: Codable, Sendable {
  public enum Kind: String, Codable, Sendable { case update, child, sibling, note, question, connect }
  public let op: Kind
  public let target, title, body: String?
  public let from, to, label, explanation: String?
  public let tags: [BoardTag]?

  public init(op: Kind, target: String? = nil, title: String? = nil, body: String? = nil, tags: [BoardTag]? = nil,
              from: String? = nil, to: String? = nil, label: String? = nil, explanation: String? = nil) {
    self.from = from; self.to = to; self.label = label; self.explanation = explanation
    self.op = op; self.target = target; self.title = title; self.body = body; self.tags = tags
  }

  public static func preview(_ output: String, in context: CollaboratorContext) throws -> [Self] {
    struct Envelope: Decodable { let operations: [CollaboratorEdit] }
    let data = Data(output.utf8)
    guard data.count <= 256_000,
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      Set(object.keys) == ["operations"], let rows = object["operations"] as? [[String: Any]],
      rows.allSatisfy({ Set($0.keys).isSubset(of: ["op", "target", "title", "body", "tags", "from", "to", "label", "explanation"]) }),
      let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { throw invalid }
    try validate(envelope.operations, in: context)
    return envelope.operations
  }

  private static var invalid: AtlasStoreError { .invalid(CoreL10n.Collaborator.invalid) }

  static func validate(_ edits: [Self], in context: CollaboratorContext) throws {
    guard (1...32).contains(edits.count) else { throw invalid }
    var updated = Set<String>()
    var connections = Set(context.connections)
    let connectable = Set(context.cards.filter { $0.inScope && !$0.version.isEmpty }.map(\.id))
    for edit in edits {
      if edit.op == .connect {
        guard let from = edit.from, let to = edit.to, from != to,
          connectable.contains(from), connectable.contains(to),
          edit.target == nil, edit.title == nil, edit.body == nil, edit.tags == nil,
          edit.label.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 40 }) ?? true,
          (edit.explanation?.count ?? 0) <= 240,
          connections.insert(.init(from: from, to: to, label: edit.label ?? MapRelation.related_to.label)).inserted
        else { throw invalid }
        continue
      }
      guard edit.from == nil, edit.to == nil, edit.label == nil, edit.explanation == nil else { throw invalid }
      let card = context.cards.first { $0.id == edit.target && $0.inScope }
      let group = edit.target.map { context.groups[$0] != nil } == true
      let whole = context.group == nil && context.selected.isEmpty
      guard card != nil || (group && (whole || context.group == edit.target)) || (edit.target == nil && whole),
        edit.body.map({ $0.utf8.count <= 1_048_576 }) ?? true,
        edit.title.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 240 }) ?? true,
        edit.tags.map({ tags in tags.count <= 12 && Set(tags.map(\.name)).count == tags.count &&
          tags.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 40 } }) ?? true
      else { throw invalid }
      switch edit.op {
      case .connect: break // Validated above.
      case .update:
        guard let card, card.editable, (edit.tags == nil || card.supportsTags), updated.insert(card.id).inserted,
          edit.title.map({ $0 != card.title }) == true || edit.body.map({ $0 != card.body }) == true ||
          edit.tags.map({ $0 != card.tags }) == true else { throw invalid }
      case .question:
        guard card != nil || group, edit.title == nil, edit.tags == nil else { throw invalid }
        _ = try AtlasStore.reviewText(edit.body ?? "")
      case .note:
        guard edit.body?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { throw invalid }
      case .child, .sibling:
        guard edit.title != nil else { throw invalid }
      }
    }
  }
}

extension AtlasStore {
  public func collaboratorContext(cards selected: Set<String>, group: String?,
                                  displayedRuns: [String: String] = [:]) throws -> CollaboratorContext {
    try canvasDatabase.read { db in
      try collaboratorContext(db, entries: Self.mapEntries(db), selected: selected, group: group,
                              displayedRuns: displayedRuns)
    }
  }

  static func collaboratorGraph(_ db: Database, entries: [MapEntry]) throws
    -> (parents: [String: String], connections: [CollaboratorContext.Connection]) {
    var parents = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in entry.board?.parent.map { (entry.id, $0) } })
    let map = try assembleMap(db, entries: entries)
    let defaults = Dictionary(entries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
    var connections = [CollaboratorContext.Connection]()
    for edge in (map.edges + map.citationEdges).sorted(by: { $0.id < $1.id }) {
      guard let (from, to) = edge.entrances(defaults: defaults) else { continue }
      if edge.history { parents[to.id] = from.id }
      connections.append(.init(from: from.id, to: to.id, label: edge.label))
    }
    return (parents, connections)
  }

  func collaboratorContext(_ db: Database, entries: [MapEntry], selected: Set<String>, group: String?,
                           displayedRuns: [String: String]) throws -> CollaboratorContext {
    let regions = try Self.organizationRegions(db)
    guard selected.isSubset(of: Set(entries.map(\.id))), group == nil || regions.contains(where: { $0.id == group })
    else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale) }
    let whole = selected.isEmpty && group == nil
    let graph = try Self.collaboratorGraph(db, entries: entries)
    let parentByID = graph.parents
    let parents = Set(selected.compactMap { parentByID[$0] })
    let relevant = entries.filter { entry in
      whole || selected.contains(entry.id) || (group != nil && entry.regionID == group) ||
        parents.contains(entry.id) || parentByID[entry.id].map(selected.contains) == true
    }
    let cards = try relevant.compactMap { entry -> CollaboratorContext.Card? in
      try Task.checkCancellation()
      guard let item = try organizationObject(db, entry.id, displayedRunID: displayedRuns[entry.id]) else { return nil }
      let meta = entry.board
      let full = selected.contains(entry.id)
      let body: String
      if full {
        let sql = item.kind == "document" ? "SELECT markdown_text FROM document_version WHERE id=?" :
          "SELECT body_markdown FROM content_version WHERE id=?"
        body = try String.fetchOne(db, sql: sql, arguments: [item.version]) ?? item.body
      } else { body = item.body }
      let publishedNote = try item.mayRewrite && !item.version.isEmpty &&
        (Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM draft WHERE content_id=?)", arguments: [entry.target]) == false)
      var quote = meta?.anchor?.quote
      if full && quote == nil {
        quote = try Self.collaboratorQuote(db, target: entry.target, version: item.version)
      }
      return .init(id: entry.id, title: item.title, body: full ? body : String(body.prefix(360)),
        version: item.version, group: entry.regionID, parent: parentByID[entry.id], quote: quote,
        tags: meta?.tags ?? [], editable: meta != nil || publishedNote, supportsTags: meta != nil, inScope: whole || selected.contains(entry.id) || (group != nil && group == entry.regionID),
        layoutRevision: item.layoutRevision)
    }
    let visibleRegions = regions.filter { region in
      whole || region.id == group || cards.contains { $0.group == region.id }
    }
    let relevantIDs = Set(cards.map(\.id))
    return try .init(workspace: workspaceID, canvas: canvasID,
      title: String.fetchOne(db, sql: "SELECT title FROM canvas_view WHERE id=?", arguments: [canvasID]) ?? "",
      selected: selected.sorted(), group: group, groups: Dictionary(uniqueKeysWithValues: visibleRegions.map { ($0.id, $0.title) }),
      connections: graph.connections.filter { selected.isEmpty && group == nil ||
        relevantIDs.contains($0.from) && relevantIDs.contains($0.to) },
      groupRevisions: Dictionary(uniqueKeysWithValues: visibleRegions.map { ($0.id, $0.revision) }), cards: cards)
  }

  static func collaboratorQuote(_ db: Database, target: String, version: String) throws -> String? {
    let quotes = try String.fetchAll(db, sql: """
      SELECT s.quote_snapshot FROM reference_snapshot s JOIN (
        SELECT reference_id FROM inquiry_reference WHERE turn_id=? UNION
        SELECT reference_id FROM node_origin WHERE content_version_id=?
      ) src ON src.reference_id=s.id WHERE length(s.quote_snapshot)>0 ORDER BY s.id
      """, arguments: [target, version])
    return quotes.isEmpty ? nil : quotes.joined(separator: "\n\n")
  }

  private func collaboratorReference(_ db: Database, _ card: OrganizationObject) throws -> String {
    if card.kind == "document", card.pdfPageIndex == nil {
      return try MapRelationMaterial.freezeWholeDocument(db, version: card.version, title: card.title)
    }
    return try reference(db, card)
  }

  /// Apply in order inside one SQLite transaction. Later insertions see the real
  /// measured sizes and positions of earlier operations, including collision repairs.
  public func applyCollaboratorEdits(_ edits: [CollaboratorEdit], in context: CollaboratorContext) throws -> [String] {
    try CollaboratorEdit.validate(edits, in: context)
    guard context.workspace == workspaceID, context.canvas == canvasID else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale) }
    return try canvasDatabase.write { db in
      let batch = writingID()
      let groups = try Self.boardRegions(db)
      let endpoints = Set(edits.flatMap { [$0.from, $0.to].compactMap { $0 } })
      var materials = [String: OrganizationObject]()
      if !endpoints.isEmpty {
        var current = context
        current.connections = try Self.collaboratorGraph(db, entries: Self.mapEntries(db)).connections
        try CollaboratorEdit.validate(edits, in: current)
      }
      for id in endpoints.union(edits.compactMap(\.target)) {
        if let card = context.cards.first(where: { $0.id == id }) {
          guard let live = try organizationObject(db, id), live.version == card.version,
            live.layoutRevision == card.layoutRevision else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale) }
          if endpoints.contains(id) { materials[id] = live }
        } else {
          let revision = try Int.fetchOne(db, sql: "SELECT revision FROM region WHERE view_id=atlas_canvas_id() AND id=?", arguments: [id])
          guard let revision, revision == context.groupRevisions[id] else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale) }
        }
      }
      var changed = [String]()
      for edit in edits {
        let entries = try Self.mapEntries(db)
        let anchor = entries.first { $0.id == edit.target }
        var operations: [RegionEdit]
        let focus: String
        switch edit.op {
        case .connect:
          guard let from = edit.from.flatMap({ materials[$0] }), let to = edit.to.flatMap({ materials[$0] }) else {
            throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale)
          }
          let (id, relation) = try Self.newCanvasRelation(db,
            fromReference: collaboratorReference(db, from), toReference: collaboratorReference(db, to),
            kind: .related_to, directed: true, reason: edit.explanation ?? "", actor: "ai",
            entrances: (from.id, to.id))
          operations = [relation]
          if let label = edit.label {
            operations += try BoardSpatialLayout.setting(db, key: "edge.label." + id, value: pupuJSON(label))
          }
          focus = to.id
        case .update:
          guard let anchor, let old = try Row.fetchOne(db, sql: """
            SELECT n.title,v.body_markdown FROM content_node n JOIN content_version v ON v.id=n.current_version_id WHERE n.id=?
            """, arguments: [anchor.target]) else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale) }
          let title: String = edit.title ?? old["title"], body: String = edit.body ?? old["body_markdown"]
          if anchor.board != nil {
            (operations, _) = try Self.boardCardEdits(db, entry: anchor, title: title, body: body, tags: edit.tags, actor: "ai")
          } else {
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM draft WHERE content_id=?)", arguments: [anchor.target]) == false
            else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale) }
            operations = [try Self.boardContentEdit(db, id: anchor.target, title: title, body: body, actor: "ai")]
          }
          focus = anchor.id
        case .question:
          guard let id = edit.target, let target = try Self.boardReviewTarget(db, id), target.canvasID == canvasID
          else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale) }
          let mark = BoardReviewMark(id: writingID(), targetID: id, targetTitle: target.title, regionTitle: target.regionTitle,
            kind: .question, note: try Self.reviewText(edit.body ?? ""), resolution: nil, resolved: false,
            createdAt: Self.reviewStamp(), resolvedAt: nil)
          let key = BoardReviewMark.prefix + mark.id
          operations = [try .init(.workspace_settings, key, nil,
            ["key": key, "value_json": writingJSON(mark), "updated_at": writingDate()])]
          focus = id
        case .child, .sibling, .note:
          let role: BoardNode.Role = edit.op == .note ? .note : .outline
          let title = edit.title ?? CoreL10n.Status.便签, body = edit.body ?? ""
          var meta = BoardPlacement(presentation: role.presentation)
          meta.role = role; meta.tags = edit.tags ?? []; meta.pinnedByUser = true
          let group = anchor?.regionID ?? edit.target.flatMap { groups[$0] == nil ? nil : $0 }
          let module = anchor?.board ?? entries.first { group != nil && $0.regionID == group && $0.board?.role == .module }?.board
          meta.boardID = module?.boardID; meta.moduleKey = module?.moduleKey
          if edit.op == .child { meta.parent = anchor?.id }
          if edit.op == .sibling, let anchor {
            meta.parent = context.cards.first { $0.id == anchor.id }?.parent
          }
          let size = BoardReadingText(title: title, body: body).size(for: role, tags: meta.tags)
          let obstacles = entries.filter { $0.regionID == group }.map { CanvasFootprint.reserved($0) }
          let frame: CGRect
          if let anchor {
            frame = BoardLayoutEngine.insert(size: size, near: CanvasFootprint.reserved(anchor), after: [],
              avoiding: obstacles, asChild: edit.op != .sibling)
          } else {
            let origin = group.flatMap { groups[$0] }.map { CGPoint(x: $0.minX + BoardLayoutEngine.padding, y: $0.minY + BoardLayoutEngine.header) } ?? CGPoint(x: 80, y: 80)
            frame = CanvasFootprint.belowObstacles(CGRect(origin: origin, size: size), obstacles: obstacles)
          }
          let target = writingID()
          try Self.newBoardContent(db, id: target)
          let entry = MapEntry(id: writingID(), kind: "content", target: target, topic: group, x: frame.minX,
            y: frame.minY, readingWidth: size.width, readingHeight: size.height, expanded: false, board: meta)
          operations = try [Self.boardContentEdit(db, id: target, title: title, body: body, actor: "ai"), Self.addBoardPlacement(entry)]
          focus = entry.id
        }
        if changed.isEmpty { try saveRegionBatch(db, operations, title: CoreL10n.Collaborator.batch, id: batch, actor: "ai") }
        else { try appendCanvasOperations(db, operations, to: batch) }
        if edit.op != .question && edit.op != .connect {
          let layout = try Self.canvasNudge(db, cards: [focus])
          try appendCanvasOperations(db, layout, to: batch)
        }
        changed.append(focus)
      }
      return changed
    }
  }
}
