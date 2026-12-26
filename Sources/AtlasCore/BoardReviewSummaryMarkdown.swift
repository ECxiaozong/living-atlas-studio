import Foundation

public enum BoardReviewSummaryMarkdown: Sendable {
  package static func openReviewsMarkdown(boardTitle: String, marks: [BoardReviewMark], language: String) -> String {
    let open = marks.filter { !$0.resolved }
    guard !open.isEmpty else { return "" }
    let heading = CoreL10n.ReviewSummary.openReviewsHeading(markdownLine(boardTitle), open.count, language: language)
    let items = open.map { mark in
      let target = markdownLine(mark.targetTitle)
      let prefix = target.isEmpty ? "" : "[\(target)] "
      return "- [ ] \(prefix)\(markdownLine(mark.note))"
    }
    return heading + "\n\n" + items.joined(separator: "\n") + "\n"
  }

  package static func healthChecklistMarkdown(boardTitle: String, report: BoardHealthReport, language: String) -> String {
    guard !report.findings.isEmpty else { return "" }
    func escape(_ text: String) -> String { markdownLine(text, escaping: "#!|()") }
    let heading = CoreL10n.ReviewSummary.healthChecklistHeading(escape(boardTitle), report.findings.count, language: language)
    let items = report.findings.map { finding in
      let category = escape(CoreL10n.ReviewSummary.finding(finding.kind, language: language))
      let detail = [finding.title, finding.otherCard?.title, finding.file ?? finding.pluginID].compactMap { $0 }.map(escape).filter { !$0.isEmpty }.joined(separator: " · ")
      return detail.isEmpty ? "- [ ] [\(category)]" : "- [ ] [\(category)] \(detail)"
    }
    return heading + "\n\n" + items.joined(separator: "\n") + "\n"
  }

  private static func markdownLine(_ text: String, escaping additional: String = "") -> String {
    let markdownSyntax: Set<Character> = ["\\", "`", "*", "_", "[", "]", "<", ">", "&", "~"]
    let flattened = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    return flattened.reduce(into: "") { result, character in
      if markdownSyntax.contains(character) || additional.contains(character) { result.append("\\") }
      result.append(character)
    }
  }

  public static func render(_ report: BoardHealthReport, decisionsOnly: Bool = false) -> String {
    typealias Copy = CoreL10n.ReviewSummary
    let title = BoardInlineMarkdown.oneLine(report.title)
    let counts = report.statusCounts
    let decisions = report.pendingAndRiskCards.map { card in
      bullet([card.title, card.regionTitle] + card.decisionTags.map(\.displayName))
    }
    if decisionsOnly {
      return "# " + Copy.decisions + "\n\n" + (decisions.isEmpty ? Copy.noDecisions : decisions.joined(separator: "\n")) + "\n"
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
