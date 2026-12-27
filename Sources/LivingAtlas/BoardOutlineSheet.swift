import AppKit
import AtlasCore
import SwiftUI

struct OutlineFilter: Equatable {
  var query = ""
  var onlyWithOpenReviews = false
  var onlyLocked = false

  var isActive: Bool {
    onlyWithOpenReviews || onlyLocked || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  func showsBulkToggle(in outline: BoardOutline) -> Bool {
    !isActive && outline.totalRegionCount >= 2
  }
}

struct BoardOutlineDisclosure {
  enum Arrow { case left, right }

  var collapsed = Set<String>()

  func effectiveCollapsed(for filter: OutlineFilter) -> Set<String> {
    filter.isActive ? [] : collapsed
  }

  mutating func toggle(_ id: String) {
    if !collapsed.insert(id).inserted { collapsed.remove(id) }
  }

  func allCollapsed(in outline: BoardOutline) -> Bool {
    outline.sections.allSatisfy { section in
      guard let region = section.regionID, !section.cards.isEmpty else { return true }
      return collapsed.contains(region)
    }
  }

  mutating func toggleAll(in outline: BoardOutline) {
    collapsed = allCollapsed(in: outline) ? [] : Set(outline.sections.compactMap(\.regionID))
  }

  mutating func move(_ arrow: Arrow, from selected: BoardOutline.Item, in outline: BoardOutline,
                     filter: OutlineFilter) -> BoardOutline.Item? {
    // Even whitespace in the native field needs horizontal caret movement.
    guard filter.query.isEmpty, !filter.isActive else { return nil }
    switch selected {
    case .region(let id):
      guard let first = outline.sections.first(where: { $0.regionID == id })?.cards.first else { return nil }
      switch arrow {
      case .left:
        return collapsed.insert(id).inserted ? selected : nil
      case .right:
        return collapsed.remove(id) != nil ? selected : .card(first.id)
      }
    case .card(let id):
      guard arrow == .left,
            let parent = outline.sections.first(where: { $0.cards.contains { $0.id == id } })?.regionID,
            !collapsed.contains(parent) else { return nil }
      return .region(parent)
    }
  }
}

private extension BoardOutlineSection {
  func visibleCards(collapsing collapsed: Set<String>) -> [BoardOutlineCard] {
    if let regionID, collapsed.contains(regionID) { return [] }
    return cards
  }
}

extension BoardOutline {
  func visibleItems(collapsing collapsed: Set<String>) -> [Item] {
    guard !collapsed.isEmpty else { return navigableItems }
    return sections.flatMap { section in
      let header = section.regionID.map { [Item.region($0)] } ?? []
      return header + section.visibleCards(collapsing: collapsed).map { .card($0.id) }
    }
  }
}

struct BoardOutlineSheet: View {
  let outline: BoardOutline
  let boardTitle: String?
  var lockedCardIDs: Set<String> = []
  let jump: (BoardOutline.Item) -> Void
  let tour: (String) -> Void
  let close: () -> Void
  let loadCardBodies: () throws -> [String: String]
  @ViewState var disclosure = BoardOutlineDisclosure()
  @ViewState private var filter = OutlineFilter()
  @ViewState private var copied = false
  @ViewState private var copyReset: Task<Void, Never>?
  @FocusState private var filterFocused: Bool

  private var lockedOutlineCount: Int {
    guard !lockedCardIDs.isEmpty else { return 0 }
    return outline.sections.reduce(0) { total, section in
      total + section.cards.filter { lockedCardIDs.contains($0.id) }.count
    }
  }

  var body: some View {
    let reviews = outline.totalOpenReviewCount
    let lockedCount = lockedOutlineCount
    let filtered = outline.filtered(
      by: filter.query,
      onlyWithOpenReviews: filter.onlyWithOpenReviews,
      onlyCardIDs: filter.onlyLocked ? lockedCardIDs : nil
    )
    let collapsed = disclosure.effectiveCollapsed(for: filter)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        AtlasCompassEmblem(size: 30, icon: "list.bullet.indent")
        VStack(alignment: .leading, spacing: 2.5) {
          Text(AtlasL10n.Outline.title)
            .font(.system(size: 19, weight: .medium, design: .serif)).foregroundStyle(AtlasPalette.ink)
            .accessibilityAddTraits(.isHeader)
          Text(reviews > 0
            ? AtlasL10n.Outline.totalsWithReviews(outline.totalRegionCount, outline.totalCardCount, reviews)
            : AtlasL10n.Outline.totals(outline.totalRegionCount, outline.totalCardCount))
            .font(.caption).monospacedDigit().foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        if filter.showsBulkToggle(in: outline) {
          Button {
            disclosure.toggleAll(in: outline)
            filterFocused = true
          } label: {
            Text(disclosure.allCollapsed(in: outline) ? AtlasL10n.Outline.expandAll : AtlasL10n.Outline.collapseAll)
              .font(.caption).foregroundStyle(AtlasPalette.umber)
              .fixedSize().padding(.horizontal, 9).frame(minHeight: 26)
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
              .contentShape(Capsule(style: .circular))
          }
          .buttonStyle(.plain)
          .disabled(outline.sections.allSatisfy { $0.regionID == nil || $0.cards.isEmpty })
        }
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
      Rectangle().fill(AtlasPalette.line.opacity(0.55)).frame(height: 1)
      HStack(spacing: 8) {
        AtlasTextField(AtlasL10n.Outline.filter, text: $filter.query, icon: "magnifyingglass",
          clearable: true, focus: $filterFocused)
        if lockedCount > 0 { lockedPill(lockedCount) }
        if reviews > 0 { reviewPill(reviews) }
      }
      .padding(.horizontal, 16).padding(.vertical, 10)
      OutlineResults(outline: filtered,
        lockedCardIDs: lockedCardIDs,
        regions: Dictionary(uniqueKeysWithValues: outline.sections.compactMap { section in
          section.regionID.map { ($0, section) }
        }),
        filter: filter, filterFocused: filterFocused, collapsed: collapsed, items: filtered.visibleItems(collapsing: collapsed),
        move: { arrow, item in disclosure.move(arrow, from: item, in: filtered, filter: filter) },
        toggle: { id in
          disclosure.toggle(id)
          filterFocused = true
        },
        emptyMessage: outline.sections.isEmpty ? AtlasL10n.Outline.empty : AtlasL10n.Canvas.没有匹配的结果,
        jump: jump, tour: tour, loadCardBodies: loadCardBodies)
      Rectangle().fill(AtlasPalette.line.opacity(0.55)).frame(height: 1)
      Text(AtlasL10n.Outline.keys)
        .font(.system(size: 10.5)).foregroundStyle(AtlasPalette.umber.opacity(0.8))
        .padding(.horizontal, 16).padding(.vertical, 9)
    }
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
    .onAppear { filterFocused = true }
    .onDisappear {
      copyReset?.cancel()
      copied = false
    }
    .onChange(of: reviews) { if reviews == 0 { filter.onlyWithOpenReviews = false } }
    .onChange(of: lockedCount) { if lockedCount == 0 { filter.onlyLocked = false } }
  }

  private func lockedPill(_ count: Int) -> some View {
    let active = filter.onlyLocked
    return Button {
      filter.onlyLocked.toggle()
      filterFocused = true
    } label: {
      HStack(spacing: 5) {
        Image(systemName: active ? "lock.shield.fill" : "lock.shield")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(AtlasPalette.linkGold)
        Text(AtlasL10n.Spotlight.locked)
        Text(verbatim: String(count)).monospacedDigit()
      }
      .font(.caption.weight(.medium)).foregroundStyle(active ? AtlasPalette.linkGold : AtlasPalette.umber)
      .fixedSize().padding(.horizontal, 10).frame(minHeight: 28)
      .background(active ? AtlasPalette.gold.opacity(0.16) : AtlasPalette.paperInset, in: Capsule(style: .circular))
      .overlay {
        Capsule(style: .circular).strokeBorder(
          active ? AtlasPalette.gold.opacity(0.48) : AtlasPalette.line.opacity(0.55),
          lineWidth: 0.8
        )
      }
      .contentShape(Capsule(style: .circular))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("outline.filter.locked")
    .accessibilityAddTraits(active ? .isSelected : [])
  }

  private func copy(_ filtered: BoardOutline) {
    guard copyOutlineToPasteboard(filtered.markdown(boardTitle: boardTitle)) else { return }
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
      .background(active ? AtlasPalette.terracotta.opacity(0.12) : AtlasPalette.paperInset, in: Capsule(style: .circular))
      .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
      .contentShape(Capsule(style: .circular))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(AtlasL10n.Outline.reviews(count))
    .accessibilityAddTraits(active ? .isSelected : [])
  }
}

extension BoardOutlineSection {
  func regionMarkdown(bodies: [String: String], language: String) -> String {
    guard regionID != nil, !cards.isEmpty else { return "" }
    let markdownSyntax: Set<Character> = ["\\", "`", "*", "_", "[", "]", "<", ">", "&", "~", "#", "!", "|"]

    func escapedLine(_ text: String) -> String {
      let lines = text.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
      return lines.joined(separator: " ").reduce(into: "") { result, character in
        if markdownSyntax.contains(character) { result.append("\\") }
        result.append(character)
      }
    }

    var blocks = ["# " + escapedLine(title)]
    for card in cards {
      blocks.append("## " + escapedLine(card.title))
      let tags = card.tags.map(escapedLine).filter { !$0.isEmpty }
      if !tags.isEmpty {
        blocks.append("**\(AtlasL10n.Outline.markdownTags(language: language))** " + tags.joined(separator: ", "))
      }
      if let body = bodies[card.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
        blocks.append(body)
      }
    }
    return blocks.joined(separator: "\n\n") + "\n"
  }

  @MainActor
  func copyRegionMarkdown(language: String = AtlasL10n.language,
                          loadCardBodies: () throws -> [String: String], using copy: (String) -> Bool) -> Bool {
    guard regionID != nil, !cards.isEmpty, let bodies = try? loadCardBodies() else { return false }
    return copy(regionMarkdown(bodies: bodies, language: language))
  }
}

@MainActor
private func copyOutlineToPasteboard(_ markdown: String) -> Bool {
  let pasteboard = NSPasteboard.general
  pasteboard.clearContents()
  return pasteboard.setString(markdown, forType: .string)
}

private struct CopyOutlineRegionButton: View {
  let section: BoardOutlineSection
  let loadCardBodies: () throws -> [String: String]
  @ViewState private var confirmation: UUID?

  var body: some View {
    Button {
      if section.copyRegionMarkdown(loadCardBodies: loadCardBodies, using: copyOutlineToPasteboard) {
        confirmation = UUID()
      }
    } label: {
      Image(systemName: confirmation == nil ? "doc.on.doc" : "checkmark")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(confirmation == nil ? AtlasPalette.umber : AtlasPalette.sage)
        .frame(width: 24, height: 24)
        .background(AtlasPalette.paper, in: Circle())
        .overlay { Circle().strokeBorder(AtlasPalette.line, lineWidth: 1) }
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(AtlasL10n.Outline.copyRegionMarkdown)
    .accessibilityLabel(AtlasL10n.Outline.copyRegionMarkdown)
    .task(id: confirmation) {
      guard confirmation != nil else { return }
      try? await Task.sleep(for: .milliseconds(1600))
      if !Task.isCancelled { confirmation = nil }
    }
    .onDisappear { confirmation = nil }
  }
}

private struct OutlineResults: View {
  let outline: BoardOutline
  var lockedCardIDs: Set<String> = []
  let regions: [String: BoardOutlineSection]
  let filter: OutlineFilter
  let filterFocused: Bool
  let collapsed: Set<String>
  let items: [BoardOutline.Item]
  let move: (BoardOutlineDisclosure.Arrow, BoardOutline.Item) -> BoardOutline.Item?
  let toggle: (String) -> Void
  let emptyMessage: String
  let jump: (BoardOutline.Item) -> Void
  let tour: (String) -> Void
  let loadCardBodies: () throws -> [String: String]
  @ViewState private var cursor: BoardOutline.Item?
  @ViewState private var pointerAtKeyboardSelection: CGPoint?

  var body: some View {
    let selected = cursor.flatMap { items.contains($0) ? $0 : nil } ?? items.first
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 8) {
          ForEach(outline.sections) { section in
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            LazyVStack(spacing: 1) {
              HStack(spacing: 4) {
                if let id = section.regionID {
                  if !filter.isActive && !section.cards.isEmpty {
                    let folded = collapsed.contains(id)
                    let action = folded ? AtlasL10n.Outline.expand(section.title) : AtlasL10n.Outline.collapse(section.title)
                    Button {
                      cursor = .region(id)
                      pointerAtKeyboardSelection = NSEvent.mouseLocation
                      toggle(id)
                    } label: {
                      Image(systemName: folded ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(AtlasPalette.umber)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(action).help(action)
                  }
                  row(.region(id), selected: selected) { heading(section) }
                  if let region = regions[id], !region.cards.isEmpty {
                    CopyOutlineRegionButton(section: region, loadCardBodies: loadCardBodies)
                  }
                  if !section.cards.isEmpty {
                    Button { tour(id) } label: { Image(systemName: "play.fill") }
                      .buttonStyle(AtlasIconButtonStyle(size: 24))
                      .help(AtlasL10n.Tour.startHere).accessibilityLabel(AtlasL10n.Tour.startHere)
                  }
                } else {
                  heading(section).padding(.horizontal, 8).padding(.vertical, 4)
                }
              }
              ForEach(section.visibleCards(collapsing: collapsed)) { card in
                row(.card(card.id), selected: selected) {
                  HStack(spacing: 8) {
                    Circle().fill(card.status?.color.ink ?? AtlasPalette.umber.opacity(0.5))
                      .frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(card.title, highlighting: filter.query).font(AtlasTypeface.reading.font(13.5))
                      .foregroundStyle(AtlasPalette.ink).lineLimit(1)
                    Spacer(minLength: 4)
                    if lockedCardIDs.contains(card.id) {
                      Image(systemName: "lock.shield.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AtlasPalette.linkGold)
                        .help(AtlasL10n.Lens.locked)
                        .accessibilityIdentifier("outline.card.locked." + card.id)
                    }
                    reviews(card.openReviewCount)
                  }
                  .padding(.leading, 10)
                }
                .accessibilityValue(card.status?.displayName ?? "")
              }
            }
            .padding(6).background(AtlasPalette.paperInset, in: shape)
            .overlay { shape.strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8).allowsHitTesting(false) }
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
        if let first = items.first { proxy.scrollTo(first, anchor: .top) }
      }
      .onChange(of: items) {
        if case .card(let id) = cursor, !items.contains(.card(id)),
          let region = outline.sections.first(where: { $0.cards.contains { $0.id == id } })?.regionID {
          self.cursor = .region(region)
        } else if let cursor, !items.contains(cursor) {
          self.cursor = nil
        }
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
            guard let selected, let index = items.firstIndex(of: selected) else { return false }
            let next = items[(index + (event.keyCode == 125 ? 1 : items.count - 1)) % items.count]
            pointerAtKeyboardSelection = NSEvent.mouseLocation
            cursor = next
            proxy.scrollTo(next)
          case 123, 124:
            guard let selected, let next = move(event.keyCode == 123 ? .left : .right, selected) else { return false }
            pointerAtKeyboardSelection = NSEvent.mouseLocation
            cursor = next
            if next != selected { proxy.scrollTo(next) }
          default: return false
          }
          return true
        }
      }
    }
  }

  private func heading(_ section: BoardOutlineSection) -> some View {
    HStack(spacing: 7) {
      if section.regionID == nil || filter.isActive || section.cards.isEmpty {
        Image(systemName: "square.dashed").foregroundStyle(AtlasPalette.gold)
      }
      Text(section.title, highlighting: filter.query).font(AtlasTypeface.readingMedium.font(14.5))
        .foregroundStyle(AtlasPalette.ink).lineLimit(1)
      Text(verbatim: String(section.cards.count))
        .font(.caption).monospacedDigit().foregroundStyle(AtlasPalette.umber)
        .padding(.horizontal, 6).background(AtlasPalette.paper, in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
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
        .background(AtlasPalette.terracotta.opacity(0.09), in: Capsule(style: .circular))
        .accessibilityLabel(AtlasL10n.Outline.reviews(count))
    }
  }

  private func row(_ item: BoardOutline.Item, selected: BoardOutline.Item?, @ViewBuilder label: () -> some View) -> some View {
    let active = selected == item
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    return Button { jump(item) } label: {
      label().padding(.vertical, 4).padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(active ? AtlasPalette.gold.opacity(0.16) : .clear, in: shape)
    .overlay { if active { shape.strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8).allowsHitTesting(false) } }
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
struct OutlineFilterKeys: NSViewRepresentable {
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
    return BoardOutlineSheet(outline: outline, boardTitle: boardTitle, lockedCardIDs: lockedCardIDs, jump: { item in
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
    }, close: { outlineOpen = false }, loadCardBodies: {
      let snapshot = try store.boardSnapshotScene(fullText: true)
      return Dictionary(uniqueKeysWithValues: snapshot.map.entries.compactMap { entry in
        snapshot.cards[entry.target].map { (entry.id, $0.body) }
      })
    })
    .frame(width: min(520, max(340, canvasSize.width)), height: min(560, max(260, canvasSize.height - 32)))
  }
}
