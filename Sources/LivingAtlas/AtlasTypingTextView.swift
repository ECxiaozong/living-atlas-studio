import AppKit
import QuartzCore
import SwiftUI

/// Persistent 120Hz damped-glide caret engine (VS Code / obsidian-prism inspired)
/// while leaving IME composition, undo, and persistence to each editor.
class AtlasTypingTextView: NSTextView {
  var smoothTyping = true {
    didSet {
      guard smoothTyping != oldValue else { return }
      if smoothTyping {
        syncSmoothCaret(animated: false)
      } else {
        teardownCaret()
      }
    }
  }

  private final class CaretLinkProxy: NSObject {
    weak var owner: AtlasTypingTextView?
    init(owner: AtlasTypingTextView) { self.owner = owner }
    @objc func tick(_ link: CADisplayLink) {
      if let owner {
        owner.stepCaret(link)
      } else {
        link.invalidate()
      }
    }
  }

  private var caretLayer: CALayer?
  private var originalCaretColor: NSColor?
  private var displayLink: CADisplayLink?
  private var currentRect: CGRect = .zero
  private var targetRect: CGRect = .zero
  private var lastTick: CFTimeInterval = 0
  private var lastActivityTime: CFTimeInterval = 0
  private var isGliding = false
  private var lastLayoutWidth: CGFloat = 0
  private var geometryUpdatePending = false
  private var geometryObservers: [NSObjectProtocol] = []

  deinit {
    for token in geometryObservers { NotificationCenter.default.removeObserver(token) }
    displayLink?.invalidate()
  }

  private var isActiveSmoothSession: Bool {
    smoothTyping
      && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      && window?.firstResponder === self
      && !hasMarkedText()
      && selectedRange().length == 0
  }

  /// Exposed for tests & inspection: whether the custom smooth caret is currently gliding toward a new target.
  var isCaretGliding: Bool { isGliding }

  private func teardownCaret() {
    displayLink?.invalidate()
    displayLink = nil
    isGliding = false
    caretLayer?.removeAllAnimations()
    caretLayer?.removeFromSuperlayer()
    caretLayer = nil
    if let originalCaretColor {
      insertionPointColor = originalCaretColor
    }
    originalCaretColor = nil
  }

  private func nativeCaretRect() -> CGRect? {
    guard let window, window.firstResponder === self, selectedRange().length == 0 else { return nil }
    // NSTextInputClient resolves the insertion affinity at soft wraps and BiDi boundaries.
    let screen = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
    var rect = convert(window.convertFromScreen(screen), from: nil)
    guard rect.height > 0 else { return nil }
    rect.size.width = 2.1
    return visibleRect.intersects(rect) ? convertToLayer(rect) : nil
  }

  private func ensureCaretLayer(at rect: CGRect) -> CALayer? {
    wantsLayer = true
    guard let hostLayer = layer else { return nil }
    if let existing = caretLayer {
      return existing
    }
    let savedColor = insertionPointColor ?? .textColor
    originalCaretColor = savedColor
    insertionPointColor = .clear

    let caret = CALayer()
    caret.name = "AtlasInsertionPoint"
    caret.cornerRadius = 1.05
    caret.cornerCurve = .continuous
    caret.backgroundColor = savedColor.cgColor
    caret.shadowColor = savedColor.cgColor
    caret.shadowOpacity = 0.28
    caret.shadowRadius = 2.2
    caret.shadowOffset = .zero
    caret.zPosition = 20
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    caret.frame = rect
    CATransaction.commit()
    hostLayer.addSublayer(caret)
    caretLayer = caret
    currentRect = rect
    targetRect = rect
    return caret
  }

  private func ensureDisplayLink() {
    guard displayLink == nil, window != nil else { return }
    let proxy = CaretLinkProxy(owner: self)
    let link = displayLink(target: proxy, selector: #selector(CaretLinkProxy.tick(_:)))
    let hz = Float(min(120, max(1, window?.screen?.maximumFramesPerSecond ?? 60)))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, hz), maximum: hz, preferred: hz)
    link.add(to: .main, forMode: .common)
    lastTick = CACurrentMediaTime()
    displayLink = link
  }

  private func syncSmoothCaret(animated: Bool) {
    guard isActiveSmoothSession, let end = nativeCaretRect() else {
      teardownCaret()
      return
    }
    let hadExisting = caretLayer != nil
    guard let caret = ensureCaretLayer(at: end) else { return }

    let now = CACurrentMediaTime()
    lastActivityTime = now
    targetRect = end

    let dx = abs(currentRect.midX - end.midX)
    let dy = abs(currentRect.midY - end.midY)
    let shouldGlide = animated && hadExisting && (dx > 0.25 || dy > 0.25)

    if !shouldGlide {
      currentRect = end
      isGliding = false
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      caret.frame = end
      caret.opacity = 1.0
      CATransaction.commit()
    } else {
      isGliding = true
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      caret.opacity = 1.0
      CATransaction.commit()
    }
    ensureDisplayLink()
  }

  @objc private func stepCaret(_ link: CADisplayLink) {
    guard isActiveSmoothSession, let caret = caretLayer else {
      teardownCaret()
      return
    }
    let now = CACurrentMediaTime()
    let dt = CGFloat(min(1.0 / 24.0, max(1.0 / 240.0, now - lastTick)))
    lastTick = now

    // Integrate by elapsed time to keep the trajectory independent of display refresh rate.
    let chaseRate: CGFloat = 28.0
    let factor = 1.0 - exp(-chaseRate * dt)

    let dx = targetRect.origin.x - currentRect.origin.x
    let dy = targetRect.origin.y - currentRect.origin.y
    let dh = targetRect.height - currentRect.height

    if abs(dx) < 0.15 && abs(dy) < 0.15 && abs(dh) < 0.15 {
      currentRect = targetRect
      isGliding = false
    } else {
      let stepX = dx * factor
      currentRect = CGRect(
        x: currentRect.origin.x + stepX,
        y: currentRect.origin.y + dy * factor,
        width: targetRect.width,
        height: currentRect.height + dh * factor
      )
      isGliding = true
    }

    let idle = now - lastActivityTime
    let opacity: Float
    if isGliding || idle < 0.45 {
      opacity = 1.0
    } else {
      let wave = 0.5 * (1.0 + cos((idle - 0.45) * .pi * 1.85))
      opacity = Float(0.20 + 0.80 * wave)
    }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    caret.frame = currentRect
    caret.opacity = opacity
    CATransaction.commit()
  }

  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    if accepted {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.caretLayer == nil else { return }
        self.syncSmoothCaret(animated: false)
      }
    }
    return accepted
  }

  override func resignFirstResponder() -> Bool {
    let accepted = super.resignFirstResponder()
    if accepted { teardownCaret() }
    return accepted
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    for token in geometryObservers { center.removeObserver(token) }
    geometryObservers.removeAll()
    guard let window else { teardownCaret(); return }
    if let clip = enclosingScrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      geometryObservers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip,
        queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.scheduleGeometryUpdate() } })
    }
    geometryObservers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window,
      queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.scheduleGeometryUpdate() } })
    geometryObservers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
      queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.teardownCaret() } })
  }

  override func layout() {
    super.layout()
    if lastLayoutWidth != bounds.width {
      lastLayoutWidth = bounds.width
      scheduleGeometryUpdate()
    }
  }

  @objc private func scheduleGeometryUpdate() {
    guard !geometryUpdatePending, isActiveSmoothSession else { return }
    geometryUpdatePending = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.geometryUpdatePending = false
      guard self.isActiveSmoothSession else { return }
      if self.nativeCaretRect() != self.targetRect || self.caretLayer == nil {
        self.syncSmoothCaret(animated: true)
      }
    }
  }

  override func mouseDown(with event: NSEvent) {
    let hadCaret = caretLayer != nil && isActiveSmoothSession
    super.mouseDown(with: event)
    // Glide smoothly to clicked insertion point too (VS Code / obsidian-prism signature feel!)
    syncSmoothCaret(animated: hadCaret)
  }

  override func setSelectedRange(_ charRange: NSRange, affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
    super.setSelectedRange(charRange, affinity: affinity, stillSelecting: stillSelectingFlag)
    if charRange.length > 0 {
      teardownCaret()
    } else if !stillSelectingFlag && isActiveSmoothSession {
      syncSmoothCaret(animated: caretLayer != nil)
    }
  }

  override func doCommand(by selector: Selector) {
    let hadCaret = caretLayer != nil && isActiveSmoothSession
    super.doCommand(by: selector)
    syncSmoothCaret(animated: hadCaret)
  }

  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    teardownCaret()
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
  }

  override func insertText(_ string: Any, replacementRange: NSRange) {
    let wasMarked = hasMarkedText()
    let hadCaret = !wasMarked && isActiveSmoothSession
    if hadCaret && caretLayer == nil, let start = nativeCaretRect() {
      _ = ensureCaretLayer(at: start)
    }
    super.insertText(string, replacementRange: replacementRange)
    // Yield cleanly on IME commit right out of marked composition, glide smoothly on direct/confirmed typing
    syncSmoothCaret(animated: hadCaret && !wasMarked)
  }

  override func unmarkText() {
    super.unmarkText()
    syncSmoothCaret(animated: false)
  }
}

struct AtlasEditorJump: Equatable {
  let id: UUID
  let utf16Offset: Int
  let utf16Length: Int

  init(id: UUID = UUID(), utf16Offset: Int, utf16Length: Int = 0) {
    self.id = id
    self.utf16Offset = utf16Offset
    self.utf16Length = utf16Length
  }
}

/// Unified smooth-caret plain Markdown editor for sidebar WritingDesk (matching canvas editing feel).
struct AtlasPlainTextEditor: NSViewRepresentable {
  @AppStorage("writing.smoothCaret") private var smoothCaret = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let text: String
  var accessibilityLabel: String = AtlasL10n.Canvas.Markdown源码
  var wikiLinkTargets: (() -> BoardWikiLinkAutocomplete.Targets?)? = nil
  var onInsertImageData: ((Data, String) -> String?)? = nil
  var jumpRequest: AtlasEditorJump? = nil
  let onEdit: (String) -> Void

  final class Coordinator: NSObject, NSTextViewDelegate {
    var onEdit: ((String) -> Void)?
    var lastJumpID: UUID?
    func textDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextView, !field.hasMarkedText() else { return }
      onEdit?(field.string)
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    let field = BoardWikiLinkTextView(frame: .zero)
    field.isVerticallyResizable = true
    field.isHorizontallyResizable = false
    field.autoresizingMask = [.width]
    field.minSize = .zero
    field.maxSize = .init(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    field.textContainer?.widthTracksTextView = true
    field.textContainer?.containerSize = .init(width: 0, height: CGFloat.greatestFiniteMagnitude)
    field.isRichText = false
    field.allowsUndo = true
    field.isAutomaticQuoteSubstitutionEnabled = false
    field.isAutomaticDashSubstitutionEnabled = false
    field.isAutomaticTextReplacementEnabled = false
    field.drawsBackground = false
    field.font = AtlasTypeface.code.native(14)
    field.textColor = AtlasTheme.editorInk
    field.insertionPointColor = AtlasTheme.editorCaret
    if let selection = AtlasTheme.editorSelection {
      field.selectedTextAttributes[.backgroundColor] = selection
    }
    field.textContainerInset = NSSize(width: 6, height: 8)
    field.setAccessibilityLabel(accessibilityLabel)
    field.delegate = context.coordinator
    field.string = text
    scroll.documentView = field
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let field = scroll.documentView as? BoardWikiLinkTextView else { return }
    field.inlineAIProvider = context.environment.boardInlineAIProvider
    field.inlineAISettings = context.environment.boardInlineAISettings
    field.wikiLinkTargets = wikiLinkTargets
    field.onInsertImageData = onInsertImageData
    context.coordinator.onEdit = onEdit
    field.smoothTyping = smoothCaret && !reduceMotion
    if !field.hasMarkedText(), field.string != text {
      let oldRange = field.selectedRange()
      field.string = text
      field.setSelectedRange(NSRange(location: min(oldRange.location, field.string.utf16.count), length: 0))
    }
    if let jump = jumpRequest, jump.id != context.coordinator.lastJumpID {
      context.coordinator.lastJumpID = jump.id
      let ns = field.string as NSString
      let clamped = min(max(0, jump.utf16Offset), ns.length)
      let highlightRange: NSRange
      if jump.utf16Length > 0 {
        let len = min(jump.utf16Length, ns.length - clamped)
        highlightRange = NSRange(location: clamped, length: len)
      } else {
        highlightRange = ns.lineRange(for: NSRange(location: clamped, length: 0))
      }
      field.window?.makeFirstResponder(field)
      field.setSelectedRange(NSRange(location: clamped, length: 0))
      field.scrollRangeToVisible(highlightRange)
      field.showFindIndicator(for: highlightRange)
    }
  }
}
