import AtlasCore
import SwiftUI
import Testing
import WebKit
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveAWorkspaceTests {
  @Test func sidebarKeepsExpandedReaders() async throws {
    let app = NSApplication.shared
    let policy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(policy) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    let s = Session(defaults: defaults) { _ in nil }
    let store = try AtlasStore(directory: root)
    s.store = store
    let body = "WaveA markdown"
    let note = try store.publishWriting(store.createWriting(.markdown, initialText: body),
      blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
    let run = try store.start(question: "Why?")
    _ = try store.append("WaveA answer", to: run.id)
    _ = try store.finish(run.id, status: .completed)
    for id in [note.id, run.turnID] {
      func entry() throws -> MapEntry { try #require(try store.atlasMap().entries.first { $0.target == id }) }
      try store.resizeMapEntry(entry(), width: 350, height: 420)
      if try !entry().expanded { try store.toggleMapEntry(entry()) }
    }
    for (i, id) in [note.id, run.turnID].enumerated() {
      let e = try #require(try store.atlasMap().entries.first { $0.target == id })
      try store.moveMapEntries([e], dx: Double(20 + i * 370) - e.x, dy: 80 - e.y)
    }
    // This third reader starts partially visible and moves behind Pupu.
    let edge = "WaveA edge"
    _ = try store.publishWriting(store.createWriting(.markdown, canvasOrigin: CGPoint(x: 1040, y: 80), initialText: edge),
      blocks: WrittenMarkdown.parse(edge).blocks.map(\.content))
    var camera = MapCamera()
    camera.overview = false
    camera.zoom = 1
    try store.saveViewState(camera, key: "map.camera")
    try s.refresh(store)
    s.area = .overview
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 780),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: Workspace().environmentObject(s))
    host.sizingOptions = []
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func readers(_ view: NSView) -> [WKWebView] {
      if let reader = view as? WKWebView { return [reader] }
      return view.subviews.flatMap(readers)
    }
    let visible = """
      (() => {const a = document.querySelector('article');
        return !!a && a.innerText.includes('WaveA') && a.getBoundingClientRect().height > 0 &&
          innerHeight > 0 && innerWidth > 0;})()
      """
    let deadline = Date.now.addingTimeInterval(8)
    while Date.now < deadline {
      var count = 0
      for view in readers(host) where try await view.evaluateJavaScript(visible) as? Bool == true { count += 1 }
      if count == 3 { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    let original = readers(host)
    try #require(original.count == 3)
    for view in original {
      try #require(try await view.evaluateJavaScript(visible) as? Bool == true)
      _ = try await view.evaluateJavaScript("window.waveA = true")
    }
    for shown in [true, false] {
      s.assistantShown = shown
      try await Task.sleep(for: .milliseconds(550))
      for view in original {
        #expect(readers(host).contains { $0 === view })
        #expect(try await view.evaluateJavaScript("window.waveA === true") as? Bool == true)
        #expect(try await view.evaluateJavaScript(visible) as? Bool == true)
        if !shown || view.convert(view.bounds, to: host).minX < host.bounds.width - s.assistantWidth {
          #expect(!view.visibleRect.isEmpty && !view.isHiddenOrHasHiddenAncestor)
        }
      }
    }
  }

  @Test func questionPromptOnlyReplacesRepeatedText() {
    #expect(CanvasQuestionPrompt.text(title: "Why?", body: " \n ## Why? \n") == "Why?")
    #expect(CanvasQuestionPrompt.text(title: "# Why?", body: "") == "Why?")
    #expect(CanvasQuestionPrompt.text(title: "Why?", body: "Why?\nMore context") == nil)
    #expect(CanvasQuestionPrompt.text(title: "Why?", body: "Why else?") == nil)
  }

  @Test func generateAnswerSendsSavedQuestion() async throws {
    let app = NSApplication.shared
    let policy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(policy) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    let replay = try CanvasStreamReplay()
    defer { replay.close() }
    let s = Session(defaults: defaults) { _ in nil }
    let store = try AtlasStore(directory: root)
    s.store = store
    s.area = .overview
    let text = "Why is the sky blue?"
    let item = try store.keepCanvasQuestion(store.beginCanvasQuestion(x: 40, y: 80, text: text))
    var camera = MapCamera()
    camera.overview = false
    camera.zoom = 1
    try store.saveViewState(camera, key: "map.camera")
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1150, height: 740),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: MapOverview(s: s, store: store))
    host.sizingOptions = []
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func pressAnswer() throws {
      // Center of the compact prompt at the fixed 1× camera above.
      for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: kind, location: CGPoint(x: 280, y: host.bounds.height - 248),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
        window.sendEvent(event)
      }
    }
    func waitFor(_ condition: () -> Bool) async throws {
      let deadline = Date.now.addingTimeInterval(6)
      while !condition(), Date.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
      try #require(condition())
    }
    try await Task.sleep(for: .milliseconds(500))
    try await waitFor { replay.listener.port != nil }
    try pressAnswer()
    try await waitFor { s.settings }
    #expect(s.settingsSection == .models)
    s.settings = false
    let port = try #require(replay.listener.port)
    s.profile = try ProviderProfile(address: "http://127.0.0.1:\(port.rawValue)", model: "fixture")
    try await Task.sleep(for: .milliseconds(350))
    try pressAnswer()
    try await waitFor { replay.requests.count == 1 }
    let run = try #require(s.runs.first)
    #expect(run.question == text)
    #expect(run.sourceReferenceID != nil)
    #expect(try store.writing(id: item.id) == item)
    try replay.emit("Scattering.", to: 0, finish: true)
    try await waitFor { s.runs.first?.answer == "Scattering." }
  }

  @Test func notesSkipQuestionsAndKeepBlockIndices() async throws {
    let app = NSApplication.shared
    let policy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(policy) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let source = "# Atlas\n\nBody text"
    let note = try store.publishWriting(store.createWriting(.markdown, initialText: source),
      blocks: WrittenMarkdown.parse(source).blocks.map(\.content))
    let question = try store.keepCanvasQuestion(store.beginCanvasQuestion(x: 800, y: 80, text: "Where?"))
    try store.saveViewState(question.id, key: "writing.item")
    var web: WKWebView?
    var factory = CanvasReaderFactory()
    factory.web = {
      let reader = WKWebView(frame: .zero, configuration: $0)
      web = reader
      return reader
    }
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 730),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: WritingDesk(store: store).environment(\.canvasReaderFactory, factory))
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let script = """
      document.querySelector('article h1')?.hidden === true &&
        document.querySelector('section[data-block="1"]')?.innerText.includes('Body text')
      """
    let deadline = Date.now.addingTimeInterval(6)
    while Date.now < deadline {
      if let web, try await web.evaluateJavaScript(script) as? Bool == true { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(try store.readViewState(String.self, key: "writing.item") == note.id)
    let reader = try #require(web)
    #expect(try await reader.evaluateJavaScript(script) as? Bool == true)
  }
}
