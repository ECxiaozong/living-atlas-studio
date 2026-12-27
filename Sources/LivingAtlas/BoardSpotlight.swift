import AppKit
import AtlasCore
import SwiftUI

struct BoardSpotlightFilter: Equatable {
  enum Preset: String, CaseIterable {
    case all, pending, risk, finalized, core, cut, unresolved

    var label: String {
      switch self {
      case .all: AtlasL10n.Review.全部
      case .pending: BoardTag("待定", .ochre).displayName
      case .risk: BoardTag("风险", .terracotta).displayName
      case .finalized: BoardTag("已定稿", .sage).displayName
      case .core: BoardTag("核心", .slate).displayName
      case .cut: BoardTag("砍项", .plum).displayName
      case .unresolved: AtlasL10n.Spotlight.unresolved
      }
    }

    var lifecycleStatus: BoardTagsReport.Status? {
      switch self {
      case .pending: .pending
      case .finalized: .final
      case .risk: .risk
      case .cut: .cut
      default: nil
      }
    }

    var mineralColor: Color? {
      switch self {
      case .all: nil
      case .pending: AtlasPalette.ochre
      case .risk: AtlasPalette.terracotta
      case .finalized: AtlasPalette.sage
      case .core: AtlasPalette.blueInk
      case .cut: AtlasPalette.plum
      case .unresolved: AtlasPalette.gold
      }
    }

    var requiredTags: Set<String> {
      switch self {
      case .pending: BoardTag.pendingStatuses
      case .risk: ["风险"]
      case .finalized: BoardTag.finalizedStatuses
      case .core: ["核心"]
      case .cut: ["砍项"]
      case .all, .unresolved: []
      }
    }
  }

  struct TagCount: Identifiable, Equatable {
    let id, label: String
    let count: Int
  }

  static func customTags(in entries: [MapEntry]) -> [TagCount] {
    var counts: [String: Int] = [:]
    for entry in entries {
      for name in Set(entry.placementTags.lazy.filter { !$0.isStatus && !$0.name.isEmpty }.map(\.name)) {
        counts[name, default: 0] += 1
      }
    }
    return counts.map { TagCount(id: $0.key, label: BoardTag($0.key, .ochre).displayName, count: $0.value) }
      .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
  }

  var preset: Preset = .all
  var query = ""
  var tag = ""
  var onlyOpenReviews = false
  var onlyCloze = false
  var onlyLocked = false

  var isActive: Bool {
    !tag.isEmpty || onlyOpenReviews || onlyCloze || onlyLocked || preset != .all || query.contains { !$0.isWhitespace }
  }

  func matchingIDs(in entries: [MapEntry], marks: [BoardReviewMark], lockedIDs: Set<String> = [],
                   title: (MapEntry) -> String, body: (MapEntry) -> String) -> [String] {
    let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
    let requiredTags = preset.requiredTags
    let requireOpen = onlyOpenReviews || preset == .unresolved
    let unresolved = requireOpen ? Set(marks.lazy.filter { !$0.resolved }.map(\.targetID)) : []
    return entries.filter { entry in
      if !tag.isEmpty && !entry.placementTags.contains(where: { $0.name == tag || $0.displayName == tag }) { return false }
      if requireOpen && !unresolved.contains(entry.id) { return false }
      if onlyLocked && !lockedIDs.contains(entry.id) { return false }
      if let status = preset.lifecycleStatus {
        guard BoardTagsReport.statuses(on: entry).contains(status) else { return false }
      } else if !requiredTags.isEmpty, !entry.statusTags.contains(where: { requiredTags.contains($0.name) }) {
        return false
      }
      if onlyCloze && RecallClozeParse.parse(body(entry)) == nil { return false }
      guard !words.isEmpty else { return true }
      let heading = title(entry), content = body(entry)
      return words.allSatisfy { heading.localizedStandardContains($0) || content.localizedStandardContains($0) }
    }.sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }.map(\.id)
  }

  enum Step { case previous, next }

  static func nextIndex(count: Int, current: Int?, step: Step) -> Int? {
    guard count > 0 else { return nil }
    guard let current, (0..<count).contains(current) else { return step == .next ? 0 : count - 1 }
    switch step {
    case .next: return current == count - 1 ? 0 : current + 1
    case .previous: return current == 0 ? count - 1 : current - 1
    }
  }
}

struct BoardSpotlightBar: View {
  @Binding var filter: BoardSpotlightFilter
  let keywordFocused: FocusState<Bool>.Binding
  let count: Int
  var tags: [BoardSpotlightFilter.TagCount] = []
  var lockedCount: Int = 0
  var clozeCount: Int = 0
  let step: (BoardSpotlightFilter.Step) -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 10) { presets; keyword; navigation(compact: false) }
        .fixedSize(horizontal: true, vertical: false)
      VStack(spacing: 6) {
        ScrollView(.horizontal) { presets.fixedSize() }.scrollIndicators(.hidden)
        HStack(spacing: 10) { keyword; Spacer(minLength: 0); navigation(compact: true) }
      }
    }
    .padding(6)
    .atlasFloatingBar()
    .overlay {
      VStack(spacing: 0) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
        Spacer(minLength: 0)
      }
      .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(AtlasL10n.Spotlight.title)
    .accessibilityIdentifier("canvas.spotlight.bar")
  }

  private var presets: some View {
    HStack(spacing: 2) {
      ForEach(BoardSpotlightFilter.Preset.allCases, id: \.self) { preset in
        let selected = filter.preset == preset
        Button {
          filter.preset = preset
        } label: {
          HStack(spacing: 4.5) {
            if let dot = preset.mineralColor {
              Circle()
                .fill(selected ? dot : dot.opacity(0.78))
                .frame(width: 5.5, height: 5.5)
            }
            Text(preset.label)
          }
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
      if clozeCount > 0 || filter.onlyCloze {
        Button { filter.onlyCloze.toggle() } label: {
          HStack(spacing: 4) {
            Image(systemName: "text.badge.checkmark")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(AtlasPalette.linkGold)
            Text(AtlasL10n.Spotlight.cloze)
            if clozeCount > 0 {
              Text(verbatim: "\(clozeCount)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(AtlasPalette.linkGold)
            }
          }
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: filter.onlyCloze))
        .accessibilityAddTraits(filter.onlyCloze ? .isSelected : [])
        .accessibilityIdentifier("board.spotlight.cloze")
      }
      if lockedCount > 0 || filter.onlyLocked {
        Button { filter.onlyLocked.toggle() } label: {
          HStack(spacing: 4) {
            Image(systemName: filter.onlyLocked ? "lock.shield.fill" : "lock.shield")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(AtlasPalette.linkGold)
            Text(AtlasL10n.Spotlight.locked)
            if lockedCount > 0 {
              Text(verbatim: "\(lockedCount)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(AtlasPalette.linkGold)
            }
          }
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: filter.onlyLocked))
        .accessibilityAddTraits(filter.onlyLocked ? .isSelected : [])
        .accessibilityIdentifier("board.spotlight.locked")
      }
      if !tags.isEmpty {
        Menu { tagActions } label: {
          AtlasMenuPillLabel(title: AtlasL10n.Spotlight.tags, icon: "tag", compact: true)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true))
        .accessibilityIdentifier("board.spotlight.tags")
      }
      if !filter.tag.isEmpty {
        Button { filter.tag = "" } label: {
          HStack(spacing: 4) {
            Text("#" + (tags.first { $0.id == filter.tag }?.label ?? filter.tag)).lineLimit(1).frame(maxWidth: 126)
            Image(systemName: "xmark").font(.caption2)
          }
        }.buttonStyle(AtlasChipButtonStyle(emphasized: true))
          .accessibilityIdentifier("board.spotlight.removeTag")
      }
    }
  }

  var tagActions: some View {
    ForEach(tags) { tag in
      Button("#\(tag.label)  ·  \(tag.count)") { filter.tag = tag.id }
        .accessibilityIdentifier("board.spotlight.tag." + tag.id)
    }
  }

  private var keyword: some View {
    let focused = keywordFocused.wrappedValue
    return HStack(spacing: 5) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(focused ? AtlasPalette.blueInk : AtlasPalette.umber)
        .accessibilityHidden(true)
      TextField(AtlasL10n.Spotlight.keyword, text: $filter.query)
        .textFieldStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(AtlasPalette.ink)
        .focused(keywordFocused)
        .accessibilityLabel(AtlasL10n.Spotlight.keyword)
        .accessibilityIdentifier("canvas.spotlight.keyword")
      if !filter.query.isEmpty {
        Button { filter.query = "" } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 10.5))
            .foregroundStyle(AtlasPalette.umber.opacity(0.72))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AtlasL10n.Spotlight.clear)
      }
    }
    .padding(.horizontal, 8)
    .frame(width: 136, height: 26)
    .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .strokeBorder(
          focused ? AtlasPalette.gold.opacity(0.72) : AtlasPalette.line.opacity(0.45),
          lineWidth: focused ? 1.0 : 0.7
        )
    }
  }

  private func navigation(compact: Bool) -> some View {
    let highlighted = filter.isActive && count > 0
    return HStack(spacing: 4) {
      Text(AtlasL10n.Spotlight.matches(count))
        .font(.system(size: 11, weight: highlighted ? .semibold : .medium)).monospacedDigit()
        .foregroundStyle(highlighted ? AtlasPalette.ochre : AtlasPalette.umber)
        .fixedSize()
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(
          highlighted ? AtlasPalette.gold.opacity(0.12) : AtlasPalette.paperInset.opacity(0.85),
          in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(
              highlighted ? AtlasPalette.gold.opacity(0.42) : AtlasPalette.line.opacity(0.42),
              lineWidth: 0.65
            )
        }
        .padding(.trailing, 2)
      if filter.isActive {
        Button { filter = .init() } label: { Image(systemName: "xmark.circle") }
          .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Spotlight.clear)
          .help(AtlasL10n.Spotlight.clear).accessibilityIdentifier("board.spotlight.clear")
      }
      stepButton(.previous, title: AtlasL10n.Spotlight.previous, icon: "arrow.up", compact: compact)
      stepButton(.next, title: AtlasL10n.Spotlight.next, icon: "arrow.down", compact: compact)
    }
  }

  private func stepButton(_ direction: BoardSpotlightFilter.Step, title: String, icon: String, compact: Bool) -> some View {
    Button { step(direction) } label: {
      if compact { Label(title, systemImage: icon).labelStyle(.iconOnly) }
      else { Text(title) }
    }
      .buttonStyle(AtlasChipButtonStyle())
      .help(title)
      .disabled(count == 0)
  }
}

extension View {
  func boardSpotlight(_ match: Bool?) -> some View {
    overlay {
      if match == true {
        RoundedRectangle(cornerRadius: 7)
          .strokeBorder(AtlasPalette.linkGold.opacity(0.84), lineWidth: 1.5)
          .shadow(color: AtlasPalette.gold.opacity(0.34), radius: 5)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .opacity(match == false ? 0.22 : 1)
  }
}

extension MapOverview {
  var showsSpotlight: Bool { spotlightOpen.wrappedValue && canUseSpotlight }
  var canUseSpotlight: Bool { isVisible && !presentationMode.wrappedValue && boardReview == nil && canvasDiffPreview == nil }
  var spotlightActive: Bool { showsSpotlight && spotlightFilter.isActive }

  func spotlightBody(_ entry: MapEntry) -> String {
    boardCards[entry.target]?.body ?? run(entry)?.answer ?? item(entry)?.draft ?? webPages[entry.target]?.body
      ?? projections[entry.target]?.body ?? writingFragments[entry.id] ?? ""
  }

  var spotlightClozeCount: Int {
    entries.reduce(0) { total, entry in
      total + (RecallClozeParse.parse(spotlightBody(entry)) != nil ? 1 : 0)
    }
  }

  var spotlightMatches: [String] {
    guard showsSpotlight else { return [] }
    return spotlightFilter.matchingIDs(
      in: entries,
      marks: reviewMarks,
      lockedIDs: lockedCardIDs,
      title: title,
      body: spotlightBody
    )
  }

  func toggleSpotlight() {
    guard canUseSpotlight else { return }
    if spotlightOpen.wrappedValue { closeSpotlight() }
    else { spotlightOpen.wrappedValue = true }
  }

  func applySpotlight(_ preset: BoardSpotlightFilter.Preset) {
    guard canUseSpotlight else { return }
    spotlightFilter = .init(preset: preset)
    spotlightCursor = nil
    spotlightOpen.wrappedValue = true
  }

  func closeSpotlight() {
    spotlightOpen.wrappedValue = false
    resetSpotlight()
  }

  func resetSpotlight() {
    let wasEditing = spotlightKeywordFocused
    spotlightFilter = .init()
    spotlightCursor = nil
    spotlightKeywordFocused = false
    if wasEditing { focusLayout() }
  }

  func stepSpotlight(_ step: BoardSpotlightFilter.Step) {
    let matches = spotlightMatches
    let current = spotlightCursor.flatMap { matches.firstIndex(of: $0) }
    guard let index = BoardSpotlightFilter.nextIndex(count: matches.count, current: current, step: step),
      let entry = entries.first(where: { $0.id == matches[index] }) else { return }
    spotlightCursor = entry.id
    if regionTree.collapsedOwner(of: entry.regionID) != nil { revealAncestors(of: entry.regionID) }
    focusEntry(entry)
  }

  func handleSpotlightShortcut(_ event: NSEvent) -> Bool {
    guard showsSpotlight, let surface = coordinates.surface,
      event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
      (surface.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
      spotlightKeywordFocused || CanvasHistoryRoute.canvas(in: surface.window) === surface else { return false }
    switch event.keyCode {
    case 53: closeSpotlight()
    case 125: stepSpotlight(.next)
    case 126: stepSpotlight(.previous)
    default: return false
    }
    return true
  }
}
