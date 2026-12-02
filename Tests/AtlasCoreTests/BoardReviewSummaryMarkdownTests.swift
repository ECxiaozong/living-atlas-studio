import Foundation
import Testing
@testable import AtlasCore

struct BoardReviewSummaryMarkdownTests {
  private typealias Copy = CoreL10n.ReviewSummary

  @Test func emptyReportUsesFallbackTitleAndHealthySections() {
    let report = BoardHealthReport(canvasID: "canvas", title: "  \n\t", boardID: nil, statusCounts: .init(),
      pendingAndRiskCards: [], unresolvedMarks: [], sketchAnnotations: [], findings: [])

    let expected = """
      # \(Copy.title)

      \(Copy.counts(0, 0, 0, 0))

      ## \(Copy.decisions)

      \(Copy.noDecisions)

      ## \(Copy.openReviews)

      \(Copy.noReviews)

      ## \(Copy.health)

      \(Copy.healthy)
      """
    #expect(BoardReviewSummaryMarkdown.render(report) == expected + "\n")
  }

  @Test func populatedReportPreservesOrderAndIncludesDecisionReviewAndFindingDetails() throws {
    let report = try populatedReport()
    let markdown = BoardReviewSummaryMarkdown.render(report)
    let counts = CoreL10n.language == "en" ? "Finalized 4 · Pending 2 · Risk 1 · Cut 3" : "已定稿 4 · 待定 2 · 风险 1 · 砍项 3"
    let expected = """
      # Field notes

      \(counts)

      ## \(Copy.decisions)

      - Page sizes · Print · \(BoardTag("待定", .ochre).displayName)
      - Cover stock · \(BoardTag("风险", .terracotta).displayName)

      ## \(Copy.openReviews)

      - Check margins before printing · Page sizes · \(BoardReviewMark.Kind.todo.label)
      - Try heavier paper

      ## \(Copy.health)

      - \(Copy.finding(.missingWidgetFile)) · Print preview · proof · proof.json
      """
    #expect(markdown == expected + "\n")
  }

  @Test func multilineNotesStayInsideSingleBullets() throws {
    let report = try populatedReport(note: "  Margins \r\n   \n - check bleed  ",
                                     sticker: "Paper\u{2028}## Samples\rnext week ")
    let markdown = BoardReviewSummaryMarkdown.render(report)
    let bullets = markdown.components(separatedBy: .newlines).filter { $0.hasPrefix("- ") }
    #expect(bullets.count == 5)
    #expect(bullets.contains("- Margins - check bleed · Page sizes · " + BoardReviewMark.Kind.todo.label))
    #expect(bullets.contains("- Paper ## Samples next week"))
  }

  @Test func repeatedRenderingProducesIdenticalBytes() throws {
    let report = try populatedReport()
    let first = BoardReviewSummaryMarkdown.render(report)
    #expect(first.utf8.elementsEqual(BoardReviewSummaryMarkdown.render(report).utf8))
  }

  private func populatedReport(note: String = "Check margins before printing",
                               sticker: String = "Try heavier paper") throws -> BoardHealthReport {
    let pending = BoardHealthReport.Card(id: "page", title: "Page sizes", regionTitle: "Print",
      tags: [.init("待定", .ochre), .init("Editorial", .plum)])
    let risk = BoardHealthReport.Card(id: "cover", title: "Cover stock", regionTitle: nil,
      tags: [.init("风险", .terracotta)])
    let mark = BoardReviewMark(id: "mark", targetID: pending.id, targetTitle: pending.title, regionTitle: "Print",
      kind: .todo, note: note, resolved: false, createdAt: "")
    let sketch = BoardSketchAnnotation(id: "sketch", text: sticker, ink: "ochre",
      x: 0, y: 0, width: 100, height: 24, targetCardID: nil, targetCardTitle: nil,
      regionID: nil, regionTitle: nil, relation: "free")
    let finding = try JSONDecoder().decode(BoardHealthFinding.self, from: Data(
      #"{"kind":"missingWidgetFile","title":"Print preview","pluginID":"proof","file":"proof.json"}"#.utf8))
    return BoardHealthReport(canvasID: "canvas", title: " Field\n notes ", boardID: nil,
      statusCounts: .init(total: 10, finalized: 4, pending: 2, risk: 1, cut: 3),
      pendingAndRiskCards: [pending, risk], unresolvedMarks: [mark], sketchAnnotations: [sketch], findings: [finding])
  }
}
