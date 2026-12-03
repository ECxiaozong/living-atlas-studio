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
      var disclosure = BoardOutlineDisclosure()
      #expect(disclosure.move(.left, from: .card("loose"), in: board, filter: .init()) == nil)
      #expect(disclosure.move(.left, from: .region("north"), in: board, filter: .init()) == nil)
      #expect(disclosure.move(.right, from: .region("north"), in: board, filter: .init()) == nil)
      #expect(disclosure.collapsed.isEmpty)
    }
  }

  @Test func treeArrowsFoldAndMoveWithinTheSelectedRegion() {
    let board = outline()
    let parent = BoardOutline.Item.region("Source readings")
    let first = BoardOutline.Item.card("Survey methods")
    let second = BoardOutline.Item.card("Seasonal records")
    let filter = OutlineFilter()
    var disclosure = BoardOutlineDisclosure(collapsed: ["Field observations"])

    #expect(disclosure.move(.left, from: parent, in: board, filter: filter) == parent)
    #expect(disclosure.collapsed == ["Field observations", "Source readings"])
    #expect(board.visibleItems(collapsing: disclosure.collapsed) == [.region("Field observations"), parent])
    #expect(disclosure.move(.left, from: parent, in: board, filter: filter) == nil)
    #expect(disclosure.move(.left, from: first, in: board, filter: filter) == nil)
    #expect(disclosure.move(.right, from: parent, in: board, filter: filter) == parent)
    #expect(disclosure.collapsed == ["Field observations"])
    #expect(board.visibleItems(collapsing: disclosure.collapsed) == [.region("Field observations"), parent, first, second])
    #expect(disclosure.move(.right, from: parent, in: board, filter: filter) == first)
    #expect(disclosure.move(.right, from: first, in: board, filter: filter) == nil)
    #expect(disclosure.move(.left, from: first, in: board, filter: filter) == parent)
    #expect(disclosure.move(.left, from: second, in: board, filter: filter) == parent)
    #expect(disclosure.collapsed == ["Field observations"])
  }

  @Test func treeArrowsLeaveFilterEditingAndForcedExpansionAlone() {
    let board = outline()
    let filters = [OutlineFilter(query: "Survey"), OutlineFilter(query: " "),
                   OutlineFilter(onlyWithOpenReviews: true)]
    for filter in filters {
      let visible = board.filtered(by: filter.query, onlyWithOpenReviews: filter.onlyWithOpenReviews)
      var disclosure = BoardOutlineDisclosure(collapsed: ["Source readings"])
      for item in visible.visibleItems(collapsing: disclosure.effectiveCollapsed(for: filter)) {
        #expect(disclosure.move(.left, from: item, in: visible, filter: filter) == nil)
        #expect(disclosure.move(.right, from: item, in: visible, filter: filter) == nil)
      }
      #expect(disclosure.collapsed == ["Source readings"])
    }
  }

  @Test func regionMarkdownKeepsDirectCardsInOutlineOrderAndEscapesLabels() throws {
    let region = CanvasRegion(id: "north", viewID: "atlas", title: " North *bank* #\n [survey] ", topicID: nil,
      parentID: nil, frame: .zero, collapsed: false, revision: 1)
    let child = CanvasRegion(id: "child", viewID: "atlas", title: "Detail", topicID: nil,
      parentID: region.id, frame: .zero, collapsed: false, revision: 1)
    let tags = [BoardTag("field_*", .sage), BoardTag("[a|b]\n<raw>&", .ochre), BoardTag("path\\name", .slate)]
    let entries = [
      MapEntry(id: "second", kind: "content", target: "b", topic: region.id, x: 5, y: 1, expanded: false),
      MapEntry(id: "nested", kind: "content", target: "c", topic: child.id, x: 0, y: 0, expanded: false),
      MapEntry(id: "first", kind: "content", target: "a", topic: region.id, x: 1, y: 1, expanded: false,
        standaloneTags: tags),
      MapEntry(id: "loose", kind: "content", target: "d", x: 0, y: 0, expanded: false)
    ]
    let board = BoardOutline(regions: [region, child], entries: entries, reviewMarks: []) {
      $0.id == "first" ? " Notes [A]\r\n`draft` " : $0.id
    }
    let section = try #require(board.sections.first { $0.regionID == region.id })
    let bodies = ["first": " \n**Raw Markdown**\n\n~~~swift\n  let n = 1\n~~~\n ",
      "second": " \n\t ", "nested": "Do not include nested text", "loose": "Do not include loose text"]
    let expected = ##"""
      # North \*bank\* \# \[survey\]

      ## Notes \[A\] \`draft\`

      **Tags:** field\_\*, \[a\|b\] \<raw\>\&, path\\name

      **Raw Markdown**

      ~~~swift
        let n = 1
      ~~~

      ## second
      """## + "\n"
    #expect(section.regionMarkdown(bodies: bodies, language: "en-US") == expected)
    #expect(section.regionMarkdown(bodies: bodies, language: "zh-Hans") ==
      expected.replacingOccurrences(of: "**Tags:**", with: "**标签：**"))
  }

  @Test func regionCopyUsesTheFormatterAndReportsWriteFailure() throws {
    let section = try #require(outline().sections.first)
    let bodies = ["Riverbank transect": "Field notes", "Wetland species": "Species list"]
    var writes: [String] = []
    #expect(section.copyRegionMarkdown(language: "en", loadCardBodies: { bodies }) {
      writes.append($0)
      return true
    })
    #expect(writes == ["""
      # Field observations

      ## Riverbank transect

      Field notes

      ## Wetland species

      Species list
      """ + "\n"])
    #expect(!section.copyRegionMarkdown(language: "en", loadCardBodies: { bodies }) { _ in false })
    #expect(!section.copyRegionMarkdown(language: "en", loadCardBodies: { throw CocoaError(.fileReadUnknown) }) {
      writes.append($0)
      return true
    })
    #expect(writes.count == 1)
  }

  @Test func emptyRegionsAndLooseCardsProduceNoCopy() throws {
    let region = CanvasRegion(id: "empty", viewID: "atlas", title: "Empty", topicID: nil,
      parentID: nil, frame: .zero, collapsed: false, revision: 1)
    let loose = MapEntry(id: "loose", kind: "content", target: "note", x: 0, y: 0, expanded: false)
    let board = BoardOutline(regions: [region], entries: [loose], reviewMarks: []) { $0.id }
    try #require(board.sections.count == 2)
    for section in board.sections {
      #expect(section.regionMarkdown(bodies: ["loose": "Outside"], language: "en").isEmpty)
      #expect(!section.copyRegionMarkdown(language: "en", loadCardBodies: {
        Issue.record("Copy has no region cards to load")
        return [:]
      }) { _ in
        Issue.record("Copy has no region Markdown to write")
        return true
      })
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_RENDER_PREVIEWS"] == "1"))
  func renderLightAndDarkPreviews() async throws {
    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build")
    for scheme in [ColorScheme.light, .dark] {
      let name = scheme == .light ? "light" : "dark"
      let view = BoardOutlineSheet(outline: outline(), boardTitle: nil, jump: { _ in }, tour: { _ in },
        close: {}, loadCardBodies: { [:] }, disclosure: .init(collapsed: ["Source readings"]))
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
      #expect(bitmap.pixelsWide >= 520 && bitmap.pixelsHigh >= 340)
      try png.write(to: directory.appendingPathComponent("w26-outline-\(name).png"), options: .atomic)
    }
  }
}
