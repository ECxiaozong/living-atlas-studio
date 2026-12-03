import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct BoardOutlineSheetTests {
  private func outline() -> BoardOutline {
    let regions = ["Field observations", "Source readings"].enumerated().map { index, title in
      CanvasRegion(id: title, viewID: "atlas", title: title, topicID: nil, parentID: nil,
        frame: CGRect(x: 0, y: index * 300, width: 400, height: 300), collapsed: false, revision: 1)
    }
    let titles = ["Riverbank transect", "Wetland species", "Survey methods", "Seasonal records"]
    let entries = titles.enumerated().map { index, title in
      MapEntry(id: title, kind: "content", target: title, topic: regions[index / 2].id,
        x: 0, y: Double(index), expanded: false)
    }
    let mark = BoardReviewMark(id: "review", targetID: titles[2], targetTitle: titles[2],
      regionTitle: nil, kind: .question, note: "", resolved: false, createdAt: "2026-01-01")
    return BoardOutline(regions: regions, entries: entries, reviewMarks: [mark]) { $0.id }
  }

  @Test func filteringRevealsMatchesAndRestoresVisibleKeyboardOrder() {
    let board = outline()
    var disclosure = BoardOutlineDisclosure()
    #expect(OutlineFilter().showsBulkToggle(in: board))
    disclosure.toggle("Source readings")
    let folded: [BoardOutline.Item] = [.region("Field observations"), .card("Riverbank transect"),
      .card("Wetland species"), .region("Source readings")]
    func visible(_ filter: OutlineFilter) -> [BoardOutline.Item] {
      board.filtered(by: filter.query, onlyWithOpenReviews: filter.onlyWithOpenReviews)
        .visibleItems(collapsing: disclosure.effectiveCollapsed(for: filter))
    }
    #expect(visible(.init()) == folded)
    for filter in [OutlineFilter(query: " Survey "), OutlineFilter(onlyWithOpenReviews: true),
                   OutlineFilter(query: "survey", onlyWithOpenReviews: true)] {
      #expect(!filter.showsBulkToggle(in: board))
      #expect(visible(filter) == [.region("Source readings"), .card("Survey methods")])
      #expect(visible(.init(query: " \n")) == folded)
    }
    disclosure.toggleAll(in: board)
    #expect(disclosure.allCollapsed(in: board))
    #expect(visible(.init()) == [.region("Field observations"), .region("Source readings")])
    disclosure.toggleAll(in: board)
    #expect(visible(.init()) == board.navigableItems)
    disclosure.toggle("Source readings")
    disclosure.toggle("Source readings")
    #expect(visible(.init()) == board.navigableItems)
  }

  @Test func looseCardsStayVisibleAndDoNotCountAsARegion() {
    let region = CanvasRegion(id: "north", viewID: "atlas", title: "North", topicID: nil,
      parentID: nil, frame: .zero, collapsed: false, revision: 1)
    let loose = MapEntry(id: "loose", kind: "content", target: "note", x: 0, y: 0, expanded: false)
    for regions in [[], [region]] {
      let board = BoardOutline(regions: regions, entries: [loose], reviewMarks: []) { $0.id }
      #expect(!OutlineFilter().showsBulkToggle(in: board))
      #expect(board.visibleItems(collapsing: ["north", "outline.loose"]) == board.navigableItems)
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_OUTLINE_PREVIEWS"] == "1"))
  func renderLightAndDarkPreviews() async throws {
    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build")
    for scheme in [ColorScheme.light, .dark] {
      let name = scheme == .light ? "light" : "dark"
      let view = BoardOutlineSheet(outline: outline(), boardTitle: nil, jump: { _ in }, tour: { _ in },
        close: {}, disclosure: .init(collapsed: ["Source readings"]))
        .frame(width: 520, height: 340).environment(\.colorScheme, scheme)
      let host = NSHostingView(rootView: view)
      let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 340),
        styleMask: [.borderless], backing: .buffered, defer: false)
      window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
      window.isReleasedWhenClosed = false
      window.contentView = host
      defer { window.contentView = nil; window.close() }
      window.orderFront(nil)
      try await Task.sleep(for: .milliseconds(250))
      host.layoutSubtreeIfNeeded()
      let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: directory.appendingPathComponent("w19-outline-\(name).png"), options: .atomic)
    }
  }
}
