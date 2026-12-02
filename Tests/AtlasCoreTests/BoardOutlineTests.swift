import Foundation
import Testing
@testable import AtlasCore

struct BoardOutlineTests {
  private func region(_ id: String, _ title: String, x: Int, y: Int, parent: String? = nil) -> CanvasRegion {
    .init(id: id, viewID: "canvas", title: title, topicID: nil, parentID: parent,
      frame: CGRect(x: x, y: y, width: 400, height: 300), collapsed: true, revision: 1)
  }

  private func card(_ id: String, _ region: String?, x: Double = 0, y: Double = 0,
                    tags: [BoardTag] = [], standalone: Bool = false) -> MapEntry {
    var board = BoardPlacement(presentation: .standard)
    board.tags = tags
    return MapEntry(id: id, kind: "content", target: "shared-content", topic: region, x: x, y: y,
      expanded: false, board: standalone ? nil : board, standaloneTags: standalone ? tags : nil)
  }

  private func mark(_ id: String, on target: String, resolved: Bool = false) -> BoardReviewMark {
    .init(id: id, targetID: target, targetTitle: "", regionTitle: nil, kind: .todo, note: "",
      resolved: resolved, createdAt: "2026-01-01")
  }

  @Test func visualOrderAndExactMembershipSurviveOverlapsAndCollapsedAncestors() {
    let regions = [region("south", "South", x: -50, y: 10), region("east", "East", x: 5, y: 0, parent: "west"),
      region("west", "West", x: -10, y: 0), region("also-east", "Empty", x: 5, y: 0)]
    let entries = [card("bottom", "west", x: -10, y: 30), card("right", "west", x: 5),
      card("b", "west"), card("a", "west"), card("nested", "east"),
      card("orphan", "deleted", y: 10), card("loose", nil)]
    let outline = BoardOutline(regions: regions, entries: entries, reviewMarks: []) { $0.id }
    #expect(outline.sections.map(\.regionID) == ["west", "also-east", "east", "south", nil])
    #expect(outline.sections.map { $0.cards.map(\.id) } ==
      [["a", "b", "right", "bottom"], [], ["nested"], [], ["loose", "orphan"]])
    #expect(outline.sections.last?.title == CoreL10n.Outline.looseCards)
    #expect(outline.navigableItems == [.region("west"), .card("a"), .card("b"), .card("right"),
      .card("bottom"), .region("also-east"), .region("east"), .card("nested"), .region("south"),
      .card("loose"), .card("orphan")])
    let permuted = BoardOutline(regions: regions.reversed(), entries: entries.reversed(), reviewMarks: []) { $0.id }
    #expect(permuted == outline)
  }

  @Test func reviewsFollowPlacementsAndIncludeRegionMarks() {
    let entries = [card("a", "r"), card("b", "r"), card("c", nil)]
    let marks = [mark("1", on: "a"), mark("2", on: "a"), mark("3", on: "b"),
      mark("4", on: "b", resolved: true), mark("5", on: "r"), mark("6", on: "r", resolved: true),
      mark("7", on: "c"), mark("8", on: "shared-content"), mark("9", on: "other-board")]
    let outline = BoardOutline(regions: [region("r", "Zone", x: 0, y: 0)], entries: entries, reviewMarks: marks) { $0.id }
    #expect(outline.sections.map(\.openReviewCount) == [4, 1])
    #expect(outline.sections.flatMap(\.cards).map(\.openReviewCount) == [2, 1, 1])
    #expect(outline.filtered(by: "b").sections.first?.openReviewCount == 2)
  }

  @Test func filtersRegionTitlesCardTitlesAndTagsInBothScripts() throws {
    let regions = [region("field", "Field 记录", x: 0, y: 0), region("lake", "Lake", x: 2, y: 0)]
    let entries = [card("a", "field", tags: [.init("石英", .ochre), .init("待定", .ochre), .init("风险", .terracotta)]),
      card("b", "field"), card("c", "lake", tags: [.init("Fieldwork", .slate)], standalone: true),
      card("d", nil, tags: [.init("石英", .ochre)])]
    let titles = ["a": "Rock Sample", "b": "河床样本", "c": "Water", "d": "Loose Note"]
    let outline = BoardOutline(regions: regions, entries: entries, reviewMarks: []) { titles[$0.id]! }
    #expect(outline.filtered(by: "  fIeLD ").navigableItems ==
      [.region("field"), .card("a"), .card("b"), .region("lake"), .card("c")])
    #expect(outline.filtered(by: "记录").navigableItems == [.region("field"), .card("a"), .card("b")])
    #expect(outline.filtered(by: "sAmP").navigableItems == [.region("field"), .card("a")])
    #expect(outline.filtered(by: "床样").navigableItems == [.region("field"), .card("b")])
    #expect(outline.filtered(by: "石英").navigableItems == [.region("field"), .card("a"), .card("d")])
    #expect(outline.filtered(by: "DWoRk").navigableItems == [.region("lake"), .card("c")])
    #expect(outline.filtered(by: CoreL10n.Outline.looseCards).navigableItems == [.card("d")])
    let first = try #require(outline.sections.first?.cards.first)
    #expect(first.title == "Rock Sample")
    #expect(first.tags == ["石英", "待定", "风险"])
    #expect(first.status?.color == .terracotta)
    #expect(outline.filtered(by: " \n ") == outline)
    #expect(outline.filtered(by: "no matches").sections.isEmpty)
  }

  @Test func emptyAndLooseOnlyBoardsHaveNoSyntheticDestination() {
    let empty = BoardOutline(regions: [], entries: [], reviewMarks: [mark("1", on: "gone")]) { $0.id }
    #expect(empty.sections.isEmpty)
    #expect(empty.filtered(by: "r").navigableItems.isEmpty)
    let loose = BoardOutline(regions: [], entries: [card("solo", nil)], reviewMarks: []) { $0.id }
    #expect(loose.sections.count == 1)
    #expect(loose.navigableItems == [.card("solo")])
    let regionOnly = BoardOutline(regions: [region("r", "Empty", x: 0, y: 0)], entries: [], reviewMarks: []) { $0.id }
    #expect(regionOnly.filtered(by: "empty").navigableItems == [.region("r")])
  }
}
