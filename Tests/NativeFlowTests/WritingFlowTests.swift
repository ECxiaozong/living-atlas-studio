import AtlasCore
import Foundation
import PDFKit
import SwiftUI
import Testing
import WebKit

@testable import LivingAtlas

@MainActor
@Suite struct WritingFlowTests {
  @Test func markdownAndIdeaRestoreIndependently() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var store: AtlasStore? = try AtlasStore(directory: url)
    let idea = try store!.createWriting(.idea)
    let saved = try store!.saveWritingDraft(idea, body: "未分类的灵感")
    #expect(saved.currentVersionID == nil)
    #expect(throws: AtlasStoreError.self) { _ = try store!.saveWritingDraft(idea, body: "旧窗口的写入") }
    let article = try store!.createWriting(.markdown)
    let body =
      "# 恢复\n\n保留 **🔭** 原句。\n\n|键|值|\n|-|-|\n|a|b|\n\n```swift\nlet a = 1\n```\n\n![图](https://example.invalid/x)\n\n<script>alert(1)</script>"
    let parsed = try WrittenMarkdown.parse(body)
    #expect(parsed.html.contains("<table>"))
    #expect(parsed.html.contains("<pre>"))
    #expect(parsed.html.contains("illustration missing"))
    #expect(!parsed.html.contains("<script>"))
    #expect(!parsed.html.contains("<img"))
    let doc = try store!.publishWriting(
      store!.saveWritingDraft(article, body: body), blocks: parsed.blocks.map(\.content))
    let v1 = try #require(doc.currentVersionID)
    let block = parsed.blocks[1].content
    #expect(block.text == "保留 🔭 原句。")
    let selection = [WritingSelection(block: 1, start: 3, end: 4, quote: "🔭")]
    try store!.markWriting(versionID: v1, selection: selection, kind: .text, text: "第一次笔记")
    let mark = try #require(store!.textMarks(documentID: doc.id).first)
    try store!.editComment(mark, text: "修订后的笔记")
    #expect(throws: AtlasStoreError.self) { try store!.editComment(mark, text: "过时的编辑") }
    let moved = "开头\n\n新段落\n\n保留 **🔭** 原句。"
    let v2 = try store!.publishWriting(
      store!.saveWritingDraft(doc, body: moved),
      blocks: WrittenMarkdown.parse(moved).blocks.map(\.content))
    #expect(
      try store!.resolveWritingSource(mark.referenceID, in: v2.currentVersionID!)?.first?.block == 2
    )
    let duplicate = moved + "\n\n保留 **🔭** 原句。"
    let v3 = try store!.publishWriting(
      store!.saveWritingDraft(v2, body: duplicate),
      blocks: WrittenMarkdown.parse(duplicate).blocks.map(\.content))
    #expect(try store!.resolveWritingSource(mark.referenceID, in: v3.currentVersionID!) == nil)
    let correction = [WritingSelection(block: 3, start: 3, end: 4, quote: "🔭")]
    try store!.reanchorWritingSource(
      mark.referenceID, to: v3.currentVersionID!, selection: correction)
    #expect(
      try store!.resolveWritingSource(mark.referenceID, in: v3.currentVersionID!) == correction)
    store = nil
    let reopened = try AtlasStore(directory: url)
    #expect(try reopened.writings().first(where: { $0.id == idea.id })?.draft == "未分类的灵感")
    #expect(try reopened.writingVersions(doc).map(\.body) == [duplicate, moved, body])
    #expect(try reopened.textMarks(documentID: doc.id).first?.text == "修订后的笔记")
    #expect(try reopened.resolveWritingSource(mark.referenceID, in: v1) == selection)
    let finalIdea = try reopened.publishWriting(
      saved, blocks: WrittenMarkdown.parse(saved.draft!).blocks.map(\.content))
    #expect(try reopened.writingVersions(finalIdea).first?.body == saved.draft)
  }

  @Test func webSelectionMatchesBlockTextAndInkStaysOnOldViewport() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var store: AtlasStore? = try AtlasStore(directory: url)
    let source =
      "# 阅读材料\n\n第一句含有 **🔭星图** 和 `code`。\n\n|朝代|语言|\n|---|---|\n|汉|文言|\n\n"
      + (1...30).map { "段落 \($0)" }.joined(separator: "\n\n")
    let page = try WrittenMarkdown.parse(source)
    let item = try store!.publishWriting(
      store!.saveWritingDraft(store!.createWriting(.markdown), body: source),
      blocks: page.blocks.map(\.content))
    var web: WKWebView?
    var selected = [WritingSelection]()
    let host = NSHostingView(
      rootView: WritingPreview(
        page: page, marks: [], focus: nil, onReady: { web = $0 }, onSelect: { selected = $0 }))
    let window = NSWindow(
      contentRect: NSRect(x: 25, y: 30, width: 630, height: 380), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    let deadline = Date().addingTimeInterval(8)
    while web == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(25)) }
    let view = try #require(web)
    let blocks =
      try await view.callAsyncJavaScript(
        "return [...document.querySelectorAll('article>section')].map(b=>b.textContent)",
        arguments: [:], in: nil, contentWorld: .defaultClient) as? [String]
    #expect(blocks == page.blocks.map { $0.content.text })
    _ = try await view.callAsyncJavaScript(
      "const n=document.querySelector('strong').firstChild; getSelection().setBaseAndExtent(n,0,n,n.length);return true",
      arguments: [:], in: nil, contentWorld: .defaultClient)
    while selected.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(25)) }
    #expect(selected.first?.quote == "🔭星图")
    _ = try store!.markWriting(
      versionID: item.currentVersionID!, selection: selected, kind: .highlight)
    let snap = try await WritingDesk.snapshot(view)
    let surface = try store!.markdownInkSurface(
      version: item.currentVersionID!, png: snap.0, width: snap.1.width, height: snap.1.height,
      viewport: snap.2)
    let stroke = try store!.addInk(
      surface: surface.id, points: [InkPoint(x: 14, y: 15), InkPoint(x: 52, y: 65)])
    #expect(throws: AtlasStoreError.self) {
      _ = try store!.addInk(surface: surface.id, points: [InkPoint(x: -1, y: 0)])
    }
    try store!.setInkRemoved(stroke.id, surface: surface.id, removed: true)
    #expect(try store!.inkPaths(surface: surface.id).isEmpty)
    try store!.setInkRemoved(stroke.id, surface: surface.id, removed: false)
    let next = try store!.publishWriting(
      store!.saveWritingDraft(item, body: "全新的版面"),
      blocks: WrittenMarkdown.parse("全新的版面").blocks.map(\.content))
    store = nil
    let reopened = try AtlasStore(directory: url)
    let restored = try #require(reopened.inkSurfaces(document: item.id).first)
    #expect(
      restored.versionID == item.currentVersionID && restored.versionID != next.currentVersionID)
    #expect(try reopened.snapshotData(restored) == snap.0)
    #expect(try reopened.inkPaths(surface: restored.id) == [stroke])
  }

  @Test func resizingWritingKeepsAVisibleSelectionAndRespectsScrollingAway() async throws {
    let paragraph = String(repeating: "先读取已提交的查询，再恢复筛选条件。", count: 6)
    let page = try WrittenMarkdown.parse((1...50).map { String($0) + paragraph }.joined(separator: "\n\n"))
    var preview: WKWebView?
    let host = NSHostingView(rootView: WritingPreview(
      page: page, marks: [], focus: nil, onReady: { preview = $0 }, onSelect: { _ in }))
    let window = NSWindow(contentRect: CGRect(x: 32, y: 48, width: 560, height: 250),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let deadline = ContinuousClock.now + .seconds(8)
    while preview == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
    let web = try #require(preview)
    func js(_ script: String) async throws -> Bool {
      try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool == true
    }
    let select = """
      const p=document.querySelectorAll('article p')[20]; p.scrollIntoView();
      const n=p.firstChild; getSelection().setBaseAndExtent(n,0,n,2);
      return getSelection().toString()==='21';
      """
    try #require(try await js(select))
    try await Task.sleep(for: .milliseconds(100))
    window.setContentSize(CGSize(width: 280, height: 250))
    try await Task.sleep(for: .milliseconds(180))
    let visible = """
      const s=getSelection(); if(s.toString()!=='21') return false;
      const b=s.getRangeAt(0).getBoundingClientRect();
      return innerWidth<300 && b.bottom>0 && b.top<innerHeight;
      """
    #expect(try await js(visible))
    try #require(try await js("scrollTo(0,0); return scrollY===0;"))
    try await Task.sleep(for: .milliseconds(100))
    window.setContentSize(CGSize(width: 520, height: 250))
    try await Task.sleep(for: .milliseconds(180))
    #expect(try await js("return innerWidth>500 && scrollY===0 && getSelection().toString()==='21'"))
  }

  @Test func scannedPDFStoredPageCoordinatesSurviveResizeAndQuarterTurn() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = root.appendingPathComponent("scan.pdf")
    var box = CGRect(x: 8, y: 11, width: 310, height: 500)
    let cg = try #require(CGContext(original as CFURL, mediaBox: &box, nil))
    cg.beginPDFPage(nil)
    cg.fill(CGRect(x: 80, y: 85, width: 6, height: 6))
    cg.endPDFPage()
    cg.closePDF()
    let bytes = try Data(contentsOf: original)
    let store = try AtlasStore(directory: root.appendingPathComponent("Atlas"))
    let v = try store.importPDF(at: original)
    let surface = try store.pdfInkSurface(version: v.versionID, page: 0)
    let pdf = try #require(PDFDocument(url: original))
    let page = try #require(pdf.page(at: 0))
    #expect((page.string ?? "").isEmpty)
    let pad = InkPad(frame: CGRect(x: 0, y: 0, width: 450, height: 600))
    pad.surface = surface
    pad.page = page.pageRef
    let point = CGPoint(x: 70, y: 80)
    for angle in [0, 90, 180, 270] {
      pad.rotation = angle
      pad.setFrameSize(CGSize(width: 460 + angle, height: 710))
      let hit = try #require(pad.paperPoint(point.applying(pad.transform)))
      #expect(abs(hit.x - point.x) < 0.000001 && abs(hit.y - point.y) < 0.000001)
    }
    let win = NSWindow(
      contentRect: NSRect(x: 30, y: 25, width: 460, height: 530), styleMask: [.titled],
      backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    win.contentView = pad
    defer {
      win.contentView = nil
      win.close()
    }
    var eventError: Error?
    pad.commit = { points in
      do { _ = try store.addInk(surface: surface.id, points: points) } catch { eventError = error }
    }
    pad.erase = { id in
      do { try store.setInkRemoved(id, surface: surface.id, removed: true) } catch {
        eventError = error
      }
    }
    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
      let windowPoint = pad.convert(point.applying(pad.transform), to: nil)
      return try #require(
        NSEvent.mouseEvent(
          with: type, location: windowPoint, modifierFlags: [], timestamp: 1,
          windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
    pad.mouseDown(with: try mouse(.leftMouseDown, point))
    pad.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 82, y: 96)))
    pad.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 93, y: 108)))
    if let eventError { throw eventError }
    let stroke = try #require(store.inkPaths(surface: surface.id).first)
    #expect(stroke.points.count == 3)
    pad.paths = [stroke]
    pad.erasing = true
    pad.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 82, y: 96)))
    if let eventError { throw eventError }
    #expect(try store.inkPaths(surface: surface.id).isEmpty)
    try store.setInkRemoved(stroke.id, surface: surface.id, removed: false)
    #expect(try store.inkPaths(surface: surface.id) == [stroke])
    let ref = try store.capturePDFPage(versionID: v.versionID, page: 0)
    #expect(try store.pdfPageSourceTarget(ref)?.file.versionID == v.versionID)
    let run = try store.start(question: "此页没有文字层，先为版面留一个问题。", referenceID: ref)
    #expect(run.sourceReferenceID == ref && run.sourceQuote == nil && run.anchor == nil)
    _ = try store.finish(run.id, status: .cancelled)
    let body = "Markdown 与 PDF 同区"
    let md = try store.publishWriting(
      store.saveWritingDraft(store.createWriting(.markdown), body: body),
      blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
    let targets = Set([md.id, v.id, run.turnID])
    let before = try store.atlasMap().entries.filter { targets.contains($0.target) }
    #expect(before.count == 3)
    try store.moveMapEntries(before, dx: 24, dy: 36)
    let moved = try store.atlasMap().entries.filter { targets.contains($0.target) }
    #expect(
      zip(before, moved).allSatisfy { $0.id == $1.id && $0.x + 24 == $1.x && $0.y + 36 == $1.y })
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().entries.filter { targets.contains($0.target) } == before)
    try store.replayMapEdit(redo: true)
    #expect(try store.atlasMap().entries.filter { targets.contains($0.target) } == moved)
    #expect(try Data(contentsOf: original) == bytes)
  }

  @Test func encryptedOriginalRequiresPasswordAfterReopenAndRetainsBytes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let project = root.appendingPathComponent("Atlas")
    let original = root.appendingPathComponent("protected.pdf")
    let doc = PDFDocument()
    doc.insert(PDFPage(), at: 0)
    let accepted = doc.write(
      to: original,
      withOptions: [
        .userPasswordOption: "atlas-test-password", .ownerPasswordOption: "fixture-owner",
      ])
    try #require(accepted)
    let bytes = try Data(contentsOf: original)
    var store: AtlasStore? = try AtlasStore(directory: project)
    #expect(throws: PDFUnlockError.required) { _ = try store!.importPDF(at: original) }
    #expect(throws: PDFUnlockError.incorrect) {
      _ = try store!.importPDF(at: original, password: "wrong")
    }
    #expect(try store!.pdfs().isEmpty)
    let file = try store!.importPDF(at: original, password: "atlas-test-password")
    #expect(try store!.readablePDF(file).pageCount == 1)
    #expect(try Data(contentsOf: file.url) == bytes)
    store = nil
    let reopened = try AtlasStore(directory: project)
    #expect(throws: PDFUnlockError.required) { _ = try reopened.readablePDF(file) }
    #expect(try reopened.readablePDF(file, password: "atlas-test-password").isLocked == false)
    #expect(try reopened.pdfInkSurface(version: file.versionID, page: 0).page == 0)
    let broken = root.appendingPathComponent("broken.pdf")
    try Data("%PDF-invalid".utf8).write(to: broken)
    #expect(throws: AtlasStoreError.self) { _ = try reopened.importPDF(at: broken) }
    #expect(try reopened.pdfs().count == 1)
  }

  @Test func importedRasterIsVersionScopedAndEscapingPathsStayMissing() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let input = root.appendingPathComponent("import")
    try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let png = try #require(
      Data(
        base64Encoded:
          "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a1XkAAAAASUVORK5CYII="
      ))
    try png.write(to: input.appendingPathComponent("local.png"))
    try png.write(to: root.appendingPathComponent("outside.png"))
    try FileManager.default.createSymbolicLink(
      at: input.appendingPathComponent("escape.png"),
      withDestinationURL: root.appendingPathComponent("outside.png"))
    let source = "# 原始图像\r\n\r\n![图](local.png) ![越界](../outside.png) ![符号链接](escape.png)"
    let bytes = Data(source.utf8)
    let original = input.appendingPathComponent("材料.md")
    try bytes.write(to: original)
    let store = try AtlasStore(directory: root.appendingPathComponent("Atlas"))
    let page = try WrittenMarkdown.parse(source.replacingOccurrences(of: "\r\n", with: "\n"))
    let item = try store.importMarkdown(
      from: original, original: bytes, blocks: page.blocks.map(\.content))
    let version = try #require(item.currentVersionID)
    let refs = try store.writingImageLinks(version: version)
    #expect(Set(refs.keys) == ["local.png"])
    let choice = try #require(store.exportVersions().first(where: { $0.id == version }))
    let portable = root.appendingPathComponent("图文")
    try store.exportMarkdownFolder(choice, to: portable)
    #expect(try Data(contentsOf: portable.appendingPathComponent("local.png")) == png)
    #expect(
      try String(contentsOf: portable.appendingPathComponent("正文.md"), encoding: .utf8).contains(
        "![图](local.png)"))
    let digest = try #require(refs["local.png"])
    #expect(try store.readWritingImage(hash: digest, version: version).0 == png)
    try FileManager.default.removeItem(at: input.appendingPathComponent("local.png"))
    var web: WKWebView?
    let host = NSHostingView(
      rootView: WritingPreview(
        imageStore: store, imageVersion: version, imageLinks: refs, page: page, marks: [],
        focus: nil, onReady: { web = $0 }, onSelect: { _ in }))
    let window = NSWindow(
      contentRect: NSRect(x: 35, y: 30, width: 400, height: 280), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    let limit = Date().addingTimeInterval(8)
    while web == nil && Date() < limit { try await Task.sleep(for: .milliseconds(25)) }
    let w = try #require(web)
    let ready =
      try await w.callAsyncJavaScript(
        "return document.querySelector('img')?.naturalWidth===1 && document.querySelectorAll('.missing').length===2",
        arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool
    #expect(ready == true)
    #expect(try Data(contentsOf: original) == bytes)
  }
}
