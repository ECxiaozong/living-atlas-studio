import AppKit
import AtlasCore
import SwiftUI
import Testing
import WebKit
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct BoardInlineMarkdownTests {
  @Test func attributedLinksRouteInTheCurrentWorkspace() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let materials = root.appendingPathComponent("资料", isDirectory: true)
    let directory = root.appendingPathComponent("Demo.pdf", isDirectory: true)
    try FileManager.default.createDirectory(at: materials, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let pdf = materials.appendingPathComponent("原型 方案.pdf")
    var bounds = CGRect(x: 0, y: 0, width: 240, height: 320)
    let context = try #require(CGContext(pdf as CFURL, mediaBox: &bounds, nil))
    context.beginPDFPage(nil)
    context.endPDFPage()
    context.closePDF()
    for name in ["preview.htm", "clip.webm", "notes #1+2.txt"] {
      try Data("Sample".utf8).write(to: root.appendingPathComponent(name))
    }

    let cases: [(label: String, raw: String, destination: BoardInlineLink.Destination)] = [
      ("网站", "https://example.com", .external(try #require(URL(string: "https://example.com")))),
      ("邮件", "mailto:hello@example.com", .external(try #require(URL(string: "mailto:hello@example.com")))),
      ("设计稿", "资料/原型 方案.pdf", .theater(.init(kind: .file, source: "资料/原型 方案.pdf"))),
      ("目录", directory.path, .external(directory.resolvingSymlinksInPath())),
      ("网页", "./preview.htm", .theater(.init(kind: .web, source: "./preview.htm"))),
      ("视频", "clip.webm", .theater(.init(kind: .video, source: "clip.webm"))),
      ("文档", "./notes #1+2.txt", .external(root.appendingPathComponent("notes #1+2.txt").resolvingSymlinksInPath())),
      ("缺失", "missing.pdf", .unavailable),
      ("越界", "../outside.pdf", .unavailable),
    ]
    for (label, raw, destination) in cases {
      let markdown = "正文 [\(label)](\(raw)) 结束"
      let value = BoardInlineAttributedCache.attributed(markdown, size: 14, baseColor: .primary, boldColor: .primary)
      #expect(String(value.characters) == "正文 \(label) 结束")
      let url = try #require(value.runs.compactMap(\.link).first)
      #expect(value.runs.filter { $0.link == nil }.count == 2)
      #expect(BoardInlineLink.destination(for: url, workspaceRoot: root) == destination)
      if !raw.contains(":") { #expect(BoardInlineLink.localPath(in: url) == raw) }
      let cached = BoardInlineAttributedCache.attributed(markdown, size: 14, baseColor: .primary, boldColor: .primary)
      #expect(cached == value)
    }
    let local = try #require(BoardInlineLink.encoded("资料/原型 方案.pdf"))
    #expect(BoardInlineLink.destination(for: local, workspaceRoot: materials) == .unavailable)
    #expect(BoardInlineLink.encoded("javascript:alert(1)") == nil)
    #expect(BoardInlineLink.encoded("//example.com/path") == nil)
  }

  @Test func richDetailLinksPreserveLocalPathsAndUseTheSameHandler() async throws {
    var opened: URL?
    let text = "# Details\n\n[设计稿](资料/原型 方案.pdf) · [Example](https://example.com)\n\n`[code](ignore.pdf)`"
    let host = NSHostingView(rootView: AnswerReader(text: text, onLink: { opened = $0 }))
    let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 560, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    host.layoutSubtreeIfNeeded()
    let web = try #require(Self.webView(in: host))
    for _ in 0..<100 {
      let ready = try? await web.evaluateJavaScript("document.querySelectorAll('article a').length") as? Int
      if ready == 2 { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    let links = try await web.evaluateJavaScript("Array.from(document.querySelectorAll('article a'), a => a.href)")
    let urls = try #require(links as? [String]).compactMap { URL(string: $0) }
    #expect(urls.count == 2)
    let local = try #require(urls.first)
    #expect(BoardInlineLink.localPath(in: local) == "资料/原型 方案.pdf")
    #expect(urls.last?.host == "example.com")
    _ = try await web.evaluateJavaScript("document.querySelector('article a').click(); 1")
    for _ in 0..<40 where opened == nil { try await Task.sleep(for: .milliseconds(25)) }
    #expect(opened == local)
  }

  @Test func plainAndLinkedTextKeepSeparateCachedAttributes() {
    let plain = BoardInlineAttributedCache.attributed("Details", size: 14, baseColor: .primary, boldColor: .primary)
    let link = BoardInlineAttributedCache.attributed("[Details](docs/案 卷.pdf)", size: 14, baseColor: .primary, boldColor: .primary)
    #expect(String(plain.characters) == String(link.characters))
    #expect(plain.runs.allSatisfy { $0.link == nil })
    #expect(link.runs.allSatisfy { $0.link.flatMap(BoardInlineLink.localPath(in:)) == "docs/案 卷.pdf" })
  }

  @Test func boardTitlesAndSummariesKeepCompleteMarkdownLinks() throws {
    let online = "[Website](https://example.com)"
    let local = "[查看稿件，评审方案](资料/甲｜乙 终稿.pdf)"
    let source = BoardSource(id: "source", version: "revision", title: "Draft",
      body: "# Notes\n- \(online)\n- \(local)：检查附件")
    let nodes = try BoardDocumentParser.parse(source).nodes.filter { $0.role == .outline }
    #expect(nodes.map(\.title) == [online, local])
    #expect(nodes.map(\.body) == [online, "检查附件"])
    let reading = BoardReadingText(title: local, body: local)
    #expect(reading.title == local && reading.summary.isEmpty)
  }

  private static func webView(in view: NSView) -> WKWebView? {
    if let web = view as? WKWebView { return web }
    return view.subviews.lazy.compactMap { webView(in: $0) }.first
  }
}
