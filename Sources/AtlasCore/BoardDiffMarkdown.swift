import Foundation

public enum BoardDiffMarkdown: Sendable {
  private typealias Copy = CoreL10n.RevisionDiff

  public static func render(_ diff: BoardRevisionDiff) -> String {
    let summary = BoardInlineMarkdown.oneLine(diff.batch.summary)
    let title = summary.isEmpty ? Copy.title : summary
    let counts = diff.summaryCounts
    let sections: [(String, [String])] = [
      (Copy.addedCards, diff.addedCards.map(card)),
      (Copy.modifiedCards, diff.modifiedCards.map(modifiedCard)),
      (Copy.removedCards, diff.removedCards.map(card)),
      (Copy.addedRegions, diff.addedRegions.map(\.title)),
      (Copy.renamedRegions, diff.renamedRegions.map { "\($0.title.before) → \($0.title.after)" }),
      (Copy.removedRegions, diff.removedRegions.map(\.title)),
      (Copy.addedEdges, diff.addedEdges.map(edge)),
      (Copy.removedEdges, diff.removedEdges.map(edge)),
    ]
    var blocks = [
      "# " + (diff.isRange && !summary.isEmpty ? Copy.since(title) : title),
      Copy.counts(counts.addedCards, counts.modifiedCards, counts.removedCards, counts.regionChanges, counts.edgeChanges),
    ]
    for (heading, rows) in sections where !rows.isEmpty {
      blocks.append("## " + heading)
      blocks.append(rows.map { "- " + BoardInlineMarkdown.oneLine($0) }.joined(separator: "\n"))
    }
    if sections.allSatisfy({ $0.1.isEmpty }) { blocks.append(Copy.noChanges) }
    return blocks.joined(separator: "\n\n") + "\n"
  }

  private static func card(_ card: BoardRevisionDiff.Card) -> String {
    ([card.title] + card.statusTags.map(\.displayName)).joined(separator: " · ")
  }

  private static func modifiedCard(_ change: BoardRevisionDiff.ModifiedCard) -> String {
    var fields = [change.title.map { "\($0.before) → \($0.after)" } ?? change.card.title]
    if let tags = change.statusTags {
      func names(_ tags: [BoardTag]) -> String {
        tags.isEmpty ? Copy.noTags : tags.map(\.displayName).joined(separator: ", ")
      }
      fields.append("\(names(tags.before)) → \(names(tags.after))")
    }
    if let move = change.movement { fields.append(Copy.movement(move.deltaX, move.deltaY)) }
    if change.region != nil { fields.append(Copy.regrouped) }
    if let body = change.body { fields.append(Copy.lines(body.addedCount, body.removedCount)) }
    return fields.joined(separator: " · ")
  }

  private static func edge(_ edge: BoardRevisionDiff.Edge) -> String {
    let endpoints = edge.fromTitle + (edge.directed ? " → " : " ↔ ") + edge.toTitle
    return [endpoints, edge.label, edge.explanation].map(BoardInlineMarkdown.oneLine)
      .filter { !$0.isEmpty }.joined(separator: " · ")
  }
}
