import Foundation
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAHOfflineClozeStudyTests {
  private final class LoadObserver: NSObject, WKNavigationDelegate {
    var onFinish: (() -> Void)?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      onFinish?()
      onFinish = nil
    }
  }

  @Test func exportedHTMLOmitsStudyButtonWithoutClozesAndTogglesInPlaceWithClozes() async throws {
    // 1. Board without clozes omits #cloze-study button cleanly
    do {
      let f = try BoardProjectionFixture()
      defer { f.cleanUp() }
      _ = try f.store.quickCaptureCard(title: "普通卡片", body: "不含填空词条", at: .zero)
      let outFile = FileManager.default.temporaryDirectory.appendingPathComponent("WaveAH-plain-\(UUID().uuidString).html")
      defer { try? FileManager.default.removeItem(at: outFile) }
      _ = try await BoardShareExporter.export(f.store, format: "html", to: outFile)
      let html = try String(contentsOf: outFile, encoding: .utf8)
      #expect(!html.contains("id=\"cloze-study\""))
    }

    // 2. Board with clozes emits #cloze-study and supports live interactive mask + click-to-reveal in WKWebView
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    _ = try f.store.quickCaptureCard(
      title: "箱庭知识锁",
      body: "核心原则：{{认知突破}} 替代 {{数值钥匙}}。",
      status: BoardTag("核心", .slate),
      at: .zero
    )
    let outFile = FileManager.default.temporaryDirectory.appendingPathComponent("WaveAH-cloze-\(UUID().uuidString).html")
    defer { try? FileManager.default.removeItem(at: outFile) }
    _ = try await BoardShareExporter.export(f.store, format: "html", to: outFile)
    let html = try String(contentsOf: outFile, encoding: .utf8)
    #expect(html.contains("id=\"cloze-study\""))

    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 640))
    let observer = LoadObserver()
    web.navigationDelegate = observer
    await withCheckedContinuation { continuation in
      observer.onFinish = { continuation.resume() }
      web.loadHTMLString(html, baseURL: nil)
    }

    let state = try await web.evaluateJavaScript("""
      (() => {
        const btn = document.getElementById('cloze-study');
        const marks = [...document.querySelectorAll('mark.atlas-cloze')];
        const dialog = document.getElementById('card-reader');
        btn.click();
        const activeAfterClick = document.documentElement.classList.contains('cloze-study')
          && btn.getAttribute('aria-pressed') === 'true';
        marks[0].click();
        const revealedFirstOnly = marks[0].classList.contains('revealed')
          && !marks[1].classList.contains('revealed')
          && !dialog.open;
        document.dispatchEvent(new KeyboardEvent('keydown', { key: 'c', bubbles: true }));
        const disabledByShortcut = !document.documentElement.classList.contains('cloze-study')
          && btn.getAttribute('aria-pressed') === 'false';
        return JSON.stringify({ count: marks.length, activeAfterClick, revealedFirstOnly, disabledByShortcut });
      })()
      """) as? String
    let raw = try #require(state)
    let data = try #require(raw.data(using: .utf8))
    let decoded = try JSONDecoder().decode([String: IntOrBool].self, from: data)
    #expect(decoded["count"] == .int(2))
    #expect(decoded["activeAfterClick"] == .bool(true))
    #expect(decoded["revealedFirstOnly"] == .bool(true))
    #expect(decoded["disabledByShortcut"] == .bool(true))
  }

  private enum IntOrBool: Decodable, Equatable {
    case int(Int), bool(Bool)
    init(from decoder: Decoder) throws {
      let c = try decoder.singleValueContainer()
      if let b = try? c.decode(Bool.self) { self = .bool(b) }
      else { self = .int(try c.decode(Int.self)) }
    }
  }
}
