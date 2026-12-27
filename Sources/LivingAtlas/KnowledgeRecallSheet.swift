import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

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
        while Date() < date {
          try await Task.sleep(for: .seconds(max(0.05, date.timeIntervalSinceNow + 0.05)))
          try Task.checkCancellation()
        }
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
      unlockedBoardClozeCount = (try? store.boardClozePlacementIDs(unlockedOnly: true).count) ?? 0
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

  func lockCardsForRecall(_ ids: [String]) {
    guard !ids.isEmpty else { return }
    s.perform {
      let added = try store.lockCardsForRecall(placementIDs: ids)
      refreshRecall()
      if added > 0 {
        showUndoNotice("\(AtlasL10n.Lens.lock) +\(added)")
      }
    }
  }

  func lockAllBoardClozes() {
    s.perform {
      let added = try store.lockAllClozeCardsOnBoard()
      refreshRecall()
      if added > 0 {
        showUndoNotice("\(AtlasL10n.Lens.lock) +\(added)")
      } else {
        showUndoNotice(AtlasL10n.Lens.lockBoardClozesNone)
      }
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
        Image(systemName: "lock.fill")
          .font(.system(size: 9.5, weight: .semibold))
          .foregroundStyle(AtlasPalette.linkGold)
          .frame(width: 21, height: 21)
          .background(AtlasPalette.paper, in: Circle())
          .overlay {
            Circle().strokeBorder(AtlasPalette.gold.opacity(0.75), lineWidth: 1)
          }
          .shadow(color: AtlasPalette.shadowInk.opacity(0.14), radius: 3, y: 1.5)
      }
      .buttonStyle(.plain)
      .help(AtlasL10n.Lens.due)
      .accessibilityLabel(AtlasL10n.Lens.due)
      .accessibilityIdentifier("card.recall.due.\(entry.id)")
      .offset(x: -6, y: -6)
    }
  }

  func openLens(_ kind: Lens, startingAt placement: String? = nil) {
    guard allowsCardStudio, !quickCaptureOpen else { return }
    if lens == kind && placement == nil {
      closeLens()
      return
    }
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

  func skipCurrentRecallCard() {
    guard recallQueue.count > 1 else { return }
    let skipped = recallQueue.removeFirst()
    recallQueue.append(skipped)
    recallRevealed = false
  }

  func unlockCurrentRecallCard() {
    guard let card = recallQueue.first else { return }
    s.perform {
      try store.unlockRecallCard(id: card.id)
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
    if flags == [.command, .option] && event.canvasShortcut == "r" {
      if !event.isARepeat { openLens(.recall) }
      return true
    }
    if flags == [.command, .shift] && event.canvasShortcut == "g" {
      if !event.isARepeat { openLens(.graph) }
      return true
    }
    if flags == [.command, .option] && event.canvasShortcut == "b" {
      if !event.isARepeat { toggleTableKanban() }
      return true
    }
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
    if event.canvasShortcut == "s" {
      if !event.isARepeat { skipCurrentRecallCard() }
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
  @ViewState private var exportNotice: String?
  private var stats: RecallStats { board.recallStats }

  private var masteryRatio: Double {
    guard stats.total > 0 else { return 0 }
    return min(1, Double(stats.total - stats.dueNow) / Double(stats.total))
  }

  var body: some View {
    VStack(spacing: 18) {
      header
      PaperRule(opacity: 0.36)
      if let card = board.recallQueue.first {
        stage(card).id(card.id)
      } else {
        emptyState
      }
    }
    .environment(\.boardInlineLinkHandler, { url in
      board.closeLens()
      board.openBoardInlineLink(url)
    })
    .buttonStyle(AtlasChipButtonStyle())
    .padding(.horizontal, 28).padding(.vertical, 24)
    .foregroundStyle(AtlasPalette.ink)
    .background(AtlasPalette.paperInset)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
    }
    .task(id: exportNotice) {
      guard exportNotice != nil else { return }
      do { try await Task.sleep(for: .seconds(2.2)); exportNotice = nil } catch {}
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("recall.sheet")
  }

  private var header: some View {
    HStack(spacing: 14) {
      AtlasCompassEmblem(size: 34, icon: "lock.open.fill")
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 10) {
          Text(L.recall)
            .font(.system(size: 20, weight: .medium, design: .serif))
            .foregroundStyle(AtlasPalette.ink)
            .accessibilityAddTraits(.isHeader)
          Text(L.progress(stats.dueNow, stats.total))
            .font(.system(size: 11.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(AtlasPalette.linkGold)
            .padding(.horizontal, 9).padding(.vertical, 3.5)
            .background(AtlasPalette.gold.opacity(0.16), in: Capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.38), lineWidth: 0.75) }
        }
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule(style: .circular).fill(AtlasPalette.line.opacity(0.35))
            Capsule(style: .circular).fill(AtlasPalette.sage.opacity(0.85))
              .frame(width: max(0, proxy.size.width * masteryRatio))
          }
        }
        .frame(width: 180, height: 3.5)
      }
      Spacer()
      if let exportNotice {
        Label(exportNotice, systemImage: "checkmark.circle.fill")
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(AtlasPalette.sage)
          .padding(.horizontal, 9).padding(.vertical, 4)
          .background(AtlasPalette.sage.opacity(0.12), in: Capsule(style: .circular))
          .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.sage.opacity(0.32), lineWidth: 0.7) }
      }
      if board.unlockedBoardClozeCount > 0 {
        Button { board.lockAllBoardClozes() } label: {
          Label(L.lockBoardClozesCount(board.unlockedBoardClozeCount), systemImage: "lock.shield.fill")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(AtlasPalette.linkGold)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(AtlasPalette.gold.opacity(0.15), in: Capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.8) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("recall.lockBoardClozes")
        .help(L.lockBoardClozes)
      }
      Text(L.stats(stats.total, stats.mastered, stats.reviewedToday))
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(AtlasPalette.umber)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(AtlasPalette.paper.opacity(0.72), in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.5), lineWidth: 0.7) }
      if stats.total > 0 {
        Menu {
          Button { copyStudySheet() } label: {
            Label(L.exportMarkdown, systemImage: "doc.text")
          }
          Button { copyAnkiTSV() } label: {
            Label(L.exportAnkiCopy, systemImage: "rectangle.stack")
          }
          Divider()
          Button { saveAnkiTSVFile() } label: {
            Label(L.exportAnkiFile, systemImage: "square.and.arrow.down")
          }
        } label: {
          AtlasMenuPillLabel(title: L.exportDeck, icon: "square.and.arrow.up", compact: true)
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .buttonStyle(AtlasMenuButtonStyle(compact: true))
        .fixedSize()
        .accessibilityLabel(L.exportDeck)
        .accessibilityIdentifier("recall.exportMenu")
      }
      Button(action: board.closeLens) {
        Image(systemName: "xmark")
          .font(.system(size: 12, weight: .medium))
      }
      .accessibilityLabel(AtlasL10n.Canvas.关闭)
      .keyboardShortcut(.cancelAction)
    }
  }

  private func allDeckCards() -> [RecallCard] {
    (try? board.store.recallCards()) ?? board.recallQueue
  }

  private func copyStudySheet() {
    let cards = allDeckCards()
    let md = RecallDeckExporter.markdown(cards: cards, isChinese: !AtlasL10n.language.hasPrefix("en"))
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(md, forType: .string)
    exportNotice = L.exportCopied
  }

  private func copyAnkiTSV() {
    let cards = allDeckCards()
    let tsv = RecallDeckExporter.ankiTSV(cards: cards)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(tsv, forType: .string)
    exportNotice = L.exportCopied
  }

  private func saveAnkiTSVFile() {
    let cards = allDeckCards()
    let tsv = RecallDeckExporter.ankiTSV(cards: cards)
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.tabSeparatedText, .plainText]
    panel.nameFieldStringValue = "Living-Atlas-Recall-Deck.tsv"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try Data(tsv.utf8).write(to: url, options: .atomic)
      exportNotice = L.exportSaved
    } catch {}
  }

  private var emptyState: some View {
    VStack(spacing: 16) {
      ZStack {
        Circle()
          .fill(AtlasPalette.gold.opacity(0.14))
          .frame(width: 72, height: 72)
        Circle()
          .strokeBorder(AtlasPalette.gold.opacity(0.42), lineWidth: 1)
          .frame(width: 72, height: 72)
        Image(systemName: "checkmark.seal.fill")
          .font(.system(size: 32, weight: .medium))
          .foregroundStyle(AtlasPalette.linkGold)
      }
      Text(L.clear)
        .font(.system(size: 22, weight: .medium, design: .serif))
        .foregroundStyle(AtlasPalette.ink)
      Text(L.tip)
        .font(.system(size: 13.5))
        .foregroundStyle(AtlasPalette.umber)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
      if board.unlockedBoardClozeCount > 0 {
        Button { board.lockAllBoardClozes() } label: {
          Label(L.lockBoardClozesCount(board.unlockedBoardClozeCount), systemImage: "lock.shield.fill")
        }
        .buttonStyle(PaperButton(primary: true))
        .accessibilityIdentifier("recall.emptyLockBoardClozes")
        .padding(.top, 4)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func promptAttributed(_ prompt: String) -> AttributedString {
    let parts = prompt.components(separatedBy: "[…]")
    guard parts.count > 1 else {
      return BoardInlineAttributedCache.attributed(
        prompt,
        size: 22,
        baseWeight: .regular,
        tone: .title,
        colorKey: "recall.prompt",
        baseColor: AtlasPalette.ink,
        boldColor: AtlasPalette.ink
      )
    }
    var result = AttributedString()
    for (index, segment) in parts.enumerated() {
      if !segment.isEmpty {
        result.append(BoardInlineAttributedCache.attributed(
          segment,
          size: 22,
          baseWeight: .regular,
          tone: .title,
          colorKey: "recall.prompt",
          baseColor: AtlasPalette.ink,
          boldColor: AtlasPalette.ink
        ))
      }
      if index + 1 < parts.count {
        var blank = AttributedString("  [ … ]  ")
        blank.font = .system(size: 18, weight: .semibold, design: .serif)
        blank.foregroundColor = AtlasPalette.linkGold
        blank.backgroundColor = AtlasPalette.gold.opacity(0.24)
        result.append(blank)
      }
    }
    return result
  }

  private func ratingInk(_ rating: RecallRating) -> Color {
    switch rating {
    case .again: AtlasPalette.terracotta
    case .hard: AtlasPalette.ochre
    case .good: AtlasPalette.blueInk
    case .easy: AtlasPalette.sage
    }
  }

  private func ratingTitle(_ rating: RecallRating) -> String {
    switch rating {
    case .again: L.again
    case .hard: L.hard
    case .good: L.good
    case .easy: L.easy
    }
  }

  private func stage(_ card: RecallCard) -> some View {
    VStack(spacing: 20) {
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          HStack(spacing: 8) {
            Label(L.recall, systemImage: "lock.fill")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(AtlasPalette.linkGold)
              .padding(.horizontal, 8).padding(.vertical, 3)
              .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
            if let source = card.pdfExcerpt {
              Label(L.pdf(source.pageIndex + 1), systemImage: "doc.text")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AtlasPalette.blueInk)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(AtlasPalette.blueInk.opacity(0.10), in: Capsule(style: .circular))
            }
            Spacer()
            Text(L.remaining(board.recallQueue.count))
              .font(.system(size: 11, weight: .semibold).monospacedDigit())
              .foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 9)
              .padding(.vertical, 3)
              .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.7) }
              .accessibilityIdentifier("recall.remaining")
          }

          if !card.title.isEmpty && card.title != card.prompt {
            Text(verbatim: card.title)
              .font(.system(size: 13.5, weight: .semibold, design: .serif))
              .foregroundStyle(AtlasPalette.umber)
          }

          Text(promptAttributed(card.prompt))
            .lineSpacing(7)
            .fixedSize(horizontal: false, vertical: true)

          if board.recallRevealed {
            HStack(spacing: 10) {
              Capsule(style: .circular)
                .fill(AtlasPalette.gold.opacity(0.75))
                .frame(width: 24, height: 2)
              PaperRule(opacity: 0.4)
            }
            SynthesisLiveMarkdownView(markdown: card.answer)
              .textSelection(.enabled)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 36).padding(.vertical, 30)
      }
      .overlay(alignment: .top) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.88), AtlasPalette.gold.opacity(0.45)],
              startPoint: .leading,
              endPoint: .trailing
            )
          )
          .frame(height: 2.5)
      }
      .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
      .paperSheet(cornerRadius: 15, elevated: true)

      if board.recallRevealed {
        HStack(spacing: 12) {
          ForEach(RecallRating.allCases) { rating in
            let ink = ratingInk(rating)
            let isRecommended = rating == .good
            Button { board.rateRecall(rating) } label: {
              VStack(spacing: 5) {
                HStack(spacing: 6) {
                  Text(verbatim: "\(rating.shortcut)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isRecommended ? AtlasPalette.cream : ink)
                    .frame(width: 18, height: 18)
                    .background(
                      (isRecommended ? ink : ink.opacity(0.14)),
                      in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    )
                  Text(ratingTitle(rating))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(AtlasPalette.ink)
                }
                Text(RecallScheduler.previewIntervalLabel(
                  for: card,
                  rating: rating,
                  isChinese: !AtlasL10n.language.hasPrefix("en")
                ))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(AtlasPalette.umber)
              }
              .frame(minWidth: 108)
              .padding(.horizontal, 12).padding(.vertical, 10)
              .background(
                (isRecommended ? ink.opacity(0.11) : AtlasPalette.paper),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                  .strokeBorder(ink.opacity(isRecommended ? 0.58 : 0.28), lineWidth: isRecommended ? 1.25 : 0.85)
              }
              .shadow(color: AtlasPalette.shadowInk.opacity(0.06), radius: 3, y: 1.5)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recall.rate." + rating.rawValue)
          }
        }
      } else {
        Button { board.recallRevealed = true } label: {
          HStack(spacing: 10) {
            Text(L.reveal)
            Text(verbatim: "Space")
              .font(.system(size: 10.5, weight: .medium, design: .monospaced))
              .padding(.horizontal, 6).padding(.vertical, 2)
              .background(AtlasPalette.cream.opacity(0.18), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
          }
          .padding(.horizontal, 8)
        }
        .buttonStyle(PaperButton(primary: true))
        .accessibilityIdentifier("recall.reveal")
      }

      HStack(spacing: 10) {
        Button { board.openRecallSource() } label: {
          HStack(spacing: 6) {
            Image(systemName: "arrow.up.right.square")
              .font(.system(size: 11))
            Text(L.source)
            Text(verbatim: "⌘O")
              .font(.system(size: 10.5, design: .monospaced))
              .foregroundStyle(AtlasPalette.umber)
          }
        }
        .accessibilityIdentifier("recall.openSource")

        if let source = card.pdfExcerpt {
          Button { board.openRecallSource(pdf: true) } label: {
            Label(L.pdf(source.pageIndex + 1), systemImage: "doc.text.magnifyingglass")
          }
          .accessibilityIdentifier("recall.openPDF")
        }

        if board.recallQueue.count > 1 {
          Button { board.skipCurrentRecallCard() } label: {
            HStack(spacing: 5) {
              Image(systemName: "forward.end")
                .font(.system(size: 10.5))
              Text(L.skip)
              Text(verbatim: "S")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(AtlasPalette.umber)
            }
          }
          .accessibilityIdentifier("recall.skip")
        }

        Button { board.unlockCurrentRecallCard() } label: {
          Label(L.unlock, systemImage: "lock.open")
            .font(.system(size: 11.5))
        }
        .accessibilityIdentifier("recall.unlockCard")
      }
    }
    .frame(maxWidth: 800, maxHeight: .infinity)
  }
}
