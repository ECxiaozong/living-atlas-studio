import AppKit
import AtlasCore
import ScreenCaptureKit
import SwiftUI
import Testing
import WebKit
@testable import LivingAtlas

@MainActor struct CanvasExperienceTests {
  @Test func fiveCameraScalesKeepActualWebKitLines() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let session = Session(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    try session.open(root, creating: true)
    let store = try #require(session.store)
    let answer = "字面上，“快乐星球”可以理解为一颗让人感到快乐的想象中的星球。如果你指的是某部作品或网络梗，这里没有提供出处，单凭这句话还不能确定。"
    let draft = try store.beginCanvasQuestion(x: 0, y: 0, text: "什么是快乐星球")
    let run = try store.start(question: draft.text,
      requestProfile: ProviderProfile(address: "http://localhost:8765", model: "fixture"), canvas: draft)
    try store.append(answer, to: run.id)
    _ = try store.finish(run.id, status: .completed)
    try session.open(root)
    struct Camera: Codable { var x = 100.0, y = 90.0; var zoom: Double; var overview = false }
    var baseline: [String]?
    var records: [String: [String]] = [:]
    try store.saveViewState(Camera(zoom: 0.6), key: "map.camera")
    let host = NSHostingView(rootView: Workspace().environmentObject(session).defaultAppStorage(session.defaults))
    let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 1120, height: 780),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    let shots = ProcessInfo.processInfo.environment["ATLAS_V10_PAPER_SHOTS"].map { URL(fileURLWithPath: $0) }
    if shots != nil { window.makeKeyAndOrderFront(nil) } else { window.orderBack(nil) }
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    var previousZoom = 0.6
    var mountedReader: WKWebView?
    var paperWidth: CGFloat?
    let pivot = CGPoint(x: 100, y: 90)
    for z in [0.6, 0.8, 1.0, 1.35, 1.8] {
      if z != previousZoom {
        let surface = try #require(find(MapSurface.self, in: host))
        surface.magnify?(z / previousZoom, pivot)
        surface.persist?()
        try await Task.sleep(for: .milliseconds(240))
        let settled = try #require(try store.readViewState(Camera.self, key: "map.camera"))
        #expect(abs(settled.zoom - z) < 0.0001)
        #expect(abs(settled.x - pivot.x) < 0.001 && abs(settled.y - pivot.y) < 0.001)
      }
      previousZoom = z
      var lines: [String] = []
      for _ in 0..<100 {
        try await Task.sleep(for: .milliseconds(50))
        guard let web = find(WKWebView.self, in: host) else { continue }
        if let mountedReader { try #require(web === mountedReader) }
        else { mountedReader = web }
        let displayed = web.convert(web.bounds, to: nil).width
        guard abs(displayed / web.bounds.width - z) < 0.01 else { continue }
        lines = (try? await web.callAsyncJavaScript("""
          await document.fonts.ready;
          const n = document.querySelector('article p')?.firstChild;
          if (!n || n.nodeType !== 3) return [];
          let top, lines = [];
          for (let i = 0; i < n.length; ++i) {
            const r = new Range(); r.setStart(n,i); r.setEnd(n,i+1);
            const y = r.getBoundingClientRect().top;
            if (y !== top) { lines.push(''); top = y; }
            lines[lines.length-1] += n.data[i];
          }
          return lines;
          """, arguments: [:], in: nil, contentWorld: .defaultClient)) as? [String] ?? []
        if lines.joined() == answer { break }
      }
      try #require(lines.joined() == answer && lines.count >= 2)
      let web = try #require(mountedReader)
      if let paperWidth { #expect(abs(web.bounds.width - paperWidth) < 0.01) }
      else { paperWidth = web.bounds.width }
      let pagePoint = CGPoint(x: web.bounds.midX, y: web.bounds.height * 0.25)
      let windowPoint = web.convert(pagePoint, to: nil)
      var hit = host.hitTest(host.superview?.convert(windowPoint, from: nil) ?? windowPoint)
      while let view = hit, view !== web { hit = view.superview }
      #expect(hit === web, "WebKit receives native hits at \(z)×")
      if let baseline { #expect(lines == baseline, "zoom = \(z)") } else { baseline = lines }
      records[String(z)] = lines
      if let shots {
        let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let target = try #require(shareable.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let config = SCStreamConfiguration()
        let scale = window.backingScaleFactor
        try #require(scale == 2)
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(
          contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try fm.createDirectory(at: shots, withIntermediateDirectories: true)
        try png.write(to: shots.appendingPathComponent("正文-\(Int((z * 100).rounded()))pct.png"))
      }
    }
    if let path = ProcessInfo.processInfo.environment["ATLAS_V8_FIXTURES"] {
      let dest = URL(fileURLWithPath: path)
      try fm.createDirectory(at: dest, withIntermediateDirectories: true)
      try fm.copyItem(at: root, to: dest.appendingPathComponent("星球笔记"))
      _ = try AtlasStore(directory: dest.appendingPathComponent("阅读札记"))
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(records).write(to: dest.appendingPathComponent("lines.json"))
    }
  }

  private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let match = view as? T { return match }
    return view.subviews.lazy.compactMap { find(type, in: $0) }.first
  }

  @Test func titlebarBrandAndLeadingGapDragAtBothWindowWidths() async throws {
    let session = Session(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try session.open(root, creating: true)
    let host = NSHostingView(rootView: Workspace().environmentObject(session).defaultAppStorage(session.defaults))
    let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 1180, height: 650),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    for width in [1180, 760] {
      window.setContentSize(CGSize(width: width, height: 600))
      try await Task.sleep(for: .milliseconds(90))
      let area = try #require(find(AtlasTitlebarDragArea.DragView.self, in: host))
      let dragXs = width >= 1180 ? [72.0, 95.0, 150.0] : [72.0, 95.0]
      for x in dragXs {
        let point = area.convert(CGPoint(x: x, y: area.bounds.midY), to: nil)
        let hit = host.hitTest(host.superview?.convert(point, from: nil) ?? point)
        try #require(hit === area, "width = \(width), x = \(x)")
        let initial = window.frame.origin
        func event(_ type: NSEvent.EventType, _ dx: Double) throws -> NSEvent {
          try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x+dx, y: point.y),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        area.mouseDown(with: try event(.leftMouseDown, 0))
        area.mouseDragged(with: try event(.leftMouseDragged, 2))
        #expect(window.frame.origin == initial)
        area.mouseDragged(with: try event(.leftMouseDragged, 15))
        #expect(abs(window.frame.minX - initial.x - 15) < 1)
        area.mouseUp(with: try event(.leftMouseUp, 0))
      }
    }
  }

  @Test func nativeQuestionFlushesOnBlurAndCommandReturn() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = Session(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    try session.open(root, creating: true)
    let store = try #require(session.store)
    let host = NSHostingView(rootView: Workspace().environmentObject(session).defaultAppStorage(session.defaults))
    let window = NSWindow(contentRect: CGRect(x: 20, y: 40, width: 1000, height: 720),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    for _ in 0..<60 where find(QuestionText.self, in: host) == nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    let field = try #require(find(QuestionText.self, in: host))
    let insert = NSRange(location: NSNotFound, length: 0)
    try #require(window.makeFirstResponder(field))
    field.insertText("问题", replacementRange: insert)
    field.insertText("甲", replacementRange: insert)
    #expect(try store.canvasDrafts().isEmpty)
    window.makeFirstResponder(nil)
    #expect(try store.canvasDrafts().map(\.text) == ["问题甲"])
    try await Task.sleep(for: .milliseconds(80))
    let resumed = try #require(find(QuestionText.self, in: host))
    try #require(window.makeFirstResponder(resumed))
    resumed.setSelectedRange(NSRange(location: resumed.string.utf16.count, length: 0))
    resumed.insertText("乙", replacementRange: insert)
    resumed.submit?()
    // Without a connected model, submitting saves an offline question card on the board.
    let savedQuestion = try store.writings().first { $0.kind == .question }
    let drafts = try store.canvasDrafts().map(\.text)
    #expect(savedQuestion?.displayTitle == "问题甲乙" || drafts == ["问题甲乙"])
  }

  @Test func typingCoalescesAndSwitchFlushesToOriginalAtlas() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = Session(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    session.createAtlas(named: "同名", in: root)
    let first = try #require(session.store)
    var writes: [String] = []
    func type(_ text: String) {
      session.canvasQuestionBuffer.stage(text, write: {
        writes.append($0)
        _ = try first.beginCanvasQuestion(x: 0, y: 0, text: $0)
      }, failure: { Issue.record($0) })
    }
    type("甲"); type("甲乙")
    #expect(try first.canvasDrafts().isEmpty)
    try await Task.sleep(for: .milliseconds(260))
    #expect(writes == ["甲乙"])
    type("最后一字")
    session.createAtlas(named: "同名", in: root)
    #expect(session.folder?.lastPathComponent == "同名 2")
    #expect(writes == ["甲乙", "最后一字"])
    #expect(try session.store?.canvasDrafts().isEmpty == true)
    try session.open(first.directory)
    #expect(session.recentAtlases.first == session.folder)
    #expect(try first.canvasDrafts().contains { $0.text == "最后一字" })
  }
}
