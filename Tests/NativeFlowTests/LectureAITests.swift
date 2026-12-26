import AppKit
import AtlasCore
import Testing
import WebKit
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct LectureAITests {
  private func wait(line: Int = #line, _ check: () -> Bool) async throws {
    for _ in 0..<200 {
      if check() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(check(), "Timed out at line \(line)")
  }

  @Test func teacherOnlyAndMissingContext() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let profile = try ProviderProfile(codexModel: "fixture")
    let target = BoardTourStop.TargetKind.viewport(x: 0, y: 0, width: 100, height: 100)
    var stop = BoardTourStop(title: "第 20 题", targetKind: target)
    let ai = LectureAI(session: f.session, store: f.store)
    ai.move(to: stop)
    ai.choose(.concepts)
    #expect(ai.failure == AtlasL10n.Navigation.请先设置模型 && !ai.busy)
    try f.session.saveProfile(profile)
    ai.choose(.concepts, refresh: true)
    #expect(ai.failure == AtlasL10n.LectureAI.missing && ai.output.isEmpty)
    stop.speakerNote = String(repeating: "a", count: 12_001)
    #expect(throws: AtlasStoreError.self) { try LectureAction.pattern.prepare(stop, in: f.store, profile: profile) }
    stop.speakerNote = "比较两个正数的算术平均数和几何平均数。"
    #expect(throws: AtlasStoreError.self) { try LectureAction.practice.prepare(stop, in: f.store, profile: profile) }
    let prepared = try LectureAction.teaching.filter { $0 != .practice }.map { try $0.prepare(stop, in: f.store, profile: profile) }
    #expect(Set(prepared.map(\.question)).count == 3)
    #expect(prepared.allSatisfy { $0.materials.count == 1 && $0.materials[0].text.contains(stop.speakerNote) })
    try f.store.saveViewState(true, key: "restore.needs-model-confirmation")
    ai.move(to: stop)
    ai.choose(.practice)
    #expect(ai.failure == AtlasL10n.Navigation.请先确认恢复后的图谱使用哪个模型 && !ai.busy)
  }

  @Test func prompterStreamsCachesAndIsolatesQuestions() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let server = try CanvasStreamReplay()
    defer { server.close() }
    try await wait { (server.listener.port?.rawValue ?? 0) > 0 }
    let port = try #require(server.listener.port).rawValue
    try f.session.saveProfile(ProviderProfile(address: "http://127.0.0.1:\(port)", model: "lecture-replay"))
    let entry = try f.store.quickCaptureCard(title: "第 20 题", body: "求函数 f(x) = x² − 2x 的最小值。", at: .zero)
    let question = BoardTourStop(title: "第 20 题 · 二次函数", speakerNote: "先观察二次项系数，再配方。", targetKind: .card(id: entry.id))
    let other = BoardTourStop(title: "第 19 题", speakerNote: "OTHER_QUESTION", targetKind: .viewport(x: 0, y: 900, width: 20, height: 20))
    var playback = BoardTourPlayback(route: .init(stops: [question, other]))
    let journal = StudentJournal(defaults: f.defaults, workspace: f.store.workspaceID, canvas: f.store.canvasID)
    try journal.record("STUDENT_PRIVATE", at: question)
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in },
      clear: {}, save: {}, journal: journal)
    let ai = LectureAI(session: f.session, store: f.store)
    let panel = PresenterTeleprompterPanel(assistant: ai)
    defer { panel.close() }
    let helper = BoardOfficeTests()
    panel.display(playback, remote: remote)
    panel.orderFront(nil)
    try await helper.settle(panel, 500)
    #expect(server.requests.isEmpty)
    // Preparation stays tucked away during live teaching.
    try helper.click(panel, x: 398, y: 62)
    try await helper.settle(panel, 120)
    try #require(ai.prepExpanded)
    try helper.click(panel, x: 52, y: 98)
    try await helper.settle(panel, 80)
    try #require(ai.action == .concepts)
    ai.choose(.concepts)
    try #require(ai.failure == nil)
    try await wait { server.requests.count == 1 || !ai.busy }
    try #require(ai.failure == nil)
    try #require(server.requests.count == 1)
    let sent = String(decoding: server.requests[0], as: UTF8.self)
    #expect(sent.contains("最小值") && sent.contains("再配方") && sent.contains("知识点"))
    #expect(!sent.contains("STUDENT_PRIVATE") && !sent.contains("OTHER_QUESTION"))
    try server.emit("**配方法**", to: 0)
    try await wait { ai.output == "**配方法**" }
    #expect(ai.busy)
    try server.emit(#"　看到 $x^2-2x$，先凑出完全平方。"# + "\n\n" +
      #"**最值**　写成 $(x-1)^2-1$，平方项最小为 $0$，因此 $x=1$ 时取得最小值 $-1$。"# +
      "\n\n> [!warning] 易错提醒\n> 别忘了减去配方时补上的 1。", to: 0, finish: true)
    try await wait { !ai.busy }
    try await helper.settle(panel, 650)
    #expect(ai.failure == nil && ai.output.contains("易错提醒") && !panel.canBecomeKey)
    let host = try #require(panel.contentView)
    let web = try #require(helper.native(WKWebView.self, in: host))
    for _ in 0..<35 {
      if (try? await web.evaluateJavaScript("document.querySelectorAll('math').length") as? Int) == 5 { break }
      try await helper.settle(panel, 100)
    }
    let count = try await web.evaluateJavaScript("document.querySelectorAll('math').length")
    #expect(count as? Int == 5)
    try helper.capture(panel, "知识点", environment: "ATLAS_LECTURE_AI_SHOTS")
    ai.showScript()
    ai.choose(.concepts)
    #expect(!ai.busy && ai.output.contains("最值") && server.requests.count == 1)
    ai.choose(.practice)
    try await wait { server.requests.count == 2 }
    try server.emit("partial", to: 1)
    try await wait { ai.output == "partial" }
    playback.step(.next)
    panel.display(playback, remote: remote)
    try server.emit("late", to: 1, finish: true)
    try await helper.settle(panel, 150)
    #expect(!ai.busy && ai.action == nil && ai.output.isEmpty)
    ai.choose(.extend)
    try await wait { server.requests.count == 3 }
    let second = String(decoding: server.requests[2], as: UTF8.self)
    #expect(second.contains("OTHER_QUESTION") && !second.contains("再配方"))
    try server.emit(" ", to: 2, finish: true)
    try await wait { !ai.busy }
    #expect(ai.failure != nil)
    ai.choose(.extend, refresh: true)
    try await wait { server.requests.count == 4 }
    try server.emit("partial", to: 3)
    try await wait { ai.output == "partial" }
    ai.stop()
    #expect(!ai.busy && ai.failure != nil && ai.output == "partial")
    playback.step(.previous)
    panel.display(playback, remote: remote)
    try f.store.editBoardCard(entry, title: "第 20 题", body: "CHANGED")
    ai.choose(.concepts)
    try await wait { server.requests.count == 5 }
    #expect(String(decoding: server.requests[4], as: UTF8.self).contains("CHANGED"))
    ai.choose(.pattern)
    try await wait { server.requests.count == 6 }
    #expect(String(decoding: server.requests[5], as: UTF8.self).contains("识别信号"))
    try server.emit("first pattern", to: 5, finish: true)
    try await wait { !ai.busy }
    ai.choose(.pattern, refresh: true)
    try await wait { server.requests.count == 7 }
    panel.close()
    #expect(!ai.busy && ai.output.isEmpty)
  }
}

extension LectureAITests {
  @Test func alignedInNarrowPanel() async throws {
    let stop = BoardTourStop(title: "第 21 题", speakerNote: #"""
      $$\begin{aligned}
      f(x) &= (x-1)^2 + 3 \\
           &= x^2 - 2x + 4 \\
      f(1) &= 3
      \end{aligned}$$
      """#, targetKind: .card(id: "test"))
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    panel.setContentSize(.init(width: 380, height: 492))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {})
    panel.display(.init(route: .init(stops: [stop])), remote: remote)
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    try await helper.settle(panel, 500)
    let host = try #require(panel.contentView)
    let web = try #require(helper.native(WKWebView.self, in: host))
    for _ in 0..<40 {
      if (try? await web.evaluateJavaScript("document.querySelector('mtable')!==null") as? Bool) == true { break }
      try await helper.settle(panel, 90)
    }
    #expect(abs(host.bounds.width - 380) < 1)
    let xs = try await web.evaluateJavaScript("""
      [...document.querySelectorAll('mtd mo')].filter(e=>e.textContent==='=').map(e=>e.getBoundingClientRect().x)
      """) as? [Double] ?? []
    print("380 pt aligned", xs)
    try #require(xs.count == 3)
    #expect(xs.max()! - xs.min()! < 1)
  }
}

extension LectureAITests {
  @Test func partitionsOnlyExplicitSolutionSections() throws {
    let single = "请学生说出答案解析。\n\n~~~\n【答案解析】\n~~~"
    #expect(LectureMath.Pages(single).solution == nil)
    #expect(LectureMath.Pages("## 解析\n只有解析").solution == nil)
    let pages = LectureMath.Pages("【标准得数】4\n- [ ] 甲\n**【答案解析】**\n- [x] 乙\n**【解题思路】** 思考\n- [ ] 丙")
    #expect(pages.lesson.ids == [0, 2])
    #expect(pages.solution?.ids == [1])
    #expect(pages.lesson.text.contains("思考") && !pages.lesson.text.contains("乙"))
    #expect(LectureMath.Pages("## 讲授\n内容\n## 解析\n解答").solution?.text == "## 解析\n解答")
  }

  @Test func independentReadingPositionsAndStepNumbers() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let panel = PresenterTeleprompterPanel(assistant: LectureAI(session: f.session, store: f.store))
    defer { panel.close() }
    panel.setContentSize(.init(width: 380, height: 492))
    let intro = (1...40).map { "讲授第 \($0) 步" }.joined(separator: "\n\n")
    let detail = (1...40).map { "演算第 \($0) 行" }.joined(separator: "\n\n")
    let stop = BoardTourStop(title: "第 21 题", speakerNote: """
      【标准得数】共 4 组

      **【答案解析】**

      - [ ] 先求出所有候选值。

      $$\\begin{aligned}
      b_2 &\\in \\{-3,3,5\\} \\\\
      b_3 &\\in \\{-2,2,4\\}
      \\end{aligned}$$

      \(detail)

      **【板书设计】**

      - [ ] 按邻项填表。

      \(intro)
      """, targetKind: .card(id: "demo"))
    let other = BoardTourStop(title: "第 20 题", speakerNote: "其他", targetKind: .card(id: "elsewhere"))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {})
    var playback = BoardTourPlayback(route: .init(stops: [stop, other]))
    panel.display(playback, remote: remote)
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    let host = try #require(panel.contentView)
    func verify(_ text: String, y: Double) async throws -> WKWebView {
      for _ in 0..<60 {
        try await helper.settle(panel, 70)
        if let web = helper.native(WKWebView.self, in: host),
           let body = try? await web.evaluateJavaScript("document.body.innerText") as? String, body.contains(text),
           let actual = try? await web.evaluateJavaScript("window.scrollY") as? Double, abs(actual-y) < 1 {
          return web
        }
      }
      throw AtlasStoreError.invalid("Expected \(text) at \(y)")
    }
    _ = try await verify("先求出所有候选值", y: 0)
    try helper.click(panel, x: 39, y: 62)
    let web = try await verify("按邻项填表", y: 0)
    try await helper.settle(panel, 250)
    try helper.capture(panel, "讲授", environment: "ATLAS_PAGES_SHOTS")
    _ = try await web.evaluateJavaScript("document.querySelector('input').click(); window.scrollTo(0, 360)")
    try await helper.settle(panel, 150)
    #expect(panel.controls.progress[stop.id]?["1"] == true)
    try helper.click(panel, x: 93, y: 62)
    let solution = try await verify("先求出所有候选值", y: 0)
    try await helper.settle(panel, 200)
    try helper.capture(panel, "解析", environment: "ATLAS_PAGES_SHOTS")
    let inputs = try await solution.evaluateJavaScript("document.querySelectorAll('input').length")
    #expect(inputs as? Int == 0)
    _ = try await solution.evaluateJavaScript("window.scrollTo(0, 710)")
    try await helper.settle(panel, 150)
    #expect(panel.controls.progress[stop.id]?["0"] == nil)
    try helper.click(panel, x: 39, y: 62)
    _ = try await verify("按邻项填表", y: 360)
    try helper.click(panel, x: 93, y: 62)
    _ = try await verify("先求出所有候选值", y: 710)
    playback.step(.next)
    panel.display(playback, remote: remote)
    _ = try await verify("其他", y: 0)
    playback.step(.previous)
    panel.display(playback, remote: remote)
    _ = try await verify("先求出所有候选值", y: 710)
    #expect(!panel.canBecomeKey)
  }
}

extension LectureAITests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_PRESENTER_ROUTE"] != nil))
  func narrowRouteFromLocalFixture() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["ATLAS_PRESENTER_ROUTE"])
    let route = try JSONDecoder().decode(BoardTourRoute.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let panel = PresenterTeleprompterPanel(assistant: LectureAI(session: f.session, store: f.store))
    defer { panel.close() }
    panel.setContentSize(.init(width: 380, height: 492))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {})
    let helper = BoardOfficeTests()
    var playback = BoardTourPlayback(route: route)
    var total = 0
    for (index, stop) in route.stops.enumerated() {
      let pages = LectureMath.Pages(stop.speakerNote)
      try #require(pages.solution != nil)
      playback.select(stop.id)
      panel.display(playback, remote: remote)
      if index == 0 { panel.orderFront(nil) }
      let host = try #require(panel.contentView)
      for solution in [false,true] {
        panel.controls.showSolution(solution, stop: stop.id, pages: pages)
        var ready = false
        for _ in 0..<90 {
          try await helper.settle(panel, 55)
          guard let web = helper.native(WKWebView.self, in: host),
            let text = try? await web.evaluateJavaScript("document.body.innerText") as? String,
            !text.isEmpty, text.contains("答案解析") == solution else { continue }
          let metrics = try await web.evaluateJavaScript("""
            [document.querySelectorAll("math").length, document.querySelectorAll(".math-source").length,
             document.documentElement.scrollWidth - document.documentElement.clientWidth,
             document.querySelectorAll('input[type=checkbox]').length]
            """) as? [Int] ?? []
          try #require(metrics.count == 4)
          print("STOP", index + 1, solution, metrics)
          #expect(metrics[1] == 0 && metrics[2] <= 1)
          #expect(metrics[3] == (solution ? 0 : pages.lesson.ids.count))
          total += metrics[0]
          if index < 2 {
            try await helper.settle(panel, 280)
            try helper.capture(panel, "站点\(index+1)-\(solution ? "解析" : "讲授")", environment: "ATLAS_PAGES_SHOTS")
          }
          ready = true
          break
        }
        try #require(ready)
      }
    }
    print("Checked \(route.stops.count) stops and \(total) formulas")
  }
}

extension LectureAITests {
  @Test func scopeAndAutomaticBrief() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let server = try CanvasStreamReplay()
    defer { server.close() }
    try await wait { (server.listener.port?.rawValue ?? 0) > 0 }
    let port = try #require(server.listener.port).rawValue
    try f.session.saveProfile(ProviderProfile(address: "http://127.0.0.1:\(port)", model: "replay"))
    let ai = LectureAI(session: f.session, store: f.store)
    defer { ai.close() }
    let target = BoardTourStop.TargetKind.viewport(x: 0, y: 0, width: 100, height: 100)
    let a = BoardTourStop(title: "previous", speakerNote: "SECRET_PREVIOUS", targetKind: target)
    var b = BoardTourStop(title: "next", speakerNote: "CURRENT_NOTE", targetKind: target)
    let mark = CanvasSketchElement(kind: .text, points: [.init(x: 20,y: 40)], text: "INK")
    let other = mark.translated(by: CGSize(width: 0,height: 600))
    let view = CGRect(x: 0,y: 0,width: 150,height: 1000)
    var ink = LectureBoardInput.capture(strokes: [mark,other], ids: [], viewport: view,
      region: CGRect(x: 0,y: 0,width: 150,height: 150))
    #expect(ink.marks == [mark])
    ai.readBoard = { _ in ink }
    ai.move(to: a)
    ai.choose(.calculate)
    #expect(ai.needsSelection && !ai.busy && server.requests.isEmpty)
    ai.togglePrep()
    ai.move(to: b)
    try await wait { server.requests.count == 1 }
    let body = String(decoding: server.requests[0], as: UTF8.self)
    #expect(body.contains("CURRENT_NOTE") && !body.contains("SECRET_PREVIOUS") && !body.contains("INK"))
    try server.emit("【公式】平方差\n【思路】分解", to: 0, finish: true)
    try await wait { ai.ready }
    #expect(ai.action == nil && ai.output.isEmpty)
    ai.choose(.formulas)
    #expect(ai.output == "平方差" && !ai.busy && server.requests.count == 1)
    ai.choose(.brief)
    #expect(ai.output.contains("分解") && !ai.busy)
    ink = LectureBoardInput(marks: [mark], selected: true)
    ai.choose(.calculate)
    try await wait { server.requests.count == 2 }
    let selected = String(decoding: server.requests[1], as: UTF8.self)
    #expect(selected.contains("INK") && !selected.contains("CURRENT_NOTE"))
    try server.emit("ok", to: 1, finish: true)
    try await wait { !ai.busy }
    ink = LectureBoardInput(marks: [.init(kind: .freehand, points: [.init(x: 1,y: 1)])], selected: true)
    ai.choose(.calculate)
    #expect(ai.failure == AtlasL10n.LectureAI.vision)
    b.speakerNote = "CHANGED"
    ai.move(to: b)
    try await wait { server.requests.count == 3 }
    ai.togglePrep()
    try server.emit("STALE", to: 2, finish: true)
    try await Task.sleep(for: .milliseconds(130))
    #expect(!ai.ready && !ai.preparing && ai.output.isEmpty)
  }

  /// A deliberately wrong middle term. No LaTeX, OCR, typed labels or solution
  /// are attached to the hand-drawn math sent to the vision model.
  private func handwritten(_ expression: String) -> [CanvasSketchElement] {
    let glyphs: [Character: [[(Int,Int)]]] = [
      "(": [[(15,0),(7,9),(3,23),(5,35),(14,46)]],
      ")": [[(2,0),(10,10),(13,23),(10,36),(2,46)]],
      "2": [[(0,13),(6,7),(15,6),(21,11),(20,18),(1,38),(22,38)]],
      "3": [[(0,9),(9,6),(20,9),(20,14),(10,21),(18,22),(22,28),(20,35),(10,39),(0,36)]],
      "4": [[(16,6),(0,27),(24,27)],[(16,6),(16,39)]],
      "6": [[(20,7),(11,8),(4,16),(1,28),(4,36),(12,39),(21,35),(21,26),(15,21),(7,21),(2,26)]],
      "9": [[(21,15),(15,7),(5,8),(1,15),(4,23),(12,25),(21,18),(19,32),(10,40)]],
      "x": [[(0,17),(19,39)],[(20,16),(0,39)]],
      "-": [[(1,24),(22,24)]], "+": [[(1,24),(23,24)],[(12,13),(12,35)]],
      "=": [[(0,18),(22,18)],[(0,27),(22,27)]]
    ]
    var x = 30.0
    var strokes = [CanvasSketchElement]()
    for c in expression {
      let small = c == "²"
      let k = small ? 0.57 : 1.0
      for path in glyphs[small ? "2" : c] ?? [] {
        let points = path.map { CanvasSketchPoint(x: x + Double($0.0)*k, y: (small ? 15 : 30) + Double($0.1)*k) }
        strokes.append(.init(kind: .freehand, points: points, strokeWidth: 2.6, roughness: 0))
      }
      x += (small || c == "(" || c == ")") ? 21 : 31
    }
    return strokes
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_LIVE_RESCUE_DIR"] != nil))
  func liveRescueButtons() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["ATLAS_LIVE_RESCUE_DIR"])
    let root = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.session.saveProfile(ProviderProfile(codexModel: "gpt-6.3-astra"))
    let ai = LectureAI(session: f.session, store: f.store)
    let panel = PresenterTeleprompterPanel(assistant: ai)
    defer { panel.close() }
    let helper = BoardOfficeTests()
    let entry = try f.store.quickCaptureCard(title: "完全平方", body: "展开并化简 (2x−3)²，再解方程 (2x−3)²=25。", at: .zero)
    let stop = BoardTourStop(title: "完全平方", speakerNote: "请学生先口述公式。", targetKind: .card(id: entry.id))
    let first = BoardTourStop(title: "上一题", targetKind: .viewport(x: 0,y: 0,width: 100,height: 100))
    var tour = BoardTourPlayback(route: .init(stops: [first,stop]))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {})
    let marks = handwritten("(2x-3)²=4x²-6x+9")
    let c = CanvasSketchController()
    let editor = CanvasSketchEditor(controller: c, selection: c.selection, tool: .select, style: .init(),
      sketches: marks, cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 }, eraseSweep: { _,_ in [] },
      append: { _ in }, replace: { _,_ in }, commitErased: { _ in }, passScroll: { _ in }, passMagnify: { _ in })
    editor.down(.zero, 1)
    editor.drag(CGPoint(x: 213,y: 100), false)
    editor.up()
    let selection = LectureBoardInput.capture(strokes: marks, ids: c.selection.ids, viewport: .zero, region: nil)
    let visible = LectureBoardInput.capture(strokes: marks, ids: [], viewport: .init(x: 0,y: 0,width: 800,height: 200), region: nil)
    try selection.png().write(to: root.appendingPathComponent("selection.png"))
    try visible.png().write(to: root.appendingPathComponent("visible.png"))
    ai.readBoard = { _ in selection }
    panel.display(tour, remote: remote)
    panel.orderFront(nil)
    try await helper.settle(panel, 400)
    ai.togglePrep()
    tour.step(.next)
    panel.display(tour, remote: remote)
    func finish(_ action: LectureAction, since start: Date) async throws {
      for _ in 0..<1200 {
        if !ai.busy && !ai.preparing { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      print("LIVE", action.rawValue, Date().timeIntervalSince(start), ai.failure ?? ai.prepError ?? "")
      try #require(!ai.busy && !ai.preparing && ai.failure == nil && ai.prepError == nil)
      try #require(ai.action == action && !ai.output.isEmpty)
      try ai.output.write(to: root.appendingPathComponent(action.rawValue + ".md"), atomically: true, encoding: .utf8)
      try await helper.settle(panel, 600)
      try helper.capture(panel, action.rawValue, environment: "ATLAS_LIVE_RESCUE_DIR")
    }
    let start = Date()
    for _ in 0..<1200 {
      if !ai.preparing { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    try #require(ai.ready, "\(ai.prepError ?? "prep timeout")")
    try helper.click(panel, x: 398, y: 62)
    try await helper.settle(panel, 120)
    try helper.click(panel, x: 391, y: 98)
    try await finish(.brief, since: start)
    for (i, action) in LectureAction.quick.enumerated() {
      if action == .check { ai.readBoard = { _ in visible } }
      let time = Date()
      try helper.click(panel, x: 188 + 69 * CGFloat(i), y: 466)
      try await finish(action, since: time)
    }
  }
}

extension LectureAITests {
  @Test func independentPolynomialCheck() {
    #expect(LecturePolynomial.verify("读到 $(2x-3)^2$ 结果 $4x^{2} - 12x + 9$") == true)
    #expect(LecturePolynomial.verify("读到 $(2x-3)^2$ 结果 $4x^2-6x+9$") == false)
    #expect(LecturePolynomial.verify("读到 $-2^2+6$ 结果 $2$") == true)
    #expect(LecturePolynomial.verify("读到 $100000000^9$ 结果 $0$") == nil)
    #expect(LecturePolynomial.verify("读到 $x/0$ 结果 $x$") == nil)
    #expect(LecturePolynomial.verify("读到 $f(x)$ 结果 $2$") == nil)
  }
}
