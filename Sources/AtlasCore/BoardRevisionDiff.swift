import Foundation
import GRDB

/// A comparison of journaled board changes. A card is identified by its placement.
public struct BoardRevisionDiff: Codable, Equatable, Sendable {
  public struct Batch: Codable, Equatable, Identifiable, Sendable {
    public let id, summary, status, appliedAt: String
  }

  public struct Values<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public let before, after: Value
  }

  public struct Location: Codable, Equatable, Sendable {
    public let x, y: Double
  }

  public struct Movement: Codable, Equatable, Sendable {
    public let before, after: Location
    public let deltaX, deltaY: Double

    init(before: Location, after: Location) {
      self.before = before
      self.after = after
      deltaX = after.x - before.x
      deltaY = after.y - before.y
    }
  }

  public struct Card: Codable, Equatable, Identifiable, Sendable {
    public let id, canvasID, targetID, title: String
    public let statusTags: [BoardTag]
    public let regionID: String?
    public let location: Location
    public let canLocate: Bool
  }

  public struct Body: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
      public enum Kind: String, Codable, Sendable { case added, removed }
      public let kind: Kind
      public let number: Int
      public let text: String
      public let truncated: Bool
    }

    public let addedCount, removedCount: Int
    public let lines: [Line]

    init(before: String, after: String) {
      func split(_ text: String) -> [Substring] {
        guard !text.isEmpty else { return [] }
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      }
      let difference = split(after).difference(from: split(before))
      addedCount = difference.insertions.count
      removedCount = difference.removals.count
      // Keep the preview small while reporting exact totals.
      func preview(_ changes: [CollectionDifference<Substring>.Change]) -> [Line] {
        changes.prefix(12).map { change in
          switch change {
          case let .insert(offset, text, _), let .remove(offset, text, _):
            return Line(kind: change.isInsertion ? .added : .removed, number: offset + 1,
              text: String(text.prefix(240)), truncated: text.count > 240)
          }
        }
      }
      lines = (preview(difference.removals) + preview(difference.insertions)).sorted {
        ($0.number, $0.kind == .added ? 1 : 0) < ($1.number, $1.kind == .added ? 1 : 0)
      }
    }
  }

  public struct ModifiedCard: Codable, Equatable, Identifiable, Sendable {
    public let card: Card
    public let title: Values<String>?
    public let statusTags: Values<[BoardTag]>?
    public let body: Body?
    public let movement: Movement?
    public let region: Values<String?>?
    public var id: String { card.id }
  }

  public struct Region: Codable, Equatable, Identifiable, Sendable {
    public let id, canvasID, title: String
  }

  public struct RenamedRegion: Codable, Equatable, Identifiable, Sendable {
    public let id, canvasID: String
    public let title: Values<String>
  }

  public struct Edge: Codable, Equatable, Identifiable, Sendable {
    public let id, canvasID, from, to: String
    public let fromTitle, toTitle: String
    public let label, relationKind, explanation: String
    public let directed: Bool

    func sameConnection(as edge: Self) -> Bool {
      (id, canvasID, from, to) == (edge.id, edge.canvasID, edge.from, edge.to)
        && (label, relationKind, explanation, directed) == (edge.label, edge.relationKind, edge.explanation, edge.directed)
    }
  }

  public struct Counts: Codable, Equatable, Sendable {
    public let addedCards, modifiedCards, removedCards, regionChanges, edgeChanges: Int
  }

  public let batch: Batch
  public let canvasID, boardID: String?
  public let isRange: Bool
  public let addedCards, removedCards: [Card]
  public let modifiedCards: [ModifiedCard]
  public let addedRegions, removedRegions: [Region]
  public let renamedRegions: [RenamedRegion]
  public let addedEdges, removedEdges: [Edge]
  public let summaryCounts: Counts
}

private extension CollectionDifference.Change {
  var isInsertion: Bool {
    if case .insert = self { return true }
    return false
  }
}

extension AtlasStore {
  private enum RevisionRollback {
    case organization, chat, board(BoardAgentBatch)
  }

  private static func revisionRollback(_ db: Database, _ id: String) throws -> RevisionRollback? {
    guard let row = try Row.fetchOne(db, sql: """
      SELECT summary, json_type(read_scope_json,'$.objects') AS objects,
             json_type(read_scope_json,'$.signature') AS signature
      FROM change_batch b
      WHERE id=? AND status='applied' AND applied_at IS NOT NULL AND rollback_of_batch_id IS NULL
        AND EXISTS (SELECT 1 FROM change_operation WHERE batch_id=b.id)
      """, arguments: [id]) else { return nil }
    if let board = try BoardAgentBatch.load(db, id: id) { return .board(board) }
    let summary: String = row["summary"]
    if summary.hasPrefix(organizationTag), (row["objects"] as String?) == "array" { return .organization }
    if summary == projectionSummary, (row["signature"] as String?) == "text" { return .chat }
    return nil
  }

  /// Indicates support. The transaction checks for intervening edits and dependencies at confirmation.
  public func canRollbackRevisionBatch(batchID: String) throws -> Bool {
    try database.read { try Self.revisionRollback($0, batchID) != nil }
  }

  public func rollbackRevisionBatch(batchID: String) throws {
    try canvasDatabase.write { db in
      switch try Self.revisionRollback(db, batchID) {
      case .organization:
        _ = try undoOrganizationInsideTransaction(db, batchID, actor: "user")
      case .chat:
        try undoChatProjectionInsideTransaction(db, batchID)
      case .board(let batch):
        _ = try CanvasScope.$id.withValue(batch.destination?.id ?? "atlas") {
          try batch.rollback(db, id: batchID, actor: "user")
        }
      case nil:
        throw AtlasStoreError.invalid(CoreL10n.RevisionDiff.batchUnavailable)
      }
    }
  }

  public func boardRevisionBatches(limit: Int, offset: Int = 0) throws -> [BoardRevisionDiff.Batch] {
    try database.read { db in
      try Row.fetchAll(db, sql: """
        SELECT id,summary,status,applied_at FROM change_batch
        WHERE applied_at IS NOT NULL AND status IN ('applied','rolled_back')
        ORDER BY julianday(applied_at) DESC, rowid DESC LIMIT ? OFFSET ?
        """, arguments: [max(0, limit), max(0, offset)]).map(Self.revisionBatch)
    }
  }

  public func batchDiff(batchID: String) throws -> BoardRevisionDiff {
    try database.read { try Self.revisionDiff($0, batchID: batchID) }
  }

  public func diffSince(batchID: String, canvasID: String) throws -> BoardRevisionDiff {
    try database.read { try Self.revisionDiff($0, batchID: batchID, range: true, canvasID: canvasID) }
  }

  private static func revisionBatch(_ row: Row) -> BoardRevisionDiff.Batch {
    let summary: String = row["summary"]
    return .init(id: row["id"], summary: summary.hasPrefix(organizationTag)
      ? String(summary.dropFirst(organizationTag.count)) : summary, status: row["status"], appliedAt: row["applied_at"])
  }

  static func revisionDiff(_ db: Database, batchID: String, range: Bool = false,
                           canvasID: String? = nil, boardID: String? = nil) throws -> BoardRevisionDiff {
    guard let anchor = try Row.fetchOne(db, sql: """
      SELECT id,summary,status,applied_at FROM change_batch
      WHERE id=? AND applied_at IS NOT NULL AND status IN ('applied','rolled_back')
      """, arguments: [batchID]) else {
      throw AtlasStoreError.invalid(CoreL10n.RevisionDiff.batchUnavailable)
    }
    if let canvasID { try requireCanvas(db, canvasID) }
    let journal = try Row.fetchAll(db, sql: """
      WITH anchor AS (SELECT rowid AS seq,julianday(applied_at) AS stamp FROM change_batch WHERE id=:id)
      SELECT o.*,b.rollback_of_batch_id
      FROM change_operation o JOIN change_batch b ON b.id=o.batch_id
      LEFT JOIN change_batch original ON original.id=b.rollback_of_batch_id
      CROSS JOIN anchor a
      WHERE (NOT :range AND b.id=:id) OR (
        b.status='applied' AND (julianday(b.applied_at),b.rowid)>(a.stamp,a.seq)
        AND (original.id IS NULL OR original.status<>'rolled_back'
          OR (julianday(original.applied_at),original.rowid)<=(a.stamp,a.seq))
        AND (:range OR original.id IS NOT :id))
      ORDER BY julianday(b.applied_at),b.rowid,o.ordinal
      """, arguments: ["id": batchID, "range": range])
    let live = try BoardRevisionState(db)
    var canvasHints: [String: String] = [:]
    for row in journal where (row["target_kind"] as String) == "placement" {
      let id: String = row["target_id"]
      for key in ["before_json", "after_json"] {
        if let view = BoardRevisionState.fields(row[key])?["view_id"] as? String { canvasHints[id] = view }
      }
    }

    var selected: [RegionEdit] = [], later: [RegionEdit] = []
    for row in journal {
      let edits = try live.edits(row, canvasHints: canvasHints)
      if range || (row["batch_id"] as String) == batchID {
        selected += edits
      } else {
        later += edits
      }
    }

    // Hydrate unchanged fields from the closest available state. Journal rows contain
    // patches, so rewind first and replay to get both boundary values for every field.
    var before = live
    for edit in later.reversed() { before.apply(edit, forward: false) }
    for edit in selected.reversed() { before.apply(edit, forward: false) }
    var after = before
    for edit in selected { after.apply(edit, forward: true) }

    let destination: String?
    if let boardID {
      destination = after.boardCanvas(boardID) ?? before.boardCanvas(boardID)
      let isKnown = try destination != nil || Bool.fetchOne(db, sql: """
        SELECT EXISTS(SELECT 1 FROM workspace_settings WHERE key=?)
        """, arguments: ["board.title." + boardID]) == true
      guard isKnown else {
        throw AtlasStoreError.invalid(CoreL10n.RevisionDiff.boardUnavailable)
      }
    } else {
      destination = canvasID
    }
    return try before.diff(to: after, live: live, db: db, edits: selected,
      batch: revisionBatch(anchor), canvasID: destination, boardID: boardID, range: range)
  }
}
