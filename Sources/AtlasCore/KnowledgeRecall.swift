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
  /// Parses `{{term}}` cloze spans while skipping fenced code, inline code, and LaTeX `$...$` / `$$...$$` math.
  public static func parse(_ text: String) -> (prompt: String, answer: String, clozeCount: Int)? {
    guard text.contains("{{") else { return nil }
    let chars = Array(text)
    let n = chars.count
    var prompt = "", answer = "", count = 0, i = 0
    var atLineStart = true

    func appendBoth(_ slice: ArraySlice<Character>) {
      let s = String(slice)
      prompt += s
      answer += s
    }

    while i < n {
      let c = chars[i]
      // 1. Fenced code block at line start (``` or ~~~)
      if atLineStart {
        var j = i
        while j < n && (chars[j] == " " || chars[j] == "\t") { j += 1 }
        if j + 2 < n && (chars[j] == "`" || chars[j] == "~") {
          let fenceChar = chars[j]
          var fenceLen = 0
          while j + fenceLen < n && chars[j + fenceLen] == fenceChar { fenceLen += 1 }
          if fenceLen >= 3 {
            // Advance through closing fence line or EOF
            var k = j + fenceLen
            while k < n && chars[k] != "\n" { k += 1 }
            if k < n { k += 1 }
            while k < n {
              var lineEnd = k
              while lineEnd < n && chars[lineEnd] != "\n" { lineEnd += 1 }
              var p = k
              while p < lineEnd && (chars[p] == " " || chars[p] == "\t") { p += 1 }
              var run = 0
              while p + run < lineEnd && chars[p + run] == fenceChar { run += 1 }
              let restBlank = (p + run..<lineEnd).allSatisfy { chars[$0] == " " || chars[$0] == "\t" || chars[$0] == "\r" }
              k = lineEnd < n ? lineEnd + 1 : n
              if run >= fenceLen && restBlank { break }
            }
            appendBoth(chars[i..<k])
            i = k
            atLineStart = true
            continue
          }
        }
      }

      // 2. Backslash escape
      if c == "\\", i + 1 < n {
        appendBoth(chars[i..<(i + 2)])
        atLineStart = chars[i + 1] == "\n"
        i += 2
        continue
      }

      // 3. Inline code span (`...` / ``...``)
      if c == "`" {
        var ticks = 1
        while i + ticks < n && chars[i + ticks] == "`" { ticks += 1 }
        var j = i + ticks
        var closed: Int? = nil
        while j < n {
          if chars[j] == "`" {
            var run = 1
            while j + run < n && chars[j + run] == "`" { run += 1 }
            if run == ticks { closed = j + run; break }
            j += run
          } else { j += 1 }
        }
        let end = closed ?? (i + ticks)
        appendBoth(chars[i..<end])
        atLineStart = chars[end - 1] == "\n"
        i = end
        continue
      }

      // 4. LaTeX display ($$...$$) or inline ($...$) math span
      if c == "$", let end = BoardInlineMarkdown.skipMathSpan(chars, from: i) {
        appendBoth(chars[i..<end])
        atLineStart = chars[end - 1] == "\n"
        i = end
        continue
      }

      // 5. Cloze span: {{term}} (no nested braces or newlines)
      if c == "{", i + 1 < n, chars[i + 1] == "{" {
        var j = i + 2
        while j < n && chars[j] != "{" && chars[j] != "}" && chars[j] != "\n" && chars[j] != "\r" {
          j += 1
        }
        if j + 1 < n && chars[j] == "}" && chars[j + 1] == "}" {
          let term = String(chars[(i + 2)..<j]).trimmingCharacters(in: .whitespaces)
          if !term.isEmpty {
            prompt += "[…]"
            answer += "**" + term + "**"
            count += 1
            i = j + 2
            atLineStart = false
            continue
          }
        }
      }

      prompt.append(c)
      answer.append(c)
      atLineStart = (c == "\n")
      i += 1
    }
    guard count > 0 else { return nil }
    return (prompt, answer, count)
  }

  /// Returns exact UTF-16 `(location, length)` spans for every valid `{{term}}` cloze in `text`,
  /// using the same fenced-code, inline-code, escape, and LaTeX math skipping rules as `parse(_:)`.
  public static func utf16Spans(in text: String) -> [(location: Int, length: Int)] {
    guard text.contains("{{") else { return [] }
    let chars = Array(text)
    let n = chars.count
    var utf16At = [Int](repeating: 0, count: n + 1)
    for idx in 0..<n {
      utf16At[idx + 1] = utf16At[idx] + chars[idx].utf16.count
    }
    var spans: [(location: Int, length: Int)] = []
    var i = 0
    var atLineStart = true

    while i < n {
      let c = chars[i]
      if atLineStart {
        var j = i
        while j < n && (chars[j] == " " || chars[j] == "\t") { j += 1 }
        if j + 2 < n && (chars[j] == "`" || chars[j] == "~") {
          let fenceChar = chars[j]
          var fenceLen = 0
          while j + fenceLen < n && chars[j + fenceLen] == fenceChar { fenceLen += 1 }
          if fenceLen >= 3 {
            var k = j + fenceLen
            while k < n && chars[k] != "\n" { k += 1 }
            if k < n { k += 1 }
            while k < n {
              var lineEnd = k
              while lineEnd < n && chars[lineEnd] != "\n" { lineEnd += 1 }
              var p = k
              while p < lineEnd && (chars[p] == " " || chars[p] == "\t") { p += 1 }
              var run = 0
              while p + run < lineEnd && chars[p + run] == fenceChar { run += 1 }
              let restBlank = (p + run..<lineEnd).allSatisfy { chars[$0] == " " || chars[$0] == "\t" || chars[$0] == "\r" }
              k = lineEnd < n ? lineEnd + 1 : n
              if run >= fenceLen && restBlank { break }
            }
            i = k
            atLineStart = true
            continue
          }
        }
      }
      if c == "\\", i + 1 < n {
        atLineStart = chars[i + 1] == "\n"
        i += 2
        continue
      }
      if c == "`" {
        var ticks = 1
        while i + ticks < n && chars[i + ticks] == "`" { ticks += 1 }
        var j = i + ticks
        var closed: Int? = nil
        while j < n {
          if chars[j] == "`" {
            var run = 1
            while j + run < n && chars[j + run] == "`" { run += 1 }
            if run == ticks { closed = j + run; break }
            j += run
          } else { j += 1 }
        }
        let end = closed ?? (i + ticks)
        atLineStart = chars[end - 1] == "\n"
        i = end
        continue
      }
      if c == "$", let end = BoardInlineMarkdown.skipMathSpan(chars, from: i) {
        atLineStart = chars[end - 1] == "\n"
        i = end
        continue
      }
      if c == "{", i + 1 < n, chars[i + 1] == "{" {
        var j = i + 2
        while j < n && chars[j] != "{" && chars[j] != "}" && chars[j] != "\n" && chars[j] != "\r" {
          j += 1
        }
        if j + 1 < n && chars[j] == "}" && chars[j + 1] == "}" {
          let term = String(chars[(i + 2)..<j]).trimmingCharacters(in: .whitespaces)
          if !term.isEmpty {
            let startUTF16 = utf16At[i]
            let endUTF16 = utf16At[j + 2]
            spans.append((location: startUTF16, length: endUTF16 - startUTF16))
            i = j + 2
            atLineStart = false
            continue
          }
        }
      }
      atLineStart = (c == "\n")
      i += 1
    }
    return spans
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

public struct SearchHitRecallTarget: Equatable, Sendable {
  public let canvasID: String
  public let placementID: String
  public let isLocked: Bool

  public var recallID: String { canvasID + ":" + placementID }

  public init(canvasID: String, placementID: String, isLocked: Bool) {
    self.canvasID = canvasID
    self.placementID = placementID
    self.isLocked = isLocked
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

  static func pruneDeletedCanvases(_ db: Database) throws {
    let cards = try recallDeck(db, liveOnly: false)
    guard !cards.isEmpty else { return }
    let canvases = try Set(String.fetchAll(db, sql: "SELECT id FROM canvas_view"))
    let kept = cards.filter { canvases.contains($0.canvasID) }
    if kept.count != cards.count { try saveDeck(db, kept) }
  }

  private static func saveDeck(_ db: Database, _ cards: [RecallCard]) throws {
    let canvases = try Set(String.fetchAll(db, sql: "SELECT id FROM canvas_view"))
    let pruned = cards.filter { canvases.contains($0.canvasID) }
    let json = String(decoding: try JSONEncoder().encode(pruned), as: UTF8.self)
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
    try lockCardForRecall(
      canvasID: canvasID, placementID: placementID,
      customPrompt: customPrompt, customAnswer: customAnswer, now: now
    )
  }

  /// Idempotently locks a card on any board in the Atlas into the Knowledge Locks deck.
  @discardableResult public func lockCardForRecall(
    canvasID targetCanvasID: String,
    placementID: String,
    customPrompt: String? = nil,
    customAnswer: String? = nil,
    now: Date = .now
  ) throws -> RecallCard {
    try canvasDatabase.write { db in
      var cards = try Self.recallDeck(db, liveOnly: false)
      guard let row = try Row.fetchOne(
        db,
        sql: """
          SELECT coalesce(p.turn_id,p.document_id,p.content_id) AS target,
                 CASE WHEN json_type(p.reader_state_json,'$.presentation')='text' THEN p.reader_state_json END AS board
          FROM placement p
          WHERE p.view_id=? AND p.id=?
            AND (p.document_id IS NULL OR EXISTS(SELECT 1 FROM document d WHERE d.id=p.document_id AND d.deleted_at IS NULL))
            AND (p.content_id IS NULL OR EXISTS(SELECT 1 FROM content_node n WHERE n.id=p.content_id AND n.deleted_at IS NULL))
            AND (p.turn_id IS NULL OR EXISTS(SELECT 1 FROM inquiry_turn t JOIN content_node n ON t.question_node_id=n.id WHERE t.id=p.turn_id AND n.deleted_at IS NULL))
          LIMIT 1
          """,
        arguments: [targetCanvasID, placementID]
      ), let target: String = row["target"] else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
      }
      if let existing = cards.first(where: { $0.canvasID == targetCanvasID && $0.placementID == placementID }) {
        return existing
      }
      guard let source = try BoardGraph(db, collectAtlas: true).atlasCards.first(where: {
        $0.wiki.canvasID == targetCanvasID && $0.wiki.cardID == placementID
      }) else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
      }
      let boardPlacement = (row["board"] as String?).flatMap {
        try? JSONDecoder().decode(BoardPlacement.self, from: Data($0.utf8))
      }
      let title = source.rawTitle
      let built = RecallPromptBuilder.build(title: title, body: source.body)
      let card = RecallCard(
        canvasID: targetCanvasID, placementID: placementID, target: target, title: title,
        prompt: customPrompt ?? built.prompt, answer: customAnswer ?? built.answer, clozeSource: built.clozeSource,
        pdfExcerpt: boardPlacement?.pdfExcerptSource, dueAt: now, createdAt: now
      )
      cards.append(card)
      try Self.saveDeck(db, cards)
      return card
    }
  }

  /// Resolves the preferred live board placement (favoring the active board) that backs a search hit,
  /// together with whether that placement is already locked in the Knowledge Locks deck.
  public func recallTarget(for hit: AtlasSearchHit) throws -> SearchHitRecallTarget? {
    guard hit.workspaceID == workspaceID else { return nil }
    return try database.read { db in
      let row: Row?
      switch hit.kind {
      case .content:
        row = try Row.fetchOne(
          db,
          sql: """
            SELECT p.view_id, p.id FROM placement p
            WHERE (p.content_id=? OR p.turn_id IN (SELECT id FROM inquiry_turn WHERE question_node_id=?))
              AND (p.content_id IS NULL OR EXISTS(SELECT 1 FROM content_node n WHERE n.id=p.content_id AND n.deleted_at IS NULL))
              AND (p.turn_id IS NULL OR EXISTS(SELECT 1 FROM inquiry_turn t JOIN content_node n ON t.question_node_id=n.id WHERE t.id=p.turn_id AND n.deleted_at IS NULL))
            ORDER BY CASE WHEN p.view_id=? THEN 0 ELSE 1 END, p.rowid ASC
            LIMIT 1
            """,
          arguments: [hit.objectID, hit.objectID, canvasID]
        )
      case .markdown, .pdf:
        row = try Row.fetchOne(
          db,
          sql: """
            SELECT p.view_id, p.id FROM placement p
            WHERE p.document_id=?
              AND EXISTS(SELECT 1 FROM document d WHERE d.id=p.document_id AND d.deleted_at IS NULL)
            ORDER BY CASE WHEN p.view_id=? THEN 0 ELSE 1 END, p.rowid ASC
            LIMIT 1
            """,
          arguments: [hit.objectID, canvasID]
        )
      default:
        return nil
      }
      guard let row, let viewID: String = row["view_id"], let placementID: String = row["id"] else { return nil }
      let locked = try Self.recallDeck(db, liveOnly: false).contains { $0.canvasID == viewID && $0.placementID == placementID }
      return SearchHitRecallTarget(canvasID: viewID, placementID: placementID, isLocked: locked)
    }
  }

  /// Idempotently locks multiple canvas placements into the Knowledge Locks deck in a single transaction.
  @discardableResult public func lockCardsForRecall(placementIDs: [String], now: Date = .now) throws -> Int {
    guard !placementIDs.isEmpty else { return 0 }
    return try canvasDatabase.write { db in
      var cards = try Self.recallDeck(db, liveOnly: false)
      let existing = Set(cards.map(\.id))
      let entries = Dictionary(uniqueKeysWithValues: try Self.mapEntries(db).map { ($0.id, $0) })
      let sources = Dictionary(
        uniqueKeysWithValues: try BoardGraph(db, collectAtlas: true).atlasCards
          .filter { $0.wiki.canvasID == canvasID }
          .map { ($0.wiki.cardID, $0) }
      )
      var seen = Set<String>()
      var added = 0
      for placementID in placementIDs where seen.insert(placementID).inserted {
        let key = canvasID + ":" + placementID
        guard !existing.contains(key),
              let entry = entries[placementID],
              let source = sources[placementID] else { continue }
        let title = source.rawTitle
        let built = RecallPromptBuilder.build(title: title, body: source.body)
        cards.append(RecallCard(
          canvasID: canvasID, placementID: placementID, target: entry.target, title: title,
          prompt: built.prompt, answer: built.answer, clozeSource: built.clozeSource,
          pdfExcerpt: entry.board?.pdfExcerptSource, dueAt: now, createdAt: now
        ))
        added += 1
      }
      if added > 0 { try Self.saveDeck(db, cards) }
      return added
    }
  }

  /// Returns placement IDs on the current board whose body contains valid `{{cloze}}` spans.
  public func boardClozePlacementIDs(unlockedOnly: Bool = true) throws -> [String] {
    try canvasDatabase.read { db in
      let existing = unlockedOnly ? Set(try Self.recallDeck(db, liveOnly: false).map(\.id)) : []
      let sources = try BoardGraph(db, collectAtlas: true).atlasCards
        .filter { $0.wiki.canvasID == canvasID }
      var ids: [String] = []
      for source in sources {
        let key = canvasID + ":" + source.wiki.cardID
        if unlockedOnly, existing.contains(key) { continue }
        if RecallClozeParse.parse(source.body) != nil {
          ids.append(source.wiki.cardID)
        }
      }
      return ids
    }
  }

  /// Idempotently locks every unlocked card on the current board containing valid `{{cloze}}` spans.
  @discardableResult public func lockAllClozeCardsOnBoard(now: Date = .now) throws -> Int {
    let ids = try boardClozePlacementIDs(unlockedOnly: true)
    return try lockCardsForRecall(placementIDs: ids, now: now)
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

/// Zero-duplication portable deck exporter projecting live `RecallCard` schedules into Markdown study sheets
/// or Anki 2.1+ UTF-8 tab-separated decks (`#separator:tab`, `#html:true`).
public enum RecallDeckExporter {
  public static func markdown(
    cards: [RecallCard],
    title: String = "",
    isChinese: Bool = false,
    asOf now: Date = .now
  ) -> String {
    let stats = RecallStats(cards: cards, asOf: now)
    let heading = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? (isChinese ? "知识锁主动回忆复习单" : "Knowledge Locks Study Sheet")
      : title.trimmingCharacters(in: .whitespacesAndNewlines)
    var lines: [String] = [
      "# \(heading)",
      "",
      isChinese
        ? "> 共 **\(stats.total)** 张 · 待复习 **\(stats.dueNow)** 张 · 已掌握 **\(stats.mastered)** 张"
        : "> **\(stats.total)** cards · **\(stats.dueNow)** due · **\(stats.mastered)** mastered",
      ""
    ]
    let ordered = cards.sorted { ($0.dueAt, $0.id) < ($1.dueAt, $1.id) }
    for (idx, card) in ordered.enumerated() {
      let cleanTitle = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
      let displayTitle = cleanTitle.isEmpty ? "#\(idx + 1)" : cleanTitle
      let isDue = card.dueAt <= now
      let statusBadge = isChinese
        ? (isDue ? "待复习" : "已排期")
        : (isDue ? "Due" : "Scheduled")
      let clozeBadge = card.clozeSource != nil ? (isChinese ? " · 填空" : " · Cloze") : ""
      lines.append("## \(idx + 1). \(displayTitle) (`\(statusBadge)\(clozeBadge)`)")
      lines.append("")
      let prompt = card.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
      if !prompt.isEmpty && prompt != displayTitle {
        lines.append(prompt)
        lines.append("")
      }
      let answer = card.answer.trimmingCharacters(in: .whitespacesAndNewlines)
      if !answer.isEmpty {
        let summaryLabel = isChinese ? "查看参考答案" : "Reveal Answer"
        lines.append("<details>")
        lines.append("<summary>\(summaryLabel)</summary>")
        lines.append("")
        lines.append(answer)
        lines.append("")
        lines.append("</details>")
        lines.append("")
      }
      if !cleanTitle.isEmpty {
        let linkLabel = isChinese ? "来源卡片" : "Source"
        lines.append("— \(linkLabel): [[\(cleanTitle)]]")
        lines.append("")
      }
    }
    return lines.joined(separator: "\n")
  }

  public static func ankiTSV(cards: [RecallCard]) -> String {
    var lines: [String] = [
      "#separator:tab",
      "#html:true",
      "#columns:Front\tBack\tTags"
    ]
    let ordered = cards.sorted { ($0.dueAt, $0.id) < ($1.dueAt, $1.id) }
    for card in ordered {
      let frontRaw = card.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? card.title.trimmingCharacters(in: .whitespacesAndNewlines)
        : card.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
      let backRaw = card.answer.trimmingCharacters(in: .whitespacesAndNewlines)
      let front = escapeAnkiHTML(frontRaw)
      let back = escapeAnkiHTML(backRaw)
      var tags = ["living-atlas"]
      if card.clozeSource != nil { tags.append("cloze") }
      if card.pdfExcerpt != nil { tags.append("pdf-excerpt") }
      lines.append("\(front)\t\(back)\t\(tags.joined(separator: " "))")
    }
    return lines.joined(separator: "\n") + "\n"
  }

  private static func escapeAnkiHTML(_ raw: String) -> String {
    raw
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "\t", with: "    ")
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\n", with: "<br>")
  }
}
