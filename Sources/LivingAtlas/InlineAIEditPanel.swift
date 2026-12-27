import AppKit
import AtlasCore
import SwiftUI

typealias InlineAIStream = (PreparedProviderRequest, String?, @escaping (String) async throws -> Void) async throws -> Void
typealias InlineAIProvider = () -> (profile: ProviderProfile, key: String?, streamOverride: InlineAIStream?)?

private enum InlineAIProviderKey: EnvironmentKey {
  static let defaultValue: InlineAIProvider? = nil
}

private enum InlineAISettingsKey: EnvironmentKey {
  static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
  var boardInlineAIProvider: InlineAIProvider? {
    get { self[InlineAIProviderKey.self] }
    set { self[InlineAIProviderKey.self] = newValue }
  }
  var boardInlineAISettings: (() -> Void)? {
    get { self[InlineAISettingsKey.self] }
    set { self[InlineAISettingsKey.self] = newValue }
  }
}

extension View {
  @MainActor func boardInlineAI(session: Session, store: AtlasStore? = nil) -> some View {
    environment(\.boardInlineAIProvider, { [weak session] in
      guard let session, let (profile, key) = try? session.inlineAIConnection(in: store) else { return nil }
      return (profile, key, nil)
    })
    .environment(\.boardInlineAISettings, { [weak session] in session?.openSettings(.models) })
  }
}

@MainActor private final class InlineAIState: ObservableObject {
  weak var panel: InlineAIEditPanel?
  let original: String
  let profile: ProviderProfile?
  let chinese = !AtlasL10n.language.hasPrefix("en")
  @Published var custom = ""
  @Published var diff = false
  @Published var running = false
  @Published var output = ""
  @Published var errorMessage: String?
  private var action: InlineAIAction?
  private var task: Task<Void, Never>?
  private var refresh: Task<Void, Never>?
  private var buffer = ""

  init(original: String, profile: ProviderProfile?) {
    self.original = original
    self.profile = profile
  }

  var hasOutput: Bool { !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  var showingResult: Bool { running || errorMessage != nil || hasOutput }

  func submit(_ verb: InlineAIAction?) {
    guard !running, let panel, panel.canEdit, let profile,
      verb != nil || !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    guard let connection = panel.editor?.inlineAIProvider?(), connection.profile == profile,
      BoardSynthesisController.canStream(profile: profile, key: connection.key) else {
      panel.dismiss()
      panel.editor?.openInlineAI()
      return
    }
    action = verb
    buffer = ""
    output = ""
    errorMessage = nil
    running = true
    task = Task { [weak self] in
      guard let self else { return }
      do {
        try Task.checkCancellation()
        let prepared = try InlineAIPromptBuilder.prepare(profile: profile, selectedText: original,
          surroundingContext: panel.surroundingContext, action: verb, customInstruction: verb == nil ? custom : nil, isChinese: chinese)
        let emit: (String) async throws -> Void = { [weak self] delta in
          try Task.checkCancellation()
          await MainActor.run { [weak self] in self?.append(delta) }
        }
        if let stream = connection.streamOverride {
          try await stream(prepared, connection.key, emit)
        } else {
          try await profile.stream(prepared: prepared, key: connection.key, onText: emit)
        }
        try Task.checkCancellation()
        stop()
        if !hasOutput { errorMessage = AtlasL10n.InlineAI.failed }
      } catch {
        guard !Task.isCancelled else { return }
        stop()
        errorMessage = error.localizedDescription
      }
    }
  }

  private func append(_ delta: String) {
    guard running else { return }
    buffer += delta
    guard refresh == nil else { return }
    refresh = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(80))
      guard !Task.isCancelled, let self else { return }
      output = buffer
      refresh = nil
    }
  }

  func retry() { submit(action) }

  func stop() {
    task?.cancel()
    task = nil
    refresh?.cancel()
    refresh = nil
    output = buffer
    running = false
  }
}

/// A key child panel owns the instruction field. The editor retains its own selection and undo manager.
final class InlineAIEditPanel: NSPanel {
  fileprivate weak var editor: BoardWikiLinkTextView?
  private let target: NSRange
  private let snapshot: String
  private let state: InlineAIState
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  init(editor: BoardWikiLinkTextView, target: NSRange) {
    self.editor = editor
    self.target = target
    snapshot = editor.string
    let connection = editor.inlineAIProvider?()
    let ready = connection.flatMap { BoardSynthesisController.canStream(profile: $0.profile, key: $0.key) ? $0.profile : nil }
    state = InlineAIState(original: (snapshot as NSString).substring(with: target), profile: ready)
    super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    state.panel = self
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    setAccessibilityIdentifier("editor.inlineAI.panel")
    contentView = NSHostingView(rootView: InlineAIContent(state: state))
  }

  func present(in window: NSWindow) {
    appearance = window.effectiveAppearance
    let anchor = editor?.firstRect(forCharacterRange: target, actualRange: nil) ?? window.frame
    let screen = window.screen?.visibleFrame ?? window.frame
    let size = contentView!.fittingSize
    let x = max(screen.minX, min(anchor.minX, screen.maxX - size.width))
    let below = anchor.minY - size.height - 6
    let y = below >= screen.minY ? below : min(screen.maxY - size.height, anchor.maxY + 6)
    setFrame(.init(origin: .init(x: x, y: y), size: size), display: true)
    window.addChildWindow(self, ordered: .above)
    makeKeyAndOrderFront(nil)
  }

  fileprivate var surroundingContext: String {
    guard let range = Range(target, in: snapshot) else { return "" }
    return String(snapshot[..<range.lowerBound].suffix(500)) + "\n…\n" + snapshot[range.upperBound...].prefix(500)
  }

  private var composing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }
  fileprivate var canEdit: Bool {
    guard let editor, let parent, editor.window === parent, editor.isEditable,
      !editor.hasMarkedText(), !composing else { return false }
    return editor.string.utf8.elementsEqual(snapshot.utf8) && editor.selectedRange() == target
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, !composing {
      let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
      if event.keyCode == 53 && flags.isEmpty { dismiss(); return }
      if [36, 76].contains(event.keyCode), flags.isEmpty || flags == .shift {
        if flags.isEmpty, state.errorMessage != nil, !state.hasOutput { state.retry() }
        else if state.showingResult { commit(below: flags == .shift) }
        else if flags.isEmpty { state.submit(nil) }
        return
      }
    }
    super.sendEvent(event)
  }

  override func resignKey() {
    super.resignKey()
    dismissIfIdle()
  }

  func dismissIfIdle() {
    if !state.running && !state.hasOutput && state.errorMessage == nil { dismiss(restore: false) }
  }

  func dismiss(restore: Bool = true) {
    guard let parent else { return }
    state.stop()
    parent.removeChildWindow(self)
    editor?.inlineAIPanel = nil
    orderOut(nil)
    if restore, let editor, editor.window === parent {
      parent.makeKey()
      parent.makeFirstResponder(editor)
    }
  }

  fileprivate func commit(below: Bool) {
    guard !state.running, state.hasOutput, let editor else { return }
    guard canEdit else { if !composing { dismiss() }; return }
    let value = (below ? "\n\n" : "") + state.output
    let range = below ? NSRange(location: NSMaxRange(target), length: 0) : target
    dismiss()
    guard !editor.hasMarkedText() else { return }
    editor.breakUndoCoalescing()
    editor.insertText(value, replacementRange: range)
    editor.breakUndoCoalescing()
    let inserted = NSRange(location: range.location, length: value.utf16.count)
    guard NSMaxRange(inserted) <= editor.string.utf16.count,
      (editor.string as NSString).substring(with: inserted) == value else { return }
    editor.setSelectedRange(below ? NSRange(location: NSMaxRange(inserted), length: 0) : inserted)
    editor.scrollRangeToVisible(editor.selectedRange())
  }
}

private struct InlineAIContent: View {
  typealias L = AtlasL10n.InlineAI
  @ObservedObject var state: InlineAIState
  @FocusState private var focused: Bool

  var body: some View {
    let frame = RoundedRectangle(cornerRadius: 14, style: .continuous)
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 8) {
        AtlasCompassEmblem(size: 24, icon: "sparkles")
        Text(verbatim: L.entry.replacingOccurrences(of: "✨ ", with: ""))
          .font(.system(size: 15, weight: .semibold, design: .serif))
          .foregroundStyle(AtlasPalette.ink)
        if let destination = state.profile?.privacyDestinationLabel {
          let ink = destination.isLocal ? AtlasPalette.sage : AtlasPalette.umber
          HStack(spacing: 5) {
            Circle().fill(ink).frame(width: 5.5, height: 5.5)
            Text(verbatim: destination.isLocal ? L.local(destination.host) : L.cloud(destination.host))
              .font(.system(size: 11, weight: .medium))
          }
          .foregroundStyle(ink)
          .padding(.horizontal, 8.5).padding(.vertical, 3.5)
          .background(ink.opacity(0.11), in: RoundedRectangle(cornerRadius: 99, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 99, style: .continuous)
              .strokeBorder(ink.opacity(0.28), lineWidth: 0.7)
          }
          .accessibilityIdentifier("editor.inlineAI.privacy")
        }
        Spacer()
        Button(AtlasL10n.Common.cancel) { state.panel?.dismiss() }.buttonStyle(.plain)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(AtlasPalette.umber).accessibilityIdentifier("editor.inlineAI.cancel")
      }
      PaperRule(opacity: 0.55)
      if state.profile == nil {
        Text(L.setup).foregroundStyle(AtlasPalette.umber)
        Button(L.settings) {
          let open = state.panel?.editor?.inlineAISettings
          state.panel?.dismiss()
          open?()
        }.buttonStyle(PaperButton(primary: true, compact: true))
          .accessibilityIdentifier("editor.inlineAI.settings")
      } else if state.showingResult {
        result
      } else {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 7) {
          ForEach(InlineAIAction.allCases) { verb in
            Button { state.submit(verb) } label: {
              Text(verbatim: verb.title(isChinese: state.chinese))
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
                .background(AtlasPalette.paperInset.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.7)
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }.buttonStyle(.plain).accessibilityIdentifier("editor.inlineAI." + verb.rawValue)
          }
        }
        TextField(L.custom, text: $state.custom).textFieldStyle(.plain).lineLimit(1).focused($focused)
          .font(AtlasTypeface.reading.font(13))
          .padding(.horizontal, 11).padding(.vertical, 8)
          .background(AtlasPalette.paperInset.opacity(0.84), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .strokeBorder(
                focused ? AtlasPalette.gold.opacity(0.75) : AtlasPalette.line.opacity(0.50),
                lineWidth: focused ? 1.15 : 0.8
              )
          }
          .accessibilityIdentifier("editor.inlineAI.customInput").onAppear { focused = true }
        Text(L.scope).font(.caption).foregroundStyle(AtlasPalette.umber)
      }
    }
    .font(.system(size: 13)).foregroundStyle(AtlasPalette.ink)
    .padding(16).frame(width: 456, height: state.profile == nil ? 156 : (state.showingResult ? 276 : 228), alignment: .topLeading)
    .background(AtlasPalette.paper, in: frame)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
    }
    .clipShape(frame)
    .overlay { frame.strokeBorder(AtlasPalette.line.opacity(0.65), lineWidth: 0.9).allowsHitTesting(false) }
  }

  @ViewBuilder private var result: some View {
    HStack {
      AtlasPillOption(title: L.preview, selected: !state.diff) { state.diff = false }
      AtlasPillOption(title: L.diff, selected: state.diff) { state.diff = true }
        .accessibilityIdentifier("editor.inlineAI.diffToggle")
      Spacer()
      if state.running {
        ProgressView().controlSize(.small)
        Button(AtlasL10n.Synthesis.stop) { state.stop() }.buttonStyle(PaperButton(compact: true))
          .accessibilityIdentifier("editor.inlineAI.stop")
      }
    }
    ScrollView {
      VStack(alignment: .leading) {
        if state.diff {
          Text(diffText).lineSpacing(3).accessibilityIdentifier("editor.inlineAI.diff")
        } else {
          SynthesisLiveMarkdownView(markdown: state.output)
            .accessibilityElement(children: .contain).accessibilityIdentifier("editor.inlineAI.preview")
        }
        if let message = state.errorMessage {
          Text(verbatim: message).foregroundStyle(AtlasPalette.terracotta)
            .accessibilityIdentifier("editor.inlineAI.error")
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
    }
    .background(AtlasPalette.paperInset.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(AtlasPalette.line.opacity(0.38), lineWidth: 0.7)
    }
    if !state.running {
      HStack {
        Button(L.retry) { state.retry() }.buttonStyle(PaperButton(compact: true))
          .accessibilityIdentifier("editor.inlineAI.retry")
        Spacer()
        if state.hasOutput {
          Button(L.below + " ⇧↩") { state.panel?.commit(below: true) }.buttonStyle(PaperButton(compact: true))
            .accessibilityIdentifier("editor.inlineAI.insertBelow")
          Button(L.replace + " ↩") { state.panel?.commit(below: false) }.buttonStyle(PaperButton(primary: true, compact: true))
            .accessibilityIdentifier("editor.inlineAI.replace")
        }
      }
    }
  }

  private var diffText: AttributedString {
    var result = AttributedString()
    for segment in InlineAIDiff.compute(original: state.original, revised: state.output) {
      switch segment {
      case .equal(let text): result += AttributedString(text)
      case .deleted(let text):
        var removed = AttributedString(text)
        removed.foregroundColor = AtlasPalette.terracotta
        removed.strikethroughStyle = .single
        result += removed
      case .inserted(let text):
        var added = AttributedString(text)
        added.foregroundColor = AtlasPalette.sage
        added.backgroundColor = AtlasPalette.sage.opacity(0.16)
        result += added
      }
    }
    return result
  }
}
