import AppKit
import AtlasIPC
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct LectureDiagramTests {
  @Test func constrainedGeometry() throws {
    let json = #"{"caption":"函数图","items":[{"kind":"polynomial","points":[[-2,0],[2,0]],"coefficients":[-1,0,1]},{"kind":"dot","points":[[0,-1]]},{"kind":"label","text":"A","points":[[0,-1.5]]}]}"#
    let diagram = try LectureDiagram(json)
    let curve = diagram.marks[0]
    #expect(curve.points.count == 101)
    #expect(abs(curve.points[50].x - Double(diagram.marks[1].geometryBounds.midX)) < 1e-7)
    #expect(abs(curve.points[50].y - Double(diagram.marks[1].geometryBounds.midY)) < 1e-7)
    #expect(curve.points[25].y == curve.points[75].y)
    #expect(diagram.positioned(at: .zero).allSatisfy { $0.isValid })
    for bad in ["{}", json.replacingOccurrences(of: "polynomial", with: "script"),
                json.replacingOccurrences(of: "[-2,0]", with: "[4,0]"),
                json.replacingOccurrences(of: "[0,-1]", with: "[0,1e30]")] {
      #expect(throws: AtlasStoreError.self) { try LectureDiagram(bad) }
    }
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let entry = try f.store.quickCaptureCard(title: "函数", body: "y=x²-1", at: .zero)
    let stop = BoardTourStop(title:"题目",speakerNote:"PRIVATE",targetKind:.card(id:entry.id))
    let profile = try ProviderProfile(codexModel: "gpt-6.3-astra")
    let request = try LectureAction.diagram.prepare(stop, in:f.store, profile:profile)
    #expect(request.materials[0].text.contains("x²") && !request.materials[0].text.contains("PRIVATE"))
    #expect(request.sentOutputTokens == nil)
    #expect(!LectureAction.quick.contains { $0.prompt.contains("220") })
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_LIVE_DIAGRAM"] != nil))
  func drawOnBoard() async throws {
    let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_LIVE_DIAGRAM"]))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let f = try Wave1CLITests.Fixture()
    try f.create()
    let file = f.root.appendingPathComponent("graph.png")
    let view = Text("已知 y = x² − 2x − 3，求图像的顶点及其与 x 轴的交点。")
      .font(.system(size: 24)).foregroundStyle(.black).padding(18).background(.white)
    let cg = try #require(ImageRenderer(content: view).cgImage)
    try LectureBoardInput.encode(cg).write(to: file)
    try f.call(["blackboard","layout-problems","--json","-","--apply"],
      input: #"[{"image":"\#(file.path)", "title":"二次函数与零点", "problemText":"见题图", "speakerNote":"先配方，再找图像与横轴的交点。"}]"#)
    let service = AtlasAgentService(paths: f.paths, preferences: f.defaults)
    let session = Session(defaults: f.defaults, agentAccess: service) { _ in nil }
    try session.open(f.project)
    defer { service.attach(store: nil) }
    try session.saveProfile(ProviderProfile(codexModel: "gpt-6.3-astra"))
    session.area = .overview
    let helper = BoardOfficeTests()
    let window = helper.nativeWindow(Workspace().environmentObject(session).defaultAppStorage(session.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await helper.settle(window, 450)
    @discardableResult func ui(_ args: [String]) async throws -> [String:AgentValue] {
      try await Task.detached { try f.call(["ui"] + args) }.value
    }
    try await ui(["tour","--action","start"])
    try await helper.settle(window, 600)
    try await ui(["teleprompter","--action","open"])
    try await helper.settle(window, 480)
    let panel = try #require(NSApp.windows.compactMap { $0 as? PresenterTeleprompterPanel }.first { $0.isVisible })
    defer { panel.close() }
    let ai = try #require(panel.assistant)
    try helper.capture(panel, "reading", environment:"ATLAS_LIVE_DIAGRAM")
    let began = Date()
    try helper.click(panel, x:112, y:466)
    try await helper.settle(panel, 180)
    try #require(ai.action == .diagram)
    for _ in 0..<1500 {
      if !ai.busy { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    print("DIAGRAM",Date().timeIntervalSince(began),ai.failure ?? ai.output)
    let diagram = try #require(ai.diagram)
    try JSONEncoder().encode(diagram.marks).write(to:root.appendingPathComponent("marks.json"))
    try await helper.settle(panel, 400)
    try helper.capture(panel, "preview", environment:"ATLAS_LIVE_DIAGRAM")
    let scratch = LectureScratchpad(store:try #require(session.store))
    #expect(try scratch.load().isEmpty)
    ai.placeDiagram()
    try await helper.settle(window, 500)
    try #require(ai.placed)
    let added = try scratch.load()
    #expect(added.count == diagram.marks.count && !added.isEmpty)
    try helper.capture(window, "board", environment:"ATLAS_LIVE_DIAGRAM")
    try await ui(["tour","--action","undo-scratchpad"])
    try await helper.settle(window, 200)
    #expect(try scratch.load().isEmpty)
    try await ui(["tour","--action","redo-scratchpad"])
    try await helper.settle(window, 200)
    #expect(try scratch.load() == added)
  }
}
