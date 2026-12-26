import AppKit
import PDFKit
import WebKit

/// An inner reader yields as soon as it reaches an edge. Once the board moves,
/// keep the gesture (and its momentum) there as papers pass under the pointer.
@MainActor final class CanvasWheelRouting {
  enum Motion: Equatable {
    case pan(CGFloat, CGFloat)
    case zoom(CGFloat)

    init(dx: CGFloat, dy: CGFloat, precise: Bool, flags: NSEvent.ModifierFlags, zoomLocked: Bool = false) {
      if flags.contains(.command) || (!zoomLocked && flags.contains(.control)) {
        let delta = dy == 0 ? dx : dy
        self = .zoom(exp(max(-4, min(4, delta * (precise ? 0.003 : log(1.12))))))
      } else {
        let step: CGFloat = precise ? 1 : 12
        // AppKit already exchanges the axes for some Shift-wheel devices.
        self = flags.contains(.shift)
          ? .pan((abs(dx) > abs(dy) ? dx : dy) * step, 0)
          : .pan(dx * step, dy * step)
      }
    }
  }

  private var monitor: Any?
  private var canvasGesture = false

  typealias Monitor = (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any?

  func attach(_ surface: MapSurface, observe: Monitor = NSEvent.addLocalMonitorForEvents(matching:handler:)) {
    detach()
    monitor = observe([.magnify, .scrollWheel, .otherMouseDown, .otherMouseDragged,
      .otherMouseUp, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self, weak surface] event in
      guard let self, let surface else { return event }
      return self.consume(event, on: surface) ? nil : event
    }
  }

  func consume(_ event: NSEvent, on surface: MapSurface) -> Bool {
    guard surface.participatesInCanvasCommands, !surface.canvasOverlayOpen, let window = surface.window,
      event.window === window, window.isKeyWindow, window.attachedSheet == nil,
      !surface.isHiddenOrHasHiddenAncestor else { canvasGesture = false; return false }
    let inside = surface.bounds.intersection(surface.visibleRect).contains(surface.convert(event.locationInWindow, from: nil))
    guard event.type == .scrollWheel || event.type == .magnify else {
      return surface.routeGrab(event, inside: inside)
    }
    guard inside else { canvasGesture = false; return false }
    surface.interruptFlight?()
    if event.type == .magnify {
      surface.magnify(with: event)
      return true
    }
    surface.observeWheel?(event)
    let route = surface.zoomLocked || routesToCanvas(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
      flags: event.modifierFlags, phase: event.phase, momentum: event.momentumPhase) {
        guard let root = window.contentView else { return false }
        let point = root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        return Self.readerCanScroll(hit: root.hitTest(point), windowPoint: event.locationInWindow,
          dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
      }
    if route { surface.scrollWheel(with: event) }
    return route
  }

  func routesToCanvas(dx: CGFloat, dy: CGFloat, flags: NSEvent.ModifierFlags, phase: NSEvent.Phase,
                      momentum: NSEvent.Phase, readerCanScroll: () -> Bool) -> Bool {
    let discrete = phase.isEmpty && momentum.isEmpty
    if discrete || phase.contains(.mayBegin) || phase.contains(.began) { canvasGesture = false }
    defer {
      if discrete || phase.contains(.cancelled) || momentum.contains(.ended) || momentum.contains(.cancelled) {
        canvasGesture = false
      }
    }
    let forced = !flags.intersection([.control, .command, .shift]).isEmpty
    guard dx != 0 || dy != 0 else { return forced || canvasGesture }
    canvasGesture = forced || canvasGesture || !readerCanScroll()
    return canvasGesture
  }

  static func readerCanScroll(hit: NSView?, windowPoint: CGPoint, dx: CGFloat, dy: CGFloat) -> Bool {
    var ancestor = hit
    var nativeScroll = false
    while let view = ancestor {
      if view is CanvasPageSurface.Surface || view is MapSurface { return false }
      if view is PluginWidgetFocusableWebView { return true }
      if let web = view as? WKWebView, let reader = web.navigationDelegate as? CanvasWebScroller {
        return reader.wheelBounds.scrollsInside(web, at: windowPoint, dx: dx, dy: dy)
      }
      // A static WebKit diagram can have private scrollers even though it is a board card.
      if view is WKWebView { return false }
      if let scroll = view as? NSScrollView { nativeScroll = nativeScroll || canScroll(scroll, dx: dx, dy: dy) }
      if let pdf = view as? PDFView, let scroll = pdf.documentView?.enclosingScrollView {
        return canScroll(scroll, dx: dx, dy: dy)
      }
      ancestor = view.superview
    }
    return nativeScroll
  }

  static func canScroll(_ scroll: NSScrollView, dx: CGFloat, dy: CGFloat) -> Bool {
    guard let document = scroll.documentView else { return false }
    let visible = scroll.documentVisibleRect, bounds = document.bounds
    let epsilon: CGFloat = 0.5
    if abs(dx) > abs(dy) {
      guard bounds.width > visible.width + epsilon else { return false }
      return dx < 0 ? visible.maxX < bounds.maxX - epsilon : visible.minX > bounds.minX + epsilon
    }
    guard dy != 0, bounds.height > visible.height + epsilon else { return false }
    let increasing = document.isFlipped ? dy < 0 : dy > 0
    return increasing ? visible.maxY < bounds.maxY - epsilon : visible.minY > bounds.minY + epsilon
  }

  func detach() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    canvasGesture = false
  }
}

/// WebKit lays out scrollable DOM blocks outside the AppKit view hierarchy.
/// Both canvas readers publish these bounds asynchronously after layout or scroll.
@MainActor protocol CanvasWebScroller {
  var wheelBounds: CanvasWebWheelBounds { get }
}

struct CanvasWebWheelBounds {
  private struct Horizontal {
    let rect: CGRect
    let left, right: Bool
  }
  private var above = false, below = false
  private var horizontal: [Horizontal] = []
  private(set) var ready = false

  mutating func update(_ message: Any) {
    guard let layout = message as? [String: Any], let above = layout["above"] as? Bool,
      let below = layout["below"] as? Bool, let rows = layout["horizontal"] as? [[Double]] else { return }
    self.above = above
    self.below = below
    horizontal = rows.compactMap { row in
      guard row.count == 6, row.allSatisfy(\.isFinite) else { return nil }
      return Horizontal(rect: CGRect(x: row[0], y: row[1], width: row[2], height: row[3]),
        left: row[4] != 0, right: row[5] != 0)
    }
    ready = true
  }

  @MainActor func scrollsInside(_ web: WKWebView, at point: CGPoint, dx: CGFloat, dy: CGFloat) -> Bool {
    guard ready else { return false }
    if abs(dx) <= abs(dy) { return dy < 0 ? below : dy > 0 && above }
    let local = web.convert(point, from: nil)
    let y = web.isFlipped ? local.y - web.bounds.minY : web.bounds.maxY - local.y
    let css = CGPoint(x: (local.x - web.bounds.minX) / web.pageZoom, y: y / web.pageZoom)
    return horizontal.contains { $0.rect.contains(css) && (dx < 0 ? $0.right : $0.left) }
  }
}
