import AtlasIPC
import Foundation
import GRDB

public struct BoardCardLink: Codable, Equatable, Identifiable, Sendable {
  public let id, fromCardID, fromTitle, toCardID, toTitle: String
  public let relation: MapRelation
  public let relationLabel, note: String

  fileprivate func matches(from: String, to: String, relation: MapRelation) -> Bool {
    self.relation == relation && (
      (fromCardID == from && toCardID == to) || (!relation.directed && fromCardID == to && toCardID == from))
  }
}

public struct BoardCardLinkChange: Sendable {
  public let link: BoardCardLink
  /// A duplicate connection returns the existing link without creating a batch.
  public let batchID: String?
}

extension AtlasStore {
  public func listCardLinks(canvasID: String? = nil, cardID: String? = nil) throws -> [BoardCardLink] {
    try canvas(canvasID ?? self.canvasID).canvasDatabase.read { db in
      try Self.requireCanvas(db, CanvasScope.id)
      return try Self.listCardLinks(db, cardID: cardID)
    }
  }

  @discardableResult
  public func connectCards(canvasID: String? = nil, fromCardID: String, toCardID: String,
                           relation: MapRelation = .related_to, note: String = "") throws -> BoardCardLinkChange {
    try canvas(canvasID ?? self.canvasID).canvasDatabase.write { db in
      try Self.connectCards(db, from: fromCardID, to: toCardID, relation: relation, note: note, actor: "user")
    }
  }

  @discardableResult
  public func disconnectCardLink(canvasID: String? = nil, linkID: String) throws -> String {
    try canvas(canvasID ?? self.canvasID).canvasDatabase.write { db in
      guard let link = try Self.listCardLinks(db, linkID: linkID).first else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingLink)
      }
      return try Self.disconnectCardLink(db, link: link, actor: "user")
    }
  }

  static func listCardLinks(_ db: Database, cardID: String? = nil, linkID: String? = nil) throws -> [BoardCardLink] {
    let entries = try mapEntries(db)
    let cards = try cardLinkEndpoints(db)
    let tree = CanvasRegionTree(try canvasRegions(db, viewID: CanvasScope.id))
    let defaults = Dictionary(entries.map { ($0.target, $0) }, uniquingKeysWith: { first, other in
      tree.collapsedOwner(of: first.regionID) != nil && tree.collapsedOwner(of: other.regionID) == nil ? other : first
    })
    return try semanticMapEdges(db, entries: entries).compactMap { edge in
      guard linkID == nil || linkID == edge.id,
        let relation = edge.relationKind, let (from, to) = edge.entrances(defaults: defaults),
        cardID == nil || cardID == from.id || cardID == to.id,
        let source = cards[from.id], let destination = cards[to.id] else { return nil }
      return source.link(to: destination, id: edge.id, relation: relation, note: edge.explanation)
    }.sorted { ($0.fromTitle, $0.toTitle, $0.id) < ($1.fromTitle, $1.toTitle, $1.id) }
  }

  static func cardLinkPlan(_ db: Database, from: String, to: String, relation: MapRelation)
    throws -> (source: CardLinkEndpoint, destination: CardLinkEndpoint, duplicate: BoardCardLink?) {
    guard from != to else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.sameCard) }
    let cards = try cardLinkEndpoints(db)
    guard let source = cards[from], let destination = cards[to],
      source.version != nil, destination.version != nil else {
      throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
    }
    guard source.target != destination.target else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.sameCard) }
    let duplicate = try listCardLinks(db, cardID: from).first { link in
      link.matches(from: from, to: to, relation: relation)
    }
    return (source, destination, duplicate)
  }

  static func connectCards(_ db: Database, from: String, to: String, relation: MapRelation,
                           note: String, actor: String) throws -> BoardCardLinkChange {
    let plan = try cardLinkPlan(db, from: from, to: to, relation: relation)
    if let duplicate = plan.duplicate { return .init(link: duplicate, batchID: nil) }
    let (id, edit) = try newCanvasRelation(db, fromReference: plan.source.freeze(db),
      toReference: plan.destination.freeze(db), kind: relation, directed: relation.directed,
      reason: note, actor: actor, entrances: (from, to))
    let batch = writingID()
    try saveRegionBatch(db, [edit], title: CoreL10n.Status.建立连线, id: batch, actor: actor)
    try DirectAgentBatch(kind: .cardLink, target: id, canvas: CanvasScope.id, cards: [from, to]).save(db, id: batch)
    return .init(link: plan.source.link(to: plan.destination, id: id, relation: relation, note: note), batchID: batch)
  }

  static func disconnectCardLink(_ db: Database, link: BoardCardLink, actor: String) throws -> String {
    let batch = writingID()
    try saveRegionBatch(db, [try .patch(db, .semantic_relation, link.id, ["deleted_at": writingDate()])],
      title: CoreL10n.Status.移除连线, id: batch, actor: actor)
    try DirectAgentBatch(kind: .cardLink, target: link.id, canvas: CanvasScope.id,
      cards: [link.fromCardID, link.toCardID]).save(db, id: batch)
    return batch
  }

  static func checkRestoredCardLink(_ db: Database, id: String) throws {
    let active = try Bool.fetchOne(db, sql: "SELECT deleted_at IS NULL FROM semantic_relation WHERE id=?", arguments: [id])
    guard active == true else { return }
    let links = try listCardLinks(db)
    guard let restored = links.first(where: { $0.id == id }),
      !links.contains(where: {
        $0.id != id && $0.matches(from: restored.fromCardID, to: restored.toCardID, relation: restored.relation)
      }) else { throw AgentFault("VERSION_CONFLICT", CoreL10n.CardLinks.restoreConflict) }
  }

  static func cardLinkEndpoints(_ db: Database) throws -> [String: CardLinkEndpoint] {
    try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: """
      SELECT p.id,coalesce(p.content_id,p.document_id,p.turn_id) AS target,
        coalesce(nullif(n.title,''),nullif(d.title,''),substr(nullif(qv.plain_text,''),1,120),
          substr(nullif(cv.plain_text,''),1,120)) AS title,
        coalesce(cv.id,json_extract(p.reader_state_json,'$.pdf_page.version'),d.current_version_id,
          (SELECT answer_version_id FROM generation_run
           WHERE turn_id=t.id AND answer_version_id IS NOT NULL ORDER BY rowid DESC LIMIT 1),
          t.question_version_id) AS version,
        p.document_id IS NOT NULL AS is_document
      FROM placement p LEFT JOIN content_node n ON n.id=p.content_id
      LEFT JOIN content_version cv ON cv.id=n.current_version_id
      LEFT JOIN document d ON d.id=p.document_id
      LEFT JOIN inquiry_turn t ON t.id=p.turn_id
      LEFT JOIN content_node q ON q.id=t.question_node_id
      LEFT JOIN content_version qv ON qv.id=t.question_version_id
      WHERE p.view_id=atlas_canvas_id() AND n.deleted_at IS NULL AND d.deleted_at IS NULL AND q.deleted_at IS NULL
      """).map { row in
      let id: String = row["id"]
      return (id, CardLinkEndpoint(id: id, target: row["target"], title: row["title"] ?? CoreL10n.CardLinks.untitled,
        version: row["version"], isDocument: row["is_document"]))
    })
  }
}

struct CardLinkEndpoint {
  let id, target, title: String
  let version: String?
  let isDocument: Bool

  func freeze(_ db: Database) throws -> String {
    guard let version else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard) }
    if isDocument {
      return try MapRelationMaterial.freezeWholeDocument(db, version: version, title: title)
    }
    let id = writingID()
    try db.execute(sql: """
      INSERT INTO reference_snapshot(id,source_kind,content_version_id,quote_snapshot,created_at)
      SELECT ?,'content',id,coalesce(nullif(plain_text,''),?),? FROM content_version WHERE id=?
      """, arguments: [id, title, writingDate(), version])
    guard db.changesCount == 1 else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard) }
    return id
  }

  func link(to destination: Self, id: String, relation: MapRelation, note: String) -> BoardCardLink {
    .init(id: id, fromCardID: self.id, fromTitle: title, toCardID: destination.id,
      toTitle: destination.title, relation: relation, relationLabel: relation.label, note: note)
  }
}
