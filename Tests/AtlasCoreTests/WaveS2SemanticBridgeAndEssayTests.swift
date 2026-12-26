import Accelerate
import CoreText
import Foundation
import PDFKit
import Testing
@testable import AtlasCore

@Suite struct WaveS2SemanticBridgeAndEssayTests {
  private func makeStore() throws -> (AtlasStore, URL) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("WaveS2-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return (try AtlasStore(directory: root), root)
  }

  private func normalized(_ values: [Float]) -> [Float] {
    var padded = [Float](repeating: 0, count: 512)
    for (i, v) in values.prefix(512).enumerated() { padded[i] = v }
    let norm = sqrt(vDSP.sumOfSquares(padded))
    return vDSP.divide(padded, norm)
  }

  @Test func semanticBridgeDiscoversZeroKeywordOverlapAcrossBoards() throws {
    let (store, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }

    // Completely disjoint vocabulary across two boards: zero lexical overlap!
    let a = try store.quickCaptureCard(title: "Zelda Shrine Loop", body: "Spatial curiosity drives exploration.", at: .zero)
    let remoteID = try store.createCanvasView(title: "Cognitive Architecture").id
    let remote = store.canvas(remoteID)
    let b = try remote.quickCaptureCard(title: "Feedback Homeostasis", body: "Iterative error correction stabilizes equilibrium.", at: .zero)
    let c = try remote.quickCaptureCard(title: "Unrelated Receipt", body: "Grocery milk bread eggs.", at: CGPoint(x: 400, y: 0))

    let baseline = try store.atlasGraphSnapshot(semanticEmbeddings: [:])
    #expect(baseline.bridgePairs.isEmpty)

    // Supply near-collinear embeddings for (a, b) and orthogonal for c
    let vShared = normalized([1.0, 0.85, 0.25])
    let vNear = normalized([0.96, 0.88, 0.20])
    let vOrtho = normalized([0.0, 0.0, 0.0, 1.0])
    let snapshot = try store.atlasGraphSnapshot(semanticEmbeddings: [
      a.target: vShared,
      b.target: vNear,
      c.target: vOrtho
    ])

    let pair = try #require(snapshot.bridgePairs.first)
    #expect(Set([pair.left.cardID, pair.right.cardID]) == [a.id, b.id])
    #expect(pair.sharedSignals.isEmpty)
    let similarity = try #require(pair.semanticSimilarity)
    #expect(similarity > 0.98)
  }

  @Test func topologicalTrailToEssayOrdersDAGPreservesWikiLinksAndCitesPDFs() throws {
    let (store, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }

    // Create a real 2-page PDF and excerpt page 2
    let pdfURL = root.appendingPathComponent("SystemsThinking.pdf")
    var box = CGRect(x: 0, y: 0, width: 420, height: 320)
    let cg = try #require(CGContext(pdfURL as CFURL, mediaBox: &box, nil))
    for line in ["Introduction to Feedback", "Second-order cybernetics governs adaptive loops."] {
      cg.beginPDFPage(nil)
      cg.textPosition = CGPoint(x: 40, y: 140)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line,
        attributes: [.font: NSFont.systemFont(ofSize: 15)])), cg)
      cg.endPDFPage()
    }
    cg.closePDF()
    let pdf = try store.importPDF(at: pdfURL, deferPlacement: true)
    let document = try store.readablePDF(pdf)
    let match = try #require(document.findString("Second-order cybernetics", withOptions: []).first)
    let anchor = try PDFAnchor.capture(match, document: document, versionID: pdf.versionID)

    // Deliberately place spatial coordinates opposite to DAG direction to verify topological order wins!
    let c3 = try store.quickCaptureCard(title: "Conclusion", body: "Synthesizes [[Core Hypothesis]] with {{active recall}}.", at: CGPoint(x: 0, y: 0))
    let c1 = try store.quickCaptureCard(title: "Core Hypothesis", body: "Opening claim.", at: CGPoint(x: 800, y: 0))
    let c2 = try store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor, at: CGPoint(x: 400, y: 0)).entry

    try store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
    try store.connectCards(fromCardID: c2.id, toCardID: c3.id, relation: .depends_on)

    let result = try store.composeEssayDraft(from: [c3.id, c2.id, c1.id], isChinese: false)
    #expect(result.orderedCardIDs == [c1.id, c2.id, c3.id])
    #expect(result.citationCount == 1)
    #expect(result.markdown.contains("## Core Hypothesis"))
    #expect(result.markdown.contains("[[Core Hypothesis]]"))
    #expect(result.markdown.contains("{{active recall}}"))
    #expect(result.markdown.contains("p.2") || result.markdown.contains("p. 2"))
    #expect(result.markdown.contains("## References"))

    // Verify it is persisted as a real WritingItem draft
    let persisted = try store.writing(id: result.writing.id)
    #expect(persisted.draft == result.markdown)
  }
}
