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

  public func filtered(by query: String) -> Self {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return self }
    func matches(_ value: String) -> Bool {
      value.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil
    }
    return Self(sections: sections.compactMap { section in
      if matches(section.title) { return section }
      var result = section
      result.cards = section.cards.filter { card in
        matches(card.title) || card.placementTags.contains { matches($0.name) || matches($0.displayName) }
      }
      return result.cards.isEmpty ? nil : result
    })
  }
}
