import AtlasIPC
import Foundation
import GRDB

/// The import and its queue are committed together. Progress is per placement,
/// while the recognized text itself is cached by asset hash across batches.
package struct BlackboardOCRBatch: Codable, Sendable {
  struct Ticket: Codable, Sendable {
    let placement, hash: String
    let initial: [BoardTag]?
  }
  struct Topics: Codable {
    let hash: String
    let initial, tags: [BoardTag]
  }
  package let id, canvas: String
  let tickets: [Ticket]
  package var completed = 0, failed = 0, skipped = 0
  package var total: Int { tickets.count }
  package var done: Bool { completed >= total }
  private static let prefix = "blackboard.ocr.batch."
  var report: AgentValue {
    .object(["batch_id": .string(id), "canvas_id": .string(canvas), "total": .count(total),
      "completed": .count(completed), "failed": .count(failed), "skipped": .count(skipped),
      "remaining": .count(max(0, total - completed)), "status": .string(done ? "finished" : completed == 0 ? "queued" : "running")])
  }

  func save(_ db: Database) throws {
    try AtlasStore.writeViewState(db, key: Self.prefix + id, json: writingJSON(self))
  }

  static func read(_ db: Database, id: String?) throws -> Self? {
    let raw: String?
    if let id {
      raw = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?",
        arguments: ["view." + prefix + id])
    } else {
      raw = try String.fetchOne(db, sql: """
        SELECT value_json FROM workspace_settings WHERE key GLOB 'view.blackboard.ocr.batch.*'
        AND json_extract(value_json,'$.completed') < json_array_length(value_json,'$.tickets')
        ORDER BY rowid LIMIT 1
        """)
    }
    guard let raw else { return nil }
    let value = try JSONDecoder().decode(Self.self, from: Data(raw.utf8))
    guard (0...value.total).contains(value.completed), id == nil || id == value.id else { throw AgentFault.invalid }
    return value
  }
}

extension AtlasStore {
  package func ocrBatch(_ id: String? = nil) throws -> BlackboardOCRBatch? {
    try database.read { try BlackboardOCRBatch.read($0, id: id) }
  }

  /// Always call from a background worker. Neither the Vision request nor
  /// asset decoding runs inside a database transaction.
  package func performOCRStep(_ job: BlackboardOCRBatch,
    recognize: (BoardImage) throws -> String = { try $0.recognizeText() }) throws -> BlackboardOCRBatch {
    guard !job.done else { return job }
    let ticket = job.tickets[job.completed]
    func matches(_ db: Database) throws -> Bool {
      try Bool.fetchOne(db, sql: """
        SELECT EXISTS(SELECT 1 FROM placement WHERE id=? AND view_id=?
          AND json_extract(reader_state_json,'$.image_asset')=?)
        """, arguments: [ticket.placement, job.canvas, ticket.hash]) == true
    }
    let exists = try database.read(matches)
    var recognized: String?
    if exists {
      recognized = try database.read { db in
        try String.fetchOne(db, sql: "SELECT json_extract(value_json,'$') FROM workspace_settings WHERE key=?",
          arguments: ["board.ocr." + ticket.hash])
      }
      if recognized == nil {
        recognized = try? autoreleasepool { try recognize(readBoardImage(hash: ticket.hash)) }
      }
    }
    let text = recognized?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return try database.write { db in
      guard var current = try BlackboardOCRBatch.read(db, id: job.id) else { throw AgentFault.invalid }
      guard current.completed == job.completed else { return current }
      if try !matches(db) {
        current.skipped += 1
      } else if text.isEmpty {
        current.failed += 1
      } else {
        let entry = try CanvasScope.$id.withValue(job.canvas) { try Self.mapEntries(db).first { $0.id == ticket.placement } }
        if let entry {
          try Self.saveBoardOCR(db, text, for: entry)
          if let initial = ticket.initial, entry.board?.tags == initial {
            let tags = BoardTag.normalized(initial + (try BlackboardTopics.resolve(nil, text: text)))
            if tags != initial {
              let topics = BlackboardOCRBatch.Topics(hash: ticket.hash, initial: initial, tags: tags)
              try Self.writeViewState(db, key: "blackboard.ocr.tags." + entry.id, json: writingJSON(topics))
            }
          }
        } else { current.skipped += 1 }
      }
      current.completed += 1
      try current.save(db)
      return current
    }
  }
}
