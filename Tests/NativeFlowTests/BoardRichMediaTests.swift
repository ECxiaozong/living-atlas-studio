import AppKit
import AtlasIPC
import AVFoundation
import GRDB
import PDFKit
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct BoardRichMediaTests {
  private static let block = """
     ~~~~atlas-media
     kind: web
     file: site/index.html
     title: Site preview
     # Preserve this comment and the unknown field.
     custom:  exact  spacing
     ~~~~
    """

  private static let lines = [
    "![caption](demo.mp4) <!-- atlas:clip -->", "![track](song.wav)",
    "![site](site/index.html)", "![remote](https://example.com/)", block,
  ]

  @Test func parsesIndependentMediaAndKeepsOriginalMarkdown() throws {
    let markdown = (["# Media"] + Self.lines + [
      "An inline ![track](song.wav) reference.",
      "```markdown\n![not-a-card](ignored.mp4)\n```",
      "![image](https://example.com/cover.png)",
      "![asset](poster.mov)",
      "![movie](https://example.com/demo.M4V?download=1)",
      "![file](<file:///tmp/sample%20audio.aac>)",
    ]).joined(separator: "\n\n")
    let source = BoardSource(id: "source", version: "version", title: "Media", body: markdown, images: ["poster.mov": "asset"])
    let nodes = try BoardDocumentParser.parse(source, moduleHeadingLevel: 1).nodes
    let cards = nodes.filter { $0.role == .media }
    #expect(cards.compactMap { $0.media?.kind } == [.video, .audio, .web, .web, .web, .video, .audio])
    #expect(Array(cards.prefix(Self.lines.count).map(\.body)) == Self.lines)
    #expect(cards.first?.key == "id/clip")
    #expect(nodes.contains { $0.role == .image && $0.imageReference == "poster.mov" })
    #expect(BoardMediaDescriptor.parse(Self.block.replacingOccurrences(of: "\n", with: "\r\n"))?.title == "Site preview")
    #expect(BoardMediaDescriptor.parse("```atlas-media\nkind: audio\nurl: https://example.com/stream\nposter: cover.png\nduration: 12.5\n```") ==
      .init(kind: .audio, source: "https://example.com/stream", poster: "cover.png", durationSeconds: 12.5))

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let web = try #require(cards[2].media)
    let resolved = resolveMediaURL(for: web, workspaceRoot: store.directory)
    #expect(resolved?.path == store.directory.resolvingSymlinksInPath().appendingPathComponent("site/index.html").path)
    let outside = root.deletingLastPathComponent()
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("outside"), withDestinationURL: outside)
    #expect(resolveMediaURL(for: .init(kind: .web, source: "../index.html"), workspaceRoot: root) == nil)
    #expect(resolveMediaURL(for: .init(kind: .web, source: "outside/index.html"), workspaceRoot: root) == nil)
    #expect(resolveMediaURL(for: .init(kind: .web, source: "/index.html"), workspaceRoot: root) == nil)
    #expect(resolveMediaURL(for: .init(kind: .video, source: "file://server/demo.mp4"), workspaceRoot: root) == nil)

    let stored = try store.canvasDatabase.write { db in
      try AtlasStore.createAgentBoardSource((["# Media"] + Self.lines).joined(separator: "\n\n"), title: "Media", db: db)
    }
    let plan = try store.planBoard(source: stored)
    try store.applyBoard(plan, selected: Set(plan.changes.map(\.id)), at: .zero)
    let exported = try BoardMarkdownSpecExporter.render(store: store).markdown
    for line in Self.lines { #expect(exported.contains(line)) }
    let reparsed = try BoardDocumentParser.parse(.init(id: "export", version: "version", title: "Export", body: exported))
    #expect(reparsed.nodes.compactMap(\.media) == cards.prefix(Self.lines.count).compactMap(\.media))
  }

  @Test func probesRealFirstFrameAndDuration() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let root = fixture.store.directory
    try await Self.writeVideo(to: root.appendingPathComponent("demo.mp4"))
    let cache = BoardMediaPreviewCache()
    let videoKey = BoardMediaPreviewCache.Key(workspace: root, descriptor: .init(kind: .video, source: "demo.mp4"))
    let frame = await cache.preview(videoKey, store: fixture.store)
    #expect(frame.nativeVideo)
    #expect(abs((frame.duration ?? 0) - 2) < 0.1)
    let image = try #require(frame.image, "The host must have an AVFoundation video decoder")
    #expect(image.size.width == 64)
    let firstFrame = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let pixel = try #require(NSBitmapImageRep(cgImage: firstFrame).colorAt(x: 32, y: 24)?.usingColorSpace(.deviceRGB))
    #expect(pixel.redComponent > pixel.greenComponent)
    #expect(cache.cached(videoKey)?.image === image)
  }

  @Test func syncsLocalFileCardsAndExportsTheirCovers() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let root = fixture.store.directory
    let pdf = root.appendingPathComponent("Reference pages.PDF")
    try Self.writePDF(to: pdf)
    let folder = root.appendingPathComponent("Materials", isDirectory: true)
    let app = root.appendingPathComponent("Sample.app", isDirectory: true)
    for directory in [folder, app] {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let file = root.appendingPathComponent("project.godot")
    try Data("config_version=5".utf8).write(to: file)
    let cover = root.appendingPathComponent("cover.jpg")
    try Self.solidFrame(1).write(to: cover)

    let pdfLine = "![Reference](<Reference pages.PDF>) <!-- atlas:reference -->"
    let posterBlock = """
    ~~~atlas-media
    kind: file
    file: Reference pages.PDF
    poster: cover.jpg
    title: Poster
    # This comment and the custom field are preserved.
    custom:  extra  spaces
    ~~~
    """
    let directoryBlock = BoardMediaDescriptor(kind: .file, source: folder.path, title: "Materials").markdown
    let appBlock = BoardMediaDescriptor(kind: .file, source: app.lastPathComponent).markdown
    let fileBlock = BoardMediaDescriptor(kind: .file, source: file.lastPathComponent).markdown
    let missingBlock = BoardMediaDescriptor(kind: .file, source: "missing.pdf", poster: "missing-cover.png").markdown
    let blocks = [pdfLine, posterBlock, directoryBlock, appBlock, fileBlock, missingBlock]
    let markdown = (["# Local references"] + blocks).joined(separator: "\n\n")
    let parsed = try BoardDocumentParser.parse(.init(id: "source", version: "version", title: "References", body: markdown))
    let descriptors = parsed.nodes.compactMap(\.media)
    #expect(parsed.nodes.filter { $0.role == .media }.map(\.body) == blocks)
    #expect(descriptors.count == blocks.count)
    #expect(descriptors.allSatisfy { $0.kind == .file && $0.preferredSize == CGSize(width: 340, height: 220) })
    #expect(BoardMediaDescriptor.parse("![Remote](https://example.com/spec.pdf)")?.kind == .web)
    #expect(BoardMediaDescriptor.parse("```atlas-media\nkind: file\nurl: https://example.com/spec.pdf\n```") == nil)
    #expect(BoardMediaDescriptor.resolveLocalFile(".", workspaceRoot: root)?.path == root.resolvingSymlinksInPath().path)
    #expect(availableMediaURL(for: descriptors[2], workspaceRoot: root)?.hasDirectoryPath == true)
    #expect(availableMediaURL(for: descriptors[5], workspaceRoot: root) == nil)
    #expect([folder, app, file].allSatisfy(CanvasPasteboard.droppedURL))
    #expect(!CanvasPasteboard.isMediaFile(pdf))

    let service = AtlasAgentService()
    func command(_ method: String, _ params: [String: AgentValue], in store: AtlasStore) throws -> AgentValue {
      try service.dispatch(.init(method: method, workspace: store.workspaceID, params: params, capability: ""),
        store: store, grant: .full)
    }
    let creation = try command("board.create", ["title": .string("Local references"), "markdown": .string(markdown),
      "apply": .bool(true)], in: fixture.store)
    let board = try #require(creation.fields?["board_id"]?.text)
    let store = fixture.store.canvas(try fixture.store.activeCanvasID())
    let original = try #require(try store.atlasMap().entries.first { $0.board?.sourceKey == "id/reference" })
    let revisedLine = pdfLine.replacingOccurrences(of: "[Reference]", with: "[Updated reference]")
    let revision = markdown.replacingOccurrences(of: pdfLine, with: revisedLine)
    _ = try command("board.sync", ["board": .string(board), "markdown": .string(revision), "apply": .bool(true)], in: store)
    let entries = try store.atlasMap().entries
    #expect(entries.first { $0.id == original.id }?.board?.media?.title == "Updated reference")
    let health = try command("board.doctor", ["board": .string(board)], in: store).decoded(BoardHealthReport.self)
    #expect(Set(health.findings.filter { $0.kind == .missingMediaFile }.compactMap(\.file)) == ["missing.pdf", "missing-cover.png"])

    let cache = BoardMediaPreviewCache()
    let pdfKey = BoardMediaPreviewCache.Key(workspace: root, descriptor: descriptors[0])
    let preview = await cache.preview(pdfKey, store: store)
    let image = try #require(preview.image)
    let thumbnail = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let pixel = try #require(NSBitmapImageRep(cgImage: thumbnail).colorAt(x: thumbnail.width / 2, y: thumbnail.height / 2)?
      .usingColorSpace(.deviceRGB))
    #expect(pixel.redComponent > pixel.blueComponent)
    #expect(preview.pageCount == 2 && preview.isPDFCover)
    #expect(cache.cached(pdfKey)?.pageCount == 2 && cache.cached(pdfKey)?.image === image)
    let custom = await cache.preview(.init(workspace: root, descriptor: descriptors[1]), store: store)
    #expect(custom.image?.size == CGSize(width: 64, height: 48) && custom.pageCount == 2 && !custom.isPDFCover)
    for (index, kind) in [(2, BoardLocalFileKind.folder), (3, .application), (4, .document)] {
      let icon = await cache.preview(.init(workspace: root, descriptor: descriptors[index]), store: store)
      #expect(icon.fileKind == kind && icon.fileIcon != nil && icon.image == nil)
    }

    let (png, _, _, count) = try await BoardSnapshotRenderer.render(store, width: 900)
    #expect(count == entries.count && NSBitmapImageRep(data: png)?.pixelsWide == 900)
    let exportedPDF = root.appendingPathComponent("booklet.pdf")
    let exportedHTML = root.appendingPathComponent("board.html")
    let exportedMarkdown = root.appendingPathComponent("board.md")
    for (format, target) in [("pdf", exportedPDF), ("html", exportedHTML), ("markdown", exportedMarkdown)] {
      _ = try await BoardShareExporter.export(store, format: format, to: target)
    }
    #expect((PDFDocument(url: exportedPDF)?.pageCount ?? 0) > 0)
    let html = try String(contentsOf: exportedHTML, encoding: .utf8)
    #expect(html.components(separatedBy: "src=\"data:image/png;base64,").count == 3)
    #expect(html.contains("media-preview media-pdf"))
    #expect(html.contains("class=\"media-filename\">Materials</span>"))
    #expect(html.contains("class=\"media-filename\">project.godot</span>"))
    #expect(!html.contains(folder.path) && !html.contains("src=\"missing-cover.png"))
    let exported = try String(contentsOf: exportedMarkdown, encoding: .utf8)
    for block in [revisedLine] + blocks.dropFirst() { #expect(exported.contains(block)) }
    let reparsed = try BoardDocumentParser.parse(.init(id: "export", version: "version", title: "References", body: exported))
    let originalRevision = try BoardDocumentParser.parse(.init(id: "revision", version: "version", title: "References", body: revision))
    #expect(Set(reparsed.nodes.compactMap(\.media)) == Set(originalRevision.nodes.compactMap(\.media)))

    let coverEntry = try store.addBoardImage(BoardImage.decode(Data(contentsOf: cover)), at: .zero)
    let hash = try #require(coverEntry.board?.imageAsset)
    let hashCover = BoardMediaDescriptor(kind: .file, source: pdf.lastPathComponent, poster: hash)
    let fromAsset = await cache.preview(.init(workspace: root, descriptor: hashCover), store: store)
    #expect(fromAsset.image?.size == CGSize(width: 64, height: 48) && fromAsset.pageCount == 2 && !fromAsset.isPDFCover)
  }

  @Test func probesRealWaveformAndPlaysExclusively() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let root = fixture.store.directory
    let audio = root.appendingPathComponent("song.wav")
    try Self.writeWave(to: audio)
    let cache = BoardMediaPreviewCache()
    let audioKey = BoardMediaPreviewCache.Key(workspace: root, descriptor: .init(kind: .audio, source: "song.wav"))
    let wave = await cache.preview(audioKey, store: fixture.store)
    #expect(wave.waveform.count == 36)
    #expect((wave.waveform.max() ?? 0) > (wave.waveform.min() ?? 0) + 0.24)
    #expect(abs((wave.duration ?? 0) - 1) < 0.01)
    #expect(BoardMediaPreviewCache.fallbackWaveform("song.ogg") == BoardMediaPreviewCache.fallbackWaveform("song.ogg"))

    let hub = BoardAudioPlayerHub()
    defer { hub.stop() }
    let first = BoardAudioPlayerHub.Track(workspace: "test", canvas: "board", card: "one", url: audio)
    let second = BoardAudioPlayerHub.Track(workspace: "test", canvas: "board", card: "two", url: audio)
    hub.toggle(first, duration: wave.duration)
    #expect(hub.track == first && hub.playing)
    hub.toggle(first)
    #expect(!hub.playing)
    hub.seek(0.4)
    #expect(hub.elapsed == 0.4)
    hub.toggle(second, duration: wave.duration)
    #expect(hub.track == second && hub.playing && hub.elapsed == 0)
    hub.stop(workspace: "test", canvas: "other")
    #expect(hub.track == second)
    hub.stop(workspace: "test", canvas: "board")
    #expect(hub.track == nil && !hub.playing && hub.elapsed == 0 && hub.duration == 0)
  }

  @Test func boardCommandsDoctorSnapshotAndShareWithMissingMedia() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let root = fixture.store.directory
    try await Self.writeVideo(to: root.appendingPathComponent("demo.mp4"))
    try Self.writeWave(to: root.appendingPathComponent("song.wav"))
    let page = try Self.writeWebSite(in: root)
    try Self.solidFrame(0).write(to: root.appendingPathComponent("cover.jpg"))
    let videoBlock = "```atlas-media\nkind: video\nfile: demo.mp4\nposter: cover.jpg\ntitle: Field clip\n```"
    let markdown = (["# Reference media"] + Array(Self.lines.prefix(3)) + [Self.block, videoBlock]).joined(separator: "\n\n")
    let service = AtlasAgentService()
    func command(_ method: String, _ params: [String: AgentValue], in store: AtlasStore) throws -> AgentValue {
      let request = AgentRequest(method: method, workspace: store.workspaceID, params: params, capability: "")
      return try service.dispatch(request, store: store, grant: .full)
    }
    let creation = try command("board.create", ["title": .string("Reference media"), "markdown": .string(markdown),
      "apply": .bool(true)], in: fixture.store)
    let board = try #require(creation.fields?["board_id"]?.text)
    let store = fixture.store.canvas(try fixture.store.activeCanvasID())
    let clip = try #require(try store.atlasMap().entries.first { $0.board?.sourceKey == "id/clip" })
    let localClip = "![Local caption](demo.mp4) <!-- atlas:clip -->"
    try store.editBoardCard(clip, title: "Local caption", body: localClip)
    let revision = markdown.replacingOccurrences(of: "![caption]", with: "![Incoming caption]")
      .replacingOccurrences(of: "![track]", with: "![New track]")
    let sync = try command("board.sync", ["board": .string(board), "markdown": .string(revision), "apply": .bool(true)], in: store)
    #expect(sync.fields?["layout_warnings"] == .list([]))
    #expect(try store.boardSummaries().first?.layout_warnings == .list([]))
    let entries = try store.atlasMap().entries
    #expect(entries.filter { $0.board?.media != nil }.count == 5)
    let audio = try #require(entries.first { $0.board?.media?.kind == .audio })
    #expect(CanvasFootprint.reserved(audio).height == 116)
    let initial = try BoardDoctor.inspect(store, boardID: board)
    #expect(initial.findings.isEmpty)
    let schema = try await store.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") }
    #expect(schema == 1)

    try FileManager.default.removeItem(at: page)
    let report = try BoardDoctor.inspect(store, boardID: board)
    #expect(report.findings.count == 2)
    #expect(report.findings.allSatisfy { $0.kind == .missingMediaFile && $0.file == "site/index.html" && $0.message != nil })
    let commandHealth = try command("board.doctor", ["board": .string(board)], in: store)
    #expect(try commandHealth.decoded(BoardHealthReport.self).findings == report.findings)

    let target = root.appendingPathComponent("album")
    let pdf = root.appendingPathComponent("album.pdf")
    let html = root.appendingPathComponent("board.html")
    let spec = root.appendingPathComponent("board.md")
    let (image, _, _, count) = try await BoardSnapshotRenderer.render(store, width: 900)
    #expect(count == entries.count && NSBitmapImageRep(data: image)?.pixelsWide == 900)
    for (format, path) in [("atlas", target), ("pdf", pdf), ("html", html), ("markdown", spec)] {
      _ = try await BoardShareExporter.export(store, format: format, to: path)
    }
    let pngs = try FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil).filter { $0.pathExtension == "png" }
    #expect(pngs.count >= 2)
    for png in pngs { #expect(try NSBitmapImageRep(data: Data(contentsOf: png)) != nil) }
    #expect(PDFDocument(url: pdf)?.pageCount == pngs.count)
    let website = try String(contentsOf: html, encoding: .utf8)
    #expect(website.contains("class=\"media-cover\"") && website.contains("src=\"data:image/png;base64,"))
    #expect(website.contains("class=\"media-wave\"") && website.contains("site/index.html"))
    #expect(!website.contains("src=\"site/index.html\""))
    let exported = try String(contentsOf: spec, encoding: .utf8)
    #expect(exported.contains(localClip) && exported.contains(Self.block) && exported.contains("![New track](song.wav)"))
  }

  @Test func mediaFileDropIsOneUndoAndRedoBatch() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let store = fixture.store
    let root = store.directory
    let audio = root.appendingPathComponent("song.wav")
    let video = root.appendingPathComponent("demo.mp4")
    try Self.writeWave(to: audio)
    try await Self.writeVideo(to: video)
    let page = try Self.writeWebSite(in: root)
    let directory = root.appendingPathComponent("Notes", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let document = root.appendingPathComponent("archive.zip")
    try Data().write(to: document)
    let files = [audio, video, page, directory, document]
    #expect(files.allSatisfy(CanvasPasteboard.droppedURL))
    let added = try store.addBoardMediaFiles(files, at: CGPoint(x: 80, y: 90), exact: true)
    #expect(added.compactMap { $0.board?.media?.kind } == [.audio, .video, .web, .file, .file])
    let frames = added.map { CanvasFootprint.reserved($0) }
    #expect(!frames[0].intersects(frames[1]) && !frames[1].intersects(frames[2]))
    let batch = try #require(try store.latestCanvasEditID())
    try store.replayMapEdit(redo: false, expectedBatchID: batch)
    #expect(try store.atlasMap().entries.isEmpty)
    try store.replayMapEdit(redo: true)
    #expect(try Set(store.atlasMap().entries.map(\.id)) == Set(added.map(\.id)))
  }

  @Test func opensLocalWebSiteWithoutCrashingAndCapturesCover() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let page = try Self.writeWebSite(in: fixture.store.directory)
    let browser = BoardWebPreviewController()
    defer { browser.close() }
    let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 640, height: 420),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    browser.openPage(page)
    let webView = try #require(browser.view)
    webView.frame = CGRect(x: 0, y: 0, width: 640, height: 420)
    window.contentView = webView
    for _ in 0..<100 where !browser.loaded && browser.error == nil {
      try await Task.sleep(for: .milliseconds(30))
    }
    #expect(browser.error == nil)
    #expect(browser.loaded)
    #expect(browser.pageTitle == "Example site")
    #expect(browser.location?.resolvingSymlinksInPath().standardizedFileURL == page.resolvingSymlinksInPath().standardizedFileURL)
    let cssApplied = try await webView.evaluateJavaScript("getComputedStyle(document.body).color") as? String
    #expect(cssApplied == "rgb(42, 63, 84)")
    var captured: NSImage?
    let ok = await browser.capture { captured = $0 }
    #expect(ok && captured != nil)
    browser.close()
    #expect(browser.view == nil)
  }

  @Test(arguments: [BoardMediaDescriptor.Kind.web, .file])
  func mediaTheaterCoversFullWindowAndDismissesOnEscape(_ kind: BoardMediaDescriptor.Kind) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let page: URL
    if kind == .file {
      page = fixture.store.directory.appendingPathComponent("reference.pdf")
      try Self.writePDF(to: page)
    } else {
      page = try Self.writeWebSite(in: fixture.store.directory)
    }
    let descriptor = BoardMediaDescriptor(kind: kind, source: page.path, title: "Reference")
    let request = BoardMediaRequest(key: .init(workspace: fixture.store.directory, descriptor: descriptor),
      title: "Reference", url: page)

    let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 920, height: 620),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let container = NSView(frame: CGRect(x: 0, y: 0, width: 920, height: 620))
    let surface = MapSurface(frame: CGRect(x: 72, y: 0, width: 848, height: 536))
    container.addSubview(surface)
    window.contentView = container
    window.makeKeyAndOrderFront(nil)
    #expect(window.makeFirstResponder(surface))

    let presenter = BoardMediaTheaterPresenter()
    defer { presenter.dismiss(restoreFocus: false); window.close() }
    presenter.show(request, store: fixture.store, over: surface, saveCover: { _ in })
    let panel = try #require(window.childWindows?.first)
    #expect(panel.frame == window.frame)
    panel.contentView?.layoutSubtreeIfNeeded()
    let pdfView = Self.pdfView(in: panel.contentView)
    if kind == .file {
      let reader = try #require(pdfView)
      let document = try #require(reader.document)
      #expect(document.pageCount == 2 && reader.autoScales)
      #expect(reader.currentPage.map(document.index(for:)) == 0)
    }

    let esc = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
      characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    panel.sendEvent(esc)
    #expect(!presenter.isPresented)
    #expect(window.childWindows?.isEmpty != false)
    #expect(window.firstResponder === surface)
    #expect(pdfView?.document == nil)
  }

  private static func pdfView(in view: NSView?) -> PDFView? {
    if let pdf = view as? PDFView { return pdf }
    return view?.subviews.lazy.compactMap { pdfView(in: $0) }.first
  }

  private static func writePDF(to url: URL) throws {
    var bounds = CGRect(x: 0, y: 0, width: 240, height: 320)
    let context = try #require(CGContext(url as CFURL, mediaBox: &bounds, nil))
    for page in 0..<2 {
      context.beginPDFPage(nil)
      context.setFillColor(red: page == 0 ? 0.8 : 0.1, green: 0.2, blue: page == 0 ? 0.1 : 0.8, alpha: 1)
      context.fill(bounds)
      context.endPDFPage()
    }
    context.closePDF()
  }

  private struct Fixture {
    let store: AtlasStore
    let root: URL

    init() throws {
      root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      store = try AtlasStore(directory: root.appendingPathComponent("project"))
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
  }

  private static func writeWave(to url: URL) throws {
    let rate = 8_000
    var bytes = Data()
    func append<T: FixedWidthInteger>(_ value: T) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { bytes.append(contentsOf: $0) }
    }
    bytes.append(contentsOf: "RIFF".utf8)
    append(UInt32(36 + rate * 2))
    bytes.append(contentsOf: "WAVEfmt ".utf8)
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(1))
    append(UInt32(rate))
    append(UInt32(rate * 2))
    append(UInt16(2))
    append(UInt16(16))
    bytes.append(contentsOf: "data".utf8)
    append(UInt32(rate * 2))
    for index in 0..<rate {
      let envelope = 0.2 + 0.8 * Double(index) / Double(rate)
      append(Int16(20_000 * envelope * sin(Double(index) * 2 * .pi * 440 / Double(rate))))
    }
    try bytes.write(to: url)
  }

  private static func solidFrame(_ index: Int) throws -> Data {
    let context = try #require(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 64 * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: index == 0 ? 0.8 : 0.3, green: index == 0 ? 0.3 : 0.8, blue: 0.15, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
    let image = try #require(context.makeImage())
    return try #require(NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:]))
  }

  private static func writeVideo(to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    // Encode the two solid frames in memory. AVAssetWriter muxes them without requiring a hardware encoder.
    var format: CMVideoFormatDescription?
    try #require(CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_JPEG,
      width: 64, height: 48, extensions: nil, formatDescriptionOut: &format) == noErr)
    let description = try #require(format)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: description)
    writer.add(input)
    try #require(writer.startWriting(), "\(String(describing: writer.error))")
    writer.startSession(atSourceTime: .zero)
    for index in 0..<2 {
      let frame = try solidFrame(index)
      var block: CMBlockBuffer?
      try #require(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frame.count,
        blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: frame.count,
        flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr)
      let bytes = try #require(block)
      let copied = frame.withUnsafeBytes {
        CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bytes, offsetIntoDestination: 0, dataLength: frame.count)
      }
      try #require(copied == noErr)
      var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 1),
        presentationTimeStamp: CMTime(value: Int64(index), timescale: 1), decodeTimeStamp: .invalid)
      var length = frame.count
      var sample: CMSampleBuffer?
      try #require(CMSampleBufferCreateReady(allocator: nil, dataBuffer: bytes, formatDescription: format,
        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
        sampleSizeArray: &length, sampleBufferOut: &sample) == noErr)
      for _ in 0..<100 where !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
      try #require(input.append(try #require(sample)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed, "\(String(describing: writer.error))")
  }

  private static func writeWebSite(in root: URL) throws -> URL {
    let site = root.appendingPathComponent("site", isDirectory: true)
    try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
    try Data("body { color: rgb(42, 63, 84); }".utf8).write(to: site.appendingPathComponent("style.css"))
    let page = site.appendingPathComponent("index.html")
    try Data("""
      <!doctype html><html><head><title>Example site</title><link rel="stylesheet" href="style.css"></head>
      <body><h1>Example site</h1></body></html>
      """.utf8).write(to: page)
    return page
  }
}
