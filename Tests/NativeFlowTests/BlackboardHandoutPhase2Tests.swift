import AppKit
import AtlasIPC
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct BlackboardHandoutPhase2Tests {
  typealias Fixture = Wave1CLITests.Fixture

  private func image(_ f: Fixture, _ name: String = "question", red: Bool = false) throws -> URL {
    let url = f.root.appendingPathComponent(name + ".png")
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 360, pixelsHigh: 120,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0))
    let pixels = try #require(bitmap.bitmapData)
    for i in stride(from: 0, to: bitmap.bytesPerRow * 120, by: 4) {
      pixels[i] = red ? 255 : 0
      pixels[i + 1] = 0
      pixels[i + 2] = red ? 0 : 255
      pixels[i + 3] = 255
    }
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    return url
  }

  private func ink(_ x: Double, _ y: Double, length: Double = 36) -> CanvasSketchElement {
    .init(kind: .freehand, points: [.init(x: x, y: y), .init(x: x + length, y: y + 12)], roughness: 0)
  }

  private func hasRed(_ pdf: PDFDocument) throws -> Bool {
    for i in 0..<pdf.pageCount {
      let page = try #require(pdf.page(at: i))
      let data = try #require(page.thumbnail(of: .init(width: 108, height: 153), for: .mediaBox).tiffRepresentation)
      let bitmap = try #require(NSBitmapImageRep(data: data))
      for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
        if let pixel = bitmap.colorAt(x: bitmap.pixelsWide / 8, y: y)?.usingColorSpace(.deviceRGB),
           pixel.redComponent > 0.8 && pixel.blueComponent < 0.25 { return true }
      }
    }
    return false
  }

  private func twoQuestions(_ strokes: [CanvasSketchElement] = []) -> BlackboardProblemOwnership {
    func card(_ id: String, x: Double = 0, y: Double) -> MapEntry {
      MapEntry(id: id, kind: "content", target: id, x: x, y: y, readingWidth: 360, readingHeight: 120,
        expanded: true, board: BoardPlacement(presentation: .blackboardImage))
    }
    let entries = [card("Q20", y: 3000), card("Q21", y: 0), card("diagram", x: 850, y: 10)]
    let stops = entries.prefix(2).map { BoardTourStop(id: "stop-" + $0.id, title: $0.id, targetKind: .card(id: $0.id)) }
    return BlackboardProblemOwnership(entries: entries, cards: [:], stops: stops, strokes: strokes)
  }

  private var derivation: [CanvasSketchElement] {
    var marks = [CanvasSketchElement]()
    for i in 0..<81 { marks.append(ink(Double(i % 9 * 57), 2000 + Double(i / 9 * 100))) }
    for i in 0..<48 { marks.append(ink(3200 + Double(i % 8 * 54), 3260 + Double(i / 8 * 90))) }
    return marks
  }

  @Test func activeQuestionOwnsUpperMarginAndWideDerivation() throws {
    let board = twoQuestions()
    let tagged = derivation.map { mark in
      var mark = mark
      mark.problemGroupID = board.owner(at: BlackboardProblemOwnership.anchor(mark), active: "stop-Q20")?.problemID
      return mark
    }
    #expect(tagged.count == 129 && tagged.allSatisfy { $0.problemGroupID == "stop-Q20" })
    #expect(twoQuestions(tagged).units.map { $0.strokes.count } == [129, 0])
    for point in [CGPoint(x: 20, y: 20), CGPoint(x: 990, y: 70), CGPoint(x: 20, y: 350)] {
      #expect(board.owner(at: point, active: "Q20")?.primary?.id == "Q21")
    }
    #expect(board.owner(at: .init(x: -7100, y: 710), active: "Q20")?.primary?.id == "Q20")
  }

  @Test func untaggedDerivationFollowsGapAndKeepsItsDrawingOrder() throws {
    let strokes = Array(derivation.reversed())
    let units = twoQuestions(strokes).units
    try #require(units.count == 2)
    #expect(units[0].primary?.id == "Q20" && units[0].strokes == strokes)
    #expect(units[1].strokes.isEmpty)
    // Previous question already has work. Its connected tail crosses the 180 pt margin.
    let previous = [ink(30, 250), ink(120, 2710), ink(125, 2860)]
    let other = twoQuestions(previous.reversed() + [ink(0, 12_000)])
    #expect(other.units.map { $0.strokes.count } == [0, 3, 1])
    #expect(other.units.last?.primary == nil)
  }

  @Test func tapsDoNotProveAttendanceAndPureInkSkipsPreparedDiagrams() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try store.setBlackboardSettings(.init(true))
    let bitmap = try BoardImage.decode(Data(contentsOf: image(f)))
    let first = try store.addBoardImage(bitmap, caption: "Q1", at: .zero, exact: true)
    try store.addBoardImage(bitmap, caption: "辅助图", at: .init(x: 560, y: 0), exact: true)
    let second = try store.addBoardImage(bitmap, caption: "Q2", at: .init(x: 0, y: 3000), exact: true)
    func tap(_ x: Double, _ y: Double) -> CanvasSketchElement {
      .init(kind: .freehand, points: [.init(x: x, y: y), .init(x: x+0.1, y: y)])
    }
    let strokes = [tap(12, 45), tap(15, 49), ink(50, 3210), tap(90, 3220)]
    try store.appendCanvasSketches(strokes)
    #expect(try store.lessonSnapshot(nil).taught == [second.id])
    let notes = try store.previewHandout(options: .init())
    #expect(notes.problems.map(\.problemID) == [second.id])
    #expect(notes.problems.first?.strokeCount == 2) // keep punctuation with writing
    let pure = try store.previewHandout(options: .init(mode: .pureInk))
    #expect(pure.problems.map(\.problemID) == [second.id])
    let optIn = try store.previewHandout(options: .init(mode: .pureInk, includeDiagrams: true))
    #expect(optIn.problems.contains { $0.problemID == first.id && $0.diagramCount == 1 })
    #expect(try store.canvasSketches() == strokes)
  }

  @Test func writingInGutterStaysWithActiveProblem() {
    let board = twoQuestions()
    #expect(board.owner(at: CGPoint(x: 720, y: 80), active: "Q20")?.primary?.id == "Q20")
    #expect(board.owner(at: CGPoint(x: 860, y: 80), active: "Q20")?.primary?.id == "Q21")
  }

  @Test func legacyGuidesAreVisibleOnlyWithClassroomWork() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try store.setBlackboardSettings(.init(true))
    let bitmap = try BoardImage.decode(Data(contentsOf: image(f)))
    let q14 = try store.addBoardImage(bitmap, caption: "Q14", at: .zero, exact: true)
    let q13 = try store.addBoardImage(bitmap, caption: "Q13", at: .init(x: 0, y: 3000), exact: true)
    let axes = BlackboardGuides.axes(origin: .init(x: 20, y: 240))
    try store.appendCanvasSketches(axes)
    #expect(try store.lessonSnapshot(nil).taught.isEmpty)
    #expect(throws: AgentFault.self) { try store.previewHandout(options: .init()) }
    let guides = BlackboardGuides.numberLine(origin: .init(x: 0, y: 810)) +
      BlackboardGuides.table(origin: .init(x: 30, y: 1000))
    try store.appendCanvasSketches(guides + [ink(20, 3320)])
    #expect(try store.lessonSnapshot(nil).taught == [q13.id])
    #expect(try store.previewHandout(options: .init()).problems.map(\.problemID) == [q13.id])
    try store.appendCanvasSketch(ink(90, 390))
    let url = f.root.appendingPathComponent("guides.pdf")
    let result = try store.exportHandout(to: url, options: .init())
    let range = try #require(result.problems.first { $0.problemID == q14.id })
    #expect(range.strokeCount == 1)
    let summary = try #require(try store.lessonSummary().fields?["taught_problems"]?.decoded([[String: AgentValue]].self))
    #expect(summary.first { $0["problem_id"] == .string(q14.id) }?["stroke_count"] == .number(1))
    let text = try #require(PDFDocument(url: url)?.page(at: range.startPage - 1)?.string)
    #expect(text.contains("x") && text.contains("y") && text.contains("O"))
  }

  @Test func studentTitlesInHeadersContinuationsBookmarksAndHTML() throws {
    let title = "第 21 题 · 性质 T (Ⅲ)"
    let raw = title + " · 有余时只讲思路"
    #expect(BlackboardHandout.studentFacingTitle("求 |x| 的值") == "求 |x| 的值")
    for value in [raw, title + "（选讲）", title + " (有余时只讲思路)", title + "|老师用—课后提醒"] {
      #expect(BlackboardHandout.studentFacingTitle(value) == title)
    }
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try store.setBlackboardSettings(.init(true))
    let bitmap = try BoardImage.decode(Data(contentsOf: image(f)))
    try store.addBoardImage(bitmap, caption: raw, at: .zero, exact: true)
    try store.appendCanvasSketches((0..<2).map { i in
      let y = Double(200 + 1100 * i)
      return .init(kind: .line, points: [.init(x: 80, y: y), .init(x: 80, y: y + 960)], roughness: 0)
    })
    let url = f.root.appendingPathComponent("titles.pdf")
    let result = try store.exportHandout(to: url, options: .init())
    let doc = try #require(PDFDocument(url: url))
    #expect(result.problems.map(\.title) == [title])
    #expect(doc.pageCount == 2 && doc.outlineRoot?.child(at: 0)?.label == title)
    for i in 0..<doc.pageCount {
      let text = try #require(doc.page(at: i)?.string)
      #expect(text.precomposedStringWithCompatibilityMapping.contains(title.precomposedStringWithCompatibilityMapping))
      #expect(!text.contains("有余时"))
    }
    let html = f.root.appendingPathComponent("titles.html")
    _ = try store.exportHandout(to: html, options: .init())
    let source = try String(contentsOf: html, encoding: .utf8)
    #expect(source.contains("<title>\(title)</title>") && !source.contains("有余时"))
  }

  @Test func isolatedTapDoesNotExpandCropAndWideColumnsStayLegible() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    let tap = CanvasSketchElement(kind: .freehand, points: [.init(x: -4000, y: -3000), .init(x: -3998, y: -2998)])
    let lines = [0.0, 1800.0].map { x in
      var line = CanvasSketchElement(kind: .line, points: [.init(x: x, y: 0), .init(x: x + 850, y: 0)],
        strokeWidth: 6, roughness: 0)
      line.strokeHex = x == 0 ? "#FF0000" : "#0000FF"
      return line
    }
    try store.appendCanvasSketches([tap] + lines)
    let url = f.root.appendingPathComponent("columns.pdf")
    let result = try store.exportHandout(to: url, options: .init(mode: .pureInk))
    #expect(result.pageCount == 1 && result.problems.first?.strokeCount == 2)
    let doc = try #require(CGPDFDocument(url as CFURL))
    let page = try #require(doc.page(at: 1))
    let ctx = try #require(CGContext(data: nil, width: 1080, height: 1527, bitsPerComponent: 8,
      bytesPerRow: 4320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.drawPDFPage(page)
    let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    var red = [Int](), blue = [Int]()
    for y in 0..<1527 {
      let row = bytes.advanced(by: y * 4320)
      var r = 0, b = 0
      for x in 0..<1080 where row[4 * x + 1] < 100 {
        if row[4 * x] > 180 { r += 1 }
        if row[4 * x + 2] > 180 { b += 1 }
      }
      if r >= 553 { red.append(y) }
      if b >= 553 { blue.append(y) }
    }
    #expect(!red.isEmpty && !blue.isEmpty && red.last! < blue.first!)
    #expect(try store.canvasSketches().first == tap)
  }

  @Test func wideHandwritingReadsInWritingOrderWithoutLosingInk() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    // Two columns share the same vertical range. The teacher started on the right.
    var marks = [CanvasSketchElement]()
    for x in [3000.0, 0.0] {
      for i in 0..<48 {
        var mark = ink(x + Double(i % 8) * 72, Double(i / 8) * 64, length: 45)
        mark.strokeHex = x > 0 ? "#D00000" : "#0000D0"
        marks.append(mark)
      }
    }
    try store.appendCanvasSketches(marks)
    let url = f.root.appendingPathComponent("wide-ink.pdf")
    let result = try store.exportHandout(to: url, options: .init(mode: .pureInk))
    #expect(result.pageCount == 1 && result.problems.first?.strokeCount == marks.count)
    let doc = try #require(CGPDFDocument(url as CFURL))
    let page = try #require(doc.page(at: 1))
    let ctx = try #require(CGContext(data: nil, width: 1080, height: 1527, bitsPerComponent: 8,
      bytesPerRow: 4320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.drawPDFPage(page)
    let pixels = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    var red = CGRect.null, blue = CGRect.null
    for y in 80..<1440 {
      for x in stride(from: 0, to: 1080, by: 3) {
        let p = pixels.advanced(by: y * 4320 + x * 4)
        if p[1] > 80 { continue }
        let dot = CGRect(x: x, y: y, width: 1, height: 1)
        if p[0] > 140 && p[2] < 80 { red = red.union(dot) }
        if p[2] > 140 && p[0] < 80 { blue = blue.union(dot) }
      }
    }
    #expect(red.width > 300 && blue.width > 300)
    #expect(red.maxY < blue.minY)
    #expect(try store.canvasSketches() == marks)
  }

  @Test func shortTrailingBlockFitsOnPreviousPage() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    let lines = [0.0, 800.0].map { y in
      CanvasSketchElement(kind: .line, points: [.init(x: 0, y: y), .init(x: 0, y: y + 650)], roughness: 0)
    }
    let tail = CanvasSketchElement(kind: .text, points: [.init(x: 10, y: 1600)], text: "另一个解", fontSize: 42)
    try store.appendCanvasSketches(lines + [tail])
    let url = f.root.appendingPathComponent("compact.pdf")
    let result = try store.exportHandout(to: url, options: .init(mode: .pureInk))
    #expect(result.pageCount == 1 && result.problems.first?.strokeCount == 3)
    let text = try #require(PDFDocument(url: url)?.page(at: 0)?.string)
    // PDFKit can extract 一 as the visually identical Kangxi radical ⼀.
    #expect(text.precomposedStringWithCompatibilityMapping.contains("另一个解"))
  }

  @Test func mixedLegacySheetAndStudentCopies() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try store.setBlackboardSettings(.init(true))
    let question = try BoardImage.decode(Data(contentsOf: image(f)))
    let answer = try BoardImage.decode(Data(contentsOf: image(f, "answers", red: true)))
    var stops = [BoardTourStop](), strokes = [CanvasSketchElement]()
    for q in 0..<21 {
      let y = Double(q * 7000)
      try store.addBoardImage(answer, caption: "答案 \(q)", at: .init(x: -480, y: y - 21), exact: true)
      let primary = try store.addBoardImage(question, caption: "Question \(q)", at: .init(x: 0, y: y), exact: true)
      if q < 16 { try store.addBoardImage(question, caption: "辅助图", at: .init(x: 510, y: y + 18), exact: true) }
      var stop = BoardTourStop(title: "Question \(q)", speakerNote: "PRIVATE solution", targetKind: .card(id: primary.id))
      stop.curtainSummary = "PRIVATE curtain"
      stops.append(stop)
      if q < 6 {
        for row in 0..<50 {
          for column in 0..<9 {
            strokes.append(ink(Double(column * 64), y + Double(200 + row * 118)))
          }
        }
      }
    }
    let above = ink(-630, 7000 - 60, length: 1950)
    let returning = ink(1450, 422)
    strokes += [above, returning]
    let pad = LectureScratchpad(store: store)
    try pad.edit { $0 = strokes }
    let permanent = CanvasSketchElement(kind: .text, points: [.init(x: 10, y: 800)],
      text: (1...100).map { String(format: "Row%03d", $0) }.joined(separator: "\n"), fontSize: 22)
    try store.appendCanvasSketch(permanent)
    let entries = try store.atlasMap().entries
    #expect(entries.count == 58 && strokes.count == 2702)
    let legacy = try BlackboardProblemOwnership(entries: entries.reversed(), cards: store.boardCards(), strokes: strokes)
    try #require(legacy.units.count == 21)
    #expect(legacy.units.allSatisfy { $0.primary?.x == 0 && $0.hasReference })
    #expect(legacy.units.reduce(0) { $0 + $1.diagramCount } == 16)
    #expect(legacy.units[1].strokes.contains(above))
    #expect(legacy.units[0].strokes.contains(returning))
    #expect(legacy.units[6...].allSatisfy { $0.strokes.isEmpty })
    try store.saveBoardTourRoute(.init(stops: stops))
    let db = f.project.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: db)
    let url = f.root.appendingPathComponent("notes.pdf")
    let result = try store.exportHandout(to: url, options: .init())
    #expect(result.problems.count == 6 && result.pageCount > 12)
    #expect(result.problems.reduce(0) { $0 + $1.strokeCount } == 2703)
    #expect(result.problems == (try store.previewHandout(options: .init())).problems)
    let pdf = try #require(PDFDocument(url: url))
    let outline = try #require(pdf.outlineRoot)
    #expect(pdf.pageCount == result.pageCount && outline.numberOfChildren == 6)
    var next = 1
    for (index, item) in result.problems.enumerated() {
      #expect(item.startPage == next && item.endPage > item.startPage)
      let child = try #require(outline.child(at: index))
      let page = try #require(child.destination?.page)
      #expect(pdf.index(for: page) == next - 1 && child.label == item.title)
      for n in item.startPage...item.endPage {
        let p = try #require(pdf.page(at: n - 1))
        #expect(p.bounds(for: .mediaBox).size == CGSize(width: 1080, height: 1527))
        #expect(p.string?.contains(item.title) == true)
        #expect(p.string?.contains("\(n) / \(pdf.pageCount)") == true)
      }
      next = item.endPage + 1
    }
    #expect(next == pdf.pageCount + 1)
    let text = try #require(pdf.string)
    #expect(!text.contains("PRIVATE"))
    for n in 1...100 { #expect(text.components(separatedBy: String(format: "Row%03d", n)).count == 2) }
    #expect(try !hasRed(pdf))
    for references in [false, true] {
      let path = f.root.appendingPathComponent("all-\(references).pdf")
      let all = try store.exportHandout(to: path, options: .init(mode: .completeHandout, includeReferences: references,
        includeDiagrams: false, includeInk: false, order: .route))
      #expect(all.problems.count == 21 && all.pageCount == 21)
      #expect(all.problems.allSatisfy { $0.strokeCount == 0 && $0.diagramCount == 0 })
      #expect(try hasRed(#require(PDFDocument(url: path))) == references)
    }
    let pure = try store.exportHandout(to: f.root.appendingPathComponent("pure.pdf"),
      options: .init(mode: .pureInk, includeReferences: true, includeDiagrams: false))
    #expect(pure.problems.count == 6 && pure.problems.allSatisfy { $0.diagramCount == 0 })
    #expect(try Data(contentsOf: db) == before)
    #expect(try store.canvasSketches() == [permanent])
    #expect(try pad.load() == strokes)
    #expect(try store.atlasMap().entries == entries)
    #expect(try store.lessonSessions().isEmpty)
    let summary = try store.lessonSummary().fields
    #expect(summary?["total_prepped_problems"] == .number(21))
    #expect(try summary?["taught_problems"]?.decoded([AgentValue].self).count == 6)
  }

  private func mcp(_ f: Fixture, _ name: String, _ params: [String: Any]) throws -> [String: AgentValue] {
    var args = params
    args["project_dir"] = f.project.path
    let rpc: [String: Any] = ["jsonrpc":"2.0", "method":"tools/call", "id":1, "params":["name":name,"arguments":args]]
    let line = String(decoding: try JSONSerialization.data(withJSONObject: rpc), as: UTF8.self)
    let result = try JSONDecoder().decode(AgentValue.self, from: f.run(["mcp"], input: line + "\n")).fields?["result"]?.fields
    try #require(result?["isError"] == .bool(false))
    return result?["structuredContent"]?.fields ?? [:]
  }

  @Test func crossMidnightSummaryAndExplicitPlacement() throws {
    let f = try Fixture()
    try f.create()
    let url = try image(f)
    let input = #"[{"image":"\#(url.path)","title":"A","axes":true},{"image":"\#(url.path)","title":"B","table":true}]"#
    let layout = try f.call(["blackboard","layout-problems","--json","-","--apply"], input: input)
    let ids = try #require(try layout["placement_ids"]?.decoded([String].self))
    let route = try #require(try AtlasStore(directory: f.project).boardTourRoute())
    let a = route.stops[0], b = route.stops[1]
    let answer = try f.call(["blackboard","place-image","--image",url.path,"--role","reference","--problem",ids[0],
      "--y","3100","--apply"])
    let referenceID = try #require(answer["placement_id"]?.text)
    _ = try mcp(f, "place_blackboard_image", ["image":url.path, "role":"diagram", "problem":a.id, "apply":true, "y":3200])
    try f.call(["card","create","--presentation","blackboard_text","--title","Visible","--role","supplement",
      "--problem",referenceID,"--y","3300","--apply"])
    try f.call(["blackboard","place-image","--image",url.path,"--problem","bad-id","--apply"], error:"INVALID_REQUEST")
    let start = try Date("2026-12-20T15:30:00Z", strategy: .iso8601)
    let end = try Date("2026-12-20T16:30:00Z", strategy: .iso8601)
    let lesson = ClassroomLessonSession(startedAt: start, endedAt: end, startedLocalDate: "2026-12-20",
      endedLocalDate: "2026-12-21", visits: [
        .init(stopID: b.id, problemID: b.id, title: b.title, enteredAt: start, leftAt: start + 2),
        .init(stopID: a.id, problemID: a.id, title: a.title, enteredAt: start + 2, leftAt: end, strokeCount: 1)
      ])
    do {
      let store = try AtlasStore(directory: f.project)
      let units = try store.lessonSnapshot(nil).units
      try #require(units.count == 2)
      #expect(units[0].primary?.board?.materialRole == .problem && units[0].primary?.board?.problemGroupID == a.id)
      #expect(units[0].hasReference && units[0].diagramCount == 1 && units[0].materials.count == 3)
      #expect(units[0].materials.allSatisfy { $0.entry.board?.problemGroupID == a.id })
      #expect(units[1].materials.isEmpty)
      #expect(try store.canvasSketches().allSatisfy { $0.problemGroupID != nil && $0.isPreparationGuide == true })
      #expect(try store.lessonSnapshot(nil).taught.isEmpty)
      let prior = ClassroomLessonSession(startedAt: start - 86400)
      try store.saveLessonSession(prior)
      try store.saveLessonSession(lesson)
      var mark = ink(30, 3060)
      mark.problemGroupID = ids[0]
      mark.createdAt = start + 7
      mark.sessionID = lesson.id
      var old = ink(0, 300)
      old.sessionID = prior.id
      try LectureScratchpad(store: store).edit { $0 = [mark, old] }
      #expect(try store.canvas(store.createCanvasView(title: "Separate").id).lessonSessions().isEmpty)
    }
    let path = f.root.appendingPathComponent("midnight.pdf")
    let args = ["blackboard","export-handout","--mode","classroom_notes","--include-ink","true",
      "--include-references","false","--include-diagrams","true","--order","taught","--session",lesson.id,"--output",path.path]
    let output = try f.call(args)
    let ranges = try #require(try output["problems"]?.decoded([[String: AgentValue]].self))
    try #require(ranges.count == 1)
    #expect(ranges[0]["problem_id"] == .string(a.id) && ranges[0]["stroke_count"] == .number(1))
    #expect(PDFDocument(url: path)?.string?.contains("Visible") == true)
    let cli = try f.call(["blackboard","lesson-summary"])
    let report = try mcp(f, "get_blackboard_lesson_summary", ["session":lesson.id])
    #expect(cli == report)
    #expect(cli["session_id"] == .string(lesson.id))
    #expect(cli["dates"] == .list([.string("2026-12-20"),.string("2026-12-21")]))
    #expect(cli["untaught_problem_ids"] == .list([.string(b.id)]))
    #expect(cli["total_prepped_problems"] == .number(2))
    let taught = try #require(try cli["taught_problems"]?.decoded([[String:AgentValue]].self))
    try #require(taught.count == 1)
    #expect(taught[0]["problem_id"] == .string(a.id) && taught[0]["visit_count"] == .number(1))
    #expect(taught[0]["duration_seconds"] == .number(3598) && taught[0]["has_reference"] == .bool(true))
    #expect(taught[0]["diagram_count"] == .number(1) && taught[0]["supplement_count"] == .number(1))
    #expect(taught[0]["pdf_pages"]?.fields?["end"] == ranges[0]["end_page"])
    #expect(cli["last_export"]?.fields?["page_map"] == output["problems"])
    let saved = try AtlasStore(directory: f.project).lessonSessions()
    #expect(saved.count == 2 && saved[0].lastExport == nil && saved[1].lastExport?.pageCount == 1)
    let result = try mcp(f, "export_blackboard_handout", ["mode":"complete_handout", "include_references":true,
      "include_diagrams":false, "include_ink":false, "overwrite":true, "output":path.path])
    #expect(result["pages"] == .number(2))
  }

  @Test func livePenAndDiagramFollowPanning() async throws {
    let f = try Fixture()
    try f.create()
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    let url = try image(f)
    _ = try store.importBlackboardProblems(urls: [url, url])
    let stops = try #require(store.boardTourRoute()?.stops)
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: session, store: store)
      .frame(width: 1100, height: 660).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let view = try #require(session.mountedCanvas(store))
    view.startBoardTour(byRegion: false)
    let second = try #require(view.tourBounds(for: stops[1].targetKind))
    view.appendClassroomMarks([ink(130, second.maxY + 30)])
    view.appendClassroomMarks(BlackboardGuides.axes(origin: .init(x: 300, y: second.maxY + 80)), diagram: true)
    let id = try #require(view.lessonSession?.id)
    #expect(view.playback.current?.id == stops[0].id)
    #expect(view.scratch.count == 6)
    #expect(view.scratch.allSatisfy { $0.problemGroupID == stops[1].id && $0.sessionID == id && $0.createdAt != nil })
    view.stepTour(.next)
    view.stepTour(.previous)
    view.appendClassroomMarks([ink(10, 230)])
    view.finishBoardTour()
    let lesson = try #require(store.lessonSessions().last)
    #expect(lesson.taughtProblemIDs == [stops[1].id, stops[0].id])
    #expect(lesson.visits.reduce(0) { $0 + $1.strokeCount } == 2)
    #expect(lesson.visits.reduce(0) { $0 + $1.diagramCount } == 1)
    let order = try store.previewHandout(options: .init()).problems.map(\.problemID)
    #expect(order == lesson.taughtProblemIDs)
  }

  @Test func renderedStrokeEndsStayTogether() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    // Each green pen line is 64 pt tall with round caps. Count contiguous runs
    // on each actual PDF page so a clipped or duplicated line fails the test.
    let strokes = (0..<80).map { i -> CanvasSketchElement in
      let y = Double(i * 96)
      var line = CanvasSketchElement(kind: .line, points: [.init(x: 0, y: y), .init(x: 0, y: y + 64)],
        strokeWidth: 4, roughness: 0)
      line.strokeHex = "#00CC00"
      return line
    }
    try store.appendCanvasSketches(strokes)
    let url = f.root.appendingPathComponent("lines.pdf")
    let result = try store.exportHandout(to: url, options: .init(mode: .pureInk))
    let pdf = try #require(CGPDFDocument(url as CFURL))
    try #require(pdf.numberOfPages == result.pageCount && result.pageCount > 1)
    var lengths = [Int]()
    for i in 1...pdf.numberOfPages {
      let page = try #require(pdf.page(at: i))
      let ctx = try #require(CGContext(data: nil, width: 1080, height: 1527, bitsPerComponent: 8,
        bytesPerRow: 4320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      ctx.drawPDFPage(page)
      let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
      // The center line is one stroke width inside the 7% content margin.
      let sampleX = Int(Double(ctx.width) * 0.07 + strokes[0].strokeWidth)
      var run = 0
      for y in 0..<1527 {
        let offset = y * ctx.bytesPerRow + sampleX * 4
        if bytes[offset] < 100 && bytes[offset + 1] > 140 && bytes[offset + 2] < 100 { run += 1 }
        else if run > 0 { lengths.append(run); run = 0 }
      }
      #expect(run == 0)
    }
    #expect(lengths.count == strokes.count)
    #expect(lengths.allSatisfy { (64...70).contains($0) })
  }

  @Test func oldInkAndFreehandRemainReadable() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    let original = ink(12000, 100)
    let decoded = try JSONDecoder().decode(CanvasSketchElement.self, from: JSONEncoder().encode(original))
    #expect(decoded.problemGroupID == nil && decoded.sessionID == nil && decoded.createdAt == nil)
    try store.appendCanvasSketch(decoded)
    let doc = try store.exportHandout(to: f.root.appendingPathComponent("free.html"), options: .init(mode: .pureInk))
    #expect(doc.problems.map(\.problemID) == ["freehand"])
    #expect(doc.pageCount == 1)
    try store.setBlackboardSettings(.init(true))
    let bitmap = try BoardImage.decode(Data(contentsOf: image(f)))
    for x in [-480, 0, 480] {
      try store.addBoardImage(bitmap, at: .init(x: x, y: 0), exact: true)
    }
    let units = try store.lessonSnapshot(nil).units
    try #require(units.count == 1)
    #expect(units[0].primary?.x == 0 && units[0].hasReference && units[0].diagramCount == 1)
    #expect(units[0].strokes == [decoded])
    #expect(try store.previewHandout(options: .init()).problems.map(\.problemID) == [units[0].problemID])
  }
}
