import AppKit
@testable import AtlasCore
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
    let text = """
      # Details

      [设计稿](资料/原型 方案.pdf) · [Example](https://example.com)

      [[评审/方案: Draft + 1|打开评审]] · [本站](#ATLAS:review-slug)

      | [[notes|笔记]] | 完成 |
      | --- | --- |
      | [[map\\|地图]] | 待办 |

      `[code](ignore.pdf) [[代码]]` \\[[转义]] [[]]
      """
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
      if ready == 6 { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    let links = try await web.evaluateJavaScript("Array.from(document.querySelectorAll('article a'), a => a.href)")
    let urls = try #require(links as? [String]).compactMap { URL(string: $0) }
    #expect(urls.count == 6)
    let local = try #require(urls.first)
    #expect(BoardInlineLink.localPath(in: local) == "资料/原型 方案.pdf")
    #expect(urls.dropFirst().first?.host == "example.com")
    #expect(urls.compactMap(BoardInlineLink.jumpTarget(in:)) == ["评审/方案: Draft + 1", "review-slug", "notes", "map"])
    _ = try await web.evaluateJavaScript("document.querySelector('article a').click(); 1")
    for _ in 0..<40 where opened == nil { try await Task.sleep(for: .milliseconds(25)) }
    #expect(opened == local)
    opened = nil
    _ = try await web.evaluateJavaScript("document.querySelector('article a.atlas-jump').click(); 1")
    for _ in 0..<40 where opened == nil { try await Task.sleep(for: .milliseconds(25)) }
    #expect(opened.flatMap(BoardInlineLink.jumpTarget(in:)) == "评审/方案: Draft + 1")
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

  @Test func wikiLinkKeepsMixedFontsAndRoundTripsTheTarget() throws {
    let query = "资料/评审: Draft + % #"
    let attributed = BoardInlineAttributedCache.attributed("[[\(query)|评审Draft]]", size: 14, tone: .tableCell,
      readingStyle: .wenkai, baseColor: .primary, boldColor: .primary)
    #expect(String(attributed.characters) == "评审Draft")
    let runs = Array(attributed.runs)
    #expect(runs.count == 2)
    #expect(runs.first?.font == .custom(AtlasTypeface.reading.rawValue, fixedSize: 14))
    #expect(runs.last?.font == .custom(AtlasTypeface.latinHand.rawValue, fixedSize: 14 * 1.02))
    let url = try #require(runs.first?.link)
    #expect(url.absoluteString.hasPrefix("atlas-open://jump?target="))
    #expect(runs.allSatisfy { $0.link == url && $0.backgroundColor == AtlasPalette.blueInk.opacity(0.10) })
    #expect(BoardInlineLink.destination(for: url, workspaceRoot: FileManager.default.temporaryDirectory) == .atlasJump(query))
  }

  @Test func resolvesTargetsInPriorityOrderWithNormalizedNames() {
    func region(_ id: String, _ title: String) -> CanvasRegion {
      .init(id: id, viewID: "atlas", title: title, topicID: nil, parentID: nil,
        frame: CGRect(x: 0, y: 0, width: 200, height: 100), collapsed: false, revision: 1)
    }
    func entry(_ id: String, sourceKey: String? = nil) -> MapEntry {
      var board = BoardPlacement(presentation: .standard)
      board.sourceKey = sourceKey
      return .init(id: id, kind: "content", target: id, x: 0, y: 0, expanded: false, board: board)
    }
    let regions = [region("review-zone", "Design Review"), region("archive", "Review Archive"),
      region("archive-old", "Review Archive Previous Years")]
    let entries = [entry("review-zone"), entry("summary-card", sourceKey: "asset-sync-clean"),
      entry("agenda-card"), entry("long-card")]
    let cards: [String: BoardCard] = [
      "review-zone": .init(title: "Design Review", body: "", ocr: nil),
      "summary-card": .init(title: "Readout", body: "", ocr: nil),
      "agenda-card": .init(title: "**Planning Notes**", body: "", ocr: nil),
      "long-card": .init(title: "Planning Notes and Follow-ups", body: "", ocr: nil),
    ]
    let boards = [
      AtlasCanvasView(id: "board-2", title: "Team Roadmap", cardCount: 0, regionCount: 0, order: 1),
      AtlasCanvasView(id: "board-3", title: "Archive", cardCount: 0, regionCount: 0, order: 2),
    ]
    func resolve(_ query: String) -> BoardAtlasJumpTarget? {
      BoardAtlasJumpResolver.resolve(query, regions: regions, entries: entries, cards: cards, canvases: boards)
    }
    #expect(resolve(" Review / Zone ") == .region(id: "review-zone"))
    #expect(resolve(" DESIGN-review… ") == .region(id: "review-zone"))
    #expect(resolve("Summary Card") == .card(id: "summary-card"))
    #expect(resolve("asset sync   CLEAN") == .card(id: "summary-card"))
    #expect(resolve("planning-notes") == .card(id: "agenda-card"))
    #expect(resolve("Notes") == .card(id: "agenda-card"))
    #expect(resolve("Review Archive Pre") == .region(id: "archive-old"))
    #expect(resolve("Review Arch") == .region(id: "archive"))
    #expect(resolve("Team：roadmap") == .board(canvasID: "board-2"))
    #expect(resolve("Board 2") == .board(canvasID: "board-2"))
    #expect(resolve("No Such Target") == nil)
    #expect(resolve("/…") == nil)
  }

  @Test func offlineBoardLinksUseActualRegionAndCardAnchors() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let region = try store.createMapRegion(title: "Review", frame: CGRect(x: 500, y: 0, width: 450, height: 360))
    let reserved = try store.createMapRegion(title: "Reserved", frame: CGRect(x: 1000, y: 0, width: 450, height: 360))
    _ = try store.addBoardReviewMark(targetID: reserved, note: "Discuss later")
    let target = try store.quickCaptureCard(title: "Decisions", body: "", regionID: region, at: .zero)
    _ = try store.quickCaptureCard(title: "Agenda",
      body: "[[Review|Review Area]] [Details](#atlas:Decisions) [[Reserved]] [[missing]]", at: CGPoint(x: 220, y: 180))
    let exporter = try BoardShareExporter(store)
    let file = directory.appendingPathComponent("board.html")
    try await exporter.html(to: file, selected: Set(exporter.plan.sections.map(\.id)))
    let html = try String(contentsOf: file, encoding: .utf8)
    #expect(html.contains("href=\"#g0\">Review Area</a>"))
    #expect(html.contains("id=\"g0\""))
    #expect(html.contains("href=\"#card-\(target.id)\">Details</a>"))
    #expect(html.contains("id=\"card-\(target.id)\""))
    #expect(html.contains("href=\"#review-region-0\">Reserved</a>"))
    #expect(html.contains("data-target=\"review-region-0\""))
    #expect(!html.contains("href=\"#atlas:"))
    try await exporter.html(to: file, selected: [BoardMarkdownSpecExporter.ungroupedID])
    let partial = try String(contentsOf: file, encoding: .utf8)
    #expect(!partial.contains("href=\"#card-") && !partial.contains("href=\"#g"))
  }

  #if DEBUG
  @Test func mountedWikiLinkFramesACollapsedRegionAndReturnsToTheSourceCamera() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let sourceRegion = try store.createMapRegion(title: "Agenda", frame: CGRect(x: 40, y: 40, width: 460, height: 420))
    let destinationFrame = CGRect(x: 900, y: 500, width: 410, height: 320)
    let targetRegion = try store.createMapRegion(title: "Review Area", frame: destinationFrame)
    try store.setRegionCollapsed(targetRegion, collapsed: true)
    _ = try store.quickCaptureCard(title: "[[Review Area|Open Review]]", body: "Discuss the draft.",
      regionID: sourceRegion, at: .zero)
    let other = try store.createCanvasView(title: "Planning Board")
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults) { _ in nil }
    session.store = store
    session.canvasViews = try store.canvasViews()
    session.area = .overview
    let host = NSHostingView(rootView: HostedLinkBoard(session: session))
    let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 820, height: 560),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(300))
    host.layoutSubtreeIfNeeded()
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    let initial = try #require(surface.cameraPresentation?())
    let link = try #require(BoardInlineMarkdown.parse("[[Review Area|Open Review]]").first?.link.flatMap(BoardInlineLink.encoded))
    let activate = try #require(surface.replayBoardInlineLink)
    activate(link)
    try await Task.sleep(for: .milliseconds(800))
    let pose = try #require(surface.cameraPresentation?())
    #expect(abs(pose.x + destinationFrame.midX * pose.zoom - surface.bounds.midX) < 1)
    #expect(abs(pose.y + destinationFrame.midY * pose.zoom - surface.bounds.midY) < 1)
    #expect(try store.canvasRegions().first { $0.id == targetRegion }?.collapsed == true)

    #expect(surface.boardBackLabel?() == AtlasL10n.BoardJump.back)
    let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: "[", charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33))
    #expect(surface.performKeyEquivalent(with: key))
    try await Task.sleep(for: .milliseconds(800))
    #expect(surface.cameraPresentation?() == initial)
    #expect(surface.goBack?() == false)

    let boardLink = try #require(BoardInlineLink.encoded("#atlas:planning-board"))
    surface.replayBoardInlineLink?(boardLink)
    try await Task.sleep(for: .milliseconds(300))
    #expect(session.store?.canvasID == other.id)
    let otherSurface = try #require(CanvasHistoryRoute.canvas(in: window))
    #expect(otherSurface.boardBackLabel?() == AtlasL10n.BoardJump.back)
    #expect(otherSurface.performKeyEquivalent(with: key))
    try await Task.sleep(for: .milliseconds(800))
    #expect(session.store?.canvasID == store.canvasID)
    #expect(CanvasHistoryRoute.canvas(in: window)?.cameraPresentation?() == initial)
  }
  #endif

  private static func webView(in view: NSView) -> WKWebView? {
    if let web = view as? WKWebView { return web }
    return view.subviews.lazy.compactMap { webView(in: $0) }.first
  }
}

private struct HostedLinkBoard: View {
  @ObservedObject var session: Session

  var body: some View {
    if let store = session.store {
      MapOverview(s: session, store: store).id(store.canvasID)
    }
  }
}
