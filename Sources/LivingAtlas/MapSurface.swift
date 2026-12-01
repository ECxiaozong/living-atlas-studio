import AppKit
import Observation
import SwiftUI

struct MapCamera: Codable {
  static let minimumZoom = 0.15
  var x = 16.0, y = 24.0, zoom = 0.82
  struct ReadingPlace: Codable {
    let x, y, zoom: Double
    let viewport: CGSize
    let selection: [String]
    let regions: Set<String>
    let focus: String?
    var worldRect: CGRect {
      CGRect(x: -x / zoom, y: -y / zoom, width: viewport.width / zoom, height: viewport.height / zoom)
    }
  }
  var readingPlace: ReadingPlace?
  var overviewFloor: Double?
  var distant: Bool { zoom <= 0.42 }
  var overview = true {
    didSet { if !overview { readingPlace = nil; overviewFloor = nil } }
  }
  mutating func scale(_ factor: Double, at p: CGPoint) {
    let next = min(2, max(overviewFloor ?? Self.minimumZoom, zoom * factor))
    x = p.x - (p.x - x) * next / zoom
    y = p.y - (p.y - y) * next / zoom
    zoom = next
  }
}

/// Presentation camera during a canvas pan or zoom. Only the transform and terrain
/// observe it. Card sizes, native view bounds and canvas chrome use the settled pose.
@MainActor @Observable final class CanvasGestureCamera {
  var target: MapCamera? {
    didSet {
      // Floating controls only observe the two transitions, never per-frame geometry.
      if target == nil {
        usingBoardTiles = false
        boardGround = nil
      }
      if (oldValue == nil) != (target == nil) { moving = target != nil }
    }
  }
  var usingBoardTiles = false
  private(set) var boardGround: MapCamera?

  func presentBoard(_ next: MapCamera, from settled: MapCamera, viewport: CGSize) {
    let base = boardGround ?? settled
    let ratio = next.zoom / base.zoom
    let rect = CGRect(x: base.x - next.x / ratio, y: base.y - next.y / ratio,
      width: viewport.width / ratio, height: viewport.height / ratio)
    let margin = CanvasHydration.gestureMargin
    if ratio > 1.5 || !CGRect(origin: .zero, size: viewport).insetBy(dx: -margin, dy: -margin).contains(rect) {
      boardGround = next
    } else if boardGround == nil {
      boardGround = base
    }
    usingBoardTiles = true
    target = next
  }

  private(set) var moving = false
  // Observed so native readers remount even when the final tick rebased at the settled pose.
  var frozenReaders: Set<String>?
  @ObservationIgnored var needsSave = false
}

/// Only this small control observes the presentation pose while its parent scene stays retained.
struct IdleCanvasControl<Content: View>: View {
  let flight: CanvasGestureCamera
  @ViewBuilder let content: () -> Content
  var body: some View {
    if !flight.moving && flight.frozenReaders == nil { content() }
  }
}

struct CanvasCameraLayer<Content: View>: View {
  let flight: CanvasGestureCamera
  let base: MapCamera
  let content: Content
  var blend: Blend = .plain
  var keepsReaderInput = false

  enum Blend { case plain, detail, overview, watermark }

  var body: some View {
    let target = flight.usingBoardTiles ? base : (flight.target ?? base)
    let ratio = target.zoom / base.zoom
    let detail = AtlasMotion.detailOpacity(at: target.zoom)
    let opacity: Double = switch blend {
    case .plain: 1
    case .detail: detail
    case .overview: 1 - detail
    case .watermark: CanvasRegionChrome.overviewTitleOpacity(at: target.zoom)
    }
    content.transformEffect(CGAffineTransform(a: ratio, b: 0, c: 0, d: ratio,
      tx: target.x - base.x * ratio, ty: target.y - base.y * ratio))
      .opacity(flight.usingBoardTiles ? 0 : opacity)
      .allowsHitTesting((!flight.moving || keepsReaderInput) && (blend == .plain || opacity > 0.5))
      .accessibilityHidden(blend != .plain && opacity <= 0.5)
  }
}

@MainActor final class CanvasIdleAction {
  private var deadline = ContinuousClock.now
  private var task: Task<Void, Never>?

  func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) {
    deadline = .now + delay
    guard task == nil else { return }
    task = Task { [weak self] in
      while let deadline = self?.deadline, deadline > .now {
        do { try await Task.sleep(until: deadline) } catch { return }
      }
      guard let self else { return }
      task = nil
      action()
    }
  }

  func cancel() {
    task?.cancel()
    task = nil
  }
}

final class MapSurface: NSView {
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  var participatesInCanvasCommands = true
  var copyObjects: (() -> Void)?
  var duplicateObjects: (() -> Bool)?
  var pasteObjects: (() -> Void)?
  var addOutline: ((Bool) -> Bool)?
  var newGroup: (() -> Void)?
  var goBack: (() -> Bool)?
  var focusThread: (() -> Bool)?
  var branchSelection: (() -> Bool)?
  var zoomFromKey: ((String) -> Bool)?
  var boardCanvasMenu: ((CGPoint) -> NSMenu)?
  var replayLayout: ((Bool) -> Void)?
  var meetingShortcut: ((NSEvent) -> Bool)?
  var isPresenting = false
  private var windowInput: Any?
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { wheelRouting.attach(self) } else { wheelRouting.detach() }
    if let windowInput { NSEvent.removeMonitor(windowInput); self.windowInput = nil }
    guard window != nil else { return }
    // AppKit dispatches menu equivalents before keyDown. The titled paper can leave
    // focus on PDFKit, WebKit or a hosting view after the drag commits.
    windowInput = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .magnify]) { [weak self] event in
      guard let self, self.participatesInCanvasCommands, let window = self.window, window.isKeyWindow,
        event.window == nil || event.window === window else { return event }
      if event.type == .scrollWheel || event.type == .magnify {
        if self.visibleRect.contains(self.convert(event.locationInWindow, from: nil)) { self.interruptFlight?() }
        return event
      }
      if event.type != .keyDown {
        self.settleCamera?()
        return event
      }
      return self.routeCanvasShortcut(event) ? nil : event
    }
  }
  private func routeCanvasShortcut(_ event: NSEvent) -> Bool {
    guard participatesInCanvasCommands else { return false }
    if PluginWidgetFocusableWebView.hasFocus(in: window) {
      let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
      return isPresenting && modifiers.isEmpty && [53, 123, 124].contains(event.keyCode) && meetingShortcut?(event) == true
    }
    guard CanvasHistoryRoute.canvas(in: window) === self else { return false }
    if meetingShortcut?(event) == true { return true }
    let key = event.charactersIgnoringModifiers?.lowercased()
    let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
    if modifiers == .command {
      if key == "d", duplicateObjects?() == true { return true }
      if key == "v", let pasteObjects { pasteObjects(); return true }
      if key == "c", !(window?.firstResponder is NSTextView), let copyObjects { copyObjects(); return true }
      if key == "g", !event.isARepeat, let newGroup { newGroup(); return true }
      if key == "[", goBack?() == true { return true }
      if let key, zoomFromKey?(key) == true { return true }
    }
    if modifiers == [.command, .option], key == "f", focusThread?() == true { return true }
    if modifiers == [.command, .shift], key == "=", zoomFromKey?("+") == true { return true }
    if key == "z", modifiers == .command || modifiers == [.command, .shift], let replayLayout {
      replayLayout(modifiers.contains(.shift))
      return true
    }
    return false
  }

  @objc func copy(_ sender: Any?) { copyObjects?() }
  @objc func paste(_ sender: Any?) { pasteObjects?() }
  var nudge: ((CGFloat, CGFloat) -> Bool)?
  var removeSelected: (() -> Bool)?
  var escapeReturn: (() -> Bool)?
  var pan: ((CGFloat, CGFloat) -> Void)?
  var magnify: ((CGFloat, CGPoint) -> Void)?
  var box: ((CGRect?, Bool, Bool) -> Void)?
  var askAt: ((CGPoint) -> Void)?
  var persist: (() -> Void)?
  var settleCamera: (() -> Void)?
  var interruptFlight: (() -> Void)?
  var cameraPresentation: (() -> CameraPose)?
  var holdCameraPresentation: ((Bool) -> Void)?
  var entranceFrame: ((String) -> CGRect?)?
  private var start: CGPoint = .zero, last: CGPoint = .zero
  private let wheelRouting = CanvasWheelRouting()
  #if DEBUG
  var navigationTilesReady: (() -> Bool)?
  var sceneEvaluated: (() -> Void)?
  var hoverChanged: (() -> Void)?
  var replayHover: ((String, Bool) -> Void)?
  #endif
  var observeWheel: ((NSEvent) -> Void)?
  var trialArea: ((CGPoint) -> String)?
  var panTool = false {
    didSet { if oldValue != panTool { window?.invalidateCursorRects(for: self) } }
  }
  override func resetCursorRects() {
    super.resetCursorRects()
    let cursor: NSCursor = moving ? .closedHand : (panTool || space ? .openHand : .crosshair)
    addCursorRect(visibleRect, cursor: cursor)
  }
  private var space = false, moving = false
  var temporaryPan: ((Bool) -> Void)?
  private var spaceEvents: Any?
  private var resignKey: NSObjectProtocol?

  private func setSpace(_ held: Bool) {
    guard space != held else { return }
    space = held
    temporaryPan?(held || moving)
    window?.invalidateCursorRects(for: self)
  }

  func watchSpace() {
    spaceEvents = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
      guard event.keyCode == 49, let self, self.participatesInCanvasCommands, let window = self.window,
            event.window == nil || event.window === window, window.isKeyWindow, window.attachedSheet == nil else { return event }
      if event.type == .keyUp {
        guard self.space else { return event }
        self.setSpace(false)
        return nil
      }
      if self.space { return nil }
      let p = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
      guard self.visibleRect.contains(p), !self.isHiddenOrHasHiddenAncestor,
            !PluginWidgetFocusableWebView.hasFocus(in: window),
            NSEvent.pressedMouseButtons == 0,
            event.modifierFlags.intersection([.command,.option,.control]).isEmpty,
            (window.firstResponder as? NSTextView)?.isEditable != true,
            (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
            !(window.firstResponder is NSControl) else { return event }
      self.setSpace(true)
      return nil
    }
    resignKey = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] note in
      guard let self, let window = self.window, (note.object as? NSWindow) === window else { return }
      self.grabButton = nil
      self.moving = false
      self.space = false
      self.temporaryPan?(false)
      window.invalidateCursorRects(for: self)
    }
  }

  func stopWatchingSpace() {
    if let spaceEvents { NSEvent.removeMonitor(spaceEvents); self.spaceEvents = nil }
    if let resignKey { NotificationCenter.default.removeObserver(resignKey); self.resignKey = nil }
  }
  override func scrollWheel(with e: NSEvent) {
    guard e.scrollingDeltaX != 0 || e.scrollingDeltaY != 0 else { return }
    switch CanvasWheelRouting.Motion(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY,
      precise: e.hasPreciseScrollingDeltas, flags: e.modifierFlags) {
    case let .pan(x, y): pan?(x, y)
    case let .zoom(factor): magnify?(factor, convert(e.locationInWindow, from: nil))
    }
  }
  override func magnify(with e: NSEvent) {
    magnify?(1 + e.magnification, convert(e.locationInWindow, from: nil))
  }
  // SwiftUI may disable its text-edit menu while the canvas owns focus.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if routeCanvasShortcut(event) { return true }
    if window?.firstResponder === self,
      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
      switch event.charactersIgnoringModifiers?.lowercased() {
      case "c": copy(nil); return true
      case "v": paste(nil); return true
      default: break
      }
    }
    return super.performKeyEquivalent(with: event)
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    boardCanvasMenu?(convert(event.locationInWindow, from: nil)) ?? super.menu(for: event)
  }
  @objc func runBoardMenu(_ sender: NSMenuItem) {
    (sender.representedObject as? () -> Void)?()
  }
  override func keyDown(with e: NSEvent) {
    if window?.firstResponder === self, meetingShortcut?(e) == true { return }
    if e.keyCode == 49, e.modifierFlags.intersection([.command,.option,.control]).isEmpty {
      setSpace(true); return
    }
    if window?.firstResponder === self, e.modifierFlags.intersection([.command, .option, .control]).isEmpty {
      if (e.keyCode == 48 || e.keyCode == 36 || e.keyCode == 76), !e.modifierFlags.contains(.shift),
        addOutline?(e.keyCode == 48) == true { return }
      if e.keyCode == 51 || e.keyCode == 117 {
        if removeSelected?() == true { return }
      }
      if e.keyCode == 53 {
        if escapeReturn?() == true { return }
      }
      let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
      let delta: CGPoint
      switch e.keyCode {
      case 123: delta = CGPoint(x: -step, y: 0)
      case 124: delta = CGPoint(x: step, y: 0)
      case 125: delta = CGPoint(x: 0, y: step)
      case 126: delta = CGPoint(x: 0, y: -step)
      default: super.keyDown(with: e); return
      }
      if nudge?(delta.x, delta.y) == true { return }
    }
    super.keyDown(with: e)
  }
  override func keyUp(with e: NSEvent) {
    if e.keyCode == 49 { setSpace(false) } else { super.keyUp(with: e) }
  }
  private var grabButton: Int?

  // The surface and the papers are siblings. Claim the entire button sequence
  // in the window monitor before SwiftUI starts selecting or moving a paper.
  func routeGrab(_ event: NSEvent, inside: Bool) -> Bool {
    switch event.type {
    case .leftMouseDown, .otherMouseDown:
      guard inside, grabButton == nil,
        (event.type == .otherMouseDown && event.buttonNumber == 2) ||
        (event.type == .leftMouseDown && space) else { return false }
      grabButton = event.buttonNumber
      mouseDown(with: event)
      temporaryPan?(true)
    case .leftMouseDragged, .otherMouseDragged:
      guard grabButton == event.buttonNumber else { return false }
      mouseDragged(with: event)
    case .leftMouseUp, .otherMouseUp:
      guard grabButton == event.buttonNumber else { return false }
      grabButton = nil
      mouseUp(with: event)
    default: return false
    }
    return true
  }
  override func mouseDown(with e: NSEvent) {
    settleCamera?()
    window?.makeFirstResponder(self)
    start = convert(e.locationInWindow, from: nil)
    last = start
    moving = grabButton != nil || panTool || space || e.modifierFlags.contains(.option)
    if moving { NSCursor.closedHand.set() }
    else if e.clickCount == 2 { askAt?(start) }
  }
  override func mouseDragged(with e: NSEvent) {
    let p = convert(e.locationInWindow, from: nil)
    if moving {
      pan?(p.x - last.x, p.y - last.y)
    } else {
      box?(rect(p), e.modifierFlags.contains(.shift), false)
    }
    last = p
  }
  private func rect(_ p: CGPoint) -> CGRect {
    CGRect(
      x: min(p.x, start.x), y: min(p.y, start.y), width: abs(p.x - start.x),
      height: abs(p.y - start.y))
  }
  override func mouseUp(with e: NSEvent) {
    if moving {
      moving = false
      temporaryPan?(space)
      window?.invalidateCursorRects(for: self)
      (space || panTool ? NSCursor.openHand : NSCursor.arrow).set()
    } else if e.clickCount != 2 {
      box?(rect(convert(e.locationInWindow, from: nil)), e.modifierFlags.contains(.shift), true)
    }
  }
}
private struct CanvasTextCoordinatesKey: EnvironmentKey {
  static let defaultValue: MapCoordinates? = nil
}
extension EnvironmentValues {
  var canvasTextCoordinates: MapCoordinates? {
    get { self[CanvasTextCoordinatesKey.self] }
    set { self[CanvasTextCoordinatesKey.self] = newValue }
  }
}

@MainActor final class MapCoordinates: NSObject, NSGestureRecognizerDelegate {
  weak var surface: MapSurface?
  private let placements = NSMapTable<NSView, NSString>.weakToStrongObjects()

  func register(_ view: NSView, at placement: String?) {
    if let placement { placements.setObject(placement as NSString, forKey: view) }
  }

  var responderPlacement: String? {
    var next = surface?.window?.firstResponder as? NSView
    while let view = next {
      if let id = placements.object(forKey: view) { return id as String }
      next = view.superview
    }
    return nil
  }

  func installPinch(on reader: NSView) {
    let pinch = NSMagnificationGestureRecognizer(target: self, action: #selector(scaleFromText(_:)))
    pinch.delegate = self
    pinch.delaysMagnificationEvents = true
    reader.addGestureRecognizer(pinch)
  }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
    guard let window = surface?.window, gestureRecognizer.view?.window === window,
      window.attachedSheet == nil else { return false }
    return (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true
  }

  @objc private func scaleFromText(_ pinch: NSMagnificationGestureRecognizer) {
    guard let surface, let window = surface.window, pinch.view?.window === window,
      pinch.state == .began || pinch.state == .changed || pinch.state == .ended else { return }
    let delta = pinch.magnification
    pinch.magnification = 0
    guard delta.isFinite, delta != 0, delta > -1 else { return }
    surface.magnify?(1 + delta, pinch.location(in: surface))
  }
  func point(fromScreen point: CGPoint) -> CGPoint? {
    guard let surface, let window = surface.window else { return nil }
    return surface.convert(window.convertPoint(fromScreen: point), from: nil)
  }
}
struct MapInput: NSViewRepresentable {
  let configure: (MapSurface) -> Void
  func makeNSView(context: Context) -> MapSurface {
    let v = MapSurface()
    v.watchSpace()
    configure(v)
    return v
  }
  func updateNSView(_ view: MapSurface, context: Context) { configure(view) }
  static func dismantleNSView(_ view: MapSurface, coordinator: ()) { view.stopWatchingSpace() }
}
