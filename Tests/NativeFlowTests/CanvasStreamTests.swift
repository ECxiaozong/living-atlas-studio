import AppKit
import AtlasCore
import Network
import PDFKit
import SwiftUI
import Testing
import WebKit

@testable import LivingAtlas

/// A gated HTTP response lets the window select a precise prefix before the next SSE event.
@MainActor
final class CanvasStreamReplay {
  let listener: NWListener
  var streams = [NWConnection]()
  var requests = [Data]()
  init() throws {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: params)
    listener.newConnectionHandler = { [weak self] conn in
      MainActor.assumeIsolated {
        conn.start(queue: .main)
        self?.receive(conn, data: Data())
      }
    }
    listener.start(queue: .main)
  }
  private func receive(_ conn: NWConnection, data: Data) {
    conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
      [weak self] chunk, _, done, error in
      MainActor.assumeIsolated {
        guard let self, let chunk, error == nil else {
          conn.cancel()
          return
        }
        let bytes = data + chunk
        if let split = bytes.range(of: Data("\r\n\r\n".utf8)),
          let length = String(decoding: bytes[..<split.lowerBound], as: UTF8.self)
            .lowercased().components(separatedBy: "\r\n").first(where: {
              $0.hasPrefix("content-length:")
            })
            .flatMap({ Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }),
          bytes.count - split.upperBound == length
        {
          self.streams.append(conn)
          self.requests.append(Data(bytes[split.upperBound...]))
          conn.send(
            content: Data(
              "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n".utf8
            ), completion: .idempotent)
        } else if !done {
          self.receive(conn, data: bytes)
        } else {
          conn.cancel()
        }
      }
    }
  }
  func emit(_ text: String, to index: Int, finish: Bool = false) throws {
    let json = try JSONSerialization.data(withJSONObject: [
      "choices": [["delta": ["content": text]]]
    ])
    let event =
      "data: " + String(decoding: json, as: UTF8.self) + "\n\n" + (finish ? "data: [DONE]\n\n" : "")
    streams[index].send(content: Data(event.utf8), completion: .idempotent)
  }
  func close() {
    listener.cancel()
    streams.forEach { $0.cancel() }
  }
}

@MainActor
struct CanvasStreamTests {
  private func waitFor(_ label: String, _ check: () async throws -> Bool) async throws {
    let end = Date().addingTimeInterval(10)
    while Date() < end {
      if try await check() { return }
      try await Task.sleep(for: .milliseconds(30))
    }
    throw AtlasStoreError.invalid("等待超时 · " + label)
  }
  @Test func streamErrorsDistinguishEmptyAnswersAndServiceFailures() async throws {
    let replay = try CanvasStreamReplay()
    defer { replay.close() }
    try await waitFor("本机 SSE 回放就绪") { (replay.listener.port?.rawValue ?? 0) > 0 }
    let port = try #require(replay.listener.port)
    let profile = try ProviderProfile(address: "http://127.0.0.1:\(port.rawValue)", model: "fixture")
    let frames: [(String, ServiceError)] = [
      ("[DONE]", .emptyAnswer),
      (#"{"choices":[{"delta":{},"finish_reason":"length"}]}"# + "\n\ndata: [DONE]", .truncated),
      (#"{"error":{"code":"insufficient_balance"}}"#, .streamQuota),
      (#"{"error":{"type":"authentication_error"}}"#, .streamAuth),
      (#"{"error":{"code":"rate_limit_exceeded"}}"#, .streamRateLimit),
      (#"{"error":{"message":"原始请求材料"}}"#, .streamError),
    ]
    for (index, frame) in frames.enumerated() {
      let task = Task {
        try await profile.stream(question: "项目测试", quote: nil, key: nil) { _ in
          Issue.record("错误帧被当作回答正文")
        }
      }
      defer { task.cancel() }
      try await waitFor("收到第 \(index+1) 个回放请求") { replay.streams.count > index }
      replay.streams[index].send(content: Data(("data: " + frame.0 + "\n\n").utf8), completion: .idempotent)
      do {
        try await task.value
        Issue.record("错误帧结束后应报告失败")
      } catch let error as ServiceError {
        #expect(error.localizedDescription == frame.1.localizedDescription)
      }
    }
  }

  private func descendants<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
    (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0, of: type) }
  }
  private func capture(_ window: NSWindow, to file: URL) async throws {
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(350))
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = [
      "-x", "-o", "-l" + String(window.windowNumber),
      file.path,
    ]
    try shot.run()
    shot.waitUntilExit()
    try #require(shot.terminationStatus == 0)
  }

  @Test func reopenedCanvasAnswersKeepTheirOwnParagraphSelectionAndSourceVersion() async throws {
    let id = UUID().uuidString
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
    let defaults = try #require(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id); try? FileManager.default.removeItem(at: folder) }
    let line = "🗺️ 先保存 **查询条件**，重建后再取结果。"
    struct Camera: Codable, Equatable { var x = 0.0, y = 0.0, zoom = 1.0, overview = false }
    let entries: [MapEntry], oldTop: Double, newTop: Double, primaryID: String, firstRunID: String
    let window = NSWindow(contentRect: CGRect(x: 20, y: 30, width: 1180, height: 720),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func js(_ web: WKWebView, _ script: String, _ args: [String: Any] = [:]) async throws -> Any? {
      try await web.callAsyncJavaScript(script, arguments: args, in: nil, contentWorld: .defaultClient)
    }
    func reader(_ title: String) async throws -> WKWebView {
      var found: WKWebView?
      try await waitFor(title) {
        guard let host = window.contentView else { return false }
        for web in descendants(host, of: WKWebView.self) {
          if try await js(web, "return document.querySelector('article > p')?.textContent") as? String == title {
            found = web; return true
          }
        }
        return false
      }
      return try #require(found)
    }
    let select = """
      const p=document.querySelector('article').children[i], n=p.querySelector('strong').firstChild;
      p.scrollIntoView({block:'center'}); getSelection().setBaseAndExtent(n,n.length,n,0);
      return p.getBoundingClientRect().top;
      """
    let reading = """
      const p=document.querySelector('article').children[i], n=p.querySelector('strong').firstChild,s=getSelection();
      return s.anchorNode===n && s.focusNode===n && s.anchorOffset===n.length && s.focusOffset===0 &&
        s.toString()==='查询条件' && Math.abs(p.getBoundingClientRect().top-top)<3;
      """
    weak var originalStore: AtlasStore?
    do {
      let session = Session(defaults: defaults) { _ in nil }
      try session.open(folder, creating: true)
      let store = try #require(session.store)
      let paragraphs = Array(repeating: line, count: 70).joined(separator: "\n\n")
      let first = try store.start(question: "进程重建后恢复什么？")
      try store.append("首次解释\n\n" + paragraphs, to: first.id)
      let v1 = try store.finish(first.id, status: .cancelled)
      let retry = try store.retry(first.id)
      try store.append("重试解释\n\n" + paragraphs, to: retry.id)
      let v2 = try store.finish(retry.id, status: .completed)
      let primary = try #require(store.atlasMap().entries.first { $0.target == first.turnID })
      let region = try store.createMapRegion(title: "对照回答", frame: .init(x: 520, y: 10, width: 510, height: 550))
      let copy = try store.copyMapEntrance(placementID: primary.id, regionID: region)
      func entry(_ id: String) throws -> MapEntry { try #require(try store.atlasMap().entries.first { $0.id == id }) }
      for (id, x) in [(primary.id, 12.0), (copy, 544.0)] {
        let original = try entry(id)
        try store.moveMapEntries([original], dx: x-original.x, dy: 60-original.y)
        if !original.expanded { try store.toggleMapEntry(entry(id)) }
        try store.resizeMapEntry(entry(id), width: 460, height: 420)
      }
      entries = try store.atlasMap().entries
      try store.saveViewState([primary.id: v1.id], key: "map.shown-runs")
      try store.saveViewState(Camera(), key: "map.camera")
      try session.refresh(store)
      originalStore = store
      primaryID = primary.id
      firstRunID = v1.id
      window.contentView = NSHostingView(rootView: MapOverview(s: session, store: store))
      window.makeKeyAndOrderFront(nil)
      let left = try await reader("首次解释"), right = try await reader("重试解释")
      oldTop = try #require(try await js(left, select, ["i": 41]) as? Double)
      newTop = try #require(try await js(right, select, ["i": 16]) as? Double)
      for (id, run, index) in [(primary.id, v1, 41), (copy, v2, 16)] {
        try await waitFor("入口的滚动与选句写入数据库") {
          let place = try store.readViewState(CanvasAnswerReading.Place.self, key: "map.answer-place." + id + "." + run.id)
          return place?.range?.start.block == index && (place?.scroll?.block ?? 0) > 0
        }
      }
      window.contentView = nil
    }
    try await waitFor("关闭项目并释放写入锁") { originalStore == nil }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(folder)
    let reopened = try #require(session.store)
    window.contentView = NSHostingView(rootView: MapOverview(s: session, store: reopened))
    let oldAnswer = try await reader("首次解释"), newAnswer = try await reader("重试解释")
    try await waitFor("版本 1 重复原句和阅读段落恢复") { try await js(oldAnswer, reading, ["i": 41, "top": oldTop]) as? Bool == true }
    try await waitFor("版本 2 的独立选句与阅读位置恢复") { try await js(newAnswer, reading, ["i": 16, "top": newTop]) as? Bool == true }
    if let path = ProcessInfo.processInfo.environment["ATLAS_ANSWER_PLACE_REVIEW"] {
      try await capture(window, to: URL(fileURLWithPath: path))
    }
    _ = try await js(oldAnswer, "document.getElementById('ask-fragment').click()")
    try await waitFor("旧版选句追问草稿") { try reopened.canvasDrafts().first?.quote == "查询条件" }
    let draft = try #require(try reopened.canvasDrafts().first)
    #expect(draft.sourcePlacementID == primaryID)
    let source = try #require(try reopened.canvasAnswerExcerpt(reference: draft.referenceID ?? ""))
    #expect(source.runID == firstRunID)
    #expect(source.start == ("首次解释\n\n" + String(repeating: line + "\n\n", count: 40) + "🗺️ 先保存 **").unicodeScalars.count)
    #expect(try reopened.atlasMap().entries == entries)
    let camera = try #require(try reopened.readViewState(Camera.self, key: "map.camera"))
    let origin = CGPoint(x: camera.x + draft.x*camera.zoom, y: camera.y + draft.y*camera.zoom)
    let viewport = CGRect(origin: .zero, size: try #require(window.contentView).bounds.size)
    #expect(viewport.contains(origin))
  }

  @Test func streamSelectTwiceStopRetryAndReadFrozenVersion() async throws {
    let defaultsID = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: defaultsID))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(defaultsID)
    defer {
      defaults.removePersistentDomain(forName: defaultsID)
      try? FileManager.default.removeItem(at: dir)
    }
    let replay = try CanvasStreamReplay()
    defer { replay.close() }
    try await waitFor("回放端口") { (replay.listener.port?.rawValue ?? 0) > 0 }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(dir, creating: true)
    let store = try #require(session.store)
    let profile = try ProviderProfile(
      address: "http://127.0.0.1:" + String(try #require(replay.listener.port).rawValue),
      model: "canvas-test-replay")
    try session.saveProfile(profile)
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let pdf = try store.importPDF(
      at: project.appendingPathComponent("验证/原文与当前追问/同内容复评/进程恢复实验手册.pdf"))
    session.docs = try store.pdfs()
    let region = try store.createMapRegion(
      title: "进程与状态", frame: CGRect(x: 12, y: 8, width: 1700, height: 900))
    let pdfEntry = try #require(store.atlasMap().entries.first { $0.target == pdf.id })
    try store.joinMapRegion(placementID: pdfEntry.id, regionID: region, x: 42, y: 84)
    try store.toggleMapEntry(try #require(store.atlasMap().entries.first { $0.id == pdfEntry.id }))
    let parentDraft = try store.editCanvasQuestion(
      store.beginCanvasQuestion(x: 484, y: 84, regionID: region), text: "搜索页面的状态应该怎样恢复？")
    session.send(canvas: parentDraft)
    try await waitFor("父问题 HTTP 请求") { replay.streams.count == 1 }
    let parent = try #require(session.runs.first)
    let original = try #require(store.atlasMap().entries.first { $0.target == parent.turnID })
    #expect(original.readingHeight == nil)
    let alternate = try store.start(question: "只旋转屏幕时呢？")
    _ = try store.append("旋转前后的状态由作用域决定。", to: alternate.id)
    _ = try store.finish(alternate.id, status: .completed)
    let neighbour = try #require(store.atlasMap().entries.first { $0.target == alternate.turnID })
    try store.joinMapRegion(placementID: neighbour.id, regionID: region, x: 636, y: 520)
    if !neighbour.expanded {
      try store.toggleMapEntry(
        try #require(store.atlasMap().entries.first { $0.id == neighbour.id }))
    }
    try session.refresh(store)
    struct Camera: Codable, Equatable {
      var x, y, zoom: Double
      var overview: Bool
    }
    let originalCamera = Camera(x: 22, y: 24, zoom: 0.82, overview: false)
    try store.saveViewState(originalCamera, key: "map.camera")
    let previous = try store.atlasMap().entries
    let host = NSHostingView(
      rootView: MapOverview(s: session, store: store).background { MapGround() })
    let window = NSWindow(
      contentRect: .init(x: 20, y: 20, width: 1290, height: 790), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    var source: WKWebView?
    let repeated = "请重新查询结果。"
    let first = "进程结束后，ViewModel 中的对象也随之释放。"
    let prefix = "# 阅读状态恢复笔记\r\n\r\n" + first + "\r\n\r\n" + repeated + "\r\n\r\n" + repeated
    let suffix = "\r\n\r\n" + repeated
    try replay.emit(String(prefix.dropLast(suffix.count)), to: 0)
    try await waitFor("真实 WebKit 显示起始段落") {
      for web in descendants(host, of: WKWebView.self) {
        if (try? await web.callAsyncJavaScript(
          "return document.querySelector('article')?.innerText.includes(phrase)",
          arguments: ["phrase": first], in: nil, contentWorld: .defaultClient)) as? Bool == true
        {
          source = web
          return true
        }
      }
      return false
    }
    let web = try #require(source)
    var selectedNeighbour: WKWebView?
    let neighbourText = "旋转前后的状态由作用域决定。"
    try await waitFor("完成态邻居的真实选区") {
      for other in descendants(host, of: WKWebView.self) where other !== web {
        let selected = try? await other.callAsyncJavaScript(
          """
          const paragraph = document.querySelector('article p');
          if (paragraph?.textContent !== quote) return false;
          const node=paragraph.firstChild;
          getSelection().setBaseAndExtent(node,0,node,node.length);
          document.dispatchEvent(new Event("selectionchange"));
          return true;
          """, arguments: ["quote": neighbourText], in: nil, contentWorld: .defaultClient)
        if selected as? Bool == true {
          selectedNeighbour = other
          return true
        }
      }
      return false
    }
    let other = try #require(selectedNeighbour)
    let surface = try #require(descendants(host, of: MapSurface.self).first)
    func pan(_ dx: Int32, _ dy: Int32) throws {
      let input = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
      input.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
      surface.scrollWheel(with: try #require(NSEvent(cgEvent: input)))
    }
    try pan(-4000, 0)
    try await waitFor("平移至两个回答均完全离屏") {
      (try store.readViewState(Camera.self, key: "map.camera")?.x ?? 0) < -2000
    }
    #expect(descendants(host, of: WKWebView.self).contains { $0 === web })
    #expect(descendants(host, of: WKWebView.self).contains { $0 === other })
    try replay.emit(suffix, to: 0)
    try await waitFor("离屏的同一 WebKit 仍接收流式正文") {
      try await web.callAsyncJavaScript(
        "return document.querySelectorAll('article p').length === 3",
        arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool == true
    }
    try pan(4000, 0)
    try await waitFor("返回原画布视角") {
      guard let camera = try store.readViewState(Camera.self, key: "map.camera") else {
        return false
      }
      return abs(camera.x - originalCamera.x) < 0.01
    }
    #expect(
      try await other.callAsyncJavaScript(
        "return getSelection().toString()", arguments: [:],
        in: nil, contentWorld: .defaultClient) as? String == neighbourText)
    _ = try await other.callAsyncJavaScript(
      "getSelection().removeAllRanges();return true", arguments: [:],
      in: nil, contentWorld: .defaultClient)
    let pdfView = try #require(descendants(host, of: PDFView.self).first)
    let shortFrame = web.convert(web.bounds, to: host)
    #expect(!shortFrame.intersects(other.convert(other.bounds, to: host)))
    let document = try #require(pdfView.document)
    let pdfPage = try #require(document.page(at: 1))
    pdfView.go(to: pdfPage)
    let placeKey = "map.pdf." + pdfEntry.id + "." + pdf.versionID
    try await waitFor("记住该入口的第二页") {
      NotificationCenter.default.post(name: .atlasSavePDFPlace, object: store)
      return try store.readViewState(PDFReadingPlace.self, key: placeKey)?.page == 1
    }
    func js(_ code: String, _ args: [String: Any] = [:]) async throws -> Any? {
      try await web.callAsyncJavaScript(
        code, arguments: args, in: nil, contentWorld: .defaultClient)
    }
    func select(_ sentence: String, last: Bool = false) async throws {
      let selected = try await js(
        """
        const blocks=[...document.querySelectorAll('article p')].filter(p=>p.textContent===quote);
        const node=blocks[last?blocks.length-1:0]?.firstChild;
        if(!node)return false;
        getSelection().setBaseAndExtent(node,0,node,node.length);
        document.dispatchEvent(new Event("selectionchange"));
        document.querySelector('#ask-fragment').click();
        return getSelection().toString()===quote;
        """, ["last": last, "quote": sentence])
      #expect(selected as? Bool == true)
      try await waitFor("原位输入器冻结所选句") { try store.canvasDrafts().contains { $0.quote == sentence } }
    }
    func submit(_ sentence: String, question: String) async throws -> AtlasRun {
      try await waitFor("原生问题输入框") { !descendants(host, of: QuestionText.self).isEmpty }
      let input = try #require(descendants(host, of: QuestionText.self).first)
      input.string = question
      input.didChangeText()
      try await waitFor("输入器保存草稿") {
        try store.canvasDrafts().contains { $0.quote == sentence && $0.text == question }
      }
      input.submit?()
      try await waitFor("画布提交及独立入口") {
        session.runs.contains { $0.question == question }
          && (try? store.canvasDrafts().isEmpty) == true
      }
      return try #require(session.runs.first { $0.question == question })
    }
    try await select(first)
    let frozenA = try #require(store.canvasDrafts().first)
    try await Task.sleep(for: .milliseconds(420))
    let draftCamera = try #require(try store.readViewState(Camera.self, key: "map.camera"))
    host.layoutSubtreeIfNeeded()
    let pdfFrame = pdfView.convert(pdfView.bounds, to: host)
    let neighbourFrame = other.convert(other.bounds, to: host)
    #expect(frozenA.regionID == region)
    let topics = ["查询词", "筛选条件", "排序方式", "滚动位置", "草稿输入", "页面状态", "返回路径", "数据版本", "缓存范围", "加载状态"]
    let prose = topics.enumerated().map { i, topic in
      "核对第" + String(i + 1) + "项「" + topic
        + "」。在用户已经提交搜索时，先读回当时保存的条件，再由仓库重新加载结果。只有草稿时，应该保留编辑位置，等待用户决定是否发起新的请求。"
    }.joined(separator: "\n\n")
    let table = "\n\n| 状态 | 恢复方式 |\n|---|---|\n| 搜索词 | 保存条件 |\n| 结果列表 | 重新读取 |"
    let code =
      "\n\n```kotlin\nval query = savedStateHandle.get<String>(\"query\")\nval rows = repository.search(query.orEmpty())\n```"
    let formula = "\n\n当请求依次完成时，累计条目数为 $N=\\sum_{i=1}^{k} n_i$。"
    let tail = table + code + formula + "\n\n" + prose
    #expect((800...1200).contains((prefix + tail).count))
    for part in [table, code, formula, "\n\n" + prose] { try replay.emit(part, to: 0) }
    try await waitFor("长回答排版、自然长高") {
      guard
        (try? await js(
          "return !!document.querySelector('table') && !!document.querySelector('pre code') && !!document.querySelector('math') && document.querySelector('article').innerText.includes('核对第10项')"
        )) as? Bool == true
      else { return false }
      return web.bounds.height > shortFrame.height + 450
    }
    #expect(try await js("return getSelection().toString()") as? String == first)
    #expect(pdfView.convert(pdfView.bounds, to: host) == pdfFrame)
    #expect(pdfView.currentPage === pdfPage)
    #expect(try store.readViewState(Camera.self, key: "map.camera") == draftCamera)
    let evidenceDir = ProcessInfo.processInfo.environment["ATLAS_CANVAS_STREAM_REVIEW"].map {
      URL(fileURLWithPath: $0)
    }
    if let evidenceDir {
      try FileManager.default.createDirectory(at: evidenceDir, withIntermediateDirectories: true)
      try await capture(window, to: evidenceDir.appendingPathComponent("生成中原位追问.png"))
    }
    let tallFrame = web.convert(web.bounds, to: host)
    try await waitFor("流式长高后的邻卡完成避让") {
      !web.convert(web.bounds, to: host).intersects(other.convert(other.bounds, to: host))
    }
    let movedFrame = other.convert(other.bounds, to: host)
    try #require(tallFrame.intersects(neighbourFrame))
    #expect(!tallFrame.intersects(movedFrame))
    #expect(movedFrame != neighbourFrame)
    let hitPoint = CGPoint(x: max(1, tallFrame.minX + 14), y: min(host.bounds.height - 20, tallFrame.midY))
    let hit = host.hitTest(host.convert(hitPoint, to: host.superview))
    let hitActiveAnswer = hit === web || hit?.isDescendant(of: web) == true
    try #require(hitActiveAnswer)
    let a = try await submit(first, question: "哪些东西会随进程释放？")
    try await waitFor("第一条分支 HTTP 请求") { replay.streams.count == 2 }
    try replay.emit("先保存用户已经输入的条件。", to: 1, finish: true)
    try await waitFor("第一条分支完成") { session.runs.first { $0.id == a.id }?.status == .completed }
    try await select(repeated, last: true)
    let b = try await submit(repeated, question: "第二次出现的这条建议在什么条件下有效？")
    try await waitFor("第二条分支 HTTP 请求") { replay.streams.count == 3 }
    try replay.emit("正在核对第二处条件。", to: 2)
    try await waitFor("一段输出") { session.runs.first { $0.id == b.id }?.answer == "正在核对第二处条件。" }
    session.stop(b)
    try replay.emit("迟到片段", to: 2, finish: true)
    session.send(retry: b, onMap: true)
    session.send(retry: b, onMap: true)
    try await waitFor("独立重试 HTTP 请求") { replay.streams.count == 4 }
    try replay.emit("重新运行后只保留本次条件分析。", to: 3, finish: true)
    try replay.emit("以上为恢复顺序。", to: 0, finish: true)
    try await waitFor("所有运行封存") { session.active.isEmpty }
    let old = try store.run(b.id)
    #expect(old.status == .cancelled && old.answer == "正在核对第二处条件。")
    let retry = try #require(session.runs.first { $0.retryOf == b.id })
    #expect(
      retry.status == .completed && retry.turnID == b.turnID && retry.answer == "重新运行后只保留本次条件分析。")
    let selectedA = try #require(try store.parentExcerpt(of: a))
    let selectedB = try #require(try store.parentExcerpt(of: b))
    #expect(selectedA.body == prefix && selectedA.quote == first)
    #expect(
      selectedB.quote == repeated
        && selectedB.start == prefix.unicodeScalars.count - repeated.unicodeScalars.count)
    #expect(selectedA.body != selectedB.body)
    #expect(try store.parentExcerpt(of: retry) == selectedB)
    let map = try store.atlasMap()
    #expect(previous.filter { $0.id != neighbour.id }.allSatisfy { map.entries.contains($0) })
    #expect(map.entries.first { $0.id == neighbour.id } != previous.first { $0.id == neighbour.id })
    #expect(
      map.edges.filter { $0.history && $0.from == parent.turnID }.map(\.to).sorted()
        == [a.turnID, b.turnID].sorted())
    let children = map.entries.filter { $0.target == a.turnID || $0.target == b.turnID }
    try #require(children.count == 2)
    #expect(children.allSatisfy { $0.regionID == region })
    #expect(children[0].y != children[1].y || children[0].x != children[1].x)
    let parentEntry = try #require(map.entries.first { $0.target == parent.turnID })
    // An explicit vertical wheel over a natural answer moves the world camera.
    let answerReader = try #require(web.navigationDelegate as? AnswerReader.Coordinator)
    func verticalScrollIsLocal() -> Bool {
      answerReader.scrollsInside(web, at: web.convert(CGPoint.zero, to: nil), dx: 0, dy: -36)
    }
    try await Task.sleep(for: .milliseconds(420))
    let beforeWheel = try #require(try store.readViewState(Camera.self, key: "map.camera"))
    try await waitFor("回答已发布滚动边界") { answerReader.wheelLayoutReady && !verticalScrollIsLocal() }
    try pan(0, -36)
    try await waitFor("自然高度正文的纵向输入归画布") {
      guard let changed = try store.readViewState(Camera.self, key: "map.camera") else {
        return false
      }
      return abs(changed.y - (beforeWheel.y - 36)) < 0.01
    }
    try pan(0, 36)
    try await waitFor("平移回到初始读位") {
      try store.readViewState(Camera.self, key: "map.camera") == beforeWheel
    }
    try store.resizeMapEntry(parentEntry, width: 400, height: 340)
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    try await waitFor("同一原生阅读器切为固定窗") {
      guard web.bounds.height < tallFrame.height / 2 else { return false }
      return (try await js("return document.documentElement.style.overflowY")) as? String == ""
    }
    // WebKit can restore a selection near the foot of the answer after the resize.
    // Confirm downward wheel routing from the top of the fixed reader.
    do {
      try await waitFor("定高长回答保留内部滚动") {
        let overflow = try await js("""
          window.scrollTo(0, 0);
          const page = document.scrollingElement;
          return page.scrollTop === 0 && page.scrollHeight > page.clientHeight + 1;
          """)
        return overflow as? Bool == true && verticalScrollIsLocal()
      }
    } catch {
      let metrics = try await js("return [scrollY, innerHeight, document.scrollingElement.clientHeight, document.scrollingElement.scrollHeight, document.querySelector('article').clientHeight]")
      throw AtlasStoreError.invalid("\(error.localizedDescription) · viewport \(web.bounds) DOM \(String(describing: metrics))")
    }
    let inner = try await js("window.scrollTo(0,140);return scrollY")
    #expect((inner as? Double ?? 0) > 0)
    #expect(try store.readViewState(Camera.self, key: "map.camera") == beforeWheel)
    try store.growMapAnswer(
      try #require(try store.atlasMap().entries.first { $0.id == parentEntry.id }))
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    try await waitFor("同一回答恢复自然长高") { web.bounds.height > shortFrame.height + 450 }
    // The reader may be evicted after navigating to a branch. Its versioned
    // location must survive remounting even when PDFKit creates a new document.
    #expect(try store.readViewState(PDFReadingPlace.self, key: placeKey)?.page == 1)
    let reopened = NSHostingView(rootView: AnyView(DocumentReader(
      file: pdf, store: store, placementID: pdfEntry.id, focus: nil,
      selected: { _ in }, failure: { Issue.record(Comment(rawValue: $0)) })))
    let review = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
    review.isReleasedWhenClosed = false
    review.contentView = reopened
    review.orderBack(nil)
    defer { review.orderOut(nil); review.contentView = nil; review.close() }
    try await waitFor("重新打开同一入口仍读第二页") {
      guard let reader = descendants(reopened, of: PDFView.self).first,
        let page = reader.currentPage else { return false }
      return reader.document?.index(for: page) == 1
    }
    let restoredPDF = try #require(descendants(reopened, of: PDFView.self).first)
    reopened.rootView = AnyView(EmptyView())
    try await waitFor("阅读器在测试库关闭前保存并释放") { restoredPDF.document == nil }
    let sentIDs = [parent.id, a.id, b.id, retry.id]
    let frozen = try sentIDs.map { try store.frozenBody(for: $0) }
    #expect(replay.requests == frozen)
    #expect(try store.readViewState(Camera.self, key: "map.camera") == beforeWheel)
    if let evidenceDir {
      let record: [String: Any] = [
        "source": "受控 HTTP SSE 回放，经原生 MapOverview、WebKit 和 Session",
        "parentRun": parent.id, "parentStreamingCharacters": (prefix + tail).count,
        "parentShortHeight": shortFrame.height, "parentLongHeight": tallFrame.height,
        "overlapAreaPoints": tallFrame.intersection(movedFrame).width * tallFrame.intersection(movedFrame).height,
        "neighbourWasNudged": movedFrame != neighbourFrame, "hitActiveAnswer": hitActiveAnswer,
        "firstQuote": first, "firstScalarOffset": selectedA.start,
        "firstFrozenVersion": try #require(a.parentVersionID),
        "secondQuote": repeated, "secondScalarOffset": selectedB.start,
        "secondFrozenVersion": try #require(b.parentVersionID),
        "answerA": a.turnID, "answerB": b.turnID, "interruptedRun": old.id, "retryRun": retry.id,
        "stoppedBody": old.answer, "retryBody": retry.answer, "sourceRegion": region,
        "unchangedPriorPlacements": previous.count,
        "requests": replay.requests.count,
        "camera": [beforeWheel.x, beforeWheel.y, beforeWheel.zoom],
        "PDFVersion": pdf.versionID,
        "childPlacements": children.map { ["id": $0.id, "x": $0.x, "y": $0.y] as [String: Any] },
      ]
      try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
        .write(to: evidenceDir.appendingPathComponent("流式分支运行.json"))
    }
  }
  @Test func switchWorkspaceWhileCanvasRunIsStreaming() async throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defer {
      defaults.removePersistentDomain(forName: name)
      try? FileManager.default.removeItem(at: root)
    }
    let replay = try CanvasStreamReplay()
    defer { replay.close() }
    try await waitFor("回放端口") { (replay.listener.port?.rawValue ?? 0) > 0 }
    let session = Session(defaults: defaults) { _ in nil }
    let origin = root.appendingPathComponent("原画布")
    try session.open(origin, creating: true)
    let store = try #require(session.store)
    try session.saveProfile(
      ProviderProfile(
        address: "http://127.0.0.1:" + String(try #require(replay.listener.port).rawValue),
        model: "canvas-test-replay"))
    let draft = try store.editCanvasQuestion(
      store.beginCanvasQuestion(x: -40, y: 16), text: "从这里开始")
    session.send(canvas: draft)
    let run = try #require(session.runs.first)
    let started = try #require(try store.atlasMap().entries.first)
    try session.open(root.appendingPathComponent("另一张画布"), creating: true)
    let second = try #require(session.store)
    try await waitFor("发往原运行的 HTTP 请求") { replay.streams.count == 1 }
    try replay.emit("切换后才到达的内容", to: 0, finish: true)
    try await waitFor("后台输出封存") { session.active.isEmpty }
    #expect(session.runs.isEmpty && session.store === second)
    #expect(try second.atlasMap().entries.isEmpty)
    try session.open(origin)
    #expect(session.runs.first?.id == run.id && session.runs.first?.answer == "切换后才到达的内容")
    #expect(try store.atlasMap().entries == [started])
  }

}
