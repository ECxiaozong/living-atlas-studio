import AppKit
import AtlasIPC
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct LectureCircleTests {
  private let helper = BoardOfficeTests()

  private func loop(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> [CGPoint] {
    (0...64).map { i in
      let t = Double(i) * Double.pi / 32
      return CGPoint(x: x + rx * cos(t), y: y + ry * sin(t))
    }
  }

  private func problem() throws -> Data {
    let view = Canvas { context, _ in
      func line(_ s: String, _ x: Double, _ y: Double) {
        context.draw(Text(verbatim: s).font(.system(size: 24, weight: .medium)).foregroundStyle(.black),
                     at: CGPoint(x: x, y: y), anchor: .leading)
      }
      line("已知 f(x) = 2x² − 3x + 1，g(x) = x² + 4，分别求下列各式的值。", 16, 35)
      line("(1)   f(−2)", 24, 110)
      line("(2)   g(3) − f(1)", 229, 110)
      line("(3)   f(3) + g(2)", 480, 110)
    }.frame(width: 690, height: 160).background(.white)
    let cg = try #require(ImageRenderer(content: view).cgImage)
    return try LectureBoardInput.encode(cg)
  }

  @Test func cropMatchesPinnedAndZoomedCoordinates() throws {
    let problem = try BoardImage.decode(problem())
    let frame = CGRect(x: 70, y: 510, width: 690, height: 160)
    var camera = MapCamera()
    camera.x = -80; camera.y = -900; camera.zoom = 2
    let a = try LectureCircle(loop(710,340,200,62), frame: frame, camera: camera, pin: nil, bottom: nil)
    let b = try LectureCircle(loop(182.5,155,50,15.5), frame: frame, camera: camera,
      pin: CGRect(x: 20, y: 100, width: 345, height: 80), bottom: nil)
    func pixels(_ png: Data) throws -> Data {
      let image = try #require(NSBitmapImageRep(data: png)?.cgImage)
      let rgb = try #require(CGContext(data: nil, width: image.width, height: image.height,
        bitsPerComponent: 8, bytesPerRow: 4 * image.width, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      rgb.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return Data(bytes: try #require(rgb.data), count: rgb.bytesPerRow * image.height)
    }
    func same(_ left: Data, _ right: Data) -> Bool {
      guard left.count == right.count else { return false }
      return zip(left, right).allSatisfy { abs(Int($0) - Int($1)) <= 3 }
    }
    let images = try a.render(problem, marks: []).map(pixels)
    #expect(images.count == 2 && a.box == b.box && !a.pinned && b.pinned)
    let pinned = try b.render(problem, marks: []).map(pixels)
    #expect(same(pinned[0],images[0]) && same(pinned[1],images[1]))
    let outside = CanvasSketchElement(kind: .text, points: [.init(x: 5, y: 2)], text: "OUTSIDE")
    let clipped = try a.render(problem, marks: [outside]).map(pixels)
    #expect(same(clipped[0], images[0]) && same(clipped[1], images[1]))
    let held = outside.translated(by: .init(width: 365, height: 600))
    let annotated = try a.render(problem, marks: [held]).map(pixels)
    #expect(same(annotated[0], images[0]) && !same(annotated[1], images[1]))
    #expect(throws: AtlasStoreError.self) {
      try LectureCircle([.zero, CGPoint(x: 10,y: 8)], frame: frame, camera: camera, pin: nil, bottom: nil)
    }
    #expect(throws: AtlasStoreError.self) {
      try LectureCircle(loop(710,900,150,62), frame: frame, camera: camera, pin: nil, bottom: 880)
    }
  }

  @Test func cancelAndChangeOfQuestionDisarmCircle() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let ai = LectureAI(session: f.session, store: f.store)
    let stop = BoardTourStop(title: "题一", speakerNote: "PRIVATE", targetKind: .card(id: "test"))
    let prepared = try LectureAction.circle.prepare(stop, in: f.store,
      profile: ProviderProfile(codexModel: "fixture"), attached: "images")
    #expect(!prepared.materials[0].text.contains("PRIVATE"))
    ai.move(to: stop)
    ai.toggleCircle()
    #expect(ai.circling)
    ai.toggleCircle()
    #expect(!ai.circling)
    ai.toggleCircle()
    ai.move(to: BoardTourStop(title: "题二", targetKind: .card(id: "different")))
    ai.finishCircle(at: stop) { Issue.record("stale target"); return [] }
    #expect(!ai.circling && ai.action == nil && ai.circleImages.isEmpty)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_LIVE_CIRCLE_DIR"] != nil))
  func liveCircleOnBlackboard() async throws {
    let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_LIVE_CIRCLE_DIR"]))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let f = try Wave1CLITests.Fixture()
    try f.create()
    let file = f.root.appendingPathComponent("sheet.png")
    try problem().write(to: file)
    try f.call(["blackboard","layout-problems","--json","-","--apply"],
      input: #"[{"image":"\#(file.path)", "title":"函数求值", "problemText":"见图", "speakerNote":"PRIVATE"}]"#)
    let service = AtlasAgentService(paths: f.paths, preferences: f.defaults)
    let session = Session(defaults: f.defaults, agentAccess: service) { _ in nil }
    try session.open(f.project)
    defer { service.attach(store: nil) }
    try session.saveProfile(ProviderProfile(codexModel: "gpt-6.3-astra"))
    session.area = .overview
    let window = helper.nativeWindow(Workspace().environmentObject(session).defaultAppStorage(session.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await helper.settle(window, 450)
    @discardableResult func ui(_ args: [String]) async throws -> [String:AgentValue] {
      try await Task.detached { try f.call(["ui"] + args) }.value
    }
    try await ui(["tour","--action","start"])
    try await helper.settle(window, 600)
    try await ui(["teleprompter","--action","open"])
    try await helper.settle(window, 450)
    let panel = try #require(NSApp.windows.compactMap { $0 as? PresenterTeleprompterPanel }.first { $0.isVisible })
    defer { panel.close() }
    let ai = try #require(panel.assistant)
    let host = try #require(window.contentView)
    let surface = try #require(helper.native(MapSurface.self, in: host))
    window.makeFirstResponder(surface)
    try helper.key(window, "5", code: 23, mods: [.option,.command])
    try await helper.settle(window, 140)
    try #require(ai.circling)
    try helper.key(window, "\u{1b}", code: 53)
    try await helper.settle(window, 160)
    try #require(!ai.circling && session.boardTourActive)
    for name in ["middle","pinned"] {
      if name == "middle" {
        try helper.click(panel, x: 39, y: panel.contentView!.bounds.height - 24)
      } else {
        try await ui(["blackboard","--pin","true"])
        try await ui(["camera","--x","56","--y","-610","--zoom","1"])
        try await helper.settle(window, 500)
        try helper.key(window, "5", code: 23, mods: [.option,.command])
      }
      try await helper.settle(window, 350)
      try helper.capture(panel, "armed", environment: "ATLAS_LIVE_CIRCLE_DIR")
      try #require(ai.circling)
      let target = try #require(helper.native(LectureCircleView.self, in: host))
      let k = min(660, target.bounds.width * 0.48) / 690
      let points = name == "middle" ? loop(56+330,72+110,114,34) : loop(22+585*k,98+110*k,111*k,36*k)
      let time = Date()
      for (i,point) in points.enumerated() {
        let type: NSEvent.EventType = i == 0 ? .leftMouseDown : i == points.count-1 ? .leftMouseUp : .leftMouseDragged
        let event = try #require(NSEvent.mouseEvent(with: type, location: target.convert(point, to: nil),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: i, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        if type == .leftMouseUp { try helper.capture(window, name+"-board", environment: "ATLAS_LIVE_CIRCLE_DIR") }
        switch type {
        case .leftMouseDown:
          try #require(host.hitTest(host.convert(event.locationInWindow, from: nil)) === target)
          target.mouseDown(with: event)
        case .leftMouseUp: target.mouseUp(with: event)
        default: target.mouseDragged(with: event)
        }
      }
      try await helper.settle(panel, 120)
      try #require(ai.action == .circle && ai.circleImages.count == 2, "\(ai.failure ?? "no request")")
      for (i,data) in ai.circleImages.enumerated() {
        try data.write(to: root.appendingPathComponent("\(name)-\(i).png"))
      }
      for _ in 0..<1200 {
        if !ai.busy { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      print("LIVE CIRCLE", name, Date().timeIntervalSince(time), ai.output, ai.failure ?? "")
      try #require(!ai.busy && !ai.output.isEmpty && ai.failure == nil)
      try ai.output.write(to: root.appendingPathComponent(name+".md"), atomically: true, encoding: .utf8)
      try await helper.settle(panel, 650)
      try helper.capture(panel, name+"-answer", environment: "ATLAS_LIVE_CIRCLE_DIR")
      let state = try await ui(["state"])
      #expect(state["tour"]?.fields?["scratch_count"] == .number(0))
      #expect(state["can_undo_scratchpad"] == .bool(false))
    }
  }
}
