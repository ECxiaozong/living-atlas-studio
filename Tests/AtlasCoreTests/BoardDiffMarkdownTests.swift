import Testing
@testable import AtlasCore

struct BoardDiffMarkdownTests {
  private typealias Copy = CoreL10n.RevisionDiff
  private typealias Diff = BoardRevisionDiff

  @Test func emptyDiffHasFallbackHeadingAndNoSections() {
    let diff = Diff(batch: .init(id: "start", summary: " \r\n\t", status: "applied", appliedAt: ""),
      canvasID: nil, boardID: nil, isRange: false, addedCards: [], removedCards: [], modifiedCards: [],
      addedRegions: [], removedRegions: [], renamedRegions: [], addedEdges: [], removedEdges: [],
      summaryCounts: .init(addedCards: 0, modifiedCards: 0, removedCards: 0, regionChanges: 0, edgeChanges: 0))
    #expect(BoardDiffMarkdown.render(diff) == "# \(Copy.title)\n\n\(Copy.counts(0, 0, 0, 0, 0))\n\n\(Copy.noChanges)\n")
  }

  @Test func populatedDiffKeepsChangesInTheirSectionsAndFlattensMultilineFields() {
    let diff = sample()
    let finalized = BoardTag("已定稿", .sage).displayName
    let expected = """
      # \(Copy.since("Field notes"))

      \(Copy.counts(1, 1, 1, 3, 2))

      ## \(Copy.addedCards)

      - Paper sample

      ## \(Copy.modifiedCards)

      - Draft → Proof · \(Copy.noTags) → \(finalized) · \(Copy.movement(5, -2)) · \(Copy.regrouped) · \(Copy.lines(2, 1))

      ## \(Copy.removedCards)

      - Press check

      ## \(Copy.addedRegions)

      - Bindery

      ## \(Copy.renamedRegions)

      - Shelf → Archive

      ## \(Copy.removedRegions)

      - Index

      ## \(Copy.addedEdges)

      - Paper sample → Proof · Source · Check ## grain

      ## \(Copy.removedEdges)

      - Paper sample ↔ Press check
      """
    #expect(BoardDiffMarkdown.render(diff) == expected + "\n")
  }

  @Test func repeatedRenderingProducesIdenticalBytes() {
    let diff = sample()
    let first = BoardDiffMarkdown.render(diff)
    #expect(first.utf8.elementsEqual(BoardDiffMarkdown.render(diff).utf8))
  }

  private func sample() -> Diff {
    func card(_ id: String, _ title: String) -> Diff.Card {
      .init(id: id, canvasID: "board", targetID: id, title: title, statusTags: [], regionID: nil,
            location: .init(x: 0, y: 0), canLocate: true)
    }
    let change = Diff.ModifiedCard(card: card("proof", "Proof"), title: .init(before: "Draft", after: "Proof"),
      statusTags: .init(before: [], after: [.init("已定稿", .sage)]), body: .init(before: "old", after: "new\nline"),
      movement: .init(before: .init(x: 0, y: 0), after: .init(x: 5, y: -2)),
      region: .init(before: nil, after: "bindery"))
    let source = card("paper", "Paper\r\n sample")
    let removed = card("press", "Press\u{2028}check")
    return Diff(batch: .init(id: "start", summary: " Field\n notes ", status: "applied", appliedAt: ""),
      canvasID: "board", boardID: nil, isRange: true, addedCards: [source], removedCards: [removed],
      modifiedCards: [change], addedRegions: [.init(id: "bindery", canvasID: "board", title: "Bindery")],
      removedRegions: [.init(id: "index", canvasID: "board", title: "Index")],
      renamedRegions: [.init(id: "shelf", canvasID: "board", title: .init(before: "Shelf", after: "Archive"))],
      addedEdges: [.init(id: "new", canvasID: "board", from: source.id, to: "proof", fromTitle: source.title,
        toTitle: "Proof", label: "Source", relationKind: "references", explanation: "Check\n\n## grain", directed: true)],
      removedEdges: [.init(id: "old", canvasID: "board", from: source.id, to: removed.id, fromTitle: source.title,
        toTitle: removed.title, label: "", relationKind: "related_to", explanation: "", directed: false)],
      summaryCounts: .init(addedCards: 1, modifiedCards: 1, removedCards: 1, regionChanges: 3, edgeChanges: 2))
  }
}
