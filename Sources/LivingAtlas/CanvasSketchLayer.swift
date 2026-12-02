import AppKit
import AtlasCore
import SwiftUI

enum CanvasSketchTool: String, CaseIterable, Identifiable, Sendable {
  case select
  case pen
  case rectangle
  case ellipse
  case arrow
  case text
  case eraser
  case laser

  var id: Self { self }

  var isDrawing: Bool { self != .select }

  var symbol: String {
    switch self {
    case .select: "cursorarrow"
    case .pen: "scribble.variable"
    case .rectangle: "rectangle"
    case .ellipse: "circle"
    case .text: "t.square"
    case .arrow: "arrow.up.right"
    case .eraser: "eraser"
    case .laser: "laser.burst"
    }
  }

  var label: String {
    switch self {
    case .select: AtlasL10n.Craft.sketchSelect
    case .pen: AtlasL10n.Craft.sketchPen
    case .rectangle: AtlasL10n.Craft.sketchRect
    case .ellipse: AtlasL10n.Craft.sketchEllipse
    case .text: AtlasL10n.Craft.sketchText
    case .arrow: AtlasL10n.Craft.sketchArrow
    case .eraser: AtlasL10n.Craft.sketchEraser
    case .laser: AtlasL10n.Craft.sketchLaser
    }
  }

  var sketchKind: CanvasSketchElement.Kind? {
    switch self {
    case .pen: .freehand
    case .rectangle: .rectangle
    case .ellipse: .ellipse
    case .arrow: .arrow
    case .text: .text
    default: nil
    }
  }
}

/// Cached compiled SwiftUI Paths keyed by `(id, revision)` so pan/zoom frames perform zero path rebuilds.
@MainActor enum CanvasSketchPathCache {
  final class Entry: NSObject {
    let element: CanvasSketchElement
    let hatch: Path?
    let stroke: Path
    let fill: Path?
    let isFilledRibbon: Bool

    init(_ element: CanvasSketchElement) {
      self.element = element
      let compiled = CanvasSketchGeometry.compile(element)
      self.hatch = compiled.hachure.map { Path($0) }
      self.stroke = Path(compiled.stroke)
      self.fill = compiled.fill.map { Path($0) }
      self.isFilledRibbon = compiled.isFilledRibbon
    }
  }

  private static let cache: NSCache<NSString, Entry> = {
    let c = NSCache<NSString, Entry>()
    c.countLimit = 1024
    return c
  }()

  static func entry(for element: CanvasSketchElement) -> Entry {
    let key = "\(element.id)#\(element.revision)" as NSString
    if let hit = cache.object(forKey: key), hit.element == element { return hit }
    let built = Entry(element)
    cache.setObject(built, forKey: key)
    return built
  }

  static func draw(_ element: CanvasSketchElement, in context: inout GraphicsContext, cached: Bool = true) {
    if element.kind == .text, let origin = element.points.first {
      let font = AtlasTypeface.reading.sketchFont(element.textSize)
      let layout = element.textLayout
      for (i, line) in layout.lines.enumerated() {
        let text = context.resolve(Text(verbatim: line).font(Font(font)).foregroundStyle(element.ink.color))
        let baseline = text.firstBaseline(in: text.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)))
        context.draw(text, at: CGPoint(x: origin.x, y: origin.y + CGFloat(i) * layout.lineHeight + layout.ascent - baseline), anchor: .topLeading)
      }
      return
    }
    let compiled = cached ? entry(for: element) : Entry(element)
    let color = element.ink.color
    if let fill = compiled.fill {
      context.fill(fill, with: .color(color.opacity(0.11)))
    }
    if let hatch = compiled.hatch {
      context.stroke(hatch, with: .color(color.opacity(0.43)), style: StrokeStyle(lineWidth: element.hatchWidth, lineCap: .round))
    }
    if compiled.isFilledRibbon {
      context.fill(compiled.stroke, with: .color(color.opacity(0.92)))
    } else {
      context.stroke(
        compiled.stroke,
        with: .color(color.opacity(0.90)),
        style: StrokeStyle(lineWidth: CGFloat(element.strokeWidth), lineCap: .round, lineJoin: .round)
      )
    }
  }
}

/// Single flat SwiftUI Canvas mounted inside `CanvasCameraLayer` so camera pan/zoom
/// transforms all persisted sketches on the GPU with zero SwiftUI re-evaluation.
struct CanvasSketchStaticLayer: View, Equatable {
  @ObservedObject var selection: CanvasSketchSelection
  let sketches: [CanvasSketchElement]
  let cameraOrigin: CGPoint
  let cameraZoom: CGFloat
  let worldCoverage: CGRect

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.selection === rhs.selection && lhs.sketches == rhs.sketches &&
      lhs.cameraOrigin == rhs.cameraOrigin &&
      lhs.cameraZoom == rhs.cameraZoom &&
      lhs.worldCoverage == rhs.worldCoverage
  }

  var body: some View {
    Canvas { context, _ in
      context.translateBy(x: CanvasHydration.gestureMargin + cameraOrigin.x, y: CanvasHydration.gestureMargin + cameraOrigin.y)
      context.scaleBy(x: cameraZoom, y: cameraZoom)
      for element in sketches where element.id != selection.hiddenID {
        guard element.bounds.intersects(worldCoverage) else { continue }
        CanvasSketchPathCache.draw(element, in: &context, cached: true)
      }
    }
    .padding(-CanvasHydration.gestureMargin)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// Isolated controller for live in-flight stroke drawing and ephemeral 2.5s laser pointer trails.
/// Mutating this never re-evaluates `MapOverview`'s card/region scene tree.
@MainActor final class CanvasSketchController: ObservableObject {
  struct HoverCursor: Equatable {
    let worldPoint: CGPoint
    let screenPoint: CGPoint
    let tool: CanvasSketchTool
  }
  struct LaserSample {
    let point: CGPoint // world coordinates
    let timestamp: TimeInterval
  }

  let selection = CanvasSketchSelection()
  var gesture: CanvasSketchGesture?
  @Published var draft: CanvasSketchElement?
  var editingOriginal: CanvasSketchElement?
  @Published var activeStroke: CanvasSketchElement?
  @Published var hoverCursor: HoverCursor?
  var contactTool: CanvasSketchTool?
  @Published private(set) var laserTrail: [LaserSample] = []
  @Published private(set) var laserClock: TimeInterval = 0

  static let laserLifetime: TimeInterval = 2.5
  private var laserTask: Task<Void, Never>?
  private var erasedDuringDrag = Set<String>()

  func beginStroke(
    tool: CanvasSketchTool,
    worldPoint: CGPoint,
    ink: CanvasEdgeStyle.Ink,
    fill: CanvasSketchElement.FillStyle,
    width: Double,
    pressure: Double? = nil,
    onEraseProbe: (CGPoint) -> String?
  ) {
    switch tool {
    case .pen, .rectangle, .ellipse, .arrow:
      guard let kind = tool.sketchKind else { return }
      let pt = CanvasSketchPoint(worldPoint, p: tool == .pen ? pressure : nil)
      activeStroke = CanvasSketchElement(
        kind: kind,
        points: [pt, pt],
        ink: ink,
        strokeWidth: width,
        fillStyle: (kind == .rectangle || kind == .ellipse) ? fill : nil
      )
    case .eraser:
      erasedDuringDrag.removeAll()
      if let hit = onEraseProbe(worldPoint) { erasedDuringDrag.insert(hit) }
    case .laser:
      appendLaser(worldPoint: worldPoint)
    case .text, .select:
      break
    }
  }

  func dragStroke(
    tool: CanvasSketchTool,
    shift: Bool,
    worldPoint: CGPoint,
    pressure: Double?,
    zoom: CGFloat,
    onEraseProbe: (CGPoint) -> String?
  ) {
    switch tool {
    case .pen:
      guard var stroke = activeStroke else { return }
      let minStep = pressure == nil ? 1.8 : Self.stylusStep(at: zoom)
      if let last = stroke.points.last, hypot(worldPoint.x - last.x, worldPoint.y - last.y) < minStep { return }
      stroke.points.append(CanvasSketchPoint(worldPoint, p: pressure))
      stroke.revision += 1
      activeStroke = stroke
    case .rectangle, .ellipse, .arrow:
      guard var stroke = activeStroke, let origin = stroke.points.first else { return }
      let end = shift ? CanvasSketchGeometry.constrained(worldPoint, from: origin.cgPoint, kind: stroke.kind) : worldPoint
      stroke.points = [origin, CanvasSketchPoint(end)]
      stroke.revision += 1
      activeStroke = stroke
    case .eraser:
      if let hit = onEraseProbe(worldPoint) { erasedDuringDrag.insert(hit) }
    case .laser:
      appendLaser(worldPoint: worldPoint)
    case .text, .select:
      break
    }
  }

  func endStroke(
    tool: CanvasSketchTool,
    zoom: CGFloat,
    onCommit: (CanvasSketchElement) -> Void,
    onCommitErased: (Set<String>) -> Void
  ) {
    switch tool {
    case .pen, .rectangle, .ellipse, .arrow:
      if var stroke = activeStroke {
        if stroke.kind == .freehand {
          let step = stroke.points.contains { $0.p != nil } ? Self.stylusStep(at: zoom) : 2.6
          stroke.points = CanvasSketchGeometry.simplifyFreehand(stroke.points, minStep: step)
        }
        activeStroke = nil
        if stroke.isValid {
          onCommit(stroke)
        }
      }
    case .eraser:
      let removed = erasedDuringDrag
      erasedDuringDrag.removeAll()
      if !removed.isEmpty { onCommitErased(removed) }
    case .laser, .text, .select:
      break
    }
  }

  private static func stylusStep(at zoom: CGFloat) -> Double {
    max(1.2, 2.0 / zoom)
  }

  func cancelActive() {
    contactTool = nil
    gesture = nil
    draft = nil
    editingOriginal = nil
    selection.reset()
    activeStroke = nil
    hoverCursor = nil
    erasedDuringDrag.removeAll()
  }

  func injectLaserSample(worldPoint: CGPoint) {
    appendLaser(worldPoint: worldPoint)
  }

  private func appendLaser(worldPoint: CGPoint) {
    let now = ProcessInfo.processInfo.systemUptime
    if let last = laserTrail.last, hypot(worldPoint.x - last.point.x, worldPoint.y - last.point.y) < 1.5,
      now - last.timestamp < 0.012
    {
      return
    }
    laserTrail.append(LaserSample(point: worldPoint, timestamp: now))
    if laserTrail.count > 220 {
      laserTrail.removeFirst(laserTrail.count - 220)
    }
    laserClock = now
    startLaserDecayIfNeeded()
  }

  private func startLaserDecayIfNeeded() {
    guard laserTask == nil else { return }
    laserTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(16))
        guard let self else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let cutoff = now - Self.laserLifetime
        self.laserTrail.removeAll { $0.timestamp < cutoff }
        self.laserClock = now
        if self.laserTrail.isEmpty {
          self.laserTask = nil
          return
        }
      }
    }
  }

  func stopLaser() {
    laserTask?.cancel()
    laserTask = nil
    laserTrail.removeAll()
  }
}

/// Top-level isolated overlay rendering ONLY active in-flight stroke + 2.5s glowing red laser trail
/// and capturing AppKit pointer drags when a sketch tool is active.
struct CanvasSketchLiveOverlay: View {
  @ObservedObject var controller: CanvasSketchController
  let tool: CanvasSketchTool
  let style: CanvasSketchStyle
  let sketches: [CanvasSketchElement]
  let onReplace: (CanvasSketchElement, CanvasSketchElement) -> Void
  let holdingSpace: Bool
  let allowsStylusEraser: Bool
  let flight: CanvasGestureCamera
  let base: MapCamera
  private var pose: MapCamera { flight.target ?? base }
  private var cameraOrigin: CGPoint { CGPoint(x: pose.x, y: pose.y) }
  private var cameraZoom: CGFloat { pose.zoom }
  let onWorldPoint: (CGPoint) -> CGPoint
  let onEraseProbe: (CGPoint) -> String?
  let onCommit: (CanvasSketchElement) -> Void
  let onCommitErased: (Set<String>) -> Void
  let passScroll: (NSEvent) -> Void
  let passMagnify: (NSEvent) -> Void

  var body: some View {
    ZStack(alignment: .topLeading) {
      if controller.activeStroke != nil || !controller.laserTrail.isEmpty || controller.hoverCursor != nil {
        Canvas { context, _ in
          // Active in-flight stroke in world space
          if let active = controller.activeStroke {
            var worldCtx = context
            worldCtx.translateBy(x: cameraOrigin.x, y: cameraOrigin.y)
            worldCtx.scaleBy(x: cameraZoom, y: cameraZoom)
            CanvasSketchPathCache.draw(active, in: &worldCtx, cached: false)
          }

          if !holdingSpace, let cursor = controller.hoverCursor {
            let screen = cursor.screenPoint
            let erasing = cursor.tool == .eraser
            let diameter = erasing ? 22 : style.width * cameraZoom
            let ring = Path(ellipseIn: CGRect(x: screen.x - diameter / 2, y: screen.y - diameter / 2,
              width: diameter, height: diameter))
            let color = erasing ? AtlasPalette.terracotta : style.ink.color
            context.fill(ring, with: .color(color.opacity(erasing ? 0.10 : 0.42)))
            let outline = erasing ? color : AtlasPalette.ink
            context.stroke(ring, with: .color(outline.opacity(0.76)),
              style: StrokeStyle(lineWidth: erasing ? 1.2 : 0.7, dash: erasing ? [3, 2] : []))
          }

          // Ephemeral 2.5s glowing vermilion laser pointer trail (continuous tapered ribbon, zero segment joints)
          let samples = controller.laserTrail
          if samples.count >= 2 {
            let now = controller.laserClock
            let lifetime = CanvasSketchController.laserLifetime
            var runs: [[(pt: CGPoint, life: Double)]] = []
            var current: [(pt: CGPoint, life: Double)] = []
            for sample in samples {
              let life = max(0, 1.0 - max(0, now - sample.timestamp) / lifetime)
              guard life > 0.015 else {
                if current.count >= 2 { runs.append(current) }
                current.removeAll()
                continue
              }
              let screenPt = CGPoint(x: sample.point.x * cameraZoom + cameraOrigin.x, y: sample.point.y * cameraZoom + cameraOrigin.y)
              if let prev = current.last, hypot(screenPt.x - prev.pt.x, screenPt.y - prev.pt.y) > 220 {
                if current.count >= 2 { runs.append(current) }
                current = [(screenPt, life)]
              } else {
                current.append((screenPt, life))
              }
            }
            if current.count >= 2 { runs.append(current) }

            for run in runs {
              let peakLife = run.last?.life ?? 0
              let glowPath = Self.taperedRibbon(run, maxRadius: 7.5)
              let corePath = Self.taperedRibbon(run, maxRadius: 2.6)
              let innerPath = Self.taperedRibbon(run, maxRadius: 1.0)
              context.fill(glowPath, with: .color(Color(red: 0.92, green: 0.18, blue: 0.14).opacity(0.24 * peakLife)))
              context.fill(corePath, with: .color(Color(red: 0.96, green: 0.23, blue: 0.18).opacity(0.90 * peakLife)))
              context.fill(innerPath, with: .color(Color.white.opacity(0.62 * peakLife)))
            }

            if let head = runs.last?.last, head.life > 0.05 {
              let p = head.pt
              let life = head.life
              let halo = Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
              let dot = Path(ellipseIn: CGRect(x: p.x - 4.2, y: p.y - 4.2, width: 8.4, height: 8.4))
              let spec = Path(ellipseIn: CGRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6))
              context.fill(halo, with: .color(Color(red: 0.94, green: 0.18, blue: 0.14).opacity(0.30 * life)))
              context.fill(dot, with: .color(Color(red: 0.98, green: 0.28, blue: 0.20).opacity(0.96 * life)))
              context.fill(spec, with: .color(Color.white.opacity(0.82 * life)))
            }
          }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }

      CanvasSketchEditor(controller: controller, selection: controller.selection, tool: tool, style: style,
        holdingSpace: holdingSpace, allowsStylusEraser: allowsStylusEraser,
        sketches: sketches, cameraOrigin: cameraOrigin, cameraZoom: cameraZoom, worldPoint: onWorldPoint,
        erase: onEraseProbe, append: onCommit, replace: onReplace, commitErased: onCommitErased,
        passScroll: passScroll, passMagnify: passMagnify)
        .allowsHitTesting(!holdingSpace)
    }
    .onChange(of: tool) { controller.cancelActive() }
    .onChange(of: cameraOrigin) { reprojectHover() }
    .onChange(of: cameraZoom) { reprojectHover() }
    .onDisappear { controller.cancelActive() }
  }

  private func reprojectHover() {
    guard let cursor = controller.hoverCursor else { return }
    let world = onWorldPoint(cursor.screenPoint)
    if cursor.worldPoint != world {
      controller.hoverCursor = .init(worldPoint: world, screenPoint: cursor.screenPoint, tool: cursor.tool)
    }
  }

  private static func taperedRibbon(_ run: [(pt: CGPoint, life: Double)], maxRadius: CGFloat) -> Path {
    let count = run.count
    guard count >= 2 else { return Path() }
    var left: [CGPoint] = []
    var right: [CGPoint] = []
    left.reserveCapacity(count)
    right.reserveCapacity(count)
    for i in 0..<count {
      let prev = run[max(0, i - 1)].pt
      let curr = run[i].pt
      let next = run[min(count - 1, i + 1)].pt
      var tx = next.x - prev.x, ty = next.y - prev.y
      let len = hypot(tx, ty)
      if len > 0.0001 { tx /= len; ty /= len } else { tx = 1; ty = 0 }
      let nx = -ty, ny = tx
      let progress = CGFloat(i) / CGFloat(max(1, count - 1))
      let r = max(0.35, maxRadius * CGFloat(run[i].life) * (0.22 + 0.78 * progress))
      left.append(CGPoint(x: curr.x + nx * r, y: curr.y + ny * r))
      right.append(CGPoint(x: curr.x - nx * r, y: curr.y - ny * r))
    }
    let outline = left + right.reversed()
    var path = Path()
    guard let first = outline.first, let last = outline.last else { return path }
    path.move(to: CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5))
    for i in 0..<outline.count {
      let p0 = outline[i]
      let p1 = outline[(i + 1) % outline.count]
      path.addQuadCurve(to: CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5), control: p0)
    }
    path.closeSubpath()
    return path
  }
}

struct CanvasStylusState {
  private(set) var inProximity = false
  private(set) var pointingDevice: NSEvent.PointingDeviceType = .unknown
  private(set) var lastPressure: Double?

  mutating func proximity(entering: Bool, device: NSEvent.PointingDeviceType) {
    inProximity = entering
    pointingDevice = entering ? device : .unknown
    lastPressure = nil
  }

  mutating func sample(_ pressure: Double, tabletPoint: Bool) -> Double? {
    guard (tabletPoint || inProximity), pointingDevice != .cursor, pressure.isFinite else {
      lastPressure = nil
      return nil
    }
    lastPressure = min(1, max(0.05, pressure))
    return lastPressure
  }

  func effectiveTool(selected: CanvasSketchTool) -> CanvasSketchTool {
    inProximity && pointingDevice == .eraser ? .eraser : selected
  }
}

struct CanvasSketchInputCapture: NSViewRepresentable {
  let tool: CanvasSketchTool
  let suspended: Bool
  let allowsStylusEraser: Bool
  let onDown: (CGPoint, Int, Double?, CanvasSketchTool) -> Void
  let onDrag: (CGPoint, Bool, Double?) -> Void
  let onUp: () -> Void
  let onHover: (CGPoint?, CanvasSketchTool) -> Void
  let passScroll: (NSEvent) -> Void
  let passMagnify: (NSEvent) -> Void

  func makeNSView(context: Context) -> SketchInputView {
    let view = SketchInputView()
    configure(view)
    return view
  }

  func updateNSView(_ view: SketchInputView, context: Context) {
    configure(view)
  }

  private func configure(_ view: SketchInputView) {
    view.tool = tool
    view.suspended = suspended
    view.allowsStylusEraser = allowsStylusEraser
    view.onDown = onDown
    view.onDrag = onDrag
    view.onUp = onUp
    view.onHover = onHover
    view.passScroll = passScroll
    view.passMagnify = passMagnify
  }

  final class SketchInputView: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var tool: CanvasSketchTool = .pen {
      didSet {
        if oldValue != tool {
          contact = false
          window?.invalidateCursorRects(for: self)
        }
      }
    }
    var suspended = false {
      didSet {
        if suspended && !oldValue { contact = false }
        if oldValue != suspended { window?.invalidateCursorRects(for: self) }
      }
    }
    var allowsStylusEraser = true
    private var stylus = CanvasStylusState()
    private var contact = false
    private var tracking: NSTrackingArea?
    private var tabletMonitor: Any?
    private var effectiveTool: CanvasSketchTool {
      allowsStylusEraser ? stylus.effectiveTool(selected: tool) : tool
    }
    var onDown: ((CGPoint, Int, Double?, CanvasSketchTool) -> Void)?
    var onDrag: ((CGPoint, Bool, Double?) -> Void)?
    var onUp: (() -> Void)?
    var onHover: ((CGPoint?, CanvasSketchTool) -> Void)?
    var passScroll: ((NSEvent) -> Void)?
    var passMagnify: ((NSEvent) -> Void)?

    override func resetCursorRects() {
      super.resetCursorRects()
      guard !suspended else { return }
      addCursorRect(visibleRect, cursor: effectiveTool == .select ? .arrow : effectiveTool == .text ? .iBeam : .crosshair)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
      suspended ? nil : super.hitTest(point)
    }

    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if let tracking { removeTrackingArea(tracking) }
      let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
        owner: self, userInfo: nil)
      addTrackingArea(area)
      tracking = area
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let tabletMonitor { NSEvent.removeMonitor(tabletMonitor); self.tabletMonitor = nil }
      NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
      stylus = CanvasStylusState()
      guard let window else { return }
      // Keyboard focus stays on MapSurface for board commands. Native tablet
      // packets can follow that responder chain instead of the mouse drag.
      tabletMonitor = NSEvent.addLocalMonitorForEvents(matching: [.tabletProximity, .tabletPoint]) { [weak self] event in
        guard let self else { return event }
        if event.type == .tabletProximity {
          self.tabletProximity(with: event)
        } else if self.contact && !self.suspended && event.window === self.window {
          self.tabletPoint(with: event)
          return nil
        }
        return event
      }
      NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
        name: NSWindow.didResignKeyNotification, object: window)
    }

    @objc private func windowResignedKey(_ notification: Notification) { hideHover() }

    private func hideHover() { onHover?(nil, effectiveTool) }

    private func hover(at location: CGPoint, tool: CanvasSketchTool) {
      let pt = convert(location, from: nil)
      let visible = !suspended && window?.isKeyWindow == true && visibleRect.contains(pt)
      let showsRing = tool == .eraser || (tool == .pen && !contact)
      onHover?(visible && showsRing ? pt : nil, tool)
    }

    private func updateProximity(_ event: NSEvent) {
      let oldTool = effectiveTool
      stylus.proximity(entering: event.isEnteringProximity, device: event.pointingDeviceType)
      if oldTool != effectiveTool { window?.invalidateCursorRects(for: self) }
    }

    override func tabletProximity(with event: NSEvent) {
      updateProximity(event)
      if event.isEnteringProximity, let window { hover(at: window.mouseLocationOutsideOfEventStream, tool: effectiveTool) }
      else { hideHover() }
    }

    private func pressure(_ event: NSEvent) -> Double? {
      let nativePoint = event.type == .tabletPoint
      if !nativePoint && event.subtype == .tabletProximity { updateProximity(event) }
      let tabletPoint = nativePoint || event.subtype == .tabletPoint
      guard tabletPoint || (stylus.inProximity && event.subtype != .touch) else { return nil }
      // Untagged mouse-moved events carry a position but no pressure field.
      if event.type == .mouseMoved && !tabletPoint { return stylus.lastPressure }
      return stylus.sample(Double(event.pressure), tabletPoint: tabletPoint)
    }

    override func tabletPoint(with event: NSEvent) {
      let p = pressure(event)
      if contact && !suspended {
        onDrag?(convert(event.locationInWindow, from: nil), event.modifierFlags.contains(.shift), p)
      }
      hover(at: event.locationInWindow, tool: effectiveTool)
    }

    override func mouseEntered(with event: NSEvent) { hover(at: event.locationInWindow, tool: effectiveTool) }
    override func mouseExited(with event: NSEvent) { hideHover() }
    override func mouseMoved(with event: NSEvent) {
      _ = pressure(event)
      if event.subtype == .tabletProximity && !event.isEnteringProximity { hideHover(); return }
      hover(at: event.locationInWindow, tool: mouseTool(for: event))
    }

    private func mouseTool(for event: NSEvent) -> CanvasSketchTool {
      event.subtype == .touch ? tool : effectiveTool
    }

    override func mouseDown(with event: NSEvent) {
      guard !suspended else { return }
      let pt = convert(event.locationInWindow, from: nil)
      let p = pressure(event)
      contact = true
      let tool = mouseTool(for: event)
      hover(at: event.locationInWindow, tool: tool)
      if let surface = CanvasHistoryRoute.canvas(in: window) { window?.makeFirstResponder(surface) }
      onDown?(pt, event.clickCount, p, tool)
    }

    override func mouseDragged(with event: NSEvent) {
      guard contact && !suspended else { return }
      onDrag?(convert(event.locationInWindow, from: nil), event.modifierFlags.contains(.shift), pressure(event))
      if mouseTool(for: event) == .eraser { hover(at: event.locationInWindow, tool: .eraser) }
    }

    override func mouseUp(with event: NSEvent) {
      guard contact && !suspended else { return }
      onDrag?(convert(event.locationInWindow, from: nil), event.modifierFlags.contains(.shift), pressure(event))
      contact = false
      onUp?()
      hover(at: event.locationInWindow, tool: mouseTool(for: event))
    }

    override func scrollWheel(with event: NSEvent) {
      passScroll?(event)
    }

    override func magnify(with event: NSEvent) {
      passMagnify?(event)
    }
  }
}

/// Collapsible parchment floating pill for Excalidraw-grade vector sketching & laser pointer.
struct CanvasSketchToolbar: View {
  @Binding var tool: CanvasSketchTool
  @Binding var style: CanvasSketchStyle
  @ObservedObject var selection: CanvasSketchSelection
  let sketches: [CanvasSketchElement]
  let onReplace: (CanvasSketchElement, CanvasSketchElement) -> Void
  let onClear: () -> Void
  let onCollapse: () -> Void

  private var selected: CanvasSketchElement? {
    tool == .select ? sketches.first { $0.id == selection.id } : nil
  }
  private var current: CanvasSketchStyle { selected.map(CanvasSketchStyle.init) ?? style }

  private func change(_ edit: (inout CanvasSketchStyle) -> Void) {
    var updated = current
    edit(&updated)
    style = updated
    if let selected {
      let edited = updated.applying(to: selected)
      if edited != selected { onReplace(selected, edited) }
    }
  }

  private var showsFillOption: Bool {
    tool == .rectangle || tool == .ellipse || selected?.kind == .rectangle || selected?.kind == .ellipse
  }

  var body: some View {
    HStack(spacing: 4) {
      ForEach(CanvasSketchTool.allCases) { item in
        if item == .eraser || item == .laser {
          Divider().frame(height: 16).padding(.horizontal, 1)
        }
        let active = tool == item
        Button {
          tool = item
        } label: {
          Image(systemName: item.symbol)
            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
            .foregroundStyle(item == .laser && active ? Color(red: 0.86, green: 0.22, blue: 0.18) : (active ? AtlasPalette.blueInk : AtlasPalette.umber))
            .frame(width: 24, height: 24)
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: active, horizontalPadding: 2))
        .help(item.label)
        .accessibilityLabel(item.label)
      }

      Divider().frame(height: 16).padding(.horizontal, 2)

      HStack(spacing: 4) {
        ForEach(CanvasEdgeStyle.Ink.allCases, id: \.self) { swatch in
          Button {
            change { $0.ink = swatch }
          } label: {
            Circle()
              .fill(swatch.color)
              .frame(width: 13.5, height: 13.5)
              .padding(2)
              .overlay {
                if current.ink == swatch {
                  Circle().strokeBorder(swatch.color, lineWidth: 1.3)
                }
              }
          }
          .buttonStyle(.plain)
          .help(swatch.label)
          .accessibilityLabel(swatch.label)
        }
      }

      ForEach(CanvasSketchWidth.allCases, id: \.self) { preset in
        Button {
          change { $0.width = preset.rawValue }
        } label: {
          Capsule().fill(current.ink.color).frame(width: 14, height: preset.rawValue)
            .frame(width: 18, height: 22)
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: current.width == preset.rawValue, horizontalPadding: 2))
        .help(preset.label)
        .accessibilityLabel(preset.label)
      }

      if showsFillOption {
        Button {
          change { $0.fill = current.nextFill }
        } label: {
          Canvas { context, size in
            let box = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2)
            let border = Path(roundedRect: box, cornerRadius: 1.5)
            let color = GraphicsContext.Shading.color(current.ink.color)
            context.stroke(border, with: color, lineWidth: 1)
            if current.fill == .solid { context.fill(border, with: color) }
            if current.fill == .hachure {
              context.clip(to: border)
              var lines = Path()
              for x in stride(from: -size.width, through: size.width * 2, by: 4) {
                for dir: CGFloat in [-1, 1] {
                  lines.move(to: CGPoint(x: x, y: 0))
                  lines.addLine(to: CGPoint(x: x + dir * size.height, y: size.height))
                }
              }
              context.stroke(lines, with: color, lineWidth: 0.65)
            }
          }
            .frame(width: 13, height: 13)
            .frame(width: 22, height: 22)
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: current.fill != .none, horizontalPadding: 2))
        .help(current.fillLabel)
        .accessibilityLabel(current.fillLabel)
      }

      if !sketches.isEmpty {
        Divider().frame(height: 16).padding(.horizontal, 1)
        Button(action: onClear) {
          Image(systemName: "trash")
            .font(.system(size: 11.5))
            .frame(width: 22, height: 22)
        }
        .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 2))
        .help(AtlasL10n.Craft.sketchClear)
        .accessibilityLabel(AtlasL10n.Craft.sketchClear)
      }

      Button(action: onCollapse) {
        Image(systemName: "xmark")
          .font(.system(size: 10.5, weight: .semibold))
          .frame(width: 22, height: 22)
      }
      .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 2))
      .help(AtlasL10n.Craft.sketchClose)
      .accessibilityLabel(AtlasL10n.Craft.sketchClose)
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 5)
    .paperSheet(cornerRadius: 11, elevated: true)
    .fixedSize()
    .accessibilityIdentifier("canvas.sketch.toolbar")
  }
}
