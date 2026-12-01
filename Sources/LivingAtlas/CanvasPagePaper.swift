import AppKit
import AtlasCore
import PDFKit
import SwiftUI


/// PDFKit supplies text hit testing, system copy and accessibility. Its display
/// document contains just the selected page. Anchors are captured against the original.
struct CanvasPageSurface: NSViewRepresentable {
  let file: AtlasPDF
  let page: CanvasPDFPage
  let store: AtlasStore
  var placementID: String? = nil
  var highlight: PDFAnchor?
  var region: CGRect?
  var markRevision: Int
  var select: (PDFAnchor?) -> Void
  var selectRegion: (CGRect) -> Void
  var zoomCanvas: (CGFloat, CGPoint) -> Void
  var pan: (CGFloat, CGFloat) -> Void
  var onTextLayerDetected: ((Bool) -> Void)? = nil
  var failure: (String) -> Void

  final class Surface: PDFView {
    var source: PDFDocument?
    var pinned: PDFPage? {
      didSet { hasText = !(pinned?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    private var hasText = false
    var metadata: CanvasPDFPage?
    var selectionChanged: ((PDFAnchor?) -> Void)?
    var regionChanged: ((CGRect) -> Void)?
    var panCanvas: ((CGFloat, CGFloat) -> Void)?
    var magnifyCanvas: ((CGFloat, CGPoint) -> Void)?
    var gestures: Any?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let gestures { NSEvent.removeMonitor(gestures); self.gestures = nil }
      guard window != nil else { return }
      // PDFKit's private scroll view receives these events before PDFView does.
      gestures = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
        guard let self, let window = self.window, event.window === window,
          let root = window.contentView,
          let hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
          hit === self || hit.isDescendant(of: self) else { return event }
        self.magnify(with: event)
        return nil
      }
    }
    var start: CGPoint?
    var regionMark: PDFAnnotation?
    var shownRegion: CGRect?
    var revision = -1
    var appMarks: [PDFAnnotation] = []
    var lastHighlight: PDFAnchor?
    var observer: NSObjectProtocol?
    deinit {
      if let observer { NotificationCenter.default.removeObserver(observer) }
      if let gestures { NSEvent.removeMonitor(gestures) }
    }
    override func layout() {
      super.layout()
      guard let meta = metadata, bounds.width > 1, bounds.height > 1 else { return }
      let fit = min(bounds.width / meta.width, bounds.height / meta.height)
      if abs(scaleFactor - fit) > 0.0001 { scaleFactor = fit }
      if let scroll = documentView?.enclosingScrollView {
        scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none; scroll.horizontalScrollElasticity = .none
      }
    }
    override func scrollWheel(with event: NSEvent) {
      switch CanvasWheelRouting.Motion(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
        precise: event.hasPreciseScrollingDeltas, flags: event.modifierFlags) {
      case let .pan(x, y): panCanvas?(x, y)
      case let .zoom(factor): magnifyCanvas?(factor, event.locationInWindow)
      }
    }
    override func magnify(with event: NSEvent) { magnifyCanvas?(1 + event.magnification, event.locationInWindow) }
    override func hitTest(_ point: NSPoint) -> NSView? {
      let hit = super.hitTest(point)
      if hit != nil, pinned != nil, !hasText { return self }
      return hit
    }
    override func mouseDown(with event: NSEvent) {
      guard let pinned, !hasText else { super.mouseDown(with: event); return }
      start = convert(convert(event.locationInWindow, from: nil), to: pinned)
    }
    override func mouseDragged(with event: NSEvent) {
      if let start, let pinned {
        let end = convert(convert(event.locationInWindow, from: nil), to: pinned)
        paintRegion(CGRect(x: min(start.x,end.x), y: min(start.y,end.y), width: abs(end.x-start.x), height: abs(end.y-start.y)).intersection(pinned.bounds(for: .cropBox)))
      } else { super.mouseDragged(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
      if start != nil { mouseDragged(with: event); start = nil; if let shownRegion, !shownRegion.isEmpty { regionChanged?(shownRegion) } }
      else { super.mouseUp(with: event) }
    }
    func paintRegion(_ rect: CGRect?) {
      guard let pinned, rect != shownRegion else { return }
      if let regionMark { pinned.removeAnnotation(regionMark) }
      regionMark = nil; shownRegion = rect
      if let rect, !rect.isEmpty {
        let mark = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
        let amber = NSColor(red: 0.773, green: 0.620, blue: 0.373, alpha: 1)
        mark.color = amber; mark.interiorColor = amber.withAlphaComponent(0.14)
        pinned.addAnnotation(mark); regionMark = mark
      }
      needsDisplay = true
    }
    func publish() {
      guard let meta = metadata, let source, let original = source.page(at: meta.index), let pinned,
            let selected = currentSelection, selected.numberOfTextRanges(on: pinned) > 0 else { selectionChanged?(nil); return }
      let combined = PDFSelection(document: source)
      for n in 0..<selected.numberOfTextRanges(on: pinned) {
        if let part = original.selection(for: selected.range(at: n, on: pinned)) { combined.add(part) }
      }
      selectionChanged?(try? PDFAnchor.capture(combined, document: source, versionID: meta.version))
    }
  }
  func makeNSView(context: Context) -> Surface {
    let view = Surface()
    context.environment.canvasTextCoordinates?.register(view, at: placementID)
    view.setAccessibilityIdentifier("canvas.reader.pdf")
    view.displayMode = .singlePage; view.displayBox = .cropBox; view.displaysPageBreaks = false
    view.pageShadowsEnabled = false; view.autoScales = false; view.backgroundColor = .white
    view.minScaleFactor = 0.01; view.maxScaleFactor = 8
    view.setAccessibilityLabel(file.title + " · " + page.caption)
    do {
      let source = try store.readablePDF(file)
      guard let original = source.page(at: page.index), let copy = original.copy() as? PDFPage else {
        throw AtlasStoreError.invalid(AtlasL10n.Canvas.无法显示冻结的PDF页)
      }
      let display = PDFDocument(); display.insert(copy, at: 0)
      view.source = source; view.pinned = copy; view.metadata = page; view.document = display
      let hasText = !(copy.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      let reportText = onTextLayerDetected
      DispatchQueue.main.async { reportText?(hasText) }
      view.observer = NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged, object: view, queue: .main) { [weak view] _ in
        DispatchQueue.main.async { view?.publish() }
      }
    } catch { DispatchQueue.main.async { failure(error.localizedDescription) } }
    return view
  }
  func updateNSView(_ view: Surface, context: Context) {
    view.selectionChanged = select; view.regionChanged = selectRegion; view.panCanvas = pan; view.magnifyCanvas = zoomCanvas
    guard let source = view.source, let pinned = view.pinned else { return }
    if view.start == nil { view.paintRegion(region) }
    if view.revision != markRevision {
      view.appMarks.forEach { pinned.removeAnnotation($0) }; view.appMarks.removeAll()
      do {
        for (p, mark) in try store.pdfMarkLayers(for: file, in: source) where source.index(for: p) == page.index {
          pinned.addAnnotation(mark); view.appMarks.append(mark)
        }
      } catch { DispatchQueue.main.async { failure(error.localizedDescription) } }
      view.revision = markRevision
    }
    if view.lastHighlight != highlight {
      view.lastHighlight = highlight
      if let highlight, let original = source.page(at: page.index), let native = try? highlight.selection(in: source),
        native.numberOfTextRanges(on: original) > 0 {
        view.setCurrentSelection(pinned.selection(for: native.range(at: 0, on: original)), animate: false)
      }
    }
  }
  static func dismantleNSView(_ view: Surface, coordinator: ()) {
    if let observer = view.observer { NotificationCenter.default.removeObserver(observer) }
    view.observer = nil
    view.selectionChanged = nil
    view.regionChanged = nil
    view.panCanvas = nil
    view.magnifyCanvas = nil
    view.document = nil
    view.source = nil
  }

}

struct CanvasPageThumbnail: View {
  let file: AtlasPDF
  let meta: CanvasPDFPage
  let store: AtlasStore
  let revision: Int
  @Environment(\.canvasPreviews) private var cache
  @ViewState private var image: NSImage?

  var body: some View {
    let key = "page." + meta.version + "." + String(meta.index) + "." + String(revision)
    Group {
      if let image { Image(nsImage: image).resizable().scaledToFit() }
      else { Color.white }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: key) {
      if let cached: NSImage = cache?.value(for: key) { image = cached; return }
      let work = Task.detached(priority: .utility) { () -> (NSImage, Int)? in
        guard !Task.isCancelled, let doc = try? store.readablePDF(file),
          let page = doc.page(at: meta.index) else { return nil }
        if let marks = try? store.pdfMarkLayers(for: file, in: doc) {
          for (sheet, mark) in marks where sheet === page { page.addAnnotation(mark) }
        }
        guard !Task.isCancelled else { return nil }
        let width = min(448, 448 * meta.width / meta.height)
        let height = width * meta.height / meta.width
        let thumbnail = page.thumbnail(of: CGSize(width: width, height: height), for: .cropBox)
        return (thumbnail, Int(ceil(width) * ceil(height)) * 4)
      }
      let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
      guard !Task.isCancelled, let (thumbnail, bytes) = result else { return }
      cache?.insert(thumbnail, for: key, cost: bytes)
      image = thumbnail
    }
  }
}
