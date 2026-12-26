import Foundation
import GRDB

public enum RecallRating: String, CaseIterable, Identifiable, Sendable {
  case again, hard, good, easy
  public var id: String { rawValue }
  public var shortcut: Int { Self.allCases.firstIndex(of: self)! + 1 }
}

public struct RecallCard: Identifiable, Codable, Equatable, Sendable {
  public let id, canvasID, placementID, target, title, prompt, answer: String
  public let clozeSource: String?
  public let pdfExcerpt: PDFExcerptSource?
  public var stability, difficulty, intervalDays: Double
  public var repetitions, lapses: Int
  public var dueAt: Date
  public var lastReviewedAt: Date?
  public let createdAt: Date

  public init(canvasID: String, placementID: String, target: String, title: String, prompt: String,
              answer: String, clozeSource: String? = nil, pdfExcerpt: PDFExcerptSource? = nil,
              stability: Double = 1, difficulty: Double = 5, intervalDays: Double = 0,
              repetitions: Int = 0, lapses: Int = 0, dueAt: Date, lastReviewedAt: Date? = nil, createdAt: Date) {
    id = canvasID + ":" + placementID
    self.canvasID = canvasID
    self.placementID = placementID
    self.target = target
    self.title = title
    self.prompt = prompt
    self.answer = answer
    self.clozeSource = clozeSource
    self.pdfExcerpt = pdfExcerpt
    self.stability = stability
    self.difficulty = difficulty
    self.intervalDays = intervalDays
    self.repetitions = repetitions
    self.lapses = lapses
    self.dueAt = dueAt
    self.lastReviewedAt = lastReviewedAt
    self.createdAt = createdAt
  }
}

public struct RecallClozeParse: Equatable, Sendable {
  public static func parse(_ text: String) -> (prompt: String, answer: String, clozeCount: Int)? {
    var prompt = "", answer = "", count = 0, start = text.startIndex
    for match in text.matches(of: #/\{\{([^{}\r\n]+)\}\}/#) {
      let term = match.1.trimmingCharacters(in: .whitespaces)
      guard !term.isEmpty else { continue }
      let prefix = text[start..<match.range.lowerBound]
      prompt += prefix + "[…]"
      answer += prefix + "**" + term + "**"
      count += 1
      start = match.range.upperBound
    }
    guard count > 0 else { return nil }
    return (prompt + text[start...], answer + text[start...], count)
  }
}

public enum RecallPromptBuilder {
  public static func build(title: String, body: String) -> (prompt: String, answer: String, clozeSource: String?) {
    guard let result = RecallClozeParse.parse(body) else { return (title, body, nil) }
    return (result.prompt, result.answer, body)
  }
}

public enum RecallScheduler {
  public static func schedule(_ card: RecallCard, rating: RecallRating, now: Date = .now) -> RecallCard {
    var next = card
    let days = card.intervalDays
    switch rating {
    case .again:
      next.lapses += 1
      next.repetitions = 0
      next.intervalDays = 10.0 / 1440
      next.stability = max(0.5, card.stability * 0.5)
      next.difficulty = min(10, card.difficulty + 0.8)
    case .hard:
      next.intervalDays = card.repetitions == 0 ? 0.5 : max(0.5, days * 1.2)
      next.difficulty = min(10, card.difficulty + 0.2)
    case .good:
      next.intervalDays = card.repetitions == 0 ? 1 : card.repetitions == 1 ? 4 :
        days * max(1.8, 2.5 - card.difficulty * 0.12)
    case .easy:
      next.intervalDays = card.repetitions == 0 ? 4 : days * max(2.4, 3.2 - card.difficulty * 0.12)
      next.difficulty = max(1, card.difficulty - 0.5)
    }
    if rating != .again {
      next.repetitions += 1
      next.stability = max(next.stability, next.intervalDays)
    }
    next.lastReviewedAt = now
    next.dueAt = now.addingTimeInterval(next.intervalDays * 86400)
    return next
  }

  public static func previewIntervalLabel(for card: RecallCard, rating: RecallRating, now: Date = .now,
                                          isChinese: Bool) -> String {
    let days = schedule(card, rating: rating, now: now).intervalDays
    let text = CoreL10n.Recall(isChinese: isChinese)
    let (value, unit) = days < 1.0 / 24 ? (days * 1440, text.minutes) : days < 1 ? (days * 24, text.hours)
      : days < 14 ? (days, text.days) : (days / 7, text.weeks)
    return String(format: "%.0f", value) + (isChinese ? " " : "") + unit
  }
}

public struct RecallStats: Equatable, Sendable {
  public let total, dueNow, mastered, reviewedToday: Int

  public init(cards: [RecallCard], asOf now: Date = .now) {
    total = cards.count
    dueNow = cards.filter { $0.dueAt <= now }.count
    mastered = cards.filter { $0.intervalDays >= 14 }.count
    let start = Calendar.current.startOfDay(for: now)
    reviewedToday = cards.filter { $0.lastReviewedAt.map { (start...now).contains($0) } == true }.count
  }
}

extension AtlasStore {
  // Keep removed placements out of the queue without losing their schedules on undo.
  static func recallDeck(_ db: Database, liveOnly: Bool = true) throws -> [RecallCard] {
    guard let json = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key='recall.deck.v1'")
    else { return [] }
    let cards = try JSONDecoder().decode([RecallCard].self, from: Data(json.utf8))
    guard liveOnly, !cards.isEmpty else { return cards }
    let live = try Set(String.fetchAll(db, sql: """
      SELECT p.view_id||':'||p.id FROM placement p
      LEFT JOIN document d ON d.id=p.document_id
      LEFT JOIN inquiry_turn t ON t.id=p.turn_id
      LEFT JOIN content_node n ON n.id=coalesce(p.content_id,t.question_node_id)
      WHERE n.deleted_at IS NULL AND d.deleted_at IS NULL
      """))
    return cards.filter { live.contains($0.id) }
  }

  private static func saveDeck(_ db: Database, _ cards: [RecallCard]) throws {
    let json = String(decoding: try JSONEncoder().encode(cards), as: UTF8.self)
    try db.execute(sql: """
      INSERT INTO workspace_settings(key,value_json,revision,updated_at) VALUES('recall.deck.v1',?,1,?)
      ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json,revision=revision+1,updated_at=excluded.updated_at
      """, arguments: [json, writingDate()])
  }

  public func recallCards() throws -> [RecallCard] {
    try database.read { try Self.recallDeck($0) }
  }

  static func dueLocks(_ db: Database, _ now: Date) throws -> [RecallCard] {
    try recallDeck(db).filter { $0.dueAt <= now }.sorted { ($0.dueAt, $0.id) < ($1.dueAt, $1.id) }
  }

  public func dueRecallCards(asOf now: Date = .now) throws -> [RecallCard] {
    try database.read { try Self.dueLocks($0, now) }
  }

  public func recallStats(asOf now: Date = .now) throws -> RecallStats {
    try RecallStats(cards: recallCards(), asOf: now)
  }

  @discardableResult public func lockCardForRecall(placementID: String, customPrompt: String? = nil,
    customAnswer: String? = nil, now: Date = .now) throws -> RecallCard {
    try canvasDatabase.write { db in
      var cards = try Self.recallDeck(db, liveOnly: false)
      guard let entry = try Self.mapEntries(db).first(where: { $0.id == placementID }) else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
      }
      if let existing = cards.first(where: { $0.canvasID == canvasID && $0.placementID == placementID }) { return existing }
      guard let source = try BoardGraph(db, collectAtlas: true, onlyCard: placementID).atlasCards.first else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
      }
      let title = source.rawTitle
      let built = RecallPromptBuilder.build(title: title, body: source.body)
      let card = RecallCard(canvasID: canvasID, placementID: placementID, target: entry.target, title: title,
        prompt: customPrompt ?? built.prompt, answer: customAnswer ?? built.answer, clozeSource: built.clozeSource,
        pdfExcerpt: entry.board?.pdfExcerptSource, dueAt: now, createdAt: now)
      cards.append(card)
      try Self.saveDeck(db, cards)
      return card
    }
  }

  public func unlockRecallCard(id: String) throws {
    try database.write { db in
      var cards = try Self.recallDeck(db, liveOnly: false)
      cards.removeAll { $0.id == id }
      try Self.saveDeck(db, cards)
    }
  }

  @discardableResult public func submitRecallRating(cardID: String, rating: RecallRating, now: Date = .now) throws -> RecallCard {
    try database.write { db in
      var cards = try Self.recallDeck(db, liveOnly: false)
      guard let index = cards.firstIndex(where: { $0.id == cardID }) else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
      }
      cards[index] = RecallScheduler.schedule(cards[index], rating: rating, now: now)
      try Self.saveDeck(db, cards)
      return cards[index]
    }
  }
}
