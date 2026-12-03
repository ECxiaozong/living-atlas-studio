import AtlasCore
import Foundation
import Testing

@testable import LivingAtlas

@MainActor @Suite(.serialized) struct BoardCommandPaletteTests {
  @Test(arguments: ["en", "zh-Hans"])
  func fullBoardMarkdownMatchesBilingualTitlesAndKeywords(language: String) {
    var copied = false
    let item = CanvasCommandPalette.fullBoardMarkdownItem(language: language) { copied = true }
    #expect(item.group == .command)
    #expect(item.title == (language == "en" ? "Copy Full Board Markdown" : "复制整板 Markdown"))
    #expect(item.subtitle == (language == "en" ? "Includes every card on the current board" : "包含当前画板的所有卡片"))
    for query in ["", "Copy Full Board Markdown", "复制整板 Markdown", "markdown", "export", "整板", "导出", "markdown 导出"] {
      #expect(CanvasCommandPalette.matchingItems([item], query: query).map(\.id) == ["cmd.copy-full-board-markdown"], "Query \(query)")
    }
    #expect(CanvasCommandPalette.matchingItems([item], query: "PDF").isEmpty)
    item.run()
    #expect(copied)
  }

  @Test func fullBoardMarkdownCopiesTheExportAndShowsConfirmation() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let body = "## Tide observations\n\n- Read the gauge\n- 校对潮位\n\n```text\n1.24 m\n```"
    let grouped = try store.addBoardNote(at: CGPoint(x: 140, y: 130), body: body, exact: true)
    try store.editBoardCard(grouped, title: "Gauge notes", body: body, tags: [.init("待定", .ochre)])
    _ = try store.createMapRegion(title: "Coast", frame: CGRect(x: 100, y: 80, width: 500, height: 450),
      placementIDs: [grouped.id])
    _ = try store.addBoardNote(at: CGPoint(x: 1000, y: 150), body: "Independent observation", exact: true)
    _ = try store.addBoardReviewMark(targetID: grouped.id, kind: .todo, note: "Confirm the next reading.")
    let other = store.canvas(try store.createCanvasView(title: "Other board").id)
    _ = try other.addBoardNote(at: .zero, body: "Separate board material", exact: true)

    let exported = f.root.appendingPathComponent("Board.md")
    _ = try BoardMarkdownSpecExporter.export(store: store, to: exported)
    let reference = try String(contentsOf: exported, encoding: .utf8)
    #expect(reference.contains("1.24 m") && reference.contains("Independent observation") &&
      reference.contains("Confirm the next reading.") && !reference.contains("Separate board material"))

    let overview = MapOverview(s: f.session, store: store)
    var clipboard: String?
    var toast: String?
    let items = overview.commandPaletteItems { text, notice in
      clipboard = text
      toast = notice
    }
    let matches = CanvasCommandPalette.matchingItems(items, query: "copy full board markdown")
    #expect(matches.map(\.id) == ["cmd.copy-full-board-markdown"])
    try #require(matches.first).run()
    for _ in 0..<100 where clipboard == nil { try await Task.sleep(for: .milliseconds(20)) }
    let actual = try #require(clipboard)
    // Each export records its own generation time.
    func withoutTimestamp(_ markdown: String) -> String {
      markdown.replacingOccurrences(of: #"(?m)^exported_at: [^\n]+"#, with: "exported_at:", options: .regularExpression)
    }
    #expect(withoutTimestamp(actual) == withoutTimestamp(reference))
    #expect(toast == AtlasL10n.Share.copiedFullBoardMarkdown)
    #expect(toast == "Copied full board Markdown" || toast == "已复制整板 Markdown")
  }
}
