import AppKit
import AtlasCore
import SwiftUI

extension BoardReviewSnapshot {
  var statusPills: [(preset: BoardSpotlightFilter.Preset, count: Int)] {
    BoardSpotlightFilter.Preset.allCases.compactMap { preset in
      guard let status = preset.lifecycleStatus, let count = statusCounts[status], count > 0 else { return nil }
      return (preset, count)
    }
  }

  func count(for filter: ReviewFilter) -> Int {
    switch filter {
    case .all: marks.count
    case .pending: report.unresolvedMarks.count
    case .resolved: marks.count - report.unresolvedMarks.count
    }
  }

  var showsReviewFilter: Bool { count(for: .pending) > 0 && count(for: .resolved) > 0 }
  var showsCopyOpenReviews: Bool { count(for: .pending) > 0 }
  var showsCopyHealthChecklist: Bool { !report.findings.isEmpty }

  func copyOpenReviews(language: String = AtlasL10n.language, using copy: (String) -> Bool) -> Bool {
    guard showsCopyOpenReviews else { return false }
    let markdown = BoardReviewHub.openReviewsMarkdown(boardTitle: report.title, marks: marks, language: language)
    return copy(markdown)
  }

  func copyHealthChecklist(language: String = AtlasL10n.language, using copy: (String) -> Bool) -> Bool {
    guard showsCopyHealthChecklist else { return false }
    return copy(BoardReviewHub.healthChecklistMarkdown(boardTitle: report.title, report: report, language: language))
  }

  func effectiveFilter(_ selected: ReviewFilter) -> ReviewFilter { showsReviewFilter ? selected : .all }

  func visibleMarks(for selected: ReviewFilter) -> [BoardReviewMark] {
    switch effectiveFilter(selected) {
    case .all: marks
    case .pending: report.unresolvedMarks
    case .resolved: marks.filter(\.resolved)
    }
  }
}

private extension BoardHealthFinding {
  var healthDetails: [String] {
    [title, otherCard?.title, file ?? pluginID].compactMap { $0 }
  }
}

struct BoardReviewHub: View {
  enum Tab: CaseIterable {
    case decisions, reviews, health

    var title: String {
      switch self {
      case .decisions: CoreL10n.ReviewSummary.decisions
      case .reviews: AtlasL10n.ReviewHub.reviews
      case .health: CoreL10n.ReviewSummary.health
      }
    }
  }

  static let shortcutKey: KeyEquivalent = "r"
  static let shortcutModifiers: EventModifiers = [.shift, .command]
  static let shortcutLabel = "⇧⌘R"

  nonisolated static func openReviewsMarkdown(boardTitle: String, marks: [BoardReviewMark], language: String) -> String {
    BoardReviewSummaryMarkdown.openReviewsMarkdown(boardTitle: boardTitle, marks: marks, language: language)
  }

  nonisolated static func healthChecklistMarkdown(boardTitle: String, report: BoardHealthReport, language: String) -> String {
    BoardReviewSummaryMarkdown.healthChecklistMarkdown(boardTitle: boardTitle, report: report, language: language)
  }

  let store: AtlasStore
  let revision: UUID
  let close: () -> Void
  let spotlight: (BoardSpotlightFilter.Preset) -> Void
  let locate: (BoardHealthFinding.Target.Kind, String) -> Void
  let openMark: (BoardReviewMark) -> Void
  let openSticker: (CGRect) -> Void
  let finalize: (String) -> Void
  let resolve: (BoardReviewMark) -> Void

  @ViewState var tab = Tab.decisions
  @ViewState var snapshot: BoardReviewSnapshot?
  @ViewState private var reviewFilter = ReviewFilter.all
  private enum CopyAction { case summary, openReviews, healthChecklist }
  @ViewState private var copied: CopyAction?
  @ViewState private var copyReset: Task<Void, Never>?
  @ViewState private var loadFailed = false
  @ViewState private var retry = UUID()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
      header
      if let snapshot {
        atAGlance(snapshot)
        PaperRule(opacity: 0.55, thickness: 0.8)
      }
      tabs
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      PaperRule(opacity: 0.55, thickness: 0.8)
      if loadFailed {
        VStack(alignment: .leading, spacing: 10) {
          status(AtlasL10n.ReviewHub.loadFailed, icon: "exclamationmark.circle", tint: AtlasPalette.terracotta)
          Button(AtlasL10n.Canvas.重试) { retry = UUID() }
            .buttonStyle(PaperButton(compact: true))
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .topLeading)
      } else if let snapshot {
        let report = snapshot.report
        tabActions(snapshot)
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 7) {
            switch tab {
            case .decisions: decisions(report)
            case .reviews: reviews(snapshot)
            case .health: health(report)
            }
          }
          .padding(.horizontal, 14)
          .padding(.top, 14)
          .padding(.bottom, 14)
        }
        .id(tab)
      } else {
        status(AtlasL10n.ReviewHub.loading, icon: "clock", tint: AtlasPalette.umber)
          .padding(14)
          .frame(maxHeight: .infinity, alignment: .topLeading)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .foregroundStyle(AtlasPalette.ink)
    .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 14))
    .clipShape(RoundedRectangle(cornerRadius: 14))
    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
    .compositingGroup()
    .shadow(color: AtlasPalette.shadowInk.opacity(0.19), radius: 16, x: -3, y: 6)
    .accessibilityIdentifier("board.review.hub")
    .onDisappear {
      copyReset?.cancel()
      copied = nil
    }
    .task(id: [revision, retry]) {
      loadFailed = false
      do {
        let updated = try await Task.detached(priority: .userInitiated) { [store] in
          try BoardDoctor.reviewSnapshot(store)
        }.value
        if !Task.isCancelled {
          reviewFilter = updated.effectiveFilter(reviewFilter)
          snapshot = updated
        }
      } catch {
        if !Task.isCancelled {
          snapshot = nil
          loadFailed = true
        }
      }
    }
  }

  private var header: some View {
    let copiedSummary = copied == .summary
    return HStack(spacing: 10) {
      AtlasCompassEmblem(size: 28, icon: "checklist")
      Text(AtlasL10n.ReviewHub.title)
        .font(.system(size: 17, weight: .semibold, design: .serif))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 4)
      Button(action: copySummary) {
        headerIcon(copiedSummary ? "checkmark" : "doc.on.clipboard",
                   tint: copiedSummary ? AtlasPalette.sage : AtlasPalette.umber)
      }
      .buttonStyle(.plain)
      .disabled(snapshot == nil)
      .opacity(snapshot == nil ? 0.45 : 1)
      .help(copiedSummary ? AtlasL10n.ReviewHub.copiedSummary : AtlasL10n.ReviewHub.copySummary)
      .accessibilityLabel(copiedSummary ? AtlasL10n.ReviewHub.copiedSummary : AtlasL10n.ReviewHub.copySummary)
      Button(action: close) {
        headerIcon("xmark", tint: AtlasPalette.umber)
      }
      .buttonStyle(.plain)
      .keyboardShortcut(.cancelAction)
      .help(AtlasL10n.Board.关闭)
      .accessibilityLabel(AtlasL10n.Board.关闭)
    }
    .padding(.horizontal, 15)
    .padding(.vertical, 9)
    .background(AtlasPalette.paperHeader)
  }

  private func headerIcon(_ symbol: String, tint: Color) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(tint)
      .frame(width: 30, height: 30)
      .background(AtlasPalette.paper, in: Circle())
      .overlay { Circle().strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
      .contentShape(Circle())
  }

  private func copySummary() {
    guard let report = snapshot?.report, copyToPasteboard(BoardReviewSummaryMarkdown.render(report)) else { return }
    showCopied(.summary)
  }

  private func copyToPasteboard(_ text: String) -> Bool {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    return pasteboard.setString(text, forType: .string)
  }

  private func showCopied(_ action: CopyAction) {
    copyReset?.cancel()
    copied = action
    copyReset = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1600))
      if !Task.isCancelled { copied = nil }
    }
  }

  private var tabs: some View {
    HStack(spacing: 4) {
      ForEach(Tab.allCases, id: \.self) { choice in
        Button { tab = choice } label: {
          Text(choice.title)
            .font(.system(size: 12, weight: tab == choice ? .semibold : .medium))
            .foregroundStyle(tab == choice ? AtlasPalette.blueInk : AtlasPalette.umber)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(tab == choice ? AtlasPalette.paper : AtlasPalette.paperInset,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == choice ? .isSelected : [])
      }
    }
    .padding(4)
    .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 9))
  }

  private func atAGlance(_ snapshot: BoardReviewSnapshot) -> some View {
    let pills = snapshot.statusPills
    let reading = snapshot.readingStats.summary()
    return VStack(alignment: .leading, spacing: 9) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) {
          boardTotals(snapshot)
          Spacer(minLength: 0)
          if !reading.isEmpty { Text(reading).foregroundStyle(AtlasPalette.umber) }
        }
        VStack(alignment: .leading, spacing: 4) {
          boardTotals(snapshot)
          if !reading.isEmpty { Text(reading).foregroundStyle(AtlasPalette.umber) }
        }
      }
      .font(.callout).monospacedDigit()
      if !pills.isEmpty {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 6) { statusButtons(pills) }
          ScrollView(.horizontal) { HStack(spacing: 6) { statusButtons(pills) } }
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(AtlasL10n.ReviewHub.atAGlance)
  }

  private func boardTotals(_ snapshot: BoardReviewSnapshot) -> some View {
    Text(AtlasL10n.ReviewHub.totals(snapshot.report.statusCounts.total, snapshot.regionCount))
      .fontWeight(.medium)
  }

  private func pillTint(_ preset: BoardSpotlightFilter.Preset) -> Color {
    switch preset {
    case .pending: AtlasPalette.ochre
    case .risk, .unresolved: AtlasPalette.terracotta
    case .finalized: AtlasPalette.sage
    case .core: AtlasPalette.blueInk
    case .cut: AtlasPalette.umber
    case .all: AtlasPalette.umber
    }
  }

  @ViewBuilder private func statusButtons(_ pills: [(preset: BoardSpotlightFilter.Preset, count: Int)]) -> some View {
    ForEach(pills, id: \.preset) { pill in
      let tint = pillTint(pill.preset)
      Button { spotlight(pill.preset) } label: {
        HStack(spacing: 5) {
          Circle().fill(tint).frame(width: 6, height: 6)
          Text("\(pill.preset.label) \(pill.count.formatted())")
            .font(.caption.weight(.medium)).monospacedDigit()
            .foregroundStyle(AtlasPalette.ink)
        }
        .fixedSize().padding(.horizontal, 9).padding(.vertical, 4)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 99, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 99, style: .continuous).strokeBorder(tint.opacity(0.32), lineWidth: 0.75) }
        .contentShape(RoundedRectangle(cornerRadius: 99, style: .continuous))
      }
      .buttonStyle(.plain)
      .help(AtlasL10n.ReviewHub.showInSpotlight(pill.preset.label))
    }
  }

  private func reviewActions(_ snapshot: BoardReviewSnapshot) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        if snapshot.showsReviewFilter { filterBar(snapshot).fixedSize() }
        Spacer(minLength: 0)
        copyOpenReviewsButton(snapshot)
      }
      VStack(alignment: .leading, spacing: 8) {
        if snapshot.showsReviewFilter { filterBar(snapshot) }
        copyOpenReviewsButton(snapshot).frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
  }

  @ViewBuilder private func tabActions(_ snapshot: BoardReviewSnapshot) -> some View {
    if tab == .reviews && snapshot.showsCopyOpenReviews {
      reviewActions(snapshot)
        .padding(.horizontal, 14)
        .padding(.top, 12)
    } else if tab == .health && snapshot.showsCopyHealthChecklist {
      copyChecklistButton(.healthChecklist, title: AtlasL10n.ReviewHub.copyHealthChecklist,
        confirmation: AtlasL10n.ReviewHub.copiedHealthChecklist, identifier: "board.review.copyHealthChecklist") {
        snapshot.copyHealthChecklist(using: copyToPasteboard)
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
      .padding(.horizontal, 14)
      .padding(.top, 12)
    }
  }

  private func copyOpenReviewsButton(_ snapshot: BoardReviewSnapshot) -> some View {
    copyChecklistButton(.openReviews, title: AtlasL10n.ReviewHub.copyOpenReviews,
      confirmation: AtlasL10n.ReviewHub.copiedOpenReviews, identifier: "board.review.copyOpenReviews") {
      snapshot.copyOpenReviews(using: copyToPasteboard)
    }
  }

  private func copyChecklistButton(_ action: CopyAction, title: String, confirmation: String,
                                   identifier: String, copy: @escaping () -> Bool) -> some View {
    let confirmed = copied == action
    let shape = RoundedRectangle(cornerRadius: 6)
    return Button {
      if copy() { showCopied(action) }
    } label: {
      ZStack {
        Text(title).opacity(confirmed ? 0 : 1)
        Text(confirmation).opacity(confirmed ? 1 : 0)
      }
      .font(.caption.weight(.medium))
      .foregroundStyle(confirmed ? AtlasPalette.umber : AtlasPalette.ink)
      .fixedSize()
      .padding(.horizontal, 10)
      .frame(minHeight: 26)
      .background(AtlasPalette.paper, in: shape)
      .overlay { shape.strokeBorder(AtlasPalette.line, lineWidth: 1) }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(confirmed ? confirmation : title)
    .accessibilityIdentifier(identifier)
  }

  private func filterBar(_ snapshot: BoardReviewSnapshot) -> some View {
    HStack(spacing: 2) {
      ForEach([ReviewFilter.all, .pending, .resolved], id: \.self) { choice in
        let selected = choice == reviewFilter
        let label = choice == .pending ? AtlasL10n.ReviewHub.openMarks : choice.label
        Button { reviewFilter = choice } label: {
          Text("\(label) \(snapshot.count(for: choice).formatted())")
            .font(.caption.weight(selected ? .semibold : .regular)).monospacedDigit()
            .foregroundStyle(selected ? AtlasPalette.ink : AtlasPalette.umber)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background { if selected { Capsule(style: .circular).fill(AtlasPalette.paper) } }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(3)
    .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
    .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
  }

  @ViewBuilder private func decisions(_ report: BoardHealthReport) -> some View {
    if report.pendingAndRiskCards.isEmpty {
      status(CoreL10n.ReviewSummary.noDecisions, icon: "checkmark.circle", tint: AtlasPalette.sage)
    }
    ForEach(report.pendingAndRiskCards) { card in
      let risk = card.tags.contains { $0.name == "风险" }
      let finalized = card.tags.contains { BoardTag.finalizedStatuses.contains($0.name) }
      let detail = ([card.regionTitle].compactMap { $0 } + card.decisionTags.map(\.displayName)).joined(separator: " · ")
      row(icon: risk ? "exclamationmark.circle" : "circle.dotted", tint: risk ? AtlasPalette.terracotta : AtlasPalette.ochre,
          title: card.title, detail: detail, locate: { locate(.card, card.id) }) {
        if !finalized {
          Button(AtlasL10n.ReviewHub.finalize) { finalize(card.id) }
            .buttonStyle(PaperButton(compact: true))
        }
      }
    }
  }

  @ViewBuilder private func reviews(_ snapshot: BoardReviewSnapshot) -> some View {
    let report = snapshot.report
    if snapshot.marks.isEmpty && report.sketchAnnotations.isEmpty {
      status(CoreL10n.ReviewSummary.noReviews, icon: "checkmark.circle", tint: AtlasPalette.sage)
    }
    ForEach(snapshot.visibleMarks(for: reviewFilter)) { mark in
      let orphaned = snapshot.missingMarkIDs.contains(mark.id)
      row(icon: mark.resolved ? "checkmark.circle" : "pin",
          tint: mark.resolved ? AtlasPalette.sage : AtlasPalette.terracotta, title: mark.note,
          detail: [mark.targetTitle, orphaned ? CoreL10n.ReviewSummary.orphanedMark : mark.kind.label,
                   mark.resolved ? AtlasL10n.Review.已解决 : nil].compactMap { $0 }.joined(separator: " · "),
          locate: orphaned ? nil : { openMark(mark) }) {
        if !mark.resolved {
          Button(AtlasL10n.ReviewHub.resolve) { resolve(mark) }
            .buttonStyle(PaperButton(compact: true))
        }
      }
    }
    if snapshot.effectiveFilter(reviewFilter) == .all {
      ForEach(report.sketchAnnotations) { sticker in
        row(icon: "pencil.and.scribble", tint: AtlasPalette.ochre, title: sticker.text,
          detail: sticker.targetCardTitle ?? sticker.regionTitle, locate: {
            openSticker(CGRect(x: sticker.x, y: sticker.y, width: sticker.width, height: sticker.height))
          }) { EmptyView() }
      }
    }
  }

  @ViewBuilder private func health(_ report: BoardHealthReport) -> some View {
    if report.findings.isEmpty {
      status(CoreL10n.ReviewSummary.healthy, icon: "checkmark.shield", tint: AtlasPalette.sage)
    }
    ForEach(report.findings) { finding in
      row(icon: finding.kind == .orphanedMark ? "pin.slash" : "exclamationmark.triangle", tint: AtlasPalette.ochre,
          title: CoreL10n.ReviewSummary.finding(finding.kind), detail: finding.healthDetails.joined(separator: " · "),
          locate: finding.target.map { target in { locate(target.kind, target.id) } }) { EmptyView() }
    }
  }

  private func row<Actions: View>(icon: String, tint: Color, title: String, detail: String?,
                                  locate: (() -> Void)?, @ViewBuilder actions: () -> Actions) -> some View {
    HStack(spacing: 8) {
      if let locate {
        Button(action: locate) {
          HStack(spacing: 6) {
            rowLabel(icon: icon, tint: tint, title: title, detail: detail)
            Image(systemName: "chevron.right").font(.caption.weight(.medium))
              .foregroundStyle(AtlasPalette.umber).accessibilityHidden(true)
          }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(LocateHover())
      } else {
        rowLabel(icon: icon, tint: tint, title: title, detail: detail)
      }
      actions()
    }
    .padding(10)
    .background(AtlasPalette.paperInset.opacity(0.62), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(AtlasPalette.line.opacity(0.38), lineWidth: 0.7)
    }
  }

  private struct LocateHover: ViewModifier {
    @ViewState private var hovering = false

    func body(content: Content) -> some View {
      content
        .background {
          RoundedRectangle(cornerRadius: 6)
            .fill(AtlasPalette.gold.opacity(hovering ? 0.12 : 0))
            .padding(-5)
        }
        .onHover { hovering = $0 }
    }
  }

  private func rowLabel(icon: String, tint: Color, title: String, detail: String?) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: icon).foregroundStyle(tint).frame(width: 17)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.callout.weight(.medium)).foregroundStyle(AtlasPalette.ink).lineLimit(3)
        if let detail, !detail.isEmpty {
          Text(detail).font(.caption).foregroundStyle(AtlasPalette.umber).lineLimit(2)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }

  private func status(_ title: String, icon: String, tint: Color) -> some View {
    Label(title, systemImage: icon)
      .font(.callout)
      .foregroundStyle(tint)
      .padding(.vertical, 7)
      .padding(.horizontal, 3)
  }
}

extension MapOverview {
  func invalidateReviewHub() {
    if s.boardReviewHubOpen { reviewHubRevision = UUID() }
  }

  func closeReviewHub() {
    withAnimation(AtlasMotion.surface(reduceMotion)) { s.boardReviewHubOpen = false }
    focusLayout()
  }

  @ViewBuilder var reviewHubOverlay: some View {
    if s.boardReviewHubOpen, isVisible {
      BoardReviewHub(store: store, revision: reviewHubRevision, close: closeReviewHub,
        spotlight: { preset in
          closeReviewHub()
          if boardReview != nil { closeBoardReview() }
          if canvasDiffPreview != nil { abandonCanvasDiffPreview() }
          applySpotlight(preset)
        }, locate: { kind, id in
          closeReviewHub()
          locateDirectoryDestination(kind == .card ? .entry(id) : .region(id))
        }, openMark: { mark in
          closeReviewHub()
          jumpToReviewMark(mark)
        }, openSticker: { bounds in
          closeReviewHub()
          jumpToSketch(bounds)
        }, finalize: { id in
          guard let entry = entries.first(where: { $0.id == id }) else { invalidateReviewHub(); return }
          update {
            if try store.finalizeBoardCard(entry) { showUndoNotice(AtlasL10n.Board.statusTagChanged) }
          }
          focusLayout()
        }, resolve: { mark in
          s.perform {
            if try store.resolveBoardReviewMark(mark) {
              try reloadReviewMarks()
              showUndoNotice(AtlasL10n.Canvas.已解决疑问)
            }
          }
          focusLayout()
        })
        .frame(width: min(428, max(290, canvasSize.width - 24)))
        .padding(12)
        .onAppear {
          if boardTour != nil { finishBoardTour() }
          else if presentationMode.wrappedValue { togglePresentation() }
          if meetingReview { closeMeetingReview() } else { closeReviewBubble() }
          focusLayout()
        }
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
    }
  }
}
