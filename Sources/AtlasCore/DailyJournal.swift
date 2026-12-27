import Foundation

public struct InboxDayBucket: Identifiable, Equatable, Sendable {
  public let id: String
  public let date: Date
  public let count, intensity: Int
}

public enum GlobalInboxTimeline {
  public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
  }

  public static func buckets(for notes: [GlobalInboxNote], days: Int = 30, now: Date = .now,
                             calendar: Calendar = .current) -> [InboxDayBucket] {
    guard days > 0 else { return [] }
    let today = calendar.startOfDay(for: now)
    var counts: [Date: Int] = [:]
    for note in notes {
      if let date = GlobalInboxStore.date(note.createdAt) {
        counts[calendar.startOfDay(for: date), default: 0] += 1
      }
    }
    return (1-days...0).compactMap { offset in
      guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
      let date = calendar.startOfDay(for: day)
      let count = counts[date, default: 0]
      return .init(id: dayKey(for: date, calendar: calendar), date: date, count: count,
        intensity: count < 2 ? count : count < 4 ? 2 : 3)
    }
  }

  public static func notes(in notes: [GlobalInboxNote], onDayKey key: String,
                           calendar: Calendar = .current) -> [GlobalInboxNote] {
    notes.filter { note in
      GlobalInboxStore.date(note.createdAt).map { dayKey(for: $0, calendar: calendar) == key } ?? false
    }
  }
}

public enum DailyJournalBuilder {
  public static func title(for date: Date = .now, calendar: Calendar = .current) -> String {
    GlobalInboxTimeline.dayKey(for: date, calendar: calendar)
  }

  fileprivate static func marker(_ id: String) -> String { "<!-- inbox:\(id) -->" }

  public static func captureLine(for note: GlobalInboxNote, calendar: Calendar = .current) -> String {
    let time = GlobalInboxStore.date(note.createdAt).map {
      String(format: "%02d:%02d", calendar.component(.hour, from: $0), calendar.component(.minute, from: $0))
    } ?? "--:--"
    let excerpt = note.body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let body = excerpt.isEmpty ? note.cardTitle : String(excerpt.prefix(240)) + (excerpt.count > 240 ? "…" : "")
    let tags = note.tags.map { " #" + $0 }.joined()
    return "- \(time) · \(body)\(tags) \(marker(note.id))"
  }

  fileprivate static func fresh(_ captures: [GlobalInboxNote], date: Date, calendar: Calendar,
                                body: String) -> [GlobalInboxNote] {
    var seen = Set<String>()
    return GlobalInboxTimeline.notes(in: captures, onDayKey: title(for: date, calendar: calendar), calendar: calendar)
      .filter { seen.insert($0.id).inserted && !body.contains(marker($0.id)) }
      .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
  }

  public static func initialMarkdown(date: Date, captures: [GlobalInboxNote], isChinese: Bool,
                                     calendar: Calendar = .current, dueRecallCards: [RecallCard] = [],
                                     currentCanvasID: String? = nil, canvasTitles: [String: String] = [:]) -> String {
    let text = CoreL10n.Journal(isChinese: isChinese)
    let lines = fresh(captures, date: date, calendar: calendar, body: "")
      .map { captureLine(for: $0, calendar: calendar) }.joined(separator: "\n")
    let journal = "## \(text.focus)\n\n- [ ] \n\n## \(text.captures)\n\n\(lines)\n\n## \(text.reflections)\n\n"
    guard !dueRecallCards.isEmpty else { return journal }
    let links = dueRecallCards.prefix(5).map { card -> String in
      if let currentCanvasID, card.canvasID != currentCanvasID,
        let board = canvasTitles[card.canvasID]?.trimmingCharacters(in: .whitespacesAndNewlines),
        !board.isEmpty, !board.contains("/")
      {
        let cleanTitle = BoardInlineMarkdown.oneLine(card.title)
          .replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
          .replacingOccurrences(of: "|", with: "｜")
        if !cleanTitle.isEmpty { return "- [[\(board)/\(cleanTitle)|\(cleanTitle)]]" }
      }
      return "- " + BoardInlineMarkdown.wikiLink(title: card.title, fallback: card.placementID)
    }
    return journal + "## " + text.due + "\n\n" + links.joined(separator: "\n") + "\n"
  }
}

public struct DailyJournalPreview: Equatable, Sendable {
  public let dateKey: String
  public let canvasID: String
  public let existingCardID: String?
  public let captureCount: Int
  public let dueRecallCount: Int
  public let markdown: String
}

extension AtlasStore {
  /// Read-only preview of a day's Daily Journal (reusing the existing journal card if present,
  /// or assembling fresh Markdown with that day's inbox captures and cross-board due Knowledge Locks).
  public func previewDailyJournal(date: Date = .now, captures: [GlobalInboxNote] = [], isChinese: Bool,
                                  calendar: Calendar = .current) throws -> DailyJournalPreview {
    let dateKey = DailyJournalBuilder.title(for: date, calendar: calendar)
    let text = CoreL10n.Journal(isChinese: isChinese)
    return try canvasDatabase.read { db in
      let cards = try Self.boardCards(db)
      let entries = try Self.mapEntries(db)
      let tags = [text.tag, CoreL10n.Journal(isChinese: !isChinese).tag]
      let existing = entries.first { $0.board?.journalDate == dateKey } ?? entries.first { entry in
        guard let board = entry.board, board.journalDate == nil, let name = cards[entry.target]?.title else { return false }
        return name.hasPrefix(dateKey) && board.tags.contains { tags.contains($0.name) }
      }
      let dueCards = try Self.dueLocks(db, date)
      let dayCaptures = GlobalInboxTimeline.notes(in: captures, onDayKey: dateKey, calendar: calendar)
      if let existing, let existingBody = cards[existing.target]?.body {
        return DailyJournalPreview(
          dateKey: dateKey,
          canvasID: canvasID,
          existingCardID: existing.id,
          captureCount: dayCaptures.count,
          dueRecallCount: dueCards.count,
          markdown: "# \(cards[existing.target]?.title ?? dateKey)\n\n" + existingBody
        )
      }
      let boardTitles = Dictionary(uniqueKeysWithValues: try Self.canvasViews(db).map { ($0.id, $0.title) })
      let body = DailyJournalBuilder.initialMarkdown(
        date: date,
        captures: dayCaptures,
        isChinese: isChinese,
        calendar: calendar,
        dueRecallCards: dueCards,
        currentCanvasID: canvasID,
        canvasTitles: boardTitles
      )
      return DailyJournalPreview(
        dateKey: dateKey,
        canvasID: canvasID,
        existingCardID: nil,
        captureCount: dayCaptures.count,
        dueRecallCount: dueCards.count,
        markdown: "# \(dateKey)\n\n" + body
      )
    }
  }

  public func openOrCreateDailyJournal(date: Date = .now, captures: [GlobalInboxNote] = [], isChinese: Bool,
                                       at point: CGPoint? = nil, calendar: Calendar = .current) throws
    -> (entry: MapEntry, created: Bool, appendedCount: Int) {
    let title = DailyJournalBuilder.title(for: date, calendar: calendar)
    let text = CoreL10n.Journal(isChinese: isChinese)
    return try canvasDatabase.write { db in
      let cards = try Self.boardCards(db)
      let entries = try Self.mapEntries(db)
      let tags = [text.tag, CoreL10n.Journal(isChinese: !isChinese).tag]
      let existing = entries.first { $0.board?.journalDate == title } ?? entries.first { entry in
        guard let board = entry.board, board.journalDate == nil, let name = cards[entry.target]?.title else { return false }
        return name.hasPrefix(title) && board.tags.contains { tags.contains($0.name) }
      }
      var body = existing.flatMap { cards[$0.target]?.body } ?? ""
      let fresh = DailyJournalBuilder.fresh(captures, date: date, calendar: calendar, body: body)
      if let existing {
        guard !fresh.isEmpty else { return (existing, false, 0) }
        let lines = fresh.map { DailyJournalBuilder.captureLine(for: $0, calendar: calendar) }.joined(separator: "\n")
        // Keep the original language and any edits to the reflection section.
        let headings = [text, CoreL10n.Journal(isChinese: !isChinese)].map { "\n## " + $0.reflections }
        if let section = headings.compactMap({ body.range(of: $0) }).first {
          let prefix = body[..<section.lowerBound]
          body.insert(contentsOf: (prefix.hasSuffix("\n") ? "" : "\n") + lines + "\n", at: section.lowerBound)
        } else {
          body += "\n\n" + lines
        }
        let (edits, grew) = try Self.boardCardEdits(db, entry: existing, title: cards[existing.target]?.title ?? title, body: body, tags: nil)
        try saveRegionBatch(db, edits, title: text.batch) {
          try Self.canvasNudge(db, cards: grew ? [existing.id] : [])
        }
        return (existing, false, fresh.count)
      }
      let boardTitles = Dictionary(uniqueKeysWithValues: try Self.canvasViews(db).map { ($0.id, $0.title) })
      body = DailyJournalBuilder.initialMarkdown(date: date, captures: fresh, isChinese: isChinese, calendar: calendar,
        dueRecallCards: try Self.dueLocks(db, date), currentCanvasID: canvasID, canvasTitles: boardTitles)
      var meta = BoardPlacement(presentation: .standard)
      meta.journalDate = title
      meta.role = .note
      meta.tags = [BoardTag(text.tag, .sage)]
      meta.pinnedByUser = true
      let size = BoardReadingText(title: title, body: body).size(for: .note, tags: meta.tags)
      let center = point ?? .zero
      guard center.x.isFinite, center.y.isFinite else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.invalidPosition) }
      let entry = try Self.addManualBoardEntry(db, meta: meta, title: title, body: body,
        at: CGPoint(x: center.x - size.width/2, y: center.y - size.height/2), size: size, label: text.batch)
      return (entry, true, fresh.count)
    }
  }
}
