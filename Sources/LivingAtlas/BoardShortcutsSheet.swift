import SwiftUI

struct BoardShortcutsSheet: View {
  @Environment(\.dismiss) private var dismiss
  private typealias Copy = AtlasL10n.Shortcuts

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(Copy.title)
            .font(AtlasTypeface.reading.font(20, weight: .semibold)).foregroundStyle(AtlasPalette.ink)
          Text(Copy.subtitle).font(.caption).foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        Button(AtlasL10n.Canvas.关闭) { dismiss() }
          .buttonStyle(AtlasChipButtonStyle()).keyboardShortcut(.cancelAction)
      }
      .padding(16)
      PaperRule()
      ScrollView {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())],
          alignment: .leading, spacing: 12) {
          group(Copy.navigation, icon: "map") {
            row(AtlasL10n.Outline.title, keys: "⇧⌘O")
            row(Copy.palette, keys: "⌘K")
            row(Copy.back, keys: "⌘[")
            row(AtlasL10n.Canvas.放大与缩小画布, keys: "⌘+ / ⌘−")
            row(AtlasL10n.Canvas.适合全图, keys: "⌘0")
            row(Copy.trackpad, detail: Copy.trackpadDetail)
          }
          group(Copy.capture, icon: "pencil.and.outline") {
            row(Copy.wikiLink, keys: "[[", detail: Copy.wikiDetail)
            row(Copy.pen, detail: Copy.penDetail)
            row(AtlasL10n.Share.copyObsidianNote, detail: Copy.cardMenu)
          }
          group(Copy.review, icon: "play.rectangle") {
            row(AtlasL10n.Tour.start, keys: "⇧⌘P")
            row(AtlasL10n.Tour.startHere, keys: "▶", detail: Copy.regionDetail)
            row(AtlasL10n.ReviewHub.open(), keys: BoardReviewHub.shortcutLabel, detail: Copy.marksDetail)
          }
          group(Copy.sharing, icon: "square.and.arrow.up") {
            row(AtlasL10n.GitHubSync.command, detail: Copy.syncDetail)
            row(AtlasL10n.Share.vault, detail: Copy.palette)
            row(AtlasL10n.LAN.entry, detail: Copy.phoneDetail)
          }
        }
        .padding(16)
      }
    }
    .frame(width: 704, height: 516)
    .background(AtlasPalette.paper)
  }

  private func group(_ title: String, icon: String, @ViewBuilder rows: () -> some View) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: icon).foregroundStyle(AtlasPalette.gold).accessibilityHidden(true)
        Text(title).foregroundStyle(AtlasPalette.umber)
      }
      .font(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
      PaperRule()
      rows()
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(AtlasPalette.paperInset, in: shape)
    .overlay { shape.strokeBorder(AtlasPalette.line, lineWidth: 0.7) }
  }

  private func row(_ title: String, keys: String? = nil, detail: String? = nil) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(AtlasTypeface.reading.font(14)).foregroundStyle(AtlasPalette.ink)
        if let detail { Text(detail).font(.caption).foregroundStyle(AtlasPalette.umber) }
      }
      if let keys {
        Spacer(minLength: 0)
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Text(verbatim: keys)
          .font(AtlasTypeface.code.font(11)).foregroundStyle(AtlasPalette.ink)
          .padding(.horizontal, 7).padding(.vertical, 2)
          .background { shape.fill(AtlasPalette.paper).shadow(color: AtlasPalette.ink.opacity(0.08), radius: 1, y: 1) }
          .overlay { shape.strokeBorder(AtlasPalette.line, lineWidth: 0.7) }
          .fixedSize()
      }
    }
    .accessibilityElement(children: .combine)
  }
}
