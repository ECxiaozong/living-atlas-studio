import AppKit
import GRDB
import ScreenCaptureKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

// The native input surface reads its window's pointer. Keep the physical pointer and
// general pasteboard available to the person using the Mac during this replay.
private final class CraftWindow: NSWindow {
  var pointer: CGPoint = .zero
  override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

@MainActor @Suite(.serialized) struct WhiteboardCraftTests {
  private let harness = BoardOfficeTests()

  private func captureRetina(_ window: NSWindow, _ filename: String) async throws {
    guard let directory = ProcessInfo.processInfo.environment["ATLAS_V25_SHOTS"] else { return }
    try #require(window.backingScaleFactor == 2)
    if #available(macOS 14.4, *), let content = try? await SCShareableContent.currentProcess,
      let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) {
      let config = SCStreamConfiguration()
      config.ignoreShadowsSingleWindow = true
      config.showsCursor = false
      config.width = Int(window.frame.width * 2)
      config.height = Int(window.frame.height * 2)
      let filter = SCContentFilter(desktopIndependentWindow: target)
      if let frame = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
        try #require(frame.width == config.width && frame.height == config.height)
        let data = try #require(NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(filename + ".png"), options: .atomic)
        print("v25 ScreenCaptureKit · " + filename)
        return
      }
    }
    try harness.capture(window, filename, environment: "ATLAS_V25_SHOTS")
    print("v25 NSWindow · " + filename)
  }

  private func event(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
  }

  @Test func nativePasteDuplicateAlignmentAndRetinaReview() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let server = Process(), pipe = Pipe()
    server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    server.arguments = ["-u", "-c", """
      from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
      import time
      class FieldGuide(BaseHTTPRequestHandler):
          def do_GET(self):
              time.sleep(.35)
              self.send_response(200)
              self.send_header('Content-Type', 'text/html; charset=utf-8')
              self.end_headers()
              self.wfile.write('<html><head><meta charset="utf-8"><meta content="从山脊到近岸，记录潮位、岩层与观测点的位置。" name="description"><title>近岸地形 · 野外观测手册</title></head></html>'.encode())
          def log_message(self, *args): pass
      with ThreadingHTTPServer(('127.0.0.1', 0), FieldGuide) as server:
          print(server.server_port)
          server.serve_forever()
      """]
    server.standardOutput = pipe
    try server.run()
    defer { server.terminate(); server.waitUntilExit() }
    let port = try #require(Int(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
    let url = URL(string: "http://localhost:\(port)/field-guide/coast")!
    let art = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Sources/LivingAtlas/Art/motif-observatory.png")
    let png = try Data(contentsOf: art)
    let texts = [("潮位", "在退潮前后各记录一次水线。"), ("岩层", "标出石壁上的三道沉积带。"), ("方位", "从观测站向东南方向取景。")]
    var row = [MapEntry]()
    for (i, pair) in texts.enumerated() {
      let note = try store.addBoardNote(at: CGPoint(x: [88, 414, 785][i], y: [484, 508, 471][i]), body: pair.1, exact: true)
      try store.editBoardCard(note, title: pair.0, body: pair.1)
      row.append(note)
    }
    _ = try store.createMapRegion(title: "海岸踏查", frame: CGRect(x: 55, y: 416, width: 1050, height: 235),
      placementIDs: Set(row.map(\.id)))
    struct Pose: Codable { var x = 30.0, y = 36.0, zoom = 0.95, overview = false }
    try store.saveViewState(Pose(), key: "map.camera")
    f.session.area = .overview
    let name = "local.livingatlas.review." + UUID().uuidString
    let pb = NSPasteboard(name: .init(name))
    let old = ProcessInfo.processInfo.environment["LIVING_ATLAS_REVIEW_PASTEBOARD"]
    setenv("LIVING_ATLAS_REVIEW_PASTEBOARD", name, 1)
    defer {
      if let old { setenv("LIVING_ATLAS_REVIEW_PASTEBOARD", old, 1) } else { unsetenv("LIVING_ATLAS_REVIEW_PASTEBOARD") }
      pb.releaseGlobally()
    }
    let window = CraftWindow(contentRect: CGRect(x: 24, y: 30, width: 1280, height: 768),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.contentView = NSHostingView(rootView: Workspace().environmentObject(f.session)
      .environment(\.accessibilityEnabled, true)
      .defaultAppStorage(f.defaults).preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top))
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window, 500)
    let surface = try #require(harness.native(MapSurface.self, in: window.contentView!))
    #expect(window.makeFirstResponder(surface))
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { surface.convert(CGPoint(x: x, y: y), to: nil) }
    func paste(at x: CGFloat, _ y: CGFloat) throws {
      window.pointer = point(x, y)
      try harness.key(window, "v", code: 9, mods: .command)
    }
    func undo() throws { try harness.key(window, "z", code: 6, mods: .command) }
    let entries: () throws -> [MapEntry] = { try store.atlasMap().entries }

    pb.clearContents()
    pb.setString("第一行\n第二行", forType: .string)
    try paste(at: 200, 120)
    let first = try #require(try entries().last)
    #expect(try store.boardCards()[first.target]?.body == "第一行\n第二行")
    try paste(at: 200, 120)
    let second = try #require(try entries().last)
    #expect(second.x == first.x + 22 && second.y == first.y + 22)
    try undo()
    try undo()
    #expect(try entries().count == 3)

    let webloc = f.root.appendingPathComponent("观测手册.webloc")
    try PropertyListSerialization.data(fromPropertyList: ["URL": url.absoluteString], format: .xml, options: 0)
      .write(to: webloc)
    for file in [webloc, art] {
      #expect(CanvasPasteboard.droppedURL(file))
      pb.clearContents()
      try #require(pb.writeObjects([file as NSURL]))
      try paste(at: 130, 100)
      let entry = try #require(try entries().last)
      if file == webloc { #expect(entry.board?.bookmarkURL == url) }
      else { #expect(try store.readBoardImage(placement: entry.id).bytes == png) }
      try undo()
    }
    #expect(CanvasPasteboard.droppedURL(url))
    #expect(!CanvasPasteboard.droppedURL(URL(string: "ftp://example.org/archive")!))
    pb.clearContents()
    pb.setData(png, forType: .png)
    pb.setString(url.absoluteString, forType: .string)
    try paste(at: 173, 108)
    let image = try #require(try entries().last)
    #expect(try store.readBoardImage(placement: image.id).bytes == png)
    try undo()
    #expect(try entries().count == 3)
    try harness.key(window, "z", code: 6, mods: [.command, .shift])
    pb.clearContents()
    pb.setString(url.absoluteString, forType: .string)
    try paste(at: 610, 150)
    let book = try #require(try entries().last)
    #expect(book.board?.bookmarkURL == url)
    #expect(try store.boardCards()[book.target]?.title == "localhost")
    for _ in 0..<40 {
      if try store.boardCards()[book.target]?.title == "近岸地形 · 野外观测手册" { break }
      try await harness.settle(window, 50)
    }
    #expect(try store.boardCards()[book.target]?.body == "从山脊到近岸，记录潮位、岩层与观测点的位置。")
    try undo()
    #expect(try entries().count == 4)
    try harness.key(window, "z", code: 6, mods: [.command, .shift])
    surface.box?(.zero, false, true)
    try await harness.settle(window, 350)
    try await captureRetina(window, "01-智能粘贴图片与网址书签卡")

    let cardBounds = try #require(surface.entranceFrame?(row[0].id))
    surface.box?(CGRect(x: cardBounds.midX, y: cardBounds.midY, width: 4, height: 4), false, true)
    try await harness.settle(window, 90)
    for n in 1...2 {
      try harness.key(window, "d", code: 2, mods: .command)
      let copy = try #require(try entries().last)
      #expect(copy.target != row[0].target && copy.x == row[0].x + Double(28*n) && copy.y == row[0].y + Double(28*n))
      try await harness.settle(window, 80)
    }
    try undo()
    #expect(try entries().count == 6)
    try undo()
    #expect(try entries().count == 5)
    let rects = row.compactMap { surface.entranceFrame?($0.id) }
    surface.box?(rects.reduce(CGRect.null) { $0.union($1) }, false, true)
    try await harness.settle(window)
    func clickSurface(_ p: CGPoint) throws {
      let location = surface.convert(p, to: nil)
      window.pointer = location
      window.sendEvent(try event(.leftMouseDown, location, in: window))
      window.sendEvent(try event(.leftMouseUp, location, in: window))
    }
    // Toolbar contents and the inspector's clamped position can change. Locate
    // the live button frame, then exercise the same native mouse hit testing.
    func clickControl(_ label: String) throws {
      var visited = Set<ObjectIdentifier>()
      func find(_ node: AnyObject) -> CGRect? {
        guard visited.insert(ObjectIdentifier(node)).inserted else { return nil }
        if node.accessibilityLabel?() == label, node.accessibilityRole?() == .button {
          return node.accessibilityFrame?()
        }
        for child in node.accessibilityChildren?() ?? [] {
          if let rect = find(child as AnyObject) { return rect }
        }
        return nil
      }
      guard let rect = find(window) else { Issue.record("Missing control: \(label)"); return }
      let point = window.convertPoint(fromScreen: CGPoint(x: rect.midX, y: rect.midY))
      try clickSurface(surface.convert(point, from: nil))
    }
    try clickControl(AtlasL10n.Craft.alignTop)
    try await harness.settle(window, 100)
    try clickControl(AtlasL10n.Craft.distributeHorizontally)
    try await harness.settle(window)
    let moved = try entries().filter { row.map(\.id).contains($0.id) }.sorted { $0.x < $1.x }
    #expect(moved.allSatisfy { abs($0.y - moved[0].y) < 0.000001 })
    let boxes = moved.map { CanvasFootprint.displayed($0) }
    #expect(abs(boxes[1].minX - boxes[0].maxX - (boxes[2].minX - boxes[1].maxX)) < 0.001)
    try await captureRetina(window, "02-多选浮动对齐条与等距排布")

    // Use the upper material card's actual native handle to start the gesture.
    let source = try #require(surface.entranceFrame?(image.id))
    surface.box?(CGRect(x: source.midX, y: source.midY, width: 4, height: 4), false, true)
    try await harness.settle(window)
    func handle(_ v: NSView) -> NSView? {
      if v.accessibilityLabel() == AtlasL10n.Canvas.从右侧拖出连线 { return v }
      return v.subviews.lazy.compactMap(handle).first
    }
    let dot = try #require(handle(window.contentView!))
    let start = point(source.maxX + 5, source.midY)
    let end = point(820, 390)
    dot.mouseDown(with: try event(.leftMouseDown, start, in: window))
    dot.mouseDragged(with: try event(.leftMouseDragged, end, in: window))
    dot.mouseUp(with: try event(.leftMouseUp, end, in: window))
    try await harness.settle(window, 450)
    let child = try #require(try entries().last)
    let sheet = try #require(window.attachedSheet)
    #expect((sheet.firstResponder as? NSTextView)?.isEditable == true)
    let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: sheet.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    if !sheet.performKeyEquivalent(with: escape) { sheet.sendEvent(escape) }
    try await harness.settle(window)
    let edge = try #require(store.atlasMap().edges.first { $0.to == child.target })
    try undo()
    #expect(try entries().count == 5 && store.atlasMap().edges.isEmpty)
    try harness.key(window, "z", code: 6, mods: [.command, .shift])
    // Keep the inspected relation clear of the other materials for the review.
    try store.moveCanvasSelection(regionIDs: [], placementIDs: [book.id], dx: 0, dy: -1200)
    try store.moveCanvasSelection(regionIDs: [], placementIDs: [child.id], dx: 0, dy: -240)
    try store.editBoardCard(child, title: "观测记录", body: "补记日落前的最后一组读数。")
    NotificationCenter.default.post(name: .atlasAgentCommitted, object: store)
    try await harness.settle(window)
    surface.box?(CGRect(x: source.midX, y: source.midY, width: 4, height: 4), false, true)
    try await harness.settle(window)
    let target = try #require(surface.entranceFrame?(child.id))
    // Pick the curve away from its center label, through the window's normal hit testing.
    let t = 0.25, u = 1 - t
    let tension = max(24, min(110, (target.minX - source.maxX) * 0.48))
    let x = u*u*u*source.maxX + 3*u*u*t*(source.maxX + tension) + 3*u*t*t*(target.minX - tension) + t*t*t*target.minX
    let y = (u*u*u + 3*u*u*t)*source.midY + (3*u*t*t + t*t*t)*target.midY
    try clickSurface(CGPoint(x: x, y: y))
    try await harness.settle(window)
    for label in [AtlasL10n.Craft.dashed, AtlasL10n.Craft.red, AtlasL10n.Craft.both] {
      try clickControl(label)
      try await harness.settle(window, 160)
    }
    let expected = CanvasEdgeStyle(dashed: true, ink: .red, direction: .both)
    #expect(try store.atlasMap().edges.first { $0.id == edge.id }?.style == expected)
    try await captureRetina(window, "03-四边拖出建卡与矿彩虚线样式")
    let checks = try await store.database.read { db in
      try (Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta"),
        String.fetchOne(db, sql: "PRAGMA integrity_check"), Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count)
    }
    #expect(checks.0 == 1 && checks.1 == "ok" && checks.2 == 0)
    print("v25 SQLite schema_version=\(checks.0 ?? -1) integrity_check=\(checks.1 ?? "") foreign_key_check=\(checks.2)")
  }
}

extension WhiteboardCraftTests {
  @Test func allOperationsRespectUnequalBoundsAndUndoInOneStep() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let rects = [CGRect(x: -10, y: -8, width: 40, height: 20), CGRect(x: 40, y: 40, width: 68, height: 16),
      CGRect(x: 150, y: 100, width: 20, height: 40)]
    let entries = try rects.map { try store.addBoardNote(at: $0.origin, exact: true) }
    let frames = Dictionary(uniqueKeysWithValues: zip(entries.map(\.id), rects))
    let original = try store.atlasMap().entries
    for action in CanvasAlignment.allCases {
      let result = action.align(frames)
      for (i, r) in rects.enumerated() {
        var wanted = r.origin
        switch action {
        case .alignLeft: wanted.x = -10
        case .alignCenterX: wanted.x = 80 - r.width/2
        case .alignRight: wanted.x = 170 - r.width
        case .alignTop: wanted.y = -8
        case .alignCenterY: wanted.y = 66 - r.height/2
        case .alignBottom: wanted.y = 140 - r.height
        case .distributeHorizontally: if i == 1 { wanted.x = 56 }
        case .distributeVertically: if i == 1 { wanted.y = 48 }
        case .arrangeGrid: wanted = [CGPoint(x: -10, y: -8), CGPoint(x: 58, y: -8), CGPoint(x: -10, y: 40)][i]
        case .arrangeFlowTree: wanted = CGPoint(x: -10, y: [-8, 40, 84][i])
        }
        #expect(result[entries[i].id] == wanted)
      }
      let prior = try store.latestCanvasEditID()
      try store.alignCanvas(action, frames: frames, groups: false)
      for entry in try store.atlasMap().entries { #expect(result[entry.id] == CGPoint(x: entry.x, y: entry.y)) }
      try store.replayMapEdit(redo: false)
      #expect(try store.latestCanvasEditID() == prior)
      #expect(try store.atlasMap().entries == original)
    }
  }

  @Test func groupsMoveAndDuplicateWithNestedMembers() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let root = try store.createMapRegion(title: "观测", frame: CGRect(x: 100, y: 60, width: 400, height: 250))
    let other = try store.createMapRegion(title: "材料", frame: CGRect(x: 60, y: 450, width: 450, height: 120))
    let entry = try store.addBoardNote(at: CGPoint(x: 140, y: 120), body: "记录露头", exact: true)
    let nested = try store.createMapRegion(title: "岩层", parentID: root, frame: CGRect(x: 120, y: 90, width: 280, height: 130), placementIDs: [entry.id])
    let originals = try store.canvasRegions()
    let member = try #require(try store.atlasMap().entries.first)
    let frames = Dictionary(uniqueKeysWithValues: originals.filter { $0.id != nested }.map { ($0.id, $0.frame) })
    let prior = try store.latestCanvasEditID()
    try store.alignCanvas(.alignLeft, frames: frames, groups: true)
    #expect(try store.canvasRegions().first { $0.id == nested }?.frame.minX == 80)
    let moved = try #require(try store.atlasMap().entries.first)
    #expect(moved.x == member.x - 40 && moved.board?.pinnedByUser == true)
    let pinned = try store.database.read { try String.fetchOne($0, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: ["region.pin." + root]) }
    #expect(pinned == "true")
    try store.replayMapEdit(redo: false)
    #expect(try store.latestCanvasEditID() == prior)
    #expect(try store.canvasRegions().map(\.frame) == originals.map(\.frame))
    #expect(try store.atlasMap().entries.first == member)
    let copy = try store.pasteCanvasObjects([.init(entry: member, pin: nil)], regions: originals.filter { $0.id != other },
      at: CGPoint(x: 128, y: 88), duplicate: true)
    let groups = try store.canvasRegions()
    let clone = try #require(try store.atlasMap().entries.first { copy.cards.contains($0.id) })
    #expect(clone.x == member.x + 28 && clone.y == member.y + 28 && clone.target != member.target)
    #expect(groups.first { $0.id == clone.regionID }?.parentID == copy.regions.first)
    try store.replayMapEdit(redo: false)
    #expect(try store.canvasRegions().count == 3)
    #expect(try store.atlasMap().entries == [member])
  }

  @Test func staleMetadataAndInvalidURLs() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let url = URL(string: "https://example.org/notes")!
    for text in ["https://", "ftp://example.org", "one https://example.org", "https://a.test\nhttps://b.test"] {
      #expect(BoardBookmark.address(text) == nil)
    }
    let bookmark = try store.addBookmark(url, at: .zero)
    let update = BoardBookmark.Metadata(title: "Fetched", summary: "A field note")
    try store.replayMapEdit(redo: false)
    try store.finishBookmark(bookmark, metadata: update)
    #expect(try store.atlasMap().entries.isEmpty)
    try store.replayMapEdit(redo: true)
    try store.editBoardCard(bookmark.entry, title: "Personal title", body: "Personal note")
    try store.finishBookmark(bookmark, metadata: update)
    #expect(try store.boardCards()[bookmark.entry.target]?.title == "Personal title")

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SilentHTTP.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let start = ContinuousClock.now
    #expect(await BoardBookmark.metadata(for: url, session: session) == nil)
    #expect(start.duration(to: .now) < .seconds(4.5))
  }
}

private final class SilentHTTP: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {}
  override func stopLoading() {}
}

extension WhiteboardCraftTests {
  @Test func closedWorkspaceRestoresEdgeStyleAcrossExporters() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let custom = CanvasEdgeStyle(dashed: true, ink: .red, direction: .both)
    let relation: String = try {
      let store = try AtlasStore(directory: folder)
      let first = try store.addBoardNote(at: .zero, body: "起点", exact: true)
      let version = try #require(store.writing(id: first.target).currentVersionID)
      _ = try store.addLinkedCard(from: first, material: .writing(id: first.target, version: version), at: CGPoint(x: 600, y: 0))
      let edge = try #require(store.atlasMap().edges.first)
      try store.setEdgeStyle(custom, for: edge)
      return edge.id
    }()
    let store = try AtlasStore(directory: folder)
    let edge = try #require(store.atlasMap().edges.first { $0.id == relation })
    #expect(edge.style == custom)
    let file = folder.appendingPathComponent("field-guide.html")
    _ = try await BoardShareExporter.export(store, format: "html", to: file)
    let html = try String(contentsOf: file, encoding: .utf8)
    #expect(html.contains("stroke-dasharray=\"6 4\""))
    #expect(html.components(separatedBy: "stroke=\"\(custom.ink.hex)\"").count == 4)
    let styled = try await BoardSnapshotRenderer.render(store, width: 1100).0
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().edges.first?.style == nil)
    let plain = try await BoardSnapshotRenderer.render(store, width: 1100).0
    #expect(styled != plain)
  }
}
