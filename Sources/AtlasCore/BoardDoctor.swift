import Foundation
import GRDB

public struct BoardHealthReport: Codable, Equatable, Sendable {
  public struct StatusCounts: Codable, Equatable, Sendable {
    public fileprivate(set) var total = 0
    public fileprivate(set) var core = 0
    public fileprivate(set) var finalized = 0
    public fileprivate(set) var pending = 0
    public fileprivate(set) var risk = 0
    public fileprivate(set) var cut = 0
    public fileprivate(set) var noStatus = 0
  }

  public struct Card: Codable, Equatable, Identifiable, Sendable {
    public let id, title: String
    public let regionTitle: String?
    public let tags: [BoardTag]

    public var decisionTags: [BoardTag] {
      tags.filter { tag in
        BoardTag.pendingStatuses.contains(tag.name) || BoardTag.finalizedStatuses.contains(tag.name) || tag.name == "风险"
      }
    }
  }

  public let canvasID, title: String
  public let boardID: String?
  public let statusCounts: StatusCounts
  public let pendingAndRiskCards: [Card]
  public let unresolvedMarks: [BoardReviewMark]
  public let sketchAnnotations: [BoardSketchAnnotation]
  public let findings: [BoardHealthFinding]
}

public struct BoardHealthFinding: Codable, Equatable, Identifiable, Sendable {
  public enum Kind: String, Codable, Sendable {
    case overlappingCards, emptyRegion, ungroupedStickyNote, ungroupedCard
    case missingWidgetPlugin, missingWidgetFile, missingMediaFile, orphanedMark
  }

  public struct Target: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case card, region }
    public let kind: Kind
    public let id: String
  }

  public let kind: Kind
  public let title: String
  public let target: Target?
  public let otherCard: BoardHealthReport.Card?
  public let pluginID, file, markID, message: String?
  public var id: String {
    [kind.rawValue, target?.id, otherCard?.id, markID, kind == .missingMediaFile ? file : nil].compactMap { $0 }.joined(separator: "/")
  }

  fileprivate init(_ kind: Kind, title: String, target: Target? = nil, otherCard: BoardHealthReport.Card? = nil,
                   pluginID: String? = nil, file: String? = nil, markID: String? = nil, message: String? = nil) {
    self.kind = kind
    self.title = title
    self.target = target
    self.otherCard = otherCard
    self.pluginID = pluginID
    self.file = file
    self.markID = markID
    self.message = message
  }
}

struct BoardReportScope {
  let canvasID, title: String
  let boardID: String?

  static func destination(_ db: Database, requested: String?) throws -> Self {
    let canvas = try requested ?? AtlasStore.activeCanvasID(db)
    if let title = try String.fetchOne(db, sql: "SELECT title FROM canvas_view WHERE id=? AND id<>'reading'",
                                      arguments: [canvas]) {
      return Self(canvasID: canvas, title: title, boardID: nil)
    }
    guard let requested, let row = try Row.fetchOne(db, sql: """
      SELECT c.id, coalesce(json_extract(s.value_json,'$'),c.title) AS title
      FROM placement p JOIN canvas_view c ON c.id=p.view_id
      LEFT JOIN workspace_settings s ON s.key=?
      WHERE c.id<>'reading' AND json_extract(p.reader_state_json,'$.board_id')=?
      ORDER BY p.rowid LIMIT 1
      """, arguments: ["board.title." + requested, requested]) else {
      throw AtlasStoreError.invalid(CoreL10n.BoardDoctor.boardUnavailable)
    }
    return Self(canvasID: row["id"], title: row["title"], boardID: requested)
  }

  func members(_ db: Database, regions: [CanvasRegion], tree: CanvasRegionTree, entries: [MapEntry]) throws
    -> (regions: [CanvasRegion], entries: [MapEntry]) {
    guard let boardID else { return (regions, entries) }
    let roots = Set(try BoardSpatialLayout.groups(db, board: boardID).map(\.id))
    return (regions.filter { tree.belongsToSelection($0.id, selected: roots) }, entries.filter { entry in
      if let owner = entry.board?.boardID { return owner == boardID }
      return tree.belongsToSelection(entry.regionID, selected: roots)
    })
  }
}

package struct BoardReviewSnapshot: Sendable {
  package let report: BoardHealthReport
  package let regionCount: Int
  package let marks: [BoardReviewMark]
  package let missingMarkIDs: Set<String>
  package let readingStats: BoardReadingStats
  package let statusCounts: [BoardTagsReport.Status: Int]
}

public enum BoardDoctor {
  private struct Inspection {
    let report: BoardHealthReport
    let entries: [MapEntry]
    let cards: [String: BoardCard]
    let regionCount: Int
    let marks: [BoardReviewMark]
    let missingMarkIDs: Set<String>
  }

  /// A named canvas or imported board can be selected by ID. By default the whole active canvas is checked.
  public static func inspect(_ store: AtlasStore, boardID: String? = nil,
                             pluginsDirectory: URL = LocalPluginRegistry.defaultDirectory) throws -> BoardHealthReport {
    try inspection(store, boardID: boardID, pluginsDirectory: pluginsDirectory, includeResolved: false).report
  }

  package static func reviewSnapshot(_ store: AtlasStore) throws -> BoardReviewSnapshot {
    let board = try inspection(store, boardID: store.canvasID, pluginsDirectory: LocalPluginRegistry.defaultDirectory,
                               includeResolved: true)
    var counts: [BoardTagsReport.Status: Int] = [:]
    for entry in board.entries {
      for status in BoardTagsReport.statuses(on: entry) { counts[status, default: 0] += 1 }
    }
    let reading = BoardReadingStats(cardBodies: board.entries.lazy.compactMap { board.cards[$0.target]?.body })
    return .init(report: board.report, regionCount: board.regionCount, marks: board.marks,
                 missingMarkIDs: board.missingMarkIDs, readingStats: reading, statusCounts: counts)
  }

  private static func inspection(_ store: AtlasStore, boardID: String?, pluginsDirectory: URL,
                                 includeResolved: Bool) throws -> Inspection {
    let installed = Set(LocalPluginRegistry.discoverWidgets(in: pluginsDirectory).map(\.id))
    return try store.database.read { db in
      let scope = try BoardReportScope.destination(db, requested: boardID)
      return try CanvasScope.$id.withValue(scope.canvasID) {
        try diagnose(db, scope: scope, workspace: store.directory, installed: installed, includeResolved: includeResolved)
      }
    }
  }

  private static func diagnose(_ db: Database, scope: BoardReportScope, workspace: URL,
                               installed: Set<String>, includeResolved: Bool) throws -> Inspection {
    let allEntries = try AtlasStore.mapEntries(db)
    let allRegions = try AtlasStore.canvasRegions(db, viewID: scope.canvasID)
    let tree = CanvasRegionTree(allRegions)
    let (regions, entries) = try scope.members(db, regions: allRegions, tree: tree, entries: allEntries)
    let regionIDs = Set(regions.map(\.id))
    let entryIDs = Set(entries.map(\.id))
    let liveIDs = Set(allEntries.map(\.id)).union(allRegions.map(\.id))
    let cardText = try AtlasStore.boardSnapshotCards(db, entries: allEntries, fullText: true)

    var counts = BoardHealthReport.StatusCounts()
    var decisions: [BoardHealthReport.Card] = []
    var findings: [BoardHealthFinding] = []
    var geometry: [(card: BoardHealthReport.Card, frame: CGRect)] = []
    var occupiedRegions: Set<String> = []
    for entry in entries.sorted(by: { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }) {
      let content = cardText[entry.target]
      let card = BoardHealthReport.Card(id: entry.id, title: content?.title ?? CoreL10n.Titles.未命名内容,
        regionTitle: entry.regionID.flatMap { tree.regions[$0]?.title }, tags: entry.board?.tags ?? [])
      let names = Set(card.tags.map(\.name))
      let pending = !BoardTag.pendingStatuses.isDisjoint(with: names)
      let risk = names.contains("风险")
      counts.total += 1
      if pending { counts.pending += 1 }
      if risk { counts.risk += 1 }
      if !BoardTag.finalizedStatuses.isDisjoint(with: names) { counts.finalized += 1 }
      if names.contains("核心") { counts.core += 1 }
      if names.contains("砍项") { counts.cut += 1 }
      if !card.tags.contains(where: \.isStatus) { counts.noStatus += 1 }
      if pending || risk { decisions.append(card) }

      let frame = CanvasFootprint.displayed(entry)
      geometry.append((card, frame))
      let target = BoardHealthFinding.Target(kind: .card, id: card.id)
      let center = CGPoint(x: frame.midX, y: frame.midY)
      let containingRegion = entry.regionID.flatMap { tree.regions[$0] } ?? allRegions.lazy
        .filter { $0.frame.contains(center) }
        .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
      // The module heading names the group. It does not count as group content.
      if entry.board?.role != .module {
        var parent = containingRegion?.id
        while let id = parent, let region = tree.regions[id], occupiedRegions.insert(id).inserted {
          parent = region.parentID
        }
      }
      if containingRegion == nil {
        let kind: BoardHealthFinding.Kind = entry.board?.presentation == .stickyNote ? .ungroupedStickyNote : .ungroupedCard
        findings.append(.init(kind, title: card.title, target: target))
      }
      if let media = entry.board?.media {
        var missing: Set<String> = []
        if availableMediaURL(for: media, workspaceRoot: workspace) == nil {
          missing.insert(media.source)
        }
        if let poster = media.poster {
          let url: URL?
          if let hash = media.posterAssetHash,
             try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM asset WHERE sha256=? AND media_type LIKE 'image/%')",
               arguments: [hash]) == true {
            url = workspace.appendingPathComponent("assets/\(hash.prefix(2))/\(hash)")
          } else {
            url = BoardMediaDescriptor.resolveLocalFile(poster, workspaceRoot: workspace)
          }
          if url?.isRegularFile != true { missing.insert(poster) }
        }
        for file in missing.sorted() {
          findings.append(.init(.missingMediaFile, title: card.title, target: target, file: file,
            message: CoreL10n.Media.missingFile(file)))
        }
      }
      if let widget = content.flatMap({ BoardWidgetDescriptor.extract(from: $0.body).descriptor }) {
        if !installed.contains(widget.pluginID) {
          findings.append(.init(.missingWidgetPlugin, title: card.title, target: target, pluginID: widget.pluginID))
        }
        if let file = widget.file {
          let url = widget.resolvedFile(in: workspace)
          if url?.isRegularFile != true {
            findings.append(.init(.missingWidgetFile, title: card.title, target: target,
                                  pluginID: widget.pluginID, file: file))
          }
        }
      }
    }
    let sorted = geometry.sorted { ($0.frame.minX, $0.card.id) < ($1.frame.minX, $1.card.id) }
    for (index, item) in sorted.enumerated() {
      for peer in sorted.dropFirst(index + 1) {
        guard peer.frame.minX < item.frame.maxX else { break }
        let overlap = item.frame.intersection(peer.frame)
        if overlap.width > 0 && overlap.height > 0 {
          findings.append(.init(.overlappingCards, title: item.card.title, target: .init(kind: .card, id: item.card.id),
                                otherCard: peer.card))
        }
      }
    }
    for region in regions where !occupiedRegions.contains(region.id) && !regionIDs.contains(region.parentID ?? "") {
      findings.append(.init(.emptyRegion, title: region.title, target: .init(kind: .region, id: region.id)))
    }

    var marks: [BoardReviewMark] = []
    var missingMarkIDs = Set<String>()
    for mark in try AtlasStore.boardReviewMarks(db) where includeResolved || !mark.resolved {
      if entryIDs.contains(mark.targetID) || regionIDs.contains(mark.targetID) {
        marks.append(mark)
      } else if !liveIDs.contains(mark.targetID),
                try missingTargetBelongs(db, mark: mark, scope: scope, regions: regionIDs, tree: tree) {
        marks.append(mark)
        missingMarkIDs.insert(mark.id)
        if !mark.resolved { findings.append(.init(.orphanedMark, title: mark.targetTitle, markID: mark.id)) }
      }
    }
    let sketches = try AtlasStore.canvasSketches(db).filter(\.isValid)
    let blackboard = try BlackboardSettings.read(db, scope.canvasID).enabled
    let annotations = BoardMarkdownSpecExporter.sketchAnnotations(sketches: sketches, entries: allEntries,
      regions: allRegions, cards: cardText, preciseCoordinates: true).filter { annotation in
        // Coordinate axes and point names are drawing labels, not review
        // stickers. Keep the original text in the drawing and full export.
        (!blackboard || !isGeometryLabel(annotation.text)) && (scope.boardID == nil || (annotation.targetCardID.map(entryIDs.contains)
          ?? (annotation.regionID.map(regionIDs.contains) == true)))
      }
    let report = BoardHealthReport(canvasID: scope.canvasID, title: scope.title, boardID: scope.boardID,
      statusCounts: counts, pendingAndRiskCards: decisions, unresolvedMarks: marks.filter { !$0.resolved },
      sketchAnnotations: annotations, findings: findings)
    return .init(report: report, entries: entries, cards: cardText, regionCount: regions.count,
                 marks: marks, missingMarkIDs: missingMarkIDs)
  }

  static func isGeometryLabel(_ text: String) -> Bool {
    let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return token.wholeMatch(of: #/[A-Za-zΑ-Ωα-ω](?:[′″'\u{2019}]{1,2}|_?[0-9₀-₉]{1,2})?/#) != nil
  }

  private static func missingTargetBelongs(_ db: Database, mark: BoardReviewMark, scope: BoardReportScope,
                                           regions: Set<String>, tree: CanvasRegionTree) throws -> Bool {
    if let target = try AtlasStore.boardReviewTarget(db, mark.targetID) {
      // The placement can still exist when its underlying content has been deleted.
      return target.canvasID == scope.canvasID && (scope.boardID == nil || target.boardID == scope.boardID)
    }
    // Recover scope for marks written before they stored it and for targets moved before removal.
    let prior = try Row.fetchOne(db, sql: """
      SELECT json_extract(before_json,'$.view_id') AS canvas,
        json_extract(json_extract(before_json,'$.reader_state_json'),'$.board_id') AS board,
        json_extract(before_json,'$.parent_region_id') AS parent
      FROM change_operation
      WHERE target_id=? AND target_kind IN ('placement','region')
        AND after_json IS NULL AND json_type(before_json,'$.view_id')='text'
      ORDER BY rowid DESC LIMIT 1
      """, arguments: [mark.targetID])
    let canvas = (prior?["canvas"] as String?) ?? mark.canvasID
    guard canvas == scope.canvasID else { return false }
    guard let requested = scope.boardID else { return true }
    if let board: String = prior?["board"] { return board == requested }
    if let parent: String = prior?["parent"], tree.regions[parent] != nil { return regions.contains(parent) }
    return mark.canvasID == canvas && mark.boardID == requested
  }
}

private extension URL {
  var isRegularFile: Bool {
    (try? resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
  }
}
