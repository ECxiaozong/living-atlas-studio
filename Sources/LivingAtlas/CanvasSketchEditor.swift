import AppKit
import AtlasCore
import SwiftUI

@MainActor final class CanvasSketchSelection: ObservableObject {
  @Published var id: String?
  // Only changes at the boundaries of a drag or text edit.
  @Published var hiddenID: String?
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

struct CanvasSketchStyle {
  var ink: CanvasEdgeStyle.Ink = .red
  var fill: CanvasSketchElement.FillStyle = .hachure
  var width: Double = CanvasSketchWidth.medium.rawValue

  init() {}
  init(_ element: CanvasSketchElement) {
    ink = element.ink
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
    copy.ink = ink
    copy.strokeWidth = width
    if copy.kind == .text && width != original.strokeWidth {
      copy.fontSize = original.textSize * pow(width / original.strokeWidth, 0.35)
    }
    if (copy.kind == .rectangle || copy.kind == .ellipse) && fill != original.effectiveFill {
      copy.fillStyle = fill
    }
    return copy
  }
}

struct CanvasSketchGesture {
  let original: CanvasSketchElement
  let down: CGPoint
  let handle: Int?

  func preview(at point: CGPoint, shift: Bool) -> CanvasSketchElement {
    let delta = CGSize(width: point.x - down.x, height: point.y - down.y)
    if let handle {
      let corner = original.handles[handle]
      return original.resized(handle: handle,
        to: CGPoint(x: corner.x + delta.width, y: corner.y + delta.height), proportional: shift)
    }
    return original.translated(by: delta)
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
      if mark.kind != .arrow {
        let box = Path(mark.geometryBounds)
        context.stroke(box, with: .color(AtlasPalette.blueInk),
          style: StrokeStyle(lineWidth: 1 / cameraZoom, dash: [5 / cameraZoom, 3 / cameraZoom]))
      }
      let radius = 3.7 / cameraZoom
      for point in mark.handles {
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
  let erase: (CGPoint) -> String?
  let append: (CanvasSketchElement) -> Void
  let replace: (CanvasSketchElement, CanvasSketchElement) -> Void
  let commitErased: (Set<String>) -> Void
  let passScroll: (NSEvent) -> Void
  let passMagnify: (NSEvent) -> Void

  private var selected: CanvasSketchElement? { sketches.first { $0.id == selection.id } }

  var body: some View {
    ZStack(alignment: .topLeading) {
      if tool == .select, controller.draft == nil, let mark = controller.activeStroke ?? selected {
        CanvasSketchSelectionChrome(mark: mark, cameraOrigin: cameraOrigin, cameraZoom: cameraZoom)
      }
      CanvasSketchInputCapture(tool: tool, suspended: holdingSpace, allowsStylusEraser: allowsStylusEraser,
        onDown: { down($0, $1, pressure: $2, effectiveTool: $3) }, onDrag: drag, onUp: up, onHover: hover,
        passScroll: passScroll, passMagnify: passMagnify)
        .accessibilityIdentifier("canvas.sketch.surface")

      if let draft = controller.draft, let point = draft.points.first {
        let size = draft.textLayout.size
        SketchTextEditor(draft: draft, zoom: cameraZoom,
          changed: { controller.draft?.text = $0 }, finish: finishText)
          .id(draft.id)
          .frame(width: max(130, size.width * cameraZoom + 15), height: max(28, size.height * cameraZoom + 8))
          .background(AtlasPalette.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .strokeBorder(AtlasPalette.gold.opacity(0.62), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
          }
          .offset(x: cameraOrigin.x + point.x * cameraZoom - 4, y: cameraOrigin.y + point.y * cameraZoom - 3)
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

  func down(_ screen: CGPoint, _ clicks: Int, pressure: Double? = nil, effectiveTool: CanvasSketchTool? = nil) {
    if controller.draft != nil { finishText(true); return }
    let tool = effectiveTool ?? self.tool
    controller.contactTool = tool
    let point = worldPoint(screen)
    if tool == .text {
      edit(CanvasSketchElement(kind: .text, points: [.init(point)], ink: style.ink,
        strokeWidth: style.width, text: "", fontSize: 17 * pow(style.width / 2.4, 0.35)), original: nil)
    } else if tool == .select {
      let handle = selected?.handles.firstIndex { hypot($0.x - point.x, $0.y - point.y) <= 7 / cameraZoom }
      let hit = sketches.last { mark in
        if mark.hitTest(worldPoint: point, tolerance: 6 / cameraZoom) { return true }
        switch mark.kind {
        case .rectangle: return mark.geometryBounds.contains(point)
        case .ellipse: return CGPath(ellipseIn: mark.geometryBounds, transform: nil).contains(point)
        default: return false
        }
      }
      let target = handle != nil ? selected : hit ?? (selected?.geometryBounds.contains(point) == true ? selected : nil)
      selection.id = target?.id
      guard let target else { return }
      if clicks == 2 && target.kind == .text { edit(target, original: target); return }
      controller.gesture = CanvasSketchGesture(original: target, down: point, handle: handle)
    } else {
      controller.beginStroke(tool: tool, worldPoint: point, ink: style.ink, fill: style.fill,
        width: style.width, pressure: pressure, onEraseProbe: erase)
    }
  }

  func drag(_ screen: CGPoint, _ shift: Bool, pressure: Double? = nil) {
    guard controller.draft == nil, let tool = controller.contactTool else { return }
    let point = worldPoint(screen)
    if let gesture = controller.gesture {
      if point == gesture.down && controller.activeStroke == nil { return }
      if selection.hiddenID == nil { selection.hiddenID = gesture.original.id }
      controller.activeStroke = gesture.preview(at: point, shift: shift)
    } else {
      controller.dragStroke(tool: tool, shift: shift, worldPoint: point, pressure: pressure, zoom: cameraZoom, onEraseProbe: erase)
    }
  }

  func up() {
    guard let tool = controller.contactTool else { return }
    controller.contactTool = nil
    if let gesture = controller.gesture {
      if let preview = controller.activeStroke, preview.isValid, preview != gesture.original {
        replace(gesture.original, preview)
      }
      controller.gesture = nil
      controller.activeStroke = nil
      selection.hiddenID = nil
    } else {
      controller.endStroke(tool: tool, zoom: cameraZoom, onCommit: append, onCommitErased: commitErased)
    }
  }

  private func edit(_ element: CanvasSketchElement, original: CanvasSketchElement?) {
    controller.gesture = nil
    controller.editingOriginal = original
    selection.hiddenID = original?.id
    controller.draft = element
  }

  func finishText(_ commit: Bool) {
    guard let draft = controller.draft else { return }
    if commit && draft.isValid {
      if let original = controller.editingOriginal {
        if draft != original { replace(original, draft) }
      } else { append(draft) }
    } else if commit, let original = controller.editingOriginal {
      commitErased([original.id])
    }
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
