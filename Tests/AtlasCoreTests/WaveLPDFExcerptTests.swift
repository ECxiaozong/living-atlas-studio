import AppKit
import CoreText
import GRDB
import PDFKit
import Testing
@testable import AtlasCore

@Suite struct WaveLPDFExcerptTests {
  private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)

  private func fixture() throws -> (AtlasStore, AtlasPDF, PDFAnchor) {
    let store = try AtlasStore(directory: root)
    let url = root.appendingPathComponent("Research.pdf")
    var box = CGRect(x: 0, y: 0, width: 420, height: 320)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for page in ["Before", "Evidence", "Conclusion"] {
      cg.beginPDFPage(nil)
      cg.textPosition = CGPoint(x: 44, y: 120)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: page,
        attributes: [.font: NSFont.systemFont(ofSize: 16)])), cg)
      cg.endPDFPage()
    }
    cg.closePDF()
    let pdf = try store.importPDF(at: url, deferPlacement: true)
    let document = try store.readablePDF(pdf)
    let selection = try #require(document.findString("Evidence", withOptions: []).first)
    return (store, pdf, try PDFAnchor.capture(selection, document: document, versionID: pdf.versionID))
  }

  @Test func frozenPageRelationPlacementAndReplay() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let (store, pdf, anchor) = try fixture()
    let source = try store.canvasPage(pdf, index: 1, at: .zero)
    try store.putCanvasEntries([source])
    let obstacle = try store.addBoardNote(at: CGPoint(x: CanvasFootprint.reserved(source).maxX + 52, y: 0), exact: true)
    let result = try store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor, note: "Reflect",
      near: source.id, at: .zero)
    let entry = result.entry
    let frame = CanvasFootprint.reserved(entry)
    #expect(frame.minX > CanvasFootprint.reserved(source).maxX)
    #expect(!frame.intersects(CanvasFootprint.reserved(obstacle)))
    let link = try #require(result.link)
    #expect(link.fromCardID == source.id && link.toCardID == entry.id && link.relation == .supports)
    #expect(try store.listCardLinks(cardID: source.id).map(\.id) == [link.id])
    let saved = try #require(store.atlasMap().entries.first { $0.id == entry.id }?.board?.pdfExcerptSource)
    #expect(saved.documentID == pdf.id && saved.documentVersionID == pdf.versionID && saved.pageIndex == 1)
    #expect(try store.canvasPDFAnchor(reference: saved.referenceID) == anchor)
    let body = try #require(store.boardCards()[entry.target]?.body)
    #expect(body.hasPrefix("> Evidence\n\n") && body.contains("p.2") && body.hasSuffix("\n\nReflect"))
    try store.database.read { db in
      let row = try #require(try Row.fetchOne(db, sql: """
        SELECT s.quote_snapshot,s.document_version_id,a.page_index,a.geometry_json,v.epistemic_kind,v.relation_type
        FROM reference_snapshot s JOIN source_anchor a ON a.reference_id=s.id
        JOIN relation_version v ON v.from_reference_id=s.id JOIN node_origin o ON o.reference_id=s.id
        WHERE s.id=? AND a.selector_type='pdf_rects' AND v.relation_id=? AND o.origin_role='excerpt'
        """, arguments: [saved.referenceID, link.id]))
      #expect(row["quote_snapshot"] as String == anchor.quote)
      #expect(row["document_version_id"] as String == pdf.versionID)
      #expect(row["page_index"] as Int == 1)
      #expect((row["geometry_json"] as String).contains("quads"))
      #expect(row["epistemic_kind"] as String == "direct_source")
      #expect(row["relation_type"] as String == "supports")
    }
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: result.batchID))
    #expect(try store.atlasMap().entries.count == 2)
    #expect(try store.boardCards()[entry.target] == nil)
    #expect(try store.listCardLinks().isEmpty)
    #expect(try store.replayMapEdit(redo: true))
    #expect(try store.listCardLinks().first?.id == link.id)
    #expect(try store.atlasMap().entries.first { $0.id == entry.id }?.board?.pdfExcerptSource == saved)
  }

  @Test func failedBatchLeavesNoPartialSnapshotOrCard() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let (store, pdf, anchor) = try fixture()
    let source = store.canvasBook(pdf, at: .zero)
    try store.putCanvasEntries([source])
    let before = try store.latestCanvasEditID()
    try store.database.write { db in
      try db.execute(sql: """
        CREATE TEMP TRIGGER refuse_excerpt BEFORE INSERT ON change_batch
        BEGIN SELECT RAISE(ABORT, 'test rollback'); END
        """)
    }
    #expect(throws: DatabaseError.self) {
      try store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor, near: source.id, at: .zero)
    }
    #expect(try store.latestCanvasEditID() == before)
    #expect(try store.atlasMap().entries.map(\.id) == [source.id])
    #expect(try store.listCardLinks().isEmpty)
    try store.database.read { db in
      for table in ["reference_snapshot", "source_anchor", "node_origin", "content_node", "content_version",
        "semantic_relation", "relation_version"] {
        let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)")
        #expect(count == 0)
      }
    }
  }

  @Test func libraryCenterAndInvalidSelection() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let (store, pdf, anchor) = try fixture()
    let center = CGPoint(x: 230, y: 260)
    let result = try store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor, at: center)
    let frame = CanvasFootprint.reserved(result.entry)
    #expect(result.link == nil && frame.midX == center.x && frame.midY == center.y)
    let second = try store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor, near: "missing", at: center)
    #expect(second.link == nil && !frame.intersects(CanvasFootprint.reserved(second.entry)))
    #expect(throws: AtlasStoreError.self) {
      try store.createPDFExcerptCard(documentID: "wrong", anchor: anchor, at: center)
    }
    for invalid in [PDFAnchor(versionID: pdf.versionID, quote: " ", segments: anchor.segments),
      PDFAnchor(versionID: pdf.versionID, quote: anchor.quote, segments: [])] {
      #expect(throws: AtlasStoreError.self) {
        try store.createPDFExcerptCard(documentID: pdf.id, anchor: invalid, at: center)
      }
    }
    #expect(try store.latestCanvasEditID() == second.batchID)
    #expect(try store.atlasMap().entries.count == 2)
  }
}
