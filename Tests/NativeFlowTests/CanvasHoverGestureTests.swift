import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct CanvasHoverGestureTests {
  // AppKit has no public initializer for a magnification event. Supply the same NSEvent properties
  // the window monitor receives, including the real window and the point used for hit testing.
  private final class Gesture: NSEvent {
    var kind = EventType.magnify
    var target: NSWindow?
    var point = CGPoint.zero
    override var window: NSWindow? { target }
    override var type: EventType { kind }
    override var locationInWindow: NSPoint { point }
    override var magnification: CGFloat { 0.125 }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaX: CGFloat { 7 }
    override var scrollingDeltaY: CGFloat { -11 }
    override var phase: Phase { .began }
    override var momentumPhase: Phase { [] }
    override var modifierFlags: ModifierFlags { [] }
  }
  private final class Window: NSWindow {
    override var isKeyWindow: Bool { true }
    var modal: NSWindow?
    override var attachedSheet: NSWindow? { modal }
  }

  @Test func hoveredPaperTableAndRegionMoveCameraExactlyOnce() throws {
    let window = Window(contentRect: CGRect(x: 0, y: 0, width: 800, height: 240), styleMask: .borderless,
      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    defer { window.contentView = nil; window.close() }
    let root = NSView(frame: CGRect(origin: .zero, size: window.frame.size))
    window.contentView = root
    let surface = MapSurface(frame: CGRect(x: 0, y: 0, width: 600, height: 240))
    root.addSubview(surface)
    let rect = CGRect(x: 0, y: 12, width: 185, height: 216)
    for (index, markdown) in ["普通正文", "|项目|数值|\n|---|---|\n" + String(repeating: "|速度|12|\n", count: 20)].enumerated() {
      var placement = BoardPlacement(presentation: .standard)
      placement.role = index == 1 ? .table : .outline
      let paper = NSHostingView(rootView: BoardPaperCard(card: .init(title: "样本", body: markdown, ocr: nil),
        meta: placement, mineral: AtlasPalette.regionStyle(for: "a"), level: .leaf,
        lifted: false, selected: false, image: nil, diagram: nil, outlineAction: nil, openSource: nil,
        foldedCount: 0, toggleFold: nil))
      paper.frame = rect.offsetBy(dx: CGFloat(index * 200), dy: 0)
      root.addSubview(paper)
    }
    let region = CanvasRegion(id: "r", viewID: "atlas", title: "分组", topicID: nil, parentID: nil,
      frame: rect, collapsed: false, revision: 1)
    let header = NSHostingView(rootView: CanvasRegionChrome(region: region, size: rect.size, selected: false,
      accepting: false, canAccept: true, externalEdges: 0, select: {}, track: { _ in }, finish: { _ in },
      toggle: {}, edit: {}))
    header.frame = rect.offsetBy(dx: 400, dy: 0)
    root.addSubview(header)
    let sidebar = NSScrollView(frame: CGRect(x: 600, y: 0, width: 200, height: 240))
    root.addSubview(sidebar)
    root.layoutSubtreeIfNeeded()
    var camera = MapCamera()
    surface.magnify = { camera.scale($0, at: $1) }
    surface.pan = { camera.x += $0; camera.y += $1 }
    let routing = CanvasWheelRouting()
    var mask: NSEvent.EventTypeMask = []
    var handler: ((NSEvent) -> NSEvent?)?
    routing.attach(surface) { registered, receive in mask = registered; handler = receive; return nil }
    let receive = try #require(handler)
    func deliveredToBoard(_ event: Gesture) -> Bool {
      let gestureMask: NSEvent.EventTypeMask = event.type == .magnify ? .magnify : .scrollWheel
      return mask.contains(gestureMask) && receive(event) == nil
    }
    let event = Gesture()
    event.target = window
    for x in [70,270,470] {
      event.point = .init(x: x, y: 210)
      #expect(root.hitTest(event.point) !== surface)
      event.kind = .magnify
      let initial = camera.zoom
      #expect(deliveredToBoard(event))
      #expect(camera.zoom == initial * 1.125)
      let offset = CGPoint(x: camera.x, y: camera.y)
      event.kind = .scrollWheel
      #expect(deliveredToBoard(event))
      #expect(camera.x == offset.x + 7 && camera.y == offset.y - 11)
    }
    let before = camera
    for type in [NSEvent.EventType.magnify, .scrollWheel] {
      event.kind = type
      event.point = CGPoint(x: 700, y: 120)
      #expect(!deliveredToBoard(event))
      event.point.x = 60
      surface.canvasOverlayOpen = true
      #expect(!deliveredToBoard(event))
      surface.canvasOverlayOpen = false
      let sheet = NSPanel()
      event.target = sheet
      #expect(!deliveredToBoard(event))
      event.target = window
      window.modal = sheet
      #expect(!deliveredToBoard(event))
      window.modal = nil
    }
    #expect(camera.zoom == before.zoom && camera.x == before.x && camera.y == before.y)
  }
}
