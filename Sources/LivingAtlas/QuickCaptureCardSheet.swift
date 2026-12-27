import AppKit
import AtlasCore
import SwiftUI

enum QuickCaptureRecallPolicy {
  static func effectiveLock(manualChoice: Bool?, clozeCount: Int) -> Bool {
    if let manualChoice { return manualChoice }
    return clozeCount > 0
  }
}

struct QuickCaptureCardSheet: View {
  static let shortcut: KeyEquivalent = "c"
  static let modifiers: EventModifiers = [.option, .command]
  static let shortcutLabel = "⌥⌘C"

  private enum Destination { case board, inbox }

  let regions: [CanvasRegion]
  let inbox: GlobalInboxController
  let close: () -> Void
  let save: (String, String, BoardTag?, String?, [GlobalInboxImageAttachment], Bool) throws -> Void

  @ViewState private var destination = Destination.board
  @ViewState private var title = ""
  @ViewState private var bodyText = ""
  @ViewState private var images: [GlobalInboxDraftImage] = []
  @ViewState private var status: BoardTag?
  @ViewState private var regionID: String?
  @ViewState private var manualLockForRecall: Bool?
  @ViewState private var error: String?
  @ViewState private var titlePasteMonitor: Any?
  @FocusState private var titleFocused: Bool

  init(regions: [CanvasRegion], defaultRegionID: String?, inbox: GlobalInboxController, close: @escaping () -> Void,
       initialBody: String = "",
       save: @escaping (String, String, BoardTag?, String?, [GlobalInboxImageAttachment]) throws -> Void) {
    self.regions = regions
    self.inbox = inbox
    self.close = close
    self.save = { title, body, status, region, attachments, _ in
      try save(title, body, status, region, attachments)
    }
    _regionID = ViewState(initialValue: defaultRegionID)
    _bodyText = ViewState(initialValue: initialBody)
  }

  init(regions: [CanvasRegion], defaultRegionID: String?, inbox: GlobalInboxController, close: @escaping () -> Void,
       initialBody: String = "",
       saveWithRecall: @escaping (String, String, BoardTag?, String?, [GlobalInboxImageAttachment], Bool) throws -> Void) {
    self.regions = regions
    self.inbox = inbox
    self.close = close
    self.save = saveWithRecall
    _regionID = ViewState(initialValue: defaultRegionID)
    _bodyText = ViewState(initialValue: initialBody)
  }

  private var detectedClozeCount: Int {
    RecallClozeParse.utf16Spans(in: bodyText).count
  }

  private var shouldLockForRecall: Bool {
    QuickCaptureRecallPolicy.effectiveLock(manualChoice: manualLockForRecall, clozeCount: detectedClozeCount)
  }

  private var canSave: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack(spacing: 10) {
        AtlasCompassEmblem(size: 28, icon: "square.and.pencil")
        Text(AtlasL10n.CardLinks.capture())
          .font(.system(size: 18, weight: .medium, design: .serif))
        Spacer()
        Text(verbatim: Self.shortcutLabel)
          .font(.system(size: 10.5, weight: .medium, design: .monospaced))
          .foregroundStyle(AtlasPalette.umber)
          .padding(.horizontal, 6.5).padding(.vertical, 2.5)
          .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.7)
          }
      }
      AtlasSegmentedControl(
        selection: Binding(
          get: { destination },
          set: { next in destination = next; error = nil }
        ),
        options: [
          .init(value: Destination.board, title: AtlasL10n.Inbox.currentBoard, icon: "rectangle.3.group", accessibilityID: "board.capture.dest.board"),
          .init(value: Destination.inbox, title: AtlasL10n.Inbox.globalDestination, icon: "tray.and.arrow.down", accessibilityID: "board.capture.dest.inbox")
        ],
        compact: true
      )
      .frame(width: 248)
      .accessibilityLabel(AtlasL10n.Inbox.destination)

      TextField(AtlasL10n.Inbox.optionalTitle, text: $title)
        .textFieldStyle(.plain)
        .padding(8)
        .modifier(AtlasInputWell(focused: titleFocused, border: (AtlasPalette.line.opacity(0.55), 0.8)))
        .focused($titleFocused)
        .accessibilityIdentifier("board.capture.title")
      GlobalInboxEditor(text: $bodyText, placeholder: AtlasL10n.Inbox.placeholder,
        height: 110, paste: paste, drop: addFiles, save: submit)
        .accessibilityIdentifier("board.capture.body")
      GlobalInboxImageStrip(images: $images)
      GlobalInboxImageActions(paste: paste, addFiles: addFiles)

      if destination == .board {
        HStack(spacing: 6) {
          Text(AtlasL10n.CardLinks.status).font(.subheadline).foregroundStyle(AtlasPalette.umber)
          ForEach(AtlasStore.quickCaptureStatuses, id: \.self) { tag in statusPill(tag) }
        }
        HStack(spacing: 6) {
          Text(AtlasL10n.CardLinks.destination).font(.subheadline).foregroundStyle(AtlasPalette.umber)
          Menu {
            Button(AtlasL10n.CardLinks.viewport) { regionID = nil }
            ForEach(regions) { region in Button(region.title) { regionID = region.id } }
          } label: {
            AtlasMenuPillLabel(title: regions.first { $0.id == regionID }?.title ?? AtlasL10n.CardLinks.viewport)
          }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true))
          Spacer(minLength: 6)
          recallLockTogglePill
        }
      }

      if let error { Text(error).font(.subheadline).foregroundStyle(AtlasPalette.terracotta) }
      HStack(spacing: 10) {
        Spacer()
        Button(AtlasL10n.Board.取消, action: close)
          .buttonStyle(PaperButton())
          .keyboardShortcut(.cancelAction)
        Button(action: submit) {
          HStack(spacing: 7) {
            Text(AtlasL10n.Inbox.save)
            Text(verbatim: "⌘↩")
              .font(.system(size: 10, weight: .medium, design: .monospaced))
              .padding(.horizontal, 5).padding(.vertical, 1.5)
              .background(AtlasPalette.cream.opacity(0.18), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
          }
        }
          .buttonStyle(PaperButton(primary: true))
          .keyboardShortcut(.return, modifiers: .command)
          .disabled(!canSave)
      }
    }
    .padding(22)
    .frame(idealWidth: 500, maxWidth: 500)
    .foregroundStyle(AtlasPalette.ink)
    .tint(AtlasPalette.blueInk)
    .paperSheet(cornerRadius: 14, elevated: true)
    .overlay {
      VStack(spacing: 0) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.62), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
        Spacer(minLength: 0)
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .allowsHitTesting(false)
    }
    .dropDestination(for: URL.self) { urls, _ in addFiles(urls) }
    .onExitCommand(perform: close)
    .defaultFocus($titleFocused, true)
    .onAppear {
      titleFocused = true
      titlePasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
        guard titleFocused,
          event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
          event.charactersIgnoringModifiers?.lowercased() == "v",
          let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor,
          !editor.hasMarkedText(), paste() else { return event }
        return nil
      }
    }
    .onDisappear {
      if let titlePasteMonitor { NSEvent.removeMonitor(titlePasteMonitor) }
      titlePasteMonitor = nil
    }
  }

  private func statusPill(_ tag: BoardTag) -> some View {
    let selected = status == tag
    let tint = tag.color.ink
    return Button { status = selected ? nil : tag } label: {
      HStack(spacing: 5) {
        Image(systemName: selected ? "checkmark" : "circle.fill")
          .font(.system(size: selected ? 9 : 5, weight: .semibold))
          .frame(width: 10).foregroundStyle(tint)
        Text(tag.displayName).font(.caption.weight(.medium)).foregroundStyle(AtlasPalette.ink)
      }
      .padding(.horizontal, 9).padding(.vertical, 5)
      .background(selected ? tint.opacity(0.15) : AtlasPalette.paperInset, in: Capsule(style: .circular))
      .overlay {
        Capsule(style: .circular).strokeBorder(selected ? tint.opacity(0.55) : AtlasPalette.line.opacity(0.5), lineWidth: selected ? 1.1 : 0.75)
      }
      .contentShape(Capsule(style: .circular))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(tag.displayName)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var recallLockTogglePill: some View {
    let active = shouldLockForRecall
    let clozes = detectedClozeCount
    return Button {
      manualLockForRecall = !active
    } label: {
      HStack(spacing: 5) {
        Image(systemName: active ? "lock.shield.fill" : "lock.shield")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(active ? AtlasPalette.ochre : AtlasPalette.umber)
        Text(AtlasL10n.Lens.lock)
          .font(.caption.weight(.medium))
          .foregroundStyle(active ? AtlasPalette.ink : AtlasPalette.umber)
        if clozes > 0 {
          Text(verbatim: "{{\(clozes)}}")
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(AtlasPalette.ochre)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1)
            .background(AtlasPalette.gold.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
      }
      .padding(.horizontal, 9).padding(.vertical, 5)
      .background(active ? AtlasPalette.gold.opacity(0.14) : AtlasPalette.paperInset, in: Capsule(style: .circular))
      .overlay {
        Capsule(style: .circular).strokeBorder(
          active ? AtlasPalette.gold.opacity(0.58) : AtlasPalette.line.opacity(0.48),
          lineWidth: active ? 1.0 : 0.7
        )
      }
      .contentShape(Capsule(style: .circular))
    }
    .buttonStyle(.plain)
    .help(AtlasL10n.Lens.lock)
    .accessibilityLabel(AtlasL10n.Lens.lock)
    .accessibilityAddTraits(active ? .isSelected : [])
    .accessibilityIdentifier("board.capture.lockRecall")
  }

  private func paste() -> Bool { GlobalInboxImageInput.paste(into: &images, error: &error) }

  private func addFiles(_ urls: [URL]) -> Bool { GlobalInboxImageInput.add(urls, into: &images, error: &error) }

  private func submit() {
    guard canSave else { return }
    do {
      let attachments = images.map(\.attachment)
      if destination == .inbox {
        try inbox.save(title: title, body: bodyText, images: attachments)
      } else {
        try save(GlobalInboxNote.cardTitle(title: title, body: bodyText), bodyText, status, regionID, attachments, shouldLockForRecall)
      }
      close()
    } catch let AtlasStoreError.invalid(message) {
      error = message
    } catch {
      self.error = destination == .inbox ? AtlasL10n.Inbox.saveFailed : AtlasL10n.CardLinks.saveCardFailed
    }
  }
}
