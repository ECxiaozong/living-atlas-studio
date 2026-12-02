import AppKit
import AtlasCore
import SwiftUI

private struct OutlineFilter: Equatable {
  var query = ""
  var onlyWithOpenReviews = false
}

struct BoardOutlineSheet: View {
  let outline: BoardOutline
  let boardTitle: String?
  let jump: (BoardOutline.Item) -> Void
  let tour: (String) -> Void
  let close: () -> Void
  @ViewState private var filter = OutlineFilter()
  @ViewState private var copied = false
  @ViewState private var copyReset: Task<Void, Never>?
  @FocusState private var filterFocused: Bool

  var body: some View {
    let reviews = outline.totalOpenReviewCount
    let filtered = outline.filtered(by: filter.query, onlyWithOpenReviews: filter.onlyWithOpenReviews)
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(AtlasL10n.Outline.title)
            .font(AtlasTypeface.reading.font(20, weight: .semibold)).foregroundStyle(AtlasPalette.ink)
          Text(reviews > 0
            ? AtlasL10n.Outline.totalsWithReviews(outline.totalRegionCount, outline.totalCardCount, reviews)
            : AtlasL10n.Outline.totals(outline.totalRegionCount, outline.totalCardCount))
            .font(.caption).monospacedDigit().foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        Button { copy(filtered) } label: {
          Image(systemName: copied ? "checkmark" : "doc.on.clipboard")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(copied ? AtlasPalette.sage : AtlasPalette.umber)
            .frame(width: 30, height: 30)
            .background(AtlasPalette.paper, in: Circle())
            .overlay { Circle().strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(filtered.sections.isEmpty)
        .opacity(filtered.sections.isEmpty ? 0.45 : 1)
        .help(copied ? AtlasL10n.Outline.copied : AtlasL10n.Outline.copyMarkdown)
        .accessibilityLabel(copied ? AtlasL10n.Outline.copied : AtlasL10n.Outline.copyMarkdown)
        Button(AtlasL10n.Canvas.关闭, action: close)
          .buttonStyle(AtlasChipButtonStyle()).keyboardShortcut(.cancelAction)
      }
      .padding(16)
      PaperRule()
      HStack(spacing: 8) {
        AtlasTextField(AtlasL10n.Outline.filter, text: $filter.query, icon: "magnifyingglass",
          clearable: true, focus: $filterFocused)
        if reviews > 0 { reviewPill(reviews) }
      }
      .padding(.horizontal, 16).padding(.vertical, 10)
      OutlineResults(outline: filtered,
        filter: filter, filterFocused: filterFocused,
        emptyMessage: outline.sections.isEmpty ? AtlasL10n.Outline.empty : AtlasL10n.Canvas.没有匹配的结果,
        jump: jump, tour: tour)
      PaperRule()
      Text(AtlasL10n.Outline.keys)
        .font(.system(size: 10.5)).foregroundStyle(AtlasPalette.umber.opacity(0.8))
        .padding(.horizontal, 16).padding(.vertical, 9)
    }
    .background(AtlasPalette.paper)
    .onAppear { filterFocused = true }
    .onDisappear {
      copyReset?.cancel()
      copied = false
    }
    .onChange(of: reviews) { if reviews == 0 { filter.onlyWithOpenReviews = false } }
  }

  private func copy(_ filtered: BoardOutline) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    guard pasteboard.setString(filtered.markdown(boardTitle: boardTitle), forType: .string) else { return }
    copyReset?.cancel()
    copied = true
    copyReset = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1600))
      if !Task.isCancelled { copied = false }
    }
  }

  private func reviewPill(_ count: Int) -> some View {
    let active = filter.onlyWithOpenReviews
    return Button {
      filter.onlyWithOpenReviews.toggle()
      filterFocused = true
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "pin").foregroundStyle(AtlasPalette.terracotta)
        Text(AtlasL10n.Outline.openReviews)
        Text(verbatim: String(count)).monospacedDigit()
      }
      .font(.caption.weight(.medium)).foregroundStyle(active ? AtlasPalette.terracotta : AtlasPalette.umber)
      .fixedSize().padding(.horizontal, 10).frame(minHeight: 28)
      .background(active ? AtlasPalette.terracotta.opacity(0.12) : AtlasPalette.paperInset, in: Capsule())
      .overlay { Capsule().strokeBorder(active ? AtlasPalette.terracotta.opacity(0.40) : AtlasPalette.line, lineWidth: 0.7) }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(AtlasL10n.Outline.reviews(count))
    .accessibilityAddTraits(active ? .isSelected : [])
  }
}

private struct OutlineResults: View {
  let outline: BoardOutline
  let filter: OutlineFilter
  let filterFocused: Bool
  let emptyMessage: String
  let jump: (BoardOutline.Item) -> Void
  let tour: (String) -> Void
  @ViewState private var cursor: BoardOutline.Item?
  @ViewState private var pointerAtKeyboardSelection: CGPoint?

  private var selected: BoardOutline.Item? { cursor ?? outline.navigableItems.first }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 8) {
          ForEach(outline.sections) { section in
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            LazyVStack(spacing: 1) {
              HStack(spacing: 4) {
                if let id = section.regionID {
                  row(.region(id)) { heading(section) }
                  if !section.cards.isEmpty {
                    Button { tour(id) } label: { Image(systemName: "play.fill") }
                      .buttonStyle(AtlasIconButtonStyle(size: 24))
                      .help(AtlasL10n.Tour.startHere).accessibilityLabel(AtlasL10n.Tour.startHere)
                  }
                } else {
                  heading(section).padding(.horizontal, 8).padding(.vertical, 4)
                }
              }
              ForEach(section.cards) { card in
                row(.card(card.id)) {
                  HStack(spacing: 8) {
                    Circle().fill(card.status?.color.ink ?? AtlasPalette.umber.opacity(0.5))
                      .frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(card.title, highlighting: filter.query).font(AtlasTypeface.reading.font(13.5))
                      .foregroundStyle(AtlasPalette.ink).lineLimit(1)
                    Spacer(minLength: 4)
                    reviews(card.openReviewCount)
                  }
                  .padding(.leading, 10)
                }
                .accessibilityValue(card.status?.displayName ?? "")
              }
            }
            .padding(6).background(AtlasPalette.paperInset, in: shape)
            .overlay { shape.strokeBorder(AtlasPalette.line, lineWidth: 0.7).allowsHitTesting(false) }
          }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
      }
      .overlay {
        if outline.sections.isEmpty {
          Text(emptyMessage).font(AtlasTypeface.reading.font(14)).foregroundStyle(AtlasPalette.umber)
        }
      }
      .onChange(of: filter) {
        cursor = nil
        pointerAtKeyboardSelection = NSEvent.mouseLocation
        if let first = outline.navigableItems.first { proxy.scrollTo(first, anchor: .top) }
      }
      .onChange(of: outline.navigableItems) {
        if let cursor, !outline.navigableItems.contains(cursor) { self.cursor = nil }
      }
      .background {
        OutlineFilterKeys { event in
          guard filterFocused else { return false }
          let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
          if modifiers == .command, [36, 76].contains(event.keyCode), case .region(let id) = selected,
            outline.sections.contains(where: { $0.regionID == id && !$0.cards.isEmpty }) {
            tour(id)
            return true
          }
          guard modifiers.isEmpty else { return false }
          switch event.keyCode {
          case 36, 76:
            if let selected { jump(selected) }
          case 125, 126:
            let items = outline.navigableItems
            guard let selected, let index = items.firstIndex(of: selected) else { return false }
            let next = items[(index + (event.keyCode == 125 ? 1 : items.count - 1)) % items.count]
            pointerAtKeyboardSelection = NSEvent.mouseLocation
            cursor = next
            proxy.scrollTo(next)
          default: return false
          }
          return true
        }
      }
    }
  }

  private func heading(_ section: BoardOutlineSection) -> some View {
    HStack(spacing: 7) {
      Image(systemName: "square.dashed").foregroundStyle(AtlasPalette.gold)
      Text(section.title, highlighting: filter.query).font(AtlasTypeface.readingMedium.font(14.5))
        .foregroundStyle(AtlasPalette.ink).lineLimit(1)
      Text(verbatim: String(section.cards.count))
        .font(.caption).monospacedDigit().foregroundStyle(AtlasPalette.umber)
        .padding(.horizontal, 6).background(AtlasPalette.paper, in: Capsule())
        .overlay { Capsule().strokeBorder(AtlasPalette.line, lineWidth: 0.7) }
        .accessibilityLabel(AtlasL10n.Share.cards(section.cards.count))
      Spacer(minLength: 4)
      reviews(section.openReviewCount)
    }
  }

  @ViewBuilder private func reviews(_ count: Int) -> some View {
    if count > 0 {
      Label(String(count), systemImage: "pin")
        .font(.caption2).monospacedDigit().foregroundStyle(AtlasPalette.terracotta)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(AtlasPalette.terracotta.opacity(0.09), in: Capsule())
        .accessibilityLabel(AtlasL10n.Outline.reviews(count))
    }
  }

  private func row(_ item: BoardOutline.Item, @ViewBuilder label: () -> some View) -> some View {
    let active = selected == item
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    return Button { jump(item) } label: {
      label().padding(.vertical, 4).padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(active ? AtlasPalette.gold.opacity(0.16) : .clear, in: shape)
    .overlay { if active { shape.strokeBorder(AtlasPalette.gold.opacity(0.35), lineWidth: 0.7).allowsHitTesting(false) } }
    .accessibilityAddTraits(active ? .isSelected : [])
    .onContinuousHover { phase in
      // Scrolling a keyboard selection past a stationary pointer must preserve the selected row.
      guard case .active = phase, NSEvent.mouseLocation != pointerAtKeyboardSelection else { return }
      if cursor != item { cursor = item }
    }
    .id(item)
  }
}

/// The native field editor consumes arrow keys. Route only this sheet's filter keys,
/// leaving composition, caret editing, and tab traversal to AppKit.
private struct OutlineFilterKeys: NSViewRepresentable {
  let handle: (NSEvent) -> Bool

  final class KeyView: NSView {
    var handle: ((NSEvent) -> Bool)?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, let window = self.window, event.window === window, window.isKeyWindow,
          (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
          self.handle?(event) == true else { return event }
        return nil
      }
    }
  }

  func makeNSView(context: Context) -> KeyView { KeyView() }
  func updateNSView(_ view: KeyView, context: Context) { view.handle = handle }
}

extension MapOverview {
  var canOpenOutline: Bool { canStartBoardTour && boardTour == nil && !presentationMode.wrappedValue }

  var boardOutlineSheet: some View {
    let outline = BoardOutline(regions: regions, entries: entries, reviewMarks: reviewMarks) { entry in
      guard let card = boardCards[entry.target] else { return title(entry) }
      return BoardOutline.title(for: card)
    }
    let boardTitle = s.canvasViews.first { $0.id == store.canvasID }?.title
    return BoardOutlineSheet(outline: outline, boardTitle: boardTitle, jump: { item in
      outlineOpen = false
      let target: BoardAtlasJumpTarget
      switch item {
      case .region(let id): target = .region(id: id)
      case .card(let id): target = .card(id: id)
      }
      jumpToAtlasTarget(target, returnLabel: AtlasL10n.Canvas.返回上一处)
    }, tour: { id in
      outlineOpen = false
      if let region = regionTree.regions[id] { startBoardTour(in: region) }
    }, close: { outlineOpen = false })
    .frame(width: min(520, max(340, canvasSize.width)), height: min(560, max(260, canvasSize.height - 32)))
  }
}
