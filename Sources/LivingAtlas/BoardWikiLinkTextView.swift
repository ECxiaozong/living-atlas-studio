import AppKit
import SwiftUI

private enum BoardWikiLinkTargetsKey: EnvironmentKey {
  static let defaultValue: (() -> BoardWikiLinkAutocomplete.Targets?)? = nil
}

extension EnvironmentValues {
  var boardWikiLinkTargets: (() -> BoardWikiLinkAutocomplete.Targets?)? {
    get { self[BoardWikiLinkTargetsKey.self] }
    set { self[BoardWikiLinkTargetsKey.self] = newValue }
  }
}

private final class WikiLinkPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// The child panel leaves the text view as first responder for typing, undo and IME.
class BoardWikiLinkTextView: AtlasTypingTextView {
  var wikiLinkTargets: (() -> BoardWikiLinkAutocomplete.Targets?)?
  private var targets: BoardWikiLinkAutocomplete.Targets?
  private var options: [BoardWikiLinkSuggestion] = []
  private var selection = 0
  private var queryRange: NSRange?
  private var dismissedRange: NSRange?
  private var panel: NSPanel?
  private var keyMonitor: Any?
  private var observers: [NSObjectProtocol] = []

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    closePicker()
    for token in observers { NotificationCenter.default.removeObserver(token) }
    observers.removeAll()
    guard let window else { return }
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: NSTextView.didChangeSelectionNotification, object: self,
      queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.updatePicker() } })
    observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
      queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.closePicker() } })
  }

  deinit {
    for token in observers { NotificationCenter.default.removeObserver(token) }
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
  }

  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    if accepted { DispatchQueue.main.async { [weak self] in self?.updatePicker() } }
    return accepted
  }

  override func resignFirstResponder() -> Bool {
    let accepted = super.resignFirstResponder()
    if accepted { closePicker() }
    return accepted
  }

  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    closePicker()
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
  }

  override func unmarkText() {
    super.unmarkText()
    updatePicker()
  }

  override func didChangeText() {
    super.didChangeText()
    dismissedRange = nil
    updatePicker()
  }

  private func updatePicker() {
    guard let window, window.isKeyWindow, window.firstResponder === self, !hasMarkedText(),
      selectedRange().length == 0, let active = BoardWikiLinkAutocomplete.activeQuery(in: string,
        cursorUTF16: selectedRange().location) else {
      closePicker()
      return
    }
    if dismissedRange == active.range { return }
    dismissedRange = nil
    if targets == nil { targets = wikiLinkTargets?() }
    let next = targets?.suggestions(active.query) ?? []
    guard !next.isEmpty else {
      hidePanel()
      queryRange = nil
      options = []
      return
    }
    if next != options || active.range != queryRange { selection = 0 }
    options = next
    queryRange = active.range
    showPicker(in: window)
  }

  private func showPicker(in window: NSWindow) {
    let popup = panel ?? WikiLinkPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    if panel == nil {
      panel = popup
      popup.isOpaque = false
      popup.backgroundColor = .clear
      popup.hasShadow = false
      popup.becomesKeyOnlyIfNeeded = true
      popup.isReleasedWhenClosed = false
      window.addChildWindow(popup, ordered: .above)
      // Handle these before a sheet's default or cancel button can claim the event.
      keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        self?.handlePickerKey(event) == true ? nil : event
      }
    }
    let rows = WikiLinkRows(options: options, selection: selection, choose: { [weak self] in self?.accept($0) })
    let host = (popup.contentView as? NSHostingView<WikiLinkRows>) ?? NSHostingView(rootView: rows)
    host.rootView = rows
    if popup.contentView !== host { popup.contentView = host }
    let size = host.fittingSize
    let caret = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
    let screen = window.screen?.visibleFrame ?? window.frame
    let inset = WikiLinkRows.shadowInset
    let x = max(screen.minX - inset, min(caret.minX - inset, screen.maxX - size.width + inset))
    let below = caret.minY - size.height + inset - 4
    let y = below + inset >= screen.minY ? below : min(screen.maxY - size.height + inset, caret.maxY + 4 - inset)
    popup.setFrame(.init(origin: .init(x: x, y: y), size: size), display: true)
    popup.orderFront(nil)
  }

  private func handlePickerKey(_ event: NSEvent) -> Bool {
    guard let window, event.window === window, window.firstResponder === self,
      !hasMarkedText(), !options.isEmpty,
      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
    switch event.keyCode {
    case 125: selection = (selection + 1) % options.count
    case 126: selection = (selection + options.count - 1) % options.count
    case 36, 76, 48: accept(selection); return true
    case 53:
      let range = queryRange
      closePicker()
      dismissedRange = range
      return true
    default: return false
    }
    showPicker(in: window)
    return true
  }

  private func accept(_ index: Int) {
    guard options.indices.contains(index), !hasMarkedText(), window?.firstResponder === self,
      selectedRange().length == 0, let active = BoardWikiLinkAutocomplete.activeQuery(in: string,
        cursorUTF16: selectedRange().location), queryRange == active.range else { closePicker(); return }
    let candidate = options[index]
    closePicker()
    // NSTextView registers a single undo and delivers the normal draft-save notifications.
    insertText(candidate.insertion, replacementRange: active.range)
  }

  private func hidePanel() {
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
    if let panel {
      panel.parent?.removeChildWindow(panel)
      panel.orderOut(nil)
      self.panel = nil
    }
  }

  private func closePicker() {
    hidePanel()
    queryRange = nil
    dismissedRange = nil
    targets = nil
    options = []
  }
}

private struct WikiLinkRows: View {
  // The borderless panel needs room to draw the shadow around the paper.
  static let shadowInset: CGFloat = 24
  let options: [BoardWikiLinkSuggestion]
  let selection: Int
  let choose: (Int) -> Void

  var body: some View {
    let surface = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let highlight = RoundedRectangle(cornerRadius: 6, style: .continuous)
    VStack(alignment: .leading, spacing: 2) {
      ForEach(options.indices, id: \.self) { index in
        let item = options[index]
        let ink = item.kind == .region ? AtlasPalette.blueInk : AtlasPalette.umber
        Button { choose(index) } label: {
          HStack(spacing: 8) {
            Image(systemName: item.kind == .region ? "square.dashed" : "doc.text")
              .font(.system(size: 11.5, weight: .medium)).foregroundStyle(ink).accessibilityHidden(true)
            Text(item.title).font(AtlasTypeface.reading.font(13)).foregroundStyle(AtlasPalette.ink).lineLimit(1)
            Spacer(minLength: 0)
            AtlasStamp(title: item.subtitle, ink: ink).fixedSize()
          }
          .padding(.horizontal, 8).frame(height: 30)
          .background(index == selection ? AtlasPalette.gold.opacity(0.16) : .clear, in: highlight)
          .overlay {
            if index == selection { highlight.strokeBorder(AtlasPalette.gold.opacity(0.35)).allowsHitTesting(false) }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(item.subtitle + ", " + item.title)
        .accessibilityAddTraits(index == selection ? .isSelected : [])
      }
      PaperRule()
      Text(verbatim: "↑↓ · ↵ · Esc")
        .font(.system(size: 10)).foregroundStyle(AtlasPalette.umber.opacity(0.8))
        .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
    }
    .padding(6).frame(width: 286)
    .background(AtlasPalette.paper, in: surface)
    .overlay { surface.strokeBorder(AtlasPalette.line).allowsHitTesting(false) }
    .shadow(color: Color.black.opacity(0.14), radius: 14, y: 6)
    .padding(Self.shadowInset)
  }
}
