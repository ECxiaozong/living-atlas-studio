import AppKit
import AtlasCore
import SwiftUI

enum CanvasSketchTool: String, CaseIterable, Identifiable, Sendable {
  case select
  case pen
  case rectangle
  case ellipse
  case diamond
  case line
  case arrow
  case text
  case eraser
  case laser

  var id: Self { self }

  var isDrawing: Bool { self != .select }

  var shortcuts: [String] {
    switch self {
    case .select: ["v", "1"]
    case .rectangle: ["r", "2"]
    case .diamond: ["d", "3"]
    case .ellipse: ["o", "4"]
    case .arrow: ["a", "5"]
    case .line: ["l", "6", "i"]
    case .pen: ["p", "x", "7"]
    case .text: ["t", "8"]
    case .eraser: ["e", "0"]
    case .laser: ["k"]
    }
  }

  var shortcutLabel: String { shortcuts.joined(separator: " / ").uppercased() }

  static func excalidraw(for key: String) -> Self? {
    allCases.first { $0.shortcuts.contains(key) }
  }

  var symbol: String {
    switch self {
    case .select: "rectangle.dashed"
    case .pen: "scribble.variable"
    case .rectangle: "rectangle"
    case .ellipse: "circle"
    case .diamond: "diamond"
    case .line: "line.diagonal"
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
    case .diamond: AtlasL10n.Craft.sketchDiamond
    case .line: AtlasL10n.Craft.sketchLine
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
    case .diamond: .diamond
    case .line: .line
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
    lazy var strokedOutline = stroke.cgPath.copy(strokingWithWidth: element.strokeWidth,
      lineCap: .round, lineJoin: .round, miterLimit: 2)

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

  static func displayInk(_ element: CanvasSketchElement) -> Color {
    // Smooth geometry also qualifies for the legacy classroom pen fallback.
    // Diagrams use their named inks unless the author chose a specific pen.
    if element.diagramID != nil, element.strokeHex == nil, element.isHighlighter != true {
      return element.ink.color
    }
    return element.lectureInk.map(BlackboardPaper.ink) ?? element.ink.color
  }

  static func draw(_ element: CanvasSketchElement, in context: inout GraphicsContext, cached: Bool = true) {
    defer {
      if element.kind == .text || element.hasLabel { drawText(element, in: &context) }
    }
    guard element.kind != .text else { return }
    let compiled = cached ? entry(for: element) : Entry(element)
    let color = displayInk(element)
    let tint = element.fillInk?.color ?? color
    if let fill = compiled.fill {
      context.fill(fill, with: .color(tint.opacity(0.16)))
    }
    if let hatch = compiled.hatch {
      context.stroke(hatch, with: .color(tint.opacity(0.43)), style: StrokeStyle(lineWidth: element.hatchWidth, lineCap: .round))
    }
    if compiled.isFilledRibbon {
      context.fill(compiled.stroke, with: .color(color.opacity(element.inkOpacity)))
    } else {
      context.stroke(compiled.stroke, with: .color(color.opacity(element.inkOpacity)),
        style: StrokeStyle(lineWidth: element.strokeWidth, lineCap: .round, lineJoin: .round, dash: element.dash))
    }
  }

  private static func drawText(_ element: CanvasSketchElement, in context: inout GraphicsContext) {
    if let point = element.points.first {
      let origin = element.kind == .text ? point.cgPoint : element.labelBounds.origin
      if element.isConnector {
        context.fill(Path(roundedRect: element.labelBounds.insetBy(dx: -6, dy: -3), cornerRadius: 6),
          with: .color(AtlasPalette.paper))
      }
      let font = AtlasTypeface.reading.sketchFont(element.textSize)
      let layout = element.textLayout
      for (i, line) in layout.lines.enumerated() {
        let text = context.resolve(Text(verbatim: line).font(Font(font)).foregroundStyle(displayInk(element)))
        let baseline = text.firstBaseline(in: text.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)))
        context.draw(text, at: CGPoint(x: element.hasLabel ? element.labelCenter.x : origin.x, y: origin.y + CGFloat(i) * layout.lineHeight + layout.ascent - baseline), anchor: element.hasLabel ? .top : .topLeading)
      }
    }
  }
}

/// Single flat SwiftUI Canvas mounted inside `CanvasCameraLayer` so camera pan/zoom
/// transforms all persisted sketches on the GPU with zero SwiftUI re-evaluation.
struct CanvasSketchStaticLayer: View, Equatable {
  @ObservedObject var selection: CanvasSketchSelection
  let sketches: [CanvasSketchElement]
  var erasePreview = true
  let cameraOrigin: CGPoint
  let cameraZoom: CGFloat
  let worldCoverage: CGRect
  var verticalPadding: CGFloat = CanvasHydration.gestureMargin

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.selection === rhs.selection && lhs.sketches == rhs.sketches &&
      lhs.erasePreview == rhs.erasePreview &&
      lhs.cameraOrigin == rhs.cameraOrigin &&
      lhs.cameraZoom == rhs.cameraZoom &&
      lhs.worldCoverage == rhs.worldCoverage && lhs.verticalPadding == rhs.verticalPadding
  }

  var body: some View {
    // A Canvas closure capturing only reference identity can be reused while
    // the stored strokes stay unchanged. Include the two preview masks by value.
    let hidden = selection.hiddenIDs
    let fading = erasePreview ? selection.erasingIDs : []
    Canvas { context, _ in
      context.translateBy(x: CanvasHydration.gestureMargin + cameraOrigin.x, y: verticalPadding + cameraOrigin.y)
      context.scaleBy(x: cameraZoom, y: cameraZoom)
      for element in sketches where !hidden.contains(element.id) {
        guard element.bounds.intersects(worldCoverage) else { continue }
        if fading.contains(element.id) {
          var ghost = context
          ghost.opacity = 0.18
          CanvasSketchPathCache.draw(element, in: &ghost, cached: true)
        } else {
          CanvasSketchPathCache.draw(element, in: &context, cached: true)
        }
      }
    }
    .padding(.horizontal, -CanvasHydration.gestureMargin)
    .padding(.vertical, -verticalPadding)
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
  let boardIndex = InkStripIndex()
  let boxIndex = InkStripIndex()
  let scratchIndex = InkStripIndex()
  var gesture: CanvasSketchGesture?
  var marqueeStart: CGPoint?
  var marqueeCanClick = false
  @Published var marquee: CGRect?
  @Published var selectionPreview: [CanvasSketchElement]?
  @Published var draft: CanvasSketchElement?
  var editingOriginal: CanvasSketchElement?
  @Published var activeStroke: CanvasSketchElement?
  @Published var hoverCursor: HoverCursor?
  var contactTool: CanvasSketchTool?
  struct EraserHold {
    let keyCode: UInt16
    let previousPenPreset: Int?
    var startedAt = ProcessInfo.processInfo.systemUptime
    var usedDuringHold = false

    func shouldRestore(at uptime: TimeInterval) -> Bool {
      usedDuringHold || uptime - startedAt >= 0.25
    }
  }
  var eraserHold: EraserHold?
  @Published private(set) var laserTrail: [LaserSample] = []
  @Published private(set) var eraserTrail: [LaserSample] = []
  // Only the ink layers observe changes to the pending erasure.
  var erasingIDs: Set<String> { selection.erasingIDs }
  @Published var eraserSize: CGFloat = 7.5
  static func eraserRadius(zoom: CGFloat, size: CGFloat = 7.5) -> CGFloat {
    size / max(0.01, zoom)
  }

  // A swept disk touches exactly the painted outline, including round caps and
  // reversals. Its cost does not grow with the distance between pointer events.
  func eraseCandidates(in marks: [CanvasSketchElement], temporary: Bool, from: CGPoint, to: CGPoint, zoom: CGFloat) -> [CanvasSketchElement] {
    let index = temporary ? scratchIndex : boardIndex
    let radius = Self.eraserRadius(zoom: zoom, size: eraserSize)
    let rect = CGRect(x: min(from.x, to.x), y: min(from.y, to.y),
      width: abs(to.x - from.x), height: abs(to.y - from.y))
    return index.visible(marks, in: rect.insetBy(dx: -radius, dy: -radius))
  }

  static func eraseHits(in sketches: [CanvasSketchElement], from: CGPoint, to: CGPoint,
    zoom: CGFloat, size: CGFloat = 7.5, skipping: Set<String> = []) -> Set<String> {
    let radius = eraserRadius(zoom: zoom, size: size)
    let line = CGMutablePath()
    line.move(to: from)
    line.addLine(to: to)
    func sweep(_ r: CGFloat) -> CGPath {
      if from == to {
        return CGPath(ellipseIn: CGRect(x: from.x - r, y: from.y - r, width: 2*r, height: 2*r), transform: nil)
      }
      return line.copy(strokingWithWidth: 2*r, lineCap: .round, lineJoin: .round, miterLimit: 2)
    }
    let disk = sweep(radius)
    let bounds = disk.boundingBox
    var hits = Set<String>()
    for mark in sketches where !skipping.contains(mark.id) {
      guard mark.bounds.intersects(bounds) else { continue }
      if mark.kind == .text || mark.hasLabel {
        let rect = mark.kind == .text ? mark.geometryBounds : mark.labelBounds
        if disk.intersects(CGPath(rect: rect, transform: nil)) {
          hits.insert(mark.id)
          continue
        }
        if mark.kind == .text { continue }
      }
      let cached = CanvasSketchPathCache.entry(for: mark)
      let path = cached.stroke.cgPath
      if cached.isFilledRibbon {
        if path.contains(from) || path.intersects(disk) { hits.insert(mark.id) }
      } else {
        if (mark.effectiveFill != .none && path.contains(from)) || cached.strokedOutline.intersects(disk) {
          hits.insert(mark.id)
        }
      }
    }
    return hits
  }
  @Published private(set) var laserClock: TimeInterval = 0

  static let laserLifetime: TimeInterval = 2.5
  static let eraserLifetime: TimeInterval = 0.2
  private var laserTask: Task<Void, Never>?
  private var lastEraseWorldPoint: CGPoint?

  func beginStroke(
    tool: CanvasSketchTool,
    worldPoint: CGPoint,
    ink: CanvasEdgeStyle.Ink,
    fill: CanvasSketchElement.FillStyle,
    width: Double,
    strokeStyle: CanvasSketchElement.StrokeStyleKind = .solid,
    pressure: Double? = nil, roughness: Double? = nil, thinning: Double? = nil, highlight: Bool = false,
    strokeHex: String? = nil, strokeOpacity: Double? = nil,
    onEraseSweep: (CGPoint, CGPoint) -> Set<String> = { _, _ in [] }
  ) {
    pendingPoint = nil
    switch tool {
    case .pen, .rectangle, .ellipse, .diamond, .line, .arrow:
      guard let kind = tool.sketchKind else { return }
      let pt = CanvasSketchPoint(worldPoint, p: tool == .pen ? pressure : nil)
      activeStroke = CanvasSketchElement(
        kind: kind,
        points: kind == .freehand ? [pt] : [pt, pt],
        ink: ink,
        strokeWidth: width,
        fillStyle: (kind == .rectangle || kind == .ellipse || kind == .diamond) ? fill : nil,
        strokeStyle: kind == .freehand ? nil : strokeStyle, roughness: roughness,
        isHighlighter: highlight ? true : nil, thinning: thinning
      )
      if kind == .freehand && !highlight { activeStroke?.pressureInkVersion = 1 }
      activeStroke?.strokeHex = strokeHex
      activeStroke?.strokeOpacity = strokeOpacity
    case .eraser:
      eraserHold?.usedDuringHold = true
      if !erasingIDs.isEmpty { selection.erasingIDs.removeAll() }
      if !eraserTrail.isEmpty { eraserTrail.removeAll() }
      lastEraseWorldPoint = worldPoint
      appendEraser(worldPoint: worldPoint)
      let hits = onEraseSweep(worldPoint, worldPoint)
      if !hits.isEmpty { selection.erasingIDs.formUnion(hits) }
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
    restore: Bool = false,
    onEraseSweep: (CGPoint, CGPoint) -> Set<String> = { _, _ in [] }
  ) {
    switch tool {
    case .pen:
      guard var stroke = activeStroke else { return }
      // Latch through mouseUp, which may arrive after Shift is released.
      if shift || stroke.kind == .line, let start = stroke.points.first?.cgPoint {
        pendingPoint = nil
        let end = CanvasSketchGeometry.penLineEnd(worldPoint, from: start)
        stroke.strokeOpacity = stroke.inkOpacity
        stroke.kind = .line
        stroke.roughness = 0
        stroke.pressureInkVersion = nil
        stroke.points = [.init(start), .init(end)]
        stroke.revision += 1
        activeStroke = stroke
        return
      }
      guard var last = stroke.points.last else { return }
      let sample = CanvasSketchPoint(worldPoint, p: pressure)
      if let pending = pendingPoint {
        let corner = CanvasSketchGeometry.turnCosine(last.cgPoint, pending.cgPoint, worldPoint) < 0.82
        let peak = pending.p.map { p in
          guard let a = last.p, let b = pressure else { return false }
          return (p - a) * (b - p) < 0 && abs(p - a) >= 0.04
        } ?? false
        if corner || peak { stroke.points.append(pending); last = pending }
      }
      let step = 0.55 / max(zoom, 0.01)
      if hypot(last.x - sample.x, last.y - sample.y) < step {
        pendingPoint = sample
        if stroke.points.count == activeStroke?.points.count { return }
      } else {
        pendingPoint = nil
        stroke.points.append(sample)
      }
      stroke.revision += 1
      activeStroke = stroke
    case .rectangle, .ellipse, .diamond, .line, .arrow:
      guard var stroke = activeStroke, let origin = stroke.points.first else { return }
      let end = shift ? CanvasSketchGeometry.constrained(worldPoint, from: origin.cgPoint, kind: stroke.kind) : worldPoint
      stroke.points = [origin, CanvasSketchPoint(end)]
      stroke.revision += 1
      activeStroke = stroke
    case .eraser:
      let prev = lastEraseWorldPoint ?? worldPoint
      // AppKit repeats the endpoint on mouseUp. Releasing Option before the
      // button must not erase the stroke we just restored at that point.
      guard prev != worldPoint || restore else { return }
      lastEraseWorldPoint = worldPoint
      appendEraser(worldPoint: worldPoint)
      let hits = onEraseSweep(prev, worldPoint)
      if !hits.isEmpty {
        if restore {
          if !hits.isDisjoint(with: erasingIDs) { selection.erasingIDs.subtract(hits) }
        } else if !hits.isSubset(of: erasingIDs) {
          selection.erasingIDs.formUnion(hits)
        }
      }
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
    case .pen, .rectangle, .ellipse, .diamond, .line, .arrow:
      if var stroke = activeStroke {
        if stroke.kind == .freehand {
          if let pendingPoint, pendingPoint.cgPoint != stroke.points.last?.cgPoint { stroke.points.append(pendingPoint) }
          pendingPoint = nil
          // Keep the same samples as the live path. A second simplification
          // pass changes simulated pressure and moves the line on pen-up.
        }
        activeStroke = nil
        if stroke.isValid {
          onCommit(stroke)
        }
      }
    case .eraser:
      finishErase(telemetry: nil, commit: onCommitErased)
    case .laser, .text, .select:
      break
    }
  }

  // A key release may finish the gesture before the tablet sends mouseUp.
  func finishErase(telemetry: ClassroomTelemetry.Context?, commit: (Set<String>) -> Void) {
    contactTool = nil
    if selection.restoredDuringErase { telemetry?.record(.eraser, .canvas, .restoredWithOption) }
    else if !erasingIDs.isEmpty { telemetry?.record(.eraser, .canvas, .erased) }
    eraserHold?.usedDuringHold = true
    lastEraseWorldPoint = nil
    eraserTrail.removeAll()
    let removed = erasingIDs
    if !removed.isEmpty {
      selection.erasingIDs.removeAll()
      commit(removed)
    }
  }

  private var pendingPoint: CanvasSketchPoint?

  func cancelActive() {
    pendingPoint = nil
    lastEraseWorldPoint = nil
    contactTool = nil
    gesture = nil
    marqueeStart = nil
    marquee = nil
    selectionPreview = nil
    draft = nil
    editingOriginal = nil
    selection.reset()
    activeStroke = nil
    hoverCursor = nil
    if !erasingIDs.isEmpty { selection.erasingIDs.removeAll() }
    if !eraserTrail.isEmpty { eraserTrail.removeAll() }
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

  private func appendEraser(worldPoint: CGPoint) {
    let now = ProcessInfo.processInfo.systemUptime
    if let last = eraserTrail.last, hypot(worldPoint.x - last.point.x, worldPoint.y - last.point.y) < 1.2,
      now - last.timestamp < 0.008 {
      return
    }
    eraserTrail.append(LaserSample(point: worldPoint, timestamp: now))
    if eraserTrail.count > 10 {
      eraserTrail.removeFirst(eraserTrail.count - 10)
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
        let laserCutoff = now - Self.laserLifetime
        let eraserCutoff = now - Self.eraserLifetime
        if !self.laserTrail.isEmpty { self.laserTrail.removeAll { $0.timestamp < laserCutoff } }
        if !self.eraserTrail.isEmpty { self.eraserTrail.removeAll { $0.timestamp < eraserCutoff } }
        self.laserClock = now
        if self.laserTrail.isEmpty && self.eraserTrail.isEmpty {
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
  let onReplaceGroup: ([CanvasSketchElement], [CanvasSketchElement]) -> Void
  let onInsertCopies: ([CanvasSketchElement]) -> Void
  let holdingSpace: Bool
  let allowsStylusEraser: Bool
  let flight: CanvasGestureCamera
  let base: MapCamera
  private var pose: MapCamera { flight.target ?? base }
  private var cameraOrigin: CGPoint { CGPoint(x: pose.x, y: pose.y) }
  private var cameraZoom: CGFloat { pose.zoom }
  let onWorldPoint: (CGPoint) -> CGPoint
  let onEraseSweep: (CGPoint, CGPoint) -> Set<String>
  let onCommit: (CanvasSketchElement) -> Void
  let onCommitErased: (Set<String>) -> Void
  let passScroll: (NSEvent) -> Void
  let passMagnify: (NSEvent) -> Void

  var body: some View {
    ZStack(alignment: .topLeading) {
      if controller.activeStroke != nil || controller.selectionPreview != nil || !controller.laserTrail.isEmpty || !controller.eraserTrail.isEmpty || controller.hoverCursor != nil {
        Canvas { context, _ in
          // Active in-flight stroke in world space
          if controller.activeStroke != nil || controller.selectionPreview != nil {
            var worldCtx = context
            worldCtx.translateBy(x: cameraOrigin.x, y: cameraOrigin.y)
            worldCtx.scaleBy(x: cameraZoom, y: cameraZoom)
            if let active = controller.activeStroke { CanvasSketchPathCache.draw(active, in: &worldCtx, cached: false) }
            for mark in controller.selectionPreview ?? [] {
              CanvasSketchPathCache.draw(mark, in: &worldCtx, cached: false)
            }
          }

          let trail = controller.eraserTrail
          if trail.count >= 2 {
            let samples = trail.enumerated().map { i, sample -> (pt: CGPoint, life: Double) in
              let point = CGPoint(x: sample.point.x * cameraZoom + cameraOrigin.x,
                y: sample.point.y * cameraZoom + cameraOrigin.y)
              let age = max(0, controller.laserClock - sample.timestamp)
              let remaining = max(0, 1 - age / CanvasSketchController.eraserLifetime)
              let progress = 1 - Double(trail.count - 1 - i) / 10
              let t = min(progress, remaining)
              return (point, t * (2 - t))
            }
            context.fill(Self.taperedRibbon(samples, maxRadius: 2.5), with: .color(.primary.opacity(0.2)))
          }

          if !holdingSpace, let cursor = controller.hoverCursor {
            let screen = cursor.screenPoint
            let erasing = cursor.tool == .eraser
            let diameter = erasing ? controller.eraserSize * 2
              : style.width * cameraZoom * (style.highlighter ? 1 : 4.25)
            let ring = Path(ellipseIn: CGRect(x: screen.x - diameter / 2, y: screen.y - diameter / 2,
              width: diameter, height: diameter))
            if erasing {
              context.fill(ring, with: .color(Color.white.opacity(0.75)))
              context.stroke(ring, with: .color(Color(red: 0.25, green: 0.28, blue: 0.34).opacity(0.86)),
                style: StrokeStyle(lineWidth: 1.35))
            } else {
              context.fill(ring, with: .color(style.displayColor.opacity(0.42)))
              context.stroke(ring, with: .color(AtlasPalette.ink.opacity(0.76)), style: StrokeStyle(lineWidth: 0.7))
            }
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
        eraseSweep: onEraseSweep, append: onCommit, replace: onReplace, replaceGroup: onReplaceGroup,
        insertCopies: onInsertCopies, commitErased: onCommitErased,
        passScroll: passScroll, passMagnify: passMagnify)
        .allowsHitTesting(!holdingSpace)
    }
    .onChange(of: tool) { _, next in
      let ids = next == .select ? controller.selection.ids : []
      controller.cancelActive()
      if !ids.isEmpty { controller.selection.ids = ids }
    }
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
  let onDown: (CGPoint, Int, Double?, CanvasSketchTool, NSEvent.ModifierFlags) -> Void
  let onDrag: (CGPoint, NSEvent.ModifierFlags, Double?) -> Void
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
    // AppKit has no coalesced mouse-history API. Request individual drag and
    // tablet events for the contact only, including cancellation and teardown.
    private var priorCoalescing: Bool?
    private var contact = false {
      didSet {
        if !contact, let previous = priorCoalescing {
          NSEvent.isMouseCoalescingEnabled = previous
          priorCoalescing = nil
        }
      }
    }
    private var tracking: NSTrackingArea?
    private var tabletMonitor: Any?
    private var effectiveTool: CanvasSketchTool {
      allowsStylusEraser ? stylus.effectiveTool(selected: tool) : tool
    }
    var onDown: ((CGPoint, Int, Double?, CanvasSketchTool, NSEvent.ModifierFlags) -> Void)?
    var onDrag: ((CGPoint, NSEvent.ModifierFlags, Double?) -> Void)?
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
      contact = false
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

    @objc private func windowResignedKey(_ notification: Notification) {
      if contact { contact = false; onUp?() }
      hideHover()
    }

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
        onDrag?(convert(event.locationInWindow, from: nil), event.modifierFlags, p)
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
      window?.reclaimCanvasKey()
      let pt = convert(event.locationInWindow, from: nil)
      let p = pressure(event)
      contact = true
      let tool = mouseTool(for: event)
      if (tool == .pen || tool == .eraser), priorCoalescing == nil {
        priorCoalescing = NSEvent.isMouseCoalescingEnabled
        NSEvent.isMouseCoalescingEnabled = false
      }
      hover(at: event.locationInWindow, tool: tool)
      // A click on the drawing surface ends ordinary field editing. Otherwise
      // the text undo manager keeps receiving shortcuts after a pen stroke.
      if CanvasHistoryRoute.isEditingText(in: window) {
        (window?.firstResponder as? NSTextInputClient)?.unmarkText()
        window?.makeFirstResponder(nil)
      }
      if let surface = CanvasHistoryRoute.canvas(in: window) { window?.makeFirstResponder(surface) }
      onDown?(pt, event.clickCount, p, tool, event.modifierFlags)
    }

    override func mouseDragged(with event: NSEvent) {
      guard contact && !suspended else { return }
      onDrag?(convert(event.locationInWindow, from: nil), event.modifierFlags, pressure(event))
      if mouseTool(for: event) == .eraser { hover(at: event.locationInWindow, tool: .eraser) }
    }

    override func mouseUp(with event: NSEvent) {
      guard contact && !suspended else { return }
      onDrag?(convert(event.locationInWindow, from: nil), event.modifierFlags, pressure(event))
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
  var onDuplicate: (() -> Void)? = nil
  var penControls: SketchPenControls?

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

  private func distance(_ points: [CanvasSketchPoint], _ i: Int) -> CGFloat {
    hypot(points[i].x - points[i-1].x, points[i].y - points[i-1].y)
  }

  private var showsFillOption: Bool {
    tool == .rectangle || tool == .ellipse || tool == .diamond || selected?.isShape == true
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
        .help("\(item.label) (\(item.shortcutLabel))")
        .accessibilityLabel(item.label)
      }

      Divider().frame(height: 16).padding(.horizontal, 2)

      if tool == .select, let onDuplicate {
        SketchDuplicateButton(selection: selection, action: onDuplicate)
      }
      if tool == .pen {
        penControls ?? SketchPenControls(style: $style)
      }
      HStack(spacing: 4) {
        ForEach(CanvasEdgeStyle.Ink.allCases, id: \.self) { swatch in
          Button {
            change {
              $0.ink = swatch
              $0.strokeHex = $0.highlighter ? swatch.hex : nil
            }
          } label: {
            Circle()
              .fill(swatch.color)
              .frame(width: 13.5, height: 13.5)
              .padding(2)
              .overlay {
                if current.strokeHex == nil && current.ink == swatch {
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
          Capsule(style: .circular).fill(current.displayColor).frame(width: 14, height: preset.rawValue)
            .frame(width: 18, height: 22)
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: current.width == preset.rawValue, horizontalPadding: 2))
        .help(preset.label)
        .accessibilityLabel(preset.label)
      }

      if let selected, selected.isConnector {
        Button {
          var edited = selected
          let points = selected.points
          if let i = points.indices.dropFirst().max(by: { distance(points, $0) < distance(points, $1) }) {
            let a = points[i - 1], b = points[i]
            edited.points.insert(.init(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), at: i)
            onReplace(selected, edited)
          }
        } label: { Image(systemName: "plus.circle") }
        .buttonStyle(.plain).help(AtlasL10n.Craft.addBend).accessibilityLabel(AtlasL10n.Craft.addBend)
      }
      if showsFillOption || tool == .line || tool == .arrow || selected?.isConnector == true {
        Button { change { $0.stroke = current.nextStroke } } label: {
          Canvas { context, size in
            var line = Path()
            line.move(to: CGPoint(x: 2, y: 10))
            line.addLine(to: CGPoint(x: size.width - 2, y: 10))
            context.stroke(line, with: .color(current.displayColor), style: StrokeStyle(lineWidth: 2, lineCap: .round,
              dash: current.stroke == .solid ? [] : current.stroke == .dashed ? [6, 4] : [0.01, 5]))
          }.frame(width: 30, height: 20)
        }
        .buttonStyle(.plain).help(current.strokeLabel).accessibilityLabel(current.strokeLabel)
      }

      if showsFillOption {
        Button {
          change { $0.fill = current.nextFill }
        } label: {
          Canvas { context, size in
            let box = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2)
            let border = Path(roundedRect: box, cornerRadius: 1.5)
            let color = GraphicsContext.Shading.color(current.displayColor)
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
