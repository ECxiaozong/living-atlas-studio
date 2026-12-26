import AppKit
import AtlasCore
import SwiftUI

struct QuickCaptureCardSheet: View {
  static let shortcut: KeyEquivalent = "c"
  static let modifiers: EventModifiers = [.option, .command]
  static let shortcutLabel = "⌥⌘C"

  private enum Destination { case board, inbox }

  let regions: [CanvasRegion]
  let inbox: GlobalInboxController
  let close: () -> Void
  let save: (String, String, BoardTag?, String?, [GlobalInboxImageAttachment]) throws -> Void

  @ViewState private var destination = Destination.board
  @ViewState private var title = ""
  @ViewState private var bodyText = ""
  @ViewState private var images: [GlobalInboxDraftImage] = []
  @ViewState private var status: BoardTag?
  @ViewState private var regionID: String?
  @ViewState private var error: String?
  @ViewState private var titlePasteMonitor: Any?
  @FocusState private var titleFocused: Bool

  init(regions: [CanvasRegion], defaultRegionID: String?, inbox: GlobalInboxController, close: @escaping () -> Void,
       save: @escaping (String, String, BoardTag?, String?, [GlobalInboxImageAttachment]) throws -> Void) {
    self.regions = regions
    self.inbox = inbox
    self.close = close
    self.save = save
    _regionID = ViewState(initialValue: defaultRegionID)
  }

  private var canSave: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(AtlasL10n.CardLinks.capture()).font(.title3.weight(.semibold))
      HStack(spacing: 5) {
        destinationButton(.board, title: AtlasL10n.Inbox.currentBoard)
        destinationButton(.inbox, title: AtlasL10n.Inbox.globalDestination)
      }
      .accessibilityElement(children: .contain)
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
        }
      }

      if let error { Text(error).font(.subheadline).foregroundStyle(AtlasPalette.terracotta) }
      HStack {
        Spacer()
        Button(AtlasL10n.Board.取消, action: close)
          .buttonStyle(PaperButton())
          .keyboardShortcut(.cancelAction)
        Button(AtlasL10n.Inbox.save, action: submit)
          .buttonStyle(PaperButton(primary: true))
          .keyboardShortcut(.return, modifiers: .command)
          .disabled(!canSave)
      }
    }
    .padding(22)
    .frame(idealWidth: 488, maxWidth: 488)
    .foregroundStyle(AtlasPalette.ink)
    .tint(AtlasPalette.blueInk)
    .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 12))
    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AtlasPalette.line, lineWidth: 0.75).allowsHitTesting(false) }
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

  private func destinationButton(_ value: Destination, title: String) -> some View {
    Button { destination = value; error = nil } label: {
      InboxPill(title: title, selected: destination == value)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(destination == value ? .isSelected : [])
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
      .padding(.horizontal, 8).padding(.vertical, 5)
      .background(selected ? tint.opacity(0.16) : AtlasPalette.paperInset, in: Capsule())
      .overlay { Capsule().strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(tag.displayName)
    .accessibilityAddTraits(selected ? .isSelected : [])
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
        try save(GlobalInboxNote.cardTitle(title: title, body: bodyText), bodyText, status, regionID, attachments)
      }
      close()
    } catch let AtlasStoreError.invalid(message) {
      error = message
    } catch {
      self.error = destination == .inbox ? AtlasL10n.Inbox.saveFailed : AtlasL10n.CardLinks.saveCardFailed
    }
  }
}
