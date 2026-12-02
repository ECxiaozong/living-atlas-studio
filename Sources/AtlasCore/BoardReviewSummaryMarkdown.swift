import Foundation

public enum BoardReviewSummaryMarkdown: Sendable {
  public static func render(_ report: BoardHealthReport) -> String {
    typealias Copy = CoreL10n.ReviewSummary
    let title = BoardInlineMarkdown.oneLine(report.title)
    let counts = report.statusCounts
    let decisions = report.pendingAndRiskCards.map { card in
      bullet([card.title, card.regionTitle] + card.decisionTags.map(\.displayName))
    }
    let reviews = report.unresolvedMarks.map { bullet([$0.note, $0.targetTitle, $0.kind.label]) }
      + report.sketchAnnotations.map { bullet([$0.text]) }
    let findings = report.findings.map { finding in
      bullet([Copy.finding(finding.kind), finding.title, finding.otherCard?.title,
              finding.pluginID, finding.message ?? finding.file])
    }

    return [
      "# " + (title.isEmpty ? Copy.title : title),
      Copy.counts(counts.finalized, counts.pending, counts.risk, counts.cut),
      "## " + Copy.decisions, decisions.isEmpty ? Copy.noDecisions : decisions.joined(separator: "\n"),
      "## " + Copy.openReviews, reviews.isEmpty ? Copy.noReviews : reviews.joined(separator: "\n"),
      "## " + Copy.health, findings.isEmpty ? Copy.healthy : findings.joined(separator: "\n"),
    ].joined(separator: "\n\n") + "\n"
  }

  private static func bullet(_ fields: [String?]) -> String {
    "- " + fields.compactMap { $0.map(BoardInlineMarkdown.oneLine) }.filter { !$0.isEmpty }.joined(separator: " · ")
  }
}
