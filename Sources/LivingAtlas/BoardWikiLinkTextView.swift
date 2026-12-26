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
  private enum Option: Equatable {
    case link(BoardWikiLinkSuggestion)
    case slash(MarkdownSlashCommand)

    var accessibilityLabel: String {
      switch self {
      case .link(let item): item.subtitle + ", " + item.title
      case .slash(let command): command.title + ", /" + command.alias
      }
    }
  }
  private var options: [Option] = []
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
    let caret = selectedRange()
    guard let window, window.isKeyWindow, window.firstResponder === self, isEditable, !hasMarkedText(),
      caret.length == 0 else { closePicker(); return }

    let next: [Option]
    let range: NSRange
    if let active = BoardWikiLinkAutocomplete.activeQuery(in: string, cursorUTF16: caret.location) {
      range = active.range
      if targets == nil { targets = wikiLinkTargets?() }
      next = targets?.suggestions(active.query).map(Option.link) ?? []
    } else if let active = MarkdownSlashMenu.activeQuery(in: string, cursorUTF16: caret.location) {
      range = active.range
      next = MarkdownSlashMenu.matching(active.query).map(Option.slash)
    } else {
      closePicker()
      return
    }
    guard !next.isEmpty, dismissedRange?.location != range.location else {
      hidePanel()
      queryRange = nil
      options = []
      return
    }
    if next != options || range != queryRange { selection = 0 }
    options = next
    queryRange = range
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
    let choose: (Int) -> Void = { [weak self] in self?.accept($0) }
    let rows = PickerRows(options: options, selection: selection, choose: choose)
    let host = (popup.contentView as? NSHostingView<PickerRows>) ?? NSHostingView(rootView: rows)
    host.rootView = rows
    if popup.contentView !== host { popup.contentView = host }
    let size = host.fittingSize
    let caret = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
    let screen = window.screen?.visibleFrame ?? window.frame
    let inset = PickerRows.shadowInset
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
    let caret = selectedRange()
    guard options.indices.contains(index), isEditable, !hasMarkedText(), window?.firstResponder === self,
      caret.length == 0 else { closePicker(); return }
    switch options[index] {
    case .link(let candidate):
      guard let active = BoardWikiLinkAutocomplete.activeQuery(in: string, cursorUTF16: caret.location),
        active.range == queryRange else { closePicker(); return }
      closePicker()
      insertText(candidate.insertion, replacementRange: active.range)
    case .slash(let command):
      guard let active = MarkdownSlashMenu.activeQuery(in: string, cursorUTF16: caret.location),
        active.range == queryRange else { closePicker(); return }
      closePicker()
      // Separate the expansion from both the typed filter and subsequent typing.
      breakUndoCoalescing()
      insertText(command.template, replacementRange: active.range)
      breakUndoCoalescing()
      let inserted = NSRange(location: active.range.location, length: command.template.utf16.count)
      guard let range = Range(inserted, in: string), string[range] == command.template else { return }
      setSelectedRange(NSRange(location: active.range.location + command.cursorOffsetUTF16, length: 0))
      if command == .wikilink { updatePicker() }
    }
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
    targets = nil
    options = []
  }

  private struct PickerRows: View {
    static let shadowInset: CGFloat = 24
    let options: [Option]
    let selection: Int
    let choose: (Int) -> Void

    var body: some View {
      let surface = RoundedRectangle(cornerRadius: 10, style: .continuous)
      VStack(alignment: .leading, spacing: 2) {
        if case .slash = options.first {
          SlashMenuRows(count: options.count, selection: selection, row: row)
        } else {
          ForEach(options.indices, id: \.self, content: row)
        }
        PaperRule()
        Text(verbatim: AtlasL10n.Slash.keys)
          .font(.system(size: 10)).foregroundStyle(AtlasPalette.umber.opacity(0.8))
          .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
      }
      .padding(6).frame(width: 286)
      .background(AtlasPalette.paper, in: surface)
      .overlay { surface.strokeBorder(AtlasPalette.line).allowsHitTesting(false) }
      .shadow(color: Color.black.opacity(0.14), radius: 14, y: 6)
      .padding(Self.shadowInset)
    }

    private func row(_ index: Int) -> some View {
      let highlight = RoundedRectangle(cornerRadius: 6, style: .continuous)
      return Button { choose(index) } label: {
        HStack(spacing: 8) {
          switch options[index] {
          case .link(let item):
            let ink = item.kind == .region ? AtlasPalette.blueInk : AtlasPalette.umber
            icon(item.kind == .region ? "square.dashed" : "doc.text", ink: ink)
            title(item.title)
            Spacer(minLength: 0)
            AtlasStamp(title: item.subtitle, ink: ink).fixedSize()
          case .slash(let command):
            icon(command.symbol, ink: AtlasPalette.umber).frame(width: 18)
            title(command.title)
            Spacer(minLength: 0)
            Text(verbatim: "/" + command.alias).font(.system(size: 11, design: .monospaced))
              .foregroundStyle(AtlasPalette.umber.opacity(0.85))
          }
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
      .accessibilityLabel(options[index].accessibilityLabel)
      .accessibilityAddTraits(index == selection ? .isSelected : [])
    }

    private func icon(_ symbol: String, ink: Color) -> some View {
      Image(systemName: symbol).font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(ink).accessibilityHidden(true)
    }

    private func title(_ text: String) -> some View {
      Text(verbatim: text).font(AtlasTypeface.reading.font(13)).foregroundStyle(AtlasPalette.ink).lineLimit(1)
    }
  }
}

private struct SlashMenuRows<Row: View>: View {
  let count: Int
  let selection: Int
  let row: (Int) -> Row

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(spacing: 2) {
          ForEach(0..<count, id: \.self) { index in row(index).id(index) }
        }
      }
      .frame(height: CGFloat(min(count, 8) * 32 - 2))
      .onChange(of: selection) { _, index in proxy.scrollTo(index) }
    }
  }
}
