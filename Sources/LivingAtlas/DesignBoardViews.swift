import AppKit
import AtlasCore
import ImageIO
import PDFKit
import SwiftUI
import WebKit

extension BoardTag.Color {
  var ink: Color {
    switch self {
    case .terracotta: AtlasPalette.terracotta
    case .sage: AtlasPalette.sage
    case .ochre: AtlasPalette.ochre
    case .slate: AtlasPalette.blueInk
    case .plum: AtlasPalette.plum
    }
  }
  var label: String {
    switch self {
    case .terracotta: AtlasL10n.Board.朱砂红
    case .sage: AtlasL10n.Board.青松绿
    case .ochre: AtlasL10n.Board.琥珀金
    case .slate: AtlasL10n.Board.普鲁士蓝
    case .plum: AtlasL10n.Board.灰梅紫
    }
  }
}

private extension BoardTag {
  var stampInk: SwiftUI.Color {
    switch name {
    case "风险", "P0": AtlasPalette.adaptive(0x9A382B, WarmObsidian.terracotta)
    case "联动": AtlasPalette.adaptive(0x286B70, WarmObsidian.sage)
    default: color.ink
    }
  }
}

struct BoardStamp: View {
  let name: String
  let ink: Color
  var body: some View {
    Text(name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).fixedSize()
      .foregroundStyle(ink).padding(.horizontal, 5).padding(.vertical, 2)
      .background(ink.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
      .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(ink.opacity(0.21), lineWidth: 0.6) }
  }
}

enum BoardPaperLevel {
  case root, branch, leaf, sticky

  init(meta: BoardPlacement?, hasChildren: Bool) {
    if meta?.presentation == .stickyNote { self = .sticky }
    else if meta?.presentation == .compactNode && (meta?.role == .module || meta?.parent == nil) { self = .root }
    else if meta?.presentation == .compactNode && hasChildren { self = .branch }
    else { self = .leaf }
  }

  func titleInk(for mineral: AtlasPalette.RegionStyle) -> Color {
    self == .root ? mineral.badgeInk : AtlasPalette.ink
  }
}

/// The same paper, binding and title contrast at reading scale and in the overview.
struct BoardNodePaper: View {
  let level: BoardPaperLevel
  let mineral: AtlasPalette.RegionStyle
  let selected: Bool
  var scale: CGFloat = 1

  var borderColor: Color {
    selected ? AtlasPalette.linkGold :
      (level == .sticky ? AtlasPalette.stickyLine : mineral.stroke.opacity(level == .root ? 0.62 : 0.30))
  }

  var borderWidth: CGFloat {
    selected ? 1.35 : max(0.5, (level == .root ? 1.1 : 0.75) * scale)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: max(2, 8 * scale), style: .continuous)
    ZStack(alignment: .leading) {
      switch level {
      case .root:
        shape.fill(LinearGradient(colors: [mineral.badgeBg, mineral.root],
          startPoint: .topLeading, endPoint: .bottomTrailing))
        Capsule(style: .circular).fill(mineral.stroke.opacity(0.82)).frame(width: max(1.8, 3.5 * scale))
          .padding(.vertical, 5 * scale).padding(.leading, 3 * scale)
      case .sticky:
        shape.fill(AtlasPalette.stickyPaper)
          .overlay(alignment: .top) {
            Capsule(style: .circular).fill(AtlasPalette.stickyLine.opacity(0.74))
              .frame(width: 46 * scale, height: max(1, 3 * scale)).padding(.top, 2 * scale)
          }
      case .branch:
        shape.fill(AtlasPalette.adaptive(0xFFFDF9, WarmObsidian.paper))
          .overlay { shape.fill(mineral.stroke.opacity(0.065)) }
        Capsule(style: .circular).fill(mineral.stroke.opacity(0.76)).frame(width: max(1.5, 3 * scale))
          .padding(.vertical, 6 * scale).padding(.leading, 3 * scale)
      case .leaf:
        shape.fill(AtlasPalette.paper)
      }
      shape.strokeBorder(borderColor, lineWidth: borderWidth)
    }
  }
}

struct BoardHoverCopyButton: View {
  let text: String
  let actionLabel: String
  var revealed = false
  var showsLabel = false
  var onCopy: ((String) -> Void)? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var hovering = false
  @ViewState private var copied = false
  @ViewState private var resetTask: Task<Void, Never>?

  private var symbol: some View {
    Image(systemName: copied ? "checkmark" : "doc.on.doc")
      .font(.system(size: 11, weight: .medium))
      .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
  }

  var body: some View {
    let label = copied ? AtlasL10n.Board.已复制 : actionLabel
    let visible = showsLabel || revealed || hovering || copied
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    Group {
      if showsLabel {
        Button(action: copy) {
          HStack(spacing: 4) {
            symbol.frame(width: 14)
            ZStack {
              Text(AtlasL10n.Board.复制).hidden().accessibilityHidden(true)
              Text(AtlasL10n.Board.已复制).hidden().accessibilityHidden(true)
              Text(copied ? AtlasL10n.Board.已复制 : AtlasL10n.Board.复制)
                .contentTransition(.opacity)
            }
          }.frame(minWidth: 58)
        }
        .buttonStyle(AtlasChipButtonStyle())
        .overlay { shape.strokeBorder(border, lineWidth: 0.75).allowsHitTesting(false) }
      } else {
        Button(action: copy) {
          symbol.frame(width: 24, height: 24)
            .fixedSize()
            .foregroundStyle(copied ? AtlasPalette.sage : (hovering ? AtlasPalette.blueInk : AtlasPalette.umber))
            .background(AtlasPalette.paper.opacity(0.94), in: shape)
            .overlay { shape.strokeBorder(border, lineWidth: 0.75) }
            .shadow(color: AtlasPalette.shadowInk.opacity(0.12), radius: 2, y: 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
      }
    }
    .opacity(visible ? 1 : 0)
    .allowsHitTesting(visible)
    .accessibilityHidden(!visible)
    .accessibilityLabel(label)
    .help(label)
    .animation(AtlasMotion.micro(reduceMotion), value: visible)
    .animation(AtlasMotion.micro(reduceMotion), value: hovering)
    .animation(AtlasMotion.micro(reduceMotion), value: copied)
    .onDisappear { resetTask?.cancel(); resetTask = nil; copied = false }
  }

  private var border: Color { copied ? AtlasPalette.sage.opacity(0.55) : AtlasPalette.line.opacity(0.85) }

  private func copy() {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    guard pasteboard.setString(text, forType: .string) else { return }
    onCopy?(text)
    resetTask?.cancel()
    copied = true
    resetTask = Task { @MainActor in
      do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
      copied = false
      resetTask = nil
    }
  }
}

private struct BoardCardBodyContent: View {
  let markdown: String
  let segments: [BoardCopyContent.Segment]
  let size: CGFloat
  var tone: BoardInlineAttributedCache.Tone = .body
  var colorKey = ""
  var baseColor = AtlasPalette.umber
  var boldColor = AtlasPalette.ink
  let spacing: CGFloat
  var lineLimit: Int? = nil
  let revealed: Bool
  let copyEnabled: Bool
  var onCopy: ((String) -> Void)? = nil

  static func hasCode(_ segments: [BoardCopyContent.Segment]) -> Bool {
    segments.contains {
      if case .codeBlock = $0 { return true }
      return false
    }
  }

  var body: some View {
    if Self.hasCode(segments) {
      VStack(alignment: .leading, spacing: 5) {
        ForEach(segments.indices, id: \.self) { index in
          switch segments[index] {
          case .prose(let prose):
            inline(prose.trimmingCharacters(in: .newlines))
          case .codeBlock(let language, let code):
            BoardCodeWell(language: language, code: code, revealed: revealed, copyEnabled: copyEnabled, onCopy: onCopy)
          }
        }
      }
    } else {
      inline(markdown)
    }
  }

  private func inline(_ text: String) -> some View {
    BoardInlineText(markdown: text, size: size, tone: tone, colorKey: colorKey, baseColor: baseColor, boldColor: boldColor)
      .lineSpacing(spacing).lineLimit(lineLimit)
  }
}

private struct BoardCodeWell: View {
  let language: String?
  let code: String
  let revealed: Bool
  let copyEnabled: Bool
  var onCopy: ((String) -> Void)?
  @ViewState private var hovering = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    VStack(alignment: .leading, spacing: 3) {
      if let language {
        Text(verbatim: language.uppercased())
          .font(AtlasTypeface.code.font(9, weight: .medium)).tracking(0.5)
          .foregroundStyle(AtlasPalette.umber)
          .lineLimit(1).padding(.trailing, 26).frame(minHeight: 20, alignment: .leading)
      }
      Text(verbatim: code).font(AtlasTypeface.code.font(11.5)).foregroundStyle(AtlasPalette.ink)
        .padding(.trailing, language == nil ? 26 : 0)
    }
    .padding(.horizontal, 9).padding(.vertical, 5)
    .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
    .background(AtlasPalette.paperInset.opacity(0.85), in: shape)
    .overlay(alignment: .leading) { Rectangle().fill(AtlasPalette.gold.opacity(0.55)).frame(width: 2) }
    .clipShape(shape)
    .overlay { shape.strokeBorder(AtlasPalette.line.opacity(0.75), lineWidth: 0.75).allowsHitTesting(false) }
    .contentShape(shape)
    .onHover { hovering = $0 }
    .overlay(alignment: .topTrailing) {
      if copyEnabled {
        BoardHoverCopyButton(text: code, actionLabel: AtlasL10n.Board.复制代码块,
          revealed: revealed || hovering, onCopy: onCopy).padding(4)
      }
    }
  }
}

struct BoardPaperCard: View {
  let card: BoardCard
  let meta: BoardPlacement
  let mineral: AtlasPalette.RegionStyle
  let level: BoardPaperLevel
  let lifted: Bool
  let selected: Bool
  let image: NSImage?
  var isAnimated = false
  let diagram: NSImage?
  let outlineAction: (() -> Void)?
  let openSource: (() -> Void)?
  let foldedCount: Int
  let toggleFold: (() -> Void)?
  var widgetPlugin: LocalPlugin? = nil
  var manageDisabledWidget: (() -> Void)? = nil
  var openWidget: ((BoardWidgetDescriptor, LocalPlugin) -> Void)? = nil
  var playWidget: ((BoardWidgetDescriptor, LocalPlugin) -> Void)? = nil
  var openImage: ((NSImage) -> Void)? = nil
  var previewBookmark: ((URL) -> Void)? = nil
  var changeStatus: ((BoardTag, BoardTag?) -> Void)? = nil
  var copyEnabled = true
  var links: CardLinkPill? = nil
  var citation: PDFCitationPill? = nil
  var resynthesis: BoardResynthesisMenu? = nil
  var onCopyCard: ((String) -> Void)? = nil
  @AppStorage(AtlasTypeface.readingStyleKey) private var readingFontStyleRaw = AtlasReadingFontStyle.wenkai.rawValue

  private var readingFontStyle: AtlasReadingFontStyle {
    AtlasReadingFontStyle(rawValue: readingFontStyleRaw) ?? .wenkai
  }
  private var widget: (descriptor: BoardWidgetDescriptor?, displayMarkdown: String) { BoardWidgetDescriptor.extract(from: card.body) }
  private var displayMarkdown: String { widget.displayMarkdown }
  private var readingText: BoardReadingText { BoardReadingText(title: card.title, body: displayMarkdown) }
  private var inlineTags: [BoardTag] { meta.tags.count <= 2 ? meta.tags : [] }
  private var narrative: Bool { BoardNode.isNarrative(anchor: meta.anchor, body: displayMarkdown, role: meta.role) }
  @ViewBuilder private var additionalTags: some View {
    if meta.tags.count > 2 {
      AtlasFlowLayout {
        ForEach(meta.tags, id: \.name) { stamp($0) }
      }
    }
  }
  @ViewBuilder private func stamp(_ tag: BoardTag) -> some View {
    let badge = BoardStamp(name: tag.displayName, ink: tag.stampInk)
    if tag.isStatus, let changeStatus {
      Menu {
        ForEach(BoardTag.statuses, id: \.name) { option in
          Button { changeStatus(tag, option) } label: {
            if option.name == tag.name { Label(option.displayName, systemImage: "checkmark") }
            else { Text(option.displayName) }
          }
        }
        Divider()
        Button(AtlasL10n.Board.removeStatusTag) { changeStatus(tag, nil) }
      } label: { badge }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(AtlasL10n.Board.changeStatusTag)
        .accessibilityIdentifier("board.status." + tag.name)
    } else {
      badge
    }
  }

  private var titleInk: Color { level.titleInk(for: mineral) }
  private var ink: Color { mineral.stroke }
  private var copyText: String { BoardCopyContent.cardCopyText(title: card.title, body: displayMarkdown, ocr: card.ocr) }

  @ViewBuilder private func copyButton(_ text: String) -> some View {
    if copyEnabled && !text.isEmpty {
      BoardHoverCopyButton(text: text, actionLabel: BoardCopyContent.isSingleCodePayload(body: displayMarkdown)
        ? AtlasL10n.Board.复制代码块 : AtlasL10n.Board.复制正文, revealed: lifted || selected, onCopy: onCopyCard)
    }
  }

  private func cardBody(_ markdown: String, size: CGFloat, tone: BoardInlineAttributedCache.Tone = .body,
    colorKey: String = "", baseColor: Color = AtlasPalette.umber, boldColor: Color = AtlasPalette.ink,
    spacing: CGFloat, lineLimit: Int? = nil) -> some View {
    let segments = BoardCopyContent.segments(in: markdown)
    let hasCode = BoardCardBodyContent.hasCode(segments)
    let singleFence = hasCode && segments.count == 1
    let payload = copyEnabled && !singleFence ? copyText : ""
    return BoardCardBodyContent(markdown: markdown, segments: segments, size: size, tone: tone, colorKey: colorKey,
      baseColor: baseColor, boldColor: boldColor, spacing: spacing, lineLimit: lineLimit,
      revealed: lifted || selected, copyEnabled: copyEnabled, onCopy: onCopyCard)
      .padding(.trailing, hasCode && !payload.isEmpty ? 30 : 0)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .overlay(alignment: .topTrailing) { copyButton(payload).padding(2) }
  }

  @ViewBuilder private var material: some View {
    switch meta.presentation {
    case .compactNode: outline
    case .stickyNote:
      if let url = meta.bookmarkURL { bookmark(url) } else { note }
    case .imageCard, .blackboardImage: illustration
    case .blackboardText: note
    case .standard: figure
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      material.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
      if widget.descriptor != nil, meta.presentation != .imageCard, let image {
        zoomableImage(image)
          .frame(maxWidth: .infinity).frame(height: 104)
          .padding(.horizontal, 10).padding(.bottom, 8)
          .accessibilityLabel(AtlasL10n.Plugins.widgetThumbnail)
      }
      if let descriptor = widget.descriptor, let openWidget {
        widgetBar(descriptor, open: openWidget)
      }
    }
    .foregroundStyle(titleInk)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .background {
      BoardNodePaper(level: level, mineral: mineral, selected: selected)
        .atlasPaperShadow(lifted: lifted || selected || level == .root)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .contain)
    .accessibilityLabel(card.title)
  }

  @ViewBuilder private func zoomableImage(_ image: NSImage) -> some View {
    let artwork = Image(nsImage: image).resizable().scaledToFit()
    if let openImage {
      artwork.onTapGesture(count: 2) { openImage(image) }
        .accessibilityAction(named: Text(AtlasL10n.Lightbox.open)) { openImage(image) }
    } else {
      artwork
    }
  }

  private func widgetBar(_ descriptor: BoardWidgetDescriptor, open: @escaping (BoardWidgetDescriptor, LocalPlugin) -> Void) -> some View {
    Group {
      if let manageDisabledWidget {
        Button(action: manageDisabledWidget) {
          HStack(spacing: 4) {
            Label(AtlasL10n.Plugins.disabled, systemImage: "pause.circle")
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
              .accessibilityHidden(true)
          }.frame(minHeight: 29).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(AtlasPalette.umber)
        .help(AtlasL10n.Plugins.manage)
        .accessibilityHint(AtlasL10n.Plugins.manage)
      } else if let widgetPlugin {
        if let playWidget, let inline = widgetPlugin.widget?.inline, inline.supported {
          HStack(spacing: 6) {
            Button { playWidget(descriptor, widgetPlugin) } label: {
              Label(inline.actionLabel ?? AtlasL10n.Plugins.widgetPlay, systemImage: "play.fill")
            }
            .buttonStyle(PaperButton(primary: true, compact: true))
            Button(descriptor.action ?? widgetPlugin.widget?.actionLabel ?? AtlasL10n.Plugins.widgetEdit) {
              open(descriptor, widgetPlugin)
            }
            .buttonStyle(PaperButton(compact: true))
            Spacer(minLength: 0)
          }
          .padding(.vertical, 4)
        } else {
          Button { open(descriptor, widgetPlugin) } label: {
            Label(descriptor.action ?? widgetPlugin.widget?.actionLabel ?? AtlasL10n.Plugins.widgetOpen,
              systemImage: widgetPlugin.icon)
              .frame(maxWidth: .infinity, minHeight: 29, alignment: .leading).contentShape(Rectangle())
          }
          .buttonStyle(.plain).foregroundStyle(AtlasPalette.blueInk)
          .help(widgetPlugin.name)
        }
      } else {
        Label(AtlasL10n.Plugins.widgetMissing(descriptor.pluginID), systemImage: "puzzlepiece.extension")
          .frame(maxWidth: .infinity, minHeight: 29, alignment: .leading)
          .foregroundStyle(AtlasPalette.umber)
      }
    }
    .font(.system(size: 11, weight: .medium))
    .lineLimit(1).padding(.horizontal, 10)
    .background(AtlasPalette.paper)
    .overlay(alignment: .top) { Rectangle().fill(AtlasPalette.gold.opacity(0.36)).frame(height: 1) }
  }

  private func bookmark(_ url: URL) -> some View {
    let payload = copyEnabled ? copyText : ""
    let titleCopy = displayMarkdown.isEmpty && !payload.isEmpty
    return VStack(alignment: .leading, spacing: 7) {
      Group {
        if card.title == url.host {
          Label(card.title, systemImage: "globe").font(AtlasTypeface.reading.font(16, weight: .semibold))
        } else {
          Label(url.host ?? "", systemImage: "globe").font(.caption.weight(.medium)).foregroundStyle(ink)
          BoardInlineText(
            markdown: card.title,
            size: 15.5,
            weight: .semibold,
            tone: .title,
            baseColor: titleInk,
            boldColor: titleInk
          ).lineLimit(2)
        }
      }
      .padding(.trailing, titleCopy ? 26 : 0)
      if !displayMarkdown.isEmpty {
        BoardInlineText(
          markdown: displayMarkdown,
          size: 12.5,
          tone: .body,
          baseColor: AtlasPalette.umber,
          boldColor: AtlasPalette.ink
        ).lineSpacing(2).lineLimit(2)
          .frame(maxWidth: .infinity, alignment: .leading)
          .overlay(alignment: .topTrailing) { copyButton(payload).padding(2) }
      }
      if !inlineTags.isEmpty || links != nil {
        HStack(spacing: 4) { links; ForEach(inlineTags, id: \.name) { stamp($0) } }
      }
      additionalTags
      HStack(spacing: 7) {
        Link(url.absoluteString, destination: url).font(.caption).lineLimit(1).truncationMode(.middle)
        if let previewBookmark {
          Spacer(minLength: 0)
          Button(AtlasL10n.Media.previewBookmark) { previewBookmark(url) }
            .buttonStyle(PaperButton(compact: true)).fixedSize()
        }
      }
    }.padding(13)
      .overlay(alignment: .topTrailing) { if titleCopy { copyButton(payload).padding(6) } }
  }

  private var outline: some View {
    let text = readingText
    let body = summary(for: text)
    let titleOnlyPayload = copyEnabled && body.isEmpty ? copyText : ""
    let titleSize: CGFloat = level == .root ? 16.5 : 14.5
    let titleWeight: Font.Weight = level == .leaf ? .semibold : .bold
    let rootKey = level == .root ? String(describing: mineral.stroke) : ""
    return HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 5) {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          BoardInlineText(
            markdown: text.title,
            size: titleSize,
            weight: titleWeight,
            tone: .title,
            colorKey: rootKey,
            baseColor: titleInk,
            boldColor: titleInk
          )
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          links
          ForEach(inlineTags, id: \.name) { tag in
            stamp(tag)
              .background(level == .root ? AtlasPalette.paper.opacity(0.75) : .clear, in: RoundedRectangle(cornerRadius: 4))
          }
          if let toggleFold, foldedCount > 0 {
            Button(action: toggleFold) { BoardStamp(name: "+\(foldedCount)", ink: ink) }
              .buttonStyle(.plain).accessibilityLabel(AtlasL10n.Board.展开条("\(foldedCount)"))
          }
        }.padding(.trailing, titleOnlyPayload.isEmpty ? 0 : 24)
        additionalTags
        HStack(spacing: 5) {
          if !body.isEmpty {
            cardBody(
              body,
              size: narrative ? 13.5 : 12.5,
              tone: level == .root ? .rootBody : .body,
              colorKey: rootKey,
              baseColor: level == .root ? titleInk.opacity(0.80) : AtlasPalette.umber,
              boldColor: level == .root ? titleInk : AtlasPalette.ink,
              spacing: 2.5
            )
              .fixedSize(horizontal: false, vertical: true)
          } else {
            Spacer(minLength: 0)
          }
          if selected {
            if let openSource {
              Button(action: openSource) { Image(systemName: "arrow.up.left.square") }
                .accessibilityLabel(AtlasL10n.Board.查看原文).help(AtlasL10n.Board.查看原文)
            }
            if let outlineAction {
              Button(action: outlineAction) { Image(systemName: "doc.text") }
                .accessibilityLabel(AtlasL10n.Board.展开正文).help(AtlasL10n.Board.展开正文)
            }
            if let toggleFold, foldedCount == 0 {
              Button(action: toggleFold) { Image(systemName: "point.3.connected.trianglepath.dotted") }
                .accessibilityLabel(AtlasL10n.Board.折叠子树).help(AtlasL10n.Board.折叠子树)
            }
          }
        }.font(.system(size: 10)).buttonStyle(.plain).foregroundStyle(ink)
          .padding(.trailing, !inlineTags.isEmpty && !titleOnlyPayload.isEmpty ? 24 : 0)
      }.padding(.horizontal, (level == .branch || level == .root) ? 15 : 12).padding(.vertical, 7)
        .frame(maxHeight: .infinity, alignment: .center)
    }
    .overlay(alignment: inlineTags.isEmpty ? .topTrailing : .bottomTrailing) { copyButton(titleOnlyPayload).padding(6) }
  }

  private var note: some View {
    let text = readingText
    let body = summary(for: text)
    return VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline) {
          BoardInlineText(
            markdown: text.title,
            size: 14.5,
            weight: .semibold,
            tone: .title,
            baseColor: titleInk,
            boldColor: titleInk
          ).fixedSize(horizontal: false, vertical: true)
          Spacer()
          citation
          links
          ForEach(inlineTags, id: \.name) { stamp($0) }
        }
        additionalTags
        if !body.isEmpty {
          cardBody(body, size: 13, spacing: 2.5).fixedSize(horizontal: false, vertical: true)
        } else if displayMarkdown.isEmpty {
          if let outlineAction {
            Button(AtlasL10n.Board.写便签, action: outlineAction).buttonStyle(AtlasChipButtonStyle())
          }
        }
      }.padding(.horizontal, 12).padding(.top, 13)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .overlay(alignment: .bottomLeading) { if body.isEmpty { copyButton(copyText).padding(6) } }
  }

  private func summary(for text: BoardReadingText) -> String {
    let markdown = displayMarkdown
    if markdown == card.title, BoardCardBodyContent.hasCode(BoardCopyContent.segments(in: markdown)) { return markdown }
    return text.summary
  }

  private var illustration: some View {
    VStack(spacing: 0) {
      Group {
        if let image { zoomableImage(image).accessibilityLabel(card.title) }
        else { Image(systemName: "photo").font(.system(size: 25)).foregroundStyle(AtlasPalette.umber.opacity(0.6)) }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(5)
      .overlay(alignment: .topTrailing) {
        if isAnimated {
          Text("GIF")
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2.5)
            .background(.black.opacity(0.66), in: Capsule(style: .circular))
            .padding(8)
            .allowsHitTesting(false)
        }
      }
      .overlay(alignment: isAnimated ? .topLeading : .topTrailing) { copyButton(copyText).padding(6) }
      HStack(spacing: 5) {
        if !displayMarkdown.isEmpty {
          BoardInlineText(
            markdown: displayMarkdown,
            size: 12,
            tone: .body,
            baseColor: AtlasPalette.umber,
            boldColor: AtlasPalette.ink
          ).lineLimit(1)
        }
        Spacer(minLength: 0)
        links
        ForEach(inlineTags, id: \.name) { stamp($0) }
        if card.ocr != nil { Image(systemName: "text.viewfinder").accessibilityLabel(AtlasL10n.Board.识别文字) }
      }.font(.system(size: 11)).foregroundStyle(AtlasPalette.umber).padding(.horizontal, 8)
        .frame(height: 22)
      additionalTags
    }
  }

  private var figure: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        BoardInlineText(
          markdown: card.title,
          size: 15.5,
          weight: .semibold,
          tone: .title,
          baseColor: titleInk,
          boldColor: titleInk
        ).lineLimit(1)
        Spacer()
        resynthesis
        links
        ForEach(inlineTags, id: \.name) { stamp($0) }
      }
      additionalTags
      PaperRule()
      if meta.role != .table && meta.role != .diagram && diagram == nil && !displayMarkdown.isEmpty {
        cardBody(displayMarkdown, size: 13, spacing: 2, lineLimit: 8)
      } else {
        Group {
          if meta.role == .table {
            BoardTablePreview(markdown: displayMarkdown).equatable()
          } else if let diagram {
            zoomableImage(diagram).frame(maxWidth: .infinity, maxHeight: .infinity)
          } else if meta.role == .diagram {
            Text(displayMarkdown).font(.system(size: 11, design: .monospaced)).lineLimit(8)
          } else {
            BoardInlineText(markdown: displayMarkdown, size: 13).lineSpacing(2).lineLimit(8)
          }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) { copyButton(copyText).padding(2) }
      }
    }.padding(12)
  }
}

private struct BoardTablePreview: View, Equatable {
  let markdown: String

  var body: some View {
    let table = BoardTable(markdown)
    GeometryReader { geometry in
      let heights = table.heights(at: geometry.size.width + 24)
      let columns = table.columns
      let widths = table.columnWidths(for: geometry.size.width)
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
          HStack(alignment: .top, spacing: 0) {
            ForEach(0..<columns, id: \.self) { col in
              let raw = col < row.count ? row[col] : ""
              let colWidth = col < widths.count ? widths[col] : geometry.size.width / CGFloat(columns)
              Group {
                if index > 0, let pill = BoardTag.statusPill(forCell: raw) {
                  BoardStamp(name: pill.displayName, ink: pill.stampInk)
                } else {
                  BoardInlineText(
                    markdown: raw,
                    size: 12,
                    weight: index == 0 ? .semibold : (col == 0 ? .medium : .regular),
                    tone: index == 0 ? .tableHeader : .tableCell,
                    baseColor: index == 0 || col == 0 ? AtlasPalette.ink : AtlasPalette.umber,
                    boldColor: AtlasPalette.ink
                  )
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
                }
              }
                .padding(.horizontal, 8)
                .padding(.vertical, index == 0 ? 6 : 7)
                .frame(width: colWidth, height: heights[index], alignment: index == 0 ? .leading : .topLeading)
                .overlay(alignment: .trailing) {
                  if col + 1 < columns {
                    Rectangle().fill(AtlasPalette.line.opacity(0.24)).frame(width: 0.75)
                  }
                }
            }
          }
          .background(index == 0 ? AtlasPalette.paperHeader :
            (index.isMultiple(of: 2) ? AtlasPalette.paperInset.opacity(0.45) : .clear))
          .overlay(alignment: .bottom) { Divider() }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }.clipShape(RoundedRectangle(cornerRadius: 4))
  }
}

struct BoardCardDetail: View {
  var store: AtlasStore? = nil
  let entry: MapEntry
  let card: BoardCard
  let image: NSImage?
  let startsEditing: Bool
  let close: () -> Void
  var openImage: ((NSImage, @escaping () -> Void) -> Void)? = nil
  let save: (String, String, [BoardTag]) throws -> Void
  @ViewState private var title = ""
  @ViewState private var text = ""
  @ViewState private var tags: [BoardTag] = []
  @ViewState private var editing = false
  @ViewState private var error: String?
  @ViewState private var custom = ""
  @ViewState private var color: BoardTag.Color = .slate
  @FocusState private var titleFocused: Bool
  @Environment(\.boardInlineLinkHandler) private var linkHandler

  private var kind: (String, Color, String) {
    if let media = entry.board?.media { return (media.typeLabel, AtlasPalette.ochre, media.icon) }
    return switch entry.board?.presentation {
    case .compactNode: (AtlasL10n.Board.大纲条目, AtlasPalette.blueInk, "list.bullet.indent")
    case .stickyNote: (AtlasL10n.Board.便签, BoardTag.Color.ochre.ink, "note.text")
    case .imageCard: (AtlasL10n.Board.卡片, AtlasPalette.sage, "photo")
    default: entry.board?.role == .table
      ? (AtlasL10n.Board.表格, BoardTag.Color.plum.ink, "tablecells")
      : (AtlasL10n.Board.图表, BoardTag.Color.plum.ink, "chart.bar")
    }
  }

  var body: some View {
    let displayMarkdown = BoardWidgetDescriptor.extract(from: card.body).displayMarkdown
    VStack(alignment: .leading, spacing: 14) {
      AtlasSheetHeader(title: editing ? AtlasL10n.Board.编辑画板条目 : card.title, icon: kind.2) {
        AtlasStamp(title: kind.0, ink: kind.1)
        if !editing {
          Button(AtlasL10n.Board.编辑) { editing = true; titleFocused = entry.board?.presentation == .compactNode }
            .buttonStyle(AtlasChipButtonStyle(emphasized: true))
          let payload = BoardCopyContent.cardCopyText(title: card.title, body: displayMarkdown, ocr: card.ocr)
          if !payload.isEmpty {
            BoardHoverCopyButton(text: payload, actionLabel: BoardCopyContent.isSingleCodePayload(body: displayMarkdown)
              ? AtlasL10n.Board.复制代码块 : AtlasL10n.Board.复制正文, showsLabel: true)
          }
          Button(AtlasL10n.Board.关闭, action: close).buttonStyle(PaperButton(compact: true))
            .keyboardShortcut(.cancelAction)
        }
      }
      let summary = BoardReadingStats.summary(for: editing ? text : displayMarkdown)
      if !summary.isEmpty {
        Text(verbatim: summary).font(.caption).monospacedDigit().foregroundStyle(AtlasPalette.umber)
      }
      if editing {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            AtlasTextField(AtlasL10n.Board.标题, text: $title, focus: $titleFocused)
              .font(AtlasTypeface.reading.font(17).weight(.medium))
            let placeholder = entry.board?.presentation == .imageCard ? AtlasL10n.Board.图注 : AtlasL10n.Board.正文
            BoardTextEditor(text: $text, placeholder: placeholder, focus: entry.board?.presentation == .stickyNote,
              onInsertImageData: { data, _ in
                do { return try store?.stageWritingImage(data, ownerID: entry.target) }
                catch { self.error = error.localizedDescription; return nil }
              })
              .frame(height: entry.board?.presentation == .imageCard ? 64 : 102)
              .overlay(alignment: .topLeading) {
                if text.isEmpty {
                  Text(placeholder).font(.system(size: 14)).foregroundStyle(AtlasPalette.umber)
                    .padding(.leading, 13).padding(.top, 8)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
              }
              .modifier(AtlasInputWell())
            tagEditor
            framedImage
            ocrDetails
          }.padding(2)
        }
        .frame(maxHeight: 525)
        PaperRule()
        HStack {
          if let error { Text(error).font(.caption).foregroundStyle(AtlasPalette.terracotta) }
          Spacer()
          Button(AtlasL10n.Board.取消, action: close).buttonStyle(AtlasChipButtonStyle()).keyboardShortcut(.cancelAction)
          Button(AtlasL10n.Board.保存) { commit() }.buttonStyle(PaperButton(primary: true, compact: true))
            .keyboardShortcut(.defaultAction)
        }
      } else {
        framedImage
        if entry.board?.presentation == .imageCard {
          if !displayMarkdown.isEmpty {
            BoardInlineText(markdown: displayMarkdown, size: 14, baseColor: AtlasPalette.ink, boldColor: AtlasPalette.ink)
              .lineSpacing(3)
              .textSelection(.enabled)
          }
        } else if let media = entry.board?.media {
          Text(media.kind == .file ? media.fileName : media.source)
            .font(.caption).foregroundStyle(AtlasPalette.umber).textSelection(.enabled)
            .help(media.displayPath)
        } else {
          if let store, displayMarkdown.contains("atlas-asset://"),
            let page = try? WrittenMarkdown.parse(displayMarkdown),
            let links = try? store.writingImageLinks(version: "draft:" + entry.target) {
            WritingPreview(imageStore: store, imageVersion: "draft:" + entry.target,
              imageLinks: links, page: page, marks: [], focus: nil, onSelect: { _ in }).frame(minHeight: 230)
          } else {
            AnswerReader(text: displayMarkdown, onLink: linkHandler).frame(minHeight: 230)
          }
        }
        if !tags.isEmpty {
          AtlasFlowLayout {
            ForEach(tags, id: \.name) { BoardStamp(name: $0.displayName, ink: $0.stampInk) }
          }
        }
        ocrDetails
      }
    }
    .padding(20).frame(width: 560).frame(minHeight: 260, maxHeight: 720).background(AtlasPalette.paper)
    .onAppear {
      title = card.title
      text = card.body
      tags = entry.board?.tags ?? []
      editing = startsEditing
      if startsEditing && entry.board?.presentation == .compactNode { titleFocused = true }
    }
  }

  @ViewBuilder private var framedImage: some View {
    if let image {
      Image(nsImage: image).resizable().scaledToFit()
        .onTapGesture(count: 2) { showImage(image) }
        .accessibilityAction(named: Text(AtlasL10n.Lightbox.open)) { showImage(image) }
        .frame(maxWidth: .infinity, maxHeight: editing ? 164 : 240)
        .padding(10)
        .background(AtlasPalette.paperHeader, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AtlasPalette.line, lineWidth: 0.85) }
        .accessibilityLabel(card.title)
    }
  }

  private func showImage(_ image: NSImage) {
    openImage?(image) {
      guard !editing else { return }
      editing = true
      titleFocused = entry.board?.presentation == .compactNode
    }
  }

  @ViewBuilder private var ocrDetails: some View {
    if let ocr = card.ocr {
      AtlasDisclosureCard(title: AtlasL10n.Board.识别文字, icon: "text.viewfinder") {
        VStack(alignment: .leading, spacing: 8) {
          ScrollView { Text(ocr).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            .frame(maxHeight: 120)
          Button(AtlasL10n.Board.复制识别文字) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ocr, forType: .string)
          }.buttonStyle(PaperButton(compact: true))
        }
      }
    }
  }

  private var tagEditor: some View {
    AtlasSectionCard(title: AtlasL10n.Board.标签) {
      if !tags.isEmpty {
        AtlasFlowLayout {
          ForEach(tags, id: \.name) { tag in
            HStack(spacing: 3) {
              BoardStamp(name: tag.displayName, ink: tag.stampInk)
              Button { tags.removeAll { $0.name == tag.name } } label: { Image(systemName: "xmark") }
                .buttonStyle(AtlasIconButtonStyle(size: 17, destructive: true))
                .accessibilityLabel(AtlasL10n.Board.移除标签(tag.displayName))
            }
          }
        }
        PaperRule()
      }
      AtlasFlowLayout {
        ForEach(BoardTag.presets, id: \.name) { tag in
          let chosen = tags.contains { $0.name == tag.name }
          AtlasPillOption(title: tag.displayName, ink: tag.stampInk, selected: chosen) {
            if chosen { tags.removeAll { $0.name == tag.name } }
            else { tags = BoardTag.applying(tag, to: tags) }
          }.disabled(!chosen && !tag.isLifecycleStatus && tags.count >= 12)
        }
      }
      HStack(spacing: 8) {
        AtlasTextField(AtlasL10n.Board.自定义标签, text: $custom).onSubmit(addCustom)
        HStack(spacing: 2) {
          ForEach(BoardTag.Color.allCases, id: \.self) { swatch in
            Button { color = swatch } label: {
              Circle().fill(swatch.ink).frame(width: 18, height: 18)
                .overlay {
                  if color == swatch {
                    Circle().inset(by: 2).strokeBorder(AtlasPalette.paper, lineWidth: 1)
                    Circle().inset(by: -3).strokeBorder(swatch.ink, lineWidth: 1.1)
                  }
                }
                .frame(width: 27, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(swatch.label)
            .accessibilityAddTraits(swatch == color ? .isSelected : [])
            .help(swatch.label)
          }
        }.accessibilityElement(children: .contain).accessibilityLabel(AtlasL10n.Board.颜色)
        Button(AtlasL10n.Board.添加, action: addCustom)
          .buttonStyle(PaperButton(compact: true)).disabled(!canAddCustom)
      }
    }
  }

  private var customName: String { custom.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var canAddCustom: Bool {
    !customName.isEmpty && customName.count <= 40 && tags.count < 12 && !tags.contains { $0.name == customName }
  }
  private func addCustom() {
    guard canAddCustom else { return }
    tags.append(.init(customName, color))
    custom = ""
  }

  private func commit() {
    do { try save(title, text, tags); close() }
    catch { self.error = error.localizedDescription }
  }
}

struct BoardTextEditor: NSViewRepresentable {
  static let inset = NSSize(width: 8, height: 8)
  static let fragmentPadding: CGFloat = 5
  static let fontSize: CGFloat = 14
  @Environment(\.boardWikiLinkTargets) private var wikiLinkTargets
  @Binding var text: String
  let placeholder: String
  let focus: Bool
  var onInsertImageData: ((Data, String) -> String?)? = nil
  var onPasteImage: (() -> Bool)? = nil
  var onDropImages: (([URL]) -> Bool)? = nil
  var onSave: (() -> Void)? = nil

  private final class CaptureTextView: BoardWikiLinkTextView {
    var pasteImage: (() -> Bool)?
    var dropImages: (([URL]) -> Bool)?
    var submit: (() -> Void)?
    var focusOnAttachment = false

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard focusOnAttachment, window != nil else { return }
      focusOnAttachment = false
      DispatchQueue.main.async { [weak self] in
        if let self { window?.makeFirstResponder(self) }
      }
    }

    override func paste(_ sender: Any?) {
      if !hasMarkedText(), pasteImage?() == true { return }
      super.paste(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      if handleCaptureShortcut(event) { return true }
      return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
      if !handleCaptureShortcut(event) { super.keyDown(with: event) }
    }

    private func handleCaptureShortcut(_ event: NSEvent) -> Bool {
      guard event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command else { return false }
      if pasteImage != nil, event.charactersIgnoringModifiers?.lowercased() == "v" {
        paste(nil)
        return true
      }
      if let submit, ["\r", "\u{3}"].contains(event.charactersIgnoringModifiers ?? "") {
        if !hasMarkedText() { submit() }
        return true
      }
      return false
    }

    private func files(_ sender: NSDraggingInfo) -> [URL] {
      guard dropImages != nil else { return [] }
      return sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"]]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
      files(sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
      files(sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
      !files(sender).isEmpty || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
      let urls = files(sender)
      if !urls.isEmpty { return dropImages?(urls) == true }
      return super.performDragOperation(sender)
    }
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>
    init(_ text: Binding<String>) { self.text = text }
    func textDidChange(_ notification: Notification) {
      if let view = notification.object as? NSTextView, !view.hasMarkedText() { text.wrappedValue = view.string }
    }
  }

  func makeCoordinator() -> Coordinator { .init($text) }
  func makeNSView(context: Context) -> NSScrollView {
    let field = CaptureTextView(frame: .zero)
    field.focusOnAttachment = focus
    if onDropImages != nil { field.registerForDraggedTypes(field.registeredDraggedTypes + [.fileURL]) }
    field.string = text
    field.delegate = context.coordinator
    field.drawsBackground = false
    field.isRichText = false
    field.allowsUndo = true
    field.font = .systemFont(ofSize: Self.fontSize)
    field.textColor = NSColor(AtlasPalette.ink)
    field.insertionPointColor = NSColor(AtlasPalette.blueInk)
    field.textContainerInset = Self.inset
    field.textContainer?.lineFragmentPadding = Self.fragmentPadding
    field.isVerticallyResizable = true
    field.autoresizingMask = [.width]
    field.textContainer?.widthTracksTextView = true
    field.setAccessibilityLabel(placeholder)
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.documentView = field
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.text = $text
    guard let field = scroll.documentView as? CaptureTextView else { return }
    field.onInsertImageData = onInsertImageData
    field.pasteImage = onPasteImage
    field.dropImages = onDropImages
    field.submit = onSave
    field.inlineAIProvider = context.environment.boardInlineAIProvider
    field.inlineAISettings = context.environment.boardInlineAISettings
    field.wikiLinkTargets = wikiLinkTargets
    if !field.hasMarkedText(), field.string != text { field.string = text }
  }
}

struct BoardReviewOptions: View {
  let request: BoardReviewChoices
  let source: String
  let board: String?
  let enhanced: Bool
  let sourceChanged: (String) -> Void
  let boardChanged: (String) -> Void
  let enhance: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if request.sources.count > 1 {
        Menu {
          ForEach(request.sources) { item in
            Button(item.title + (item.ordinal.map { " · v" + String($0) } ?? "")) { sourceChanged(item.id) }
          }
        } label: {
          AtlasMenuPillLabel(title: request.sources.first { $0.id == source }?.title ?? AtlasL10n.Board.来源文档, compact: true)
        }.menuStyle(.button).buttonStyle(AtlasMenuButtonStyle(compact: true)).accessibilityLabel(AtlasL10n.Board.来源文档)
      }
      if request.boards.count > 1 {
        Menu {
          ForEach(request.boards) { item in Button(item.title) { boardChanged(item.id) } }
        } label: {
          AtlasMenuPillLabel(title: request.boards.first { $0.id == board }?.title ?? AtlasL10n.Board.目标画板, compact: true)
        }.menuStyle(.button).buttonStyle(AtlasMenuButtonStyle(compact: true)).accessibilityLabel(AtlasL10n.Board.目标画板)
      }
      Button(action: enhance) {
        Label(enhanced ? AtlasL10n.Board.使用文档结构 : AtlasL10n.Board.用当前模型深度提取,
          systemImage: enhanced ? "doc.text" : "sparkles")
      }.buttonStyle(AtlasChipButtonStyle())
        .help(enhanced ? AtlasL10n.Board.恢复本地提取的结构 : AtlasL10n.Board.将这份文档交给当前模型提取结构)
    }
  }
}

struct BoardReviewPanel: View {
  let plan: BoardSyncPlan
  @Binding var selected: Set<String>
  let focus: (BoardSyncPlan.Change) -> Void
  let cancel: () -> Void
  let apply: () -> Void
  let error: String?
  var options: BoardReviewOptions? = nil
  var separateCanvas: Binding<Bool>? = nil
  var working = false
  var maxChangeListHeight: CGFloat = 460
  @ViewState private var listHeight: CGFloat = 460

  static func ink(_ change: BoardSyncPlan.Change) -> Color {
    switch change.kind {
    case .added: AtlasPalette.sage
    case .updated: AtlasPalette.regionStyles[0].stroke
    case .removed: AtlasPalette.terracotta
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      AtlasSheetHeader(plan.synchronizing ? AtlasL10n.Board.同步设计画板 : AtlasL10n.Board.展开设计画板,
        subtitle: plan.source.title, icon: "rectangle.2.swap")
      if let options { options.disabled(working) }
      if let separateCanvas {
        AtlasSegmentedControl(
          selection: separateCanvas,
          options: [
            .init(value: false, title: AtlasL10n.Boards.current),
            .init(value: true, title: AtlasL10n.Boards.separate)
          ],
          compact: true
        )
      }
      if working {
        HStack(spacing: 7) {
          ProgressView().controlSize(.small)
          Text(AtlasL10n.Board.正在提取画板结构).font(.caption)
        }
      }
      if !plan.changes.isEmpty { changeSummary }
      if plan.changes.isEmpty {
        Text(plan.layoutOnly ? AtlasL10n.Canvas.整理排版 : AtlasL10n.Board.画板与这份文档一致).font(.callout)
      } else {
        ScrollView {
          changeList.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
        }
        .frame(height: min(maxChangeListHeight, listHeight))
        .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 9))
        .clipShape(RoundedRectangle(cornerRadius: 9))
      }
      if let error { Text(error).font(.caption).foregroundStyle(AtlasPalette.terracotta) }
      HStack {
        Button(AtlasL10n.Board.关闭, action: cancel).buttonStyle(AtlasChipButtonStyle()).keyboardShortcut(.cancelAction)
        Spacer()
        Button(plan.synchronizing ? AtlasL10n.Board.应用所选更新 : AtlasL10n.Board.创建所选条目, action: apply)
          .buttonStyle(PaperButton(primary: true, compact: true)).disabled((selected.isEmpty && !plan.layoutOnly) || working)
      }
    }.padding(18).frame(width: 354).paperSheet(cornerRadius: 14, elevated: true)
  }

  private var changeList: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      ForEach(plan.changes) { change in
        row(change)
        if change.id != plan.changes.last?.id {
          Rectangle().fill(AtlasPalette.line.opacity(0.33)).frame(height: 0.5)
        }
      }
    }
  }

  private func row(_ change: BoardSyncPlan.Change) -> some View {
    let label = change.kind == .removed ? AtlasL10n.Board.已移除 : (change.kind == .updated ? AtlasL10n.Board.更新 : AtlasL10n.Board.新增)
    let ink = Self.ink(change)
    return HStack(alignment: .top, spacing: 8) {
      Toggle(isOn: Binding(get: { selected.contains(change.id) }, set: { on in
        if on { selected.insert(change.id) } else { selected.remove(change.id) }
      })) { EmptyView() }
        .toggleStyle(AtlasCheckRow()).frame(width: 19).disabled(change.protected)
        .accessibilityLabel((change.kind == .removed ? AtlasL10n.Board.移除 : AtlasL10n.Board.应用) + change.title)
      VStack(alignment: .leading, spacing: 5) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Button { focus(change) } label: {
            Text(change.title).font(.system(size: 13.5, weight: .medium))
              .multilineTextAlignment(.leading).foregroundStyle(AtlasPalette.ink)
              .frame(maxWidth: .infinity, alignment: .leading)
          }.buttonStyle(.plain)
          if (change.after ?? change.before)?.role == .module {
            Text(AtlasL10n.Board.分组).font(.caption2).foregroundStyle(AtlasPalette.umber).fixedSize()
          }
          Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink).fixedSize()
        }
        if change.protected { Text(AtlasL10n.Board.保留原内容).font(.caption).foregroundStyle(AtlasPalette.umber) }
        if change.kind == .updated {
          if let before = change.before, let after = change.after {
            if before.title != after.title { value(AtlasL10n.Board.原题, before.title, original: true); value(AtlasL10n.Board.新题, after.title) }
            if before.body != after.body { value(AtlasL10n.Board.原文, before.body, original: true); value(AtlasL10n.Board.新文, after.body) }
            if before.tags != after.tags {
              value(AtlasL10n.Board.原标签, before.tags.map(\.displayName).joined(separator: "、"), original: true)
              value(AtlasL10n.Board.新标签, after.tags.map(\.displayName).joined(separator: "、"))
            }
          } else {
            value(AtlasL10n.Board.原关系, change.oldRelation?.explanation ?? "", original: true)
            value(AtlasL10n.Board.新关系, change.newRelation?.explanation ?? "")
          }
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.padding(.horizontal, 9).padding(.vertical, 10)
      .background(change.kind == .removed ? AtlasPalette.terracotta.opacity(0.045) : .clear)
  }

  private var changeSummary: some View {
    let pending = plan.changes.filter { $0.kind == .removed || $0.protected }.count
    let added = plan.changes.filter { $0.kind == .added && !$0.protected }.count
    let updated = plan.changes.filter { $0.kind == .updated && !$0.protected }.count
    return AtlasFlowLayout {
      if added > 0 { AtlasStamp(title: AtlasL10n.Board.新增2("\(added)"), ink: AtlasPalette.sage) }
      if updated > 0 { AtlasStamp(title: AtlasL10n.Board.更新2("\(updated)"), ink: AtlasPalette.regionStyles[0].stroke) }
      if pending > 0 { AtlasStamp(title: AtlasL10n.Board.待核对("\(pending)"), ink: AtlasPalette.terracotta) }
    }
  }

  private func value(_ label: String, _ text: String, original: Bool = false) -> some View {
    let ink = original ? AtlasPalette.terracotta : AtlasPalette.sage
    return VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption2).foregroundStyle(ink)
      Text(text.isEmpty ? AtlasL10n.Board.空白 : text).font(.caption).textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.leading, 8).padding(.vertical, 4)
    .background(AtlasPalette.paper.opacity(0.72))
    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(ink.opacity(0.45)).frame(width: 2) }
  }
}

/// A single offscreen renderer produces vector images. Canvas cards only hold the finished illustration.
@MainActor final class BoardDiagramRenderer: NSObject, WKNavigationDelegate {
  static let shared = BoardDiagramRenderer()
  private var web: WKWebView?
  private var ready: Task<Void, Error>?
  private var navigation: CheckedContinuation<Void, Error>?
  private let cache = NSCache<NSString, NSImage>()
  private let vectors = NSCache<NSString, NSData>()
  func svg(for markdown: String) async -> Data? {
    if let vector = vectors.object(forKey: markdown as NSString) { return vector as Data }
    // The vector and PDF caches can evict independently.
    cache.removeObject(forKey: markdown as NSString)
    _ = await image(for: markdown)
    return vectors.object(forKey: markdown as NSString) as Data?
  }
  private var exports: [String: Task<NSImage?, Never>] = [:]
  private var lastExport: Task<NSImage?, Never>?

  func image(for markdown: String) async -> NSImage? {
    let key = markdown as NSString
    if let saved = cache.object(forKey: key) { return saved }
    if let pending = exports[markdown] { return await pending.value }
    let previous = lastExport
    let pending = Task {
      _ = await previous?.value
      return await export(markdown)
    }
    exports[markdown] = pending
    lastExport = pending
    let image = await pending.value
    exports.removeValue(forKey: markdown)
    if exports.isEmpty { lastExport = nil }
    if let image {
      cache.countLimit = 40
      cache.setObject(image, forKey: key)
    }
    return image
  }

  private func export(_ markdown: String) async -> NSImage? {
    if ready == nil {
      ready = Task {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.addUserScript(WKUserScript(source: AnswerMarkdown.diagramScript + "\n;\n" + AnswerMarkdown.mermaidScript,
          injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 500), configuration: config)
        web = view; view.navigationDelegate = self
        try await withCheckedThrowingContinuation { continuation in
          navigation = continuation
          view.loadHTMLString(AnswerMarkdown.document, baseURL: nil)
        }
      }
    }
    do {
      try await ready?.value
      let lines = markdown.components(separatedBy: "\n")
      guard lines.count >= 3 else { return nil }
      let code = lines.dropFirst().dropLast().joined(separator: "\n")
      guard let web, let size = try await web.callAsyncJavaScript("return await window.atlasPrepareDiagramExport(code)",
        arguments: ["code": code], in: nil, contentWorld: .defaultClient) as? [Double], size.count == 2 else { return nil }
      if let markup = try await web.callAsyncJavaScript("return new XMLSerializer().serializeToString(document.body.firstElementChild)",
        arguments: [:], in: nil, contentWorld: .defaultClient) as? String {
        vectors.totalCostLimit = 8_000_000
        let data = Data(markup.utf8)
        vectors.setObject(data as NSData, forKey: markdown as NSString, cost: data.count)
      }
      let pdf = WKPDFConfiguration()
      pdf.rect = CGRect(x: 0, y: 0, width: size[0], height: size[1])
      pdf.allowTransparentBackground = true
      return NSImage(data: try await web.pdf(configuration: pdf))
    } catch { return nil }
  }

  func webView(_ webView: WKWebView, didFinish _: WKNavigation!) { navigation?.resume(); navigation = nil }
  func webView(_ webView: WKWebView, didFail _: WKNavigation!, withError error: Error) { navigation?.resume(throwing: error); navigation = nil }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
    navigation?.resume(throwing: error); navigation = nil
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    navigation?.resume(throwing: AtlasStoreError.invalid(AtlasL10n.Board.图表渲染已中断))
    navigation = nil; web = nil; ready = nil
  }
}

struct BoardSourceSheet: View {
  let source: BoardSource
  let anchor: BoardAnchor
  let store: AtlasStore
  let close: () -> Void
  @ViewState private var issue: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSheetHeader(title: source.title, icon: "doc.text") {
        Button(AtlasL10n.Board.返回画布, action: close).buttonStyle(PaperButton(compact: true))
          .keyboardShortcut(.cancelAction)
      }
      let line = anchor.page.map { AtlasL10n.Board.第页("\($0 + 1)") } ?? AtlasL10n.Board.第行("\(anchor.line + 1)")
      let ordinal = try? store.boardSourceOrdinal(source)
      AtlasFlowLayout {
        if let ordinal { AtlasStamp(title: AtlasL10n.Board.版本("\(ordinal)"), ink: AtlasPalette.blueInk) }
        if !anchor.heading.isEmpty { AtlasStamp(title: anchor.heading) }
        AtlasStamp(title: line)
      }
      sourceReader
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(8)
        .background(AtlasPalette.paperInset.opacity(0.58), in: RoundedRectangle(cornerRadius: 8))
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AtlasPalette.line.opacity(0.72), lineWidth: 0.85)
          .allowsHitTesting(false) }
      if let issue { Text(issue).font(.caption).foregroundStyle(AtlasPalette.terracotta) }
    }.padding(20).frame(width: 665, height: 590).background(AtlasPalette.paper)
  }

  @ViewBuilder private var sourceReader: some View {
    if source.isOCR {
      VStack(alignment: .leading) {
        Text(AtlasL10n.Board.识别文字).font(.caption).foregroundStyle(AtlasPalette.umber)
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading) {
              ForEach(Array(source.body.components(separatedBy: "\n").enumerated()), id: \.offset) { index, line in
                Text(line).padding(3).background(index == anchor.line ? AtlasPalette.gold.opacity(0.24) : .clear).id(index)
              }
            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
          }.onAppear { proxy.scrollTo(anchor.line, anchor: .center) }
        }
      }
    } else if let page = anchor.page, let file = try? store.pdfInfo(versionID: source.version) {
      let selection = pdfSelection(file, page: page)
      DocumentReader(file: file, store: store, remembersPlace: false, focus: selection,
        citation: selection, selected: { _ in }, failure: { issue = $0 })
    } else if let parsed = try? WrittenMarkdown.parse(source.body) {
      WritingPreview(imageStore: store, imageVersion: source.version, onFailure: { issue = $0 },
        imageLinks: source.images, page: parsed, marks: [], focus: focus(in: parsed), onSelect: { _ in })
    }
  }

  private func focus(in page: WrittenPage) -> [WritingSelection]? {
    let lines = source.body.components(separatedBy: "\n")
    let offset = lines.prefix(anchor.line).reduce(0) { $0 + $1.unicodeScalars.count + 1 }
    guard let index = page.blocks.firstIndex(where: { $0.content.start <= offset && offset < $0.content.end }) else { return nil }
    let text = page.blocks[index].content.text
    let quote = anchor.quote.replacingOccurrences(of: #"\s*<!--\s*atlas:[\w.-]+\s*-->\s*$"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"^\s*(?:#{1,6}|[-+*]|\d+[.)])\s+"#, with: "", options: .regularExpression)
    let range = text.range(of: quote)
    let start = range.map { text[..<$0.lowerBound].unicodeScalars.count } ?? 0
    let shown = range.map { String(text[$0]) } ?? text
    guard !shown.isEmpty else { return nil }
    return [.init(block: index, start: start, end: start + shown.unicodeScalars.count, quote: shown)]
  }

  private func pdfSelection(_ file: AtlasPDF, page index: Int) -> PDFAnchor? {
    guard let pdf = try? store.readablePDF(file), let page = pdf.page(at: index), let text = page.string else { return nil }
    let ns = text as NSString
    let match = ns.range(of: anchor.quote)
    let range = match.location != NSNotFound ? match : ns.lineRange(for: NSRange(location: 0, length: 0))
    guard let selection = page.selection(for: range) else { return nil }
    return try? PDFAnchor.capture(selection, document: pdf, versionID: file.versionID)
  }
}

struct BoardDetailRequest: Identifiable {
  var id: String { entry.id }
  let entry: MapEntry
  let editing: Bool
}

struct BoardSourceVisit: Identifiable {
  let id = UUID()
  let source: BoardSource
  let anchor: BoardAnchor
}

struct BoardReviewChoices {
  struct Source: Identifiable {
    let id, title: String
    let version: String?
    var ordinal: Int? = nil
    var format = "MD"
  }
  let sources: [Source]
  let boards: [BoardSummary]
}

@MainActor final class BoardImageCache {
  private enum Preview: Sendable {
    case bitmap(CGImage, animated: Bool), vector(Data)

    static func load(_ hash: String, store: AtlasStore, native: Bool) -> Preview? {
      guard let asset = try? store.readBoardImage(hash: hash) else { return nil }
      if asset.mime == "image/svg+xml" { return .vector(asset.bytes) }
      guard let source = CGImageSourceCreateWithData(asset.bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceShouldCacheImmediately: true,
          kCGImageSourceThumbnailMaxPixelSize: native ? 8192 : 1600,
        ] as CFDictionary) else { return nil }
      return .bitmap(thumbnail, animated: CGImageSourceGetCount(source) > 1)
    }
  }

  private let images = NSCache<NSString, NSImage>()
  private var animatedHashes: Set<String> = []
  private var pending: [String: Task<Preview?, Never>] = [:]
  init() { images.totalCostLimit = 40_000_000; images.countLimit = 72 }

  func cachedImage(hash: String) -> NSImage? { images.object(forKey: hash as NSString) }
  func isAnimated(hash: String) -> Bool { animatedHashes.contains(hash) }

  func image(hash: String, store: AtlasStore, native: Bool = false) async -> NSImage? {
    let cacheKey = native ? "native." + hash : hash
    let key = cacheKey as NSString
    if let saved = images.object(forKey: key) { return saved }
    let task: Task<Preview?, Never>
    if let loading = pending[cacheKey] { task = loading }
    else {
      task = Task.detached(priority: .utility) { Preview.load(hash, store: store, native: native) }
      pending[cacheKey] = task
    }
    let preview = await task.value
    pending.removeValue(forKey: cacheKey)
    if let saved = images.object(forKey: key) { return saved }
    guard let preview else { return nil }
    let image: NSImage?, cost: Int
    switch preview {
    case .bitmap(let bitmap, let animated):
      if animated { animatedHashes.insert(hash) }
      image = NSImage(cgImage: bitmap, size: .zero)
      cost = bitmap.bytesPerRow * bitmap.height
    case .vector(let data):
      image = NSImage(data: data)
      cost = data.count
    }
    if let image { images.setObject(image, forKey: key, cost: cost) }
    return image
  }
}

struct BoardImageCard<Content: View>: View {
  let hash: String
  let store: AtlasStore
  let cache: BoardImageCache
  var native = false
  let content: (NSImage?) -> Content
  @ViewState private var loaded: (hash: String, image: NSImage)?

  var body: some View {
    content(loaded?.hash == hash ? loaded?.image : nil).task(id: hash) {
      let image = await cache.image(hash: hash, store: store, native: native)
      if let image, !Task.isCancelled { loaded = (hash, image) }
    }
  }
}

struct BoardDiagramCard: View {
  let markdown: String
  let content: (NSImage?) -> BoardPaperCard
  @ViewState private var image: NSImage?
  var body: some View {
    content(image).task(id: markdown) {
      image = await BoardDiagramRenderer.shared.image(for: markdown)
    }
  }
}
