import AppKit
import AtlasCore
import SwiftUI
import Testing
import WebKit

@testable import LivingAtlas

@MainActor
struct AnswerReaderTests {
  private func findWebView(_ root: NSView) -> WKWebView? {
    if let view = root as? WKWebView { return view }
    return root.subviews.lazy.compactMap { findWebView($0) }.first
  }

  private func until(_ check: () async throws -> Bool) async throws {
    let limit = Date().addingTimeInterval(8)
    while !(try await check()), Date() < limit { try await Task.sleep(for: .milliseconds(30)) }
    let result = try await check()
    try #require(result)
  }

  private func evaluate(
    _ script: String, in view: WKWebView, arguments: [String: Any] = [:]
  ) async throws -> Any? {
    try await view.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .defaultClient)
  }

  @Test func onlyNaturalAnswerHeightAffectsCanvasLayout() async throws {
    let paragraph = "逐段核对回答和原句，再决定是否继续追问。"
    let short = String(repeating: paragraph + "\n\n", count: 6)
    let long = String(repeating: short, count: 10)
    var heights: [Double] = []
    func reader(_ text: String, natural: Bool) -> AnswerReader {
      AnswerReader(text: text, measured: { heights.append($0) }, naturalCanvasHeight: natural, canvasWheelEnabled: true)
    }
    let host = NSHostingView(rootView: reader(short, natural: false))
    let window = NSWindow(contentRect: .init(x: 40, y: 40, width: 410, height: 280),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await until { findWebView(host) != nil }
    let web = try #require(findWebView(host))
    func waitForParagraphs(_ count: Int) async throws {
      try await until {
        try await evaluate("return document.querySelectorAll('article > p').length", in: web) as? Int == count
      }
      _ = try await evaluate("return document.querySelector('article').getBoundingClientRect().height", in: web)
      try await Task.sleep(for: .milliseconds(200))
    }
    try await waitForParagraphs(6)
    #expect(heights.isEmpty)
    host.rootView = reader(short, natural: true)
    try await until { (heights.last ?? 0) > 100 }
    let shortHeight = try #require(heights.last)
    host.rootView = reader(short, natural: false)
    try await until { try await evaluate("return document.documentElement.style.overflowY", in: web) as? String == "" }
    let count = heights.count
    host.rootView = reader(long, natural: false)
    try await waitForParagraphs(60)
    #expect(heights.count == count)
    host.rootView = reader(long, natural: true)
    try await until { (heights.last ?? 0) > 5 * shortHeight }
    #expect(findWebView(host) === web)
  }

  @Test func canvasWheelFollowsRenderedOverflowAndReadingBoundaries() async throws {
    let body = "一行正文。\n\n```swift\n" + String(repeating: "print(1234); ", count: 30) +
      "\n```\n\n" + String(repeating: "长段落。\n\n", count: 25)
    let host = NSHostingView(rootView: AnswerReader(text: body, measured: { _ in }, canvasWheelEnabled: true))
    let window = NSWindow(contentRect: CGRect(x: 30, y: 30, width: 400, height: 240),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await until { findWebView(host) != nil }
    let web = try #require(findWebView(host))
    let reader = try #require(web.navigationDelegate as? AnswerReader.Coordinator)
    try await until { reader.wheelLayoutReady && reader.scrollsInside(web, at: .zero, dx: 0, dy: -5) }
    func horizontal(at selector: String, dx: CGFloat = -7) async throws -> Bool {
      let xy = try #require(try await evaluate(
        "const r=document.querySelector(selector).getBoundingClientRect();return [r.x+8,r.y+8]",
        in: web, arguments: ["selector":selector]) as? [Double])
      let local = CGPoint(x: xy[0], y: web.isFlipped ? xy[1] : web.bounds.height - xy[1])
      return reader.scrollsInside(web, at: web.convert(local, to: nil), dx: dx, dy: 0)
    }
    #expect(try await horizontal(at: "article p") == false)
    #expect(try await horizontal(at: "pre"))
    #expect(try await horizontal(at: "pre", dx: 7) == false)
    #expect(!reader.scrollsInside(web, at: .zero, dx: 0, dy: 5))
    _ = try await evaluate("window.scrollTo(0,document.scrollingElement.scrollHeight);return scrollY", in: web)
    try await until { !reader.scrollsInside(web, at: .zero, dx: 0, dy: -5) && reader.scrollsInside(web, at: .zero, dx: 0, dy: 5) }
  }

  @Test func writingPreviewHandsWheelBackAtDocumentBoundary() async throws {
    let page = try WrittenMarkdown.parse(String(repeating: "正文段落。\n\n", count: 60))
    let host = NSHostingView(rootView: WritingPreview(page: page, marks: [], focus: nil, onSelect: { _ in })
      .environment(\.canvasTextCoordinates, MapCoordinates()))
    let window = NSWindow(contentRect: CGRect(x: 30, y: 30, width: 400, height: 240),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await until { findWebView(host) != nil }
    let web = try #require(findWebView(host))
    let point = web.convert(CGPoint(x: 40, y: 40), to: nil)
    func canRead(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
      CanvasWheelRouting.readerCanScroll(hit: web, windowPoint: point, dx: dx, dy: dy)
    }
    try await until { canRead(0, -5) }
    #expect(!canRead(0, 5))
    #expect(!canRead(-5, 0))
    _ = try await evaluate("window.scrollTo(0,document.scrollingElement.scrollHeight); return scrollY", in: web)
    try await until { !canRead(0, -5) && canRead(0, 5) }
  }

  @Test func liveMarkdownShowsFormattingAndKeepsSelectionAndReadingPosition() async throws {
    let start = """
      **差别解释**

      原文：“进程结束后，ViewModel 中的对象也随之释放。”这句话直接说明的是**进程结束**场景。

      > 进程结束后对象也随之释放。

      | 输入 | 结果 |
      | --- | --- |
      | 搜索词 | 重新查询 |

      - **原文引用**：保留 `ViewModel`。
      - **延伸解释**：页面旋转属于配置更改。

      1. 只保存查询键。
      2. 重新加载结果。

      ```kotlin
      val empty = "<img src='https://example.invalid/untrusted'>"
      ```

      <script>window.intruded=true</script> ![外图](https://example.invalid/x)
      """
    let filler = (1...46).map { "对照第 \($0) 段与原文证据。" }.joined(separator: "\n\n")
    let base = start + "\n\n" + filler + "\n\n" + "未完成的段落：**选中的文字"
    let host = NSHostingView(rootView: AnswerReader(text: base))
    let window = NSWindow(
      contentRect: NSRect(x: 30, y: 40, width: 560, height: 320), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    host.layoutSubtreeIfNeeded()
    var web: WKWebView?
    try await until {
      web = findWebView(host)
      return web != nil
    }
    let view = try #require(web)
    func js(_ script: String) async throws -> Any? {
      try await evaluate(script, in: view)
    }
    try await until {
      (try? await js("return document.querySelector('p strong')?.textContent")) as? String == "差别解释"
    }
    #expect(
      try await js("return document.querySelector('table tbody td')?.textContent") as? String
        == "搜索词")
    #expect(
      try await js("return document.querySelector('blockquote')?.textContent.trim()") as? String
        == "进程结束后对象也随之释放。")

    #expect(AtlasTypeface.reading.native(16).fontName == "LXGWWenKaiLite-Regular")
    #expect(AtlasTypeface.reading.native(16, weight: .semibold).fontName == "LXGWWenKaiLite-Medium")
    #expect(AtlasTypeface.code.native(14).fontName == "FiraCode-Regular")
    let fonts = try await js("""
      await document.fonts.ready;
      const loaded = [...document.fonts].filter(face => face.status === 'loaded').map(face => face.family);
      const code = getComputedStyle(document.querySelector('pre code'));
      return loaded.includes('AtlasWenKai') && loaded.includes('AtlasFira') &&
        getComputedStyle(document.querySelector('p')).fontFamily.startsWith('AtlasWenKai') &&
        code.fontFamily.startsWith('AtlasFira') && code.fontFeatureSettings.includes('"calt"') && !code.fontFeatureSettings.includes('"calt" 0');
      """)
    #expect(fonts as? Bool == true)
    let expected = try await js(
      """
      return document.querySelectorAll('ul li').length===2&&document.querySelectorAll('ol li').length===2&&
        document.querySelector('li code').textContent==='ViewModel'&&document.querySelector('.language').textContent==='kotlin'&&
        document.querySelector('pre code').textContent.includes('<img src=')&&document.querySelectorAll('script,img,a,iframe').length===0&&
        document.querySelector('article').textContent.includes('<script>window.intruded=true</script>')&&
        performance.getEntriesByType('resource').every(e =>
          ['atlas-font://bundle/LXGWWenKaiLite-Regular.ttf', 'atlas-font://bundle/LXGWWenKaiLite-Medium.ttf', 'atlas-font://bundle/FiraCode-Regular.ttf'].includes(e.name));
      """)
    #expect(expected as? Bool == true)
    _ = try await js(
      """
      const t=document.querySelector('article').lastElementChild.lastChild;
      const i=t.textContent.indexOf('选中的文字');window.getSelection().setBaseAndExtent(t,i,t,i+5);
      window.scrollTo(0,180);return true;
      """)
    let before = try #require(try await js("return window.scrollY") as? Int)
    #expect(before > 0)
    host.rootView = AnswerReader(text: base + "**，下一段仍在生成。", streaming: true)
    try await until {
      (try? await js(
        "return document.querySelector('article').lastElementChild.querySelector('strong')?.textContent"
      )) as? String == "选中的文字"
    }
    #expect(try await js("return getSelection().toString()") as? String == "选中的文字")
    #expect(try await js("return window.scrollY") as? Int == before)
    #expect(try await js("return !document.getElementById('latest').hidden") as? Bool == true)
    _ = try await js("document.getElementById('latest').click(); return true")
    #expect(try await js("return document.getElementById('latest').hidden && window.scrollY + innerHeight >= document.documentElement.scrollHeight - 3") as? Bool == true)
    // Selecting a previous completed paragraph must preserve its actual text node as well.
    _ = try await js(
      "const n=document.querySelector('strong').firstChild;window.chosen=n;getSelection().setBaseAndExtent(n,0,n,4);return true;"
    )
    host.rootView = AnswerReader(text: base + "**，下一段仍在生成。\n\n**已完成**")
    try await until {
      (try? await js("return document.querySelector('article').lastElementChild.textContent"))
        as? String == "已完成"
    }
    #expect(
      try await js(
        "return getSelection().anchorNode===window.chosen && getSelection().toString()==='差别解释'")
        as? Bool == true)
  }
  @Test func fragmentedTableAndMathSurviveStopAndReopen() async throws {
    let partial = #"""
      | 状态 | 处理方式 | 说明 |
      |---|---|---|
      | 搜索框当前输入文本 `queryDraft` | 保留 | 可放 `SavedStateHandle` |
      | 已提交的搜索词 `query` | 保留 | 恢复后重新发起搜索 |

      行内 $x^2$ 和 \(y_1\)，代码 `$z$`。

      \[
      \frac{a}{b}
      \]

      $$
      \sqrt{2}
      $$

      未写完的公式 $\frac{1}
      """#
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let runID: String
    let layout = """
      const display = document.querySelector('.math-block mfrac')?.getBoundingClientRect();
      return document.querySelectorAll('thead th').length === 3 &&
        document.querySelectorAll('tbody td').length === 6 &&
        document.querySelector('tbody code')?.textContent === 'queryDraft' &&
        document.querySelectorAll('.math-inline math').length === 2 &&
        document.querySelector('.math-block msqrt') !== null && display?.height > 0 &&
        document.querySelectorAll('code math').length === 0 &&
        document.querySelector('article').lastElementChild.textContent === tail &&
        performance.getEntriesByType('resource').every(e =>
          ['atlas-font://bundle/LXGWWenKaiLite-Regular.ttf', 'atlas-font://bundle/LXGWWenKaiLite-Medium.ttf', 'atlas-font://bundle/FiraCode-Regular.ttf'].includes(e.name));
      """
    let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 430, height: 340),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    func mount(_ text: String) async throws -> WKWebView {
      let host = NSHostingView(rootView: AnswerReader(text: text))
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      var web: WKWebView?
      try await until {
        web = findWebView(host)
        guard let web else { return false }
        return (try? await evaluate("return typeof renderAnswer === 'function'", in: web)) as? Bool == true
      }
      return try #require(web)
    }
    let arguments = ["tail": String(partial.split(separator: "\n").last!)]
    do {
      let view = try await mount("")
      let store = try AtlasStore(directory: directory)
      runID = try store.start(question: "恢复时保留什么？").id
      let script = """
        let received = '';
        for (const c of sample) { received += c; window.renderAnswer(received); }
        """ + layout
      #expect(try await evaluate(script, in: view, arguments: arguments.merging(["sample": partial]) { a, _ in a }) as? Bool == true)
      try store.append(partial, to: runID)
      try store.finish(runID, status: .cancelled)
      window.contentView = nil
    }
    let reopened = try AtlasStore(directory: directory).run(runID)
    #expect(reopened.status == .cancelled && reopened.answer == partial)
    let view = try await mount(reopened.answer)
    try await until { (try? await evaluate(layout, in: view, arguments: arguments)) as? Bool == true }
  }
}
