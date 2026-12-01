import AppKit
import CoreText
import GRDB
import PDFKit
import Testing

@testable import AtlasCore

@MainActor struct CanvasPageTests {
  @Test func pagesKeepOriginalGeometryVersionAndIndependentPlacements() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let package = dir.appendingPathComponent("图谱")
    let store = try AtlasStore(directory: package)
    let url = dir.appendingPathComponent("版本试验.pdf")
    let quote = "状态 🌍 与 ViewModel"
    var box = CGRect(x: 0, y: 0, width: 500, height: 320)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for n in 1...3 {
      cg.beginPDFPage(nil)
      cg.textPosition = CGPoint(x: 44, y: 120)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: String(n) + " " + quote, attributes: [.font: NSFont.systemFont(ofSize: 16)])), cg)
      cg.endPDFPage()
    }
    cg.closePDF()
    let pdf = try #require(PDFDocument(url: url))
    let rotated = try #require(pdf.page(at: 1))
    rotated.setBounds(CGRect(x: 20, y: 25, width: 410, height: 240), for: .cropBox)
    rotated.rotation = 90
    #expect(pdf.write(to: url))
    let original = try store.importPDF(at: url, deferPlacement: true)
    #expect(try store.atlasMap().entries.isEmpty)
    let landscape = try store.canvasPage(original, index: 0, at: .zero)
    let page = try store.canvasPage(original, index: 1, at: CGPoint(x: 610,y: 20))
    let duplicate = try store.canvasPage(original, index: 1, at: CGPoint(x: 930,y: 20))
    #expect(landscape.page?.width == 500 && landscape.page?.height == 320)
    #expect(page.page?.width == 240 && page.page?.height == 410)
    #expect(page.page?.cropBox == rotated.bounds(for: .cropBox))
    #expect(page.page?.rotation == 90 && page.page?.sourceSHA256 == original.sourceSHA256)
    let legacyJSON = #"{"version":"old","index":2,"label":"3","width":320,"height":500}"#
    let legacy = try JSONDecoder().decode(CanvasPDFPage.self, from: Data(legacyJSON.utf8))
    #expect(legacy.index == 2 && legacy.version == "old" && legacy.cropBox == nil)
    let book = store.canvasBook(original, at: CGPoint(x: 1200, y: 20))
    try store.putCanvasEntries([page, duplicate, book])
    let text = try store.readablePDF(original)
    let selected = try #require(text.findString("ViewModel", withOptions: []).first { $0.pages.first === text.page(at: 1) })
    let anchor = try PDFAnchor.capture(selected, document: text, versionID: original.versionID)
    #expect(anchor.segments.first?.pageIndex == 1)
    let run = try store.start(question: "这个对象何时释放？", anchor: anchor)
    _ = try store.finish(run.id, status: .cancelled)
    let lastBeforeMove = try #require(try store.latestCanvasEditID())
    let move = UUID().uuidString
    try store.moveMapEntries([page], dx: 40, dy: 20, batchID: move)
    try store.replayMapEdit(redo: false, expectedBatchID: lastBeforeMove)
    #expect(try store.latestCanvasEditID() == move)
    try store.replayMapEdit(redo: false, expectedBatchID: move)
    #expect(try store.atlasMap().entries.contains(page))
    #expect(try store.atlasMap().entries.contains(duplicate))
    let newer = try #require(PDFDocument(url: url))
    newer.removePage(at: 1); #expect(newer.write(to: url))
    let v2 = try store.importPDF(at: url, updating: original.id)
    #expect(v2.versionID != original.versionID)
    let opened = try store.atlasMap()
    #expect(opened.entries.filter { $0.page?.version == original.versionID }.count == 2)
    #expect(opened.entries.first { $0.id == book.id }?.page == nil)
    let back = try #require(try store.run(run.id).anchor)
    #expect(try back.selection(in: store.readablePDF(store.pdf(versionID: back.versionID))).string == "ViewModel")
    let copies = try store.pasteCanvasReferences([.init(entry: page, pin: original.versionID)], at: CGPoint(x: 1800,y: 80))
    #expect(try store.atlasMap().entries.first { copies.contains($0.id) }?.page == page.page)
    #expect(try store.pdfs().count == 1)
  }

  @Test func scannedRegionIsFrozenAsPositionWithoutInventingText() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let file = try store.importPDF(at: root.appendingPathComponent("验证/原文与当前追问/同内容复评/进程恢复实验手册.pdf"), deferPlacement: true)
    let page = try #require(try store.readablePDF(file).page(at: 2))
    #expect((page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    let rect = CGRect(x: 82,y: 90,width: 130,height: 74)
    let ref = try store.capturePDFPage(versionID: file.versionID, page: 2, region: rect)
    #expect(try store.canvasRegionRect(ref) == rect)
    let profile = try ProviderProfile(address: "http://localhost:19282", model: "test")
    let run = try store.start(question: "这块区域显示什么？", referenceID: ref, requestProfile: profile)
    let wire = String(decoding: try store.frozenBody(for: run.id), as: UTF8.self)
    #expect(wire.contains("第 3 页") && wire.contains("未识别图像内容"))
    #expect(try store.pdfPageSourceTarget(ref)?.file.versionID == file.versionID)
  }
}
