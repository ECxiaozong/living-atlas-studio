import AppKit
import AtlasCore
import SwiftUI

struct BoardReviewHub: View {
  private enum Tab: CaseIterable {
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

  let store: AtlasStore
  let revision: UUID
  let close: () -> Void
  let locate: (BoardHealthFinding.Target.Kind, String) -> Void
  let openMark: (BoardReviewMark) -> Void
  let openSticker: (CGRect) -> Void
  let finalize: (String) -> Void
  let resolve: (BoardReviewMark) -> Void

  @ViewState private var tab = Tab.decisions
  @ViewState private var report: BoardHealthReport?
  @ViewState private var copiedSummary = false
  @ViewState private var copyReset: Task<Void, Never>?
  @ViewState private var loadFailed = false
  @ViewState private var retry = UUID()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      tabs
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      PaperRule()
      if loadFailed {
        VStack(alignment: .leading, spacing: 10) {
          status(AtlasL10n.ReviewHub.loadFailed, icon: "exclamationmark.circle", tint: AtlasPalette.terracotta)
          Button(AtlasL10n.Canvas.重试) { retry = UUID() }
            .buttonStyle(PaperButton(compact: true))
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .topLeading)
      } else if let report {
        if tab == .decisions {
          stats(report.statusCounts)
            .padding(14)
        }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 7) {
            switch tab {
            case .decisions: decisions(report)
            case .reviews: reviews(report)
            case .health: health(report)
            }
          }
          .padding(.horizontal, 14)
          .padding(.top, tab == .decisions ? 0 : 14)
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
    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AtlasPalette.line.opacity(0.55)) }
    .shadow(color: AtlasPalette.shadowInk.opacity(0.19), radius: 16, x: -3, y: 6)
    .accessibilityIdentifier("board.review.hub")
    .onDisappear {
      copyReset?.cancel()
      copiedSummary = false
    }
    .task(id: [revision, retry]) {
      loadFailed = false
      do {
        let snapshot = try await Task.detached(priority: .userInitiated) { [store] in
          try BoardDoctor.inspect(store, boardID: store.canvasID)
        }.value
        if !Task.isCancelled { report = snapshot }
      } catch {
        if !Task.isCancelled {
          report = nil
          loadFailed = true
        }
      }
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      Image(systemName: "tray")
        .foregroundStyle(AtlasPalette.blueInk)
        .accessibilityHidden(true)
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
      .disabled(report == nil)
      .opacity(report == nil ? 0.45 : 1)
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
    guard let report else { return }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    guard pasteboard.setString(BoardReviewSummaryMarkdown.render(report), forType: .string) else { return }
    copyReset?.cancel()
    copiedSummary = true
    copyReset = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1600))
      if !Task.isCancelled { copiedSummary = false }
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

  private func stats(_ counts: BoardHealthReport.StatusCounts) -> some View {
    HStack(spacing: 0) {
      tally(counts.finalized, AtlasL10n.ReviewHub.finalized, AtlasPalette.sage)
      tally(counts.pending, AtlasL10n.ReviewHub.pending, AtlasPalette.ochre)
      tally(counts.risk, AtlasL10n.ReviewHub.risk, AtlasPalette.terracotta)
      tally(counts.cut, AtlasL10n.ReviewHub.cut, AtlasPalette.plum)
    }
    .padding(.vertical, 9)
    .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 9))
  }

  private func tally(_ count: Int, _ label: String, _ tint: Color) -> some View {
    VStack(spacing: 2) {
      Text(count, format: .number)
        .font(.system(size: 17, weight: .semibold)).monospacedDigit()
        .foregroundStyle(tint)
      Text(label).font(.caption).foregroundStyle(AtlasPalette.umber)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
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

  @ViewBuilder private func reviews(_ report: BoardHealthReport) -> some View {
    let orphanIDs = Set(report.findings.compactMap(\.markID))
    if report.unresolvedMarks.isEmpty && report.sketchAnnotations.isEmpty {
      status(CoreL10n.ReviewSummary.noReviews, icon: "checkmark.circle", tint: AtlasPalette.sage)
    }
    ForEach(report.unresolvedMarks) { mark in
      let orphaned = orphanIDs.contains(mark.id)
      row(icon: "pin", tint: AtlasPalette.terracotta, title: mark.note,
          detail: [mark.targetTitle, orphaned ? CoreL10n.ReviewSummary.orphanedMark : mark.kind.label].joined(separator: " · "),
          locate: orphaned ? nil : { openMark(mark) }) {
        Button(AtlasL10n.ReviewHub.resolve) { resolve(mark) }
          .buttonStyle(PaperButton(compact: true))
      }
    }
    ForEach(report.sketchAnnotations) { sticker in
      row(icon: "pencil.and.scribble", tint: AtlasPalette.ochre, title: sticker.text,
          detail: sticker.targetCardTitle ?? sticker.regionTitle, locate: {
            openSticker(CGRect(x: sticker.x, y: sticker.y, width: sticker.width, height: sticker.height))
          }) { EmptyView() }
    }
  }

  @ViewBuilder private func health(_ report: BoardHealthReport) -> some View {
    if report.findings.isEmpty {
      status(CoreL10n.ReviewSummary.healthy, icon: "checkmark.shield", tint: AtlasPalette.sage)
    }
    ForEach(report.findings) { finding in
      let targets = [finding.title, finding.otherCard?.title, finding.file ?? finding.pluginID].compactMap { $0 }
      row(icon: finding.kind == .orphanedMark ? "pin.slash" : "exclamationmark.triangle", tint: AtlasPalette.ochre,
          title: CoreL10n.ReviewSummary.finding(finding.kind), detail: targets.joined(separator: " · "),
          locate: finding.target.map { target in { locate(target.kind, target.id) } }) { EmptyView() }
    }
  }

  private func row<Actions: View>(icon: String, tint: Color, title: String, detail: String?,
                                  locate: (() -> Void)?, @ViewBuilder actions: () -> Actions) -> some View {
    HStack(spacing: 8) {
      if let locate {
        Button(action: locate) {
          rowLabel(icon: icon, tint: tint, title: title, detail: detail)
        }
        .buttonStyle(.plain)
      } else {
        rowLabel(icon: icon, tint: tint, title: title, detail: detail)
      }
      actions()
    }
    .padding(9)
    .background(AtlasPalette.paperInset.opacity(0.64), in: RoundedRectangle(cornerRadius: 8))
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
        locate: { kind, id in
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
