import AppKit
import AtlasCore
import SwiftUI

private enum ClassroomStatsKey: EnvironmentKey {
  static let defaultValue: ClassroomTelemetry.Context? = nil
}

extension EnvironmentValues {
  var classroomTelemetry: ClassroomTelemetry.Context? {
    get { self[ClassroomStatsKey.self] }
    set { self[ClassroomStatsKey.self] = newValue }
  }
}

@MainActor final class CanvasSketchSelection: ObservableObject {
  @Published var ids = Set<String>()
  var id: String? {
    get { ids.count == 1 ? ids.first : nil }
    set { ids = newValue.map { [$0] } ?? [] }
  }
  // Only changes at the boundaries of a drag or text edit.
  @Published var hiddenIDs = Set<String>()
  var hiddenID: String? {
    get { hiddenIDs.count == 1 ? hiddenIDs.first : nil }
    set { hiddenIDs = newValue.map { [$0] } ?? [] }
  }
  // The controller subtracts hits only on Option-restore. Latch that
  // transition until lift, even if Option has already been released.
  var restoredDuringErase = false
  @Published var erasingIDs = Set<String>() {
    willSet { if newValue.count < erasingIDs.count { restoredDuringErase = true } }
  }
  func reset() {
    id = nil
    hiddenID = nil
  }
}

enum CanvasSketchWidth: Double, CaseIterable {
  case thin = 1.6, medium = 2.4, bold = 3.8
  var label: String {
    switch self {
    case .thin: AtlasL10n.Craft.sketchThin
    case .medium: AtlasL10n.Craft.sketchMedium
    case .bold: AtlasL10n.Craft.sketchBold
    }
  }
}

struct CanvasSketchStyle: Codable, Equatable {
  var strokeHex: String?
  var strokeOpacity: Double?
  var slot: Int?
  var roughness: Double?
  var thinning: Double?
  var highlighter = false
  static func pen(_ index: Int) -> Self {
    var style = Self()
    style.slot = index
    switch index {
    case 2: style.ink = .red; style.width = 1.2
    case 3: style.ink = .ocean; style.width = 1
    case 4: style.ink = .green; style.width = 1.4
    case 5: style.ink = .ink; style.width = 14; style.highlighter = true
    default: style.ink = .ink; style.width = 1
    }
    style.thinning = style.highlighter ? 0 : 0.6
    style.roughness = 0
    style.fill = .none
    return style
  }
  var ink: CanvasEdgeStyle.Ink = .red
  var fill: CanvasSketchElement.FillStyle = .hachure
  var stroke: CanvasSketchElement.StrokeStyleKind = .solid
  var nextStroke: CanvasSketchElement.StrokeStyleKind {
    switch stroke { case .solid: .dashed; case .dashed: .dotted; case .dotted: .solid }
  }
  var strokeLabel: String {
    switch stroke {
    case .solid: AtlasL10n.Craft.solid
    case .dashed: AtlasL10n.Craft.dashed
    case .dotted: AtlasL10n.Craft.dotted
    }
  }
  var width: Double = CanvasSketchWidth.medium.rawValue

  init() {}
  init(_ element: CanvasSketchElement) {
    strokeHex = element.strokeHex
    strokeOpacity = element.strokeOpacity
    roughness = element.roughness
    thinning = element.thinning
    highlighter = element.isHighlighter == true
    ink = element.ink
    stroke = element.strokeStyle ?? .solid
    fill = element.effectiveFill
    width = element.strokeWidth
  }

  var nextFill: CanvasSketchElement.FillStyle {
    switch fill { case .none: .solid; case .solid: .hachure; case .hachure: .none }
  }

  var fillLabel: String {
    switch fill {
    case .none: AtlasL10n.Craft.sketchNoFill
    case .solid: AtlasL10n.Craft.sketchSolid
    case .hachure: AtlasL10n.Craft.sketchHachure
    }
  }

  func applying(to original: CanvasSketchElement) -> CanvasSketchElement {
    var copy = original
    copy.strokeHex = strokeHex
    copy.strokeOpacity = strokeOpacity
    if copy.kind == .freehand {
      copy.thinning = thinning
      copy.isHighlighter = highlighter ? true : nil
    }
    copy.roughness = roughness
    copy.ink = ink
    copy.strokeWidth = width
    if copy.kind == .text && width != original.strokeWidth {
      copy.fontSize = original.textSize * pow(width / original.strokeWidth, 0.35)
    }
    if copy.isConnector || copy.isShape { copy.strokeStyle = stroke }
    if copy.isShape && fill != original.effectiveFill {
      copy.fillStyle = fill
    }
    return copy
  }
}

private extension CGRect {
  // CGRect.contains rejects empty rectangles such as horizontal freehand strokes.
  func encloses(_ box: CGRect) -> Bool {
    box.minX >= minX && box.maxX <= maxX && box.minY >= minY && box.maxY <= maxY
  }
}

struct CanvasSketchGesture {
  let originals: [CanvasSketchElement]
  let frame: CanvasSketchElement
  let down: CGPoint
  let handle: Int?
  var copying = false

  static func outline(_ marks: [CanvasSketchElement]) -> CanvasSketchElement? {
    guard marks.count > 1 || marks.first?.kind == .diamond else { return marks.first }
    let box = marks.reduce(CGRect.null) { $0.union($1.geometryBounds) }
    return CanvasSketchElement(id: "selection", kind: .rectangle, points: [
      .init(x: box.minX, y: box.minY), .init(x: box.maxX, y: box.maxY)
    ], seed: 1)
  }

  static func grips(_ frame: CanvasSketchElement, zoom: CGFloat) -> [(Int, CGPoint)] {
    var result = Array(frame.handles.enumerated()).map { ($0.offset, $0.element) }
    guard !frame.isConnector, frame.kind != .text else { return result }
    let box = frame.geometryBounds
    if box.width * zoom > 48 {
      result += [(4, CGPoint(x: box.midX, y: box.minY)), (6, CGPoint(x: box.midX, y: box.maxY))]
    }
    if box.height * zoom > 48 {
      result += [(5, CGPoint(x: box.maxX, y: box.midY)), (7, CGPoint(x: box.minX, y: box.midY))]
    }
    return result
  }

  func preview(at point: CGPoint, shift: Bool, centered: Bool) -> [CanvasSketchElement] {
    var delta = CGSize(width: point.x - down.x, height: point.y - down.y)
    guard let handle else {
      if shift {
        if abs(delta.width) >= abs(delta.height) { delta.height = 0 } else { delta.width = 0 }
      }
      return originals.map { $0.translated(by: delta) }
    }
    if frame.isConnector || frame.kind == .text {
      let corner = frame.handles[handle]
      return [frame.resized(handle: handle,
        to: CGPoint(x: corner.x + delta.width, y: corner.y + delta.height), proportional: shift)]
    }
    let box = frame.geometryBounds
    let center = CGPoint(x: box.midX, y: box.midY)
    let x = [0, 3, 7].contains(handle) ? -1.0 : [1, 2, 5].contains(handle) ? 1.0 : 0
    let y = [0, 1, 4].contains(handle) ? -1.0 : [2, 3, 6].contains(handle) ? 1.0 : 0
    let anchor = centered ? center : CGPoint(x: center.x - x * box.width / 2, y: center.y - y * box.height / 2)
    let dx = x * box.width / (centered ? 2 : 1)
    let dy = y * box.height / (centered ? 2 : 1)
    var sx = dx == 0 ? 1 : 1 + delta.width / dx
    var sy = dy == 0 ? 1 : 1 + delta.height / dy
    if shift || originals.contains(where: { $0.kind == .text }) {
      let scale = 1 + (delta.width * dx + delta.height * dy) / max(1, dx * dx + dy * dy)
      sx = max(0.01, scale)
      sy = sx
    }
    return originals.map { mark in
      var copy = mark
      copy.points = mark.points.map {
        .init(x: anchor.x + ($0.x - anchor.x) * sx, y: anchor.y + ($0.y - anchor.y) * sy, p: $0.p)
      }
      if mark.kind == .text { copy.fontSize = max(1, mark.textSize * sx) }
      return copy
    }
  }
}

struct CanvasSketchSelectionChrome: View {
  let mark: CanvasSketchElement
  let cameraOrigin: CGPoint
  let cameraZoom: CGFloat

  var body: some View {
    Canvas { context, _ in
      context.translateBy(x: cameraOrigin.x, y: cameraOrigin.y)
      context.scaleBy(x: cameraZoom, y: cameraZoom)
      if !mark.isConnector {
        let box = Path(mark.geometryBounds)
        context.stroke(box, with: .color(AtlasPalette.blueInk),
          style: StrokeStyle(lineWidth: 1 / cameraZoom, dash: [5 / cameraZoom, 3 / cameraZoom]))
      }
      let radius = 5 / cameraZoom
      for (_, point) in CanvasSketchGesture.grips(mark, zoom: cameraZoom) {
        let box = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        let path = Path(roundedRect: box, cornerRadius: 1.2 / cameraZoom)
        context.fill(path, with: .color(.white))
        context.stroke(path, with: .color(CanvasEdgeStyle.Ink.brass.color), lineWidth: 1.4 / cameraZoom)
      }
    }
    .allowsHitTesting(false)
  }
}

struct CanvasSketchEditor: View {
  @Environment(\.classroomTelemetry) private var telemetry
  @ObservedObject var controller: CanvasSketchController
  @ObservedObject var selection: CanvasSketchSelection
  let tool: CanvasSketchTool
  let style: CanvasSketchStyle
  var holdingSpace = false
  var allowsStylusEraser = true
  let sketches: [CanvasSketchElement]
  let cameraOrigin: CGPoint
  let cameraZoom: CGFloat
  let worldPoint: (CGPoint) -> CGPoint
  let eraseSweep: (CGPoint, CGPoint) -> Set<String>
  let append: (CanvasSketchElement) -> Void
  let replace: (CanvasSketchElement, CanvasSketchElement) -> Void
  var replaceGroup: (([CanvasSketchElement], [CanvasSketchElement]) -> Void)? = nil
  var insertCopies: (([CanvasSketchElement]) -> Void)? = nil
  let commitErased: (Set<String>) -> Void
  let passScroll: (NSEvent) -> Void
  let passMagnify: (NSEvent) -> Void

  private var selected: [CanvasSketchElement] {
    guard !selection.ids.isEmpty else { return [] }
    return sketches.filter { selection.ids.contains($0.id) }
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      if tool == .select, controller.draft == nil {
        if let rect = controller.marquee {
          Canvas { context, _ in
            context.translateBy(x: cameraOrigin.x, y: cameraOrigin.y)
            context.scaleBy(x: cameraZoom, y: cameraZoom)
            for mark in controller.boxIndex.visible(sketches, in: rect) where rect.encloses(mark.geometryBounds) {
              let path = Path(mark.geometryBounds.insetBy(dx: -3 / cameraZoom, dy: -3 / cameraZoom))
              context.stroke(path, with: .color(AtlasPalette.blueInk.opacity(0.7)), lineWidth: 1 / cameraZoom)
            }
            context.fill(Path(rect), with: .color(AtlasPalette.blueInk.opacity(0.09)))
            context.stroke(Path(rect), with: .color(AtlasPalette.blueInk), lineWidth: 1 / cameraZoom)
          }.allowsHitTesting(false)
        } else if let mark = CanvasSketchGesture.outline(controller.selectionPreview ?? selected) {
          CanvasSketchSelectionChrome(mark: mark, cameraOrigin: cameraOrigin, cameraZoom: cameraZoom)
        }
      }
      CanvasSketchInputCapture(tool: tool, suspended: holdingSpace, allowsStylusEraser: allowsStylusEraser,
        onDown: { down($0, $1, pressure: $2, effectiveTool: $3, modifiers: $4) }, onDrag: {
          drag($0, $1.contains(.shift), pressure: $2, restore: $1.contains(.option))
        }, onUp: up, onHover: hover,
        passScroll: passScroll, passMagnify: passMagnify)
        .accessibilityIdentifier("canvas.sketch.surface")

      if let draft = controller.draft, let point = draft.points.first {
        let size = draft.textLayout.size
        let width = max(130, size.width * cameraZoom + 15)
        let height = max(28, size.height * cameraZoom + 8)
        let x = draft.kind == .text ? point.x * cameraZoom - 4 : draft.labelCenter.x * cameraZoom - width / 2
        let y = draft.kind == .text ? point.y * cameraZoom - 3 : draft.labelCenter.y * cameraZoom - height / 2
        SketchTextEditor(draft: draft, zoom: cameraZoom,
          changed: { controller.draft?.text = $0 }, finish: finishText)
          .id(draft.id)
          .frame(width: width, height: height)
          .background(AtlasPalette.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .strokeBorder(AtlasPalette.gold.opacity(0.62), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
          }
          .offset(x: cameraOrigin.x + x, y: cameraOrigin.y + y)
      }
    }
    .onChange(of: holdingSpace) { _, held in
      if held {
        controller.hoverCursor = nil
        up()
      }
    }
  }

  func hover(_ screen: CGPoint?, _ tool: CanvasSketchTool) {
    let cursor = screen.map { CanvasSketchController.HoverCursor(worldPoint: worldPoint($0), screenPoint: $0, tool: tool) }
    if controller.hoverCursor != cursor { controller.hoverCursor = cursor }
  }

  func down(_ screen: CGPoint, _ clicks: Int, pressure: Double? = nil, effectiveTool: CanvasSketchTool? = nil, modifiers: NSEvent.ModifierFlags = []) {
    if controller.draft != nil { finishText(true); return }
    let tool = effectiveTool ?? self.tool
    controller.contactTool = tool
    if tool == .eraser { selection.restoredDuringErase = false }
    let point = worldPoint(screen)
    if tool == .text {
      edit(CanvasSketchElement(kind: .text, points: [.init(point)], ink: style.ink,
        strokeWidth: style.width, text: "", fontSize: 17 * pow(style.width / 2.4, 0.35)), original: nil)
    } else if tool == .select {
      let current = selected
      let frame = CanvasSketchGesture.outline(current)
      let copying = modifiers.contains(.option) && insertCopies != nil
      let additive = modifiers.contains(.shift) && !copying
      let forceBox = modifiers.contains(.command)
      let handle = frame.flatMap { frame in
        CanvasSketchGesture.grips(frame, zoom: cameraZoom)
          .map { ($0.0, hypot($0.1.x - point.x, $0.1.y - point.y)) }
          .filter { $0.1 <= 10 / cameraZoom }.min { $0.1 < $1.1 }?.0
      }
      if !forceBox, let frame, handle != nil || (!additive && current.count > 1 && frame.geometryBounds.contains(point)) {
        controller.gesture = CanvasSketchGesture(originals: current, frame: frame, down: point, handle: handle, copying: copying && handle == nil)
        return
      }
      let hit = forceBox ? nil : sketches.last { mark in
        mark.hitTest(worldPoint: point, tolerance: 6 / cameraZoom)
      } ?? (clicks == 2 ? enclosingShape(at: point) : nil)
      if additive, let hit {
        selection.ids.formSymmetricDifference([hit.id])
        return
      }
      let inside = !forceBox && !additive && frame?.geometryBounds.contains(point) == true
      guard let target = hit ?? (inside ? current.first : nil) else {
        if !additive { selection.ids = [] }
        controller.marqueeStart = point
        controller.marqueeCanClick = !forceBox && !additive
        controller.marquee = CGRect(origin: point, size: .zero)
        return
      }
      if telemetry?.blackboard == true, let diagram = target.diagramID, clicks == 1, replaceGroup != nil {
        let parts = sketches.filter { $0.diagramID == diagram }
        if parts.count > 1, let frame = CanvasSketchGesture.outline(parts) {
          selection.ids = Set(parts.map(\.id))
          controller.gesture = CanvasSketchGesture(originals: parts, frame: frame, down: point, handle: nil, copying: copying)
          return
        }
      }
      selection.id = target.id
      if !copying && clicks == 2 && target.kind != .freehand { edit(target, original: target); return }
      controller.gesture = CanvasSketchGesture(originals: [target], frame: target, down: point, handle: nil, copying: copying)
    } else {
      controller.beginStroke(tool: tool, worldPoint: point, ink: style.ink, fill: style.fill,
        width: style.highlighter && tool != .pen ? 1.2 : style.width, strokeStyle: style.stroke,
        pressure: pressure, roughness: style.roughness, thinning: style.thinning,
        highlight: style.highlighter && tool == .pen, strokeHex: style.strokeHex,
        strokeOpacity: style.highlighter && tool != .pen ? nil : style.strokeOpacity, onEraseSweep: eraseSweep)
    }
  }

  private func enclosingShape(at point: CGPoint) -> CanvasSketchElement? {
    sketches.last { mark in
      guard mark.isShape, mark.geometryBounds.contains(point) else { return false }
      switch mark.kind {
      case .rectangle: return true
      case .diamond: return mark.containsDiamond(point)
      case .ellipse: return CGPath(ellipseIn: mark.geometryBounds, transform: nil).contains(point)
      default: return false
      }
    }
  }

  func drag(_ screen: CGPoint, _ shift: Bool, pressure: Double? = nil, restore: Bool = false) {
    guard controller.draft == nil, let tool = controller.contactTool else { return }
    let point = worldPoint(screen)
    if let start = controller.marqueeStart {
      controller.marquee = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
        width: abs(point.x - start.x), height: abs(point.y - start.y))
    } else if let gesture = controller.gesture {
      if point == gesture.down && controller.selectionPreview == nil { return }
      // Latch Option until lift. A tablet can release the modifier before mouseUp.
      if gesture.handle == nil && (gesture.copying || (restore && insertCopies != nil)) {
        if !gesture.copying { controller.gesture?.copying = true }
        if !selection.hiddenIDs.isEmpty { selection.hiddenIDs = [] }
        if hypot(point.x - gesture.down.x, point.y - gesture.down.y) * cameraZoom < 3 {
          controller.selectionPreview = nil
          return
        }
      } else if selection.hiddenIDs.isEmpty { selection.hiddenIDs = selection.ids }
      controller.selectionPreview = gesture.preview(at: point, shift: shift, centered: restore)
    } else {
      controller.dragStroke(tool: tool, shift: shift, worldPoint: point, pressure: pressure, zoom: cameraZoom, restore: restore, onEraseSweep: eraseSweep)
    }
  }

  func up() {
    guard let tool = controller.contactTool else { return }
    controller.contactTool = nil
    if let rect = controller.marquee {
      let start = controller.marqueeStart
      controller.marquee = nil
      controller.marqueeStart = nil
      if controller.marqueeCanClick, let start, max(rect.width, rect.height) * cameraZoom < 3 {
        selection.id = enclosingShape(at: start)?.id
        return
      }
      guard !rect.isEmpty else { return }
      selection.ids.formUnion(controller.boxIndex.visible(sketches, in: rect).compactMap {
        rect.encloses($0.geometryBounds) ? $0.id : nil
      })
    } else if let gesture = controller.gesture {
      if let preview = controller.selectionPreview, preview.allSatisfy(\.isValid), preview != gesture.originals {
        if gesture.copying { insertCopies?(preview) }
        else if preview.count == 1 { replace(gesture.originals[0], preview[0]) }
        else { replaceGroup?(gesture.originals, preview) }
      }
      controller.gesture = nil
      controller.selectionPreview = nil
      selection.hiddenIDs = []
    } else {
      if tool == .eraser {
        controller.finishErase(telemetry: telemetry, commit: commitErased)
        return
      }
      controller.endStroke(tool: tool, zoom: cameraZoom, onCommit: { mark in
        let detail: ClassroomTelemetry.Detail = tool == .pen ? style.slot.map { .pen($0) } ?? .tool(.pen) : .tool(tool)
        telemetry?.record(.stroke, .canvas, detail)
        append(mark)
      }, onCommitErased: commitErased)
    }
  }

  private func edit(_ element: CanvasSketchElement, original: CanvasSketchElement?) {
    controller.gesture = nil
    controller.editingOriginal = original
    selection.hiddenID = element.kind == .text ? original?.id : nil
    controller.draft = element
  }

  func finishText(_ commit: Bool) {
    guard let draft = controller.draft else { return }
    if commit && draft.isValid {
      if let original = controller.editingOriginal {
        if draft != original { replace(original, draft) }
      } else {
        telemetry?.record(.stroke, .canvas, .tool(.text))
        append(draft)
      }
    } else if commit, let original = controller.editingOriginal {
      commitErased([original.id])
    }
    if !commit { selection.reset() }
    controller.draft = nil
    controller.editingOriginal = nil
    selection.hiddenID = nil
  }
}

/// Native input preserves marked text, multiline editing and the text undo domain.
private struct SketchTextEditor: NSViewRepresentable {
  let draft: CanvasSketchElement
  let zoom: CGFloat
  let changed: (String) -> Void
  let finish: (Bool) -> Void

  func makeNSView(context: Context) -> Editor {
    let view = Editor()
    view.isRichText = false
    view.allowsUndo = true
    view.isHorizontallyResizable = false
    view.isVerticallyResizable = false
    view.textContainer?.widthTracksTextView = false
    view.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.textContainer?.lineFragmentPadding = 0
    view.textContainerInset = CGSize(width: 4, height: 3)
    view.drawsBackground = false
    view.backgroundColor = .clear
    view.string = draft.text ?? ""
    if draft.kind != .text {
      view.textContainer?.widthTracksTextView = true
      view.alignment = .center
    }
    view.setAccessibilityLabel(AtlasL10n.Craft.sketchText)
    return view
  }

  func updateNSView(_ view: Editor, context: Context) {
    view.changed = changed
    view.finish = finish
    let font = AtlasTypeface.reading.sketchFont(draft.textSize * zoom)
    if view.font != font { view.font = font }
    let color = NSColor(draft.ink.color)
    if view.textColor != color { view.textColor = color }
  }

  final class Editor: NSTextView {
    var changed: ((String) -> Void)?
    var finish: ((Bool) -> Void)?
    private var outsideMonitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor); self.outsideMonitor = nil }
      guard let window else { return }
      DispatchQueue.main.async { [weak self, weak window] in
        guard let self, let window, self.window === window else { return }
        window.makeFirstResponder(self)
        self.setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
      }
      outsideMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
        guard let self, let window = self.window, event.window === window,
              !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
        let root = window.contentView
        let hit = root?.hitTest(root?.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        self.endEditing(true)
        return hit is CanvasSketchInputCapture.SketchInputView ? nil : event
      }
    }

    override func didChangeText() { super.didChangeText(); changed?(string) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      if [36, 76].contains(event.keyCode), event.modifierFlags.contains(.command), !hasMarkedText() {
        endEditing(true)
        return true
      }
      return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
      if !hasMarkedText(), event.keyCode == 53 { endEditing(false); return }
      if !hasMarkedText(), [36, 76].contains(event.keyCode), event.modifierFlags.contains(.command) {
        endEditing(true); return
      }
      super.keyDown(with: event)
    }

    private func endEditing(_ commit: Bool) {
      if commit { unmarkText(); changed?(string) }
      let window = window
      window?.makeFirstResponder(nil)
      finish?(commit)
      if let surface = CanvasHistoryRoute.canvas(in: window) { window?.makeFirstResponder(surface) }
    }
  }
}
