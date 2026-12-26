import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveHRound2PolishTests {
  private typealias Fixture = BoardOfficeTests.Fixture
  private let harness = BoardOfficeTests()

  init() { _ = NSApplication.shared }

  private func enableAccessibility() -> () -> Void {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    return { NSApp.accessibilitySetValue(previous, forAttribute: key) }
  }

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var visited = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard visited.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let match = find(child as AnyObject) { return match }
      }
      return nil
    }
    // AppKit may expose only the scroller as an AX child of a SwiftUI scroll area.
    func findDocument(_ view: NSView) -> AnyObject? {
      if let match = find(view) { return match }
      for subview in view.subviews {
        if let match = findDocument(subview) { return match }
      }
      return nil
    }
    return find(window) ?? window.contentView.flatMap(findDocument)
  }

  private func press(_ id: String, in window: NSWindow) throws {
    let button = try #require(element(id, in: window))
    try #require(button.accessibilityPerformPress?() == true)
  }

  private func close(_ window: NSWindow) {
    window.orderOut(nil)
    window.contentView = nil
    window.close()
  }

  @Test func genericActionsAndPenGuide() {
    let english = AtlasL10n.language.hasPrefix("en")
    let generic = [AtlasL10n.Common.cancel, AtlasL10n.Common.save, AtlasL10n.Plugins.install]
    let specific = [AtlasL10n.Center.cancel, AtlasL10n.Center.save, AtlasL10n.Center.install]
    #expect(generic == (english ? ["Cancel", "Save", "Install"] : ["取消", "保存", "安装"]))
    #expect(Set(generic).isDisjoint(with: specific))
    #expect(AtlasL10n.Classroom.highlighter == (english ? "Highlighter" : "荧光笔"))
    #expect(!AtlasL10n.Classroom.highlighter.contains("3 号"))
    #expect(AtlasL10n.Classroom.pensKeys == "⌥1–⌥5  C  [ ]")
  }

  @Test func resumeKeepsLiveLessonInkAndPresenterVisibility() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try StarterWorksheet.load(into: f.store)
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .defaultAppStorage(f.defaults).environment(\.accessibilityEnabled, true))
    defer { close(window) }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    board.startOneClickClass()
    try await harness.settle(window, 500)
    if board.presenter == nil { board.togglePresenter() }
    let presenter = try #require(board.presenter)
    defer { presenter.close() }
    let lesson = try #require(board.lessonSession)
    let stop = try #require(board.boardTour?.current)
    board.appendClassroomMarks([.init(kind: .freehand, points: [.init(x: 75, y: 250), .init(x: 170, y: 300)])])
    let ink = try board.scratchpad.load()
    try #require(!ink.isEmpty)
    for visible in [true, false] {
      if !visible { presenter.orderOut(nil) }
      board.endOneClickClass(showSummary: true)
      try await harness.settle(window, 450)
      let sheet = try #require(window.attachedSheet)
      #expect(!presenter.isVisible)
      try press("blackboard.continueClass", in: sheet)
      try await harness.settle(window, 450)
      #expect(board.endSummary == nil && board.blackboard.enabled)
      #expect(board.lessonSession?.id == lesson.id && board.boardTour?.current?.id == stop.id)
      #expect(try board.scratchpad.load() == ink)
      #expect(presenter.isVisible == visible)
    }
  }

  @Test func coveredAnswerOutsideDrawer() async throws {
    let restore = enableAccessibility()
    defer { restore() }
    let f = try Fixture()
    defer { f.cleanUp() }
    var playback = BoardTourPlayback(route: try StarterWorksheet.load(into: f.store))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: { playback.reveal() },
      spotlight: {}, tool: { _ in }, clear: {}, save: {})
    let panel = PresenterTeleprompterPanel(defaults: f.defaults)
    defer { panel.close() }
    panel.display(playback, remote: remote)
    panel.orderFront(nil)
    try await harness.settle(panel)
    try #require(playback.covered && !panel.controls.tools)
    try press("presenter.revealAnswer", in: panel)
    try await harness.settle(panel, 120)
    #expect(!playback.covered && !panel.controls.tools && !panel.canBecomeKey)
    panel.display(playback, remote: remote)
    try await harness.settle(panel, 120)
    #expect(element("presenter.revealAnswer", in: panel) == nil)
  }

  @Test func errorOnlyChatOffersModelsAndReset() async throws {
    let restore = enableAccessibility()
    defer { restore() }
    let f = try Fixture()
    defer { f.cleanUp() }
    f.session.profile = nil
    let thread = f.session.conversation(for: f.store)
    thread.error = "Missing model"
    let window = harness.nativeWindow(CollaboratorSidebar(session: f.session, store: f.store, thread: thread)
      .environment(\.accessibilityEnabled, true))
    defer { close(window) }
    try await harness.settle(window)
    try #require(thread.messages.isEmpty)
    try press("pupu.error.openModels", in: window)
    try await harness.settle(window, 100)
    #expect(f.session.settings && f.session.settingsSection == .models)
    try press("pupu.newChat", in: window)
    try await harness.settle(window, 100)
    #expect(thread.error.isEmpty && thread.messages.isEmpty)
    #expect(element("pupu.error.openModels", in: window) == nil)
  }

  @Test func shareFollowsClassroomVisibility() async throws {
    let restore = enableAccessibility()
    defer { restore() }
    let f = try Fixture()
    defer { f.cleanUp() }
    f.session.sidebarPlugins = []
    let window = harness.nativeWindow(BoardShareSheet(store: f.store, selectedRegions: [], viewport: .zero, zoom: 1)
      .environmentObject(f.session).environment(\.accessibilityEnabled, true), size: CGSize(width: 566, height: 520))
    defer { close(window) }
    try await harness.settle(window)
    #expect(!f.session.classroomControlsVisible)
    #expect(element("share.classroom.handout", in: window) == nil)
    f.session.sidebarPlugins = [try LocalPluginRegistry.installLectureStudio(in: f.root.appendingPathComponent("plugins"))]
    try await harness.settle(window)
    #expect(f.session.classroomControlsVisible)
    #expect(element("share.classroom.handout", in: window) != nil)
  }

  @Test func arrowKeysMovePreviewWhileQueryHasFocus() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    for name in ["North", "South", "East"] {
      let body = "Compass bearing \(name)"
      _ = try f.store.importMarkdown(from: f.root.appendingPathComponent(name + ".md"),
        original: Data(body.utf8), blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
    }
    let hits = try AtlasSearchIndex(store: f.store).matches("Compass")
    try #require(hits.count >= 3)
    var opened: String?
    let window = harness.nativeWindow(AtlasSearchPanel(store: f.store, profile: nil,
      onOpen: { opened = $0.hit.id }, onAsk: { _ in }, initialQuery: "Compass")
      .environmentObject(f.session).environment(\.accessibilityEnabled, true))
    defer { close(window) }
    try await harness.settle(window, 600)
    let host = try #require(window.contentView)
    let field = try #require(harness.native(NSTextField.self, in: host))
    try #require(window.makeFirstResponder(field))
    try #require(field.currentEditor() != nil)
    for code: UInt16 in [126, 125, 125, 126] {
      try harness.key(window, code == 125 ? "\u{F701}" : "\u{F700}", code: code, mods: .function)
      try await harness.settle(window, 60)
    }
    try press("atlas.search.open", in: window)
    try await harness.settle(window, 100)
    #expect(opened == hits[1].id)
  }

  @Test func inkResolvesInBothAppearances() throws {
    let samples: [(String, UInt32)] = [
      ("#1C2127", 0xFAF8F2), ("#1e1e1e", 0xFAF8F2), ("#C93B32", 0xF06A60),
      ("#1f5fa8", 0x6AB0F3), ("#247A4B", 0x5CC489), ("#008481", 0x008481)
    ]
    for (hex, dark) in samples {
      let color = BlackboardPaper.ink(hex)
      let light = try #require(UInt32(hex.dropFirst(), radix: 16))
      for scheme in [ColorScheme.light, .dark] {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let rgb = color.resolve(in: environment)
        let expected = AtlasPalette.color(scheme == .light ? light : dark).resolve(in: environment)
        #expect(abs(rgb.linearRed - expected.linearRed) < 0.000001)
        #expect(abs(rgb.linearGreen - expected.linearGreen) < 0.000001)
        #expect(abs(rgb.linearBlue - expected.linearBlue) < 0.000001)
        #expect(rgb.opacity == 1)
      }
    }
  }

  @Test func darkControlTextContrastOverWhite() throws {
    var dark = EnvironmentValues()
    dark.colorScheme = .dark
    func luminance(_ color: Color) -> Double {
      let rgb = color.resolve(in: dark)
      return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
    }
    func check(_ style: some ButtonStyle) throws {
      let control = Button(action: {}) { Color.clear.frame(width: 100, height: 14) }
        .buttonStyle(style).background(.white).environment(\.colorScheme, .dark)
      let image = try #require(ImageRenderer(content: control).cgImage)
      let bitmap = NSBitmapImageRep(cgImage: image)
      let background = try #require(bitmap.colorAt(x: 30, y: image.height / 2))
      for ink in [AtlasPalette.ink, AtlasPalette.umber] {
        let ratio = (luminance(ink) + 0.05) / (luminance(Color(nsColor: background)) + 0.05)
        #expect(ratio >= 4.5)
      }
    }
    try check(TopBarPillButtonStyle())
    try check(AtlasMenuButtonStyle())
    try check(AtlasMenuButtonStyle(capsule: true))
  }
}
