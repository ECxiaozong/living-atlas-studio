import AppKit
import GRDB
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@Suite(.serialized) @MainActor struct PupuSidebarUXTests {
  private func session() throws -> Session {
    let defaults = try #require(UserDefaults(suiteName: "PupuSidebarTests." + UUID().uuidString))
    return Session(defaults: defaults) { _ in nil }
  }

  @Test func historySurvivesReopenSwitchContinueAndDelete() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let first: UUID, second: UUID
    let question = "导出成 Markdown。保留所有卡片。"
    do {
      let owner = try session(), store = try AtlasStore(directory: dir)
      owner.store = store
      let thread = owner.conversation(for: store)
      first = thread.activeID
      thread.draft = question
      thread.send(session: owner, store: store)
      thread.reset()
      #expect(thread.messages.isEmpty && thread.history.map(\.id) == [first])
      second = thread.activeID
      thread.draft = "导出 PDF"
      thread.send(session: owner, store: store)
      let other = try store.createCanvasView(title: "旁页")
      try owner.switchCanvas(other.id)
      #expect(owner.conversation(for: try #require(owner.store)).history.isEmpty)
      try owner.switchCanvas(store.canvasID)
      #expect(owner.conversation(for: try #require(owner.store)).messages.last?.shareFormat == "pdf")
    }
    do {
      let owner = try session(), store = try AtlasStore(directory: dir)
      owner.store = store
      let thread = owner.conversation(for: store)
      #expect(thread.activeID == second && thread.messages.last?.shareFormat == "pdf")
      #expect(thread.history.map(\.id) == [second, first])
      #expect(thread.history.last?.title == "导出成 Markdown。" && thread.history.last?.messageCount == 2)
      thread.select(first)
      #expect(thread.messages.first?.text == question && thread.messages.last?.localExport == true)
      #expect(BoardConversation(store: store).activeID == first)
      let profile = try ProviderProfile(address: "https://example.invalid", model: "test")
      let tools = try PupuTools(snapshot: store.pupuSnapshot())
      _ = try await thread.transcript.run(question: "继续", tools: tools, profile: profile, event: { _ in }) { body, _, _, write in
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let rows = try #require(json["messages"] as? [[String: Any]])
        #expect(rows.contains { $0["content"] as? String == question })
        #expect(!rows.contains { $0["content"] as? String == "导出 PDF" })
        try await write("收到。")
      }
      thread.draft = "分享画板"
      thread.send(session: owner, store: store)
      #expect(thread.messages.count == 4 && thread.error.isEmpty)
      thread.delete(second)
      #expect(thread.history.map(\.id) == [first])
    }
    let reopened = try AtlasStore(directory: dir)
    let restored = BoardConversation(store: reopened)
    #expect(restored.messages.last?.shareFormat == "album" && restored.history.first?.messageCount == 4)
    #expect(try reopened.pupuThread(second, messages: BoardConversation.Message.self) == nil)
    restored.delete(first)
    #expect(BoardConversation(store: reopened).messages.isEmpty)
    let version = try reopened.canvasDatabase.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") }
    #expect(version == 1)
  }

  @Test func prunesPayloadAlongWithThirtyThreadIndex() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    var first: UUID?
    for index in 0..<31 {
      let question = String(repeating: "🌿", count: 40) + String(index)
      let record = PupuThreadRecord(id: UUID(), question: question, messages: [question], conversation: .init())
      _ = try store.savePupuThread(record)
      if first == nil { first = record.id }
    }
    let index = try store.pupuThreads()
    #expect(index.count == 30 && index.first?.title.count == 36)
    #expect(try store.pupuThread(try #require(first), messages: String.self) == nil)
  }

  @Test func wheelDuringInitialLayoutMovesOuterTranscript() async throws {
    try await exerciseWheel(waitForMarkdown: false)
  }

  @Test func wheelOverLongReplyMovesOuterTranscriptAndKeepsReadingPosition() async throws {
    try await exerciseWheel(waitForMarkdown: true)
  }

  private func exerciseWheel(waitForMarkdown: Bool) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir), owner = try session()
    owner.store = store
    owner.assistantWidth = 320
    let thread = owner.conversation(for: store)
    let passage = String(repeating: "一段供回读的文字。\n\n", count: 55)
    for index in 0..<6 {
      thread.messages.append(.init(user: true, text: "第\(index)轮"))
      thread.messages.append(.init(user: false, text: passage))
    }
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 80, y: 90, width: 320, height: 580),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: CollaboratorSidebar(session: owner, store: store, thread: thread))
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func readers(_ view: NSView) -> [WKWebView] {
      if let web = view as? WKWebView { return [web] }
      return view.subviews.flatMap { readers($0) }
    }
    let timeout = Date.now.addingTimeInterval(12)
    while Date.now < timeout {
      host.layoutSubtreeIfNeeded()
      let webs = readers(host)
      if webs.count == 6 && (!waitForMarkdown || webs.allSatisfy({ $0.bounds.height > 600 })) { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    let webs = readers(host)
    try #require(webs.count == 6)
    if waitForMarkdown {
      try #require(webs.allSatisfy { $0.bounds.height > 600 },
        "Expected laid-out Markdown. Heights: \(webs.map { $0.bounds.height }), loading progress: \(webs.map(\.estimatedProgress))")
    }
    let web = webs[3]
    let scroll = try #require(web.enclosingScrollView)
    let document = try #require(scroll.documentView)
    try #require(web.isDescendant(of: document) && document.bounds.height > scroll.documentVisibleRect.height)
    // Position the middle reply's center inside the viewport, away from either edge.
    func centerReply() -> CGPoint {
      let center = CGPoint(x: web.bounds.midX, y: web.bounds.midY)
      let target = web.convert(center, to: document)
      scroll.contentView.scroll(to: CGPoint(x: 0, y: target.y - scroll.documentVisibleRect.height / 2))
      scroll.reflectScrolledClipView(scroll.contentView)
      return center
    }
    let center = centerReply()
    try await Task.sleep(for: .milliseconds(200))
    // Earlier replies can grow by thousands of points during initial WebKit layout.
    // Re-aim at the same reply before the gesture, then keep the pointer still.
    let point = scroll.documentVisibleRect.contains(web.convert(center, to: document)) ? center : centerReply()
    let location = web.convert(point, to: nil)
    func dispatch(_ delta: Int32) throws {
      try #require(scroll.contentView.bounds.contains(scroll.contentView.convert(location, from: nil)))
      let screenPoint = window.convertPoint(toScreen: location)
      // An offscreen AppKit window uses the origin of its virtual screen.
      let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
      let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
        wheel1: delta, wheel2: 0, wheel3: 0))
      wheel.location = CGPoint(x: screenPoint.x, y: screenTop - screenPoint.y)
      wheel.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
      wheel.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
      wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
      let event = try #require(NSEvent(cgEvent: wheel))
      #expect(event.type == .scrollWheel)
      web.scrollWheel(with: event)
    }
    let before = scroll.documentVisibleRect.origin.y
    try dispatch(80)
    try await Task.sleep(for: .milliseconds(200))
    let up = scroll.documentVisibleRect.origin.y
    #expect(document.isFlipped ? up < before : up > before, "Outer scroll origin \(before) → \(up)")
    try dispatch(-40)
    try await Task.sleep(for: .milliseconds(200))
    let down = scroll.documentVisibleRect.origin.y
    #expect(document.isFlipped ? down > up : down < up, "Outer scroll origin \(up) → \(down)")
    thread.receive(.text(passage + passage), at: thread.messages.count - 1)
    try await Task.sleep(for: .milliseconds(350))
    #expect(abs(scroll.documentVisibleRect.origin.y - down) < 2)
  }
}
