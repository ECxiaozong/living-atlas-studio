import AtlasCore
import CoreGraphics
import CoreText
import PDFKit
import SwiftUI
import Testing
import WebKit

@testable import LivingAtlas

@MainActor
struct WritingEvidenceTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R3_REVIEW"] != nil))
  func makeReopenableWritingReview() async throws {
    let out = URL(
      fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_R3_REVIEW"]))
    let folder = out.appendingPathComponent("写作与历史批注 Atlas")
    try #require(!FileManager.default.fileExists(atPath: folder.path))
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var store: AtlasStore? = try AtlasStore(directory: folder, title: "写作与历史批注")
    let quote = "进程结束后，ViewModel 中的对象也随之释放。"
    let article = """
      # 状态恢复笔记
      ## 一、进程与状态

      \(quote)

      搜索词属于用户输入，结果列表可以从数据源重新取得。保留查询条件后，界面可以重新发起查询。

      | 内容 | 处理 | 依据 |
      | --- | --- | --- |
      | 已提交搜索词 | 保存 | 用于重新查询 |
      | 搜索结果 | 重查 | 结果依赖数据源 |
      | 排序条件 | 保存 | 属于查询条件 |

      ```kotlin
      val query = savedStateHandle.get<String>("query")
      if (!query.isNullOrBlank()) repository.search(query)
      ```

      ![缺失的流程图](missing.png)
      """
    let parsed = try WrittenMarkdown.parse(article)
    let markdown = try store!.publishWriting(
      store!.saveWritingDraft(store!.createWriting(.markdown), body: article),
      blocks: parsed.blocks.map(\.content))
    let version = try #require(markdown.currentVersionID)
    let block = try #require(parsed.blocks.firstIndex(where: { $0.content.text == quote }))
    let range = [
      WritingSelection(block: block, start: 0, end: quote.unicodeScalars.count, quote: quote)
    ]
    for kind in TextMarkKind.allCases {
      let selected =
        kind == .underline
        ? [WritingSelection(block: block, start: 0, end: 5, quote: "进程结束后")] : range
      try store!.markWriting(
        versionID: version, selection: selected, kind: kind, text: "保存的是用户意图，不能直接把内存对象当作持久状态。")
    }
    let reference = try store!.captureWritingSource(versionID: version, selection: range)
    let run = try store!.start(question: "如果用户只输入了一半，还没有提交，应该恢复哪一部分？", referenceID: reference)
    _ = try store!.finish(run.id, status: .cancelled)
    let idea = try store!.createWriting(.idea)
    _ = try store!.saveWritingDraft(idea, body: "待验证：草稿输入与已提交的查询是否应该分别恢复？")
    var web: WKWebView?
    let host = NSHostingView(
      rootView: WritingPreview(
        page: parsed, marks: [.init(kind: "highlight", parts: range)], focus: nil,
        onReady: { web = $0 }, onSelect: { _ in }))
    let window = NSWindow(
      contentRect: NSRect(x: 20, y: 20, width: 650, height: 445), styleMask: [.titled],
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
    let view = try #require(web)
    let snap = try await WritingDesk.snapshot(view)
    let surface = try store!.markdownInkSurface(
      version: version, png: snap.0, width: snap.1.width, height: snap.1.height, viewport: snap.2)
    let rect = try #require(
      try await view.callAsyncJavaScript(
        "const r=document.querySelectorAll('article > section')[idx].getBoundingClientRect();return [r.left,r.bottom,r.width]",
        arguments: ["idx": block], in: nil, contentWorld: .defaultClient) as? [Double])
    let p1 = InkPoint(x: rect[0] + 6, y: rect[1] - 2)
    let p2 = InkPoint(x: rect[0] + 110, y: rect[1] - 3)
    let ink = try store!.addInk(surface: surface.id, points: [p1, p2], width: 1.8)
    try store!.setInkRemoved(ink.id, surface: surface.id, removed: true)
    try store!.setInkRemoved(ink.id, surface: surface.id, removed: false)
    let updated =
      article.replacingOccurrences(of: "## 一、进程与状态\n\n" + quote, with: "## 一、进程与状态")
      + "\n\n## 二、回到依据\n\n" + quote
    let latest = try store!.publishWriting(
      store!.saveWritingDraft(markdown, body: updated),
      blocks: WrittenMarkdown.parse(updated).blocks.map(\.content))
    let current = try #require(latest.currentVersionID)
    #expect(try store!.resolveWritingSource(reference, in: current)?.first?.block != block)
    let pdfURL = out.appendingPathComponent("状态恢复笔记·两页.pdf")
    var media = CGRect(x: 0, y: 0, width: 560, height: 740)
    let cg = try #require(CGContext(pdfURL as CFURL, mediaBox: &media, nil))
    cg.beginPDFPage(nil)
    cg.textPosition = CGPoint(x: 38, y: 660)
    let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 16, nil)
    CTLineDraw(
      CTLineCreateWithAttributedString(
        NSAttributedString(
          string: quote, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
      ), cg)
    cg.endPDFPage()
    cg.beginPDFPage(nil)
    cg.setStrokeColor(CGColor(gray: 0.5, alpha: 1))
    cg.stroke(CGRect(x: 60, y: 530, width: 230, height: 80))
    cg.endPDFPage()
    cg.closePDF()
    let pdf = try store!.importPDF(at: pdfURL)
    let doc = try store!.readablePDF(pdf)
    let page = try #require(doc.page(at: 0))
    let part = try #require(page.selectionForLine(at: CGPoint(x: 110, y: 665)))
    let pdfAnchor = try PDFAnchor.capture(part, document: doc, versionID: pdf.versionID)
    for kind in TextMarkKind.allCases {
      try store!.markPDF(pdfAnchor, kind: kind, text: "对照 Markdown 的同一句材料。")
    }
    let pdfSurface = try store!.pdfInkSurface(version: pdf.versionID, page: 1)
    _ = try store!.addInk(
      surface: pdfSurface.id, points: [InkPoint(x: 58, y: 525), InkPoint(x: 180, y: 524)])
    try store!.saveViewState(markdown.id, key: "writing.item")
    store = nil
    let reopened = try AtlasStore(directory: folder)
    #expect(try reopened.run(run.id).sourceReferenceID == reference)
    #expect(try reopened.snapshotData(surface) == snap.0)
    #expect(try reopened.inkPaths(surface: pdfSurface.id).count == 1)
    let summary: [String: String] = [
      "sample": "R3 可重开合成材料；来源问答经原生命令建立并在输出前取消，没有调用模型。",
      "markdown": markdown.id, "version_1": version, "version_2": current, "reference": reference,
      "question_run": run.id, "quote": quote,
      "at_version_1": "块 \(block)",
      "at_version_2":
        "块 \(try #require(reopened.resolveWritingSource(reference,in:current)?.first?.block))",
      "markdown_surface": surface.id, "markdown_marks": "3", "pdf": pdf.id, "pdf_marks": "3",
      "pdf_ink_page_index": "1", "idea_draft": idea.id,
      "input_scope": "此样本的墨迹由持久化接口写入；真实数位板和真人操作另待验。",
    ]
    try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
      .write(to: out.appendingPathComponent("样本定位.json"))
    try FileManager.default.removeItem(at: pdfURL)
  }
}
