import Foundation

public struct BoardTableRow: Identifiable, Equatable, Sendable {
  public let id, target, title, kindLabel: String
  public let regionID, regionTitle, primaryStatus: String?
  public let customTags: [String]
  public let linkCount, unresolvedReviewCount, wordCount: Int
  public let isSynthesis, hasPDFSource, isRecallDue: Bool
}

public enum BoardTableSort: String, CaseIterable, Identifiable, Sendable {
  case title, status, region, links, reviews, words
  public var id: String { rawValue }
}

public enum BoardKanbanGrouping: String, CaseIterable, Identifiable, Sendable {
  case byStatus, byRegion
  public var id: String { rawValue }
}

public struct BoardKanbanColumn: Identifiable, Equatable, Sendable {
  public let id, title: String
  public let grouping: BoardKanbanGrouping
  public let statusName, regionID: String?
  public let rows: [BoardTableRow]
}

public enum BoardTableProjection {
  public static let statuses = ["待定", "核心", "风险", "已定稿", "砍项"].compactMap { name in
    BoardTag.statuses.first { $0.name == name }
  }

  private static func canonical(_ name: String) -> String {
    if BoardTag.pendingStatuses.contains(name) { return "待定" }
    if BoardTag.finalizedStatuses.contains(name) { return "已定稿" }
    return name
  }

  public static func rows(entries: [MapEntry], regions: [CanvasRegion], cards: [String: BoardCard],
                          linkCounts: [String: Int], marks: [BoardReviewMark], title: (MapEntry) -> String,
                          body: (MapEntry) -> String, dueRecallCardIDs: Set<String> = []) -> [BoardTableRow] {
    let names = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0.title) })
    let reviews = marks.reduce(into: [String: Int]()) { if !$1.resolved { $0[$1.targetID, default: 0] += 1 } }
    let labels = CoreL10n.Synthesis(language: nil)
    return entries.map { entry in
      let card = cards[entry.target]
      let text = card?.body ?? body(entry)
      var words = 0
      text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) {
        _, _, _, _ in words += 1
      }
      let excerpt = entry.board?.pdfExcerptSource != nil
      let synthesis = entry.board?.synthesisMeta != nil
      let kind: String
      if excerpt { kind = CoreL10n.Table.excerpt }
      else if synthesis { kind = CoreL10n.Table.synthesis }
      else if entry.page != nil || entry.board?.anchor?.page != nil { kind = "PDF" }
      else if entry.kind == "turn" { kind = labels.turn }
      else if entry.kind == "document" { kind = labels.document }
      else { kind = entry.board?.presentation == .stickyNote ? labels.sticky : labels.note }
      return BoardTableRow(id: entry.id, target: entry.target, title: card?.title ?? title(entry), kindLabel: kind,
        regionID: entry.regionID, regionTitle: entry.regionID.flatMap { names[$0] },
        primaryStatus: entry.primaryStatusTag.map { canonical($0.name) },
        customTags: entry.placementTags.filter { !$0.isStatus }.map(\.name),
        linkCount: linkCounts[entry.id] ?? 0, unresolvedReviewCount: reviews[entry.id] ?? 0, wordCount: words,
        isSynthesis: synthesis, hasPDFSource: excerpt || entry.page != nil || entry.board?.anchor?.page != nil,
        isRecallDue: dueRecallCardIDs.contains(entry.id))
    }
  }

  /// Builds table projection rows directly from an `AtlasStore` (scoped to `store.canvasID`)
  /// so headless CLI/MCP and the live Table/Kanban lens share the exact same projection engine.
  public static func rows(in store: AtlasStore, asOf: Date = .now) throws -> [BoardTableRow] {
    let snapshot = try store.atlasMap()
    let regions = try store.canvasRegions()
    let cards = try store.boardCards()
    let marks = try store.boardReviewMarks(viewID: store.canvasID)
    let dueRecallIDs = Set(
      ((try? store.recallCards()) ?? [])
        .filter { $0.canvasID == store.canvasID && $0.dueAt <= asOf }
        .map(\.placementID)
    )
    let writings = Dictionary(
      ((try? store.writings()) ?? []).map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    var webPages = [String: FrozenWebPage]()
    for entry in snapshot.entries where entry.kind == "document" && writings[entry.target] == nil {
      if let page = try? store.frozenWeb(document: entry.target) {
        webPages[entry.target] = page
      }
    }
    let endpoint = Dictionary(snapshot.entries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
    var linkCounts = [String: Int]()
    var counted = Set<String>()
    for edge in snapshot.edges {
      guard let (from, to) = edge.entrances(defaults: endpoint) else { continue }
      if edge.relationKind != nil && counted.insert(edge.id).inserted {
        linkCounts[from.id, default: 0] += 1
        if to.id != from.id { linkCounts[to.id, default: 0] += 1 }
      }
    }
    return rows(
      entries: snapshot.entries,
      regions: regions,
      cards: cards,
      linkCounts: linkCounts,
      marks: marks,
      title: { entry in
        cards[entry.target]?.title
          ?? webPages[entry.target]?.title
          ?? writings[entry.target]?.displayTitle
          ?? entry.id
      },
      body: { entry in
        cards[entry.target]?.body
          ?? webPages[entry.target]?.body
          ?? writings[entry.target]?.draft
          ?? ""
      },
      dueRecallCardIDs: dueRecallIDs
    )
  }

  public static func filterAndSort(_ rows: [BoardTableRow], query: String, statusFilter: String?, tagFilter: String?,
                                   sort: BoardTableSort, ascending: Bool) -> [BoardTableRow] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let filtered = rows.filter { row in
      if let statusFilter, canonical(statusFilter) != (row.primaryStatus ?? "") { return false }
      if let tagFilter, !row.customTags.contains(where: { $0.caseInsensitiveCompare(tagFilter) == .orderedSame }) { return false }
      if needle.isEmpty { return true }
      let status = row.primaryStatus ?? ""
      return ([row.title, row.regionTitle ?? "", row.kindLabel, status, BoardTag(status, .sage).displayName] + row.customTags)
        .contains { $0.localizedCaseInsensitiveContains(needle) }
    }
    func rank(_ row: BoardTableRow) -> Int {
      statuses.firstIndex { $0.name == row.primaryStatus } ?? statuses.count
    }
    func before(_ a: BoardTableRow, _ b: BoardTableRow) -> Bool {
      switch sort {
      case .status where rank(a) != rank(b): return rank(a) < rank(b)
      case .region where (a.regionTitle ?? "") != (b.regionTitle ?? ""): return (a.regionTitle ?? "") < (b.regionTitle ?? "")
      case .links where a.linkCount != b.linkCount: return a.linkCount < b.linkCount
      case .reviews where a.unresolvedReviewCount != b.unresolvedReviewCount: return a.unresolvedReviewCount < b.unresolvedReviewCount
      case .words where a.wordCount != b.wordCount: return a.wordCount < b.wordCount
      default: return (a.title.lowercased(), a.id) < (b.title.lowercased(), b.id)
      }
    }
    return filtered.sorted { ascending ? before($0, $1) : before($1, $0) }
  }

  public static func kanbanColumns(from rows: [BoardTableRow], regions: [CanvasRegion], grouping: BoardKanbanGrouping,
                                   unclassifiedLabel: String) -> [BoardKanbanColumn] {
    let status = grouping == .byStatus
    let keys = status ? statuses.map { ($0.name, $0.displayName) } : regions.sorted {
      ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id)
    }.map { ($0.id, $0.title) }
    let valid = Set(keys.map(\.0))
    let groups = Dictionary(grouping: rows) { row -> String in
      let key = (status ? row.primaryStatus : row.regionID) ?? ""
      return valid.contains(key) ? key : ""
    }
    return (keys + [("", unclassifiedLabel)]).map { key, title in
      BoardKanbanColumn(id: grouping.rawValue + "." + key, title: title, grouping: grouping,
        statusName: status && !key.isEmpty ? key : nil, regionID: !status && !key.isEmpty ? key : nil,
        rows: groups[key] ?? [])
    }
  }

  /// Renders the currently filtered & sorted table projection into a GFM Markdown table
  /// preserving `[[WikiLink]]` card references and safe pipe/newline escaping.
  public static func markdownTable(_ rows: [BoardTableRow], isChinese: Bool = false) -> String {
    func escapeCell(_ s: String) -> String {
      s.replacingOccurrences(of: "\r\n", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "|", with: "\\|")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let headers = isChinese
      ? ["标题", "分组", "状态", "标签", "连接", "批注", "字数"]
      : ["Title", "Region", "Status", "Tags", "Links", "Reviews", "Words"]
    var lines = [
      "| " + headers.joined(separator: " | ") + " |",
      "| --- | --- | --- | --- | ---: | ---: | ---: |"
    ]
    for row in rows {
      let cleanTitle = escapeCell(row.title)
      let linkedTitle = cleanTitle.isEmpty ? "—" : "[[\(cleanTitle)]]"
      let region = escapeCell(row.regionTitle ?? "—")
      let statusLabel = row.primaryStatus.map { name in
        escapeCell(BoardTag.statuses.first { $0.name == name }?.displayName ?? name)
      } ?? "—"
      let tags = row.customTags.isEmpty ? "—" : escapeCell(row.customTags.map { "#\($0)" }.joined(separator: " "))
      lines.append("| \(linkedTitle) | \(region) | \(statusLabel) | \(tags) | \(row.linkCount) | \(row.unresolvedReviewCount) | \(row.wordCount) |")
    }
    return lines.joined(separator: "\n") + "\n"
  }

  /// Renders the currently filtered & sorted table projection into RFC 4180 UTF-8 CSV.
  public static func csv(_ rows: [BoardTableRow], isChinese: Bool = false) -> String {
    func escapeField(_ s: String) -> String {
      let clean = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
      if clean.contains(",") || clean.contains("\"") || clean.contains("\n") {
        return "\"" + clean.replacingOccurrences(of: "\"", with: "\"\"") + "\""
      }
      return clean
    }
    let headers = isChinese
      ? ["标题", "分组", "状态", "标签", "连接", "批注", "字数", "待复习"]
      : ["Title", "Region", "Status", "Tags", "Links", "Reviews", "Words", "RecallDue"]
    var lines = [headers.map(escapeField).joined(separator: ",")]
    for row in rows {
      let statusLabel = row.primaryStatus.map { name in
        BoardTag.statuses.first { $0.name == name }?.displayName ?? name
      } ?? ""
      let fields = [
        row.title,
        row.regionTitle ?? "",
        statusLabel,
        row.customTags.joined(separator: "; "),
        String(row.linkCount),
        String(row.unresolvedReviewCount),
        String(row.wordCount),
        row.isRecallDue ? "true" : "false"
      ]
      lines.append(fields.map(escapeField).joined(separator: ","))
    }
    return lines.joined(separator: "\n") + "\n"
  }
}
