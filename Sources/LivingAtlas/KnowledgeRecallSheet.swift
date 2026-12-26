import AtlasCore
import SwiftUI

extension MapOverview {
  @ViewBuilder var lensOverlay: some View {
    Group {
      switch lens {
      case .recall: KnowledgeRecallSheet(board: self)
      case .graph: AtlasGraphExplorerView(board: self)
      case nil: Color.clear.allowsHitTesting(false)
      }
    }
    .onChange(of: s.commandPalette) { _, open in if open { closeLens() } }
    .task(id: nextRecallDate) {
      guard let date = nextRecallDate else { return }
      do {
        try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
        try Task.checkCancellation()
        refreshRecall()
      } catch {}
    }
  }

  func refreshRecall(startingAt placement: String? = nil) {
    s.perform {
      let cards = try store.recallCards()
      let now = Date()
      let local = cards.filter { $0.canvasID == store.canvasID }
      lockedCardIDs = Set(local.map(\.placementID))
      dueRecallCardIDs = Set(local.filter { $0.dueAt <= now }.map(\.placementID))
      nextRecallDate = cards.lazy.map(\.dueAt).filter { $0 > now }.min()
      guard lens == .recall else { return }
      recallStats = RecallStats(cards: cards, asOf: now)
      var due = cards.filter { $0.dueAt <= now }.sorted { ($0.dueAt, $0.id) < ($1.dueAt, $1.id) }
      let first = placement.map { store.canvasID + ":" + $0 } ?? recallQueue.first?.id
      if let index = due.firstIndex(where: { $0.id == first }) {
        let chosen = due.remove(at: index)
        due.insert(chosen, at: 0)
      }
      if due.first?.id != recallQueue.first?.id { recallRevealed = false }
      recallQueue = due
    }
  }

  func toggleRecall(_ entry: MapEntry) {
    s.perform {
      if lockedCardIDs.contains(entry.id) {
        try store.unlockRecallCard(id: store.canvasID + ":" + entry.id)
      } else {
        try store.lockCardForRecall(placementID: entry.id)
      }
      refreshRecall()
    }
  }

  func recallAction(_ entry: MapEntry) -> some View {
    Button(lockedCardIDs.contains(entry.id) ? AtlasL10n.Lens.unlock : AtlasL10n.Lens.lock) {
      toggleRecall(entry)
    }.disabled(!allowsCardStudio)
  }

  @ViewBuilder func recallBadge(_ entry: MapEntry) -> some View {
    if dueRecallCardIDs.contains(entry.id), allowsCardStudio {
      Button { openLens(.recall, startingAt: entry.id) } label: {
        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(AtlasPalette.linkGold)
          .frame(width: 19, height: 19).background(AtlasPalette.paper, in: Circle())
      }
      .buttonStyle(.plain).help(AtlasL10n.Lens.due).accessibilityLabel(AtlasL10n.Lens.due)
      .accessibilityIdentifier("card.recall.due.\(entry.id)").padding(4)
    }
  }

  func openLens(_ kind: Lens, startingAt placement: String? = nil) {
    guard allowsCardStudio, !quickCaptureOpen else { return }
    s.commandPalette = false
    tableKanbanOpen = false
    closeSpotlight()
    clearNeighborhood()
    closeReviewBubble()
    cardRelationsEntry = nil
    lens = kind
    recallRevealed = false
    if kind == .recall { refreshRecall(startingAt: placement) }
    focusLayout()
  }

  func closeLens() {
    guard lens != nil else { return }
    lens = nil
    recallQueue = []
    recallRevealed = false
    focusLayout()
  }

  func rateRecall(_ rating: RecallRating) {
    guard recallRevealed, let card = recallQueue.first else { return }
    s.perform {
      try store.submitRecallRating(cardID: card.id, rating: rating)
      recallRevealed = false
      refreshRecall()
    }
  }

  func openRecallSource(pdf: Bool = false) {
    guard let card = recallQueue.first else { return }
    closeLens()
    if pdf, let source = card.pdfExcerpt {
      if card.canvasID == store.canvasID { openRecallPDF(card.placementID, source) }
      else { s.perform { try s.switchCanvas(card.canvasID, jump: .excerpt(card.placementID, source)) } }
    } else { openGraphCard(card.canvasID, card.placementID) }
  }

  func handleLensShortcut(_ event: NSEvent) -> Bool {
    guard lens != nil, event.window?.attachedSheet == nil,
      (event.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return false }
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if event.keyCode == 53 && flags.isEmpty { closeLens(); return true }
    guard lens == .recall else { return false }
    if flags == .command && event.canvasShortcut == "o" {
      if !event.isARepeat { openRecallSource() }
      return true
    }
    guard flags.isEmpty else { return false }
    if event.keyCode == 49 {
      if !event.isARepeat && !recallQueue.isEmpty { recallRevealed = true }
      return true
    }
    if let rating = RecallRating.allCases.first(where: { String($0.shortcut) == event.canvasShortcut }) {
      if !event.isARepeat { rateRecall(rating) }
      return true
    }
    return false
  }
}

struct KnowledgeRecallSheet: View {
  typealias L = AtlasL10n.Lens
  let board: MapOverview
  private var stats: RecallStats { board.recallStats }

  var body: some View {
    VStack(spacing: 22) {
      HStack(spacing: 14) {
        Label(L.recall, systemImage: "lock").font(.title3.bold())
        Text(L.progress(stats.dueNow, stats.total)).padding(.horizontal, 10).padding(.vertical, 5)
          .background(AtlasPalette.gold.opacity(0.2), in: Capsule())
        Spacer()
        Text(L.stats(stats.total, stats.mastered, stats.reviewedToday)).foregroundStyle(AtlasPalette.umber)
        Button(action: board.closeLens) { Image(systemName: "xmark") }
          .accessibilityLabel(AtlasL10n.Canvas.关闭).keyboardShortcut(.cancelAction)
      }
      PaperRule()
      if let card = board.recallQueue.first {
        stage(card).id(card.id)
      } else {
        VStack(spacing: 14) {
          Image(systemName: "checkmark.seal").font(.largeTitle).foregroundStyle(AtlasPalette.linkGold)
          Text(L.clear).font(.title2)
          Text(L.tip).foregroundStyle(AtlasPalette.umber).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .environment(\.boardInlineLinkHandler, { url in
      board.closeLens()
      board.openBoardInlineLink(url)
    })
    .buttonStyle(AtlasChipButtonStyle()).padding(26)
    .foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paperInset)
    .accessibilityElement(children: .contain).accessibilityIdentifier("recall.sheet")
  }

  private func stage(_ card: RecallCard) -> some View {
    VStack(spacing: 20) {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          Text(verbatim: card.prompt).font(.system(size: 24, design: .serif)).lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
          if board.recallRevealed {
            PaperRule()
            SynthesisLiveMarkdownView(markdown: card.answer).textSelection(.enabled)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(32)
      }.paperSheet(cornerRadius: 14, elevated: true)
      if board.recallRevealed {
        HStack(spacing: 12) {
          ForEach(RecallRating.allCases) { rating in
            Button { board.rateRecall(rating) } label: {
              VStack(spacing: 4) {
                Text(verbatim: "\(rating.shortcut)  " + [L.again, L.hard, L.good, L.easy][rating.shortcut - 1])
                  .font(.headline)
                Text(RecallScheduler.previewIntervalLabel(for: card, rating: rating,
                  isChinese: !AtlasL10n.language.hasPrefix("en"))).font(.caption)
              }.frame(minWidth: 80)
            }
            .buttonStyle(AtlasChipButtonStyle(emphasized: rating == .good))
            .accessibilityIdentifier("recall.rate." + rating.rawValue)
          }
        }
      } else {
        Button(L.reveal) { board.recallRevealed = true }
          .buttonStyle(PaperButton(primary: true)).accessibilityIdentifier("recall.reveal")
      }
      HStack {
        Button(L.source + "  ⌘O") { board.openRecallSource() }
          .accessibilityIdentifier("recall.openSource")
        if let source = card.pdfExcerpt {
          Button(L.pdf(source.pageIndex + 1)) { board.openRecallSource(pdf: true) }
            .accessibilityIdentifier("recall.openPDF")
        }
      }
    }.frame(maxWidth: 780, maxHeight: .infinity)
  }
}
