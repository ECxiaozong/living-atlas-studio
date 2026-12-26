import AppKit
import Observation
import SwiftUI

struct MapCamera: Codable {
  static let minimumZoom = 0.15
  static let maximumZoom = 2.0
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
    let next = min(Self.maximumZoom, max(overviewFloor ?? Self.minimumZoom, zoom * factor))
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

extension NSEvent {
  /// Prefer the active keyboard layout. Some input methods and tablet buttons
  /// send a full-width character or only a virtual key code.
  var canvasShortcut: String? {
    let key = charactersIgnoringModifiers?.lowercased()
    if let key, key.count == 1, let code = key.first?.asciiValue, (33...126).contains(code) {
      return key
    }
    return Self.canvasKeys[keyCode] ?? key
  }

  private static let canvasKeys: [UInt16: String] = [
    0: "a", 2: "d", 4: "h", 5: "g", 11: "b", 6: "z", 7: "x", 8: "c", 9: "v", 14: "e", 15: "r", 16: "y", 17: "t",
    18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-",
    28: "8", 29: "0", 30: "]", 31: "o", 34: "i", 35: "p", 33: "[", 37: "l", 40: "k",
    82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9"
  ]
}

extension NSWindow {
  func reclaimCanvasKey() {
    if !isKeyWindow, NSApp.isActive, attachedSheet == nil, !isSheet, NSApp.keyWindow?.isSheet != true {
      makeKey()
    }
  }
}

final class MapSurface: NSView {
  static func acceptsShortcut(in window: NSWindow, key: NSWindow?, eventWindow: NSWindow?, active: Bool) -> Bool {
    func passesThrough(_ panel: NSWindow?) -> Bool {
      guard let panel else { return true }
      return (panel is PresenterTeleprompterPanel || panel is NSColorPanel || panel.className.contains("Popover"))
        && !panel.isSheet && panel.attachedSheet == nil && !CanvasHistoryRoute.isEditingText(in: panel)
    }
    guard !window.isSheet, window.attachedSheet == nil,
      window.isKeyWindow || (active && window.isMainWindow && passesThrough(key)) else { return false }
    return eventWindow === window || passesThrough(eventWindow)
  }

  static func blocksSpace(in window: NSWindow) -> Bool {
    let responder = window.firstResponder
    return CanvasHistoryRoute.isEditingText(in: window) || responder is NSSlider ||
      responder is NSPopUpButton || responder is NSSegmentedControl || responder is NSComboBox ||
      responder is NSSearchField
  }

  private func hitsEditor(_ event: NSEvent, in window: NSWindow) -> Bool {
    guard let root = window.contentView else { return false }
    var hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
    while let view = hit {
      if (view as? NSTextView)?.isEditable == true || (view as? NSTextField)?.isEditable == true { return true }
      hit = view.superview
    }
    return false
  }

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  var participatesInCanvasCommands = true
  var canvasOverlayOpen = false
  var allowsHistoryUndo = true
  var tableShortcut: ((NSEvent) -> Bool)?
  var copyObjects: (() -> Void)?
  var duplicateObjects: (() -> Bool)?
  var pasteObjects: (() -> Void)?
  var addOutline: ((Bool) -> Bool)?
  var newGroup: (() -> Void)?
  var goBack: (() -> Bool)?
  var focusThread: (() -> Bool)?
  var branchSelection: (() -> Bool)?
  var zoomLocked = false
  var zoomFromKey: ((String) -> Bool)?
  var boardCanvasMenu: ((CGPoint) -> NSMenu)?
  var replayLayout: ((Bool) -> Void)?
  var meetingShortcut: ((NSEvent) -> Bool)?
  var eraserKeyUp: ((UInt16) -> Bool)?
  var cancelEraserHold: (() -> Void)?
  var spotlightShortcut: ((NSEvent) -> Bool)?
  var tourShortcut: ((NSEvent) -> Bool)?
  var isPresenting = false
  var spaceAdvancesTour = false
  private var windowInput: Any?
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { wheelRouting.attach(self) } else { wheelRouting.detach() }
    if let windowInput { NSEvent.removeMonitor(windowInput); self.windowInput = nil }
    guard window != nil else { return }
    // AppKit dispatches menu equivalents before keyDown. The titled paper can leave
    // focus on PDFKit, WebKit or a hosting view after the drag commits.
    windowInput = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown]) { [weak self] event in
      guard let self, self.participatesInCanvasCommands, let window = self.window else { return event }
      if event.type == .leftMouseDown || event.type == .rightMouseDown {
        guard event.window === window else { return event }
        if event.type == .leftMouseDown, !window.isKeyWindow, !self.hitsEditor(event, in: window) {
          window.reclaimCanvasKey()
        }
        self.settleCamera?()
        return event
      }
      // A matching release belongs to the canvas even if focus moved during the stroke.
      if event.type == .keyUp { return self.eraserKeyUp?(event.keyCode) == true ? nil : event }
      guard Self.acceptsShortcut(in: window, key: NSApp.keyWindow, eventWindow: event.window, active: NSApp.isActive) else { return event }
      if NSApp.keyWindow == nil { window.reclaimCanvasKey() }
      return self.routeCanvasShortcut(event) ? nil : event
    }
  }
  private func routeCanvasShortcut(_ event: NSEvent) -> Bool {
    guard participatesInCanvasCommands else { return false }
    if let tableShortcut { return tableShortcut(event) }
    guard !canvasOverlayOpen else { return false }
    if tourShortcut?(event) == true { return true }
    if PluginWidgetFocusableWebView.hasFocus(in: window) {
      let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
      return isPresenting && modifiers.isEmpty && [53, 123, 124].contains(event.keyCode) && meetingShortcut?(event) == true
    }
    if routeSpotlightShortcut(event) { return true }
    guard CanvasHistoryRoute.canvas(in: window) === self else { return false }
    if meetingShortcut?(event) == true { return true }
    let key = event.canvasShortcut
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
    let historyModifier = modifiers.subtracting(.shift)
    if (historyModifier == .command || historyModifier == .control),
       key == "z" || (key == "y" && !modifiers.contains(.shift)), let replayLayout {
      replayLayout(modifiers.contains(.shift) || key == "y")
      return true
    }
    return false
  }

  private func routeSpotlightShortcut(_ event: NSEvent) -> Bool {
    !canvasOverlayOpen && window?.attachedSheet == nil && window?.isSheet == false && spotlightShortcut?(event) == true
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
  var replayBoardInlineLink: ((URL) -> Void)?
  var boardBackLabel: (() -> String?)?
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
            window.isKeyWindow || NSApp.keyWindow == nil || NSApp.keyWindow is PresenterTeleprompterPanel,
            Self.acceptsShortcut(in: window, key: NSApp.keyWindow, eventWindow: event.window, active: NSApp.isActive) else { return event }
      if event.type == .keyUp {
        guard self.space else { return event }
        self.setSpace(false)
        return nil
      }
      if self.spaceAdvancesTour || self.canvasOverlayOpen { return event }
      if self.space { return nil }
      let p = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
      guard self.visibleRect.contains(p), !self.isHiddenOrHasHiddenAncestor,
            !PluginWidgetFocusableWebView.hasFocus(in: window),
            NSEvent.pressedMouseButtons == 0,
            event.modifierFlags.intersection([.command,.option,.control]).isEmpty,
            !Self.blocksSpace(in: window) else { return event }
      if NSApp.keyWindow == nil { window.reclaimCanvasKey() }
      self.setSpace(true)
      return nil
    }
    resignKey = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] note in
      guard let self, let window = self.window, let resigned = note.object as? NSWindow else { return }
      guard resigned === window || (window.isMainWindow && (resigned is PresenterTeleprompterPanel ||
        resigned is NSColorPanel || resigned.className.contains("Popover"))) else { return }
      self.cancelEraserHold?()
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
      precise: e.hasPreciseScrollingDeltas, flags: e.modifierFlags, zoomLocked: zoomLocked) {
    case let .pan(x, y): pan?(x, y)
    case let .zoom(factor): magnify?(factor, convert(e.locationInWindow, from: nil))
    }
  }
  func acceptsPinch(_ flags: NSEvent.ModifierFlags) -> Bool { !zoomLocked || flags.contains(.command) }
  override func magnify(with e: NSEvent) {
    guard acceptsPinch(e.modifierFlags) else { return }
    magnify?(1 + e.magnification, convert(e.locationInWindow, from: nil))
  }
  // SwiftUI may disable its text-edit menu while the canvas owns focus.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if routeCanvasShortcut(event) { return true }
    if tableShortcut != nil { return super.performKeyEquivalent(with: event) }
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
    if routeCanvasShortcut(e) { return }
    if tableShortcut != nil { super.keyDown(with: e); return }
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
    if e.keyCode == 49 { setSpace(false) }
    else if eraserKeyUp?(e.keyCode) != true { super.keyUp(with: e) }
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

@MainActor final class MapCoordinates: NSObject {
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
