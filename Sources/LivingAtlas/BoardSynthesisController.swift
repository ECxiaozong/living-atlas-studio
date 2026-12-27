import AtlasCore
import SwiftUI

/// Only the working card observes deltas. The board refreshes at creation and completion.
@MainActor final class BoardSynthesisController: ObservableObject {
  typealias Stream = (@escaping (String) async throws -> Void) async throws -> Void
  let cardID: String
  @Published private(set) var preview = ""
  private var task: Task<Void, Never>?

  private let sourceLinks: [String]

  init(cardID: String, crossBoardSources: [BoardSynthesisSource] = []) {
    self.cardID = cardID
    sourceLinks = crossBoardSources.map { BoardInlineMarkdown.wikiLink(title: $0.title, fallback: $0.cardID) }
  }

  static func canStream(profile: ProviderProfile, key: String?) -> Bool {
    !profile.requiresAPIKey || key?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
  }

  func cancel() { task?.cancel() }

  func start(store: AtlasStore, stream: @escaping Stream, finished: @escaping (String?) -> Void) {
    task = Task {
      let notice = await receive(store: store, stream: stream)
      task = nil
      finished(notice)
    }
  }

  func receive(store: AtlasStore, stream: Stream) async -> String? {
    guard let batch = try? store.synthesisBatchID(cardID: cardID) else { return AtlasL10n.Synthesis.offline }
    var output = ""
    var interrupted = false
    var last = Date.distantPast
    do {
      try Task.checkCancellation()
      try await stream { delta in
        try Task.checkCancellation()
        output += delta
        if Date().timeIntervalSince(last) >= 0.1 {
          last = Date()
          self.preview = output
        }
      }
    } catch { interrupted = true }
    var body = output.trimmingCharacters(in: .whitespacesAndNewlines)
    // The offline version was saved before the first network request.
    guard !body.isEmpty else { return AtlasL10n.Synthesis.offline }
    // Keep provenance on partial streams too. An empty stream leaves the offline mapping untouched.
    let missing = sourceLinks.filter { !body.contains($0) }
    if !missing.isEmpty { body += "\n\n" + missing.joined(separator: " · ") }
    do {
      try store.updateSynthesisCardBody(cardID: cardID, body: body, expectedBatchID: batch)
      return interrupted || Task.isCancelled ? AtlasL10n.Synthesis.partial : nil
    } catch { return error.localizedDescription }
  }
}

struct SynthesisPreview: View {
  @ObservedObject var controller: BoardSynthesisController
  let title: String
  let links: CardLinkPill?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Image(systemName: "sparkles").atlasWorkingBreath(active: true)
        Text(title).font(.headline).lineLimit(1)
        links
        Spacer()
        Button(action: controller.cancel) { Image(systemName: "stop.circle") }
          .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 5))
          .help(AtlasL10n.Synthesis.stop).accessibilityLabel(AtlasL10n.Synthesis.stop)
          .accessibilityIdentifier("board.synthesis.stop")
      }
      PaperRule()
      ScrollViewReader { reader in
        ScrollView {
          SynthesisLiveMarkdownView(markdown: controller.preview)
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(AtlasPalette.ink)
          Color.clear.frame(height: 1).id("end")
        }.onChange(of: controller.preview) { _, _ in reader.scrollTo("end") }
      }
    }
    .padding(12).foregroundStyle(AtlasPalette.umber).paperSheet(cornerRadius: 8, elevated: true)
  }
}

struct SynthesisLiveMarkdownView: View {
  let markdown: String

  enum Block: Equatable {
    case heading(Int, String), bullet(String), task(Bool, String), quote(String), rule, paragraph(String)

    init(_ line: Substring) {
      let text = line.trimmingCharacters(in: .whitespaces)
      let level = text.prefix { $0 == "#" }.count
      if (1...3).contains(level), text.dropFirst(level).first == " " {
        self = .heading(level, String(text.dropFirst(level + 1)))
      } else if text.count >= 3, let first = text.first, "-*_".contains(first), text.allSatisfy({ $0 == first }) {
        self = .rule
      } else if text.hasPrefix(">") {
        self = .quote(text.dropFirst().trimmingCharacters(in: .whitespaces))
      } else if ["- ", "* ", "+ "].contains(String(text.prefix(2))) {
        let rest = text.dropFirst(2)
        let marker = rest.prefix(4).lowercased()
        if marker == "[ ] " || marker == "[x] " { self = .task(marker == "[x] ", String(rest.dropFirst(4))) }
        else { self = .bullet(String(rest)) }
      } else { self = .paragraph(text) }
    }
  }

  var blocks: [Block] { markdown.split(whereSeparator: \.isNewline).map(Block.init) }

  var body: some View {
    let lines = blocks
    LazyVStack(alignment: .leading, spacing: 7) {
      ForEach(lines.indices, id: \.self) { index in
        block(lines[index]).fixedSize(horizontal: false, vertical: true)
      }
    }.lineSpacing(3).tint(AtlasPalette.blueInk)
  }

  @ViewBuilder private func block(_ line: Block) -> some View {
    switch line {
    case .heading(let level, let text):
      BoardInlineText(markdown: text, size: CGFloat(20 - level * 2), weight: .semibold, tone: .title,
        baseColor: AtlasPalette.ink).padding(.top, 4)
    case .rule: PaperRule()
    case .quote(let text):
      BoardInlineText(markdown: text, size: 13).padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(AtlasPalette.gold).frame(width: 2) }
    case .paragraph(let text): BoardInlineText(markdown: text, size: 13, baseColor: AtlasPalette.ink)
    case .task(let done, let text):
      HStack(alignment: .firstTextBaseline) {
        Image(systemName: done ? "checkmark.square" : "square").foregroundStyle(AtlasPalette.umber)
        BoardInlineText(markdown: text, size: 13, baseColor: AtlasPalette.ink)
      }
    case .bullet(let text):
      HStack(alignment: .firstTextBaseline) {
        Text(verbatim: "•").foregroundStyle(AtlasPalette.umber)
        BoardInlineText(markdown: text, size: 13, baseColor: AtlasPalette.ink)
      }
    }
  }
}

struct BoardSynthesisPrompt: Identifiable {
  let id = UUID()
  let sourceIDs: [String]
  var cardID: String?
  var initial: String?
}

struct BoardSynthesisPromptSheet: View {
  let prompt: BoardSynthesisPrompt
  let cancel: () -> Void
  let submit: (String) -> Void
  @ViewState private var question = ""
  @FocusState private var focused: Bool
  private var trimmed: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label(AtlasL10n.Synthesis.custom, systemImage: "text.bubble").font(.headline)
        Spacer()
        Text(AtlasL10n.Synthesis.sources(prompt.sourceIDs.count)).font(.caption.monospacedDigit())
          .foregroundStyle(AtlasPalette.umber).padding(.horizontal, 9).padding(.vertical, 4)
          .background(AtlasPalette.gold.opacity(0.13), in: Capsule(style: .circular))
      }
      TextField(AtlasL10n.Synthesis.placeholder, text: $question)
        .textFieldStyle(.plain).focused($focused).padding(10)
        .modifier(AtlasInputWell(border: (AtlasPalette.line.opacity(0.6), 0.8)))
        .accessibilityIdentifier("board.synthesis.customInput")
        .onSubmit { if !trimmed.isEmpty { submit(trimmed) } }
      HStack {
        Spacer()
        Button(AtlasL10n.Common.cancel, action: cancel).keyboardShortcut(.cancelAction)
          .buttonStyle(AtlasChipButtonStyle())
        Button(AtlasL10n.Synthesis.submit) { submit(trimmed) }
          .buttonStyle(PaperButton(primary: true, compact: true)).disabled(trimmed.isEmpty)
          .keyboardShortcut(.defaultAction)
      }
    }.padding(20).frame(width: 450).foregroundStyle(AtlasPalette.ink)
      .background(AtlasPalette.paper).tint(AtlasPalette.blueInk)
      .onAppear { question = prompt.initial ?? ""; focused = true }
  }
}

struct BoardResynthesisMenu: View {
  let cardID: String
  let meta: BoardSynthesisMeta
  let run: (BoardSynthesisIntent, String?) -> Void
  let ask: () -> Void

  @ViewBuilder var actions: some View {
    Button(AtlasL10n.Synthesis.rerun) { run(meta.intent, meta.customInstruction) }
    Divider()
    ForEach(BoardSynthesisIntent.allCases) { intent in
      Button(intent.label) { run(intent, nil) }
        .accessibilityIdentifier("card.synthesis.intent." + intent.rawValue)
    }
    Button(AtlasL10n.Synthesis.custom, action: ask)
  }

  var body: some View {
    Menu {
      actions
    } label: {
      Image(systemName: "sparkles").foregroundStyle(AtlasPalette.umber)
    }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasChipButtonStyle(horizontalPadding: 4))
      .help(AtlasL10n.Synthesis.again).accessibilityLabel(AtlasL10n.Synthesis.again)
      .accessibilityIdentifier("card.synthesis.resynthesize.\(cardID)")
  }
}

extension MapOverview {
  func askSelection() {
    guard selection.count >= 2 else { return }
    synthesisPrompt = .init(sourceIDs: selection)
  }

  func resynthesisMenu(_ entry: MapEntry, meta: BoardSynthesisMeta) -> BoardResynthesisMenu {
    BoardResynthesisMenu(cardID: entry.id, meta: meta, run: { intent, question in
      synthesize(intent, sourceIDs: meta.sourceIDs, question: question, replacing: entry.id)
    }, ask: {
      synthesisPrompt = .init(sourceIDs: meta.sourceIDs, cardID: entry.id, initial: meta.customInstruction)
    })
  }

  func synthesizeSelection(_ intent: BoardSynthesisIntent) {
    synthesize(intent, sourceIDs: selection)
  }

  func synthesize(_ intent: BoardSynthesisIntent, sourceIDs ids: [String],
                  question: String? = nil, replacing cardID: String? = nil, sourceCanvases: [String: String]? = nil) {
    guard ids.count >= 2 else { return }
    let chinese = !AtlasL10n.language.hasPrefix("en")
    do {
      let canvases = sourceCanvases ?? entries.first(where: { $0.id == cardID })?.board?.synthesisMeta?.sourceCanvases
      let sources: [BoardSynthesisSource]
      if let canvases {
        sources = try store.crossBoardSynthesisSources(pairs: ids.map { (canvases[$0] ?? store.canvasID, $0) })
      } else {
        sources = try store.synthesisSources(for: ids)
      }
      let fallback = BoardSynthesisBuilder.offlineMarkdown(sources: sources, intent: intent, customInstruction: question, isChinese: chinese)
      let entry: MapEntry
      if let cardID {
        entry = try store.resynthesizeCard(cardID: cardID, intent: intent, body: fallback, customInstruction: question)
      } else {
        let title = BoardSynthesisBuilder.title(intent: intent, customInstruction: question)
        entry = try store.createSynthesisCard(sourceIDs: ids, intent: intent, title: title, body: fallback,
          customInstruction: question, measuredHeights: answerHeights, sourceCanvases: canvases)
      }
      synthesis?.cancel()
      synthesis = nil
      update()
      if spotlightActive { resetSpotlight() }
      focusEntry(entry)
      focusLayout()
      let limited = ids.count > sources.count ? AtlasL10n.Synthesis.limited : nil
      guard let (profile, key) = try? s.assistantProvider(in: store),
        BoardSynthesisController.canStream(profile: profile, key: key) else {
        actionNotice = [AtlasL10n.Synthesis.offline, limited].compactMap { $0 }.joined(separator: " ")
        return
      }
      actionNotice = limited
      let controller = BoardSynthesisController(cardID: entry.id, crossBoardSources: canvases == nil ? [] : sources)
      synthesis = controller
      controller.start(store: store) { onText in
        let request = try BoardSynthesisBuilder.prepare(profile: profile, sources: sources,
          intent: intent, customInstruction: question, isChinese: chinese)
        try await profile.stream(prepared: request, key: key, onText: onText)
      } finished: { notice in
        guard synthesis === controller else { return }
        synthesis = nil
        update()
        if let notice { actionNotice = notice }
      }
    } catch { actionNotice = error.localizedDescription }
  }
}
