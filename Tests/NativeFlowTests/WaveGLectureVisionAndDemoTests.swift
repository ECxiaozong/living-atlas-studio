import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveGLectureVisionAndDemoTests {
  private let harness = BoardOfficeTests()
  private typealias Object = [String: Any]

  private func wait(_ ready: () -> Bool) async throws {
    for _ in 0..<200 {
      if ready() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(ready())
  }

  @Test func visionProfiles() throws {
    #expect(try ProviderProfile(codexModel: "fixture").supportsVision)
    #expect(try !ProviderProfile(subscriptionAccount: "fixture", model: "gpt-5").supportsVision)
    for model in ["gpt-4o", "gpt-4.1", "gpt-4.5", "openai/gpt-5-mini", "o1", "o3-mini", "o4",
                  "gemini-2.5-flash", "claude-3", "claude-4", "claude-sonnet-4", "claude-opus-4",
                  "claude-haiku-4", "Qwen/Qwen2.5-VL", "qwen-vl", "qwen2-vl", "qwen2.5vl", "qwen3-vl",
                  "qvq", "glm-4v", "glm-4.1v", "pixtral", "llava", "minicpm-v", "internvl",
                  "llama-3.2-11b-vision", "llama-3.2-90b-vision", "custom-vl"] {
      #expect(try ProviderProfile(address: "https://example.org", model: model).supportsVision)
    }
    for model in ["deepseek-chat", "deepseek-reasoner", "replay", "unknown", "foo123"] {
      #expect(try !ProviderProfile(address: "https://example.org", model: model).supportsVision)
    }
  }

  private var ink: LectureBoardInput {
    .init(marks: [.init(kind: .freehand, points: [.init(x: 8, y: 20), .init(x: 20, y: 5), .init(x: 20, y: 60)])],
      selected: true)
  }

  private func verify(_ data: Data, question: String, images: [Data], rendered: Bool = false) throws {
    let chat = try #require(try JSONSerialization.jsonObject(with: data) as? Object)
    #expect(chat["model"] as? String == "gpt-4o")
    #expect(chat["stream"] as? Bool == true)
    let messages = try #require(chat["messages"] as? [Object])
    #expect(messages.first?["role"] as? String == "system")
    #expect(messages.last?["role"] as? String == "user")
    let parts = try #require(messages.last?["content"] as? [Object])
    try #require(parts.count == images.count + 1)
    #expect(parts.first?["type"] as? String == "text")
    #expect(parts.first?["text"] as? String == question)
    for (part, image) in zip(parts.dropFirst(), images) {
      #expect(part["type"] as? String == "image_url")
      let url = try #require((part["image_url"] as? [String: String])?["url"])
      let prefix = "data:image/png;base64,"
      try #require(url.hasPrefix(prefix))
      let bytes = try #require(Data(base64Encoded: String(url.dropFirst(prefix.count))))
      #expect(bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
      let received = try #require(NSBitmapImageRep(data: bytes)?.cgImage)
      guard rendered else {
        #expect(bytes == image)
        continue
      }
      let expected = try #require(NSBitmapImageRep(data: image)?.cgImage)
      #expect(received.width == expected.width && received.height == expected.height)
      // Compare ink coverage on a common grid, allowing for antialiasing across renders.
      let actualInk = try inkMask(received)
      let expectedInk = try inkMask(expected)
      #expect(!expectedInk.isEmpty)
      #expect(actualInk.intersection(expectedInk).count * 10 >= actualInk.union(expectedInk).count * 9)
    }
  }

  private func inkMask(_ image: CGImage) throws -> Set<Int> {
    let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
      bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
    let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return Set((0..<4096).filter { pixels[$0] < 160 })
  }

  @Test func preservesChatAndRejectsInvalidAttachments() async throws {
    let chat: Object = ["model": "gpt-4o", "stream": true, "temperature": 0.2, "max_tokens": 500,
      "messages": [["role": "system", "content": "policy"], ["role": "user", "content": "context"],
                   ["role": "user", "content": "task"]]]
    let png = try ink.png()
    let data = try ProviderProfile.multimodalChatBody(from: JSONSerialization.data(withJSONObject: chat), png: [png])
    try verify(data, question: "task", images: [png])
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? Object)
    #expect(body["temperature"] as? Double == 0.2)
    #expect(body["max_tokens"] as? Int == 500)
    let messages = try #require(body["messages"] as? [Object])
    #expect(messages.first?["content"] as? String == "policy")
    #expect(messages.dropFirst().first?["content"] as? String == "context")
    let profile = try ProviderProfile(address: "http://127.0.0.1:1", model: "gpt-4o")
    let text = try ProviderProfile(address: "http://127.0.0.1:1", model: "replay")
    let request = try profile.prepare(question: "task", materials: [])
    let other = try text.prepare(question: "task", materials: [])
    for (provider, prepared, images) in [(profile, request, [png, png, png]), (profile, request, [Data()]),
      (profile, request, [png + Data(count: 6_000_000)]), (text, other, [png]), (profile, other, [png])] {
      do {
        try await provider.streamPresentation(prepared, png: images, key: nil) { _ in }
        Issue.record("Unexpected presentation request")
      } catch ServiceError.preparedProfile {}
    }
  }

  @Test func circleAndCalculationStreamPNG() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let server = try CanvasStreamReplay()
    defer { server.close() }
    try await wait { (server.listener.port?.rawValue ?? 0) > 0 }
    let port = try #require(server.listener.port).rawValue
    try f.session.saveProfile(ProviderProfile(address: "http://127.0.0.1:\(port)", model: "gpt-4o"))
    let ai = LectureAI(session: f.session, store: f.store)
    defer { ai.close() }
    ai.move(to: .init(title: "Question", speakerNote: "PRIVATE_NOTE", targetKind: .card(id: "test")))
    let selection = ink
    ai.readBoard = { _ in selection }
    let png = try selection.png()
    let detail = try selection.png(preserveInk: true)
    for (index, action) in [LectureAction.circle, .calculate].enumerated() {
      let images = index == 0 ? [png, detail] : [png]
      ai.choose(action, images: action == .circle ? images : nil)
      try await wait { server.requests.count > index || !ai.busy }
      try #require(ai.failure == nil)
      try #require(server.requests.count == index + 1)
      try verify(server.requests[index], question: action.prompt, images: images, rendered: action == .calculate)
      #expect(!String(decoding: server.requests[index], as: UTF8.self).contains("PRIVATE_NOTE"))
      try server.emit("first", to: index)
      try await wait { ai.output == "first" }
      #expect(ai.busy)
      try server.emit(" second", to: index, finish: true)
      try await wait { !ai.busy }
      #expect(ai.output == "first second" && ai.failure == nil)
    }

    let image = try BoardImage.decode(png)
    let card = try f.store.addBoardImage(image, at: .zero)
    ai.move(to: .init(title: "Diagram", speakerNote: "PRIVATE_NOTE", targetKind: .card(id: card.id)))
    ai.choose(.diagram)
    try await wait { server.requests.count == 3 || !ai.busy }
    try #require(ai.failure == nil && server.requests.count == 3)
    try verify(server.requests[2], question: LectureAction.diagram.prompt, images: [LectureBoardInput.problemPNG(image)], rendered: true)
    #expect(!String(decoding: server.requests[2], as: UTF8.self).contains("PRIVATE_NOTE"))
    try server.emit(#"{"caption":"Line","items":[{"kind":"line","points":[[0,0],[1,1]]}]}"#, to: 2, finish: true)
    try await wait { !ai.busy }
    #expect(ai.failure == nil && ai.diagram?.caption == "Line")
  }

  @Test func worksheetAndHandout() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let route = try StarterWorksheet.load(into: f.store)
    #expect(try f.store.boardTourRoute() == route)
    let entries = try f.store.atlasMap().entries.sorted { $0.y < $1.y }
    try #require(entries.count == 3 && route.stops.count == 3)
    for (i, stop) in route.stops.enumerated() {
      let pages = LectureMath.Pages(stop.speakerNote)
      #expect(pages.lesson.ids.count == 3)
      #expect(pages.solution?.text.contains(#"\begin{aligned}"#) == true)
      #expect(stop.fixedZoom == 1 && stop.curtain && stop.curtainSummary?.isEmpty == false)
      #expect(stop.targetKind == .card(id: entries[i].id))
      #expect(entries[i].board?.presentation == .blackboardText)
      if i > 0 { #expect(entries[i].y - CanvasFootprint.displayed(entries[i-1]).maxY == 1600) }
    }
    let options = HandoutExportOptions(mode: .completeHandout, order: .route)
    let preview = try f.store.previewHandout(options: options)
    #expect(preview.problems.map(\.problemID) == route.stops.map(\.id))
    let url = f.root.appendingPathComponent("worksheet.pdf")
    let result = try f.store.exportHandout(to: url, options: options)
    let pdf = try #require(PDFDocument(url: url))
    #expect(pdf.pageCount == preview.pageCount && result.pageCount == 3)
    let geometry = try #require(pdf.page(at: 1)?.string)
    #expect(!geometry.contains(#"\triangle"#) && geometry.contains("90"))
    #expect(throws: AtlasStoreError.self) { try StarterWorksheet.load(into: f.store) }
  }

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var seen = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let found = find(child as AnyObject) { return found }
      }
      return nil
    }
    return find(window)
  }

  @Test func welcomeStartsTourWithPenAndPrivateAnswers() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .defaultAppStorage(f.defaults).environment(\.accessibilityEnabled, true))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    board.startOneClickClass()
    try await harness.settle(window)
    let button = try #require(element("blackboard.welcome.sample", in: window))
    try #require(button.accessibilityPerformPress?() == true)
    try await harness.settle(window, 600)
    #expect(board.boardTour?.index == 0 && board.activePenPreset == 1)
    #expect(board.pinnedItems.count == 3 && board.camera.zoom == 1)
    board.setQuestionPin(true)
    let snapshot = board.studentStageSnapshot
    #expect(snapshot.covered && snapshot.curtainSummary == nil && snapshot.questions.count == 1)
    board.revealAnswer(.teleprompter)
    #expect(board.studentStageSnapshot.curtainSummary == AtlasL10n.Classroom.quadraticAnswer)
  }

  @Test func privateDrawerAndReveal() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApplication.shared.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let journal = StudentJournal(defaults: f.defaults, workspace: "lesson", canvas: "sample")
    let stop = BoardTourStop(title: "Question", targetKind: .card(id: "one"), curtain: true)
    var playback = BoardTourPlayback(route: .init(stops: [stop]))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: { playback.reveal() },
      spotlight: {}, tool: { _ in }, clear: {}, save: {}, journal: journal)
    let panel = PresenterTeleprompterPanel(defaults: f.defaults)
    defer { panel.close() }
    panel.display(playback, remote: remote)
    panel.orderFront(nil)
    try await harness.settle(panel)
    #expect(!panel.canBecomeKey && element("presenter.observation", in: panel) == nil)
    panel.controls.tools = true
    try await harness.settle(panel)
    let button = try #require(element("presenter.observation", in: panel))
    #expect(!panel.canBecomeKey)
    try #require(button.accessibilityPerformPress?() == true)
    try await harness.settle(panel, 120)
    let host = try #require(panel.contentView)
    let field = try #require(harness.native(ObservationField.Field.self, in: host))
    #expect(panel.canBecomeKey)
    let editor = try #require(field.currentEditor())
    editor.insertText("Private note")
    try harness.key(panel, "\r", code: 36)
    try await harness.settle(panel, 120)
    #expect(!panel.canBecomeKey && journal.entries(stop).first?.text == "Private note")
    let editAgain = try #require(element("presenter.observation", in: panel))
    try #require(editAgain.accessibilityPerformPress?() == true)
    try await harness.settle(panel, 120)
    #expect(panel.canBecomeKey)
    panel.makeFirstResponder(nil)
    try await harness.settle(panel, 120)
    #expect(!panel.canBecomeKey && journal.entries(stop).count == 1)
    let reveal = try #require(element("presenter.revealAnswer", in: panel))
    try #require(reveal.accessibilityPerformPress?() == true)
    try await harness.settle(panel, 120)
    #expect(!playback.covered && !panel.canBecomeKey)
  }
}
