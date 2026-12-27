import AppKit
import Foundation
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAYOfflineHTMLClozeProgressTests {
  @Test func offlineHTMLTracksClozeProgressAndCompletionInLiveWebView() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    _ = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "箱庭探索用 {{认知突破}} 替代数值钥匙，并通过 {{结构同构}} 促成跨界迁移。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )

    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    #expect(html.contains("<kbd>C</kbd>"))
    #expect(html.contains("cloze-complete"))

    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1080, height: 680))
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 1080, height: 680),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = web
    window.orderFront(nil)
    defer {
      web.navigationDelegate = nil
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }

    final class Delegate: NSObject, WKNavigationDelegate {
      let onDone: () -> Void
      init(_ onDone: @escaping () -> Void) { self.onDone = onDone }
      func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onDone() }
    }
    var delegate: Delegate?
    let loaded = AsyncStream<Void> { cont in
      let d = Delegate { cont.yield(); cont.finish() }
      delegate = d
      web.navigationDelegate = d
      web.loadHTMLString(html, baseURL: nil)
    }
    for await _ in loaded {}
    _ = delegate
    try await Task.sleep(for: .milliseconds(250))

    let initialLabel = try #require(try await web.evaluateJavaScript("document.getElementById('cloze-study').textContent") as? String)
    #expect(!initialLabel.contains("0/2"))

    // Activate Study Cloze -> 0/2
    _ = try await web.evaluateJavaScript("document.getElementById('cloze-study').click()")
    let armedLabel = try #require(try await web.evaluateJavaScript("document.getElementById('cloze-study').textContent") as? String)
    #expect(armedLabel.contains("0/2"))
    let armedComplete = (try await web.evaluateJavaScript("document.getElementById('cloze-study').classList.contains('cloze-complete')") as? Bool) ?? true
    #expect(armedComplete == false)

    // Reveal first blank -> 1/2
    _ = try await web.evaluateJavaScript("document.querySelectorAll('#world mark.atlas-cloze')[0].click()")
    let midLabel = try #require(try await web.evaluateJavaScript("document.getElementById('cloze-study').textContent") as? String)
    #expect(midLabel.contains("1/2"))

    // Reveal second blank -> 2/2 + .cloze-complete!
    _ = try await web.evaluateJavaScript("document.querySelectorAll('#world mark.atlas-cloze')[1].click()")
    let doneLabel = try #require(try await web.evaluateJavaScript("document.getElementById('cloze-study').textContent") as? String)
    #expect(doneLabel.contains("2/2"))
    let doneComplete = (try await web.evaluateJavaScript("document.getElementById('cloze-study').classList.contains('cloze-complete')") as? Bool) ?? false
    #expect(doneComplete == true)

    // Turn off Study Cloze -> resets cleanly to base label
    _ = try await web.evaluateJavaScript("document.getElementById('cloze-study').click()")
    let resetLabel = try #require(try await web.evaluateJavaScript("document.getElementById('cloze-study').textContent") as? String)
    #expect(resetLabel == initialLabel)
  }
}
