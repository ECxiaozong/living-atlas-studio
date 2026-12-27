import AppKit
import AtlasCore
import SwiftUI

/// Geometry is in the settled camera's coordinates, like the edge and region layers.
/// The enclosing CanvasCameraLayer moves the whole surface during a gesture.
struct DenseOverview: View {
  struct Card: Identifiable {
    let entry: MapEntry
    let rect: CGRect
    let paper: BoardNodePaper
    let title: String
    let label: String
    let spotlight: Bool?
    let threadOpacity: Double
    var id: String { entry.id }
    var opacity: Double { spotlight.map { $0 ? 1 : 0.22 } ?? threadOpacity }
  }

  let cards: [Card]
  let zoom: CGFloat
  let focus: (MapEntry) -> Void
  let hover: (String, Bool) -> Void

  func hit(_ point: CGPoint) -> MapEntry? {
    cards.last { $0.rect.contains(point) }?.entry
  }

  var body: some View {
    Canvas { context, _ in
      let margin = CanvasHydration.gestureMargin
      context.translateBy(x: margin, y: margin)
      draw(in: &context)
    }
    .lineLimit(1)
    .padding(-CanvasHydration.gestureMargin)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .overlay { Input(overview: self) }
  }

  private struct Input: NSViewRepresentable {
    let overview: DenseOverview
    func makeNSView(context: Context) -> OverviewHitSurface {
      let view = OverviewHitSurface()
      view.setAccessibilityElement(true)
      view.setAccessibilityRole(.group)
      return view
    }
    func updateNSView(_ view: OverviewHitSurface, context: Context) { view.overview = overview }
  }

  func draw(in context: inout GraphicsContext) {
    let root = AtlasTypeface.reading.font(max(6, 20 * zoom)).weight(.bold)
    let base = AtlasTypeface.reading.font(max(6, 17 * zoom))
    let bold = base.weight(.bold), medium = base.weight(.medium)
    let infinite = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
    let rootHeight = context.resolve(Text("Ag").font(root)).measure(in: infinite).height
    let boldHeight = context.resolve(Text("Ag").font(bold)).measure(in: infinite).height
    let mediumHeight = context.resolve(Text("Ag").font(medium)).measure(in: infinite).height
    let shadow = GraphicsContext.Shading.color(AtlasPalette.shadowInk.opacity(0.12))
    let branchPaper = GraphicsContext.Shading.color(AtlasPalette.adaptive(0xFFFDF9, WarmObsidian.paper))
    let shape = RoundedRectangle(cornerRadius: max(2, 8 * zoom), style: .continuous)
    func drawCard(_ card: Card, in layer: inout GraphicsContext) {
      let rect = card.rect, paper = card.paper
      let level = paper.level, style = paper.mineral
      let path = shape.path(in: rect)
      layer.fill(shape.path(in: rect.offsetBy(dx: 0, dy: zoom)), with: shadow)
      switch level {
      case .root:
        layer.fill(path, with: .linearGradient(Gradient(colors: [style.badgeBg, style.root]),
          startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
      case .sticky:
        layer.fill(path, with: .color(AtlasPalette.stickyPaper))
        let tab = CGRect(x: rect.midX - 23 * zoom, y: rect.minY + 2 * zoom,
          width: 46 * zoom, height: max(1, 3 * zoom))
        layer.fill(Capsule(style: .circular).path(in: tab), with: .color(AtlasPalette.stickyLine.opacity(0.74)))
      case .branch:
        layer.fill(path, with: branchPaper)
        layer.fill(path, with: .color(style.stroke.opacity(0.065)))
      case .leaf:
        layer.fill(path, with: .color(AtlasPalette.paper))
      }
      let bound = level == .root || level == .branch
      if bound {
        let inset = (level == .root ? 5 : 6) * zoom
        let binding = CGRect(x: rect.minX + 3 * zoom, y: rect.minY + inset,
          width: level == .root ? max(1.8, 3.5 * zoom) : max(1.5, 3 * zoom),
          height: max(0, rect.height - 2 * inset))
        layer.fill(Capsule(style: .circular).path(in: binding), with: .color(style.stroke.opacity(level == .root ? 0.82 : 0.76)))
      }
      layer.stroke(shape.inset(by: paper.borderWidth / 2).path(in: rect),
        with: .color(paper.borderColor), lineWidth: paper.borderWidth)
      if rect.width > 38, rect.height > 10 {
        let font = level == .root ? root : level == .leaf ? medium : bold
        let lineHeight = level == .root ? rootHeight : level == .leaf ? mediumHeight : boldHeight
        let text = layer.resolve(Text(card.title).font(font).foregroundStyle(level.titleInk(for: style)))
        let width = rect.width - 2 * max(5, (bound ? 14 : 12) * zoom)
        let height = min(rect.height, lineHeight)
        layer.draw(text, in: CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
      }
      if card.spotlight == true {
        let ring = RoundedRectangle(cornerRadius: 7).inset(by: 0.75).path(in: rect)
        layer.addFilter(.shadow(color: AtlasPalette.gold.opacity(0.34), radius: 5))
        layer.stroke(ring, with: .color(AtlasPalette.linkGold.opacity(0.84)), lineWidth: 1.5)
      }
    }
    for card in cards {
      var layer = context
      if card.opacity == 1 {
        drawCard(card, in: &layer)
      } else {
        // Dim the whole paper once, including overlapping ink and shadow.
        layer.opacity *= card.opacity
        layer.drawLayer { drawCard(card, in: &$0) }
      }
    }
  }
}

/// One native hit surface per run. Virtual buttons are created only when AX
/// requests them, and keep their identity as the camera moves.
final class OverviewHitSurface: NSView {
  var overview: DenseOverview? {
    didSet { if buttons != nil { updateButtons() } }
  }
  private var pressed: String?
  private var hovered: String?
  private var tracking: NSTrackingArea?
  private var buttons: [CardButton]?

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    if let event = NSApp.currentEvent,
      event.type == .scrollWheel || event.type == .magnify || event.modifierFlags.contains(.option) { return nil }
    let local = convert(point, from: superview)
    guard !isHidden, bounds.contains(local), overview?.hit(local) != nil else { return nil }
    return self
  }

  override func mouseDown(with event: NSEvent) {
    pressed = overview?.hit(convert(event.locationInWindow, from: nil))?.id
  }

  override func mouseUp(with event: NSEvent) {
    defer { pressed = nil }
    guard let overview, let entry = overview.hit(convert(event.locationInWindow, from: nil)),
          entry.id == pressed else { return }
    overview.focus(entry)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(rect: .zero,
      options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
    tracking = area
    addTrackingArea(area)
  }

  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseExited(with event: NSEvent) { track(nil) }
  override func mouseMoved(with event: NSEvent) {
    let point = event.locationInWindow
    let entry = overview?.hit(convert(point, from: nil))
    guard let entry, let root = window?.contentView,
      root.hitTest(root.superview?.convert(point, from: nil) ?? point) === self else { track(nil); return }
    track(entry.id)
  }

  private func track(_ id: String?) {
    guard id != hovered else { return }
    if let hovered { overview?.hover(hovered, false) }
    hovered = id
    if let id { overview?.hover(id, true) }
  }

  private final class CardButton: NSAccessibilityElement {
    weak var surface: OverviewHitSurface?
    var id = ""
    var rect = CGRect.zero
    override func accessibilityFrame() -> NSRect {
      guard let surface, let window = surface.window else { return .zero }
      return window.convertToScreen(surface.convert(rect, to: nil))
    }
    override func accessibilityPerformPress() -> Bool {
      guard let overview = surface?.overview, let entry = overview.cards.first(where: { $0.id == id })?.entry else { return false }
      overview.focus(entry)
      return true
    }
  }

  override func accessibilityChildren() -> [Any]? {
    if buttons == nil { updateButtons() }
    return buttons
  }

  private func updateButtons() {
    let prior = Dictionary(uniqueKeysWithValues: (buttons ?? []).map { ($0.id, $0) })
    buttons = overview?.cards.map { card in
      let button = prior[card.id] ?? CardButton()
      button.surface = self
      button.id = card.id
      button.rect = card.rect
      button.setAccessibilityParent(self)
      button.setAccessibilityRole(.button)
      button.setAccessibilityLabel(card.label)
      return button
    }
  }
}
