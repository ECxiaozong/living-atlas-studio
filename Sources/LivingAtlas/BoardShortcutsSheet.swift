import SwiftUI

struct BoardShortcutsSheet: View {
  @Environment(\.dismiss) private var dismiss
  private typealias Copy = AtlasL10n.Shortcuts

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 11) {
        AtlasCompassEmblem(size: 32, icon: "command")
        VStack(alignment: .leading, spacing: 2.5) {
          Text(Copy.title)
            .font(.system(size: 19.5, weight: .medium, design: .serif)).foregroundStyle(AtlasPalette.ink)
            .accessibilityAddTraits(.isHeader)
          Text(Copy.subtitle).font(.caption).foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        Button(AtlasL10n.Canvas.关闭) { dismiss() }
          .buttonStyle(AtlasChipButtonStyle()).keyboardShortcut(.cancelAction)
      }
      .padding(18)
      hairline
      ScrollView {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())],
          alignment: .leading, spacing: 12) {
          group(Copy.navigation, icon: "map") {
            row(AtlasL10n.Exploration.journal, keys: "⇧⌘D")
            row(AtlasL10n.Exploration.neighborhood, keys: "⇧⌘H")
            row(AtlasL10n.Lens.recall, keys: "⌥⌘R")
            row(AtlasL10n.Lens.graph, keys: "⇧⌘G")
            row(AtlasL10n.Table.view, keys: "⌥⌘B")
            row(AtlasL10n.Outline.title, keys: "⇧⌘O")
            row(AtlasL10n.Organize.搜索图谱, keys: "⇧⌘F")
            row(Copy.palette, keys: "⌘K", detail: Copy.paletteDetail)
            row(Copy.title, keys: "⌘/")
            row(AtlasL10n.Canvas.放大与缩小画布, keys: "⌘+ / ⌘−")
            row(AtlasL10n.Canvas.适合全图, keys: "⌘0")
          }
          group(Copy.capture, icon: "pencil.and.outline") {
            row(AtlasL10n.CardLinks.capture(), keys: QuickCaptureCardSheet.shortcutLabel)
            row(AtlasL10n.Slash.cloze, keys: "⇧⌘M")
            row(Copy.wikiLink, keys: "[[", detail: Copy.wikiDetail)
            row(AtlasL10n.Media.pinTimestamp, keys: "[04:12]")
            row(AtlasL10n.Lens.composeEssay, detail: Copy.palette)
            row(Copy.back, keys: "⌘[")
            row(Copy.pen, detail: Copy.penDetail)
            row(Copy.trackpad, detail: Copy.trackpadDetail)
          }
          group(Copy.review, icon: "play.rectangle") {
            row(AtlasL10n.Tour.start, keys: "⇧⌘P")
            row(AtlasL10n.Exploration.slides, keys: "G")
            row(AtlasL10n.Tour.startHere, keys: "⌘↵", detail: Copy.regionDetail)
            row(AtlasL10n.ReviewHub.open(), keys: BoardReviewHub.shortcutLabel, detail: Copy.marksDetail)
          }
          group(AtlasL10n.Studio.writing, icon: "books.vertical") {
            row(AtlasL10n.Studio.inline, keys: "⌘J")
            row(AtlasL10n.Studio.split, keys: "⌥⌘S")
            row(AtlasL10n.Studio.insert, keys: "⌥⌘I")
            row(AtlasL10n.Studio.find, keys: "⌘F")
            row(AtlasL10n.Studio.zen, keys: "⇧⌘\\")
          }
          group(Copy.sharing, icon: "square.and.arrow.up") {
            row(AtlasL10n.Exploration.citations, keys: "⇧⌘E")
            row(AtlasL10n.Share.copyObsidianNote, detail: Copy.cardMenu)
            row(AtlasL10n.GitHubSync.command, detail: Copy.syncDetail)
            row(AtlasL10n.Share.vault, detail: Copy.palette)
            row(AtlasL10n.LAN.entry, detail: Copy.phoneDetail)
          }
        }
        .padding(16)
      }
    }
    .frame(width: 704, height: 552)
    .background(AtlasPalette.paper)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
        .allowsHitTesting(false)
    }
  }

  private var hairline: some View {
    Rectangle().fill(AtlasPalette.line.opacity(0.55)).frame(height: 0.8)
  }

  private func group(_ title: String, icon: String, @ViewBuilder rows: () -> some View) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: icon).foregroundStyle(AtlasPalette.gold).accessibilityHidden(true)
        Text(title).foregroundStyle(AtlasPalette.umber)
      }
      .font(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
      hairline
      rows()
    }
    .padding(13)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(AtlasPalette.paperInset, in: shape)
    .overlay(alignment: .top) {
      shape.fill(AtlasPalette.gold.opacity(0.45)).frame(height: 2).padding(.horizontal, 12)
    }
    .overlay { shape.strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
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
          .font(AtlasTypeface.code.font(11)).monospacedDigit().foregroundStyle(AtlasPalette.ink)
          .padding(.horizontal, 7).padding(.vertical, 2)
          .background { shape.fill(AtlasPalette.paper).shadow(color: AtlasPalette.shadowInk.opacity(0.08), radius: 1, y: 1) }
          .overlay { shape.strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
          .fixedSize()
      }
    }
    .accessibilityElement(children: .combine)
  }
}
