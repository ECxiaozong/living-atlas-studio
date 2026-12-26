import AtlasCore
import SwiftUI

/// Only the working card observes deltas. The board refreshes at creation and completion.
@MainActor final class BoardSynthesisController: ObservableObject {
  typealias Stream = (@escaping (String) async throws -> Void) async throws -> Void
  let cardID: String
  @Published private(set) var preview = ""
  private var task: Task<Void, Never>?

  init(cardID: String) { self.cardID = cardID }

  func cancel() { task?.cancel() }

  func start(store: AtlasStore, stream: @escaping Stream, finished: @escaping (String?) -> Void) {
    task = Task {
      let notice = await receive(store: store, stream: stream)
      task = nil
      finished(notice)
    }
  }

  func receive(store: AtlasStore, stream: Stream) async -> String? {
    var output = ""
    var interrupted = false
    var last = Date.distantPast
    do {
      try Task.checkCancellation()
      try await stream { delta in
        try Task.checkCancellation()
        output += delta
        if Date().timeIntervalSince(last) >= 0.08 {
          last = Date()
          self.preview = output
        }
      }
    } catch { interrupted = true }
    let body = output.trimmingCharacters(in: .whitespacesAndNewlines)
    // The offline version was saved before the first network request.
    guard !body.isEmpty else { return AtlasL10n.Synthesis.offline }
    do {
      try store.updateSynthesisCardBody(cardID: cardID, body: body)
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
          Text(verbatim: controller.preview).font(.system(size: 13)).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(AtlasPalette.ink)
          Color.clear.frame(height: 1).id("end")
        }.onChange(of: controller.preview) { _, _ in reader.scrollTo("end") }
      }
    }
    .padding(12).foregroundStyle(AtlasPalette.umber).paperSheet(cornerRadius: 8, elevated: true)
  }
}

extension MapOverview {
  func synthesizeSelection(_ intent: BoardSynthesisIntent) {
    guard selection.count >= 2 else { return }
    let ids = selection
    let chinese = !AtlasL10n.language.hasPrefix("en")
    do {
      let sources = try store.synthesisSources(for: ids)
      let fallback = BoardSynthesisBuilder.offlineMarkdown(sources: sources, intent: intent, isChinese: chinese)
      let entry = try store.createSynthesisCard(sourceIDs: ids, intent: intent, title: intent.label, body: fallback,
        measuredHeights: answerHeights)
      synthesis?.cancel()
      synthesis = nil
      update()
      if spotlightActive { resetSpotlight() }
      focusEntry(entry)
      focusLayout()
      let limited = ids.count > sources.count ? AtlasL10n.Synthesis.limited : nil
      guard let (profile, key) = try? s.assistantProvider(in: store),
        !profile.usesAPIKey || key?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
        actionNotice = [AtlasL10n.Synthesis.offline, limited].compactMap { $0 }.joined(separator: " ")
        return
      }
      actionNotice = limited
      let controller = BoardSynthesisController(cardID: entry.id)
      synthesis = controller
      controller.start(store: store) { onText in
        let request = try BoardSynthesisBuilder.prepare(profile: profile, sources: sources,
          intent: intent, isChinese: chinese)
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
