import AppKit
import Foundation
import Testing
import WebKit
@testable import LivingAtlas

/// Diagnostic microbenchmark. Measures the production reader in one WebContent process, separately from canvas frames.
@MainActor struct AnswerRenderingProfileTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_READER_PROFILE"] != nil))
  func profileGrowingMarkdown() async throws {
    let output = try #require(ProcessInfo.processInfo.environment["ATLAS_READER_PROFILE"])
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("验证/Codex画布追问/运行.json")
    let record = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any])
    let runs = try #require(record["runs"] as? [[String: Any]])
    let answer = try #require(runs.last?["answer"] as? String)
    let config = WKWebViewConfiguration()
    let world = WKContentWorld.defaultClient
    config.userContentController.addUserScript(WKUserScript(source: AnswerMarkdown.install,
      injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 448, height: 400), configuration: config)
    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    view.loadHTMLString(AnswerMarkdown.document, baseURL: nil)
    let deadline = Date().addingTimeInterval(15)
    while Date() < deadline {
      if try await view.callAsyncJavaScript("return typeof renderAnswer === 'function'", arguments: [:],
          in: nil, contentWorld: world) as? Bool == true { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    let sample = #"""
      const root = document.querySelector('article');
      const originalParse = markdownit.prototype.parse;
      let parseTime = 0, parses = 0;
      markdownit.prototype.parse = function(...args) {
        const start = performance.now();
        try { return originalParse.apply(this, args); }
        finally { parseTime += performance.now() - start; parses++; }
      };
      const result = [];
      try {
        for (const copies of [1, 6, 48]) {
          let body = Array(copies).fill(answer).join('\n\n');
          renderAnswer(body, false);
          const stable = root.firstElementChild;
          const changes = new MutationObserver(() => {});
          changes.observe(root, {childList: true});
          const samples = [];
          for (let i = 0; i < 60; i++) {
            body += i % 6 === 0 ? '\n\n继续核对' : '恢复时的条件。';
            parseTime = 0; parses = 0;
            const start = performance.now();
            renderAnswer(body, true);
            const rendered = performance.now();
            const height = root.offsetHeight;
            const read = performance.now();
            samples.push({parse_ms:parseTime, parses, render_ms:rendered-start, forced_read_ms:read-rendered,
              changed_blocks:changes.takeRecords().length, height});
          }
          changes.disconnect();
          result.push({copies, final_characters:Array.from(body).length, prefix_node_retained:stable===root.firstElementChild,
            final_block_visible_in_dom:root.textContent.endsWith('恢复时的条件。'), samples});
        }
      } finally { markdownit.prototype.parse = originalParse; }
      return JSON.stringify(result);
      """#
    let raw = try #require(try await view.callAsyncJavaScript(sample, arguments: ["answer": answer],
      in: nil, contentWorld: world) as? String)
    let rows = try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
    for row in rows {
      #expect(row["prefix_node_retained"] as? Bool == true)
      #expect(row["final_block_visible_in_dom"] as? Bool == true)
      let records = try #require(row["samples"] as? [[String: Any]])
      #expect(records.count == 60 && records.allSatisfy { $0["parses"] as? Int == 1 })
    }
    try Data(raw.utf8).write(to: URL(fileURLWithPath: output), options: .withoutOverwriting)
  }
}
