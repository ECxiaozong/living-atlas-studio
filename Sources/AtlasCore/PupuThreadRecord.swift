import Foundation
import GRDB

/// The index can be listed without decoding up to thirty model transcripts.
public struct PupuThreadSummary: Codable, Identifiable {
  public let id: UUID
  public let title: String
  public let updatedAt: Date
  public let messageCount: Int
}

public struct PupuThreadRecord<Message: Codable>: Codable, Identifiable {
  public let summary: PupuThreadSummary
  public var id: UUID { summary.id }
  public let messages: [Message]
  public let conversation: PupuConversation

  public init(id: UUID, question: String, messages: [Message], conversation: PupuConversation) {
    let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
    let sentence = trimmed.prefix { !$0.isNewline && !"。！？!?".contains($0) }
    let end = sentence.endIndex
    let title = end < trimmed.endIndex && !trimmed[end].isNewline ? trimmed[...end] : sentence
    summary = .init(id: id, title: String(title.prefix(36)), updatedAt: .now, messageCount: messages.count)
    self.messages = messages
    self.conversation = conversation
  }
}

extension AtlasStore {
  private var pupuIndexKey: String { "pupu.threads.v1." + canvasID }
  private func pupuKey(_ id: UUID) -> String { pupuIndexKey + "." + id.uuidString }

  public func pupuThreads() throws -> [PupuThreadSummary] {
    try readViewState([PupuThreadSummary].self, key: pupuIndexKey) ?? []
  }

  public func pupuThread<Message: Codable>(_ id: UUID, messages: Message.Type) throws -> PupuThreadRecord<Message>? {
    try readViewState(PupuThreadRecord<Message>.self, key: pupuKey(id))
  }

  /// Order is most recently used. Index, payload and eviction form one transaction.
  private func updatePupuIndex(_ change: (Database, inout [PupuThreadSummary]) throws -> Void) throws -> [PupuThreadSummary] {
    let key = pupuIndexKey
    return try canvasDatabase.write { db in
      let json = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: ["view." + key])
      var index = try json.map { try JSONDecoder().decode([PupuThreadSummary].self, from: Data($0.utf8)) } ?? []
      try change(db, &index)
      try Self.writeViewState(db, key: key, json: try pupuJSON(index))
      return index
    }
  }

  public func savePupuThread<Message>(_ record: PupuThreadRecord<Message>) throws -> [PupuThreadSummary] {
    try savePupuThread(record, matching: nil)
  }

  // A model response must not overwrite an exchange appended or deleted while it was in flight.
  func savePupuThread<Message>(_ record: PupuThreadRecord<Message>, matching expected: Date?) throws -> [PupuThreadSummary] {
    let payload = try pupuJSON(record)
    return try updatePupuIndex { db, index in
      if let expected, index.first(where: { $0.id == record.id })?.updatedAt != expected {
        throw AtlasStoreError.invalid(CoreL10n.Errors.批次依据已经变化)
      }
      index.removeAll { $0.id == record.id }
      index.insert(record.summary, at: 0)
      try Self.writeViewState(db, key: pupuKey(record.id), json: payload)
      for expired in index.dropFirst(30) { try removePupuPayload(db, id: expired.id) }
      index = Array(index.prefix(30))
    }
  }

  public func selectPupuThread(_ id: UUID) throws -> [PupuThreadSummary] {
    try updatePupuIndex { _, index in
      guard let position = index.firstIndex(where: { $0.id == id }) else { return }
      let selected = index.remove(at: position)
      index.insert(selected, at: 0)
    }
  }

  public func deletePupuThread(_ id: UUID) throws -> [PupuThreadSummary] {
    try updatePupuIndex { db, index in
      try removePupuPayload(db, id: id)
      index.removeAll { $0.id == id }
    }
  }

  private func removePupuPayload(_ db: Database, id: UUID) throws {
    try db.execute(sql: "DELETE FROM workspace_settings WHERE key=?", arguments: ["view." + pupuKey(id)])
  }
}
