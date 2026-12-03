import Foundation

public struct BoardTagsReport: Codable, Equatable, Sendable {
  public struct CustomTag: Codable, Equatable, Sendable {
    public let name: String
    public let cardCount: Int
    public let cardIDs: [String]
  }

  public let statusCounts: [String: Int]
  public let customTags: [CustomTag]
  public let taggedCardCount: Int
  public let uniqueCustomTagCount: Int
  public let isEmpty: Bool

  package enum Status: String, CaseIterable, Sendable {
    case pending, final, risk, cut

    package init?(name: String) {
      let normalized = BoardTag.statusPill(forCell: name)?.name ?? name.lowercased()
      if BoardTag.pendingStatuses.contains(normalized) { self = .pending }
      else if BoardTag.finalizedStatuses.contains(normalized) { self = .final }
      else {
        switch normalized {
        case "draft", "needs confirmation": self = .pending
        case "confirmed", "approved", "final": self = .final
        case "风险": self = .risk
        case "砍项", "已砍项": self = .cut
        default: return nil
        }
      }
    }

    var label: String {
      switch self {
      case .pending: CoreL10n.Titles.pending
      case .final: CoreL10n.Titles.approved
      case .risk: CoreL10n.Titles.risk
      case .cut: CoreL10n.Tag.cut
      }
    }
  }

  private static func visibleName(_ tag: BoardTag) -> String? {
    let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !name.hasPrefix("__"), !name.lowercased().hasPrefix("internal:") else { return nil }
    return name
  }

  package static func statuses(on entry: MapEntry) -> Set<Status> {
    Set(entry.placementTags.compactMap { Status(name: $0.name) })
  }

  package static func hasTags(in entries: [MapEntry]) -> Bool {
    entries.contains { $0.placementTags.contains { visibleName($0) != nil } }
  }

  public init(entries: [MapEntry]) {
    var counts = Dictionary(uniqueKeysWithValues: Status.allCases.map { ($0.rawValue, 0) })
    var cardsByTag: [String: [String]] = [:]
    var tagged = 0
    for entry in entries {
      let names = Set(entry.placementTags.compactMap(Self.visibleName))
      guard !names.isEmpty else { continue }
      tagged += 1
      var statuses: Set<Status> = []
      for name in names {
        if let status = Status(name: name) { statuses.insert(status) }
        else { cardsByTag[name, default: []].append(entry.id) }
      }
      for status in statuses { counts[status.rawValue, default: 0] += 1 }
    }
    statusCounts = counts
    customTags = cardsByTag.map { name, ids in
      CustomTag(name: name, cardCount: ids.count, cardIDs: Array(ids.sorted().prefix(50)))
    }.sorted { lhs, rhs in
      if lhs.cardCount != rhs.cardCount { return lhs.cardCount > rhs.cardCount }
      let order = lhs.name.caseInsensitiveCompare(rhs.name)
      return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
    }
    taggedCardCount = tagged
    uniqueCustomTagCount = customTags.count
    isEmpty = tagged == 0
  }

  public func markdown(boardTitle: String) -> String {
    typealias Copy = CoreL10n.BoardTags
    var blocks = ["# " + Copy.title + " — " + BoardInlineMarkdown.oneLine(boardTitle),
                  Copy.summary(taggedCardCount, uniqueCustomTagCount)]
    let statuses = Status.allCases.compactMap { status -> String? in
      guard let count = statusCounts[status.rawValue], count > 0 else { return nil }
      return "- \(status.label) (\(count))"
    }
    if !statuses.isEmpty { blocks.append((["## " + Copy.statuses] + statuses).joined(separator: "\n")) }
    if !customTags.isEmpty {
      let bullets = customTags.map { "- #\(BoardInlineMarkdown.oneLine($0.name)) (\($0.cardCount))" }
      blocks.append((["## " + Copy.customTags] + bullets).joined(separator: "\n"))
    }
    if isEmpty { blocks.append(Copy.empty) }
    return blocks.joined(separator: "\n\n") + "\n"
  }
}

extension AtlasStore {
  package func boardTags(boardID: String? = nil) throws -> (report: BoardTagsReport, title: String) {
    try database.read { db in
      let scope = try BoardReportScope.destination(db, requested: boardID)
      return try CanvasScope.$id.withValue(scope.canvasID) {
        var entries = try Self.mapEntries(db)
        if scope.boardID != nil {
          let regions = try Self.canvasRegions(db, viewID: scope.canvasID)
          entries = try scope.members(db, regions: regions, tree: CanvasRegionTree(regions), entries: entries).entries
        }
        return (BoardTagsReport(entries: entries), scope.title)
      }
    }
  }
}
