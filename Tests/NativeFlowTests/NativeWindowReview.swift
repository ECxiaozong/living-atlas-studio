import AppKit
import CoreText
import GRDB
import PDFKit
import SwiftUI
import Testing
import WebKit

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct NativeWindowReview {
  private func pause(_ seconds: Double = 0.2) async throws {
    try await Task.sleep(for: .seconds(seconds))
  }
  private func find<T: NSView>(_ type: T.Type, in root: NSView) -> T? {
    if let item = root as? T { return item }
    for view in root.subviews { if let item = find(type, in: view) { return item } }
    return nil
  }
  private func event(_ kind: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws
    -> NSEvent
  {
    try #require(
      NSEvent.mouseEvent(
        with: kind, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 4, clickCount: 1, pressure: 1))
  }
  private func leadPDF(_ root: URL, edition: String = "") throws -> URL {
    let url = root.appendingPathComponent("状态恢复笔记" + edition + ".pdf")
    var rect = CGRect(x: 0, y: 0, width: 580, height: 760)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &rect, nil))
    let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 18, nil)
    for index in 1...4 {
      cg.beginPDFPage(nil)
      for (y, words) in [
        (670, "状态恢复笔记" + edition + " · 第 \(index) 页"),
        (610, "Keep the query key to restore a search."),
        (550, "进程结束后，ViewModel 中的对象也随之释放。"),
      ] {
        cg.textPosition = CGPoint(x: 35, y: y)
        let attributed = NSAttributedString(
          string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        CTLineDraw(CTLineCreateWithAttributedString(attributed), cg)
      }
      cg.endPDFPage()
    }
    cg.closePDF()
    return url
  }

  @Test func canvasPDFSourceKeepsVersionAndSurvivesEntranceChanges() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root.appendingPathComponent("版本与入口"))
    let old = try store.importPDF(at: leadPDF(root))
    let doc = try store.readablePDF(old)
    let page = try #require(doc.page(at: 0))
    let sentence = "进程结束后，ViewModel 中的对象也随之释放。"
    let text = try #require(page.string) as NSString
    let hit = try #require(page.selection(for: text.range(of: sentence)))
    let anchor = try PDFAnchor.capture(hit, document: doc, versionID: old.versionID)
    let task = try store.start(question: "回到哪一句？", anchor: anchor)
    _ = try store.append("回到版本一。", to: task.id)
    _ = try store.finish(task.id, status: .completed)
    let latest = try store.importPDF(at: leadPDF(root, edition: "修订"), updating: old.id)
    #expect(try store.pdfVersions(documentID: old.id).map(\.versionID) == [latest.versionID, old.versionID])
    let initial = try store.atlasMap().entries
    let source = try #require(initial.first { $0.target == old.id })
    let question = try #require(initial.first { $0.target == task.turnID })
    let region = try store.createMapRegion(title: "恢复", frame: CGRect(x: 40, y: 30, width: 550, height: 500))
    let copyID = try store.copyMapEntrance(placementID: source.id, regionID: region)
    try store.joinMapRegion(placementID: question.id, regionID: region, x: question.x, y: question.y)
    let entries = try store.atlasMap().entries
    let from = try #require(entries.first { $0.id == question.id })
    let regions = try store.canvasRegions()
    var versions = [source.id: latest, copyID: old]
    func resolve() -> CanvasPDFSource {
      CanvasPDFSource.resolve(anchor: anchor, store: store, from: from, entries: entries,
        regions: regions, visits: [source.id], displayed: { versions[$0.id] })
    }
    #expect(resolve().entrance?.id == copyID)
    versions[source.id] = old
    #expect(resolve().entrance?.id == copyID)
    versions[source.id] = latest
    versions[copyID] = latest
    let temporary = resolve()
    #expect(temporary.entrance == nil && temporary.file?.versionID == old.versionID)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 490),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: CanvasPDFSourceSheet(source: temporary, store: store, close: {}))
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    var selected: String?
    for _ in 0..<80 {
      selected = find(PDFView.self, in: host)?.highlightedSelections?.first?.string
      if selected == sentence { break }
      try await pause(0.05)
    }
    #expect(selected == sentence)
    let whole = CanvasPDFSource.resolve(version: old.versionID, store: store, from: from,
      entries: entries, regions: regions, visits: [], displayed: { versions[$0.id] })
    #expect(whole.entrance == nil && whole.anchor == nil)
    let wholeHost = NSHostingView(rootView: CanvasPDFSourceSheet(source: whole, store: store, close: {}))
    window.contentView = wholeHost
    for _ in 0..<80 {
      if find(PDFView.self, in: wholeHost)?.document?.page(at: 0)?.string == page.string { break }
      try await pause(0.05)
    }
    let opened = try #require(find(PDFView.self, in: wholeHost))
    #expect(opened.document?.page(at: 0)?.string == page.string && opened.document?.documentURL == old.url)
    #expect(opened.highlightedSelections?.isEmpty != false && opened.currentSelection?.string == nil)
    #expect(try store.atlasMap().entries == entries)
    #expect(try store.pdfs().first?.versionID == latest.versionID)
    #expect(try store.readViewState(PDFReadingPlace.self, key: "map.pdf.temporary-source." + old.versionID) == nil)
    #expect(CanvasReturnLocation.locate(from, in: entries) == .unchanged)
    try store.moveMapEntries([from], dx: 90, dy: 10)
    #expect(try CanvasReturnLocation.locate(from, in: store.atlasMap().entries) == .moved)
    let moved = try #require(store.atlasMap().entries.first { $0.id == from.id })
    try store.removeMapEntries([moved])
    #expect(try CanvasReturnLocation.locate(from, in: store.atlasMap().entries) == .removed)
    #expect(try store.run(task.id).answer == "回到版本一。")
    try FileManager.default.removeItem(at: old.url)
    let missing = resolve()
    #expect(missing.issue != nil && missing.file == nil && missing.anchor?.quote == sentence)
  }

  @Test func movingAndZoomingRestoresTheSameObjectAndCamera() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let suite = "atlas-camera-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var ui: Session? = Session(defaults: defaults)
    let project = dir.appendingPathComponent("图版与视口")
    try ui!.open(project, creating: true)
    let document = try ui!.store!.importPDF(at: leadPDF(dir))
    ui!.openDocument(document)
    func makeWindow(_ session: Session) -> NSWindow {
      let window = NSWindow(
        contentRect: NSRect(x: 10, y: 10, width: 1200, height: 780),
        styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(rootView: Workspace().environmentObject(session))
      window.orderBack(nil)
      return window
    }
    var window: NSWindow? = makeWindow(ui!)
    try await pause(0.4)
    var after = CGPoint.zero
    var camera = CGPoint.zero
    var before = CGPoint.zero
    do {
      let board = try #require(find(SheetScroll.self, in: window!.contentView!))
      let grip = try #require(find(SheetMover.self, in: board))
      before = board.sheetFrame.origin
      let p = grip.convert(NSPoint(x: 16, y: 12), to: nil)
      let q = NSPoint(x: p.x + 94, y: p.y - 68)
      for (kind, point) in [
        (NSEvent.EventType.leftMouseDown, p), (.leftMouseDragged, q), (.leftMouseUp, q),
      ] {
        window!.sendEvent(try event(kind, at: point, in: window!))
      }
      after = board.sheetFrame.origin
      #expect(after.x > before.x + 90 && after.y > before.y + 65)
      ui!.zoomCanvas(to: 1.25)
      try await pause()
      #expect(board.magnification == 1.25)
      board.contentView.scroll(to: CGPoint(x: 45, y: 32))
      board.reflectScrolledClipView(board.contentView)
      try await pause(0.3)
      camera = board.contentView.bounds.origin
      #expect(camera.x > 40 && camera.y > 25)
    }
    window!.orderOut(nil)
    window!.contentView = nil
    window!.close()
    window = nil
    ui = nil
    try await pause(0.4)
    ui = Session(defaults: defaults)
    #expect(ui!.error.isEmpty)
    window = makeWindow(ui!)
    defer {
      window?.orderOut(nil)
      window?.contentView = nil
      window?.close()
    }
    try await pause(0.45)
    let restored = try #require(find(SheetScroll.self, in: window!.contentView!))
    #expect(restored.magnification == 1.25)
    #expect(restored.sheetFrame.origin == after)
    #expect(abs(restored.contentView.bounds.origin.x - camera.x) < 1)
    #expect(abs(restored.contentView.bounds.origin.y - camera.y) < 1)
    let row = try await ui!.store!.database.read { db in
      try String.fetchOne(
        db,
        sql: """
          SELECT json_object('command',r.command_type,'request',r.request_id,'placement',p.id,
            'before',json(o.before_json),'after',json(o.after_json),'object',p.document_id,
            'camera',json_array(v.camera_x,v.camera_y),'scale',v.zoom,'receipts',(SELECT count(*) FROM command_receipt))
          FROM command_receipt r JOIN change_operation o ON o.batch_id=r.request_id
          JOIN placement p ON p.id=o.target_id JOIN canvas_view v ON v.id=p.view_id WHERE p.document_id=?
          """, arguments: [document.id])
    }
    let result = try #require(row)
    let receipt = try #require(
      JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
    #expect(receipt["receipts"] as? Int == 1)
    #expect(receipt["command"] as? String == "MovePlacements")
    // At 125% AppKit aligns the reopened origin to the nearest backing pixel.
    let recorded = try #require(receipt["camera"] as? [Double])
    try #require(recorded.count == 2)
    let halfPixel = 0.5 / (window!.backingScaleFactor * restored.magnification)
    #expect(abs(recorded[0] - camera.x) <= halfPixel + 0.001)
    #expect(abs(recorded[1] - camera.y) <= halfPixel + 0.001)
    if let output = ProcessInfo.processInfo.environment["ATLAS_VISUAL_REVIEW"] {
      let bytes = try JSONSerialization.data(
        withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
      try bytes.write(to: URL(fileURLWithPath: output).appendingPathComponent("移动与重开.json"))
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_VISUAL_REVIEW"] != nil))
  func compareRecordedAnswerAtOriginalSize() async throws {
    struct Sample: Decodable {
      let question: String
      let answer: String
      let quote: String
      let prefixLength: Int
    }
    let output = URL(
      fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_VISUAL_REVIEW"]))
    let sample = try JSONDecoder().decode(
      Sample.self, from: Data(contentsOf: output.appendingPathComponent("实测问答.json")))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "atlas-review-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let ui = Session(defaults: defaults)
    try ui.open(root.appendingPathComponent("阅读追问实测 Atlas"), creating: true)
    let store = try #require(ui.store)
    let pdf = try store.importPDF(at: output.appendingPathComponent("进程恢复实验手册.pdf"))
    let doc = try #require(PDFDocument(url: pdf.url))
    let page = try #require(doc.page(at: 0))
    let raw = try #require(page.string) as NSString
    let selected = try #require(page.selection(for: raw.range(of: sample.quote)))
    let anchor = try PDFAnchor.capture(selected, document: doc, versionID: pdf.versionID)
    ui.docs = [pdf]
    let stopped = try store.start(question: sample.question, anchor: anchor)
    _ = try store.finish(stopped.id, status: .cancelled)
    try ui.refresh(store)
    ui.openQuestion(try store.run(stopped.id))
    let frame = NSRect(x: 0, y: 20, width: 1360, height: 900)
    let window = NSWindow(
      contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Workspace().environmentObject(ui))
    window.setFrame(frame, display: true)
    window.orderFrontRegardless()
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    let capture: (String) async throws -> Void = { name in
      try await pause(0.8)
      let content = try #require(window.contentView)
      #expect(content.bounds.size == frame.size)
      #expect(find(PDFView.self, in: content)?.highlightedSelections?.first?.string == sample.quote)
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      process.arguments = [
        "-x", "-o", "-l" + String(window.windowNumber),
        output.appendingPathComponent(name + ".png").path,
      ]
      try process.run()
      process.waitUntilExit()
      #expect(process.terminationStatus == 0)
    }
    try await capture("运行-首段前停止")
    let retry = try store.retry(stopped.id)
    let first = String(sample.answer.prefix(sample.prefixLength))
    _ = try store.append(first, to: retry.id)
    ui.active.insert(retry.id)
    try ui.refresh(store)
    ui.openQuestion(try store.run(retry.id))
    try await capture("运行-生成中")
    _ = try store.append(String(sample.answer.dropFirst(first.count)), to: retry.id)
    let completed = try store.finish(retry.id, status: .completed)
    ui.active.remove(retry.id)
    try ui.refresh(store)
    #expect(completed.answer == sample.answer)
    try await capture("运行-已完成")
  }

  @Test func composerRequestedBeforeWindowAttachmentReceivesFocusExactlyOnce() async throws {
    _ = NSApplication.shared
    let request = UUID()
    let host = NSHostingView(
      rootView: Composer(value: "来源", focusRequest: request, changed: { _ in }, send: {}))
    host.frame = CGRect(x: 0, y: 0, width: 410, height: 72)
    host.layoutSubtreeIfNeeded()
    let field = try #require(find(QuestionText.self, in: host))
    #expect(field.window == nil)
    try await pause(0.1)
    let window = NSWindow(
      contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let content = NSView(frame: host.frame)
    let other = NSTextField(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
    content.addSubview(host)
    content.addSubview(other)
    window.contentView = content
    window.initialFirstResponder = other
    window.makeFirstResponder(other)
    window.makeKeyAndOrderFront(nil)
    defer {
      window.orderOut(nil)
      window.close()
    }
    try await pause()
    #expect(window.firstResponder === field)
    #expect(window.makeFirstResponder(other))
    host.rootView = Composer(value: "来源", focusRequest: request, changed: { _ in }, send: {})
    try await pause()
    #expect(window.firstResponder !== field)
  }

  @Test func projectSwitchPreservesASaveFailureUntilItsOriginalSourceReturns() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "atlas-window-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults)
    let first = root.appendingPathComponent("项目一")
    let other = root.appendingPathComponent("项目二")
    try session.open(first, creating: true)
    let source = try leadPDF(root)
    let pdf = try session.store!.importPDF(at: source)
    let doc = try #require(PDFDocument(url: pdf.url))
    let sel = try #require(doc.findString("query key", withOptions: []).first)
    let anchor = try PDFAnchor.capture(sel, document: doc, versionID: pdf.versionID)
    try FileManager.default.removeItem(at: pdf.url)
    session.saveDraft("保留尚未写入的文字", anchor: anchor)
    #expect(session.saving == "保存失败")
    #expect(throws: (any Error).self) { try session.open(other, creating: true) }
    #expect(session.folder?.lastPathComponent == "项目一")
    #expect(session.draft == "保留尚未写入的文字")
    try FileManager.default.copyItem(at: source, to: pdf.url)
    try session.open(other, creating: true)
    try session.open(first)
    #expect(session.draft == "保留尚未写入的文字")
    #expect(session.anchor == anchor)
  }

  @Test func twoCanvasPDFEntrancesRestoreTheirOwnPlacesAfterRemountAndReopen() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("两个主题")
    let window = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 1100, height: 660),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let base = NSView(frame: window.contentRect(forFrameRect: window.frame))
    window.contentView = base
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }

    func exerciseEntrances() async throws -> [(AtlasPDF, Int, String, CGFloat)] {
      let store = try AtlasStore(directory: folder)
      let old = try store.importPDF(at: leadPDF(root))
      let latest = try store.importPDF(at: leadPDF(root, edition: "修订"), updating: old.id)
      let original = try #require(store.atlasMap().entries.first { $0.target == old.id })
      let firstRegion = try store.createMapRegion(title: "生命周期", frame: CGRect(x: 0, y: 0, width: 470, height: 480))
      let secondRegion = try store.createMapRegion(title: "恢复策略", frame: CGRect(x: 520, y: 0, width: 470, height: 480))
      try store.joinMapRegion(placementID: original.id, regionID: firstRegion, x: 24, y: 48)
      let copy = try store.copyMapEntrance(placementID: original.id, regionID: secondRegion)
      for id in [original.id, copy] {
        let entry = try #require(try store.atlasMap().entries.first { $0.id == id })
        if !entry.expanded { try store.toggleMapEntry(entry) }
      }
      try store.saveViewState([original.id: old.versionID], key: "map.pdf-versions")
      struct Camera: Codable { var x = 0, y = 0, zoom = 1, overview = false }
      try store.saveViewState(Camera(), key: "map.camera")
      let cases = [(original.id, old, 1, "query key", PDFZoomAction.zoomIn),
                   (copy, latest, 2, "ViewModel", PDFZoomAction.zoomOut)]
      var expected: [(AtlasPDF, Int, String, CGFloat)] = []
      for (placement, file, pageIndex, quote, action) in cases {
        func reader(_ request: PDFZoomRequest?) -> AnyView {
          AnyView(LivingAtlas.DocumentReader(file: file, store: store, placementID: placement,
            zoomRequest: request, selected: { _ in }, failure: { Issue.record("PDF 无法读取：\($0)") }))
        }
        let host = NSHostingView(rootView: reader(nil))
        host.frame = NSRect(x: 0, y: 0, width: 410, height: 330)
        base.addSubview(host)
        try await pause()
        let pdf = try #require(find(PDFView.self, in: host))
        let document = try #require(pdf.document), page = try #require(document.page(at: pageIndex))
        let text = try #require(page.string) as NSString
        let selection = try #require(page.selection(for: text.range(of: quote)))
        pdf.go(to: PDFDestination(page: page, at: NSPoint(x: 0, y: 680)))
        pdf.setCurrentSelection(selection, animate: false)
        let initial = pdf.scaleFactor
        let request = PDFZoomRequest(action: action, versionID: file.versionID)
        host.rootView = reader(request)
        try await pause(0.3)
        let scale = pdf.scaleFactor
        #expect(abs(scale - initial) > 0.02)
        let destination = try #require(pdf.currentDestination?.page)
        expected.append((file, pageIndex, quote, scale))
        #expect(document.index(for: destination) == pageIndex)
        host.rootView = AnyView(EmptyView())
        try await pause()
        host.rootView = reader(request)
        try await pause(0.3)
        let remounted = try #require(find(PDFView.self, in: host))
        #expect(remounted !== pdf)
        #expect(abs(remounted.scaleFactor - scale) < 0.005)
        #expect(remounted.currentSelection?.string == quote)
        host.rootView = AnyView(EmptyView())
        try await pause()
        host.removeFromSuperview()
      }
      return expected
    }
    let expected = try await exerciseEntrances()
    try await pause()
    let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let reopened = Session(defaults: defaults) { _ in nil }
    try reopened.open(folder)
    let reopenedStore = try #require(reopened.store)
    let map = NSHostingView(rootView: MapOverview(s: reopened, store: reopenedStore))
    window.contentView = map
    func pdfViews(_ view: NSView) -> [PDFView] {
      if let pdf = view as? PDFView { return [pdf] }
      return view.subviews.flatMap { pdfViews($0) }
    }
    for _ in 0..<60 {
      if pdfViews(map).filter({ $0.currentSelection != nil }).count == 2 { break }
      try await pause(0.05)
    }
    let mounted = pdfViews(map)
    #expect(mounted.count == 2)
    for (file, pageIndex, quote, scale) in expected {
      let pdf = try #require(mounted.first { $0.document?.documentURL == file.url })
      let document = try #require(pdf.document), page = try #require(pdf.currentDestination?.page)
      #expect(document.index(for: page) == pageIndex)
      #expect(pdf.currentSelection?.string == quote)
      #expect(abs(pdf.scaleFactor - scale) < 0.005)
    }
  }

  @Test func pinchingCanvasTextAndPDFHasOneOwner() async throws {
    // PDFKit can stop the command-line host's main run loop during native tracking.
    // Require a distinct exit code so an early stop cannot report a passing check.
    #if compiler(>=6.2)
    await #expect(processExitsWith: .exitCode(23)) {
      try await NativeWindowReview().verifyCanvasPinch()
      exit(23)
    }
    #else
    try await verifyCanvasPinch()
    #endif
  }

  private func verifyCanvasPinch() async throws {
    // AppKit has no public trackpad-event constructor. Dispatch the gesture phases to
    // the real window so hit testing and its recognizers participate.
    final class Pinch: NSEvent {
      var amount: CGFloat = 0, point = CGPoint.zero, testPhase: NSEvent.Phase = .began
      weak var testWindow: NSWindow?
      var testWindowNumber = 0
      override var type: NSEvent.EventType { .magnify }
      override var subtype: NSEvent.EventSubtype { .init(rawValue: 0)! }
      override var phase: NSEvent.Phase { testPhase }
      override var magnification: CGFloat { amount }
      override var locationInWindow: NSPoint { point }
      override var windowNumber: Int { testWindowNumber }
      override var window: NSWindow? { testWindow }
      override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
      override var modifierFlags: NSEvent.ModifierFlags { [] }
    }
    struct Camera: Codable, Equatable {
      var x = 0.0, y = 0.0, zoom = 1.0, overview = false
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(root.appendingPathComponent("正文捏合"), creating: true)
    let store = try #require(session.store)
    let file = try store.importPDF(at: leadPDF(root))
    let run = try store.start(question: "重开后如何找回？")
    _ = try store.append("核对上次提交时的引用。", to: run.id)
    _ = try store.finish(run.id, status: .completed)
    let body = "保留当前查询条件。"
    let item = try store.publishWriting(store.saveWritingDraft(store.createWriting(.markdown), body: body),
      blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
    let targets = [item.id, run.turnID, file.id]
    let lookupEntry: (String) throws -> MapEntry = { id in
      try #require(try store.atlasMap().entries.first { $0.target == id })
    }
    for id in targets {
      let original = try lookupEntry(id)
      try store.resizeMapEntry(original, width: 370, height: 440)
      if !original.expanded { try store.toggleMapEntry(lookupEntry(id)) }
    }
    for (index, id) in targets.enumerated() {
      let card = try lookupEntry(id)
      try store.moveMapEntries([card], dx: Double(16 + index * 400) - card.x, dy: 40 - card.y)
    }
    try store.saveViewState(Camera(), key: "map.camera")
    try session.refresh(store)
    session.docs = try store.pdfs()
    let placements = try store.atlasMap().entries
    let host = NSHostingView(rootView: MapOverview(s: session, store: store))
    let window = NSWindow(contentRect: CGRect(x: 15, y: 30, width: 1220, height: 670),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let base = NSView(frame: CGRect(x: 0, y: 0, width: 1220, height: 670))
    window.contentView = base
    host.frame = base.bounds
    base.addSubview(host)
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] {
      if let match = root as? T { return [match] }
      return root.subviews.flatMap { all(type, $0) }
    }
    var writing: WKWebView?, answer: WKWebView?
    for _ in 0..<80 {
      for web in all(WKWebView.self, host) {
        let text = try? await web.evaluateJavaScript("document.body.innerText") as? String
        if text?.contains(body) == true { writing = web }
        if text?.contains("核对上次提交时的引用。") == true { answer = web }
      }
      if writing != nil && answer != nil { break }
      try await pause(0.05)
    }
    let markdown = try #require(writing), question = try #require(answer)
    let pdf = try #require(find(PDFView.self, in: host)), surface = try #require(find(MapSurface.self, in: host))
    let camera: () throws -> Camera = { try #require(try store.readViewState(Camera.self, key: "map.camera")) }
    func pinch(_ view: NSView, deltas: [CGFloat]) async throws -> CGPoint {
      let rect = view.visibleRect
      try #require(!rect.isEmpty)
      let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
      let hit = host.hitTest(host.superview?.convert(point, from: nil) ?? point)
      try #require(hit === view || hit?.isDescendant(of: view) == true, "reader \(type(of:view)) origin \(view.convert(view.bounds, to:nil)) hit \(String(describing: hit)) point \(point)")
      // PDFKit ends a tracking loop during live magnification. Dispatch each phase
      // inside a local event loop, as in an AppKit application's event pump.
      @MainActor func dispatch(_ phase: NSEvent.Phase, amount: CGFloat) {
        let loop = RunLoop.current
        loop.perform {
          MainActor.assumeIsolated {
            let event = Pinch()
            event.testWindow = window
            event.testWindowNumber = window.windowNumber
            event.point = point
            event.testPhase = phase
            event.amount = amount
            window.sendEvent(event)
          }
        }
        loop.run(until: Date(timeIntervalSinceNow: 0.04))
      }
      let phases = [(NSEvent.Phase.began, CGFloat.zero)] + deltas.map { (.changed, $0) } + [(.ended, 0)]
      for (phase, amount) in phases { dispatch(phase, amount: amount) }
      try await pause(0.24)
      return surface.convert(point, from: nil)
    }
    pdf.autoScales = false
    pdf.scaleFactor = 0.85
    let pdfScale = pdf.scaleFactor
    for (view, delta) in [(markdown, 0.12), (question, -0.10)] {
      try #require(window.makeFirstResponder(view))
      let selection = try await view.evaluateJavaScript("""
        const r=document.createRange();r.selectNodeContents(document.querySelector('article p'));
        getSelection().removeAllRanges();getSelection().addRange(r);getSelection().toString()
        """) as? String
      try #require(selection?.isEmpty == false)
      let responder = window.firstResponder
      let before = try camera(), pivot = try await pinch(view, deltas: [delta]), after = try camera()
      try #require(abs(after.zoom - before.zoom * (1 + delta)) < 0.001)
      try #require(abs(after.x - (pivot.x + (before.x - pivot.x) * (1 + delta))) < 1)
      try #require(abs(after.y - (pivot.y + (before.y - pivot.y) * (1 + delta))) < 1)
      try #require(try await view.evaluateJavaScript("getSelection().toString()") as? String == selection)
      try #require(window.firstResponder === responder)
      try #require(abs(pdf.scaleFactor - pdfScale) < 0.001)
    }
    let editor = NSTextView(frame: NSRect(x: 10, y: 10, width: 90, height: 32))
    base.addSubview(editor)
    try #require(window.makeFirstResponder(editor))
    editor.setMarkedText("查询", selectedRange: NSRange(location: 2, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    try #require(editor.hasMarkedText())
    let beforeComposition = try camera()
    _ = try await pinch(markdown, deltas: [0.15])
    try #require(try camera() == beforeComposition)
    try #require(editor.hasMarkedText())
    editor.unmarkText()
    window.makeFirstResponder(nil)
    editor.removeFromSuperview()
    let beforePDF = try camera(), startScale = pdf.scaleFactor
    _ = try await pinch(pdf, deltas: [0.12, 0.10])
    try #require(pdf.scaleFactor > startScale * 1.05)
    try #require(try camera() == beforePDF)
    let entry = try #require(placements.first { $0.target == file.id })
    let placeKey = "map.pdf." + entry.id + "." + file.versionID
    for _ in 0..<40 {
      if let place = try store.readViewState(PDFReadingPlace.self, key: placeKey),
        place.scaleMode == .fixed, abs((place.scale ?? 0) - pdf.scaleFactor) < 0.001 { break }
      try await pause(0.05)
    }
    let saved = try #require(try store.readViewState(PDFReadingPlace.self, key: placeKey))
    try #require(saved.scaleMode == .fixed)
    try #require(abs((saved.scale ?? 0) - pdf.scaleFactor) < 0.001)
    let pinchedScale = pdf.scaleFactor
    let restored = NSHostingView(rootView: MapOverview(s: session, store: store))
    window.contentView = restored
    for _ in 0..<60 {
      if let fresh = find(PDFView.self, in: restored), abs(fresh.scaleFactor - pinchedScale) < 0.001 { break }
      try await pause(0.05)
    }
    let reopenedPDF = try #require(find(PDFView.self, in: restored))
    try #require(reopenedPDF !== pdf && abs(reopenedPDF.scaleFactor - pinchedScale) < 0.001)
    try #require(try store.atlasMap().entries == placements)
  }

  @Test func unchangedPDFZoomSkipsDestinationLookupDuringCanvasUpdates() async throws {
    final class ObservedPDF: PDFView {
      var reads = 0
      override var currentDestination: PDFDestination? {
        reads += 1
        return super.currentDestination
      }
    }
    let view = ObservedPDF(frame: .init(x: 0, y: 0, width: 400, height: 320))
    let document = PDFDocument()
    document.insert(PDFPage(), at: 0)
    view.document = document
    let coordinator = LivingAtlas.DocumentReader.Coordinator()
    coordinator.version = "current"
    let request = PDFZoomRequest(action: .zoomIn, versionID: "current")
    view.reads = 0
    coordinator.zoom(in: view)
    coordinator.zoom(in: view, forResize: true)
    coordinator.zoomCommand = PDFZoomRequest(action: .zoomIn, versionID: "historical")
    coordinator.zoom(in: view)
    coordinator.zoomCommand = request
    #expect(view.reads == 0)
    coordinator.zoom(in: view)
    #expect(view.reads > 0)
    view.reads = 0
    coordinator.zoom(in: view)
    #expect(view.reads == 0)

    // Deliver a burst of width changes in one UI turn. Count destination lookups
    // with no pages, so the measurement excludes PDFKit's own scroll restoration.
    view.document = PDFDocument()
    coordinator.view = view
    func drainWidthChanges() async {
      await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
      }
    }
    await drainWidthChanges()
    view.reads = 0
    for _ in 0..<8 { coordinator.scheduleWidthFit() }
    await drainWidthChanges()
    #expect(view.reads == 0)
    coordinator.scaleMode = .fitWidth
    for _ in 0..<8 { coordinator.scheduleWidthFit() }
    await drainWidthChanges()
    #expect(view.reads == 1)
    coordinator.scheduleWidthFit()
    coordinator.scaleMode = .fixed
    await drainWidthChanges()
    #expect(view.reads == 1)
  }

  @Test func canvasBookKeepsScaleOnResizeIncludingAfterFitWidth() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root.appendingPathComponent("PDF"))
    let file = try store.importPDF(at: leadPDF(root))
    func reader(_ command: PDFZoomAction? = nil) -> LivingAtlas.DocumentReader {
      LivingAtlas.DocumentReader(file: file, store: store, placementID: "book",
        zoomRequest: command.map { PDFZoomRequest(action: $0, versionID: file.versionID) },
        selected: { _ in }, failure: { Issue.record("\($0)") })
    }
    let window = NSWindow(contentRect: CGRect(x: 30, y: 30, width: 560, height: 440),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: reader())
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await pause(0.3)
    let pdf = try #require(find(PDFView.self, in: host))
    let initial = pdf.scaleFactor
    #expect(!pdf.autoScales && initial > 0)
    window.setContentSize(CGSize(width: 390, height: 440))
    try await pause()
    #expect(pdf.scaleFactor == initial)
    host.rootView = reader(.fitWidth)
    try await pause()
    let fitted = pdf.scaleFactor
    #expect(fitted < initial)
    window.setContentSize(CGSize(width: 620, height: 440))
    try await pause()
    #expect(pdf.scaleFactor == fitted)
  }

  @Test func pdfZoomKeepsPageAnchorSelectionAndAnotherEditorsFocus() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root.appendingPathComponent("缩放项目"))
    let file = try store.importPDF(at: leadPDF(root))
    let original = try #require(PDFDocument(url: file.url))
    let pg = try #require(original.page(at: 2))
    let body = try #require(pg.string) as NSString
    let selection = try #require(pg.selection(for: body.range(of: "query key")))
    let anchor = try PDFAnchor.capture(selection, document: original, versionID: file.versionID)
    let focusRequest = UUID()
    func reader(_ zoom: PDFZoomAction?) -> LivingAtlas.DocumentReader {
      LivingAtlas.DocumentReader(
        file: file, store: store, focus: anchor, focusRequest: focusRequest, citation: anchor,
        zoomRequest: zoom.map { PDFZoomRequest(action: $0, versionID: file.versionID) },
        selected: { _ in }, failure: { _ in })
    }
    let host = NSHostingView(rootView: reader(nil))
    let window = NSWindow(
      contentRect: NSRect(x: 20, y: 20, width: 600, height: 610), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let base = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 610))
    window.contentView = base
    host.frame = NSRect(x: 0, y: 0, width: 420, height: 610)
    base.addSubview(host)
    let other = NSTextView(frame: NSRect(x: 425, y: 0, width: 170, height: 100))
    base.addSubview(other)
    window.makeKeyAndOrderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    try await pause(0.4)
    let pdf = try #require(find(PDFView.self, in: host))
    #expect(pdf.currentSelection?.string == "query key")
    #expect(window.makeFirstResponder(other))
    let initial = pdf.scaleFactor
    let origin = try #require(pdf.currentDestination)
    host.rootView = reader(.zoomIn)
    try await pause(0.3)
    #expect(pdf.scaleFactor > initial * 1.15)
    #expect(pdf.currentDestination?.page === origin.page)
    #expect(window.firstResponder === other && pdf.currentSelection?.string == "query key")
    if let destination = pdf.currentDestination {
      #expect(abs(destination.point.y - origin.point.y) < 4)
    }
    host.rootView = reader(.zoomOut)
    try await pause(0.24)
    #expect(abs(pdf.scaleFactor - initial) < 0.02)
    host.rootView = reader(.fitWidth)
    try await pause(0.3)
    let fitted = pdf.scaleFactor
    let page = try #require(pdf.currentDestination?.page)
    let width = pdf.convert(page.bounds(for: pdf.displayBox), from: page).width
    #expect(abs(width - (pdf.documentView?.enclosingScrollView?.contentSize.width ?? 0) + 6) < 4)
    for width in [350, 390, 310] {
      host.setFrameSize(NSSize(width: width, height: 610))
      host.layoutSubtreeIfNeeded()
    }
    try await pause(0.3)
    #expect(pdf.scaleFactor < fitted)
    let finalWidth = pdf.convert(page.bounds(for: pdf.displayBox), from: page).width
    #expect(abs(finalWidth + 6 - (pdf.documentView?.enclosingScrollView?.contentSize.width ?? 0)) < 4)
    #expect(pdf.highlightedSelections?.first?.string == "query key")
    #expect(window.firstResponder === other)
    let saved = try #require(
      try store.readViewState(PDFReadingPlace.self, key: "pdf." + file.versionID))
    #expect(saved.scaleMode == .fitWidth)
  }

  @Test func wideWindowUsesTheSamePDFThroughSelectionAndReturnsToItsNewerReadingPlace() async throws
  {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "atlas-split-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let ui = Session(defaults: defaults)
    try ui.open(root.appendingPathComponent("同屏阅读"), creating: true)
    let store = try #require(ui.store)
    let old = try store.importPDF(at: leadPDF(root))
    let original = try #require(PDFDocument(url: old.url))
    let oldPage = try #require(original.page(at: 0))
    let sentence = "进程结束后，ViewModel 中的对象也随之释放。"
    let oldText = try #require(oldPage.string) as NSString
    let snippet = try #require(oldPage.selection(for: oldText.range(of: sentence)))
    let historical = try PDFAnchor.capture(snippet, document: original, versionID: old.versionID)
    let run = try store.start(question: "旧问题根据哪一版原句？", anchor: historical)
    _ = try store.append(String(repeating: "阅读回答后再回原文核对。\n\n", count: 60), to: run.id)
    let stopped = try store.finish(run.id, status: .cancelled)
    let attempt = try store.retry(stopped.id)
    _ = try store.append("第二次解释保留独立版本。", to: attempt.id)
    let retry = try store.finish(attempt.id, status: .completed)
    let latest = try store.importPDF(at: leadPDF(root, edition: "修订"), updating: old.id)
    try ui.refresh(store)
    ui.docs = try store.pdfs()
    ui.saveDraft("保留这句自己写的追问", anchor: nil)
    ui.openDocument(latest)
    let window = NSWindow(
      contentRect: NSRect(x: 40, y: 40, width: 1360, height: 900),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Workspace().environmentObject(ui))
    window.makeKeyAndOrderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    try await pause(0.45)
    let content = try #require(window.contentView)
    let reading = try #require(find(PDFView.self, in: content))
    let doc = try #require(reading.document)
    let page = try #require(doc.page(at: 2))
    reading.go(to: page)
    try await pause()
    let origin = try #require(reading.currentDestination)
    let chosenPage = try #require(origin.page)
    let chosenText = try #require(chosenPage.string) as NSString
    let select = try #require(chosenPage.selection(for: chosenText.range(of: "query key")))
    reading.setCurrentSelection(select, animate: false)
    let selected = try PDFAnchor.capture(select, document: doc, versionID: latest.versionID)
    try await pause()
    let viewport = try #require(
      reading.documentView?.enclosingScrollView?.contentView.bounds.origin)
    ui.beginQuestion(from: selected)
    try await pause(0.35)
    #expect(find(PDFView.self, in: content) === reading)
    #expect(reading.document === doc)
    #expect(reading.documentView?.enclosingScrollView?.contentView.bounds.origin == viewport)
    #expect(
      ui.shownPDF?.versionID == latest.versionID && ui.anchor == selected && ui.readingPane == .task
    )
    #expect(ui.draft == "保留这句自己写的追问")
    #expect(try store.loadDraft().anchor == selected)
    let composer = try #require(find(QuestionText.self, in: content))
    #expect(window.firstResponder === composer)
    #expect(reading.highlightedSelections?.contains(where: { $0.string == "query key" }) == true)

    ui.openQuestion(stopped)
    try await pause(0.35)
    let openedHistory = try #require(find(PDFView.self, in: content))
    #expect(openedHistory.currentSelection?.string == sentence)
    let amber = try #require(openedHistory.currentSelection?.color?.usingColorSpace(.deviceRGB))
    #expect(amber.redComponent > amber.greenComponent && amber.greenComponent > amber.blueComponent)
    #expect(
      openedHistory.highlightedSelections?.first?.color == openedHistory.currentSelection?.color)
    #expect(ui.shownPDF?.versionID == old.versionID && ui.current?.status == .cancelled)
    #expect(ui.versions.map(\.id).contains(retry.id))
    // The user explicitly compares the old answer with material in version 2.
    ui.openDocument(latest)
    try await pause(0.3)
    ui.openQuestion(retry, keepingReadingPlace: true)
    #expect(ui.shownPDF?.versionID == latest.versionID)
    ui.openQuestion(stopped, keepingReadingPlace: true)
    try await pause(0.3)
    let answer = try #require(find(WKWebView.self, in: content))
    func scrollAnswer() async throws -> Int {
      let result: Any = try await withCheckedThrowingContinuation { continuation in
        answer.callAsyncJavaScript(
          "window.scrollTo(0,140);return window.scrollY", arguments: [:], in: nil,
          in: .defaultClient
        ) { continuation.resume(with: $0) }
      }
      return result as? Int ?? 0
    }
    var answerY = 0
    for _ in 0..<30 where answerY == 0 {
      answerY = try await scrollAnswer()
      if answerY == 0 { try await pause(0.04) }
    }
    #expect(answerY > 0)
    let beforeReturn = try #require(find(PDFView.self, in: content))
    #expect(
      beforeReturn.currentDestination?.page.flatMap { beforeReturn.document?.index(for: $0) }
        == doc.index(for: chosenPage))
    // Submit bindings remain independent of navigation to a previous answer's frozen version.
    ui.follow(historical)
    try await pause(0.38)
    let historyReader = try #require(find(PDFView.self, in: content))
    #expect(ui.shownPDF?.ordinal == 1 && ui.readingPane == .source)
    #expect(historyReader.currentSelection?.string == sentence)
    let historicalDoc = try #require(historyReader.document)
    historyReader.go(to: try #require(historicalDoc.page(at: 3)))
    try await pause()
    ui.follow(historical)
    try await pause(0.25)
    #expect(historyReader.currentDestination?.page.flatMap { historicalDoc.index(for: $0) } == 0)
    ui.backToQuestion()
    try await pause(0.35)
    let destination = try #require(find(PDFView.self, in: content))
    #expect(ui.current?.id == stopped.id && ui.shownPDF?.versionID == latest.versionID)
    #expect(ui.anchor == selected && ui.draft == "保留这句自己写的追问")
    #expect(
      destination.currentDestination?.page.flatMap { destination.document?.index(for: $0) }
        == doc.index(for: chosenPage))
    ui.openQuestion(retry, keepingReadingPlace: true)
    #expect(ui.shownPDF?.versionID == latest.versionID && ui.current?.anchor == historical)
    let independent = try store.start(question: "独立问题")
    _ = try store.finish(independent.id, status: .cancelled)
    try ui.refresh(store)
    ui.openQuestion(independent)
    #expect(
      ui.current?.anchor == nil && ui.highlight == nil && ui.shownPDF?.versionID == latest.versionID
    )
    #expect(ui.draft == "保留这句自己写的追问")

    window.setContentSize(NSSize(width: 960, height: 640))
    try await pause(0.35)
    let minimumPDF = try #require(find(PDFView.self, in: content))
    let minimumComposer = try #require(find(QuestionText.self, in: content))
    #expect(minimumPDF.bounds.width >= 300 && minimumPDF.bounds.height >= 160)
    #expect(minimumComposer.bounds.width >= 260)
    let leftFrame = minimumPDF.convert(minimumPDF.bounds, to: content)
    let rightFrame = minimumComposer.convert(minimumComposer.bounds, to: content)
    #expect(leftFrame.maxX <= rightFrame.minX)
    window.setContentSize(NSSize(width: 800, height: 640))
    try await pause(0.35)
    #expect(find(PDFView.self, in: content) == nil && find(QuestionText.self, in: content) != nil)
    ui.readingPane = .source
    try await pause(0.3)
    let compact = try #require(find(PDFView.self, in: content))
    #expect(
      compact.currentDestination?.page.flatMap { compact.document?.index(for: $0) }
        == doc.index(for: chosenPage))
    #expect(find(QuestionText.self, in: content) == nil && ui.current?.id == independent.id)
    ui.readingPane = .task
    try await pause(0.3)
    #expect(
      find(PDFView.self, in: content) == nil
        && find(QuestionText.self, in: content)?.string == "保留这句自己写的追问")

    // Losing the comparison asset must not strand the user inside a historical citation.
    ui.openQuestion(stopped)
    ui.openDocument(latest)
    ui.follow(historical)
    try FileManager.default.removeItem(at: latest.url)
    ui.backToQuestion()
    #expect(ui.current?.id == stopped.id && ui.readingPane == .task && !ui.returnToQuestion)
    #expect(ui.shownPDF == nil && ui.draft == "保留这句自己写的追问")
    #expect(ui.error.contains("先前的阅读位置暂时无法恢复"))
  }

  @Test func windowDragTextSelectionProjectSwitchAndRelaunch() async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "atlas-window-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var owner: Session? = Session(defaults: defaults)
    let first = root.appendingPathComponent("原文项目")
    let second = root.appendingPathComponent("空项目")
    try owner!.open(first, creating: true)
    let pdf = try owner!.store!.importPDF(at: leadPDF(root))
    owner!.docs = [pdf]
    owner!.openDocument(pdf)
    let window = NSWindow(
      contentRect: NSRect(x: 45, y: 65, width: 960, height: 640),
      styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
    window.title = "Living Atlas 原生窗口复核"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Workspace().environmentObject(owner!))
    window.makeKeyAndOrderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
    }
    try await pause(0.45)
    do {
      let rootView = try #require(window.contentView)
      let board = try #require(find(SheetScroll.self, in: rootView))
      let grip = try #require(find(SheetMover.self, in: board))
      let viewer = try #require(find(PDFView.self, in: board))
      let doc = try #require(viewer.document)
      let page = try #require(doc.page(at: 0))
      #expect(viewer.bounds.height > 160)
      let baseline = board.sheetFrame
      let origin = grip.convert(NSPoint(x: 24, y: grip.bounds.midY), to: nil)
      window.sendEvent(try event(.leftMouseDown, at: origin, in: window))
      let destination = NSPoint(x: origin.x + 132, y: origin.y - 76)
      window.sendEvent(try event(.leftMouseDragged, at: destination, in: window))
      window.sendEvent(try event(.leftMouseUp, at: destination, in: window))
      try await pause()
      #expect(abs(board.sheetFrame.minX - baseline.minX - 132) < 2)
      #expect(abs(board.sheetFrame.minY - baseline.minY - 76) < 2)
      let saved = try #require(
        try owner!.store!.readViewState(SheetPlacement.self, key: "canvas.library"))
      #expect(abs(saved.x - board.sheetFrame.minX) < 1)
      let before = board.sheetFrame
      let text = try #require(page.string) as NSString
      let term = "query key"
      let range = text.range(of: term)
      #expect(range.location != NSNotFound)
      let selection = try #require(page.selection(for: range))
      viewer.setCurrentSelection(selection, animate: false)
      try await pause()
      let selected = try #require(viewer.currentSelection)
      #expect(selected.string == term)
      #expect(board.sheetFrame == before)
      let hit = try PDFAnchor.capture(selected, document: doc, versionID: pdf.versionID)
      let viewport = board.contentView.bounds.origin
      let inner = try #require(viewer.documentView?.enclosingScrollView)
      let insideBefore = inner.contentView.bounds.origin
      let cgWheel = try #require(
        CGEvent(
          scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -290, wheel2: 0,
          wheel3: 0))
      inner.scrollWheel(with: try #require(NSEvent(cgEvent: cgWheel)))
      try await pause()
      #expect(inner.contentView.bounds.origin != insideBefore)
      #expect(board.contentView.bounds.origin == viewport)
      viewer.go(to: try #require(doc.page(at: 2)))
      try await pause(0.35)
      #expect(board.contentView.bounds.origin == viewport)
      let place = try #require(
        try owner!.store!.readViewState(PDFReadingPlace.self, key: "pdf." + pdf.versionID))
      #expect(place.page >= 2)
      owner!.beginQuestion(from: hit)
      try await pause()
      let field = try #require(find(QuestionText.self, in: rootView))
      #expect(window.firstResponder === field)
      field.insertText("重开后继续输入", replacementRange: NSRange(location: NSNotFound, length: 0))
      field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
      field.insertText("。", replacementRange: NSRange(location: NSNotFound, length: 0))
      #expect(try owner!.store!.loadDraft().text == "重开后继续输入。")
      #expect(try owner!.store!.runs().isEmpty)
      try owner!.open(second, creating: true)
      #expect(owner!.draft.isEmpty && owner!.docs.isEmpty)
      owner!.saveDraft("另一个项目的草稿", anchor: nil)
      try owner!.open(first)
      #expect(owner!.draft == "重开后继续输入。")
      #expect(owner!.anchor == hit)
      owner!.openDocument(pdf)
      try await pause(0.35)
      let restoredViewer = try #require(find(PDFView.self, in: rootView))
      if let path = ProcessInfo.processInfo.environment["ATLAS_WINDOW_PNG"],
        let image = rootView.bitmapImageRepForCachingDisplay(in: rootView.bounds)
      {
        rootView.cacheDisplay(in: rootView.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(
          to: URL(fileURLWithPath: path))
      }
      let restoredDoc = try #require(restoredViewer.document)
      #expect(
        restoredDoc.index(for: try #require(restoredViewer.currentDestination?.page)) == place.page)
      #expect(try #require(find(SheetScroll.self, in: rootView)).sheetFrame == before)
      // Reset is exposed on the same title and also available to keyboard users.
      NotificationCenter.default.post(
        name: .atlasResetSheet, object: nil,
        userInfo: ["project": owner!.store!.workspaceID, "area": "library"])
      #expect(find(SheetScroll.self, in: rootView)?.sheetFrame.origin == NSPoint(x: 12, y: 10))
    }
    window.orderOut(nil)
    window.contentView = nil
    window.close()
    owner = nil
    try await pause(0.5)
    let relaunched = Session(defaults: defaults)
    #expect(relaunched.error.isEmpty, "\(relaunched.error)")
    #expect(relaunched.folder?.lastPathComponent == "原文项目")
    #expect(relaunched.area == .library)
    #expect(relaunched.draft == "重开后继续输入。")
    #expect(relaunched.shownPDF?.versionID == pdf.versionID)
    #expect(relaunched.anchor?.quote == "query key")
  }
}
