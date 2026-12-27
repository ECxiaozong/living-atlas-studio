import AtlasCore
import SwiftUI

/// Lightweight warm-parchment command and quick-jump palette (`⌘K`) for the canvas efficiency layer.
struct CanvasCommandPalette: View {
  struct Item: Identifiable {
    enum Group {
      case command, region, entry, passage, canvas, mark, sketch
      var label: String {
        switch self {
        case .command: AtlasL10n.Canvas.命令
        case .region: AtlasL10n.Canvas.分组
        case .entry: AtlasL10n.Canvas.画布卡片
        case .passage: AtlasL10n.Canvas.正文
        case .canvas: AtlasL10n.Spotlight.canvases
        case .mark: AtlasL10n.Spotlight.marks
        case .sketch: AtlasL10n.Spotlight.sketches
        }
      }
    }
    let id: String
    let group: Group
    let title: String
    let subtitle: String?
    let icon: String
    let shortcut: String?
    let keywords: String
    var searchOnly = false
    let run: () -> Void
  }

  let items: [Item]
  let close: () -> Void
  var store: AtlasStore? = nil
  var openHit: ((AtlasSearchHit) -> Void)? = nil
  var openFullSearch: ((String) -> Void)? = nil
  @ViewState private var hits: [AtlasSearchHit] = []
  @ViewState private var index: AtlasSearchIndex?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var query = ""
  @ViewState private var highlightedID: String?
  @FocusState private var searchFocused: Bool

  private var filtered: [Item] {
    let matches = Self.matchingItems(items, query: query)
    if let openHit {
      return matches + hits.map { hit in
        Item(id: "passage." + hit.id, group: .passage, title: hit.title, subtitle: hit.preview,
          icon: "text.magnifyingglass", shortcut: nil, keywords: "", run: { openHit(hit) })
      }
    }
    return matches
  }

  static func matchingItems(_ items: [Item], query: String) -> [Item] {
    let words = query.split(whereSeparator: \.isWhitespace).map { boardSearchTerm(String($0)) }
    guard !words.isEmpty else { return items.filter { !$0.searchOnly } }
    return items.filter { item in
      let title = boardSearchTerm(item.title)
      let label = boardSearchTerm([item.title, item.subtitle ?? "", item.keywords, item.group.label].joined(separator: " "))
      return words.allSatisfy { label.localizedStandardContains($0) || fuzzyTitle(title, matches: $0) }
    }
  }

  static func boardSearchTerm(_ term: String) -> String {
    term.replacingOccurrences(of: "画布", with: "画板").replacingOccurrences(of: "白板", with: "画板")
  }

  static func fuzzyTitle(_ title: String, matches word: String) -> Bool {
    guard word.count >= 2 else { return false }
    var remaining = word.lowercased()[...]
    for character in title.lowercased() where character == remaining.first {
      remaining = remaining.dropFirst()
      if remaining.isEmpty { return true }
    }
    return false
  }

  private func search(_ text: String) async {
    hits = []
    let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, let store else { return }
    do {
      try await Task.sleep(for: .milliseconds(150))
      let searchIndex: AtlasSearchIndex
      if let index { searchIndex = index }
      else {
        searchIndex = try AtlasSearchIndex(store: store)
        index = searchIndex
      }
      let task = Task.detached(priority: .userInitiated) { try searchIndex.matches(query, limit: 16) }
      let found = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
      if !Task.isCancelled { hits = found }
    } catch {
      if !Task.isCancelled { hits = [] }
    }
  }

  private func execute(_ item: Item) {
    close()
    item.run()
  }

  var body: some View {
    let matches = filtered
    let highlighted = highlightedID.flatMap { id in matches.firstIndex { $0.id == id } } ?? 0
    return VStack(alignment: .leading, spacing: 0) {
      // Search header
      HStack(spacing: 10) {
        AtlasArt.compass
          .resizable()
          .scaledToFit()
          .frame(width: 17, height: 17)
          .opacity(0.88)
          .accessibilityHidden(true)
        TextField(AtlasL10n.Canvas.搜索或执行命令, text: $query)
          .accessibilityLabel(AtlasL10n.Canvas.搜索画布命令和卡片)
          .textFieldStyle(.plain)
          .font(AtlasTypeface.reading.font(15.5))
          .foregroundStyle(AtlasPalette.ink)
          .focused($searchFocused)
          .onSubmit {
            if matches.indices.contains(highlighted) {
              execute(matches[highlighted])
            }
          }
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 13))
              .foregroundStyle(AtlasPalette.umber.opacity(0.65))
          }
          .buttonStyle(.plain)
          .accessibilityLabel(AtlasL10n.Canvas.清空搜索词)
        }
        Text("Esc")
          .font(.system(size: 10.5, weight: .medium, design: .monospaced))
          .foregroundStyle(AtlasPalette.umber.opacity(0.8))
          .padding(.horizontal, 6)
          .padding(.vertical, 2.5)
          .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.7)
          }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 13)
      .background(AtlasPalette.paperHeader.opacity(0.75))

      PaperRule()

      if matches.isEmpty {
        VStack(spacing: 6) {
          Text(AtlasL10n.Canvas.没有匹配的结果)
            .font(AtlasTypeface.reading.font(14.5))
            .foregroundStyle(AtlasPalette.umber)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
              ForEach(Array(matches.enumerated()), id: \.element.id) { index, item in
                if index == 0 || matches[index - 1].group != item.group {
                  Text(item.group.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AtlasPalette.umber.opacity(0.82))
                    .padding(.horizontal, 10)
                    .padding(.top, index == 0 ? 4 : 10)
                    .padding(.bottom, 2)
                }
                let active = index == highlighted
                Button {
                  execute(item)
                } label: {
                  HStack(spacing: 10) {
                    Image(systemName: item.icon)
                      .font(.system(size: 12.5, weight: .medium))
                      .foregroundStyle(active ? AtlasPalette.blueInk : AtlasPalette.umber)
                      .frame(width: 22, height: 22)
                      .background(
                        active ? AtlasPalette.blueInk.opacity(0.11) : AtlasPalette.paperInset.opacity(0.75),
                        in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                      )
                    VStack(alignment: .leading, spacing: 1.5) {
                      Text(item.title, highlighting: query)
                        .font(AtlasTypeface.reading.font(14).weight(active ? .medium : .regular))
                        .foregroundStyle(AtlasPalette.ink)
                        .lineLimit(1)
                      if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle, highlighting: query)
                          .font(.system(size: 11.5))
                          .foregroundStyle(AtlasPalette.umber.opacity(0.82))
                          .lineLimit(1)
                      }
                    }
                    Spacer(minLength: 8)
                    if let shortcut = item.shortcut {
                      Text(shortcut)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(active ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.85))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                          active ? AtlasPalette.blueInk.opacity(0.10) : AtlasPalette.paperInset,
                          in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        )
                        .overlay {
                          RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(
                              active ? AtlasPalette.blueInk.opacity(0.28) : AtlasPalette.line.opacity(0.45),
                              lineWidth: 0.7
                            )
                        }
                    }
                  }
                  .padding(.horizontal, 10)
                  .padding(.vertical, 7)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .background(
                    active ? AtlasPalette.blueInk.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                  )
                  .overlay(alignment: .leading) {
                    if active {
                      Capsule(style: .circular)
                        .fill(AtlasPalette.gold.opacity(0.9))
                        .frame(width: 2.5, height: 18)
                        .padding(.leading, 2)
                    }
                  }
                  .overlay {
                    if active {
                      RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(AtlasPalette.blueInk.opacity(0.24), lineWidth: 0.8)
                    }
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.group == .command ? item.title :
                  [item.title, item.subtitle].compactMap { $0 }.joined(separator: " · "))
                .id(item.id)
                .onHover { inside in if inside { highlightedID = item.id } }
                .animation(AtlasMotion.micro(reduceMotion), value: active)
              }
            }
            .padding(8)
          }
          .frame(maxHeight: 380)
          .overlay(alignment: .bottom) {
            if matches.count > 6 {
              LinearGradient(colors: [.clear, AtlasPalette.paper.opacity(0.92)], startPoint: .top, endPoint: .bottom)
                .frame(height: 22).allowsHitTesting(false)
            }
          }
          .onChange(of: highlightedID) { _, id in
            if let id { proxy.scrollTo(id, anchor: .center) }
          }
        }
      }

      PaperRule()

      HStack(spacing: 12) {
        HStack(spacing: 4) {
          paletteKeycap("↑↓")
          Text(AtlasL10n.Canvas.选择)
        }
        HStack(spacing: 4) {
          paletteKeycap("↩")
          Text(AtlasL10n.Canvas.执行)
        }
        Spacer()
        if let openFullSearch {
          Button(AtlasL10n.Canvas.全文检索F) { close(); openFullSearch(query) }
            .buttonStyle(AtlasChipButtonStyle())
        }
      }
      .font(.system(size: 11))
      .foregroundStyle(AtlasPalette.umber.opacity(0.84))
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .background(AtlasPalette.paperHeader.opacity(0.55))
    }
    .frame(width: 520)
    .paperSheet(cornerRadius: 14, elevated: true)
    .overlay {
      VStack(spacing: 0) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
        Spacer(minLength: 0)
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .allowsHitTesting(false)
    }
    .onAppear {
      highlightedID = nil
      searchFocused = true
    }
    .onChange(of: query) { _, _ in highlightedID = nil }
    .task(id: query) { await search(query) }
    .onKeyPress(.upArrow) {
      guard !matches.isEmpty else { return .ignored }
      highlightedID = matches[(highlighted - 1 + matches.count) % matches.count].id
      return .handled
    }
    .onKeyPress(.downArrow) {
      guard !matches.isEmpty else { return .ignored }
      highlightedID = matches[(highlighted + 1) % matches.count].id
      return .handled
    }
    .onKeyPress(.escape) {
      close()
      return .handled
    }
  }

  private func paletteKeycap(_ label: String) -> some View {
    Text(verbatim: label)
      .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
      .foregroundStyle(AtlasPalette.umber)
      .padding(.horizontal, 5)
      .padding(.vertical, 1.5)
      .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.65)
      }
  }
}
