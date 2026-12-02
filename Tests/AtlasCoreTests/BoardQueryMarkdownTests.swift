@testable import AtlasCore
import AtlasIPC
import Testing

struct BoardQueryMarkdownTests {
  private typealias Copy = CoreL10n.BoardQuery

  @Test func emptySearchShowsQueryCountAndEmptyMessage() {
    let output = BoardQueryMarkdown.renderSearch(query: "Field\r\n notes", results: [])
    #expect(output == "# " + Copy.search("Field notes") + "\n\n" + Copy.matches(0)
      + "\n\n" + CoreL10n.Errors.当前范围没有匹配结果 + "\n")
  }

  @Test func searchKeepsRankAndFlattensEachBullet() {
    let results: [AgentValue] = [
      .object(["title": .string(" Field\nnotes "), "kind": .string("pdf"),
               "text": .string(" first line\r\n\n  second line \u{2028} last ")]),
      .object(["title": .string("Appendix"), "kind": .string("markdown"), "text": .string(" \n ")]),
    ]
    let expected = "# " + Copy.search("field") + "\n\n" + Copy.matches(2)
      + "\n\n- Field notes · PDF — first line second line last\n- Appendix · Markdown\n"
    for _ in 0..<2 {
      #expect(BoardQueryMarkdown.renderSearch(query: "field", results: results) == expected)
    }
  }

  @Test func emptyCanvasListShowsTotalAndEmptyMessage() {
    #expect(BoardQueryMarkdown.renderCanvases([]) == "# " + Copy.canvases + "\n\n" + Copy.total(0)
      + "\n\n" + Copy.noCanvases + "\n")
  }

  @Test func canvasListPreservesOrderAndMarksActiveAndDefaultIndependently() {
    let canvases = [
      AtlasCanvasView(id: "atlas", title: "Field\n notes", cardCount: 1, regionCount: 0, order: 0),
      AtlasCanvasView(id: "appendix", title: "Appendix", cardCount: 0, regionCount: 0, order: 1),
      AtlasCanvasView(id: "archive", title: "Archive", cardCount: 0, regionCount: 0, order: 2),
    ]
    let expected = "# " + Copy.canvases + "\n\n" + Copy.total(3) + "\n\n- Field notes · "
      + Copy.defaultCanvas + "\n- Appendix · " + Copy.active + "\n- Archive\n"
    for _ in 0..<2 {
      #expect(BoardQueryMarkdown.renderCanvases(canvases, activeID: "appendix") == expected)
    }
    #expect(BoardQueryMarkdown.renderCanvases(canvases, activeID: "atlas")
      .contains("- Field notes · " + Copy.active + " · " + Copy.defaultCanvas + "\n"))
  }
}
