import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveOPolishAndVelocityUITests {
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

  private func event(_ window: NSWindow, _ key: String, _ code: UInt16,
                     _ flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
  }

  @Test func linkChipReplacesMentionWithLiveBacklink() async throws {
    let restore = enableAccessibility()
    defer { restore() }
    let f = try Fixture()
    defer { f.cleanUp() }
    let target = try f.store.quickCaptureCard(title: "潮汐", body: "", at: .zero)
    let source = try f.store.quickCaptureCard(title: "观测", body: "今晚潮汐预报", at: .zero)
    let popover = CardRelationsPopover(card: target, title: "潮汐", candidates: [],
      load: { try f.store.cardGraphSummary(cardID: target.id) },
      convert: { try f.store.linkUnlinkedMention(mention: $0, targetTitle: $0.targetTitle) },
      connect: { _, _ in }, remove: { _ in }, open: { _ in }, jump: { _, _ in }, close: {})
    let window = harness.nativeWindow(popover.environment(\.accessibilityEnabled, true))
    defer { close(window) }
    try await harness.settle(window)
    let button = "card.links.convertUnlinked." + source.id
    #expect(element("card.backlink." + source.id, in: window) == nil)
    try press(button, in: window)
    try await harness.settle(window)
    #expect(element(button, in: window) == nil)
    #expect(element("card.backlink." + source.id, in: window) != nil)
    #expect(try f.store.boardCard(target: source.target)?.body == "今晚[[潮汐]]预报")
  }

  @Test func customTagCountsCombineWithStatusKeywordAndClear() async throws {
    let restore = enableAccessibility()
    defer { restore() }
    let f = try Fixture()
    defer { f.cleanUp() }
    let sea = BoardTag("Sea", .sage), log = BoardTag("Log", .plum), risk = BoardTag("风险", .terracotta)
    var ids: [String] = []
    for (title, tags) in [("North", [sea, risk]), ("South", [sea]), ("East", [log, risk])] {
      let entry = try f.store.quickCaptureCard(title: title, body: "", at: .zero)
      try f.store.editBoardCard(entry, title: title, body: "", tags: tags)
      ids.append(entry.id)
    }
    var open = true
    let view = MapOverview(s: f.session, store: f.store, spotlightOpen: Binding(get: { open }, set: { open = $0 }))
    let window = harness.nativeWindow(view.defaultAppStorage(f.defaults).environment(\.accessibilityEnabled, true))
    defer { close(window) }
    try await harness.settle(window, 550)
    let board = try #require(f.session.mountedCanvas(f.store))
    let tags = BoardSpotlightFilter.customTags(in: board.entries)
    #expect(tags.map(\.id) == ["Log", "Sea"])
    #expect(tags.map(\.count) == [1, 2])
    #expect(element("board.spotlight.tags", in: window) != nil)
    // Host the real menu actions separately to avoid blocking on AppKit's tracking loop.
    let bar = BoardSpotlightBar(filter: board.$spotlightFilter, keywordFocused: board.$spotlightKeywordFocused,
      count: 3, tags: tags, step: board.stepSpotlight)
    let menu = NSHostingView(rootView: VStack { bar.tagActions }.environment(\.accessibilityEnabled, true))
    menu.frame = CGRect(x: 10, y: 10, width: 200, height: 130)
    window.contentView?.addSubview(menu)
    try await harness.settle(window, 180)
    try press("board.spotlight.tag.Sea", in: window)
    try await harness.settle(window, 230)
    #expect(Set(board.spotlightMatches) == Set(ids.prefix(2)))
    board.spotlightFilter.preset = .risk
    board.spotlightFilter.query = "North"
    #expect(board.spotlightMatches == [ids[0]])
    board.spotlightFilter.query = "East"
    #expect(board.spotlightMatches.isEmpty)
    try press("board.spotlight.removeTag", in: window)
    #expect(board.spotlightMatches == [ids[2]])
    try await harness.settle(window, 180)
    try press("board.spotlight.clear", in: window)
    #expect(!board.spotlightActive && board.spotlightMatches.count == 3)
    try press("board.spotlight.tag.Sea", in: window)
    board.focusLayout()
    try await harness.settle(window, 150)
    try harness.key(window, "\u{1B}", code: 53)
    #expect(!open && board.spotlightFilter == .init())
  }

  @Test func keyboardPreviewJumpOpenAndAsk() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    for name in ["North", "South", "East"] {
      let body = "Compass bearing \(name)"
      _ = try f.store.importMarkdown(from: f.root.appendingPathComponent(name + ".md"),
        original: Data(body.utf8), blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
    }
    let hits = try AtlasSearchIndex(store: f.store).matches("Compass")
    try #require(hits.count >= 3)
    // A background test process cannot acquire key status from the foreground app.
    final class SearchWindow: NSWindow { override var isKeyWindow: Bool { true } }
    for action in ["return", "open", "ask", "stale"] {
      var opened: [String] = [], asked: [String] = []
      let window = SearchWindow(contentRect: CGRect(x: 30, y: 40, width: 900, height: 620),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(rootView: AtlasSearchPanel(store: f.store, profile: nil,
        onOpen: { opened.append($0.hit.id) }, onAsk: { asked.append($0) }, initialQuery: "Compass")
        .environmentObject(f.session).environment(\.accessibilityEnabled, true))
      window.makeKeyAndOrderFront(nil)
      defer { close(window) }
      try await harness.settle(window, 600)
      let host = try #require(window.contentView)
      let field = try #require(harness.native(NSTextField.self, in: host))
      try #require(window.makeFirstResponder(field))
      for code: UInt16 in [125, 125, 126] {
        try harness.key(window, code == 125 ? "\u{F701}" : "\u{F700}", code: code, mods: .function)
        try await harness.settle(window, 60)
      }
      let editor = try #require(field.currentEditor() as? NSTextView)
      switch action {
      case "return": try harness.key(window, "\r", code: 36)
      case "open": NSApp.sendEvent(try event(window, "o", 31))
      case "ask": NSApp.sendEvent(try event(window, "\r", 36))
      default:
        editor.insertText("noSuchHit", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await harness.settle(window, 30)
        try harness.key(window, "\r", code: 36)
      }
      try await harness.settle(window, 120)
      #expect(opened == (["open", "return"].contains(action) ? [hits[1].id] : []), "\(action)")
      #expect(asked.count == (action == "ask" ? 1 : 0), "\(action)")
    }
  }

  @Test func prompterResizesWithoutDrawerAndClampsAtBothEnds() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    _ = try StarterWorksheet.load(into: f.store)
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults))
    defer { close(window) }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    board.startOneClickClass()
    try await harness.settle(window, 500)
    if board.presenter == nil { board.togglePresenter() }
    let panel = try #require(board.presenter)
    defer { panel.close() }
    let controls = panel.controls
    #expect(!controls.tools && controls.fontSize == 16.5)
    try harness.key(window, "=", code: 24, mods: .command)
    #expect(controls.fontSize == 18.5)
    #expect(try panel.performKeyEquivalent(with: event(panel, "+", 24, [.command, .shift])))
    #expect(controls.fontSize == 20.5)
    panel.sendEvent(try event(panel, "-", 27))
    #expect(controls.fontSize == 18.5)
    for _ in 0..<24 { _ = panel.performKeyEquivalent(with: try event(panel, "=", 24)) }
    #expect(controls.fontSize == 54)
    for _ in 0..<24 { _ = panel.performKeyEquivalent(with: try event(panel, "-", 27)) }
    #expect(controls.fontSize == 14)
    try harness.key(window, "0", code: 29, mods: .command)
    #expect(controls.fontSize == 16.5 && !controls.tools)
  }
}
