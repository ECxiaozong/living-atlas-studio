import AppKit
import AtlasCore
import SwiftUI

enum ConnectAnchorSide: Equatable {
  case leading
  case trailing
  case top
  case bottom

  var label: String {
    switch self {
    case .leading: AtlasL10n.Canvas.从左侧拖出连线
    case .trailing: AtlasL10n.Canvas.从右侧拖出连线
    case .top: AtlasL10n.Craft.top
    case .bottom: AtlasL10n.Craft.bottom
    }
  }

  func point(on rect: CGRect, overhang: CGFloat = 0) -> CGPoint {
    switch self {
    case .top: CGPoint(x: rect.midX, y: rect.minY - overhang)
    case .bottom: CGPoint(x: rect.midX, y: rect.maxY + overhang)
    case .leading: CGPoint(x: rect.minX - overhang, y: rect.midY)
    case .trailing: CGPoint(x: rect.maxX + overhang, y: rect.midY)
    }
  }
}

struct CanvasDirectConnectDrag: Equatable {
  let sourceEntryID: String
  let anchorSide: ConnectAnchorSide
  var currentPoint: CGPoint
  var hoveredTargetEntryID: String?
}

enum CanvasDirectConnectGeometry {
  /// Intersects a ray from `rect`'s center toward `target` with `rect`'s perimeter.
  static func edgeAnchor(of rect: CGRect, toward target: CGPoint, inset: CGFloat = -2) -> CGPoint {
    let box = rect.insetBy(dx: inset, dy: inset)
    let cx = box.midX, cy = box.midY
    let dx = target.x - cx, dy = target.y - cy
    let hw = max(1, box.width / 2), hh = max(1, box.height / 2)
    if abs(dx) < 0.001 && abs(dy) < 0.001 { return CGPoint(x: cx, y: cy) }
    let tx = abs(dx) > 0.001 ? hw / abs(dx) : .greatestFiniteMagnitude
    let ty = abs(dy) > 0.001 ? hh / abs(dy) : .greatestFiniteMagnitude
    let t = min(tx, ty)
    return CGPoint(x: cx + dx * t, y: cy + dy * t)
  }

  /// Finds the topmost target entry under `point` (with generous magnetic snap margin).
  static func magneticTarget(
    at point: CGPoint,
    excluding sourceID: String,
    entries: [MapEntry],
    frameForEntry: (MapEntry) -> CGRect,
    snapMargin: CGFloat = 14
  ) -> MapEntry? {
    entries.last { entry in
      entry.id != sourceID && frameForEntry(entry).insetBy(dx: -snapMargin, dy: -snapMargin).contains(point)
    }
  }

  /// Clamps a floating popover center inside the visible canvas pane with safe margins.
  static func clampedPopoverCenter(
    between a: CGRect,
    and b: CGRect,
    popoverSize: CGSize,
    in paneSize: CGSize,
    margin: CGFloat = 18
  ) -> CGPoint {
    let midX = (a.midX + b.midX) / 2
    let midY = (a.midY + b.midY) / 2
    let minX = min(paneSize.width / 2, margin + popoverSize.width / 2)
    let maxX = max(paneSize.width / 2, paneSize.width - margin - popoverSize.width / 2)
    let minY = min(paneSize.height / 2, 54 + popoverSize.height / 2)
    let maxY = max(paneSize.height / 2, paneSize.height - 62 - popoverSize.height / 2)
    return CGPoint(
      x: min(max(midX, minX), maxX),
      y: min(max(midY, minY), maxY)
    )
  }
}

/// Subtle warm brass-gold perimeter handles mounted outside the active/hovered card so
/// they never interfere with WKWebView/PDFView hit testing inside cards.
struct CanvasDirectConnectHandles: View {
  let entry: MapEntry
  let rect: CGRect
  let drag: CanvasDirectConnectDrag?
  var canvasPoint: (CGPoint) -> CGPoint = { $0 }
  var acceptsHover: () -> Bool = { true }
  let onHandleHover: (Bool) -> Void
  let onDragChanged: (ConnectAnchorSide, CGPoint) -> Void
  let onDragEnded: (ConnectAnchorSide, CGPoint) -> Void

  var body: some View {
    ZStack(alignment: .topLeading) {
      handle(for: .top)
      handle(for: .bottom)
      handle(for: .leading)
      handle(for: .trailing)
    }
  }

  private func handle(for side: ConnectAnchorSide) -> some View {
    let isActive = drag?.sourceEntryID == entry.id && drag?.anchorSide == side
    let center = side.point(on: rect, overhang: 5)
    return DirectConnectHandleDot(
      side: side,
      active: isActive,
      acceptsHover: acceptsHover,
      onHoverChanged: onHandleHover,
      onChanged: { point in onDragChanged(side, canvasPoint(point)) },
      onEnded: { point in onDragEnded(side, canvasPoint(point)) }
    )
    .position(center)
  }
}

private struct DirectConnectHandleDot: View {
  let side: ConnectAnchorSide
  let active: Bool
  let acceptsHover: () -> Bool
  let onHoverChanged: (Bool) -> Void
  let onChanged: (CGPoint) -> Void
  let onEnded: (CGPoint) -> Void
  @ViewState private var hovered = false

  var body: some View {
    let lit = active || hovered
    ZStack {
      Circle()
        .fill(AtlasPalette.gold.opacity(lit ? 0.24 : 0.0))
        .frame(width: lit ? 20 : 12, height: lit ? 20 : 12)
      Circle()
        .fill(lit ? AtlasPalette.gold : AtlasPalette.paper)
        .frame(width: lit ? 10 : 8.5, height: lit ? 10 : 8.5)
        .overlay {
          Circle()
            .stroke(AtlasPalette.gold.opacity(lit ? 1.0 : 0.85), lineWidth: 1.5)
        }
        .shadow(color: Color(red: 0.22, green: 0.17, blue: 0.11).opacity(0.18), radius: 2.5, y: 1)
    }
    .frame(width: 26, height: 26)
    .overlay {
      DirectConnectInput(label: side.label,
        hovered: { inside in
          guard acceptsHover() else { return }
          hovered = inside
          onHoverChanged(inside)
        }, changed: onChanged, ended: onEnded)
    }
    .help(AtlasL10n.Craft.handle)
  }
}

private struct DirectConnectInput: NSViewRepresentable {
  let label: String
  let hovered: (Bool) -> Void
  let changed, ended: (CGPoint) -> Void

  func makeNSView(context: Context) -> ConnectHitSurface {
    let view = ConnectHitSurface()
    view.setAccessibilityElement(true)
    view.setAccessibilityRole(.handle)
    return view
  }

  func updateNSView(_ view: ConnectHitSurface, context: Context) {
    view.setAccessibilityLabel(label)
    view.hovered = hovered
    view.changed = changed
    view.ended = ended
  }
}

private final class ConnectHitSurface: NSView {
  var hovered: ((Bool) -> Void)?
  var changed, ended: ((CGPoint) -> Void)?
  private var start: CGPoint?
  private var dragging = false

  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    if let event = NSApp.currentEvent, event.type == .scrollWheel || event.type == .magnify
        || event.modifierFlags.contains(.option) { return nil }
    return super.hitTest(point)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self))
  }

  override func mouseEntered(with event: NSEvent) { hovered?(true) }
  override func mouseExited(with event: NSEvent) { hovered?(false) }

  override func mouseDown(with event: NSEvent) {
    start = event.locationInWindow
    dragging = false
  }

  override func mouseDragged(with event: NSEvent) {
    let point = event.locationInWindow
    guard let start, dragging || hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
    dragging = true
    changed?(point)
  }

  override func mouseUp(with event: NSEvent) {
    if dragging { ended?(event.locationInWindow) }
    dragging = false
    start = nil
  }
}

/// Live preview while the pointer drags from a card to its target.
struct CanvasDirectConnectOverlay: View {
  let drag: CanvasDirectConnectDrag?
  let entries: [MapEntry]
  let frameForEntry: (MapEntry) -> CGRect

  var body: some View {
    let entryMap = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    if let drag, let source = entryMap[drag.sourceEntryID] {
      let sourceRect = frameForEntry(source)
      let targetEntry = drag.hoveredTargetEntryID.flatMap { entryMap[$0] }
      let targetRect = targetEntry.map(frameForEntry)
      let startPoint = drag.anchorSide.point(on: sourceRect, overhang: 2)
      let endPoint: CGPoint = {
        if let targetRect {
          return CanvasDirectConnectGeometry.edgeAnchor(of: targetRect, toward: startPoint, inset: -3)
        }
        return drag.currentPoint
      }()

      ZStack(alignment: .topLeading) {
        Canvas { context, _ in
          if let targetRect {
            let halo = Path(roundedRect: targetRect.insetBy(dx: -3, dy: -3), cornerRadius: 13)
            context.stroke(halo, with: .color(AtlasPalette.gold.opacity(0.28)), lineWidth: 6)
            context.stroke(
              halo,
              with: .color(AtlasPalette.gold.opacity(0.92)),
              style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
            )
          }

          drawArc(
            in: &context,
            from: startPoint,
            to: endPoint,
            directed: true,
            snapped: targetRect != nil
          )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)

        if let targetRect {
          Text(AtlasL10n.Canvas.松开建立关系)
            .font(AtlasTypeface.reading.font(11.5).weight(.medium))
            .foregroundStyle(Color.white)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background { Capsule(style: .continuous).fill(AtlasPalette.blueInk) }
            .shadow(color: Color(red: 0.22, green: 0.17, blue: 0.11).opacity(0.16), radius: 4, y: 1.5)
            .position(x: targetRect.midX, y: targetRect.minY - 16)
            .allowsHitTesting(false)
        }
      }
    }
  }

  private func drawArc(
    in context: inout GraphicsContext,
    from p: CGPoint,
    to q: CGPoint,
    directed: Bool,
    snapped: Bool
  ) {
    let dist = hypot(q.x - p.x, q.y - p.y)
    let lift = min(40, max(14, dist * 0.16))
    let ctrl = CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2 - lift)

    var arc = Path()
    arc.move(to: p)
    arc.addQuadCurve(to: q, control: ctrl)

    context.stroke(
      arc,
      with: .color(AtlasPalette.gold.opacity(snapped ? 0.30 : 0.18)),
      style: StrokeStyle(lineWidth: snapped ? 5.5 : 4.0, lineCap: .round)
    )
    context.stroke(
      arc,
      with: .color(AtlasPalette.gold.opacity(snapped ? 0.96 : 0.82)),
      style: StrokeStyle(lineWidth: snapped ? 2.0 : 1.65, lineCap: .round, dash: [6, 4])
    )

    let startRing = Path(ellipseIn: CGRect(x: p.x - 3.8, y: p.y - 3.8, width: 7.6, height: 7.6))
    context.fill(startRing, with: .color(AtlasPalette.paper))
    context.stroke(startRing, with: .color(AtlasPalette.gold), lineWidth: 1.6)

    if directed {
      let angle = atan2(q.y - ctrl.y, q.x - ctrl.x)
      var tip = Path()
      tip.move(to: CGPoint(x: q.x - cos(angle - 0.45) * 9.0, y: q.y - sin(angle - 0.45) * 9.0))
      tip.addLine(to: q)
      tip.addLine(to: CGPoint(x: q.x - cos(angle + 0.45) * 9.0, y: q.y - sin(angle + 0.45) * 9.0))
      context.stroke(tip, with: .color(AtlasPalette.gold), lineWidth: 1.9)
    } else {
      let endRing = Path(ellipseIn: CGRect(x: q.x - 3.8, y: q.y - 3.8, width: 7.6, height: 7.6))
      context.fill(endRing, with: .color(AtlasPalette.paper))
      context.stroke(endRing, with: .color(AtlasPalette.gold), lineWidth: 1.6)
    }
  }
}

/// Compact in-place parchment relation type picker floating right between two connected cards.
