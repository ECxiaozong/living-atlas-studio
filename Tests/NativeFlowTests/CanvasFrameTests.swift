import AppKit
import GRDB
@testable import AtlasCore
import CoreMedia
import PDFKit
import QuartzCore
import ScreenCaptureKit
import SwiftUI
import Testing
import WebKit
@testable import LivingAtlas

private func hostSeconds(_ ticks: UInt64) -> Double {
  CMTimeGetSeconds(CMClockMakeHostTimeFromSystemUnits(ticks))
}

/// Send the input from inside this window's refresh callback. Preserve elapsed motion
/// if a callback is missed, so a slow reader cannot make the test path shorter.
@MainActor private final class DisplayGesture: NSObject {
  private var onTick: ((CADisplayLink) -> Void)?
  @objc private func tick(_ display: CADisplayLink) { onTick?(display) }

  func play(in view: NSView, steps: Int, deliver: @escaping (Int, Double) throws -> Void) async throws {
    let display = view.displayLink(target: self, selector: #selector(tick(_:)))
    display.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
    defer { display.invalidate(); onTick = nil }
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      var firstTarget: Double?
      var previousStep = 0
      let timeout = DispatchWorkItem { [weak self] in
        guard let self, self.onTick != nil else { return }
        self.onTick = nil
        continuation.resume(throwing: AtlasStoreError.invalid("等待窗口刷新回调超时"))
      }
      onTick = { [weak self] link in
        let target = link.targetTimestamp
        if firstTarget == nil { firstTarget = target }
        let step = min(steps, 1 + Int(((target - (firstTarget ?? target)) * 60).rounded()))
        guard step > previousStep else { return }
        do {
          try deliver(step, target)
          previousStep = step
          guard step == steps else { return }
          self?.onTick = nil
          timeout.cancel()
          continuation.resume()
        } catch {
          self?.onTick = nil
          timeout.cancel()
          continuation.resume(throwing: error)
        }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: timeout)
      display.add(to: .main, forMode: .common)
    }
  }
}

private final class FrameTimes: NSObject, SCStreamOutput {
  struct Sample { let time: Double, x: Int, y: Int }
  private let lock = NSLock()
  private var samples: [Sample] = []
  private let recordCompleteFrames: Bool
  private var completeFrames: [Double] = []
  private var unchangedMarkers: [Double] = []
  private var unreadableMarkers: [Double] = []
  // Only this window is captured; the serial capture queue owns the last pixel location.
  private var lastPixel: (Int, Int)?
  init(recordCompleteFrames: Bool) { self.recordCompleteFrames = recordCompleteFrames }

  func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .screen,
      let records = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let info = records.first, info[.status] as? Int == SCFrameStatus.complete.rawValue,
      let ticks = info[.displayTime] as? UInt64, let image = sample.imageBuffer else { return }
    if recordCompleteFrames { lock.withLock { completeFrames.append(hostSeconds(ticks)) } }
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    guard let data = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return }
    let stride = CVPixelBufferGetBytesPerRow(image)
    let width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image)
    func green(_ x: Int, _ y: Int) -> Bool {
      let i = y * stride + 4 * x
      // A non-focused paper blends with the map. Its green marker keeps its shape and
      // hue even when the compositor lifts both red and blue towards the paper colour.
      let g = Int(data[i + 1])
      return g > 175 && g - max(Int(data[i]), Int(data[i + 2])) > 70
    }
    func locate(_ xs: Range<Int>, _ ys: Range<Int>) -> (Int, Int)? {
      for y in Swift.stride(from: ys.lowerBound, to: ys.upperBound, by: 3) {
        for x in Swift.stride(from: xs.lowerBound, to: xs.upperBound, by: 3) where green(x,y) {
          var left = x, top = y
          while left > 0 && green(left - 1, y) { left -= 1 }
          while top > 0 && green(x, top - 1) { top -= 1 }
          guard left + 6 < width, top + 6 < height,
                green(left + 3, top + 3), green(left + 6, top + 3),
                green(left + 3, top + 6), green(left + 6, top + 6) else { continue }
          return (left, top)
        }
      }
      return nil
    }
    var point: (Int, Int)?
    if let (x,y) = lastPixel {
      point = locate(max(0,x-55)..<min(width,x+55), max(0,y-55)..<min(height,y+55))
    }
    guard let (x,y) = point ?? locate(0..<width,0..<height) else {
      if recordCompleteFrames { lock.withLock { unreadableMarkers.append(hostSeconds(ticks)) } }
      return
    }
    lastPixel = (x,y)
    lock.withLock {
      if let last = samples.last, last.x == x && last.y == y {
        if recordCompleteFrames { unchangedMarkers.append(hostSeconds(ticks)) }
        return
      }
      samples.append(Sample(time: hostSeconds(ticks), x: x, y: y))
    }
  }
  func latest() -> Sample? { lock.withLock { samples.last } }
  func since(_ start: Double) -> [Sample] { lock.withLock { samples.filter { $0.time >= start } } }
  func captureTrace(from start: Double, through end: Double) -> [String: [Double]] {
    lock.withLock {
      func duringInput(_ times: [Double]) -> [Double] {
        times.filter { $0 >= start && $0 <= end }.map { ($0 - start) * 1000 }
      }
      return ["complete_capture_ms": duringInput(completeFrames),
        "unchanged_marker_ms": duringInput(unchangedMarkers), "unreadable_marker_ms": duringInput(unreadableMarkers)]
    }
  }
}

// Only the diagnostic run uses this host. Acceptance measures the ordinary NSHostingView.
private protocol HostLayoutTiming: AnyObject {
  var layoutDurations: [Double] { get set }
}
private final class FrameTimingHost<Content: View>: NSHostingView<Content>, HostLayoutTiming {
  var layoutDurations: [Double] = []
  override func layout() {
    let start = mach_absolute_time()
    super.layout()
    layoutDurations.append(hostSeconds(mach_absolute_time() - start) * 1000)
  }
}

// The diagnostic subclasses wrap the actual AppKit methods. Reader web content and
// compositing run in separate processes and are outside these synchronous intervals.
@MainActor private final class ReaderTimings {
  struct Span { let operation: String, start: UInt64, end: UInt64 }
  var spans: [Span] = []
  var recording = false
  func time(_ operation: String, _ call: () -> Void) {
    guard recording else { call(); return }
    let start = mach_absolute_time()
    call()
    spans.append(Span(operation: operation, start: start, end: mach_absolute_time()))
  }
}
@MainActor private protocol TimedReader { var timings: ReaderTimings { get } }

private final class TimedPDF: SourcePDFView, TimedReader {
  let timings = ReaderTimings()
  override func layout() { timings.time("layout") { super.layout() } }
  override func setFrameSize(_ size: NSSize) { timings.time("setFrameSize") { super.setFrameSize(size) } }
}
private final class TimedWeb: WKWebView, TimedReader {
  let timings = ReaderTimings()
  override func layout() { timings.time("layout") { super.layout() } }
  override func setFrameSize(_ size: NSSize) { timings.time("setFrameSize") { super.setFrameSize(size) } }
  override var pageZoom: CGFloat {
    get { super.pageZoom }
    set { timings.time("pageZoom") { super.pageZoom = newValue } }
  }
}

// Observe laid-out AppKit positions at the end of each main-loop iteration. Reading the
// view hierarchy here leaves drawing, transaction commits and the gesture path untouched.
private final class FrameLayoutTrace {
  private let marker: NSView
  private var previous: CGPoint
  private(set) var times: [Double] = []
  private var observer: CFRunLoopObserver?
  private let readers: [NSView]
  private var rects: [CGRect]
  private(set) var origins: [Int]
  private(set) var sizes: [Int]

  init(marker: NSView, readers: [NSView]) {
    self.readers = readers
    rects = readers.map { $0.convert($0.bounds, to: nil) }
    origins = Array(repeating: 0, count: readers.count)
    sizes = Array(repeating: 0, count: readers.count)
    self.marker = marker
    previous = marker.convert(CGPoint.zero, to: nil)
    observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) {
      [weak self] _, _ in self?.sample()
    }
    if let observer { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
  }
  private func sample() {
    for (i, reader) in readers.enumerated() {
      let rect = reader.convert(reader.bounds, to: nil)
      if rect.origin != rects[i].origin { origins[i] += 1 }
      if rect.size != rects[i].size { sizes[i] += 1 }
      rects[i] = rect
    }
    let point = marker.convert(CGPoint.zero, to: nil)
    if point != previous {
      previous = point
      times.append(hostSeconds(mach_absolute_time()))
    }
  }
  deinit { if let observer { CFRunLoopObserverInvalidate(observer) } }
}

@Suite @MainActor struct CanvasFrameTests {
  private struct Camera: Codable { var x, y, zoom: Double; var overview = false }
  private func views<T: NSView>(_ t: T.Type, in view: NSView) -> [T] {
    ([view as? T].compactMap { $0 }) + view.subviews.flatMap { views(t, in: $0) }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_FRAME_REVIEW"] != nil))
  func sixReadersPanAndZoom() async throws {
    let fm = FileManager.default, env = ProcessInfo.processInfo.environment
    let output = URL(fileURLWithPath: try #require(env["ATLAS_FRAME_REVIEW"])).standardizedFileURL
    let input = URL(fileURLWithPath: try #require(env["ATLAS_FRAME_SAMPLE"])).resolvingSymlinksInPath()
    try #require(!fm.fileExists(atPath: output.path) && !output.resolvingSymlinksInPath().path.hasPrefix(input.path + "/"))
    try fm.createDirectory(at: output, withIntermediateDirectories: false)
    let copy = output.appendingPathComponent("Atlas")
    try fm.copyItem(at: input, to: copy)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let mixed = env["ATLAS_FRAME_MIXED"] == "1"
    let captureControl = env["ATLAS_FRAME_CAPTURE_CONTROL"] == "1"
    try #require(!captureControl || mixed, "采集对照需要与真实窗口相同的流式负载")
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(copy, creating: false)
    let store = try #require(session.store), map = try store.atlasMap()
    let tier = env["ATLAS_BENCH_TIER"] ?? "M"
    let volumes: [String: (contents: Int, entries: Int, edges: Int, topics: Int, pagesPerBook: Int)] = [
      "S": (100, 150, 200, 10, 32),
      "M": (2000, 3000, 6000, 100, 500),
      "L": (10000, 15000, 30000, 500, 500),
    ]
    let volume = volumes[tier]
    if let volume {
      try #require(map.entries.count == volume.entries && map.edges.count == volume.edges && map.topics.count == volume.topics)
    } else {
      let expected = try #require(["核心100": 100, "核心300": 300][tier])
      try #require(map.entries.count == expected && map.edges.count >= 4)
    }
    let entityCount = try await store.database.read { db in
      try Int.fetchOne(db, sql: "SELECT (SELECT count(*) FROM document)+(SELECT count(*) FROM content_node)") ?? -1
    }
    if let volume { try #require(entityCount == volume.contents) }
    let pdf = try #require(store.pdfs().first)
    let run = try #require(store.runs().first)
    let count = try #require(Int(env["ATLAS_FRAME_READERS"] ?? "6"))
    try #require([6, 8, 12].contains(count))
    let columns = count == 6 ? 3 : 4
    let startingZoom = count == 6 ? 0.73 : 0.6
    let writings = Array(try store.writings().filter { $0.kind == .markdown }.prefix(count-2))
    let longText = (1...100).map { "恢复记录 \($0) · 进程结束后，先读取已提交的查询，再重新获取结果。" }.joined(separator: "\n\n")
    let draft = try store.saveWritingDraft(try #require(writings.first), body: longText)
    var offset = 0
    let blocks = longText.components(separatedBy: "\n\n").map { paragraph in
      let end = offset + paragraph.unicodeScalars.count
      defer { offset = end + 2 }
      return WrittenBlock(kind: "paragraph", start: offset, end: end, text: paragraph)
    }
    _ = try store.publishWriting(draft, blocks: blocks)
    // Bring the existing objects together in an unoccupied area; leave the rest of M intact.
    let objects = [pdf.id, run.turnID] + writings.map(\.id)
    var placements: [String] = []
    for (n, target) in objects.enumerated() {
      let live = try store.atlasMap().entries
      var entry = try #require(live.first { $0.target == target && $0.regionID == nil })
      placements.append(entry.id)
      if !entry.expanded { try store.toggleMapEntry(entry); entry.expanded = true }
      if mixed && target == run.turnID {
        try store.resizeMapEntry(entry, width: 410, height: 330)
        entry.readingWidth = 410
        entry.readingHeight = 330
      }
      let dest = CGPoint(x: -10000 + (n % columns) * 425, y: -10000 + (n / columns) * 360)
      try store.moveMapEntries([entry], dx: dest.x - entry.x, dy: dest.y - entry.y)
    }
    let camera = Camera(x: 10000 * startingZoom + 94, y: 10000 * startingZoom + 36, zoom: startingZoom)
    try store.saveViewState(camera, key: "map.camera")
    let pdfMode = try #require(PDFScaleMode(rawValue: env["ATLAS_FRAME_PDF_MODE"] ?? "automatic"))
    let fixedPDFScale = 0.7
    let place = PDFReadingPlace(page: 0, x: 0, y: 0, selection: nil, scaleMode: pdfMode,
      scale: pdfMode == .fixed ? fixedPDFScale : nil, pageTop: true)
    try store.saveViewState(place, key: "map.pdf." + placements[0] + "." + pdf.versionID)
    try session.refresh(store)
    let tracing = env["ATLAS_FRAME_TRACE"] == "1"
    let captureTrace = tracing || env["ATLAS_FRAME_CAPTURE_TRACE"] == "1"
    let timeReaders = env["ATLAS_READER_TIMING"] == "1"
    try #require(!timeReaders || mixed, "逐个计时需要 PDF、长回答和 Markdown 均在场")
    func makeHost() -> NSView {
      let map = MapOverview(s: session, store: store)
      if timeReaders {
        let factory = CanvasReaderFactory(pdf: { TimedPDF() }, web: { TimedWeb(frame: .zero, configuration: $0) })
        return FrameTimingHost(rootView: map.environment(\.canvasReaderFactory, factory))
      }
      return tracing ? FrameTimingHost(rootView: map) : NSHostingView(rootView: map)
    }
    var host = makeHost()
    let window = NSWindow(contentRect: .init(x: 45, y: 55, width: 1100, height: 700),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Living Atlas · 画布帧测量"
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await Task.sleep(for: .seconds(2))
    func readerCount() -> [Int] {
      [views(PDFView.self, in: host).count, views(WKWebView.self, in: host).count]
    }
    func visibleReaderCount() -> Int {
      let readers: [NSView] = views(PDFView.self, in: host) + views(WKWebView.self, in: host)
      return readers.filter { !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty
        && host.bounds.intersects($0.convert($0.bounds, to: host)) }.count
    }
    let initial = readerCount()
    if count > 6 {
      try #require(initial.reduce(0,+) == 6)
      // Reopen the saved viewport of a user who explicitly resumed all its readers.
      window.contentView = nil
      try store.saveViewState(placements, key: "map.resumed-readers")
      host = makeHost()
      window.contentView = host
      let end = Date.now.addingTimeInterval(5)
      while readerCount().reduce(0,+) < count && Date.now < end {
        try await Task.sleep(for: .milliseconds(40))
      }
      try await Task.sleep(for: .milliseconds(600))
    }
    let surface = try #require(views(MapSurface.self, in: host).first)
    try #require(readerCount() == [1, count-1])
    var hydration: [String: Any] = [:]
    if volume == nil {
      hydration["settled_pdf_web"] = readerCount()
      hydration["settled_host_MiB"] = try nativeHostResidentMiB()
      let persisted = try store.atlasMap().entries.map { [$0.id: $0.expanded] }
      surface.pan?(-2400, 0)
      try await Task.sleep(for: .milliseconds(350))
      hydration["offscreen_pdf_web"] = readerCount()
      hydration["offscreen_host_MiB"] = try nativeHostResidentMiB()
      try #require(readerCount() == [0, 0])
      surface.pan?(2400, 0)
      try await Task.sleep(for: .milliseconds(850))
      hydration["returned_pdf_web"] = readerCount()
      hydration["returned_host_MiB"] = try nativeHostResidentMiB()
      try #require(readerCount() == [1, count-1])
      #expect(try store.atlasMap().entries.map { [$0.id: $0.expanded] } == persisted)
    }
    let nativePDF = try #require(views(PDFView.self, in: host).first)
    try #require(nativePDF.document?.pageCount == (volume?.pagesPerBook ?? 3))
    var longReader: WKWebView?
    for web in views(WKWebView.self, in: host) {
      if try await web.evaluateJavaScript("document.body.innerText.includes('恢复记录 100')") as? Bool == true { longReader = web }
    }
    let writing = try #require(longReader)
    var offscreen: [Int] = []
    if count > 6 {
      let page = try #require(nativePDF.document?.page(at: 0))
      let quote = volume == nil ? "进程结束后，ViewModel 中的对象也随之释放。" : "Restoring a saved query"
      let range = (try #require(page.string) as NSString).range(of: quote)
      try #require(range.location != NSNotFound)
      let pdfSelection = try #require(page.selection(for: range))
      nativePDF.setCurrentSelection(pdfSelection, animate: false)
      try await Task.sleep(for: .milliseconds(240))
      try #require(window.makeFirstResponder(writing))
      let selected = try await writing.evaluateJavaScript("""
        const r=document.createRange(); r.selectNodeContents(document.querySelector('article > section'));
        getSelection().removeAllRanges(); getSelection().addRange(r); getSelection().toString();
        """) as? String
      try #require(selected?.contains("恢复记录 1") == true)
      try await Task.sleep(for: .milliseconds(240))
      surface.pan?(-2200, 0)
      try await Task.sleep(for: .milliseconds(300))
      offscreen = readerCount()
      try #require(nativePDF.window === window && writing.window === window)
      try #require(nativePDF.currentSelection?.string == quote)
      let heldText = try await writing.evaluateJavaScript("getSelection().toString()") as? String
      try #require(heldText == selected && offscreen.reduce(0,+) < count)
      surface.pan?(2200, 0)
      try await Task.sleep(for: .milliseconds(450))
      try #require(readerCount() == [1, count-1])
      nativePDF.clearSelection()
      _ = try await writing.evaluateJavaScript("getSelection().removeAllRanges()")
    }
    let workload = mixed ? try MixedReaderWorkload(session: session, writing: writing, pdf: nativePDF) : nil
    defer { workload?.replay.close() }
    if let workload {
      try await workload.begin(retrying: run, readers: views(WKWebView.self, in: host))
      if volume == nil {
        let page = try #require(nativePDF.document?.page(at: 0))
        let range = (try #require(page.string) as NSString)
          .range(of: "进程结束后，ViewModel 中的对象也随之释放。")
        let selection = try #require(page.selection(for: range))
        nativePDF.setCurrentSelection(selection, animate: false)
        try await workload.prepare(at: 0)
        try await Task.sleep(for: .milliseconds(220))
        let responder = window.firstResponder
        let answer = try #require(workload.answer)
        surface.pan?(-2400, 0)
        try await Task.sleep(for: .milliseconds(350))
        let offscreenWeb = views(WKWebView.self, in: host)
        hydration["active_offscreen_pdf_web"] = readerCount()
        hydration["active_answer_and_editor_preserved"] = offscreenWeb.contains { $0 === answer }
          && offscreenWeb.contains { $0 === writing } && window.firstResponder === responder
        try #require(hydration["active_answer_and_editor_preserved"] as? Bool == true)
        surface.pan?(2400, 0)
        try await Task.sleep(for: .milliseconds(850))
        try #require(readerCount() == [1, count-1])
        nativePDF.clearSelection()
      }
    }
    // Install on the live reader after the offscreen/remount exercise, inside its visible area.
    let visiblePDF = nativePDF.visibleRect
    try #require(visiblePDF.width > 24 && visiblePDF.height > 24 && nativePDF.window === window)
    let marker = NSView(frame: CGRect(x: visiblePDF.midX - 6, y: visiblePDF.midY - 6, width: 12, height: 12))
    marker.wantsLayer = true
    marker.layer?.backgroundColor = NSColor.green.cgColor
    nativePDF.addSubview(marker, positioned: .above, relativeTo: nil)
    var timed: [(kind: String, timings: ReaderTimings)] = []
    if timeReaders {
      let readers: [NSView] = [nativePDF] + views(WKWebView.self, in: host)
      for view in readers {
        let reader = try #require(view as? TimedReader)
        let kind = view === nativePDF ? "PDF" : (view === workload?.answer ? "answer" : "Markdown")
        timed.append((kind, reader.timings))
      }
      try #require(timed.count == count && timed.filter { $0.kind == "answer" }.count == 1)
    }
    if env["ATLAS_FRAME_NATIVE_CLOCK"] == "1" {
      // This mode reads the window refresh callback and native geometry without Screen Recording permission.
      // It can't measure WindowServer presentation intervals.
      var rows = [[String: Any]]()
      let frequency = window.screen?.maximumFramesPerSecond ?? 60
      let pivot = CGPoint(x: 300, y: 260)
      for mode in ["pan", "zoom", "keyboardZoom"] {
        for index in 0..<8 {
          let direction = index.isMultiple(of: 2) ? 1.0 : -1.0
          if let workload {
            try await workload.prepare(at: index)
            try workload.emit()
          }
          let before = try #require(try store.readViewState(Camera.self, key: "map.camera"))
          var timestamps: [Double] = []
          var callbackCosts: [Double] = []
          var previous = 0
          if mode == "keyboardZoom" {
            try #require(surface.zoomFromKey?(direction > 0 ? "+" : "-") == true)
          }
          try await DisplayGesture().play(in: surface, steps: mode == "keyboardZoom" ? 16 : 48) { step, _ in
            let start = CACurrentMediaTime()
            timestamps.append(start)
            let delta = Double(step - previous) * direction
            if mode == "pan" { surface.pan?(3 * delta, 0) }
            if mode == "zoom" { surface.magnify?(pow(1.0028, delta), pivot) }
            callbackCosts.append((CACurrentMediaTime() - start) * 1000)
            previous = step
          }
          if mode != "keyboardZoom" { surface.persist?() }
          try await Task.sleep(for: .milliseconds(240))
          let after = try #require(try store.readViewState(Camera.self, key: "map.camera"))
          let intervals = zip(timestamps.dropFirst(), timestamps).map { ($0 - $1) * 1000 }
          let expectedZoom = before.zoom * (mode == "zoom" ? pow(1.0028, 48 * direction)
            : mode == "keyboardZoom" ? (direction > 0 ? 1.25 : 0.8) : 1)
          let correct = mode == "pan" ? abs(after.x - before.x - 144 * direction) < 0.01
            : abs(after.zoom - expectedZoom) < 0.001
          #expect(correct)
          var row: [String: Any] = ["gesture": mode, "attempt": index + 1, "correct": correct,
            "callback_gap_ms": intervals, "input_cost_ms": callbackCosts,
            "before_zoom": before.zoom, "after_zoom": after.zoom]
          if let workload, mode != "keyboardZoom" {
            let reader = try await workload.check(zoomChanged: mode == "zoom")
            row["readers"] = reader
            #expect(reader["preserved"] as? Bool == true)
          }
          rows.append(row)
        }
      }
      if let workload { try await workload.finish() }
      let report: [String: Any] = ["mode": "native_window_display_link", "window_refresh_hz": frequency,
        "map_placements": map.entries.count, "readers": readerCount(), "runs": rows,
        "system": ProcessInfo.processInfo.operatingSystemVersionString]
      try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        .write(to: output.appendingPathComponent("刷新回调.json"), options: .atomic)
      return
    }
    let shared = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let own = try #require(shared.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
    let filter = SCContentFilter(desktopIndependentWindow: own)
    let config = SCStreamConfiguration()
    let captureScale = env["ATLAS_FRAME_BACKING_PIXELS"] == "1" ? window.backingScaleFactor : 1
    config.width = Int((window.frame.width * captureScale).rounded())
    config.height = Int((window.frame.height * captureScale).rounded())
    config.ignoreShadowsSingleWindow = true
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = false; config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    let capture = SCStream(filter: filter, configuration: config, delegate: nil)
    let frames = FrameTimes(recordCompleteFrames: captureTrace)
    try capture.addStreamOutput(frames, type: .screen, sampleHandlerQueue: DispatchQueue(label: "atlas.review.frame-times"))
    try await capture.startCapture()
    let screenID = try #require(window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32)
    let hz = try #require(CGDisplayCopyDisplayMode(screenID)).refreshRate
    let captureDeadline = ContinuousClock.now + .seconds(4)
    while frames.latest() == nil && ContinuousClock.now < captureDeadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(frames.latest() != nil, "屏幕采集未读到 PDF 上的标记。窗口内位置 \(marker.convert(marker.bounds, to: nil))")
    let displayPaced = env["ATLAS_FRAME_DISPLAY_LINK"] == "1"
    var runs: [[String: Any]] = []
    var streamCompleted = false
    func writeReport() throws {
      var report: [String: Any] = ["system": ProcessInfo.processInfo.operatingSystemVersionString,
        "input_clock": displayPaced ? "window_display_link" : "task_sleep",
        "motion_path": captureControl ? "stationary_canvas_moving_marker" : "canvas_gesture",
        "refresh_hz": hz, "pixels_per_point": captureScale, "capture_width": config.width, "capture_height": config.height,
        "tier": tier, "workspace_entities": entityCount,
        "map_edges": map.edges.count, "map_placements":map.entries.count, "arranged_readers":count, "initial_pdf_web":initial, "offscreen_pdf_web":offscreen, "streaming_workload": mixed, "workspace_id": store.workspaceID, "long_text_characters": longText.count, "runs": runs]
      if mixed {
        report["completed_answer_verified"] = streamCompleted
        report["key_window"] = window.isKeyWindow
      }
      report["pdf_scale_mode"] = pdfMode.rawValue
      if !hydration.isEmpty { report["hydration"] = hydration }
      try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys]).write(
        to: output.appendingPathComponent("逐帧.json"), options: .atomic)
    }
    let steps = 48, middle = CGPoint(x: 300, y: 260)
    let controlPivot = CGPoint(x: -160, y: -80)
    func now() -> Double { hostSeconds(mach_absolute_time()) }
    for gesture in ["pan","zoom"] {
      for repetition in 0..<20 {
        let forward = repetition.isMultiple(of: 2)
        let sign = forward ? 1 : -1
        let before = try #require(try store.readViewState(Camera.self, key: "map.camera"))
        if let workload { try await workload.prepare(at: repetition) }
        let pdfScaleBefore = nativePDF.scaleFactor
        let firstPixel = try #require(frames.latest())
        let markerBefore = marker.convert(CGPoint.zero, to: nil)
        let controlStart = marker.frame.origin
        let timingHost = host as? HostLayoutTiming
        let observed: [NSView] = tracing ? [nativePDF] + views(WKWebView.self, in: host) : []
        let layout = tracing ? FrameLayoutTrace(marker: marker, readers: observed) : nil
        timingHost?.layoutDurations.removeAll(keepingCapacity: true)
        var inputStarts: [Double] = [], inputEnds: [Double] = []
        for reader in timed {
          reader.timings.spans.removeAll(keepingCapacity: true)
          reader.timings.recording = true
        }
        let start = now()
        var sent = 0, deliveries = 0
        var refreshTargets: [Double] = [], callbacks: [Double] = []
        func deliver(_ next: Int) throws {
          if layout != nil { inputStarts.append(now()) }
          if captureControl {
            // Move only the native marker, with the same timing, capture and streaming workload.
            // The camera and six open readers stay in place for this display-path control.
            let delta = sign * (next - sent)
            let origin = marker.frame.origin
            if gesture == "pan" {
              marker.setFrameOrigin(CGPoint(x: origin.x + CGFloat(3 * delta), y: origin.y))
            } else {
              let factor = pow(1.25, Double(delta) / Double(steps))
              marker.setFrameOrigin(CGPoint(x: controlPivot.x + (origin.x - controlPivot.x) * factor,
                                            y: controlPivot.y + (origin.y - controlPivot.y) * factor))
            }
          } else if gesture == "pan" {
            let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
              wheel1: 0, wheel2: Int32(3 * sign * (next - sent)), wheel3: 0))
            surface.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
          } else {
            surface.magnify?(pow(1.25, Double(sign * (next - sent)) / Double(steps)), middle)
            surface.persist?()
          }
          if layout != nil { inputEnds.append(now()) }
          if sent < steps / 2 && next >= steps / 2 { try workload?.emit() }
          sent = next
          deliveries += 1
        }
        // Both clocks traverse the same 48 steps, emit at the midpoint, and include first-frame latency.
        if displayPaced {
          try await DisplayGesture().play(in: host, steps: steps) { next, target in
            callbacks.append((now() - start) * 1000)
            refreshTargets.append((target - start) * 1000)
            try deliver(next)
          }
        } else {
          while sent < steps {
            let delay = start + Double(sent + 1) / 60 - now()
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            try deliver(min(steps, max(sent + 1, Int((now() - start) * 60))))
          }
        }
        let lastInput = now()
        try await Task.sleep(for: .milliseconds(480))
        for reader in timed { reader.timings.recording = false }
        let movement = frames.since(start)
        let times = movement.map(\.time)
        let lastPixel = try #require(frames.latest())
        let markerAfter = marker.convert(CGPoint.zero, to: nil)
        let expectedDX = markerAfter.x - markerBefore.x
        let screenDX = lastPixel.x - firstPixel.x
        let expectedDY = markerBefore.y - markerAfter.y
        let screenDY = lastPixel.y - firstPixel.y
        var gaps = zip([start] + times, times).map { ($1 - $0) * 1000 }
        if (times.last ?? start) < lastInput { gaps.append((lastInput - (times.last ?? start)) * 1000) }
        let after = try #require(try store.readViewState(Camera.self, key: "map.camera"))
        let moved: Bool
        if captureControl {
          let end = marker.frame.origin
          let ratio = pow(1.25, Double(sign))
          let expected = gesture == "pan" ? CGPoint(x: controlStart.x + CGFloat(3 * sign * steps), y: controlStart.y)
            : CGPoint(x: controlPivot.x + (controlStart.x - controlPivot.x) * ratio, y: controlPivot.y + (controlStart.y - controlPivot.y) * ratio)
          moved = before.x == after.x && before.y == after.y && before.zoom == after.zoom
            && hypot(end.x - expected.x, end.y - expected.y) < 0.1
        } else if gesture == "pan" {
          moved = abs(after.x - before.x - Double(3 * sign * steps)) < 0.1 && abs(after.zoom - before.zoom) < 0.0001
        } else {
          let ratio = pow(1.25, Double(sign))
          moved = abs(after.zoom - before.zoom * ratio) < 0.0001
            && abs(after.x - (middle.x + (before.x - middle.x) * ratio)) < 0.1
        }
        let readers = readerCount()
        let pixelMatch = abs(Double(screenDX) / captureScale - expectedDX) < 4
          && abs(Double(screenDY) / captureScale - expectedDY) < 4 && abs(Double(screenDX) / captureScale) >= 15
        let visible = visibleReaderCount()
        let valid = moved && readers == [1,count-1] && times.count >= 2 && pixelMatch
          && (!mixed || visible == count)
        var row: [String: Any] = ["gesture": gesture, "attempt": repetition + 1, "correct": valid,
          "pixel_dx_dy": [screenDX,screenDY], "view_dx_dy": [expectedDX,expectedDY],
          "pdf_web_readers": readers, "visible_rich_readers": visible, "host_resident_MiB": try nativeHostResidentMiB(),
          "deliveries": deliveries, "input_ms": (lastInput - start) * 1000,
          "x_before": before.x, "x_after": after.x, "zoom_before": before.zoom, "zoom_after": after.zoom,
          "frame_gaps_ms": gaps]
        if timeReaders {
          row["host_layout_durations_ms"] = timingHost?.layoutDurations ?? []
          row["native_readers"] = timed.map { reader in
            ["kind": reader.kind, "calls": reader.timings.spans.map { span -> [String: Any] in
              ["method": span.operation, "start_ms": (hostSeconds(span.start) - start) * 1000,
               "duration_ms": hostSeconds(span.end - span.start) * 1000]
            }] as [String: Any]
          }
        }
        if displayPaced {
          row["callback_ms"] = callbacks
          row["refresh_target_ms"] = refreshTargets
        }
        if let layout {
          func relative(_ times: [Double]) -> [Double] { times.map { ($0 - start) * 1000 } }
          row["input_start_ms"] = relative(inputStarts)
          row["input_end_ms"] = relative(inputEnds)
          row["layout_observed_ms"] = relative(layout.times)
          row["host_layout_durations_ms"] = timingHost?.layoutDurations ?? []
          row["reader_geometry"] = observed.indices.map { i in
            let kind: String
            if observed[i] === nativePDF { kind = "PDF" }
            else if let workload { kind = observed[i] === workload.answer ? "answer" : "Markdown" }
            else { kind = "WebKit" }
            return ["kind": kind, "origin_changes": layout.origins[i],
                    "size_changes": layout.sizes[i]] as [String: Any]
          }
          row["pixel_moved_ms"] = relative(times)
        }
        if captureTrace {
          for (key, times) in frames.captureTrace(from: start, through: lastInput) { row[key] = times }
        }
        if let workload {
          let check = try await workload.check(zoomChanged: !captureControl && gesture == "zoom")
          row["mixed"] = check
          row["correct"] = valid && check["preserved"] as? Bool == true
        }
        row["pdf_scale_before"] = pdfScaleBefore
        row["pdf_scale_after"] = nativePDF.scaleFactor
        let pdfPage = try #require(nativePDF.currentPage)
        let pageWidth = nativePDF.convert(pdfPage.bounds(for: nativePDF.displayBox), from: pdfPage).width
        let scroll = try #require(nativePDF.documentView?.enclosingScrollView)
        let widthError = pageWidth + nativePDF.pageBreakMargins.left + nativePDF.pageBreakMargins.right - scroll.contentSize.width
        row["pdf_fit_width_error_pt"] = widthError
        let modeCorrect: Bool
        switch pdfMode {
        case .automatic: modeCorrect = !nativePDF.autoScales && nativePDF.scaleFactor > 0
        case .fixed: modeCorrect = !nativePDF.autoScales && abs(nativePDF.scaleFactor - fixedPDFScale) < 0.001
        case .fitWidth: modeCorrect = !nativePDF.autoScales && abs(widthError) < 4
        }
        row["pdf_scale_mode_correct"] = modeCorrect
        if !modeCorrect { row["correct"] = false }
        runs.append(row)
        try writeReport()
        #expect(row["correct"] as? Bool == true, "第 \(repetition + 1) 次 \(gesture) 的帧、镜头或阅读位置校验失败，见逐帧记录")
      }
    }
    try await capture.stopCapture()
    if let workload {
      try await workload.finish()
      streamCompleted = true
      try writeReport()
    }
  }
}
