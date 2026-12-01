import AppKit
import PDFKit
import ScreenCaptureKit
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct CanvasMinimalWorkspaceTests {
  private struct Camera: Codable {
    var x = 50.0, y = 62.0, zoom = 1.0, overview = false
  }

  private func withWorkspace(_ name: String = "远航札记", _ body: (Session, URL) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-v13a-" + UUID().uuidString)
    let domain = "LivingAtlas.test.v13a." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer {
      defaults.removePersistentDomain(forName: domain)
      try? FileManager.default.removeItem(at: root)
    }
    defaults.set(true, forKey: CanvasHint.skipKey)
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(root.appendingPathComponent(name), creating: true)
    try await body(session, root)
  }

  private func window(_ session: Session) -> NSWindow {
    let host = NSHostingView(rootView: Workspace().environmentObject(session)
      .defaultAppStorage(session.defaults).preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top))
    let frame = CGRect(x: 40, y: 52, width: 1200, height: 696)
    let window = NSWindow(contentRect: frame,
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.title = "Living Atlas"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    host.sizingOptions = []
    window.minSize = frame.size
    window.contentView = host
    window.setFrame(frame, display: true)
    window.makeKeyAndOrderFront(nil)
    return window
  }

  private func native<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    view as? T ?? view.subviews.lazy.compactMap { native(type, in: $0) }.first
  }

  private func settle(_ window: NSWindow, _ milliseconds: Int = 310) async throws {
    try await Task.sleep(for: .milliseconds(milliseconds))
    window.contentView?.layoutSubtreeIfNeeded()
  }

  private func textEditor(in window: NSWindow, placeholder: String) async throws -> NSTextView {
    @MainActor func field(in view: NSView) -> NSTextField? {
      if let field = view as? NSTextField, field.isEditable, field.placeholderString == placeholder { return field }
      for child in view.subviews {
        if let input = field(in: child) { return input }
      }
      return nil
    }
    let host = try #require(window.contentView)
    let deadline = ContinuousClock.now + .seconds(2)
    while ContinuousClock.now < deadline {
      host.layoutSubtreeIfNeeded()
      if let input = field(in: host) {
        if input.currentEditor() == nil { input.selectText(nil) }
        if let editor = input.currentEditor() as? NSTextView { return editor }
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw AtlasStoreError.invalid("Missing editable field: \(placeholder)")
  }

  private func capture(_ window: NSWindow, _ name: String) async throws {
    let scenes = [
      "01-空白": "01-空白画布", "05a-关系气泡": "02-文档卡片与连线提示",
      "03a-目录": "03-万能搜索", "06-同步预览": "04-画板同步预览",
    ]
    if let folder = ProcessInfo.processInfo.environment["ATLAS_V15_SHOTS"], let scene = scenes[name] {
      let output = URL(fileURLWithPath: folder, isDirectory: true)
      try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
      let file = output.appendingPathComponent(scene + ".png")
      let config = SCStreamConfiguration()
      config.ignoreShadowsSingleWindow = true
      config.showsCursor = false
      config.width = Int(window.frame.width * 2)
      config.height = Int(window.frame.height * 2)
      let image: NSBitmapImageRep
      if #available(macOS 14.4, *), let content = try? await SCShareableContent.currentProcess,
        let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }),
        let frame = try? await SCScreenshotManager.captureImage(
          contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config) {
        image = NSBitmapImageRep(cgImage: frame)
        print("V15 · ScreenCaptureKit · " + scene)
      } else {
        let host = try #require(window.contentView)
        image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        print("V15 · NSWindow contentView · " + scene)
      }
      try #require(image.representation(using: .png, properties: [:])).write(to: file)
      try #require(window.backingScaleFactor == 2)
      try #require(image.pixelsWide == Int(window.frame.width * 2))
      try #require(image.pixelsHigh == Int(window.frame.height * 2))
    }
    guard let folder = ProcessInfo.processInfo.environment["ATLAS_V13A_SHOTS"] else { return }
    let output = URL(fileURLWithPath: folder, isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let host = try #require(window.contentView)
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    try #require(window.backingScaleFactor == 2)
    try #require(bitmap.pixelsWide == Int(host.bounds.width * 2))
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent(name + ".png"))

  }

  private func key(_ window: NSWindow, _ character: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
    if modifiers.contains(.command), let content = window.contentView,
      let canvas = native(MapSurface.self, in: content) {
      try #require(canvas.performKeyEquivalent(with: event))
    } else {
      window.sendEvent(event)
    }
  }

  private func pointer(_ window: NSWindow, in surface: MapSurface, from a: CGPoint, to b: CGPoint? = nil) throws {
    func send(_ kind: NSEvent.EventType, _ point: CGPoint, _ count: Int) throws {
      let event = try #require(NSEvent.mouseEvent(with: kind, location: surface.convert(point, to: nil),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: count, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1))
      window.sendEvent(event)
    }
    try send(.leftMouseDown, a, 1)
    if let b {
      for step in 1...12 {
        let ratio = Double(step) / 12
        try send(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * ratio, y: a.y + (b.y - a.y) * ratio), step + 1)
      }
    }
    try send(.leftMouseUp, b ?? a, 14)
  }

  private func note(_ title: String, body: String, in store: AtlasStore, x: Double, y: Double, compact: Bool = true) throws -> MapEntry {
    let source = "# " + title + "\n\n" + body
    let draft = try store.createWriting(.markdown, canvasOrigin: CGPoint(x: x, y: y), initialText: source)
    let item = try store.publishWriting(draft, blocks: WrittenMarkdown.parse(source).blocks.map(\.content))
    let card = try #require(store.atlasMap().entries.first { $0.target == item.id })
    if compact && card.expanded { try store.toggleMapEntry(card) }
    return try #require(store.atlasMap().entries.first { $0.id == card.id })
  }

  @Test func nativeNavigationGroupingAndDirectRelation() async throws {
    let app = NSApplication.shared
    let previous = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(previous) }

    try await withWorkspace("空白图谱") { session, _ in
      let window = window(session)
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      app.activate(ignoringOtherApps: true)
      try await settle(window)
      try await capture(window, "01-空白")
    }

    try await withWorkspace { session, _ in
      let store = try #require(session.store)
      let first = try note("航线复盘", body: "给外部研究保留可核对的潮汐表。", in: store, x: 55, y: 100)
      let second = try note("补给安排", body: "离港前登记水量、天气和备用锚地。", in: store, x: 495, y: 100)
      let third = try note("港口观察", body: "用同一天的潮高与风向校对锚泊记录。", in: store, x: 370, y: 325)
      _ = try note("旧日志", body: "历史航线的航标编号。", in: store, x: 30, y: 385)
      _ = try note("观察清单", body: "记录海风和能见度。", in: store, x: 730, y: 360)
      let oldGroup = try store.createMapRegion(title: "沿岸观察", frame: CGRect(x: 335, y: 275, width: 320, height: 190),
        placementIDs: [third.id])
      try store.saveViewState(Camera(), key: "map.camera")
      try session.refresh(store)

      let window = window(session)
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      app.activate(ignoringOtherApps: true)
      try await settle(window)
      let host = try #require(window.contentView)
      let surface = try #require(native(MapSurface.self, in: host))
      try #require(window.makeFirstResponder(surface))

      // Box selection uses the same native canvas input as a pointer marquee.
      surface.box?(CGRect(x: 100, y: 150, width: 710, height: 140), false, true)
      try await settle(window)
      try key(window, "g", code: 5, modifiers: .command)
      try await settle(window)
      let created = try #require(try store.canvasRegions().first { $0.id != oldGroup })
      #expect(created.title == AtlasL10n.Groups.新分组)
      #expect(try store.atlasMap().entries.filter { $0.regionID == created.id }.map(\.id).sorted() == [first.id, second.id].sorted())
      #expect(window.attachedSheet == nil)
      let editor = try await textEditor(in: window, placeholder: AtlasL10n.Groups.分组名称)
      editor.selectAll(nil)
      editor.insertText("出航准备", replacementRange: NSRange(location: NSNotFound, length: 0))
      try await settle(window, 80)
      try await capture(window, "04-内联编辑")
      try key(window, "\r", code: 36)
      try await settle(window)
      #expect(try store.canvasRegions().first { $0.id == created.id }?.title == "出航准备")
      try key(window, "z", code: 6, modifiers: .command)
      try await settle(window)
      #expect(try store.canvasRegions().map(\.id) == [oldGroup])
      #expect(try store.atlasMap().entries.first { $0.id == first.id }?.regionID == nil)

      session.area = .history
      try await settle(window)
      #expect(!surface.participatesInCanvasCommands)
      session.assistantDestination = first.id
      session.area = .overview
      try await settle(window, 450)
      try await capture(window, "02-贴卡与返回")
      session.assistantDestination = third.id
      try await settle(window, 450)
      #expect(surface.goBack?() == true)
      try await settle(window, 450)
      #expect(surface.goBack?() == true)
      try await settle(window, 450)
      #expect(surface.goBack?() == false)

      session.openCanvasPalette()
      try await settle(window)
      try await capture(window, "03a-目录")
      let search = try await textEditor(in: window, placeholder: AtlasL10n.Canvas.搜索或执行命令)
      search.insertText("外部研究", replacementRange: NSRange(location: NSNotFound, length: 0))
      try await settle(window, 650)
      try await capture(window, "03b-正文与命令")
      session.commandPalette = false
      try await settle(window)

      let firstRect = try #require(surface.entranceFrame?(first.id))
      let secondRect = try #require(surface.entranceFrame?(second.id))
      surface.box?(CGRect(x: firstRect.midX - 4, y: firstRect.midY - 4, width: 8, height: 8), false, true)
      let start = ConnectAnchorSide.trailing.point(on: firstRect, overhang: 5)
      let windowPoint = surface.convert(start, to: nil)
      @MainActor func hitHandle() -> Bool {
        host.layoutSubtreeIfNeeded()
        let hit = host.hitTest(host.superview?.convert(windowPoint, from: nil) ?? windowPoint)
        return hit?.accessibilityLabel() == ConnectAnchorSide.trailing.label
      }
      let deadline = ContinuousClock.now + .seconds(2)
      while !hitHandle() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
      try #require(hitHandle(), "Expected the trailing connection handle at \(start) for \(firstRect)")
      try pointer(window, in: surface, from: start, to: CGPoint(x: secondRect.midX, y: secondRect.midY))
      try await settle(window)
      try await capture(window, "05-拖线之后")
      let edge = try #require(try store.atlasMap().edges.first { $0.from == first.target && $0.to == second.target },
        "拖线结束后没有关系。\(session.error)")
      #expect(edge.label == CoreL10n.Relations.相关)
      #expect(window.attachedSheet == nil)
      let middle = (firstRect.maxX + secondRect.minX) / 2
      try pointer(window, in: surface, from: CGPoint(x: middle, y: firstRect.midY - 1))
      try await settle(window)
      try await capture(window, "05a-关系气泡")
      try pointer(window, in: surface, from: CGPoint(x: middle + 100, y: firstRect.midY + 37))
      try await settle(window, 120)
      #expect(try store.atlasMap().edges.isEmpty)
      #expect(window.attachedSheet == nil)
      try await capture(window, "05b-移除连线与撤销")
      try key(window, "z", code: 6, modifiers: .command)
      try await settle(window)
      #expect(try store.atlasMap().edges.map(\.id) == [edge.id])
      try key(window, "z", code: 6, modifiers: [.command, .shift])
      try await settle(window)
      #expect(try store.atlasMap().edges.isEmpty)
      try key(window, "z", code: 6, modifiers: .command)
      try await settle(window)

      let plan = try store.planBoard(source: store.boardSource(id: first.target))
      _ = try store.applyBoard(plan, selected: Set(plan.changes.filter(\.selectedByDefault).map(\.id)), at: CGPoint(x: 1180, y: 135))
      let latest = try store.writing(id: first.target)
      let outline = "# 航线复盘\n\n给外部研究保留可核对的潮汐表。\n\n## 复核路线\n\n起航前核对气压与风浪等级。"
      let changed = try store.saveWritingDraft(latest, body: outline)
      _ = try store.publishWriting(changed, blocks: WrittenMarkdown.parse(outline).blocks.map(\.content))
      NotificationCenter.default.post(name: .atlasWritingChanged, object: store.workspaceID, userInfo: ["itemID": latest.id])
      try session.refresh(store)
      try await settle(window)
      session.boardAssistantRequest = .init(name: "航线复盘", sync: true)
      try await settle(window, 520)
      #expect(window.attachedSheet == nil)
      try await capture(window, "06-同步预览")
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V13B_SHOTS"] != nil))
  func milestoneRetinaComparison() async throws {
    let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_V13B_SHOTS"]))
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let app = NSApplication.shared
    let previous = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(previous) }

    func picture(_ host: NSWindow, _ name: String) async throws {
      try #require(host.backingScaleFactor == 2)
      let view = try #require(host.contentView)
      let dimensions = (Int(view.bounds.width * 2), Int(view.bounds.height * 2))
      let config = SCStreamConfiguration()
      config.width = dimensions.0
      config.height = dimensions.1
      config.ignoreShadowsSingleWindow = true
      let shareable = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
      let image: NSBitmapImageRep
      if let target = shareable?.windows.first(where: { $0.windowID == CGWindowID(host.windowNumber) }),
        let frame = try? await SCScreenshotManager.captureImage(
          contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config) {
        image = NSBitmapImageRep(cgImage: frame)
      } else {
        image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
      }
      #expect(image.pixelsWide == dimensions.0 && image.pixelsHigh == dimensions.1)
      try #require(image.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(name + ".png"))
    }

    try await withWorkspace { session, _ in
      let store = try #require(session.store)
      let parent = try note("航线复盘", body: "将潮汐表、风向和历史航程放在同一时间轴上。\n\n## 离港前\n\n优先核对退潮时段、备选锚地和船舶吃水。需保留原始观测日期。",
        in: store, x: 68, y: 84)
      _ = try note("旧日志", body: "历史航线、航标编号与启航时间。", in: store, x: 58, y: 263)
      _ = try note("港口观察", body: "在同一天比对潮高与风向。", in: store, x: 385, y: 302)
      let grouped = try note("补给安排", body: "核对储水量、气压与备用锚地。", in: store, x: 770, y: 130)
      let group = try store.createMapRegion(title: "出航准备",
        frame: CGRect(x: 725, y: 60, width: 359, height: 275), placementIDs: [grouped.id])
      let material = try store.writing(id: parent.target)
      let version = try #require(material.currentVersionID)
      let reference = try store.referenceCanvasMaterial(version: version, target: material.id)
      let draft = try store.beginCanvasQuestion(x: 486, y: 84, text: "潮高记录如何校对？",
        sourcePlacementID: parent.id, reference: reference)
      let question = try store.keepCanvasQuestion(draft)
      let questionEntry = try #require(try store.atlasMap().entries.first { $0.target == question.id })
      try store.moveCanvasSelection(regionIDs: [], placementIDs: [questionEntry.id], dx: 575 - questionEntry.x, dy: 100 - questionEntry.y)
      let live = try #require(try store.atlasMap().entries.first { $0.id == parent.id })
      try store.toggleMapEntry(live)
      try store.saveViewState(Camera(x: 8, y: 0, zoom: 0.91, overview: false), key: "map.camera")
      try session.refresh(store)
      let host = window(session)
      defer { host.orderOut(nil); host.contentView = nil; host.close() }
      app.activate(ignoringOtherApps: true)
      try await settle(host, 1100)
      try await picture(host, "02-展开阅读")
      let content = try #require(host.contentView)
      let surface = try #require(native(MapSurface.self, in: content))
      try #require(host.makeFirstResponder(surface))
      try pointer(host, in: surface, from: CGPoint(x: 8 + 0.91 * 80, y: 0.91 * 99))
      try await settle(host)
      try await picture(host, "02a-铆钉")

      // The same real board source and fixed overview camera are used by both builds.
      let boardBody = """
        # 沿海航线手册

        ## 启航准备

        - 核对水位与锚泊
          - 记录风向
          - 记录吃水

        - 备选方案
          - 记录补给

        ## 海况观察

        - 港口记录
          - 潮汐表
          - 海流方向

        ## 返航复盘

        - 历史日志
          - 核对航标
        """
      let boardDraft = try store.createWriting(.markdown, initialText: boardBody)
      let board = try store.publishWriting(boardDraft, blocks: WrittenMarkdown.parse(boardBody).blocks.map(\.content))
      let plan = try store.planBoard(source: store.boardSource(id: board.id))
      let boardOrigin = CGPoint(x: 1750, y: 0)
      _ = try store.applyBoard(plan, selected: Set(plan.changes.filter(\.selectedByDefault).map(\.id)), at: boardOrigin)
      try session.refresh(store)
      host.orderOut(nil)
      host.contentView = nil
      try await Task.sleep(for: .milliseconds(120))
      try store.saveViewState(Camera(x: -655, y: 46, zoom: 0.395, overview: true), key: "map.camera")
      let overviewWindow = window(session)
      defer { overviewWindow.orderOut(nil); overviewWindow.contentView = nil; overviewWindow.close() }
      try await settle(overviewWindow, 850)
      try await picture(overviewWindow, "03-活设计画板总览")

      let updated = boardBody.replacingOccurrences(of: "记录风向", with: "记录风向和阵风") + "\n\n## 灯塔复核\n\n- 核对灯塔日志"
      let edited = try store.saveWritingDraft(board, body: updated)
      _ = try store.publishWriting(edited, blocks: WrittenMarkdown.parse(updated).blocks.map(\.content))
      try session.refresh(store)
      session.boardAssistantRequest = .init(name: "沿海航线手册", sync: true)
      try await settle(overviewWindow, 700)
      try await picture(overviewWindow, "04-同步预览")
      _ = group
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V13B_MOTION_SHOTS"] != nil))
  func milestoneMotionAndTidy() async throws {
    let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_V13B_MOTION_SHOTS"]))
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let app = NSApplication.shared
    let previous = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(previous) }
    let replay = try CanvasStreamReplay()
    defer { replay.close() }
    try await Task.sleep(for: .milliseconds(85))
    let port = try #require(replay.listener.port?.rawValue)
    var records = [[String: Any]]()

    try await withWorkspace("航线手记") { session, _ in
      let store = try #require(session.store)
      try session.saveProfile(ProviderProfile(address: "http://127.0.0.1:" + String(port), model: "atlas-retina-replay"))
      let parent = try note("航线复盘", body: "离港前对照潮高与锚地。", in: store, x: 45, y: 160)
      _ = try note("旧日志", body: "保留历史航标与时间。", in: store, x: 15, y: 393)
      let bridge = try note("外海观测", body: "核对阵风方向。", in: store, x: 1320, y: 190)
      let far = try note("北岸水位档案", body: "每月复核北岸潮高记录，保留同日期来源。", in: store, x: 3040, y: 180)
      _ = try store.createMapRegion(title: "外海观测", frame: CGRect(x: 1270, y: 110, width: 530, height: 370), placementIDs: [bridge.id])
      _ = try store.createMapRegion(title: "北岸水位", frame: CGRect(x: 2970, y: 100, width: 560, height: 420), placementIDs: [far.id])
      try store.saveViewState(Camera(x: 52, y: 40, zoom: 0.9), key: "map.camera")
      try session.refresh(store)
      let host = window(session)
      defer { host.orderOut(nil); host.contentView = nil; host.close() }
      app.activate(ignoringOtherApps: true)
      host.contentView?.wantsLayer = true
      try await settle(host, 800)
      let content = try #require(host.contentView)
      let surface = try #require(native(MapSurface.self, in: content))
      try #require(host.backingScaleFactor == 2)

      @MainActor func bitmap() throws -> NSBitmapImageRep {
        let image = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: image)
        return image
      }
      func write(_ image: NSBitmapImageRep, _ name: String) throws {
        try #require(image.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(name + ".png"))
      }
      @MainActor func sequence(_ name: String, at offsets: [Int], trigger: () throws -> Void) async throws {
        let start = ContinuousClock.now
        try trigger()
        var frames = [(String, NSBitmapImageRep)]()
        var timeOnHold = Duration.zero
        for offset in offsets {
          try await Task.sleep(until: start + .milliseconds(offset) + timeOnHold)
          let now = ContinuousClock.now
          surface.holdCameraPresentation?(true)
          defer { surface.holdCameraPresentation?(false) }
          let pose = try #require(surface.cameraPresentation?())
          let elapsed = (start.duration(to: now) - timeOnHold).components
          let stamp = Int(elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000)
          let filename = name + "-" + String(offset)
          records.append(["file": filename, "elapsed_ms": stamp, "zoom": pose.zoom, "x": pose.x, "y": pose.y])
          try await Task.sleep(for: .milliseconds(45))
          content.layoutSubtreeIfNeeded()
          frames.append((filename, try bitmap()))
          timeOnHold += now.duration(to: .now)
        }
        for (filename, frame) in frames { try write(frame, filename) }
        let json = try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: out.appendingPathComponent("镜头时间.json"), options: .atomic)
      }
      @MainActor func select(_ id: String) throws {
        let frame = try #require(surface.entranceFrame?(id))
        surface.box?(CGRect(x: frame.minX + 12, y: frame.minY + 10, width: 18, height: 19), false, true)
      }

      try select(parent.id)
      try await settle(host, 130)
      try #require(surface.branchSelection?() == true)
      try await settle(host, 430)
      let draft = try #require(try store.canvasDrafts().first)
      #expect(draft.sourcePlacementID == parent.id)
      let filled = try store.editCanvasQuestion(draft, text: "怎样校对潮高记录？")
      try await sequence("双人镜", at: [45, 125, 285, 455]) { session.send(canvas: filled) }
      if !replay.streams.isEmpty {
        try replay.emit("确认日期、潮位基准和观测站，再比较同一时段的记录。", to: 0, finish: true)
      }
      try await settle(host, 380)
      try write(bitmap(), "双人镜-回答已显示")
      let branch = try #require(try store.atlasMap().entries.first { $0.kind == "turn" })

      try await sequence("飞跃", at: [35, 180, 320, 546, 740]) { session.assistantDestination = far.id }
      try #require(surface.goBack?() == true)
      try await settle(host, 690)
      try select(branch.id)
      try await settle(host, 95)
      try await sequence("景深", at: [45, 180, 420]) { try #require(surface.focusThread?() == true) }
      try #require(surface.focusThread?() == true)
      try await settle(host, 430)
      try await sequence("连续总览", at: [30, 55, 155, 245, 470]) { try #require(surface.zoomFromKey?("0") == true) }

      // Interruption takes the exact visible zoom and then applies the user's pan.
      let settled = try #require(surface.cameraPresentation?())
      try #require(surface.zoomFromKey?("+") == true)
      var during = settled
      for _ in 0..<14 {
        try await Task.sleep(for: .milliseconds(12))
        during = try #require(surface.cameraPresentation?())
        if during.zoom > settled.zoom { break }
      }
      try #require(during.zoom > settled.zoom)
      #expect(during.zoom < settled.zoom * 1.25)
      surface.pan?(17, -6)
      let handedOff = try #require(surface.cameraPresentation?())
      #expect(handedOff.zoom == during.zoom && abs(handedOff.x - during.x - 17) < 0.01 && abs(handedOff.y - during.y + 6) < 0.01)
      try await settle(host, 250)
      #expect(surface.cameraPresentation?() == handedOff)
      let json = try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys])
      try json.write(to: out.appendingPathComponent("镜头时间.json"))
    }

    try await withWorkspace("排版样本") { session, _ in
      let store = try #require(session.store)
      let parent = try note("四条潮汐追问", body: "离港前复核潮汐表。", in: store, x: 68, y: 100)
      let source = try store.writing(id: parent.target)
      let version = try #require(source.currentVersionID)
      let ref = try store.referenceCanvasMaterial(version: version, target: source.id)
      for text in ["记录来自哪里？", "怎样核对时间？", "怎样比较两次潮高？", "风向偏差怎么处理？"] {
        let draft = try store.beginCanvasQuestion(x: 530, y: 100, text: text,
          sourcePlacementID: parent.id, reference: ref, automaticBranchPlacement: true)
        _ = try store.keepCanvasQuestion(draft)
      }
      let local = try store.createWriting(.markdown, initialText: "# 海岸手册\n\n## 海况观察\n\n- 潮汐\n\n## 靠岸复核\n\n- 航标")
      let manuscript = try store.publishWriting(local, blocks: [])
      let plan = try store.planBoard(source: store.boardSource(id: manuscript.id))
      _ = try store.applyBoard(plan, selected: Set(plan.changes.filter(\.selectedByDefault).map(\.id)), at: CGPoint(x: 1110, y: 90))
      let module = try #require(try store.atlasMap().entries.first { $0.board?.role == .module })
      for _ in 1...4 { _ = try store.addBoardChild(of: module, asChild: true) }
      let nudge = try note("待整理的一页", body: "这张手动放置的卡片挤在树列旁。", in: store, x: 110, y: 290)
      try store.saveViewState(Camera(x: 95, y: 48, zoom: 0.395, overview: true), key: "map.camera")
      try session.refresh(store)
      let host = window(session)
      defer { host.orderOut(nil); host.contentView = nil; host.close() }
      try await settle(host, 600)
      let content = try #require(host.contentView)
      let surface = try #require(native(MapSurface.self, in: content))
      @MainActor func picture(_ name: String) throws {
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(name + ".png"))
      }
      try picture("排版-追问和分组")
      let peers = try store.atlasMap().entries.filter { $0.kind == "content" && $0.board == nil && $0.id != nudge.id }
      let first = try #require(peers.first)
      try store.moveCanvasSelection(regionIDs: [], placementIDs: [nudge.id], dx: first.x - nudge.x + 14, dy: first.y - nudge.y + 14)
      NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
      try await settle(host)
      try picture("排版-整理前")
      let menu = try #require(surface.boardCanvasMenu?(CGPoint(x: 40, y: 560)))
      let tidy = try #require(menu.item(withTitle: "整理排版"))
      surface.runBoardMenu(tidy)
      try await settle(host, 660)
      try picture("排版-整理后")
      let tidyState = try store.atlasMap().entries
      try key(host, "z", code: 6, modifiers: .command)
      try await settle(host)
      #expect(try store.atlasMap().entries != tidyState)
      try picture("排版-撤销后")
    }
  }

  @Test func pdfDefaultPlacementCommitsWithTheDocumentAndSupportsUndo() async throws {
    try await withWorkspace { session, root in
      let store = try #require(session.store)
      for count in [1, 3] {
        let file = root.appendingPathComponent("样本-\(count).pdf")
        let document = PDFDocument()
        for index in 0..<count {
          let paper = NSImage(size: CGSize(width: 350, height: 470), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Page \(index + 1)" as NSString).draw(at: CGPoint(x: 36, y: 390))
            return true
          }
          let page = try #require(PDFPage(image: paper))
          document.insert(page, at: index)
        }
        try #require(document.write(to: file))
        let pdf = try store.importPDF(at: file, canvasPlacement: { original, parsed in
          #expect(try store.pdfs().allSatisfy { $0.id != original.id })
          if parsed.pageCount == 1 {
            return try store.canvasPage(original, document: parsed, index: 0, at: .zero)
          }
          return store.canvasBook(original, at: .zero)
        })
        let entry = try #require(try store.atlasMap().entries.first { $0.target == pdf.id })
        #expect(entry.expanded)
        #expect(entry.page?.index == (count == 1 ? 0 : nil))
        try #require(try store.replayMapEdit(redo: false))
        #expect(try store.atlasMap().entries.allSatisfy { $0.target != pdf.id })
        #expect(try store.pdf(versionID: pdf.versionID).id == pdf.id)
        try #require(try store.replayMapEdit(redo: true))
        #expect(try store.atlasMap().entries.contains(entry))
      }
    }
  }

  @Test func overlapAndRelationEditsUseTheCanvasHistory() async throws {
    try await withWorkspace { session, _ in
      let store = try #require(session.store)
      let first = try note("材料甲", body: "原句甲", in: store, x: 30, y: 40)
      let second = try note("材料乙", body: "原句乙", in: store, x: 70, y: 60)
      let originals = try store.atlasMap().entries
      let sizes = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, CGSize(width: 328, height: 280)) })
      try store.arrangeOverlap(anchor: first.id, neighbours: [second.id], sizes: sizes, cameraOrigin: .zero, zoom: 1)
      #expect(try store.atlasMap().entries != originals)
      try #require(try store.replayMapEdit(redo: false))
      #expect(try store.atlasMap().entries == originals)
      try #require(try store.replayMapEdit(redo: true))
      let lhs = try #require(try store.writing(id: first.target).currentVersionID)
      let rhs = try #require(try store.writing(id: second.target).currentVersionID)
      try store.relate(.markdown(documentID: first.target, versionID: lhs, selection: []),
        .markdown(documentID: second.target, versionID: rhs, selection: []), as: .related_to,
        reason: "", entrances: (first.id, second.id))
      let edge = try #require(try store.atlasMap().edges.first)
      try store.reviseMapRelation(edge, kind: .supports, explanation: "两份证据", reverse: true)
      let changed = try #require(try store.atlasMap().edges.first)
      #expect(changed.from == second.target && changed.fromEntrance?.id == second.id)
      let frozen = try store.canvasRelationSource(version: #require(edge.relationVersion))
      #expect(Set(try store.relationEntrances(frozen).values) == [first.id, second.id])
      try store.removeMapRelation(changed)
      #expect(try store.atlasMap().edges.isEmpty)
      try #require(try store.replayMapEdit(redo: false))
      #expect(try store.atlasMap().edges.first?.relationVersion == changed.relationVersion)
      try #require(try store.replayMapEdit(redo: false))
      #expect(try store.atlasMap().edges.first?.relationVersion == edge.relationVersion)
    }
  }
}

extension CanvasMinimalWorkspaceTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V142_SEEDS"] != nil))
  func replayIdenticalRetinaScenes() async throws {
    let seeds = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_V142_SEEDS"]))
    let fm = FileManager.default
    let app = NSApplication.shared
    let previous = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(previous) }
    for scene in ["library", "board", "detail", "meeting"] {
      let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      let name = scene == "meeting" ? "远航系统策划" : "远航札记"
      let copy = root.appendingPathComponent(name)
      try fm.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: root) }
      try fm.copyItem(at: seeds.appendingPathComponent(scene == "detail" ? "board" : scene), to: copy)
      let domain = "LivingAtlas.review." + UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: domain))
      defaults.set(true, forKey: CanvasHint.skipKey)
      defer { defaults.removePersistentDomain(forName: domain) }
      let session = Session(defaults: defaults) { _ in nil }
      try session.open(copy)
      let store = try #require(session.store)
      if scene == "detail" {
        try store.saveViewState(Camera(x: -1600, y: -230, zoom: 0.94, overview: false), key: "map.camera")
      } else if scene == "meeting" {
        try store.saveViewState(Camera(x: 15, y: 55, zoom: 0.455, overview: false), key: "map.camera")
      }
      let win = window(session)
      defer { win.orderOut(nil); win.contentView = nil; win.close() }
      app.activate(ignoringOtherApps: true)
      try await settle(win, 850)
      let host = try #require(win.contentView)
      let surface = try #require(native(MapSurface.self, in: host))
      try #require(win.makeFirstResponder(surface))
      try #require(host.bounds.size == CGSize(width: 1200, height: 696))
      try await capture(win, scene)
      if scene == "library" {
        let doc = try #require(try store.writings().first { $0.title == "补给安排" })
        let before = try #require(try store.atlasMap().entries.first { $0.target == doc.id })
        let rect = try #require(surface.entranceFrame?(before.id))
        let point = CGPoint(x: rect.midX, y: rect.minY + 17)
        let wp = surface.convert(point, to: nil)
        print("card probe", rect, point, wp, host.hitTest(host.convert(wp, from: nil)) as Any)
        for step in 0...13 {
          let fraction = Double(min(12,step)) / 12
          let pos = surface.convert(CGPoint(x: point.x + 27*fraction, y: point.y + 12*fraction), to: nil)
          let kind: NSEvent.EventType = step == 0 ? .leftMouseDown : (step == 13 ? .leftMouseUp : .leftMouseDragged)
          let event = try #require(NSEvent.mouseEvent(with: kind, location: pos, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
            context: nil, eventNumber: step + 1, clickCount: 1, pressure: step == 13 ? 0 : 1))
          win.sendEvent(event)
          try await Task.sleep(for: .milliseconds(25))
        }
        try await settle(win, 350)
        let after = try #require(try store.atlasMap().entries.first { $0.id == before.id })
        print("card movement", before.x,before.y,after.x,after.y,session.error)
        try #require(after.x > before.x + 24 && after.y > before.y + 8 && !after.expanded)
        let moved = try #require(surface.entranceFrame?(before.id))
        try pointer(win, in: surface, from: CGPoint(x: moved.maxX - 43, y: moved.minY + 20))
        try await settle(win, 410)
        try #require(try store.atlasMap().entries.first { $0.id == before.id }?.expanded == true)
      }
      if scene == "board" {
        session.boardAssistantRequest = .init(name: "沿海航线手册", sync: true)
        try await settle(win, 750)
        try await capture(win, "diff")
      }
      if scene == "meeting" {
        session.openCanvasPalette()
        try await settle(win, 250)
        let search = try #require(win.firstResponder as? NSTextView)
        search.insertText("评审待办", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle(win, 180)
        try key(win, "\r", code: 36)
        try await settle(win, 800)
        try await capture(win, "patrol")
        try key(win, "\u{1b}", code: 53)
        try key(win, "\u{1b}", code: 53)
        try #require(win.makeFirstResponder(surface))
        try key(win, "p", code: 35, modifiers: [.option, .command])
        try await settle(win, 700)
        for _ in 0..<2 { try key(win, "\u{f703}", code: 124); try await settle(win, 650) }
        try #require(surface.isPresenting)
        try await capture(win, "stage")
      }
    }
  }
}
