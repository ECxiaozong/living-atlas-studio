import AtlasCore
import SwiftUI

/// A presentation graph over real follow-up edges. Semantic edges are only
/// used as immediate neighbours of a standalone entry.
struct CanvasThreads {
  private var parents: [String: Set<String>] = [:]
  private var children: [String: Set<String>] = [:]
  private var neighbours: [String: Set<String>] = [:]
  private var answers = Set<String>()
  private var citations: [String: Set<String>] = [:]

  init() {}

  init(map: AtlasMap, endpoints: [String: MapEntry]) {
    answers = Set(map.entries.lazy.filter { $0.kind == "turn" }.map(\.id))
    let boardEntries = map.entries.filter { $0.board?.parent != nil }
    if !boardEntries.isEmpty {
      let ids = Set(map.entries.map(\.id))
      for entry in boardEntries {
        guard let parent = entry.board?.parent, parent != entry.id, ids.contains(parent) else { continue }
        parents[entry.id, default: []].insert(parent)
        children[parent, default: []].insert(entry.id)
      }
    }
    for edge in map.edges + map.citationEdges {
      guard let (a, b) = edge.entrances(defaults: endpoints), a.id != b.id else { continue }
      neighbours[a.id, default: []].insert(b.id)
      neighbours[b.id, default: []].insert(a.id)
      if edge.citation { citations[b.id, default: []].insert(a.id) }
      if edge.history {
        parents[b.id, default: []].insert(a.id)
        children[a.id, default: []].insert(b.id)
      }
    }
  }

  private func walk(_ starting: Set<String>, through links: [String: Set<String>]) -> Set<String> {
    var seen = starting
    var pending = Array(starting)
    while let id = pending.popLast() {
      for next in links[id] ?? [] where seen.insert(next).inserted { pending.append(next) }
    }
    return seen
  }

  func ancestors(of id: String) -> Set<String> { walk([id], through: parents).subtracting([id]) }

  func descendants(of ids: Set<String>) -> Set<String> { walk(ids, through: children).subtracting(ids) }

  func hasChildren(_ id: String) -> Bool { children[id]?.isEmpty == false }

  func focus(_ id: String) -> Set<String> {
    let ancestors = ancestors(of: id)
    // A shared material is an upstream source. Following it back down would
    // pull in unrelated investigations that happen to quote the same version.
    let roots = ancestors.filter { answers.contains($0) || parents[$0]?.isEmpty == false }.union([id])
    var scope = roots.union(descendants(of: roots)).union(ancestors)
    for branch in Array(scope) {
      scope.formUnion(self.ancestors(of: branch))
      scope.formUnion(citations[branch] ?? [])
    }
    if scope.count == 1 { scope.formUnion(neighbours[id] ?? []) }
    return scope
  }

  func hidden(by collapsed: Set<String>) -> Set<String> {
    // Each folded node can itself be hidden by a folded ancestor.
    collapsed.reduce(into: Set<String>()) { $0.formUnion(descendants(of: [$1])) }
  }
}

enum QuickFollowUps {
  static let key = "canvas.quick-follow-ups"
  static let standard = [AtlasL10n.Canvas.展开说明, AtlasL10n.Canvas.举个例子, AtlasL10n.Canvas.通俗解释, AtlasL10n.Canvas.对比差异]
  static let recommended = standard + [AtlasL10n.Canvas.列出风险, AtlasL10n.Canvas.给个反例]
  static let limit = 10
  static func load(from defaults: UserDefaults) -> [String] { defaults.stringArray(forKey: key) ?? standard }
  static func save(_ words: [String], in defaults: UserDefaults) {
    var seen = Set<String>()
    let cleaned = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
      !$0.isEmpty && seen.insert($0).inserted
    }
    defaults.set(cleaned, forKey: key)
  }
  static func restore(in defaults: UserDefaults) { defaults.removeObject(forKey: key) }

  static func appending(_ word: String, to input: String) -> String {
    guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return word }
    return input + (input.last?.isWhitespace == true ? "" : "\n") + word
  }
}

struct CanvasFollowUpChips: View {
  let defaults: UserDefaults
  let insert: (String) -> Void
  @ViewState private var words: [String] = []
  @ViewState private var editing = false

  var body: some View {
    HStack(spacing: 5) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 5) {
          ForEach(words, id: \.self) { word in
            Button(word) { insert(word) }
              .buttonStyle(AtlasChipButtonStyle())
              .background(AtlasPalette.paperInset.opacity(0.7), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.75).allowsHitTesting(false) }
          }
        }
      }
      Button {
        editing = true
      } label: { Image(systemName: "plus") }
        .buttonStyle(AtlasChipButtonStyle())
        .accessibilityLabel(AtlasL10n.Canvas.编辑快捷追问)
        .help(AtlasL10n.Canvas.编辑快捷追问)
        .popover(isPresented: $editing, arrowEdge: .bottom) {
          QuickFollowUpEditor(words: words, cancel: { editing = false }) { updated in
            if updated == QuickFollowUps.standard {
              QuickFollowUps.restore(in: defaults)
            } else {
              QuickFollowUps.save(updated, in: defaults)
            }
            words = QuickFollowUps.load(from: defaults)
            editing = false
          }
        }
    }
    .onAppear { words = QuickFollowUps.load(from: defaults) }
  }
}

struct QuickFollowUpDraft {
  private(set) var words: [String]

  init(words: [String]) { self.words = words }

  var suggestions: [String] { QuickFollowUps.recommended.filter { !words.contains($0) } }
  var isFull: Bool { words.count >= QuickFollowUps.limit }

  func accepted(_ input: String, replacing original: String? = nil) -> String? {
    let word = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !word.isEmpty, !word.contains(where: \.isNewline),
      word == original || !words.contains(word) else { return nil }
    return word
  }

  mutating func add(_ input: String) -> Bool {
    guard !isFull, let word = accepted(input) else { return false }
    words.append(word)
    return true
  }

  mutating func rename(_ original: String, to input: String) -> Bool {
    guard let index = words.firstIndex(of: original),
      let word = accepted(input, replacing: original) else { return false }
    words[index] = word
    return true
  }

  mutating func move(_ word: String, by step: Int) {
    guard let index = words.firstIndex(of: word), words.indices.contains(index + step) else { return }
    words.swapAt(index, index + step)
  }

  mutating func remove(_ word: String) { words.removeAll { $0 == word } }
  mutating func restore() { words = QuickFollowUps.standard }
}

private struct QuickFollowUpEditor: View {
  @ViewState private var draft: QuickFollowUpDraft
  @ViewState private var newWord = ""
  @ViewState private var editingWord: String?
  @ViewState private var replacement = ""
  @FocusState private var renameFocused: Bool
  private let cancel: () -> Void
  private let save: ([String]) -> Void

  init(words: [String], cancel: @escaping () -> Void, save: @escaping ([String]) -> Void) {
    _draft = ViewState(wrappedValue: QuickFollowUpDraft(words: words))
    self.cancel = cancel
    self.save = save
  }

  private var validRename: Bool {
    editingWord == nil || draft.accepted(replacement, replacing: editingWord) != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSheetHeader(title: AtlasL10n.Canvas.快捷追问, icon: "sparkles") {
        AtlasStamp(title: "\(draft.words.count)/\(QuickFollowUps.limit)", ink: AtlasPalette.blueInk)
          .accessibilityLabel(AtlasL10n.Canvas.条快捷追问("\(draft.words.count)", "\(QuickFollowUps.limit)"))
      }
      HStack(spacing: 8) {
        AtlasTextField(AtlasL10n.Canvas.输入新的快捷追问, text: $newWord, accessibilityLabel: AtlasL10n.Canvas.快捷追问词条)
          .onSubmit(add)
          .disabled(draft.isFull)
        Button(AtlasL10n.Canvas.添加, action: add)
          .buttonStyle(PaperButton(primary: true, compact: true))
          .disabled(draft.isFull || draft.accepted(newWord) == nil)
      }
      if draft.words.isEmpty {
        Text(AtlasL10n.Canvas.还没有快捷追问).font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
          .frame(maxWidth: .infinity).padding(.vertical, 12)
      } else {
        ScrollView {
          VStack(spacing: 5) {
            ForEach(draft.words, id: \.self, content: row)
          }
          .padding(1)
        }
        .frame(height: CGFloat(min(draft.words.count, 5) * 40 + 2))
      }
      if !draft.isFull && !draft.suggestions.isEmpty {
        PaperRule()
        VStack(alignment: .leading, spacing: 7) {
          Text(AtlasL10n.Canvas.推荐词条).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AtlasPalette.umber)
          AtlasFlowLayout {
            ForEach(draft.suggestions, id: \.self) { word in
              AtlasPillOption(title: word, icon: "plus") { _ = draft.add(word) }
                .accessibilityLabel(AtlasL10n.Canvas.添加2("\(word)"))
            }
          }
        }
      }
      PaperRule()
      HStack {
        Button(AtlasL10n.Canvas.恢复默认) { editingWord = nil; draft.restore() }
          .buttonStyle(AtlasChipButtonStyle())
        Spacer()
        Button(AtlasL10n.Canvas.取消, action: cancel).buttonStyle(AtlasChipButtonStyle())
          .keyboardShortcut(.cancelAction)
        Button(AtlasL10n.Canvas.保存) {
          guard commitRename() else { return }
          save(draft.words)
        }
        .buttonStyle(PaperButton(primary: true, compact: true))
        .disabled(!validRename)
      }
    }
    .padding(14)
    .frame(width: 336)
    .background(AtlasPalette.paper)
  }

  private func row(_ word: String) -> some View {
    HStack(spacing: 6) {
      moveButton(word, step: -1, icon: "chevron.up", label: AtlasL10n.Canvas.上移)
        .disabled(word == draft.words.first)
      moveButton(word, step: 1, icon: "chevron.down", label: AtlasL10n.Canvas.下移)
        .disabled(word == draft.words.last)
      if editingWord == word {
        AtlasTextField(AtlasL10n.Canvas.编辑词条, text: $replacement, focus: $renameFocused)
          .onAppear { renameFocused = true }
          .onSubmit { _ = commitRename() }
        Button { _ = commitRename() } label: { Image(systemName: "checkmark") }
          .buttonStyle(AtlasIconButtonStyle())
          .accessibilityLabel(AtlasL10n.Canvas.确认修改)
          .disabled(!validRename)
        Button { editingWord = nil } label: { Image(systemName: "xmark") }
          .buttonStyle(AtlasIconButtonStyle())
          .accessibilityLabel(AtlasL10n.Canvas.取消修改)
      } else {
        Button {
          guard commitRename() else { return }
          replacement = word
          editingWord = word
        } label: {
          Text(word).frame(maxWidth: .infinity, alignment: .leading).truncationMode(.tail)
        }
        .buttonStyle(AtlasChipButtonStyle())
        .accessibilityLabel(AtlasL10n.Canvas.编辑("\(word)"))
        .help(word)
        Button { draft.remove(word) } label: { Image(systemName: "xmark") }
          .buttonStyle(AtlasIconButtonStyle(destructive: true))
          .accessibilityLabel(AtlasL10n.Canvas.删除("\(word)"))
          .help(AtlasL10n.Canvas.删除2)
      }
    }
    .padding(.horizontal, 6)
    .frame(height: 35)
    .background(AtlasPalette.paperInset.opacity(0.76), in: RoundedRectangle(cornerRadius: 8))
    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AtlasPalette.line.opacity(0.56), lineWidth: 0.75)
      .allowsHitTesting(false) }
  }

  private func moveButton(_ word: String, step: Int, icon: String, label: String) -> some View {
    Button { draft.move(word, by: step) } label: { Image(systemName: icon) }
      .buttonStyle(AtlasIconButtonStyle(size: 22))
      .accessibilityLabel(label + word)
      .help(label)
  }

  private func add() {
    if draft.add(newWord) { newWord = "" }
  }

  private func commitRename() -> Bool {
    guard let editingWord else { return true }
    guard draft.rename(editingWord, to: replacement) else { return false }
    self.editingWord = nil
    return true
  }
}
