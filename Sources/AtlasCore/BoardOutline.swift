import AtlasIPC
import Foundation

public struct BoardOutlineCard: Identifiable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let status: BoardTag?
  public let openReviewCount: Int
  fileprivate let placementTags: [BoardTag]
  public var tags: [String] { placementTags.map(\.name) }
}

public struct BoardOutlineSection: Identifiable, Equatable, Sendable {
  public let id: String
  public let regionID: String?
  public let title: String
  public fileprivate(set) var cards: [BoardOutlineCard]
  fileprivate let regionReviews: Int
  public var openReviewCount: Int {
    cards.reduce(regionReviews) { $0 + $1.openReviewCount }
  }
}

public struct BoardOutline: Equatable, Sendable {
  public enum Item: Hashable, Sendable {
    case region(String), card(String)
  }

  public let sections: [BoardOutlineSection]
  public let navigableItems: [Item]
  public var totalRegionCount: Int { sections.lazy.filter { $0.regionID != nil }.count }
  public var totalCardCount: Int { sections.reduce(0) { $0 + $1.cards.count } }
  public var totalOpenReviewCount: Int { sections.reduce(0) { $0 + $1.openReviewCount } }

  private init(sections: [BoardOutlineSection]) {
    self.sections = sections
    navigableItems = sections.flatMap { section in
      (section.regionID.map { [Item.region($0)] } ?? []) + section.cards.map { .card($0.id) }
    }
  }

  /// Membership and review targets are placement-based, even when two cards share content.
  public init(regions: [CanvasRegion], entries: [MapEntry], reviewMarks: [BoardReviewMark],
              title: (MapEntry) -> String) {
    let counts = reviewMarks.reduce(into: [String: Int]()) { counts, mark in
      if !mark.resolved { counts[mark.targetID, default: 0] += 1 }
    }
    let ids = Set(regions.map(\.id))
    var members: [String?: [BoardOutlineCard]] = [:]
    for entry in entries.sorted(by: { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }) {
      let region = entry.regionID.flatMap { ids.contains($0) ? $0 : nil }
      members[region, default: []].append(.init(id: entry.id, title: title(entry),
        status: entry.primaryStatusTag, openReviewCount: counts[entry.id, default: 0],
        placementTags: entry.placementTags))
    }
    var sections = regions.sorted {
      ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id)
    }.map { region in
      BoardOutlineSection(id: region.id, regionID: region.id, title: region.title,
        cards: members[region.id] ?? [], regionReviews: counts[region.id, default: 0])
    }
    if let loose = members[nil] {
      var id = "outline.loose"
      while ids.contains(id) { id += "." }
      sections.append(.init(id: id, regionID: nil, title: CoreL10n.Outline.looseCards,
        cards: loose, regionReviews: 0))
    }
    self.init(sections: sections)
  }

  public func filtered(by query: String, onlyWithOpenReviews: Bool = false, onlyCardIDs: Set<String>? = nil) -> Self {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty || onlyWithOpenReviews || onlyCardIDs != nil else { return self }
    func matches(_ value: String) -> Bool {
      value.range(of: term, options: AtlasQueryHighlight.matchOptions) != nil
    }
    return Self(sections: sections.compactMap { section in
      let sectionMatches = term.isEmpty || (section.regionID != nil && matches(section.title))
      if sectionMatches && !onlyWithOpenReviews && onlyCardIDs == nil { return section }
      var result = section
      result.cards = section.cards.filter { card in
        guard !onlyWithOpenReviews || card.openReviewCount > 0 else { return false }
        if let onlyCardIDs, !onlyCardIDs.contains(card.id) { return false }
        return sectionMatches || matches(card.title) || card.placementTags.contains { matches($0.name) || matches($0.displayName) }
      }
      return !result.cards.isEmpty || (onlyCardIDs == nil && sectionMatches && section.regionReviews > 0) ? result : nil
    })
  }
}

extension AtlasStore {
  package func boardOutline() throws -> BoardOutline {
    try canvasDatabase.read { db in
      let entries = try Self.mapEntries(db)
      let cards = try Self.boardSnapshotCards(db, entries: entries, fullText: false)
      return try BoardOutline(regions: Self.canvasRegions(db, viewID: canvasID), entries: entries,
        reviewMarks: Self.boardReviewMarks(db)) { entry in
          guard let card = cards[entry.target] else { return CoreL10n.Titles.未命名内容 }
          if entry.board != nil { return BoardOutline.title(for: card) }
          if let page = entry.page { return card.title + " · " + page.caption }
          return card.title
        }
    }
  }
}

extension BoardOutline {
  public func markdown(boardTitle: String? = nil) -> String {
    typealias Copy = CoreL10n.Outline
    func withReviews(_ text: String, _ count: Int) -> String {
      count > 0 ? text + " · " + Copy.reviews(count) : text
    }

    let title = BoardInlineMarkdown.oneLine(boardTitle ?? "")
    var blocks = ["# " + (title.isEmpty ? Copy.title : title),
      withReviews(Copy.counts(totalRegionCount, totalCardCount), totalOpenReviewCount)]
    if sections.isEmpty { blocks.append(Copy.empty) }
    for section in sections {
      let heading = BoardInlineMarkdown.oneLine(section.title)
      let loose = heading.isEmpty && section.regionID == nil
      blocks.append("## " + withReviews(loose ? Copy.looseCards : heading, section.openReviewCount))
      let bullets = section.cards.map { card in
        let fields = [card.title, card.status?.displayName].compactMap { $0.map(BoardInlineMarkdown.oneLine) }
        return "- " + withReviews(fields.filter { !$0.isEmpty }.joined(separator: " · "), card.openReviewCount)
      }
      if !bullets.isEmpty { blocks.append(bullets.joined(separator: "\n")) }
    }
    return blocks.joined(separator: "\n\n") + "\n"
  }

  public static func title(for card: BoardCard) -> String {
    BoardInlineMarkdown.plainText(BoardReadingText(title: card.title, body: card.body).title)
  }

  var agentValue: AgentValue {
    let sectionsJSON = sections.map { section -> AgentValue in
      let cards = section.cards.map { card -> AgentValue in
        .object(["id": .string(card.id), "title": .string(card.title),
          "status": card.status.map { .string($0.name) } ?? .null,
          "openReviewCount": .number(Double(card.openReviewCount)), "tags": .list(card.tags.map(AgentValue.string))])
      }
      return .object(["id": .string(section.id), "regionId": section.regionID.map(AgentValue.string) ?? .null,
        "title": .string(section.title), "openReviewCount": .number(Double(section.openReviewCount)), "cards": .list(cards)])
    }
    return .object(["regionCount": .number(Double(totalRegionCount)), "cardCount": .number(Double(totalCardCount)),
      "openReviewCount": .number(Double(totalOpenReviewCount)), "sections": .list(sectionsJSON)])
  }
}
