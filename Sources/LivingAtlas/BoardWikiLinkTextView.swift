import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
  var inlineAIProvider: InlineAIProvider?
  var inlineAISettings: (() -> Void)?
  var inlineAIPanel: InlineAIEditPanel?
  var wikiLinkTargets: (() -> BoardWikiLinkAutocomplete.Targets?)?
  var onInsertImageData: ((Data, String) -> String?)? {
    didSet {
      if oldValue == nil, onInsertImageData != nil {
        registerForDraggedTypes(registeredDraggedTypes + Self.imageTypes + [.fileURL, Self.filenames])
      }
    }
  }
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
    inlineAIPanel?.dismiss(restore: false)
    endEditingSession()
    for token in observers { NotificationCenter.default.removeObserver(token) }
    observers.removeAll()
    guard let window else { return }
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: NSTextView.didChangeSelectionNotification, object: self,
      queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.updatePicker() } })
    observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window,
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
    if accepted {
      if keyMonitor == nil {
        // Claim editor commands before menus and a sheet's default button, even after Escape.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
          guard let self, event.window === self.window else { return event }
          return self.handlePickerKey(event) || self.handleMarkdownKey(event) ? nil : event
        }
      }
      DispatchQueue.main.async { [weak self] in self?.updatePicker() }
    }
    return accepted
  }

  override func resignFirstResponder() -> Bool {
    let accepted = super.resignFirstResponder()
    if accepted { inlineAIPanel?.dismissIfIdle(); endEditingSession() }
    return accepted
  }

  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    inlineAIPanel?.dismiss(restore: false)
    closePicker()
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
  }

  override func unmarkText() {
    super.unmarkText()
    updatePicker()
  }

  override func didChangeText() {
    super.didChangeText()
    inlineAIPanel?.dismiss(restore: false)
    dismissedRange = nil
    updatePicker()
  }

  private func updatePicker() {
    let caret = selectedRange()
    guard inlineAIPanel == nil, let window, window.isKeyWindow, window.firstResponder === self, isEditable, !hasMarkedText()
      else { closePicker(); return }
    if caret.length > 0 {
      options = []
      queryRange = nil
      targets = nil
      showFormatBar(in: window)
      return
    }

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

  private func childPanel(in window: NSWindow) -> NSPanel {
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
    }
    return popup
  }

  private func showPicker(in window: NSWindow) {
    let popup = childPanel(in: window)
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
      let template = command.template
      insertText(template, replacementRange: active.range)
      breakUndoCoalescing()
      let inserted = NSRange(location: active.range.location, length: template.utf16.count)
      guard let range = Range(inserted, in: string), string[range] == template else { return }
      setSelectedRange(NSRange(location: active.range.location + command.cursorOffsetUTF16,
        length: command == .toggle ? AtlasL10n.Slash.summary.utf16.count : 0))
      if command == .wikilink { updatePicker() }
    }
  }

  private func endEditingSession() {
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
    closePicker()
  }

  private func hidePanel() {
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

  private func apply(_ edit: MarkdownFormatting.Transform) {
    guard isEditable, !hasMarkedText() else { return }
    breakUndoCoalescing()
    insertText(edit.replacement, replacementRange: edit.range)
    breakUndoCoalescing()
    if NSMaxRange(edit.selection) <= string.utf16.count { setSelectedRange(edit.selection) }
  }

  private func format(_ action: InlineFormat) {
    guard window?.firstResponder === self, !hasMarkedText() else { return }
    apply(MarkdownFormatting.toggleWrap(action, in: string, range: selectedRange()))
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    handleMarkdownKey(event) || super.performKeyEquivalent(with: event)
  }

  override func keyDown(with event: NSEvent) {
    if !handlePickerKey(event) && !handleMarkdownKey(event) { super.keyDown(with: event) }
  }

  private func handleMarkdownKey(_ event: NSEvent) -> Bool {
    guard window?.firstResponder === self, isEditable, !hasMarkedText() else { return false }
    let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let range = selectedRange()
    let key = flags.contains(.command) ? event.charactersIgnoringModifiers?.lowercased() : nil
    if flags == .command {
      switch key {
      case "j": openInlineAI()
      case "b": format(.bold)
      case "i": format(.italic)
      case "e": format(.code)
      // A collapsed caret leaves Command-K to the application command palette.
      case "k" where range.length > 0: format(.link)
      case "v" where onInsertImageData != nil: paste(nil)
      default: return false
      }
    } else if flags == [.command, .shift] && key == "x" {
      format(.strikethrough)
    } else if flags == [.command, .shift] && key == "t" {
      apply(MarkdownFormatting.toggleChecklist(in: string, range: range))
    } else if flags == [.command, .shift] && key == "m" {
      format(.cloze)
    } else if !options.isEmpty {
      return false
    } else if flags.isEmpty && event.keyCode == 53 && panel != nil {
      closePicker()
    } else if flags.isEmpty && (event.keyCode == 36 || event.keyCode == 76), range.length == 0,
      let edit = MarkdownFormatting.smartNewline(in: string, cursorUTF16: range.location) {
      apply(edit)
    } else if event.keyCode == 48 && (flags.isEmpty || flags == .shift),
      let edit = MarkdownFormatting.indentListLines(in: string, range: range, outdent: flags == .shift) {
      apply(edit)
    } else { return false }
    return true
  }

  func openInlineAI() {
    guard let window, window.firstResponder === self, isEditable, !hasMarkedText(),
      inlineAIPanel == nil else { return }
    let text = string as NSString
    var range = selectedRange()
    if range.length == 0 {
      var start = 0, end = 0
      text.getParagraphStart(&start, end: nil, contentsEnd: &end, for: range)
      range = NSRange(location: start, length: end - start)
    }
    guard !text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if selectedRange() != range { setSelectedRange(range) }
    closePicker()
    let popup = InlineAIEditPanel(editor: self, target: range)
    inlineAIPanel = popup
    popup.present(in: window)
  }

  private func showFormatBar(in window: NSWindow) {
    let popup = childPanel(in: window)
    if !(popup.contentView is NSHostingView<SelectionFormatBar>) {
      popup.contentView = NSHostingView(rootView: SelectionFormatBar(
        choose: { [weak self] in self?.format($0) }, ai: { [weak self] in self?.openInlineAI() }))
    }
    guard let size = popup.contentView?.fittingSize else { return }
    let rect = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
    let screen = window.screen?.visibleFrame ?? window.frame
    let x = max(screen.minX, min(rect.midX - size.width / 2, screen.maxX - size.width))
    let above = rect.maxY - 6
    let y = above + size.height <= screen.maxY ? above : rect.minY - size.height + 6
    popup.setFrame(.init(origin: .init(x: x, y: max(screen.minY, y)), size: size), display: true)
    if !popup.isVisible { popup.orderFront(nil) }
  }

  private static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
  private static let imageTypes: [NSPasteboard.PasteboardType] = [
    .png, .init(UTType.jpeg.identifier), .init(UTType.webP.identifier), .tiff
  ]

  private func imageURL(_ board: NSPasteboard) -> URL? {
    let file = board.string(forType: .fileURL).flatMap(URL.init(string:))
      ?? (board.propertyList(forType: Self.filenames) as? [String])?.first.map { URL(fileURLWithPath: $0) }
    guard let file, file.isFileURL,
      UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true else { return nil }
    return file
  }

  private func canInsertImage(_ board: NSPasteboard) -> Bool {
    isEditable && !hasMarkedText() && onInsertImageData != nil &&
      (imageURL(board) != nil || (board.availableType(from: [.string]) == nil &&
        board.availableType(from: Self.imageTypes) != nil))
  }

  @discardableResult
  func insertImage(from board: NSPasteboard, at range: NSRange) -> Bool {
    guard canInsertImage(board), let onInsertImageData else { return false }
    let data: Data, type: String
    if let url = imageURL(board) {
      guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
        info.isRegularFile == true, let size = info.fileSize, size <= 100_000_000,
        let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
      data = bytes
      type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? url.pathExtension
    } else {
      guard let flavor = board.availableType(from: Self.imageTypes), let bytes = board.data(forType: flavor) else { return false }
      data = bytes
      type = UTType(flavor.rawValue)?.preferredMIMEType ?? flavor.rawValue
    }
    guard let ref = onInsertImageData(data, type) else { return false }
    apply(.init(range, "![](" + ref + ")\n"))
    return true
  }

  override func paste(_ sender: Any?) {
    if !insertImage(from: sender as? NSPasteboard ?? .general, at: selectedRange()) { super.paste(sender) }
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    canInsertImage(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    canInsertImage(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
  }

  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    canInsertImage(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard canInsertImage(sender.draggingPasteboard) else { return super.performDragOperation(sender) }
    let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
    return insertImage(from: sender.draggingPasteboard, at: NSRange(location: min(index, string.utf16.count), length: 0))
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

struct SelectionFormatBar: View {
  let choose: (InlineFormat) -> Void
  let ai: () -> Void

  var body: some View {
    HStack(spacing: 2) {
      button(.bold, AtlasL10n.Format.bold, "bold")
      button(.italic, AtlasL10n.Format.italic, "italic")
      button(.code, AtlasL10n.Format.code, "chevron.left.forwardslash.chevron.right")
      button(.strikethrough, AtlasL10n.Format.strike, "strikethrough")
      Divider().frame(height: 15)
      button(.link, AtlasL10n.Format.link, "link")
      button(.wikilink, AtlasL10n.Slash.wikilink, nil)
      button(.cloze, AtlasL10n.Format.cloze, "lock.shield", tint: AtlasPalette.ochre)
      Divider().frame(height: 15)
      Button(action: ai) {
        Text(verbatim: AtlasL10n.InlineAI.entry).padding(.horizontal, 8.5).frame(height: 24)
          .background(AtlasPalette.gold.opacity(0.15), in: Capsule(style: .circular))
          .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.35), lineWidth: 0.7) }
      }.buttonStyle(.plain).focusable(false).help(AtlasL10n.InlineAI.entry + " ⌘J")
        .accessibilityIdentifier("editor.selection.ai")
    }
    .font(.system(size: 13, weight: .medium)).foregroundStyle(AtlasPalette.ink)
    .padding(.horizontal, 5).padding(.vertical, 4)
    .background(AtlasPalette.paper, in: Capsule(style: .circular))
    .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.42), lineWidth: 0.9).allowsHitTesting(false) }
    .shadow(color: AtlasPalette.shadowInk.opacity(0.16), radius: 7, y: 2.5).padding(12).fixedSize()
  }

  private func button(_ action: InlineFormat, _ label: String, _ symbol: String?, tint: Color? = nil) -> some View {
    Button { choose(action) } label: {
      Group {
        if let symbol { Image(systemName: symbol).foregroundStyle(tint ?? AtlasPalette.ink) }
        else { Text(verbatim: "[[").monospaced().bold() }
      }.frame(width: 27, height: 24).contentShape(Rectangle())
    }
    .buttonStyle(.plain).focusable(false).help(label).accessibilityLabel(label)
    .accessibilityIdentifier("markdown.format." + action.rawValue)
  }
}
