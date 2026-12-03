import Foundation
import Testing
@testable import AtlasCore

struct BoardTagsReportTests {
  private func card(_ id: String, _ names: [String]) -> MapEntry {
    MapEntry(id: id, kind: "content", target: id, x: 0, y: 0, expanded: false,
      standaloneTags: names.map { BoardTag($0, .sage) })
  }

  @Test func emptyAndInternalOnlyBoards() {
    for entries in [[], [card("plain", []), card("private", ["__layout", " internal:cache", " \n"])]] {
      let report = BoardTagsReport(entries: entries)
      #expect(report.isEmpty && !BoardTagsReport.hasTags(in: entries))
      #expect(report.taggedCardCount == 0 && report.uniqueCustomTagCount == 0)
      #expect(report.statusCounts == ["pending": 0, "final": 0, "risk": 0, "cut": 0])
      let markdown = report.markdown(boardTitle: "Survey")
      #expect(markdown.hasSuffix(CoreL10n.BoardTags.empty + "\n"))
      #expect(!markdown.contains("## "))
    }
  }

  @Test func countsLifecycleAliasesOncePerCardAndStatus() {
    let entries = [
      card("a", ["待定", "未定稿", "待确认", " Draft ", "风险"]),
      card("b", ["pending", "RISK"]),
      card("c", ["已确认", "已定稿", "FINALIZED", "confirmed"]),
      card("d", ["final"]), card("e", ["已砍项", "砍项", "CUT"]),
    ]
    let report = BoardTagsReport(entries: entries)
    #expect(BoardTagsReport.hasTags(in: entries))
    #expect(report.taggedCardCount == 5 && report.uniqueCustomTagCount == 0 && !report.isEmpty)
    #expect(report.statusCounts == ["pending": 2, "final": 2, "risk": 2, "cut": 1])
    #expect(!report.markdown(boardTitle: "Survey").contains("## " + CoreL10n.BoardTags.customTags))
  }

  @Test func ranksCustomTagsAndBoundsSortedIDsIndependentlyOfInputOrder() {
    let entries = (0..<60).map { index in
      card(String(format: "%02d", index), ["Shared", "Shared", "internal:index", "__hidden"] +
        (index < 2 ? ["beta", "Alpha", "alpha"] : []))
    }
    let report = BoardTagsReport(entries: entries.reversed())
    #expect(report.taggedCardCount == 60 && report.uniqueCustomTagCount == 4)
    #expect(report.customTags.map(\.name) == ["Shared", "Alpha", "alpha", "beta"])
    #expect(report.customTags.map(\.cardCount) == [60, 2, 2, 2])
    #expect(report.customTags.first?.cardIDs == entries.prefix(50).map(\.id))
    #expect(report.customTags.last?.cardIDs == ["00", "01"])
    #expect(report == BoardTagsReport(entries: entries))
  }

  @Test func markdownFlattensInlineFieldsAndEndsWithOneNewline() {
    typealias Copy = CoreL10n.BoardTags
    let report = BoardTagsReport(entries: [card("a", ["Risk", "Field\r\n notes"]), card("b", ["风险"])])
    let expected = [
      "# " + Copy.title + " — North Coast", Copy.summary(2, 1),
      "## " + Copy.statuses + "\n- " + CoreL10n.Titles.risk + " (2)",
      "## " + Copy.customTags + "\n- #Field notes (1)",
    ].joined(separator: "\n\n") + "\n"
    #expect(report.markdown(boardTitle: " North\n Coast ") == expected)
    let customOnly = BoardTagsReport(entries: [card("a", ["Field"])])
    #expect(!customOnly.markdown(boardTitle: "Survey").contains("## " + Copy.statuses))
  }
}
