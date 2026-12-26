import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveJEditorAndSnapTests {
  init() { _ = NSApplication.shared }

  @Test func triggerBoundariesAndWikiPriority() {
    func query(_ text: String) -> MarkdownSlashMenu.ActiveQuery? {
      MarkdownSlashMenu.activeQuery(in: text, cursorUTF16: text.utf16.count)
    }
    for prefix in ["", "🧑🏽‍💻 ", "A\n", "A\r", "A\r\n", "A\t", "标题　"] {
      #expect(query(prefix + "/")?.query == "")
      let active = query(prefix + "/表格")
      #expect(active?.query == "表格")
      #expect(active?.range == NSRange(location: prefix.utf16.count, length: 3))
    }
    for text in ["https://", "https://foo", "file:///bar", "a/b", "</div>", "//todo", "/x/y",
      "/has space", "/a\tb", "/a　b", "[[", "[[target /link", "/[[target", "```swift\n/code",
      "> ```swift\n> /", "  ```\r\n  /", "````\n```\n/h2", "/" + String(repeating: "a", count: 25)] {
      #expect(query(text) == nil, "Unexpected query in \(text)")
    }
    #expect(query("```swift\n/hidden\n```\n/h3")?.query == "h3")
    #expect(query("/" + String(repeating: "😀", count: 24))?.range.length == 49)
    #expect(MarkdownSlashMenu.activeQuery(in: "/😀", cursorUTF16: 2) == nil)
    #expect(MarkdownSlashMenu.activeQuery(in: "/math suffix", cursorUTF16: 5)?.query == "math")
    #expect(MarkdownSlashMenu.activeQuery(in: "/", cursorUTF16: -1) == nil)
    #expect(MarkdownSlashMenu.activeQuery(in: "/", cursorUTF16: 2) == nil)
  }

  @Test func bilingualRankingAndTemplates() {
    let commands = MarkdownSlashMenu.matching("")
    #expect(commands == [.h2, .h3, .todo, .tip, .warning, .math, .mermaid, .table, .code, .wikilink, .divider, .quote, .note, .toggle, .date])
    for command in commands {
      #expect(MarkdownSlashMenu.matching(command.alias).first == command)
      #expect(!command.title.isEmpty)
      #expect(NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil) != nil)
      #expect(command.cursorOffsetUTF16 <= command.template.utf16.count)
    }
    #expect(MarkdownSlashMenu.matching("表格") == [.table])
    #expect(MarkdownSlashMenu.matching("流程图") == [.mermaid])
    #expect(MarkdownSlashMenu.matching("LaTeX") == [.math])
    #expect(MarkdownSlashMenu.matching("link") == [.wikilink])
    #expect(MarkdownSlashMenu.matching("heading") == [.h2, .h3])
    #expect(MarkdownSlashMenu.matching("表").prefix(2) == [.table, .mermaid])
    #expect(MarkdownSlashMenu.matching("unknown").isEmpty)
    #expect(MarkdownSlashCommand.math.template == "$$\n\n$$")
    #expect(MarkdownSlashCommand.code.cursorOffsetUTF16 == 4)
    let diagram = MarkdownSlashCommand.mermaid
    #expect((diagram.template as NSString).substring(from: diagram.cursorOffsetUTF16).hasPrefix("Start]"))
  }

  @Test func nativePanelKeysCaretUndoEscapeIMEAndWikiHandoff() async throws {
    // The test runner may be a background app. Keep real AppKit event delivery
    // and first-responder handling without stealing the foreground application's focus.
    final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true } }
    let bounds = CGRect(x: 0, y: 0, width: 580, height: 420)
    let window = KeyWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let editor = BoardWikiLinkTextView(frame: bounds)
    editor.isRichText = false
    editor.allowsUndo = true
    let region = CanvasRegion(id: "r", viewID: "canvas", title: "Atlas", topicID: nil,
      parentID: nil, frame: bounds, collapsed: false, revision: 1)
    editor.wikiLinkTargets = { .init(regions: [region], cards: [], titles: [:]) }
    window.contentView = editor
    window.makeKeyAndOrderFront(nil)
    try #require(window.makeFirstResponder(editor))
    func key(_ code: UInt16, _ text: String) throws {
      guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
      else { Issue.record("Could not create key event"); return }
      NSApp.sendEvent(event)
    }
    func type(_ text: String) {
      editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    var visible: Bool { window.childWindows?.contains { $0.isVisible && !$0.canBecomeKey } == true }
    let prefix = "📝 "
    type(prefix)
    type("/")
    try await Task.sleep(for: .milliseconds(50))
    try #require(visible && window.firstResponder === editor)
    let popup = try #require(window.childWindows?.first)
    #expect(popup.frame.height > 280 && popup.frame.height < 360)
    try key(126, "\u{f700}") // Wrap to the date, then back through the first item.
    for _ in 0..<6 { try key(125, "\u{f701}") }
    try key(36, "\r")
    #expect(editor.string == prefix + "$$\n\n$$")
    #expect(editor.selectedRange() == NSRange(location: prefix.utf16.count + 3, length: 0))
    #expect(!visible)
    let undo = try #require(editor.undoManager)
    undo.undo()
    try #require(editor.string == prefix + "/")
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    try #require(visible)
    try key(53, "\u{1b}")
    #expect(!visible)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    #expect(!visible)
    type("l")
    #expect(visible)
    editor.setMarkedText("in", selectedRange: NSRange(location: 2, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(editor.hasMarkedText() && !visible)
    type("ink")
    try #require(editor.string == prefix + "/link" && visible)
    try key(48, "\t")
    #expect(editor.string == prefix + "[[")
    #expect(editor.selectedRange().location == prefix.utf16.count + 2)
    try #require(visible)
    try key(36, "\r")
    #expect(editor.string == prefix + "[[Atlas]]")
    #expect(!visible)
  }

  @Test func cardPreviewAndCommittedCoordinatesWithAndWithoutCommand() throws {
    let fixture = try BoardOfficeTests.Fixture()
    defer { fixture.cleanUp() }
    let store = fixture.store
    let source = try store.quickCaptureCard(title: "A", body: "", at: CGPoint(x: 220, y: 160))
    let target = try store.quickCaptureCard(title: "B", body: "", at: CGPoint(x: 720, y: 460))
    let camera = MapCamera(x: 0, y: 0, zoom: 1.5)
    for bypass in [false, true] {
      let map = try store.atlasMap()
      let entry = try #require(map.entries.first { $0.id == source.id })
      let visibility = CanvasVisibility(map: map, regions: [], tree: CanvasRegionTree([]),
        endpoints: [:], minimumZoom: MapCamera.minimumZoom)
      let overview = MapOverview(s: fixture.session, store: store, map: map, camera: camera,
        selection: [entry.id], visibility: visibility, canvasSize: CGSize(width: 1600, height: 1000))
      let raw = CGSize(width: (target.x - entry.x + 3) * camera.zoom, height: 0)
      let preview = overview.snapSelection(raw, regionsOnly: false, bypassSnap: bypass)
      #expect(preview.guides.isEmpty == bypass)
      let expected = target.x + (bypass ? 3 : 0)
      #expect(entry.x + preview.screenTranslation.width / camera.zoom == expected)
      overview.finishCardDrag(entry, raw: raw, bypassSnap: bypass)
      let saved = try #require(try store.atlasMap().entries.first { $0.id == entry.id })
      #expect(saved.x == expected && saved.y == entry.y)
    }
  }

  @Test func liveRegionPreviewModifierCancellationAndCommit() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let harness = BoardOfficeTests()
    let start = CGRect(x: 60, y: 80, width: 240, height: 160)
    let id = try f.store.createMapRegion(title: "A", frame: start)
    try f.store.createMapRegion(title: "B", frame: start.offsetBy(dx: 420, dy: 270))
    try f.store.saveViewState(MapCamera(x: 0, y: 0, zoom: 1), key: "map.camera")
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    func surface(_ view: NSView) -> RegionHitSurface? {
      if let rim = view as? RegionHitSurface, rim.chrome?.region.id == id { return rim }
      for child in view.subviews { if let found = surface(child) { return found } }
      return nil
    }
    let rim = try #require(window.contentView.flatMap(surface))
    let origin = rim.convert(CGPoint.zero, to: nil).x
    let delta = CGSize(width: 423, height: 0)
    func send(_ type: NSEvent.EventType, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws {
      let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
      NSApp.sendEvent(event)
    }
    rim.chrome?.track(delta)
    try await harness.settle(window)
    #expect(abs(rim.convert(CGPoint.zero, to: nil).x - origin - 420) < 1)
    try send(.flagsChanged, 55, .command)
    try await harness.settle(window)
    #expect(abs(rim.convert(CGPoint.zero, to: nil).x - origin - 423) < 1)
    try send(.flagsChanged, 55, [])
    try await harness.settle(window)
    #expect(abs(rim.convert(CGPoint.zero, to: nil).x - origin - 420) < 1)
    try send(.keyDown, 53, [])
    rim.chrome?.finish(delta)
    #expect(try f.store.canvasRegions().first { $0.id == id }?.frame == start)
    rim.chrome?.track(delta)
    rim.chrome?.finish(delta)
    #expect(try f.store.canvasRegions().first { $0.id == id }?.frame == start.offsetBy(dx: 420, dy: 0))
  }
}
