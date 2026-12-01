import AppKit
import AtlasCore
import PDFKit
import ScreenCaptureKit
import SwiftUI
import Testing
@testable import LivingAtlas

@MainActor struct CanvasV9Tests {
  private struct Camera: Codable, Equatable {
    var x = 35.0, y = 80.0, zoom = 1.0, overview = false
  }

  private func seedRun(_ store: AtlasStore, title: String, point: CGPoint, parent: AtlasRun? = nil,
                       reference: String? = nil, source: String? = nil) throws -> AtlasRun {
    let draft = try store.beginCanvasQuestion(x: point.x, y: point.y, text: title,
      sourcePlacementID: source ?? parent.map { "map.turn." + $0.turnID },
      reference: reference, wholeAnswer: parent?.id)
    let run = try store.start(question: draft.text, referenceID: draft.referenceID, canvas: draft)
    _ = try store.append("恢复时先重建已提交的查询，再检查草稿是否仍然有效。\n\n**阅读位置**可以单独保存。", to: run.id)
    return try store.finish(run.id, status: .completed)
  }

  @Test func scopeUsesTrueHistoryAndDirectSourcesWithoutImportingOtherInquiries() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let material = try store.createWriting(.markdown, canvasOrigin: .zero, initialText: "共享材料记录")
    let published = try store.publishWriting(material, blocks: WrittenMarkdown.parse("共享材料记录").blocks.map(\.content))
    let source = "map.document." + published.id
    let reference = try store.referenceCanvasMaterial(version: #require(published.currentVersionID), target: published.id)
    let a = try seedRun(store, title: "第一条探究", point: CGPoint(x: 450, y: 0), reference: reference, source: source)
    let unrelated = try seedRun(store, title: "另一条探究", point: CGPoint(x: 0, y: 440), reference: reference, source: source)
    let b = try seedRun(store, title: "证据是什么？", point: CGPoint(x: 950, y: 0), parent: a)
    let c = try seedRun(store, title: "还有什么差异？", point: CGPoint(x: 1450, y: 0), parent: b)
    let sibling = try seedRun(store, title: "能举例吗？", point: CGPoint(x: 950, y: 450), parent: a)
    let local = try store.beginCanvasQuestion(x: 1450, y: 450, text: "待补充", sourcePlacementID: id(c), wholeAnswer: c.id)
    let pending = try store.keepCanvasQuestion(local)
    let map = try store.atlasMap()
    let threads = CanvasThreads(map: map, endpoints: Dictionary(map.entries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first }))
    #expect(threads.focus(id(b)) == [source, id(a), id(b), id(c), id(sibling), "map.content." + pending.id])
    #expect(!threads.focus(id(b)).contains(id(unrelated)))
    #expect(threads.focus(source).contains(id(unrelated)))
    #expect(threads.hidden(by: [id(a), id(b)]) == [id(b), id(c), id(sibling), "map.content." + pending.id])
    #expect(threads.hidden(by: [id(b)]) == [id(c), "map.content." + pending.id])
    #expect(threads.ancestors(of: id(c)) == [source, id(a), id(b)])
    #expect(c.parentRunID == b.id)
  }

  @Test func followUpWordsAndHydrationStayWithinTheirBudgets() throws {
    let domain = UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: domain))
    defer { prefs.removePersistentDomain(forName: domain) }
    #expect(QuickFollowUps.load(from: prefs) == QuickFollowUps.standard)
    QuickFollowUps.save([" 比较边界 ", "", "按时间整理", "比较边界"], in: prefs)
    #expect(QuickFollowUps.load(from: try #require(UserDefaults(suiteName: domain))) == ["比较边界", "按时间整理"])
    #expect(QuickFollowUps.appending("比较边界", to: "继续核对") == "继续核对\n比较边界")
    QuickFollowUps.restore(in: prefs)
    #expect(QuickFollowUps.load(from: prefs) == QuickFollowUps.standard)
    var draft = QuickFollowUpDraft(words: QuickFollowUps.standard)
    #expect(!Bool(draft.add(" 展开说明 ")))
    #expect(!Bool(draft.add("第一行\n第二行")))
    #expect(Bool(draft.add("  列出风险  ")))
    #expect(draft.suggestions == ["给个反例"])
    #expect(!Bool(draft.rename("列出风险", to: "举个例子")))
    #expect(Bool(draft.rename("列出风险", to: "核对风险")))
    draft.move("核对风险", by: -1)
    draft.remove("对比差异")
    #expect(draft.words == ["展开说明", "举个例子", "通俗解释", "核对风险"])
    for number in 1...6 { #expect(Bool(draft.add("词条 \(number)"))) }
    #expect(draft.isFull)
    #expect(!Bool(draft.add("超出上限")))
    QuickFollowUps.save(draft.words, in: prefs)
    #expect(QuickFollowUps.load(from: try #require(UserDefaults(suiteName: domain))) == draft.words)
    draft.restore()
    #expect(draft.words == QuickFollowUps.standard)
    let legacy = (0...10).map { "旧词条 \($0)" }
    QuickFollowUps.save(legacy, in: prefs)
    #expect(QuickFollowUps.load(from: prefs) == legacy)
    let cache = CanvasPreviewCache(countLimit: 3, byteLimit: 6)
    cache.insert("甲", for: "A", cost: 2)
    cache.insert("乙", for: "B", cost: 2)
    #expect(cache.value(for: "A") as String? == "甲")
    cache.insert("丙丁", for: "C", cost: 4)
    #expect(cache.value(for: "B") as String? == nil)
    #expect(cache.count == 2 && cache.cost == 6)
    cache.clear()
    #expect(cache.count == 0 && cache.cost == 0)
    let active: Set<String> = ["editor", "stream", "drag", "anchor"]
    #expect(CanvasHydration.readers(eligible: (0..<100).map(String.init), protected: active,
      resumed: [], whileMoving: nil) == active.union(["0", "1"]))
    #expect(CanvasHydration.readers(eligible: ["away", "new"], protected: active,
      resumed: ["new"], whileMoving: ["old", "away"]) == active.union(["away"]))
  }

  private func id(_ run: AtlasRun) -> String { "map.turn." + run.turnID }

  private func native<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    (view as? T) ?? view.subviews.lazy.compactMap { native(type, in: $0) }.first
  }

  private func click(_ window: NSWindow, _ x: Double, _ y: Double) throws {
    let host = try #require(window.contentView)
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let point = CGPoint(x: x, y: host.bounds.height - y)
      window.sendEvent(try #require(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
    }
  }

  // On a physical Mac the same native flow optionally captures the window at backing resolution.
  @Test func canvasFocusFoldAndBranchThroughTheWindow() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let domain = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(255, forKey: CanvasHint.seenKey)
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(root, creating: true)
    let store = try #require(session.store)
    let a = try seedRun(store, title: "进程回收后，什么值得恢复？", point: .zero)
    let b = try seedRun(store, title: "如何保留已提交查询？", point: CGPoint(x: 365, y: 0), parent: a)
    let c = try seedRun(store, title: "恢复查询时如何验证一致性？", point: CGPoint(x: 730, y: 0), parent: b)
    let other = try seedRun(store, title: "屏幕旋转与阅读手势", point: CGPoint(x: 36, y: 345))
    try store.saveViewState(Camera(), key: "map.camera")
    for var entry in try store.atlasMap().entries {
      if entry.expanded { try store.toggleMapEntry(entry); entry.expanded = false }
      let destination: CGPoint
      switch entry.target {
      case a.turnID: destination = .zero
      case b.turnID: destination = CGPoint(x: 365, y: 0)
      case c.turnID: destination = CGPoint(x: 730, y: 0)
      default: destination = CGPoint(x: 36, y: 345)
      }
      try store.moveMapEntries([entry], dx: destination.x - entry.x, dy: destination.y - entry.y)
    }
    try session.refresh(store)
    let requested = Binding<String?>(get: { session.writingReference }, set: { session.writingReference = $0 })
    let host = NSHostingView(rootView: MapOverview(s: session, store: store, requestedRun: requested)
      .defaultAppStorage(defaults))
    let window = NSWindow(contentRect: CGRect(x: 34, y: 62, width: 1120, height: 640),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Living Atlas"
    window.isReleasedWhenClosed = false
    let app = NSApplication.shared
    let previousActivationPolicy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    defer { app.setActivationPolicy(previousActivationPolicy) }
    defer { window.orderOut(nil); window.contentView = nil; window.close() }

    func settle() async throws { try await Task.sleep(for: .milliseconds(450)); host.layoutSubtreeIfNeeded() }
    func camera() throws -> Camera { try #require(try store.readViewState(Camera.self, key: "map.camera")) }
    func coordinates(_ entry: MapEntry, in pose: Camera) -> CGPoint {
      CGPoint(x: pose.x + entry.x * pose.zoom, y: pose.y + entry.y * pose.zoom)
    }
    func ink(_ entry: MapEntry, in pose: Camera) throws -> Int {
      let origin = coordinates(entry, in: pose)
      let bounds = CGRect(x: origin.x + 26 * pose.zoom, y: origin.y + 40 * pose.zoom,
        width: 170 * pose.zoom, height: 25 * pose.zoom)
        .intersection(host.bounds)
      guard !bounds.isNull, !bounds.isEmpty else { return 0 }
      let rep = try #require(host.bitmapImageRepForCachingDisplay(in: bounds))
      host.cacheDisplay(in: bounds, to: rep)
      var dark = 0
      for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
          if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
            max(color.redComponent, color.greenComponent, color.blueComponent) < 0.5 { dark += 1 }
        }
      }
      return dark
    }
    func select(_ entry: MapEntry, at pose: Camera, using surface: MapSurface) {
      let p = coordinates(entry, in: pose)
      surface.box?(CGRect(x: p.x + 40, y: p.y + 35, width: 25, height: 25), false, true)
    }
    func toggleFold(_ entry: MapEntry, at pose: Camera) throws {
      let canvas = try #require(native(MapSurface.self, in: host))
      let frame = try #require(canvas.entranceFrame?(entry.id))
      try click(window, frame.maxX - 3, max(22, frame.minY + min(42, frame.height * 0.24)))
    }
    func picture(_ name: String) async throws {
      guard let path = ProcessInfo.processInfo.environment["ATLAS_V9_SHOTS"] else { return }
      let out = URL(fileURLWithPath: path)
      try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
      let shareable = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
      let target = shareable?.windows.first { $0.windowID == CGWindowID(window.windowNumber) }
      let config = SCStreamConfiguration()
      if #available(macOS 14.2, *) { config.includeChildWindows = true }
      config.ignoreShadowsSingleWindow = true
      config.width = Int(window.frame.width * window.backingScaleFactor)
      config.height = Int(window.frame.height * window.backingScaleFactor)
      let rep: NSBitmapImageRep
      if let target, let cg = try? await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config)
      {
        rep = NSBitmapImageRep(cgImage: cg)
      } else {
        let view = (name.hasPrefix("06") ? window.childWindows?.last?.contentView : nil) ?? host
        rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
      }
      let png = try #require(rep.representation(using: .png, properties: [:]))
      try png.write(to: out.appendingPathComponent(name + ".png"))
      try #require(window.backingScaleFactor == 2)
    }
    try await settle()
    let before = try store.atlasMap().entries
    let first = try #require(before.first { $0.id == id(a) })
    let child = try #require(before.first { $0.id == id(b) })
    let grandchild = try #require(before.first { $0.id == id(c) })
    let unrelated = try #require(before.first { $0.id == id(other) })
    let surface = try #require(native(MapSurface.self, in: host))
    select(first, at: Camera(), using: surface)
    try await settle()
    try #require(try ink(unrelated, in: Camera()) > 30)
    try await picture("01-全画布")
    try #require(surface.focusThread?() == true)
    try await settle()
    let rack = try camera()
    #expect(rack != Camera())
    #expect(try ink(first, in: rack) > 15)
    #expect(try ink(grandchild, in: rack) > 15)
    #expect(try ink(unrelated, in: rack) < 15)
    let dimmed = try #require(surface.entranceFrame?(unrelated.id))
    #expect(dimmed.intersects(host.bounds))
    #expect(try store.atlasMap().entries == before)
    try await picture("02-聚焦当前脉络")
    surface.pan?(24, 8)
    surface.magnify?(0.96, CGPoint(x: 200, y: 110))
    surface.persist?()
    try await settle()
    #expect(try camera() != rack)
    try #require(surface.escapeReturn?() == true)
    try await settle()
    let moved = try camera()
    #expect(moved == Camera())
    #expect(try ink(unrelated, in: moved) > 30)

    select(child, at: moved, using: surface)
    try await settle()
    try toggleFold(child, at: moved)
    try await settle()
    #expect(try store.readViewState([String].self, key: "map.folded-follow-ups") == [child.id])
    #expect(try ink(grandchild, in: moved) < 15)
    select(first, at: moved, using: surface)
    try await settle()
    try toggleFold(first, at: moved)
    try await settle()
    #expect(try ink(child, in: moved) < 15)
    try await picture("03-折叠整支")
    try toggleFold(first, at: moved)
    try await settle()
    #expect(try ink(child, in: moved) > 30)
    #expect(try ink(grandchild, in: moved) < 15)
    #expect(try camera() == moved)
    #expect(try store.atlasMap().entries == before)
    try await picture("04-恢复外层与内层计数")
    session.writingReference = c.id
    try await settle()
    #expect(try store.readViewState([String].self, key: "map.folded-follow-ups") == [])
    let projected = try #require(surface.cameraPresentation?())
    let located = Camera(x: projected.x, y: projected.y, zoom: projected.zoom)
    let landed = try #require(surface.entranceFrame?(grandchild.id))
    try #require(surface.trialArea?(CGPoint(x: landed.minX + 20, y: landed.minY + 16)) == "node-header")
    try #require(surface.focusThread?() == true)
    try await settle()
    if ProcessInfo.processInfo.environment["ATLAS_V9_SHOTS"] != nil {
      try await picture("07-多状态聚焦浮条")
      window.setContentSize(CGSize(width: 760, height: 640))
      try await settle()
      try await picture("08-多状态聚焦浮条-窄窗")
      window.setContentSize(CGSize(width: 1120, height: 640))
      try await settle()
    }
    try #require(surface.branchSelection?() == true)
    try await settle()
    let input = try #require(native(QuestionText.self, in: host))
    func inputBox() throws -> CGRect {
      let scroll = try #require(input.enclosingScrollView)
      let rect = scroll.convert(scroll.bounds, to: host)
      return host.isFlipped ? rect : CGRect(x: rect.minX, y: host.bounds.height - rect.maxY,
        width: rect.width, height: rect.height)
    }
    var box = try inputBox()
    try click(window, box.minX + 99, box.minY - 23)
    try await settle()
    #expect(input.string == "举个例子")
    #expect(window.firstResponder === input)
    try await picture("05-原地分叉与快捷追问")
    if let path = ProcessInfo.processInfo.environment["ATLAS_V10_BRANCH_FIXTURE"] {
      try FileManager.default.copyItem(at: root, to: URL(fileURLWithPath: path))
      let copy = try AtlasStore(directory: URL(fileURLWithPath: path))
      try copy.saveViewState(located, key: "map.camera")
    }
    box = try inputBox()
    try click(window, box.maxX - 15, box.minY - 23)
    try await settle()
    try await picture("06-编辑快捷追问")
    func editorWindow() throws -> NSWindow {
      let windows = (window.childWindows ?? []) + NSApplication.shared.windows
      let editor = windows.first { $0 !== window && $0.isVisible && (320...430).contains($0.frame.width) && $0.frame.height > 230 }
      return try #require(editor, "快捷追问浮层应该打开")
    }
    if let path = ProcessInfo.processInfo.environment["ATLAS_V9_SHOTS"] {
      let editor = try editorWindow()
      let destination = URL(fileURLWithPath: path).appendingPathComponent("06b-快捷追问浮层特写.png")
      let screenshot = Process()
      screenshot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      screenshot.arguments = ["-x", "-o", "-l" + String(editor.windowNumber), destination.path]
      try screenshot.run()
      screenshot.waitUntilExit()
      try #require(screenshot.terminationStatus == 0)
      let image = try #require(NSBitmapImageRep(data: Data(contentsOf: destination)))
      try #require(editor.backingScaleFactor == 2 && image.pixelsWide >= 672)
    }
    func clickEditor(_ x: Double, _ y: Double) async throws {
      try click(editorWindow(), x, y)
      try await settle()
    }
    func editorKey(_ code: UInt16, _ character: String) async throws {
      let editor = try editorWindow()
      let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.windowNumber, context: nil,
        characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
      editor.sendEvent(event)
      try await settle()
    }
    func enterEditorText(_ text: String) async throws {
      let field = try #require(try editorWindow().firstResponder as? NSTextView)
      field.selectAll(nil)
      field.insertText(text, replacementRange: field.selectedRange())
      try await editorKey(36, "\r")
    }
    let initialBounds = try #require(editorWindow().contentView).bounds
    let inset = (initialBounds.width - 336) / 2
    // Native popovers include chrome outside the 336 pt editor; track changes in height as rows move.
    try await clickEditor(inset + 54, initialBounds.height - 91)
    try await clickEditor(inset + 32, 306)
    try await clickEditor(inset + 32, 266)
    try await clickEditor(inset + 304, 306)
    let changedHeight = try #require(editorWindow().contentView).bounds.height
    try await clickEditor(inset + 300, changedHeight - 41)
    let reloaded = try #require(UserDefaults(suiteName: domain))
    let customized = ["展开说明", "举个例子", "列出风险", "通俗解释"]
    #expect(QuickFollowUps.load(from: reloaded) == customized)
    try click(window, box.maxX - 15, box.minY - 23)
    try await settle()
    let savedHeight = try #require(editorWindow().contentView).bounds.height
    try await clickEditor(inset + 44, savedHeight - 41)
    try await editorKey(53, "\u{1b}")
    #expect(QuickFollowUps.load(from: defaults) == customized)

    try click(window, box.maxX - 15, box.minY - 23)
    try await settle()
    try await clickEditor(inset + 115, 100)
    try await enterEditorText("核对边界")
    try await clickEditor(inset + 118, 306)
    try await clickEditor(inset + 118, 306)
    try await enterEditorText("核对适用边界")
    let editedHeight = try #require(editorWindow().contentView).bounds.height
    try await clickEditor(inset + 300, editedHeight - 41)
    #expect(QuickFollowUps.load(from: defaults) == customized + ["核对适用边界"])
    #expect(input.string == "举个例子")
    box = try inputBox()
    try click(window, box.maxX - 124, box.maxY + 47)
    try await settle()
    let saved = try #require(try store.writings().first { $0.kind == .question })
    let snapshot = try store.atlasMap()
    let thread = CanvasThreads(map: snapshot, endpoints: Dictionary(snapshot.entries.map { ($0.target, $0) },
      uniquingKeysWith: { first, _ in first }))
    let branch = try #require(snapshot.entries.first { $0.target == saved.id })
    #expect(thread.focus(id(c)).contains(branch.id))
    let branchPose = try #require(surface.cameraPresentation?())
    #expect(try ink(branch, in: Camera(x: branchPose.x, y: branchPose.y, zoom: branchPose.zoom)) > 20)
    #expect(try store.runs().count == 4)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V9_SAMPLES"] != nil))
  func prepareV9MixedSamples() throws {
    let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_V9_SAMPLES"]))
    let pdfURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("首版设计原型/资料/样本/进程恢复实验手册.pdf")
    for count in [100, 300] {
      let store = try AtlasStore(directory: root.appendingPathComponent("Atlas-\(count)"))
      let pdf = try store.importPDF(at: pdfURL)
      var last: AtlasRun?
      for n in 0..<(count / 3) {
        let point = CGPoint(x: 500 * (n % 8), y: 500 * (n / 8))
        last = try seedRun(store, title: "状态恢复 · 第 \(n + 1) 轮", point: point, parent: n % 5 == 0 ? nil : last)
      }
      for n in 0..<(count / 3) {
        let raw = "# 原始记录 \(n + 1)\n\n查询、草稿和阅读位置各自恢复。"
        let note = try store.createWriting(.markdown,
          canvasOrigin: CGPoint(x: 500 * (n % 8), y: 5000 + 500 * (n / 8)), initialText: raw)
        _ = try store.publishWriting(note, blocks: WrittenMarkdown.parse(raw).blocks.map(\.content))
      }
      let map = try store.atlasMap()
      let pages = try (0..<(count - map.entries.count)).map { index in
        try store.canvasPage(pdf, index: index % 3, at: CGPoint(x: 440 * (index % 8), y: 10000 + 550 * (index / 8)))
      }
      try store.putCanvasEntries(pages)
      #expect(try store.atlasMap().entries.count == count)
    }
  }
}
