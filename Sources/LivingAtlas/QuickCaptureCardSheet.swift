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
          .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
          .focused($titleFocused)
          .accessibilityIdentifier("board.capture.title")
      }
      VStack(alignment: .leading, spacing: 5) {
        Text(AtlasL10n.Board.正文).font(.subheadline).foregroundStyle(AtlasPalette.umber)
        TextEditor(text: $bodyText)
          .font(.body)
          .scrollContentBackground(.hidden)
          .padding(5)
          .frame(height: 144)
          .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
          .accessibilityLabel(AtlasL10n.Board.正文)
          .accessibilityIdentifier("board.capture.body")
      }
      Picker(AtlasL10n.CardLinks.status, selection: $status) {
        Text(AtlasL10n.CardLinks.noStatus).tag(nil as BoardTag?)
        ForEach(AtlasStore.quickCaptureStatuses, id: \.self) { tag in Text(tag.displayName).tag(Optional(tag)) }
      }
      .pickerStyle(.segmented)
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
