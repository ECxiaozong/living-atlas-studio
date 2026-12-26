import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

private final class OllamaSSE: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    guard let url = request.url, url.absoluteString == "http://127.0.0.1:11434/v1/chat/completions",
      request.value(forHTTPHeaderField: "Authorization") == nil else {
      client?.urlProtocol(self, didFailWithError: ServiceError.streamAuth)
      return
    }
    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Type": "text/event-stream"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    for delta in ["Local", " synthesis"] {
      client?.urlProtocol(self, didLoad: Data("data: {\"choices\":[{\"delta\":{\"content\":\"\(delta)\"}}]}\n\n".utf8))
    }
    client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}

@MainActor @Suite(.serialized)
struct WaveP1InlineAIWritingUITests {
  private let harness = BoardOfficeTests()
  init() { _ = NSApplication.shared }

  @Test func ollamaSettingsAndSynthesis() async throws {
    var draft = APIModelDraft()
    #expect(draft.missingKey(hasKey: false))
    draft.select(.ollama)
    #expect(draft.secret.isEmpty && draft.keyOptional && !draft.missingKey(hasKey: false))
    let profile = try draft.parsed()
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let ids = try ["A", "B"].map { try store.quickCaptureCard(title: $0, body: "Body", at: .zero).id }
    let entry = try store.createSynthesisCard(sourceIDs: ids, intent: .brief, title: "Test", body: "Offline")
    let controller = BoardSynthesisController(cardID: entry.id)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [OllamaSSE.self]
    for key: String? in [nil, ""] {
      try #require(BoardSynthesisController.canStream(profile: profile, key: key))
      let notice = await controller.receive(store: store) { emit in
        let packet = try BoardSynthesisBuilder.prepare(profile: profile, sources: store.synthesisSources(for: ids),
          intent: .brief, isChinese: false)
        try await profile.send(body: packet.body, key: key, configuration: config, onText: emit)
      }
      #expect(notice == nil && controller.preview == "Local")
      #expect(try store.boardCard(target: entry.target)?.body == "Local synthesis")
    }
  }

  @Test func allEditorBridgesResolveProviderOnlyOnDemand() async throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let profile = try ProviderProfile(address: "http://localhost:11434/v1", model: "test")
    let views = [
      AnyView(AtlasPlainTextEditor(text: "note", onEdit: { _ in })),
      AnyView(BoardTextEditor(text: .constant("note"), placeholder: "", focus: false)),
      AnyView(CanvasSourceEditor(text: "note", store: store, placementID: "test", focus: nil,
        failure: { Issue.record(Comment(rawValue: $0)) }, saveBeforeHiding: { _ in true },
        onEdit: { _ in }, onFocus: { _ in }, onComposition: { _ in }))
    ]
    for view in views {
      var lookups = 0
      let window = harness.nativeWindow(AnyView(view.environment(\.boardInlineAIProvider, {
        lookups += 1
        return (profile, nil, nil)
      })))
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      try await harness.settle(window, 140)
      let editor = try #require(harness.native(BoardWikiLinkTextView.self, in: window.contentView!))
      try #require(window.makeFirstResponder(editor))
      editor.setSelectedRange(NSRange(location: 1, length: 0))
      #expect(lookups == 0)
      editor.openInlineAI()
      let panel = try #require(editor.inlineAIPanel)
      #expect(lookups == 1)
      try harness.key(panel, "\u{1b}", code: 53)
      #expect(editor.inlineAIPanel == nil && editor.string == "note")
      // SwiftUI dismantles the source editor on a later turn and saves its bookmark.
      let host = try #require(window.contentView as? NSHostingView<AnyView>)
      host.rootView = AnyView(EmptyView())
      if editor is CanvasTextView {
        let key = CanvasEditorPlace.key("test")
        for _ in 0..<50 {
          if try store.readViewState(CanvasEditorPlace.self, key: key) != nil { break }
          try await harness.settle(window, 20)
        }
        #expect(try store.readViewState(CanvasEditorPlace.self, key: key) != nil)
      }
    }
  }

  private final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true } }

  private func withEditor(_ run: (BoardWikiLinkTextView, NSWindow) async throws -> Void) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let window = KeyWindow(contentRect: CGRect(x: 50, y: 50, width: 540, height: 360),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let editor = BoardWikiLinkTextView(frame: window.contentView!.bounds)
    defer { editor.inlineAIPanel?.dismiss(); window.orderOut(nil); window.contentView = nil; window.close() }
    editor.isRichText = false
    editor.allowsUndo = true
    editor.string = "private\r\n我看山🌲\r\nsecret"
    window.contentView = editor
    window.makeKeyAndOrderFront(nil)
    try #require(window.makeFirstResponder(editor))
    try await run(editor, window)
  }

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var seen = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let match = find(child as AnyObject) { return match }
      }
      return nil
    }
    return find(window)
  }

  private func press(_ id: String, in window: NSWindow) throws {
    let control = try #require(element(id, in: window))
    try #require(control.accessibilityPerformPress?() == true)
  }

  private func shortcut(_ window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: "j", charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38))
  }

  @Test func selectionParagraphPrivacyDiffAndSingleUndo() async throws {
    try await withEditor { editor, window in
      let original = editor.string
      let range = (original as NSString).range(of: "我看山🌲")
      let undo = try #require(editor.undoManager)
      for below in [false, true] {
        let host = below ? "api.deepseek.com" : "127.0.0.1"
        let address = below ? "https://api.deepseek.com/v1" : "http://127.0.0.1:11434/v1"
        let profile = try ProviderProfile(address: address, model: "test")
        editor.inlineAIProvider = {
          (profile, below ? "fixture" : nil, { packet, _, emit in
            #expect(packet.question.contains("我看山🌲") && !packet.question.contains("private") && !packet.question.contains("secret"))
            try await emit("我看")
            try await Task.sleep(for: .milliseconds(350))
            try await emit("海🌊")
          })
        }
        if below {
          editor.setSelectedRange(NSRange(location: range.location + 1, length: 0))
          let event = try shortcut(window)
          try #require(editor.performKeyEquivalent(with: event))
          #expect(editor.selectedRange() == range)
        } else {
          editor.setSelectedRange(range)
          try await harness.settle(window, 160)
          let bar = try #require(window.childWindows?.first)
          try press("editor.selection.ai", in: bar)
        }
        try await harness.settle(window, 180)
        let panel = try #require(editor.inlineAIPanel)
        #expect(panel.isVisible && panel.accessibilityIdentifier() == "editor.inlineAI.panel")
        let label = below ? AtlasL10n.InlineAI.cloud(host) : AtlasL10n.InlineAI.local(host)
        let badge = try #require(element("editor.inlineAI.privacy", in: panel))
        let value: String? = badge.accessibilityValue?()
        #expect(value == label || badge.accessibilityLabel?() == label)
        #expect(element("editor.inlineAI.customInput", in: panel) != nil)
        try press("editor.inlineAI.polish", in: panel)
        try await harness.settle(panel, 190)
        #expect(element("editor.inlineAI.stop", in: panel) != nil)
        #expect(element("editor.inlineAI.privacy", in: panel) != nil)
        #expect(element("editor.inlineAI.preview", in: panel) != nil)
        try press("editor.inlineAI.diffToggle", in: panel)
        try await harness.settle(panel, 300)
        #expect(element("editor.inlineAI.diff", in: panel) != nil)
        #expect(editor.string == original)
        try press(below ? "editor.inlineAI.insertBelow" : "editor.inlineAI.replace", in: panel)
        try await harness.settle(window, 140)
        #expect(editor.inlineAIPanel == nil)
        let expected = below ? "我看山🌲\n\n我看海🌊" : "我看海🌊"
        try #require(editor.string == original.replacingOccurrences(of: "我看山🌲", with: expected))
        if !below { #expect((editor.string as NSString).substring(with: editor.selectedRange()) == expected) }
        undo.undo()
        #expect(editor.string == original && !undo.canUndo)
      }
    }
  }

  @Test func customInstructionStopRetryAndKeyboardCommit() async throws {
    try await withEditor { editor, window in
      let profile = try ProviderProfile(address: "http://localhost:11434/v1", model: "test")
      var count = 0
      editor.inlineAIProvider = {
        (profile, nil, { packet, _, emit in
          #expect(packet.question.hasPrefix("keep tense"))
          count += 1
          try await emit("new")
          if count == 1 { try await Task.sleep(for: .seconds(5)) }
        })
      }
      let original = editor.string
      for below in [false, true] {
        editor.setSelectedRange(NSRange(location: 0, length: 7))
        editor.openInlineAI()
        let panel = try #require(editor.inlineAIPanel)
        try await harness.settle(panel, 200)
        let field = try #require(panel.firstResponder as? NSTextView)
        field.insertText("keep tense", replacementRange: field.selectedRange())
        @MainActor func enter(_ flags: NSEvent.ModifierFlags) throws {
          let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
          panel.sendEvent(key)
        }
        try enter([])
        try await harness.settle(panel, 180)
        if !below {
          try press("editor.inlineAI.stop", in: panel)
          try await harness.settle(panel, 120)
          try press("editor.inlineAI.retry", in: panel)
          try await harness.settle(panel, 120)
        }
        try enter(below ? .shift : [])
        try await harness.settle(window, 100)
        #expect(editor.string == original.replacingOccurrences(of: "private", with: below ? "private\n\nnew" : "new"))
        editor.undoManager?.undo()
        #expect(editor.string == original)
      }
      #expect(count == 3)
    }
  }

  @Test func imeAndMissingConfiguration() async throws {
    try await withEditor { editor, window in
      var opened = false
      editor.inlineAISettings = { opened = true }
      editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: editor.selectedRange())
      let event = try shortcut(window)
      #expect(!editor.performKeyEquivalent(with: event))
      #expect(editor.hasMarkedText() && editor.inlineAIPanel == nil)
      editor.unmarkText()
      editor.setSelectedRange(NSRange(location: 1, length: 1))
      try #require(editor.performKeyEquivalent(with: event))
      let panel = try #require(editor.inlineAIPanel)
      try await harness.settle(panel, 180)
      try press("editor.inlineAI.settings", in: panel)
      try await harness.settle(window, 100)
      #expect(opened && editor.inlineAIPanel == nil)
    }
  }
}
