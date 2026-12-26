import AtlasIPC
import Foundation
import GRDB
import PDFKit

public struct BoardCard: Equatable, Sendable {
  public let title, body: String
  public let ocr: String?
}

public struct BoardSummary: Codable, Equatable, Identifiable, Sendable {
  public let id, title: String
  public var canvas_id: String? = nil
  public var canvas_title: String? = nil
  public let sourceIDs: [String]
  public let entries: [Item]
  public var regions: [BoardGroupGeometry] = []
  public var layout_warnings: AgentValue = .list([])

  public struct Item: Codable, Equatable, Sendable {
    public let id, title: String
    public let parent, key, source, version: String?
    public let role: BoardNode.Role?
    public let protected: Bool
  }
}

public struct BoardSyncPlan: Identifiable, Equatable, Sendable {
  public enum Kind: String, Sendable { case added, updated, removed }
  public struct Change: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: Kind
    public let placement: String?
    public let before, after: BoardNode?
    public let oldRelation, newRelation: BoardRelation?
    public let protected: Bool
    var tagsOnly = false
    public var title: String { after?.title ?? before?.title ?? newRelation?.explanation ?? oldRelation?.explanation ?? "" }
    public var selectedByDefault: Bool { !protected && kind != .removed }
  }

  public let id, boardID: String
  public let source: BoardSource
  public let structure: BoardStructure
  public let changes: [Change]
  public let synchronizing: Bool
  public var canvasID: String? { destination?.id }
  var destination: BoardDestination?
  let snapshot: [String: String]
  public var layoutOnly: Bool { synchronizing && relayout != nil && changes.allSatisfy(\.protected) }
  var pruneProtected = false
  var relayout: BoardRelayout?
  let preservesManualLayout, replacesRelations: Bool
}

private struct ExistingBoardNode {
  let entry: MapEntry
  let node: BoardNode
  let head: String
  let edited, hasDraft: Bool
}

extension AtlasStore {
  // Part of the stored document representation; also read by boardImageOCR in SQL.
  private static let storedOCRSeparator = "\n\n识别文字（OCR）\n"

  static func mergedBoardState(_ raw: String, _ state: BoardPlacement) throws -> String {
    var value = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] ?? [:]
    let keys = ["synthesisMeta", "presentation", "tags", "board_parent", "source_key", "source_doc_id", "source_version_id",
      "source_heading", "anchor", "image_asset", "pinned_by_user", "layout_pin_only", "board_id", "role", "board_module", "aspect", "media"]
    for key in keys { value[key] = nil }
    let board = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any] ?? [:]
    value.merge(board) { _, replacement in replacement }
    return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
  }

  static func writeBoardState(_ db: Database, entry: String, state: BoardPlacement) throws {
    let raw = try String.fetchOne(db, sql: "SELECT reader_state_json FROM placement WHERE id=?", arguments: [entry]) ?? "{}"
    try db.execute(sql: "UPDATE placement SET reader_state_json=? WHERE id=?", arguments: [try mergedBoardState(raw, state), entry])
  }

  public func boardSource(id: String, version: String? = nil) throws -> BoardSource {
    let row = try canvasDatabase.read { db in
      try Row.fetchOne(db, sql: """
        SELECT d.kind,coalesce(json_extract(v.source_metadata_json,'$.original_filename'),d.title) AS title,v.id,v.markdown_text FROM document d JOIN document_version v
          ON v.document_id=d.id AND v.id=coalesce(?,d.current_version_id)
        WHERE d.id=? AND d.deleted_at IS NULL
        """, arguments: [version, id])
    }
    if let row {
      let title: String = row["title"], version: String = row["id"]
      if row["kind"] as String == "pdf" {
        let file = try pdfInfo(versionID: version)
        let pdf = try readablePDF(file)
        var lines: [String] = [], pages: [Int: Int] = [:]
        for i in 0..<pdf.pageCount {
          let page = pdf.page(at: i)?.string ?? ""
          let text = page.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !text.isEmpty else { continue }
          pages[lines.count] = i
          lines.append("## " + (pdf.page(at: i)?.label.map { CoreL10n.Status.第页("\($0)") } ?? CoreL10n.Status.第页("\(i + 1)")))
          for line in text.components(separatedBy: .newlines) {
            pages[lines.count] = i
            lines.append(line)
          }
          lines.append("")
        }
        guard !lines.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Errors.这份PDF没有可提取的文字) }
        return .init(id: id, version: version, title: title, body: lines.joined(separator: "\n"), pages: pages)
      }
      let body: String = row["markdown_text"] ?? ""
      return .init(id: id, version: version, title: title, body: body, images: try writingImageLinks(version: version))
    }
    return try canvasDatabase.read { db in
      guard let row = try Row.fetchOne(db, sql: """
        SELECT n.title,v.id,v.plain_text,v.body_markdown,json_extract(ocr.value_json,'$') AS ocr FROM content_node n JOIN content_version v
          ON v.node_id=n.id AND v.id=coalesce(?,n.current_version_id)
        \(Self.boardOCRJoin)
        WHERE n.id=? AND n.deleted_at IS NULL AND EXISTS (
          SELECT 1 FROM placement p WHERE p.content_id=n.id AND json_extract(p.reader_state_json,'$.presentation')='image_card')
        """, arguments: [version, id]), let text: String = row["ocr"] ?? Self.ocr(from: row), !text.isEmpty else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.这份资料还没有可用的文字版本)
      }
      return BoardSource(id: id, version: row["id"], title: row["title"], body: text, isOCR: true)
    }
  }

  public func boardDocumentName(version: String) throws -> String? {
    try canvasDatabase.read { db in
      try String.fetchOne(db, sql: "SELECT json_extract(source_metadata_json,'$.original_filename') FROM document_version WHERE id=?",
        arguments: [version])
    }
  }

  public func boardSourceOrdinal(_ source: BoardSource) throws -> Int? {
    try boardSourceOrdinal(version: source.version, isOCR: source.isOCR)
  }

  public func boardSourceOrdinal(version: String, isOCR: Bool = false) throws -> Int? {
    try canvasDatabase.read { db in
      let table = isOCR ? "content_version" : "document_version"
      return try Int.fetchOne(db, sql: "SELECT ordinal FROM \(table) WHERE id=?", arguments: [version])
    }
  }

  private static func ocr(from row: Row) -> String? {
    let body: String = row["body_markdown"], plain: String = row["plain_text"]
    let marker = body + Self.storedOCRSeparator
    return plain.hasPrefix(marker) ? String(plain.dropFirst(marker.count)) : nil
  }

  public func boardCards() throws -> [String: BoardCard] {
    try canvasDatabase.read { try Self.boardCards($0) }
  }

  /// Resolve the live text and OCR for this placement in the active canvas only.
  package func boardCard(placementID: String) throws -> BoardCard? {
    try canvasDatabase.read { db in
      guard let target = try Self.placementState(db, placementID)["content_id"] as? String else { return nil }
      return try Self.boardCards(db, target: target)[target]
    }
  }

  public func boardCard(target: String) throws -> BoardCard? {
    try canvasDatabase.read { try Self.boardCards($0, target: target)[target] }
  }

  static func boardCards(_ db: Database, target: String? = nil) throws -> [String: BoardCard] {
    let rows = try Row.fetchAll(db, sql: """
      SELECT DISTINCT n.id,n.title,v.body_markdown,v.plain_text,json_extract(ocr.value_json,'$') AS ocr FROM placement p
      JOIN content_node n ON n.id=p.content_id JOIN content_version v ON v.id=n.current_version_id
      \(Self.boardOCRJoin)
      WHERE p.view_id=atlas_canvas_id() AND json_type(p.reader_state_json,'$.presentation')='text' AND n.deleted_at IS NULL
      AND (:target IS NULL OR p.content_id=:target)
      """, arguments: ["target": target])
    return Dictionary(uniqueKeysWithValues: rows.map {
      ($0["id"], BoardCard(title: $0["title"], body: $0["body_markdown"], ocr: $0["ocr"] ?? Self.ocr(from: $0)))
    })
  }

  public func boardSummaries() throws -> [BoardSummary] {
    try canvasDatabase.read { db in try Self.boardSummaries(db) }
  }

  public func allBoardSummaries() throws -> [BoardSummary] {
    try database.read(Self.allBoardSummaries)
  }

  static func allBoardSummaries(_ db: Database) throws -> [BoardSummary] {
    try canvasViews(db).flatMap { canvas in
      try CanvasScope.$id.withValue(canvas.id) { try boardSummaries(db) }
    }
  }

  static func boardSummaries(_ db: Database) throws -> [BoardSummary] {
    let rows = try Row.fetchAll(db, sql: """
      SELECT p.id,p.reader_state_json,n.title FROM placement p JOIN content_node n ON n.id=p.content_id
      WHERE p.view_id=atlas_canvas_id() AND json_type(p.reader_state_json,'$.board_id')='text' AND n.deleted_at IS NULL
      ORDER BY p.rowid
      """)
    let pairs: [(String, BoardSummary.Item)] = rows.compactMap { row in
      let raw: String = row["reader_state_json"]
      guard let meta = try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8)), let id = meta.boardID else { return nil }
      return (id, .init(id: row["id"], title: row["title"], parent: meta.parent, key: meta.sourceKey,
                       source: meta.documentID, version: meta.versionID, role: meta.role, protected: meta.pinnedByUser))
    }
    return try Dictionary(grouping: pairs, by: \.0).map { id, group in
      let entries = group.map(\.1)
      let modules = entries.filter { $0.role == .module }.map(\.title)
      let name = try String.fetchOne(db, sql: "SELECT json_extract(value_json,'$') FROM workspace_settings WHERE key=?",
        arguments: ["board.title." + id])
      let geometry = try BoardSpatialLayout.groups(db, board: id)
      let outOfBounds = try BoardSpatialLayout.outOfBoundsCards(db, board: id, groups: geometry)
      return BoardSummary(id: id, title: name ?? modules.joined(separator: " · "), canvas_id: CanvasScope.id, canvas_title: try String.fetchOne(db, sql: "SELECT title FROM canvas_view WHERE id=atlas_canvas_id()"), sourceIDs: Set(entries.compactMap(\.source)).sorted(), entries: entries, regions: geometry, layout_warnings: BoardSpatialLayout.warnings(geometry, outOfBounds: outOfBounds))
    }.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
  }

  private static func boardNodes(_ db: Database, board: String, entries: [MapEntry], preservesManualLayout: Bool = false) throws -> [ExistingBoardNode] {
    let members = entries.filter { $0.board?.boardID == board && $0.board?.sourceKey != nil }
    let reverse = Dictionary(uniqueKeysWithValues: members.compactMap { e in e.board?.sourceKey.map { (e.id, $0) } })
    let rows = try Row.fetchAll(db, sql: """
      SELECT p.id AS placement_id,n.title,n.current_version_id,v.body_markdown,d.id AS draft_id
      FROM placement p JOIN content_node n ON n.id=p.content_id JOIN content_version v ON v.id=n.current_version_id
      LEFT JOIN draft d ON d.content_id=n.id
      WHERE p.view_id=atlas_canvas_id() AND json_extract(p.reader_state_json,'$.board_id')=? AND n.deleted_at IS NULL
      """, arguments: [board])
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0["placement_id"] as String, $0) })
    return members.compactMap { entry in
      guard let meta = entry.board, let key = meta.sourceKey, let role = meta.role,
        let anchor = meta.anchor, let row = byID[entry.id] else { return nil }
      return ExistingBoardNode(entry: entry,
        node: BoardNode(key: key, parent: meta.parent.flatMap { reverse[$0] }, role: role,
          title: row["title"], body: row["body_markdown"], tags: meta.tags, anchor: anchor, imageReference: nil),
        head: row["current_version_id"], edited: (row["draft_id"] as String?) != nil || (meta.pinnedByUser && !(preservesManualLayout && meta.layoutPinOnly == true)),
        hasDraft: (row["draft_id"] as String?) != nil)
    }
  }

  private struct SavedBoardRelation: Codable {
    let id: String
    let relation: BoardRelation
    let versionID: String?
    var protected = false
  }

  private static func boardRelations(_ db: Database, board: String) throws -> [SavedBoardRelation] {
    try Row.fetchAll(db, sql: """
      SELECT s.value_json,r.current_version_id FROM workspace_settings s JOIN semantic_relation r ON r.id=json_extract(s.value_json,'$.id')
      WHERE s.key LIKE ? AND r.deleted_at IS NULL ORDER BY s.key
      """, arguments: ["board.relation." + board + ".%"]).map { row in
      let raw: String = row["value_json"]
      var saved = try JSONDecoder().decode(SavedBoardRelation.self, from: Data(raw.utf8))
      saved.protected = saved.versionID != nil && saved.versionID != row["current_version_id"] as String?
      return saved
    }
  }

  public func planBoard(source: BoardSource, updating boardID: String? = nil, structure proposed: BoardStructure? = nil) throws -> BoardSyncPlan {
    let structure = try (proposed ?? BoardDocumentParser.parse(source)).validated(against: source)
    let id = boardID ?? writingID()
    return try canvasDatabase.read { db in
      let destination = try BoardDestination.existing(db, board: boardID, fallback: canvasID)
      return try destination.plan { try Self.planBoard(db, source: source, boardID: id, syncing: boardID != nil, structure: structure, id: writingID()) }
    }
  }

  public struct TemplateBoard: Sendable {
    public let boardID, canvasID, batchID: String
  }

  public func createBoard(from template: BoardTemplateCatalog.Template, title rawTitle: String,
                          inCurrentCanvas: Bool, language: String? = nil) throws -> TemplateBoard {
    let title = try Self.canvasTitle(rawTitle)
    let markdown = template.markdown(language: language)
    let input = BoardSource(id: "", version: "", title: title, body: markdown, images: [:])
    let structure = try BoardDocumentParser.parse(input)
    let board = writingID(), batch = writingID()
    let target = inCurrentCanvas ? canvasID : writingID()
    return try canvasDatabase.write { db in
      let canvasEdit: RegionEdit
      if inCurrentCanvas {
        guard let view = try Self.canvasViews(db).first(where: { $0.id == target }),
          view.cardCount == 0, view.regionCount == 0 else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.当前画板已改变)
        }
        canvasEdit = try .patch(db, .canvas_view, target, ["title": title])
      } else {
        canvasEdit = .init(.canvas_view, target, nil, ["id": target, "title": title])
      }
      let titleEdits = try BoardSpatialLayout.setting(db, key: "board.title." + board, value: try writingJSON(title))

      return try CanvasScope.$id.withValue(target) {
        let source = try Self.createAgentBoardSource(markdown, title: title, db: db, actor: "user")
        let destination = BoardDestination(id: target, title: title, action: .use)
        let plan = try destination.plan {
          try Self.planBoard(db, source: source, boardID: board, syncing: false, structure: structure,
            id: batch, preservesManualLayout: true, relayout: .auto)
        }
        try BoardAgentBatch(board: board, source: source.id, destination: destination, originObjects: []).save(db, id: batch)
        _ = try applyBoardInsideTransaction(db, plan, selected: Set(plan.changes.map(\.id)),
          at: BoardSpatialLayout.origin, leadingEdits: [canvasEdit] + titleEdits)
        return .init(boardID: board, canvasID: target, batchID: batch)
      }
    }
  }

  static func planBoard(_ db: Database, source: BoardSource, boardID: String, syncing: Bool,
                        structure: BoardStructure, id: String, preservesManualLayout: Bool = false,
                        replacesRelations: Bool = false, relayout: BoardRelayout? = nil, pruneProtected: Bool = false) throws -> BoardSyncPlan {
    let entries = try mapEntries(db)
    let existing = try boardNodes(db, board: boardID, entries: entries, preservesManualLayout: preservesManualLayout)
    guard syncing == !existing.isEmpty else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.当前画板已改变)
    }
    var byKey: [String: ExistingBoardNode] = [:]
    for item in existing { byKey[item.node.key] = item }
    let incoming = Dictionary(uniqueKeysWithValues: structure.nodes.map { ($0.key, $0) })
    let ids = Set(incoming.keys)
    let parents = Set(entries.compactMap { entry in entry.board?.sourceKey == nil ? entry.board?.parent : nil })
    var changes: [BoardSyncPlan.Change] = []
    var stamp: [String: String] = [:]
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    for item in existing {
      stamp[item.entry.id] = item.head + ":" + String(decoding: try encoder.encode(item.entry), as: UTF8.self) + (item.edited ? ":protected" : "")
    }
    for node in structure.nodes {
      let old = byKey[node.key]
      let different = old.map { item in
        item.node.title != node.title || item.node.body != node.body || item.node.tags != node.tags ||
        item.node.parent != node.parent || item.node.role != node.role ||
        node.imageReference.flatMap { source.images[$0] } != item.entry.board?.imageAsset
      } ?? true
      if let old, old.edited {
        var retained = old.node
        retained.tags = BoardTag.normalized(old.node.tags + node.tags)
        if retained.tags != old.node.tags {
          changes.append(.init(id: node.key, kind: .updated, placement: old.entry.id,
            before: old.node, after: retained, oldRelation: nil, newRelation: nil, protected: false, tagsOnly: true))
          continue
        }
      }
      if different {
        changes.append(.init(id: node.key, kind: old == nil ? .added : .updated, placement: old?.entry.id,
          before: old?.node, after: node, oldRelation: nil, newRelation: nil, protected: old?.edited ?? false))
      }
    }
    let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.entry.id, $0) })
    let reviewTargets = Set(try boardReviewMarks(db).filter { !$0.resolved }.map(\.targetID))
    var protectedAncestors = parents.union(reviewTargets)
    for item in existing {
      let emptyHeading = item.node.role == .outline && item.node.anchor.quote.hasPrefix("#") && item.node.body.isEmpty && !item.hasDraft
      let keepEdited = !pruneProtected && !emptyHeading && (item.edited || item.entry.board?.pinnedByUser == true)
      let markedRegion = item.node.role == .module && item.entry.regionID.map(reviewTargets.contains) == true
      if keepEdited || markedRegion || ids.contains(item.node.key) { protectedAncestors.insert(item.entry.id) }
    }
    for start in Array(protectedAncestors) {
      var current = start
      while let item = byID[current], let parent = item.entry.board?.parent {
        // A source node moving to a new branch no longer needs its former ancestors.
        if !item.edited, let next = incoming[item.node.key], next.parent != item.node.parent { break }
        guard protectedAncestors.insert(parent).inserted else { break }
        current = parent
      }
    }
    // Include hidden and hand-added placements: removing their container would
    // violate its foreign key even though these placements are absent from the plan.
    let occupiedRegions = Set(try String.fetchAll(db, sql: """
      SELECT parent_region_id FROM placement WHERE view_id=atlas_canvas_id() AND parent_region_id IS NOT NULL
        AND id NOT IN (SELECT value FROM json_each(?))
      UNION SELECT parent_region_id FROM region WHERE view_id=atlas_canvas_id() AND parent_region_id IS NOT NULL
      """, arguments: [try writingJSON(existing.map { $0.entry.id })]))
    for old in existing.reversed() where !ids.contains(old.node.key) {
      let region = old.node.role == .module ? old.entry.regionID : nil
      changes.append(.init(id: old.node.key, kind: .removed, placement: old.entry.id, before: old.node,
        after: nil, oldRelation: nil, newRelation: nil,
        protected: protectedAncestors.contains(old.entry.id) || region.map(occupiedRegions.contains) == true))
    }
    let relations = try boardRelations(db, board: boardID)
    var relationByKey: [String: SavedBoardRelation] = [:]
    for saved in relations {
      relationByKey[saved.relation.key] = saved
      stamp[saved.id] = String(decoding: try encoder.encode(saved), as: UTF8.self)
    }
    for relation in structure.relations {
      let old = relationByKey.removeValue(forKey: relation.key)
      if old?.relation != relation {
        changes.append(.init(id: relation.key, kind: old == nil ? .added : .updated, placement: nil,
          before: nil, after: nil, oldRelation: old?.relation, newRelation: relation,
          protected: old?.protected == true || byKey[relation.from]?.edited == true || byKey[relation.to]?.edited == true))
      }
    }
    // The offline parser does not infer semantic relationships. Existing links stay available.
    if replacesRelations || !structure.relations.isEmpty {
      for old in relationByKey.values.sorted(by: { $0.relation.key < $1.relation.key }) {
        changes.append(.init(id: old.relation.key, kind: .removed, placement: nil, before: nil, after: nil,
          oldRelation: old.relation, newRelation: nil, protected: old.protected))
      }
    }
    return .init(id: id, boardID: boardID, source: source, structure: structure, changes: changes, synchronizing: syncing, snapshot: stamp, pruneProtected: pruneProtected, relayout: relayout, preservesManualLayout: preservesManualLayout, replacesRelations: replacesRelations)
  }

  @discardableResult public func applyBoard(_ plan: BoardSyncPlan, selected: Set<String>, at origin: CGPoint, accepting proposalID: String? = nil, newCanvasID: String? = nil) throws -> String? {
    guard !selected.isEmpty || plan.relayout != nil else { return nil }
    let source = try boardSource(id: plan.source.id, version: plan.source.version)
    guard source == plan.source else { throw AtlasStoreError.invalid(CoreL10n.Errors.原文已改变) }
    let imageSizes = try Dictionary(uniqueKeysWithValues: Set(source.images.values).map { hash in
      (hash, try readBoardImage(hash: hash, documentVersion: source.version).aspect)
    })
    return try canvasDatabase.write { db in
      let destination = newCanvasID.map { BoardDestination(id: $0, title: source.title, action: .create) } ?? plan.destination
      if let destination { try destination.prepare(db) }
      return try CanvasScope.$id.withValue(destination?.id ?? canvasID) {
        try applyBoardInsideTransaction(db, plan, selected: selected, at: origin, imageSizes: imageSizes, accepting: proposalID)
      }
    }
  }

  func applyBoardInsideTransaction(_ db: Database, _ plan: BoardSyncPlan, selected: Set<String>, at origin: CGPoint,
                                   imageSizes: [String: Double] = [:], accepting proposalID: String? = nil,
                                   actor: String = "user", leadingEdits: [RegionEdit] = []) throws -> String? {
    let source = plan.source
    let fresh = try Self.planBoard(db, source: source, boardID: plan.boardID, syncing: plan.synchronizing,
                                   structure: plan.structure, id: plan.id, preservesManualLayout: plan.preservesManualLayout,
                                   replacesRelations: plan.replacesRelations, pruneProtected: plan.pruneProtected)
    guard fresh.snapshot == plan.snapshot, fresh.changes == plan.changes,
      selected.isSubset(of: Set(fresh.changes.filter { !$0.protected }.map(\.id))) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.预览后画板已改变)
    }
    let entries = try Self.mapEntries(db)
    let regions = try Self.boardRegions(db)
    let existing = try Self.boardNodes(db, board: plan.boardID, entries: entries, preservesManualLayout: plan.preservesManualLayout)
    var byKey = Dictionary(uniqueKeysWithValues: existing.map { ($0.node.key, $0.entry) })
    let already = Set(byKey.keys)
    let pending = fresh.changes.filter { selected.contains($0.id) }
    let removed = Set(pending.filter { $0.kind == .removed }.compactMap { $0.before?.key })
    let changeByKey = Dictionary(uniqueKeysWithValues: pending.compactMap { change in
      change.after.map { ($0.key, change) }
    })
    for node in existing where !removed.contains(node.node.key) && (changeByKey[node.node.key]?.after ?? node.node).parent.map(removed.contains) == true {
      throw AtlasStoreError.invalid(CoreL10n.Errors.请先保留仍有子条目的父条目)
    }
    let additions = pending.filter { $0.kind == .added }.compactMap(\.after)
    let attaching = pending.compactMap(\.after)
    let available = already.subtracting(removed).union(additions.map(\.key))
    guard attaching.allSatisfy({ $0.parent.map(available.contains) ?? true }),
      pending.compactMap(\.newRelation).allSatisfy({ available.contains($0.from) && available.contains($0.to) }) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.请同时选择这些条目依赖的父条目或连线两端的卡片)
    }
    let locked = Set(entries.filter { entry in
      if plan.preservesManualLayout && entry.board?.boardID != plan.boardID { return true }
      return plan.relayout != .all && (plan.synchronizing || plan.preservesManualLayout) && entry.board?.pinnedByUser == true
    }.map(\.id))
    let lockedRegions = Set(entries.filter { locked.contains($0.id) }.compactMap(\.regionID))
    let newRoots = Set(additions.filter { $0.parent == nil }.map(\.key))
    let topology = CanvasForest(items: plan.structure.nodes.map {
      .init(id: $0.key, parent: $0.parent, size: $0.preferredSize)
    })
    let nodesByKey = Dictionary(uniqueKeysWithValues: plan.structure.nodes.map { ($0.key, $0) })
    var modules = [String: String]()
    for node in plan.structure.nodes {
      var root = node, visited: Set<String> = [node.key]
      while let parent = root.parent, visited.insert(parent).inserted, let next = nodesByKey[parent] { root = next }
      modules[node.key] = root.key
    }
    // A placement must exist before its children can resolve their IDs and region.
    let topologicalKeys = topology.preorder
    func aspect(_ node: BoardNode) -> Double? { node.imageReference.flatMap { source.images[$0] }.flatMap { imageSizes[$0] } }
    func size(_ node: BoardNode) -> CGSize {
      guard let a = aspect(node) else { return node.preferredSize }
      let width = min(320, max(140, a * 192))
      let footer: CGFloat = BoardWidgetDescriptor.extract(from: node.body).descriptor == nil ? 0 : 30
      return CGSize(width: width, height: width / a + 32 + footer)
    }
    let obstacles = entries.map { CanvasFootprint.reserved($0) } + Array(regions.values)
    let newRegions = additions.filter { modules[$0.key].map(newRoots.contains) == true }
    let layout = BoardLayoutEngine.arrange(.init(nodes: newRegions, relations: []), at: origin, avoiding: obstacles,
      sizes: Dictionary(uniqueKeysWithValues: newRegions.map { ($0.key, size($0)) }))
    var bounds = regions, occupied = entries
    var syncFrames: [String: CGRect] = [:]
    // Reflow only fully accepted, automatic modules. A partial review, pinned card,
    // manual addition or nested region keeps its original incremental placement.
    if plan.synchronizing {
      let deferredRoots = Set(fresh.changes.filter { !selected.contains($0.id) }.compactMap { change in
        change.after.flatMap { modules[$0.key] } ?? change.before.flatMap { byKey[$0.key]?.board?.moduleKey }
      })
      let measured = CanvasForest(items: plan.structure.nodes.map { .init(id: $0.key, parent: $0.parent, size: size($0)) })
      var affected = Set(attaching.compactMap { modules[$0.key] })
        .union(pending.compactMap { $0.before.flatMap { byKey[$0.key]?.board?.moduleKey } })
      if plan.relayout == .all {
        affected.formUnion(topology.roots)
      }
      let roles = nodesByKey.mapValues(\.role)
      for root in affected.subtracting(deferredRoots).sorted() {
        guard let region = byKey[root]?.regionID, let old = regions[region],
          !lockedRegions.contains(region),
          !entries.contains(where: { $0.regionID == region && ($0.board?.sourceKey == nil || $0.board?.boardID != plan.boardID) }),
          try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM region WHERE parent_region_id=?)", arguments: [region]) == false,
          topology.roots.contains(root) else { continue }
        let lanes = measured.lanes(root: root, roles: roles)
        guard lanes != nil || plan.relayout != nil else { continue }
        let local = lanes ?? measured.frames(root: root, at: .zero)
        for (key, frame) in local {
          syncFrames[key] = frame.offsetBy(dx: old.minX + BoardLayoutEngine.padding, dy: old.minY + BoardLayoutEngine.header)
        }
        let contents = local.values.reduce(CGRect.null) { $0.union($1) }
        let resized = CGRect(origin: old.origin, size: CGSize(width: contents.width + BoardLayoutEngine.padding + BoardLayoutEngine.trailingPadding,
          height: contents.height + BoardLayoutEngine.header + BoardLayoutEngine.bottomPadding))
        let pinned = try String.fetchOne(db, sql: "SELECT key FROM workspace_settings WHERE key=?", arguments: ["region.pin." + region]) != nil
        bounds[region] = pinned && plan.relayout != .all ? resized.union(old) : resized
      }
    }
    func fixedBoundaries(outside region: String) -> [CGRect] {
      bounds.filter { $0.key != region && lockedRegions.contains($0.key) }.map(\.value)
        + occupied.filter { $0.regionID == nil && locked.contains($0.id) }.map { CanvasFootprint.reserved($0) }
    }
    var journal: [RegionEdit] = []
    var growthCards = Set<String>()
    var insertedRegions: [String: (id: String, topic: String, key: String)] = [:]
    for change in topologicalKeys.compactMap({ changeByKey[$0] }) {
      guard let node = change.after else { continue }
      let previous = byKey[node.key]
      let parent = node.parent.flatMap { byKey[$0] }
      if change.tagsOnly { continue }
      let keepPinnedRegion = plan.relayout != .all && previous?.board?.pinnedByUser == true
        && previous?.board?.parent == parent?.id && previous?.board?.moduleKey == modules[node.key]
      var region = keepPinnedRegion ? previous?.regionID ?? parent?.regionID : parent?.regionID ?? previous?.regionID
      if newRoots.contains(node.key), let rect = layout.modules[node.key] {
        let regionID = writingID()
        insertedRegions[node.key] = (regionID, writingID(), node.key)
        bounds[regionID] = rect
        region = regionID
      }
      guard let region, let originalBounds = bounds[region] else { throw AtlasStoreError.invalid(CoreL10n.Errors.条目的分组已改变) }
      let id = previous?.id ?? writingID(), target = previous?.target ?? writingID()
      let key = modules[node.key] ?? node.key
      let frame: CGRect
      if let lane = syncFrames[node.key] { frame = lane }
      else if let previous {
        let current = CanvasFootprint.reserved(previous)
        let measured = size(node)
        let preferredSize = measured
        let fitsContent = node.role == .table || node.role.presentation == .compactNode || node.role == .note ||
          (node.role == .media && previous.board?.media?.kind != node.media?.kind)
        if fitsContent, previous.board?.pinnedByUser == false, preferredSize != current.size {
          let preferred = CGRect(origin: current.origin, size: preferredSize)
          let grows = preferred.width > current.width || preferred.height > current.height
          if grows && lockedRegions.contains(region) {
            let cards = occupied.filter { $0.id != id && $0.regionID == region }.map { CanvasFootprint.reserved($0) }
            let fixed = fixedBoundaries(outside: region)
            let clear = CanvasFootprint.belowObstacles(preferred, obstacles: cards + fixed)
            frame = try BoardLayoutEngine.keepingFixedBoundaries(clear, in: originalBounds, cards: cards, boundaries: fixed)
          } else {
            frame = preferred
          }
          if grows {
            bounds[region] = BoardLayoutEngine.enclosing(frame, in: originalBounds)
            growthCards.insert(id)
          }
          if let index = occupied.firstIndex(where: { $0.id == previous.id }) {
            occupied[index].x = frame.minX
            occupied[index].y = frame.minY
            occupied[index].readingWidth = frame.width
            occupied[index].readingHeight = frame.height
          }
        } else { frame = current }
      } else if let arranged = layout.nodes[node.key] { frame = arranged }
      else if let parent {
        let siblings = occupied.filter { $0.board?.parent == parent.id }.map { CanvasFootprint.reserved($0) }
        let cards = occupied.filter { $0.regionID == region || locked.contains($0.id) }.map { CanvasFootprint.reserved($0) }
        let preferred = BoardLayoutEngine.insert(size: size(node), near: CanvasFootprint.reserved(parent), after: siblings,
          avoiding: cards, asChild: true)
        if lockedRegions.contains(region) {
          let boundaries = fixedBoundaries(outside: region)
          frame = try BoardLayoutEngine.keepingFixedBoundaries(preferred, in: originalBounds, cards: cards, boundaries: boundaries)
        } else {
          frame = preferred
        }
        bounds[region] = BoardLayoutEngine.enclosing(frame, in: originalBounds)
      } else { throw AtlasStoreError.invalid(CoreL10n.Errors.找不到条目的父节点) }
      var meta = BoardPlacement(presentation: node.role.presentation)
      meta.pinnedByUser = previous?.board?.pinnedByUser ?? false
      meta.layoutPinOnly = previous?.board?.layoutPinOnly
      meta.tags = node.tags; meta.parent = parent?.id; meta.sourceKey = node.key
      meta.documentID = source.id; meta.versionID = source.version; meta.anchor = node.anchor
      meta.boardID = plan.boardID; meta.moduleKey = key; meta.role = node.role
      meta.imageAsset = node.imageReference.flatMap { source.images[$0] }; meta.aspect = aspect(node)
      meta.media = node.media
      if previous == nil {
        try Self.newBoardContent(db, id: target)
      }
      let version = try Self.boardContentEdit(db, id: target, title: node.title, body: node.body,
        source: source, anchor: node.anchor, imageAsset: meta.imageAsset, actor: actor)
      journal.append(version)
      let entry = MapEntry(id: id, kind: "content", target: target, topic: region, x: frame.minX, y: frame.minY,
        readingWidth: frame.width, readingHeight: frame.height, expanded: previous?.expanded ?? false, board: meta)
      if let previous {
        let raw = try String.fetchOne(db, sql: "SELECT reader_state_json FROM placement WHERE id=?", arguments: [id]) ?? "{}"
        var fields: Fields = ["reader_state_json": try Self.mergedBoardState(raw, meta)]
        if region != previous.regionID { fields["parent_region_id"] = region }
        if frame.minX != previous.x { fields["x"] = Double(frame.minX) }
        if frame.minY != previous.y { fields["y"] = Double(frame.minY) }
        if frame.width != CanvasFootprint.reserved(previous).width { fields["width"] = Double(frame.width) }
        if frame.height != CanvasFootprint.reserved(previous).height { fields["height"] = Double(frame.height) }
        journal.append(try .patch(db, .placement, previous.id, fields))
        if node.role == .module, change.before?.title != node.title {
          let setting = "region.title." + region
          let current = try String.fetchOne(db, sql: "SELECT json_extract(value_json,'$') FROM workspace_settings WHERE key=?", arguments: [setting])
          if current == change.before?.title {
            journal.append(try .patch(db, .workspace_settings, setting, ["value_json": try writingJSON(node.title)]))
          }
        }
      } else {
        journal.append(try Self.addBoardPlacement(entry))
        let topic = try insertedRegions[key]?.topic ?? String.fetchOne(db, sql: "SELECT topic_id FROM region WHERE id=?", arguments: [region])
        if let topic {
          let id = writingID()
          journal.append(.init(.topic_membership, id, nil, [
            "id": id, "topic_id": topic, "target_kind": "content", "content_id": target,
            "turn_id": NSNull(), "document_id": NSNull(),
          ]))
        }
        occupied.append(entry)
      }
      byKey[node.key] = entry
    }
    // Carry unchanged descendants of a reparented branch with their parent. Use the
    // installed tree for retained children, which may no longer occur in the source.
    let oldByKey = Dictionary(uniqueKeysWithValues: existing.map { ($0.node.key, $0) })
    let oldTree = CanvasForest(items: existing.map { .init(id: $0.node.key, parent: $0.node.parent, size: .zero) })
    for key in oldTree.preorder where !removed.contains(key) {
      guard let old = oldByKey[key], var entry = byKey[key], var meta = entry.board,
        changeByKey[key] == nil || changeByKey[key]?.tagsOnly == true else { continue }
      var fields = Fields()
      if let parent = old.node.parent, let next = byKey[parent], next.regionID != oldByKey[parent]?.entry.regionID,
        let region = next.regionID, entry.regionID != region {
        entry.topic = region
        meta.moduleKey = next.board?.moduleKey
        fields["parent_region_id"] = region
      }
      if changeByKey[key]?.tagsOnly == true, let tags = changeByKey[key]?.after?.tags { meta.tags = tags }
      guard meta != entry.board || !fields.isEmpty else { continue }
      let raw = try Self.placementState(db, entry.id)["reader_state_json"] as? String ?? "{}"
      fields["reader_state_json"] = try Self.mergedBoardState(raw, meta)
      journal.append(try .patch(db, .placement, entry.id, fields))
      entry.board = meta
      byKey[key] = entry
    }
    for key in syncFrames.keys.sorted() where changeByKey[key] == nil {
      guard let previous = byKey[key], let frame = syncFrames[key], frame != CanvasFootprint.reserved(previous) else { continue }
      journal.append(try .patch(db, .placement, previous.id, ["x": Double(frame.minX), "y": Double(frame.minY),
        "width": Double(frame.width), "height": Double(frame.height)]))
    }
    var regionEdits: [RegionEdit] = []
    for root in newRegions where root.role == .module {
      guard let item = insertedRegions[root.key], let frame = bounds[item.id] else { continue }
      regionEdits += try Self.addBoardRegion(id: item.id, topic: item.topic, title: root.title, frame: frame)
    }
    for (id, frame) in bounds.sorted(by: { $0.key < $1.key }) {
      if let old = regions[id], old != frame {
        regionEdits.append(try .patch(db, .region, id, try Self.regionGeometry(frame)))
      }
    }
    let removedPlacements = pending.filter { $0.kind == .removed }.compactMap(\.placement)
    let removedRegions = pending.filter { $0.kind == .removed && $0.before?.role == .module }
      .compactMap { byKey[$0.id]?.regionID }
    for region in removedRegions {
      guard !occupied.contains(where: { entry in
        guard entry.board?.boardID == plan.boardID, let key = entry.board?.sourceKey else { return entry.regionID == region }
        return !removed.contains(key) && byKey[key]?.regionID == region
      }) else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组内仍有条目) }
    }
    journal += try Self.boardRemovalEdits(db, placements: removedPlacements, regions: removedRegions, force: false)
    let saved = try Self.boardRelations(db, board: plan.boardID)
    for change in pending where change.oldRelation != nil || change.newRelation != nil {
      let old = saved.first { $0.relation.key == change.id }
      if let relation = change.newRelation, let from = byKey[relation.from], let to = byKey[relation.to] {
        journal += try Self.boardRelationEdit(db, board: plan.boardID, relation: relation,
          before: old, from: from, to: to, edits: journal, actor: actor)
      } else if let old {
        journal.append(try .patch(db, .semantic_relation, old.id, ["deleted_at": writingDate()]))
      }
    }
    if let proposalID {
      let key = BoardAgentProposal.prefix + proposalID
      guard let pending = try RegionTable.workspace_settings.image(db, id: key, keys: RegionTable.workspace_settings.columns)
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.这份画板提案已处理) }
      if plan.preservesManualLayout {
        try db.execute(sql: "DELETE FROM workspace_settings WHERE key=?", arguments: [key])
      } else {
        journal.append(.init(.workspace_settings, key, pending, nil))
      }
    }
    let edits = leadingEdits + regionEdits + journal
    let title = plan.synchronizing ? CoreL10n.Status.更新设计画板 : CoreL10n.Status.展开设计画板
    if let mode = plan.relayout {
      let keys = plan.structure.nodes.filter { $0.role == .module }.sorted { ($0.anchor.line, $0.key) < ($1.anchor.line, $1.key) }.map(\.key)
      try saveRegionBatch(db, edits, title: title, id: plan.id, actor: actor) {
        try BoardSpatialLayout.edits(db, board: plan.boardID, mode: mode, order: keys, at: origin)
      }
      return try String.fetchOne(db, sql: "SELECT id FROM change_batch WHERE id=?", arguments: [plan.id])
    }
    guard !edits.isEmpty else { return nil }
    let grown = Set(bounds.compactMap { id, frame in regions[id] != frame ? id : nil })
    try saveRegionBatch(db, edits, title: plan.synchronizing ? CoreL10n.Status.更新设计画板 : CoreL10n.Status.展开设计画板, id: plan.id, actor: actor) {
      try Self.canvasNudge(db, cards: growthCards, regions: grown, fixedCards: locked)
    }
    return plan.id
  }

  static func boardRegions(_ db: Database) throws -> [String: CGRect] {
    Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: "SELECT id,x,y,width,height FROM region WHERE view_id=atlas_canvas_id()").map {
      ($0["id"], CGRect(x: $0["x"] as Double, y: $0["y"] as Double, width: $0["width"] as Double, height: $0["height"] as Double))
    })
  }

  static func addBoardPlacement(_ entry: MapEntry) throws -> RegionEdit {
    let size = CanvasFootprint.reserved(entry)
    let fields: Fields = ["id": entry.id, "view_id": CanvasScope.id, "target_kind": "content", "turn_id": NSNull(),
      "content_id": entry.target, "document_id": NSNull(), "parent_region_id": entry.regionID as Any? ?? NSNull(),
      "x": entry.x, "y": entry.y, "width": Double(size.width), "height": Double(size.height), "display_mode": "overview",
      "reader_state_json": try entry.board.map { try mergedBoardState("{}", $0) } ?? "{}"]
    return .init(.placement, entry.id, nil, fields)
  }

  static func addBoardRegion(id: String, topic: String, title: String, frame: CGRect, parent: String? = nil) throws -> [RegionEdit] {
    let stamp = writingDate()
    var region = try regionGeometry(frame)
    region.merge(["id": id, "view_id": CanvasScope.id, "topic_id": topic, "parent_region_id": parent as Any? ?? NSNull(), "collapsed": 0]) { $1 }
    let key = "region.title." + id
    return [
      .init(.topic, topic, nil, ["id": topic, "title": title, "description": "", "created_at": stamp, "deleted_at": NSNull()]),
      .init(.region, id, nil, region),
      .init(.workspace_settings, key, nil, ["key": key, "value_json": try writingJSON(title), "updated_at": stamp]),
    ]
  }

  static func newBoardContent(_ db: Database, id: String) throws {
    let now = writingDate()
    try db.execute(sql: "INSERT INTO content_node(id,kind,created_at,deleted_at) VALUES (?,'idea',?,?)",
      arguments: [id, now, now])
    try db.execute(sql: "INSERT INTO workspace_settings(key,value_json,revision,updated_at) VALUES (?,'true',1,?)",
      arguments: ["map.seed.map.content." + id, now])

  }

  static func boardContentEdit(_ db: Database, id: String, title: String, body: String, ocr: String? = nil,
                               source: BoardSource? = nil, anchor: BoardAnchor? = nil, imageAsset: String? = nil,
                               actor: String = "user", preserveOrigins: Bool = false) throws -> RegionEdit {
    let next = writingID(), stamp = writingDate()
    let previous = try String.fetchOne(db, sql: "SELECT current_version_id FROM content_node WHERE id=?", arguments: [id])
    let plain = body + (ocr.flatMap { $0.isEmpty ? nil : Self.storedOCRSeparator + $0 } ?? "")
    try db.execute(sql: """
      INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at,supersedes_version_id)
      VALUES (?,?,1+coalesce((SELECT max(ordinal) FROM content_version WHERE node_id=?),0),?,?,?,?,?,?,?)
      """, arguments: [next,id,id,body,plain,atlasHash(Data(body.utf8)),source == nil ? (actor == "ai" ? "ai" : "user") : "import", actor,stamp,previous])
    if (actor == "ai" || preserveOrigins), source == nil, let previous {
      try db.execute(sql: """
        INSERT INTO node_origin(content_version_id,reference_id,origin_role)
        SELECT ?,reference_id,origin_role FROM node_origin WHERE content_version_id=?
        """, arguments: [next, previous])
    }
    if let imageAsset {
      try db.execute(sql: "INSERT INTO workspace_settings VALUES (?,json_quote(?),1,?)",
        arguments: ["board.image-version." + next, imageAsset, stamp])
    }
    if let source, let anchor {
      let ref = writingID()
      let column = source.isOCR ? "content_version_id" : "document_version_id"
      try db.execute(sql: """
        INSERT INTO reference_snapshot(id,source_kind,\(column),quote_snapshot,created_at) VALUES (?,?,?,?,?)
        """, arguments: [ref, source.isOCR ? "content" : "document", source.version, anchor.quote, stamp])
      try db.execute(sql: """
        INSERT INTO source_anchor(id,reference_id,segment_order,page_index,selector_type,geometry_json)
        VALUES (?,?,0,?,?,?)
        """, arguments: [writingID(), ref, anchor.page, anchor.page == nil ? "text" : "page", try writingJSON(anchor)])
      try db.execute(sql: "INSERT INTO node_origin VALUES (?,?,'synthesis')", arguments: [next, ref])
    }
    return try .patch(db, .content_node, id, ["title": title, "current_version_id": next, "deleted_at": NSNull()])
  }

  private static func boardRelationEdit(_ db: Database, board: String, relation: BoardRelation, before: SavedBoardRelation?,
                                       from: MapEntry, to: MapEntry, edits: [RegionEdit], actor: String) throws -> [RegionEdit] {
    func reference(_ entry: MapEntry) throws -> String {
      let version = try edits.last(where: { $0.table == .content_node && $0.id == entry.target })?.after?["current_version_id"] as? String
        ?? String.fetchOne(db, sql: "SELECT current_version_id FROM content_node WHERE id=?", arguments: [entry.target])
      guard let version else { throw AtlasStoreError.invalid(CoreL10n.Errors.关系缺少连线所引用的版本) }
      let ref = writingID()
      try db.execute(sql: """
        INSERT INTO reference_snapshot(id,source_kind,content_version_id,quote_snapshot,created_at)
        SELECT ?,'content',id,plain_text,? FROM content_version WHERE id=?
        """, arguments: [ref, writingDate(), version])
      return ref
    }
    let stamp = writingDate(), id = before?.id ?? writingID(), next = writingID()
    if before == nil {
      try db.execute(sql: "INSERT INTO semantic_relation(id,created_at,deleted_at) VALUES (?,?,?)", arguments: [id, stamp, stamp])
      // Endpoint placements are applied by the same batch.
      try saveRelationEntrances(db, relation: id, from: from.id, to: to.id, stamp: stamp)
    }
    let a = try reference(from), b = try reference(to)
    try db.execute(sql: """
      INSERT INTO relation_version(id,relation_id,ordinal,from_reference_id,to_reference_id,relation_type,direction,epistemic_kind,explanation,actor_kind,created_at)
      VALUES (?,?,1+coalesce((SELECT max(ordinal) FROM relation_version WHERE relation_id=?),0),?,?,?,?,'synthesis',?,?,?)
      """, arguments: [next,id,id,a,b,relation.type.storedType,relation.type.directed ? "directed" : "undirected",relation.explanation,actor,stamp])
    try relation.type.saveQualifier(db, version: next, stamp: stamp)
    try db.execute(sql: """
      INSERT OR IGNORE INTO relation_evidence(relation_version_id,reference_id,evidence_role)
      SELECT ?,o.reference_id,'source' FROM node_origin o JOIN reference_snapshot e ON e.content_version_id=o.content_version_id
      WHERE e.id IN (?,?)
      """, arguments: [next, a, b])
    let key = "board.relation." + board + "." + atlasHash(Data(relation.key.utf8))
    let value = try writingJSON(SavedBoardRelation(id: id, relation: relation, versionID: next))
    let metadata: RegionEdit
    if try String.fetchOne(db, sql: "SELECT key FROM workspace_settings WHERE key=?", arguments: [key]) != nil {
      metadata = try .patch(db, .workspace_settings, key, ["value_json": value])
    } else {
      metadata = .init(.workspace_settings, key, nil, ["key": key, "value_json": value, "updated_at": stamp])
    }
    return [metadata, try .patch(db, .semantic_relation, id, ["current_version_id": next, "deleted_at": NSNull()])]
  }
}
