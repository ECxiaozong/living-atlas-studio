import AppKit
import AtlasCore
import PDFKit
import Testing
import WebKit
@testable import LivingAtlas

/// Events enter the normal HTTP stream. The PDF and Markdown live in two other placements.
@MainActor
final class MixedReaderWorkload {
  let replay: CanvasStreamReplay
  private let session: Session
  private let writing: WKWebView
  private let pdf: PDFView
  private(set) var answer: WKWebView?
  private var runID = ""
  private var text = ""
  private var sequence = 0
  private var quote = ""
  private var page = -1
  private var readingPoint = CGPoint.zero
  private weak var responder: NSResponder?
  private var scrollDelta: CGFloat = 0
  private var scrollOrigin = CGPoint.zero

  init(session: Session, writing: WKWebView, pdf: PDFView) throws {
    self.session = session
    self.writing = writing
    self.pdf = pdf
    replay = try CanvasStreamReplay()
  }

  private func wait(_ label: String, until check: () async throws -> Bool) async throws {
    let limit = ContinuousClock.now + .seconds(12)
    while ContinuousClock.now < limit {
      if try await check() { return }
      try await Task.sleep(for: .milliseconds(30))
    }
    throw AtlasStoreError.invalid("画布混合操作等待超时 · " + label)
  }

  func begin(retrying run: AtlasRun, readers: @autoclosure () -> [WKWebView]) async throws {
    try await wait("回放端口") { (self.replay.listener.port?.rawValue ?? 0) > 0 }
    let port = try #require(replay.listener.port)
    try session.saveProfile(ProviderProfile(address: "http://127.0.0.1:" + String(port.rawValue), model: "canvas-replay"))
    // The generated scale fixture has no frozen provider request. Prepare one for this local replay.
    session.send(retry: run, reusingContext: false, onMap: true)
    try #require(session.error.isEmpty, "\(session.error)")
    try await wait("流式请求") { self.replay.streams.count == 1 }
    runID = try #require(session.runs.first { $0.retryOf == run.id && $0.status.isActive }).id
    let code = (1...16).map { "let restoredQuery\($0) = savedQuery" }.joined(separator: "\n")
    let paragraphs = (1...80).map { "核对保存记录 \($0)。读取已经提交的查询，再恢复筛选条件和结果位置。" }
    text = (["恢复步骤", "```swift\n" + code + "\n```"] + paragraphs).joined(separator: "\n\n")
    try replay.emit(text, to: 0)
    try await wait("回答代码和长文已经排版") {
      for web in readers() {
        if try await web.evaluateJavaScript("document.querySelector('pre code')?.textContent.includes('restoredQuery16') === true && document.body.innerText.includes('核对保存记录 80')") as? Bool == true {
          self.answer = web
          return true
        }
      }
      return false
    }
    let answer = try #require(answer)
    _ = try await answer.evaluateJavaScript("document.querySelector('pre').scrollIntoView({block:'start'})")
    let document = try #require(pdf.document)
    pdf.go(to: try #require(document.page(at: min(24, document.pageCount / 2))))
  }

  func prepare(at attempt: Int) async throws {
    let scroll = try #require(pdf.documentView?.enclosingScrollView)
    let before = scroll.contentView.bounds.minY
    var origin = scroll.contentView.bounds.origin
    origin.y += attempt.isMultiple(of: 2) ? 32 : -32
    scroll.contentView.scroll(to: origin)
    scroll.reflectScrolledClipView(scroll.contentView)
    try await wait("PDF 内部滚动") { abs(scroll.contentView.bounds.minY - before) >= 1 }
    scrollOrigin = scroll.contentView.bounds.origin
    scrollDelta = scrollOrigin.y - before
    let activePage = try #require(pdf.currentPage)
    page = try #require(pdf.document).index(for: activePage)
    let visible = pdf.convert(activePage.bounds(for: pdf.displayBox), from: activePage).intersection(pdf.visibleRect)
    try #require(!visible.isEmpty)
    readingPoint = pdf.convert(CGPoint(x: visible.midX, y: visible.midY), to: activePage)
    let window = try #require(writing.window)
    try #require(window.makeFirstResponder(writing))
    responder = try #require(window.firstResponder)
    let selected = try await writing.callAsyncJavaScript("""
      const section = document.querySelectorAll('article > section')[index];
      const r = document.createRange(); r.selectNodeContents(section);
      getSelection().removeAllRanges(); getSelection().addRange(r);
      const first = r.getClientRects()[0];
      if (first) scrollBy(0, first.top - Math.max(0, (innerHeight - first.height) / 2));
      const rect = r.getBoundingClientRect();
      if (innerHeight <= 0 || rect.bottom <= 0 || rect.top >= innerHeight) {
        throw new Error('手势开始前选区不可见，视口高度 '+innerHeight+'，选区 '+rect.top+' 至 '+rect.bottom);
      }
      return getSelection().toString().trim();
      """, arguments: ["index": 8 + attempt], in: nil, contentWorld: .defaultClient)
    quote = try #require(selected as? String)
    try #require(quote.contains("恢复记录 " + String(9 + attempt)))
  }

  func emit() throws {
    sequence += 1
    let delta = "\n\n流式进度第" + String(sequence) + "段。继续核对当前查询的恢复顺序。"
    text += delta
    try replay.emit(delta, to: 0)
  }

  func check(zoomChanged: Bool) async throws -> [String: Any] {
    let web = try #require(answer)
    let rendered = try await web.callAsyncJavaScript("return document.body.innerText.includes(tail)", arguments: [
      "tail": "流式进度第" + String(sequence) + "段。"
    ], in: nil, contentWorld: .defaultClient) as? Bool == true
    let codeVisible = try await web.evaluateJavaScript("""
      (() => { const b=document.querySelector('pre code')?.getBoundingClientRect();
        return !!b && b.bottom>0 && b.top<innerHeight; })()
      """) as? Bool == true
    // A JS query can force new geometry before WebKit delivers its resize handler.
    // Keep the initial result and any wait for WebKit to finish reflow in the report.
    let selection = try await writing.callAsyncJavaScript("""
      function read(){
        const s=getSelection(), b=s.rangeCount && s.getRangeAt(0).getBoundingClientRect();
        return {exact:s.toString().trim()===quote, visible:!!b && b.bottom>0 && b.top<innerHeight,
          viewportHeight:innerHeight, top:b?.top, bottom:b?.bottom};
      }
      const first=read(), start=performance.now();
      let current=first;
      while(current.exact && !current.visible && performance.now()-start<1000){
        await new Promise(resolve=>setTimeout(resolve,16));
        current=read();
      }
      return {...current,first_visible:first.visible,wait_ms:performance.now()-start};
      """, arguments: ["quote": quote], in: nil, contentWorld: .defaultClient) as? [String: Any]
    let selectedVisible = selection?["exact"] as? Bool == true && selection?["visible"] as? Bool == true
    let currentPage = try #require(pdf.document).index(for: try #require(pdf.currentPage))
    let origin = try #require(pdf.documentView?.enclosingScrollView).contentView.bounds.origin
    let drift = hypot(origin.x - scrollOrigin.x, origin.y - scrollOrigin.y)
    // PDFKit may fit a different number of points to the same page when the card resizes.
    let previousPage = try #require(pdf.document?.page(at: page))
    let marker = pdf.convert(readingPoint, from: previousPage)
    let sourceVisible = pdf.visibleRect.contains(marker)
    // At a page boundary PDFKit can designate the neighbouring page after a resize.
    // Check the same point on the original page in the live viewport after each gesture.
    let pdfPreserved = sourceVisible && (zoomChanged || (currentPage == page && drift < 1))
    let focused = responder != nil && writing.window?.firstResponder === responder
    let live = session.runs.first { $0.id == runID }
    let stored = live?.answer == text && live?.status.isActive == true
    return ["sequence": sequence, "answer_characters": text.count, "rendered_tail": rendered,
      "code_visible": codeVisible, "active_answer_exact": stored, "selection": selection ?? [:], "selected_text_visible": selectedVisible, "responder_preserved": focused,
      "pdf_source_point_visible": sourceVisible, "pdf_source_xy": [readingPoint.x, readingPoint.y],
      "pdf_scroll_delta_pt": scrollDelta, "pdf_origin_drift_pt": drift, "pdf_page_before": page + 1, "pdf_page_after": currentPage + 1,
      "preserved": rendered && codeVisible && selectedVisible && focused && stored && pdfPreserved]
  }

  func finish() async throws {
    try replay.emit("", to: 0, finish: true)
    try await wait("完整回答已落盘") {
      guard let run = try self.session.store?.run(self.runID) else { return false }
      return run.status == .completed && run.answer == self.text
    }
  }
}
