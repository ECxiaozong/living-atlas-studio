import AppKit
import PDFKit
import Testing

@testable import LivingAtlas

@MainActor struct CanvasWheelRoutingTests {
  private final class Flipped: NSView { override var isFlipped: Bool { true } }

  @Test func siblingsTextAndScrollBounds() {
    let root = NSView(frame: CGRect(x: 0, y: 0, width: 640, height: 480))
    let surface = MapSurface(frame: root.bounds)
    let card = NSView(frame: root.bounds.insetBy(dx: 20, dy: 20))
    root.addSubview(surface)
    root.addSubview(card)
    func local(_ hit: NSView?, _ x: CGFloat, _ y: CGFloat) -> Bool {
      CanvasWheelRouting.readerCanScroll(hit: hit, windowPoint: .zero, dx: x, dy: y)
    }
    #expect(!local(root.hitTest(.init(x: 4, y: 4)), 0, -4))
    #expect(!local(root.hitTest(.init(x: 40, y: 40)), 0, -4))
    let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 160, height: 120))
    card.addSubview(scroll)
    let doc = Flipped(frame: scroll.bounds)
    scroll.documentView = doc
    #expect(!local(doc, 0, -8))
    doc.frame.size.height = 320
    scroll.contentView.scroll(to: .zero)
    #expect(local(doc, 1, -8))
    #expect(!local(doc, -8, 1))
    #expect(!local(doc, 0, 8))
    scroll.contentView.scroll(to: CGPoint(x: 0, y: 200))
    #expect(!local(doc, 0, -8))
    #expect(local(doc, 0, 8))
    doc.setFrameSize(CGSize(width: 360, height: 120))
    scroll.contentView.scroll(to: .zero)
    #expect(local(doc, -8, 0))
    #expect(!local(doc, 8, 0))
    scroll.contentView.scroll(to: CGPoint(x: 200, y: 0))
    #expect(!local(doc, -8, 0))
    #expect(local(doc, 8, 0))
    let bottomUp = NSView(frame: CGRect(x: 0, y: 0, width: 160, height: 320))
    scroll.documentView = bottomUp
    scroll.contentView.scroll(to: .zero)
    #expect(!local(bottomUp, 0, -8))
    #expect(local(bottomUp, 0, 8))
    let editor = NSTextView(frame: card.bounds)
    card.addSubview(editor)
    #expect(!local(editor, 0, -8))
    #expect(!local(CanvasPageSurface.Surface(), 0, -8))
  }

  @Test func firstDeltaEdgeHandoffAndMomentum() {
    let route = CanvasWheelRouting()
    var probes = 0, overflow = true
    func sample(_ dy: CGFloat, _ phase: NSEvent.Phase, _ momentum: NSEvent.Phase = [],
                _ flags: NSEvent.ModifierFlags = []) -> Bool {
      route.routesToCanvas(dx: 0, dy: dy, flags: flags, phase: phase, momentum: momentum) {
        probes += 1
        return overflow
      }
    }
    #expect(!sample(0, .mayBegin))
    #expect(!sample(0, .began))
    #expect(probes == 0)
    #expect(!sample(-3, .changed))
    overflow = false
    #expect(sample(-3, .changed))
    overflow = true
    #expect(sample(-3, .changed))
    #expect(sample(0, .ended))
    #expect(sample(-1, [], .began))
    #expect(sample(0, [], .ended))
    #expect(!sample(-2, .began))
    for flags in [NSEvent.ModifierFlags.command, .control, .shift] {
      #expect(sample(-2, [], [], flags))
      #expect(!sample(-2, []))
    }
  }

  @Test func wheelSensitivityAndShiftedDevices() {
    typealias Motion = CanvasWheelRouting.Motion
    for flags in [NSEvent.ModifierFlags.control, .command, [.command, .shift]] {
      #expect(Motion(dx: 0, dy: 1, precise: false, flags: flags) == .zoom(1.12))
      let delta = 0.31
      #expect(Motion(dx: 0, dy: delta, precise: true, flags: flags) == .zoom(exp(0.003 * delta)))
    }
    #expect(Motion(dx: 0, dy: -1, precise: false, flags: .shift) == .pan(-12, 0))
    #expect(Motion(dx: -1, dy: 0, precise: false, flags: .shift) == .pan(-12, 0))
    #expect(Motion(dx: 3, dy: -9, precise: true, flags: []) == .pan(3, -9))
  }

  @Test func grabFromSiblingRetainsButtonOutsideViewport() throws {
    let window = NSWindow(contentRect: CGRect(x: 20, y: 20, width: 280, height: 160),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.contentView = nil; window.close() }
    let root = NSView(frame: CGRect(origin: .zero, size: window.frame.size))
    let surface = MapSurface(frame: root.bounds)
    let paper = NSView(frame: root.bounds)
    root.addSubview(surface)
    root.addSubview(paper)
    window.contentView = root
    #expect(root.hitTest(CGPoint(x: 60, y: 40)) === paper)
    var dx: CGFloat = 0, dy: CGFloat = 0, boxes = 0, clicks = 0
    surface.pan = { dx += $0; dy += $1 }
    surface.box = { _, _, _ in boxes += 1 }
    surface.askAt = { _ in clicks += 1 }
    func event(_ type: CGEventType, _ button: CGMouseButton, _ point: CGPoint) throws -> NSEvent {
      let cg = try #require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button))
      return try #require(NSEvent(cgEvent: cg))
    }
    let start = CGPoint(x: 60, y: 40), end = CGPoint(x: 35, y: 55)
    #expect(!surface.routeGrab(try event(.otherMouseDown, .center, start), inside: false))
    #expect(surface.routeGrab(try event(.otherMouseDown, .center, start), inside: true))
    #expect(!surface.routeGrab(try event(.leftMouseUp, .left, start), inside: true))
    #expect(surface.routeGrab(try event(.otherMouseDragged, .center, end), inside: false))
    #expect(surface.routeGrab(try event(.otherMouseUp, .center, end), inside: false))
    #expect(!surface.routeGrab(try event(.leftMouseDown, .left, start), inside: true))
    surface.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: start, modifierFlags: [],
      timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
    #expect(surface.routeGrab(try event(.leftMouseDown, .left, start), inside: true))
    #expect(surface.routeGrab(try event(.leftMouseDragged, .left, end), inside: false))
    #expect(surface.routeGrab(try event(.leftMouseUp, .left, end), inside: false))
    #expect(dx == -50 && dy == 30 && boxes == 0 && clicks == 0)
  }
}
