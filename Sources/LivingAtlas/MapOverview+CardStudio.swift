import AtlasCore
import SwiftUI

extension MapOverview {
  var quickCaptureOpen: Bool { quickCaptureID != nil }

  var allowsCardStudio: Bool {
    isVisible && !presentationMode.wrappedValue && boardTour == nil && canvasDiffPreview == nil
  }

  func inspectCardLinksAction(_ entry: MapEntry) -> some View {
    Button(AtlasL10n.CardLinks.inspect()) { openCardLinks(entry) }
      .disabled(!allowsCardStudio)
  }

  func openCardLinks(_ entry: MapEntry) {
    guard allowsCardStudio, !quickCaptureOpen else { return }
    closeReviewBubble()
    selection = [entry.id]
    selectedRegions.removeAll()
    cardRelationsEntry = entry
  }

  var cardRelationsAnchor: some View {
    Color.clear.frame(width: 1, height: 1)
      .padding(.trailing, 22)
      .padding(.top, 7)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .popover(item: $cardRelationsEntry, arrowEdge: .top) { card in
        CardRelationsPopover(card: card, title: title(card),
          candidates: entries.filter { $0.target != card.target }.map {
            .init(id: $0.id, title: title($0), region: $0.regionID.flatMap { regionTree.regions[$0]?.title })
          },
          load: { try store.cardGraphSummary(cardID: card.id) },
          convert: { mention in
            try store.linkUnlinkedMention(mention: mention, targetTitle: mention.targetTitle)
            update()
          },
          connect: { target, relation in
            try store.connectCards(fromCardID: card.id, toCardID: target, relation: relation)
            update()
          },
          remove: { id in
            try store.disconnectCardLink(linkID: id)
            update()
          },
          open: { id in
            cardRelationsEntry = nil
            focusStudioCard(id)
          },
          jump: openGraphCard, close: { cardRelationsEntry = nil },
          onFocusNeighborhood: { focusNeighborhood(card.id) },
          isRecallLocked: lockedCardIDs.contains(card.id),
          onToggleRecall: { toggleRecall(card) })
          .accessibilityIdentifier("card.links.panel." + card.id)
          .onDisappear(perform: focusLayout)
      }
  }

  func openGraphCard(_ canvasID: String, _ cardID: String) {
    cardRelationsEntry = nil
    if canvasID == store.canvasID { focusStudioCard(cardID) }
    else { s.perform { try s.switchCanvas(canvasID, jump: .entry(cardID)) } }
  }

  func openQuickCapture() {
    guard allowsCardStudio, !quickCaptureOpen else { return }
    tableKanbanOpen = false
    closeLens()
    cardRelationsEntry = nil
    closeReviewBubble()
    s.commandPalette = false
    withAnimation(AtlasMotion.surface(reduceMotion)) { quickCaptureID = UUID() }
  }

  var quickCaptureOverlay: some View {
    ZStack {
      if let quickCaptureID {
        AtlasPalette.shadowInk.opacity(0.24)
          .contentShape(Rectangle())
          .accessibilityHidden(true)
        quickCaptureSheet
          .id(quickCaptureID)
          .padding(16)
          .transition(AtlasMotion.surfaceTransition(reduceMotion))
      }
    }
    .onChange(of: s.quickCaptureRequest) { _, _ in if isVisible { openQuickCapture() } }
  }

  private var quickCaptureSheet: some View {
    let selected = selectedRegions.count == 1 ? selectedRegions.first : nil
    let region = selected ?? (chosen.count == 1 && selectedRegions.isEmpty ? chosen.first?.regionID : nil)
    return QuickCaptureCardSheet(regions: regions, defaultRegionID: region, inbox: s.inbox, close: closeQuickCapture) {
      title, body, status, region, attachments, lockForRecall in
      let center = worldPoint(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
      let tags = GlobalInboxTags.extract(from: body)
      if attachments.isEmpty && tags.isEmpty {
        let entry = try store.quickCaptureCard(title: title, body: body, status: status, regionID: region, at: center)
        update()
        if lockForRecall { lockCardsForRecall([entry.id]) }
        focusStudioCard(entry.id)
        return
      }
      let images = try attachments.map { (try BoardImage.decode($0.data), $0.ocr) }
      let entries = try store.captureInboxCards(title: title, body: body, tags: tags, images: images,
        status: status, regionID: region, at: center)
      update()
      if lockForRecall, let first = entries.first { lockCardsForRecall([first.id]) }
      if let first = entries.first { focusStudioCard(first.id) }
      for (entry, image) in zip(entries, images) { recognizeBoardImage(entry, supplied: image.0) }
    }
  }

  func closeQuickCapture() {
    withAnimation(AtlasMotion.surface(reduceMotion)) { quickCaptureID = nil }
    focusLayout()
  }

  func focusStudioCard(_ id: String) {
    guard let entry = entries.first(where: { $0.id == id }) else { return }
    if spotlightActive && !spotlightMatches.contains(id) { resetSpotlight() }
    if regionTree.collapsedOwner(of: entry.regionID) != nil { revealAncestors(of: entry.regionID) }
    focusEntry(entries.first { $0.id == id } ?? entry)
  }
}
