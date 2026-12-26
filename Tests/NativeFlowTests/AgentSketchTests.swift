import AppKit
import AtlasIPC
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct AgentSketchTests {
  @Test func highFrequencyInputPreservesCornersAndRestoresAppKit() throws {
    let previous = NSEvent.isMouseCoalescingEnabled
    defer { NSEvent.isMouseCoalescingEnabled = previous }
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200),
                          styleMask: .borderless, backing: .buffered, defer: true)
    let input = CanvasSketchInputCapture.SketchInputView(frame: window.frame)
    window.contentView = input
    defer { window.contentView = nil }
    func packet(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1))
    }
    let controller = CanvasSketchController()
    var marks = [CanvasSketchElement]()
    let editor = CanvasSketchEditor(controller: controller, selection: controller.selection, tool: .pen, style: .init(),
      sketches: [], cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 }, eraseSweep: { _, _ in [] },
      append: { marks.append($0) }, replace: { _, _ in }, commitErased: { _ in }, passScroll: { _ in }, passMagnify: { _ in })
    var packets = 0
    input.onDown = { editor.down($0, $1, pressure: $2, effectiveTool: $3, modifiers: $4) }
    input.onDrag = { packets += 1; editor.drag($0, $1.contains(.shift), pressure: $2, restore: $1.contains(.option)) }
    input.onUp = editor.up
    NSEvent.isMouseCoalescingEnabled = true
    input.mouseDown(with: try packet(.leftMouseDown, 1, 1))
    #expect(!NSEvent.isMouseCoalescingEnabled)
    for i in 1...120 { input.mouseDragged(with: try packet(.leftMouseDragged, 1 + Double(i) / 4, 1)) }
    input.mouseDragged(with: try packet(.leftMouseDragged, 31, 6))
    input.mouseUp(with: try packet(.leftMouseUp, 31, 12))
    #expect(packets == 122 && NSEvent.isMouseCoalescingEnabled)
    let mark = try #require(marks.first)
    #expect(mark.points.contains { abs($0.x - 31) < 0.01 && abs($0.y - 199) < 0.01 })
    #expect(mark.points.count < packets)
    input.mouseDown(with: try packet(.leftMouseDown, 20, 30))
    input.mouseUp(with: try packet(.leftMouseUp, 20, 30))
    #expect(marks.last?.points.count == 1 && marks.last?.isValid == true)
    input.mouseDown(with: try packet(.leftMouseDown, 1, 1))
    input.suspended = true
    #expect(NSEvent.isMouseCoalescingEnabled)
  }

  @Test func doubleClickBindsAndClearsLabelAndExportsDash() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let controller = CanvasSketchController()
    for kind in [CanvasSketchElement.Kind.rectangle, .ellipse, .diamond, .line, .arrow] {
      let mark = CanvasSketchElement(kind: kind, points: [.init(x: 0, y: 0), .init(x: 200, y: 100)], strokeStyle: .dashed)
      var result = mark
      let editor = CanvasSketchEditor(controller: controller, selection: controller.selection, tool: .select, style: .init(),
        sketches: [mark], cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 }, eraseSweep: { _, _ in [] },
        append: { _ in Issue.record("Unexpected new element") }, replace: { _, replacement in result = replacement },
        commitErased: { _ in Issue.record("Label removal erased its shape") }, passScroll: { _ in }, passMagnify: { _ in })
      editor.down(mark.labelCenter, 2)
      #expect(controller.draft?.id == mark.id)
      controller.draft?.text = "a < b & c"
      editor.finishText(true)
      #expect(result.text == "a < b & c" && result.points == mark.points)
      try f.store.appendCanvasSketch(result)
      editor.down(mark.labelCenter, 2)
      controller.draft?.text = ""
      editor.finishText(true)
      #expect(result.text == "" && result.isValid)
    }
    let html = try await BoardShareExporter(f.store).htmlDocument(selected: [])
    #expect(html.contains("stroke-dasharray=") && html.contains("text-anchor=\"middle\""))
    #expect(html.contains("a &lt; b &amp; c") && html.contains("fill:var(--paper)"))
  }

  @Test func nativeSnapshotPaintsBoundLabelsAndInk() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let payload = """
      {"elements":[
        {"id":"a","kind":"diamond","x":34,"y":28,"width":156,"height":110,"ink":"blue","text":"Fresh?"},
        {"id":"b","kind":"rectangle","near":{"target":"a","placement":"right","gap":120},"ink":"moss","fillStyle":"solid","text":"Read copy"},
        {"kind":"arrow","from":"a","to":"b","text":"Yes","strokeStyle":"dashed"},
        {"kind":"line","points":[{"x":110,"y":140},{"x":110,"y":180},{"x":245,"y":180}],"text":"No","strokeStyle":"dotted"},
        {"kind":"freehand","ink":"terracotta","strokeWidth":4,"points":[{"x":304,"y":154},{"x":336,"y":151},{"x":334,"y":189},{"x":327,"y":182}]},
        {"kind":"freehand","ink":"terracotta","strokeWidth":5,"points":[{"x":357,"y":159}]},
        {"kind":"freehand","ink":"blue","strokeWidth":5,"points":[{"x":380,"y":156,"p":0.2},{"x":398,"y":170,"p":0.9},{"x":427,"y":182,"p":0.6},{"x":473,"y":159,"p":0.1}]}
      ]}
      """
    _ = try f.call(["board","sketch","draw","--json","-","--apply"], input: payload)
    let frame = CGRect(x: 0, y: 0, width: 522, height: 220)
    let png = try await BoardShareExporter(f.store).single(selected: [], viewport: frame, zoom: 1)
    let bitmap = try #require(NSBitmapImageRep(data: png))
    var marks = try f.store.canvasSketches()
    let labels = marks.filter(\.hasLabel).map(\.labelBounds)
    for i in marks.indices { marks[i].text = nil }
    try f.store.saveCanvasSketches(marks, title: "Unlabeled")
    let plain = try await BoardShareExporter(f.store).single(selected: [], viewport: frame, zoom: 1)
    let background = try #require(NSBitmapImageRep(data: plain))
    #expect(labels.count == 4)
    for box in labels {
      let changed = (Int(box.minY * 2)..<Int(box.maxY * 2)).contains { y in
        (Int(box.minX * 2)..<Int(box.maxX * 2)).contains { x in bitmap.colorAt(x: x, y: y) != background.colorAt(x: x, y: y) }
      }
      #expect(changed)
    }
    if let output = ProcessInfo.processInfo.environment["ATLAS_SKETCH_SAMPLE"] {
      try png.write(to: URL(fileURLWithPath: output))
    }
  }

  @Test func drawNearCardAndRegionThenRollback() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let created = try f.call(["board", "create", "--title", "Demo", "--template", "lecture-course", "--new-canvas", "--apply"])
    let board = try #require(created.fields?["board_id"]?.text)
    let canvas = try #require(created.fields?["canvas_id"]?.text)
    let store = f.store.canvas(canvas)
    let args = ["board", "sketch", "draw", "--board", board, "--json", "-"]
    let payload = """
      {"elements":[
        {"id":"gate","kind":"diamond","text":"Ready?","near":{"target":"hook","placement":"right","gap":48,"width":180,"height":84},"ink":"amber"},
        {"id":"finish","kind":"rectangle","near":{"target":"gate","placement":"below"},"ink":"moss"},
        {"id":"yes","kind":"arrow","from":"gate","to":"finish","strokeStyle":"dotted","text":"Yes"},
        {"id":"in","kind":"line","from":{"target":"atlas:key=core_question","edge":"right"},"to":{"target":"gate","edge":"left"}}
      ]}
      """
    let preview = try f.call(args, input: payload)
    #expect(preview.fields?["status"]?.text == "preview" && preview.fields?["count"]?.integer == 4)
    #expect(try store.canvasSketches().isEmpty)
    let saved = try f.call(args + ["--apply"], input: payload)
    let batch = try #require(saved.fields?["batch_id"]?.text)
    let elements = try store.canvasSketches()
    try #require(elements.count == 4)
    #expect(elements[0].ink == .brass && elements[1].ink == .green)
    #expect(abs(elements[2].points[0].y - Double(elements[0].geometryBounds.maxY)) < 1e-8)
    #expect(abs(elements[2].points[1].y - Double(elements[1].geometryBounds.minY)) < 1e-8)
    let entries = try store.atlasMap().entries
    let card = try #require(entries.first { $0.board?.sourceKey == "id/core_question" })
    #expect(abs(elements[3].points[0].x - Double(CanvasFootprint.displayed(card).maxX)) < 1e-8)
    #expect(entries.allSatisfy { !elements[0].geometryBounds.intersects(CanvasFootprint.displayed($0)) })
    #expect(try f.store.canvasSketches().isEmpty)
    let again = try f.call(args + ["--apply"], input: payload)
    #expect(again.fields?["status"]?.text == "unchanged")
    let edit = payload.replacingOccurrences(of: "Ready?", with: "Done?")
    let update = try f.call(args + ["--apply"], input: edit)
    #expect(try store.canvasSketches().first?.revision == 2)
    #expect(try store.canvasSketches().count == 4)
    _ = try f.call(["batch","rollback","--id", try #require(update.fields?["batch_id"]?.text)])
    #expect(try store.canvasSketches() == elements)
    _ = try f.call(["batch","rollback","--id", batch])
    #expect(try store.canvasSketches().isEmpty)
  }

  private var document: String {
    """
    {"type":"excalidraw","version":2,"elements":[
      {"type":"text","id":"label","containerId":"branch","text":"If < 5","fontSize":19},
      {"type":"diamond","id":"branch","x":10,"y":20,"width":120,"height":60,"strokeColor":"#1971c2",
       "backgroundColor":"#b2f2bb","fillStyle":"hachure","strokeStyle":"dashed"},
      {"type":"ellipse","id":"end","x":240,"y":20,"width":90,"height":60,"backgroundColor":"#ffc9c9","fillStyle":"solid"},
      {"type":"arrow","id":"arrow","x":130,"y":50,"points":[[0,0],[30,-12],[110,0]]},
      {"type":"text","id":"note","containerId":"arrow","text":"Go"},
      {"type":"freedraw","id":"pen","strokeColor":"#9214cd","opacity":36,"x":12,"y":80,"points":[[0,1],[3,4]],"pressures":[0.2,0.7]},
      {"type":"text","id":"free","x":4,"y":90,"text":"Unbound"},
      {"type":"line","id":"line","x":30,"y":20,"points":[[0,0],[50,100]],"strokeStyle":"dotted"},
      {"type":"rectangle","id":"box","x":30,"y":40,"width":120,"height":90},
      {"type":"rectangle","id":"removed","isDeleted":true},
      {"type":"image","id":"unsupported"}]}
    """
  }

  @Test func importExcalidrawFileAndList() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let url = f.root.appendingPathComponent("class.excalidraw")
    try document.write(to: url, atomically: true, encoding: .utf8)
    let args = ["board","sketch","import-excalidraw","--file",url.path,"--offset-x","-12","--offset-y","15"]
    let preview = try f.call(args)
    #expect(preview.fields?["skipped"]?.integer == 1 && preview.fields?["count"]?.integer == 7)
    #expect(try f.store.canvasSketches().isEmpty)
    let result = try f.call(args + ["--apply"])
    let listed = try f.call(["board","sketch","list"])
    let shapes = try #require(try listed.fields?["elements"]?.decoded([CanvasSketchElement].self))
    try #require(shapes.count == 7)
    #expect(try f.store.canvasSketches() == shapes)
    #expect(shapes[0].kind == .diamond && shapes[0].text == "If < 5" && shapes[0].fontSize == 19)
    #expect(shapes[0].points.first?.cgPoint == CGPoint(x: -2, y: 35))
    #expect(shapes[0].ink == .ocean && shapes[0].fillInk == .green && shapes[0].strokeStyle == .dashed)
    #expect(shapes[1].effectiveFill == .solid && shapes[1].fillInk == .red)
    #expect(shapes[2].text == "Go" && shapes[2].points[1].cgPoint == CGPoint(x: 148, y: 53))
    #expect(shapes[3].lectureInk == "#9214CD" && shapes[3].inkOpacity == 0.36)
    #expect(shapes[3].kind == .freehand && shapes[3].points.map(\.p) == [0.2, 0.7])
    #expect(shapes[4].kind == .text && shapes[5].strokeStyle == .dotted && shapes[6].kind == .rectangle)
    _ = try f.call(["batch","rollback","--id",try #require(result.fields?["batch_id"]?.text)])
    #expect(try f.store.canvasSketches().isEmpty)
  }

  @Test func sketchMCPToolsUseSameStore() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let names = ["import_excalidraw_sketch", "draw_board_sketch", "list_board_sketches", "clear_board_sketches"]
    let params = [
      "{\"apply\":true,\"document\":" + document.replacingOccurrences(of: "\n", with: "") + "}",
      #"{"apply":true,"elements":[{"id":"next","kind":"arrow","from":"branch","to":"end"}]}"#,
      "{}", #"{"apply":true}"#
    ]
    var requests = [#"{"jsonrpc":"2.0","id":0,"method":"tools/list"}"#]
    for (i,name) in names.enumerated() {
      requests.append(#"{"jsonrpc":"2.0","id":\#(i+1),"method":"tools/call","params":{"name":"\#(name)","arguments":\#(params[i])}}"#)
    }
    let output = try BoardOfficeTests.cliOutput(f.cli, paths: f.paths, ["mcp"], input: requests.joined(separator: "\n") + "\n")
    let results = try output.split(separator: 10).map { try JSONDecoder().decode(AgentValue.self, from: $0).fields?["result"] }
    try #require(results.count == 5)
    let tools = try #require(try results[0]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    for name in names {
      #expect(tools.contains { $0["name"]?.text == name && $0["inputSchema"]?.fields?["properties"] != nil })
    }
    for (i, count) in [7,8,8,0].enumerated() {
      let content = try #require(try results[i+1]?.fields?["content"]?.decoded([[String: String]].self))
      let text = try #require(content.first?["text"])
      let reply = try JSONDecoder().decode(AgentReply.self, from: Data(text.utf8))
      #expect(reply.result?.fields?["count"]?.integer == count)
    }
    #expect(try f.store.canvasSketches().isEmpty)
  }

  @Test func sketchLayersUndoAndInvalidInputAreAtomic() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let draw = ["board", "sketch", "draw", "--apply", "--json", "-"]
    let payload = #"{"elements":[{"kind":"text","id":"t","text":"Test","x":3,"y":4},{"kind":"freehand","id":"dot","points":[{"x":1,"y":5}]}]}"#
    _ = try f.call(draw, input: payload)
    let original = try f.store.canvasSketches()
    #expect(try f.store.replayMapEdit(redo: false))
    #expect(try f.store.canvasSketches().isEmpty)
    #expect(try f.store.replayMapEdit(redo: true))
    let bad = #"{"elements":[{"kind":"line","from":"missing","to":"t"}]}"#
    _ = try f.call(draw + ["--clear"], input: bad, error: "SKETCH_TARGET_UNRESOLVED")
    #expect(try f.store.canvasSketches() == original)
    let scratch = ["--layer","scratchpad"]
    _ = try f.call(draw + scratch, input: payload
      .replacingOccurrences(of: #""t""#, with: #""copy""#).replacingOccurrences(of: "dot", with: "dot2"))
    #expect(try LectureScratchpad(store: f.store).load().count == 2)
    _ = try f.call(["board","sketch","clear","--apply"] + scratch)
    #expect(try LectureScratchpad(store: f.store).load().isEmpty)
    #expect(try f.store.canvasSketches() == original)
    _ = try f.call(["board","sketch","remove","--ids","dot","--apply"])
    #expect(try f.store.canvasSketches().map(\.id) == ["t"])
    try f.authorize(apply: false)
    _ = try f.call(["board","sketch","clear","--apply"], error: "CAPABILITY_DENIED")
    try f.authorize(objects: [])
    _ = try f.call(["board","sketch","list"], error: "CAPABILITY_DENIED")
  }
}
