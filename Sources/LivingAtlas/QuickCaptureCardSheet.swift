import AtlasCore
import SwiftUI

struct QuickCaptureCardSheet: View {
  static let shortcut: KeyEquivalent = "c"
  static let modifiers: EventModifiers = [.option, .command]
  static let shortcutLabel = "⌥⌘C"

  let regions: [CanvasRegion]
  let close: () -> Void
  let save: (String, String, BoardTag?, String?) throws -> Void

  @ViewState private var title = ""
  @ViewState private var bodyText = ""
  @ViewState private var status: BoardTag?
  @ViewState private var regionID: String?
  @ViewState private var error: String?
  @FocusState private var titleFocused: Bool

  init(regions: [CanvasRegion], defaultRegionID: String?, close: @escaping () -> Void,
       save: @escaping (String, String, BoardTag?, String?) throws -> Void) {
    self.regions = regions
    self.close = close
    self.save = save
    _regionID = ViewState(initialValue: defaultRegionID)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(AtlasL10n.CardLinks.capture()).font(.title3.weight(.semibold))
      VStack(alignment: .leading, spacing: 5) {
        Text(AtlasL10n.Board.标题).font(.subheadline).foregroundStyle(AtlasPalette.umber)
        TextField(AtlasL10n.Board.标题, text: $title, prompt: Text(""))
          .textFieldStyle(.plain)
          .padding(8)
          .modifier(AtlasInputWell(focused: titleFocused, border: (AtlasPalette.line.opacity(0.55), 0.8)))
          .focused($titleFocused)
          .accessibilityIdentifier("board.capture.title")
      }
      VStack(alignment: .leading, spacing: 5) {
        Text(AtlasL10n.Board.正文).font(.subheadline).foregroundStyle(AtlasPalette.umber)
        BoardTextEditor(text: $bodyText, placeholder: AtlasL10n.Board.正文, focus: false)
          .padding(5)
          .frame(height: 144)
          .modifier(AtlasInputWell(border: (AtlasPalette.line.opacity(0.55), 0.8)))
          .accessibilityLabel(AtlasL10n.Board.正文)
          .accessibilityIdentifier("board.capture.body")
      }
      HStack(spacing: 6) {
        Text(AtlasL10n.CardLinks.status).font(.subheadline).foregroundStyle(AtlasPalette.umber)
        ForEach(AtlasStore.quickCaptureStatuses, id: \.self) { tag in statusPill(tag) }
      }
      Picker(AtlasL10n.CardLinks.destination, selection: $regionID) {
        Text(AtlasL10n.CardLinks.viewport).tag(nil as String?)
        ForEach(regions) { region in Text(region.title).tag(Optional(region.id)) }
      }
      if let error {
        Text(error).font(.subheadline).foregroundStyle(AtlasPalette.terracotta)
      }
      HStack {
        Spacer()
        Button(AtlasL10n.Board.取消, action: close)
          .buttonStyle(PaperButton())
          .keyboardShortcut(.cancelAction)
        Button(AtlasL10n.CardLinks.save, action: submit)
          .buttonStyle(PaperButton(primary: true))
          .keyboardShortcut(.return, modifiers: .command)
          .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(24)
    .frame(idealWidth: 488, maxWidth: 488)
    .foregroundStyle(AtlasPalette.ink)
    .tint(AtlasPalette.blueInk)
    .paperSheet(cornerRadius: 14, elevated: true)
    .onExitCommand(perform: close)
    .defaultFocus($titleFocused, true)
    .onAppear { titleFocused = true }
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

  private func submit() {
    do {
      try save(title, bodyText, status, regionID)
      close()
    } catch let AtlasStoreError.invalid(message) {
      error = message
    } catch {
      self.error = AtlasL10n.CardLinks.saveCardFailed
    }
  }
}
