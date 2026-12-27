import AtlasCore
import SwiftUI

struct BoardBatchToolbar: View {
  let cards: [MapEntry]
  let setStatus: (String) -> Void
  let align: (CanvasAlignment) -> Void
  let synthesize: (BoardSynthesisIntent) -> Void
  let composeEssay: () -> Void
  var lockRecall: () -> Void = {}
  let ask: () -> Void
  let clear: () -> Void

  private static let statuses = ["已定稿", "待定", "风险", "砍项"].compactMap(BoardTag.statusPill)
  private static let quickAlignment: [CanvasAlignment] = [.alignLeft, .alignTop, .distributeHorizontally]

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 5) {
        countBadge
        divider
        statusButtons
        divider
        synthesisMenu
        alignmentButtons
        clearButton
      }
      .fixedSize().atlasFloatingBar()
      .overlay { brassTopHairline }

      VStack(spacing: 2) {
        HStack(spacing: 5) {
          countBadge
          statusButtons
        }
        HStack(spacing: 5) {
          synthesisMenu
          alignmentButtons
          clearButton
        }
      }
      .fixedSize().atlasFloatingBar()
      .overlay { brassTopHairline }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("board.batch.toolbar")
  }

  private var brassTopHairline: some View {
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

  private var countBadge: some View {
    Text(AtlasL10n.BoardBatch.selected(cards.count))
      .font(.system(size: 11, weight: .semibold).monospacedDigit())
      .foregroundStyle(AtlasPalette.blueInk)
      .padding(.horizontal, 7.5)
      .padding(.vertical, 3.5)
      .background(AtlasPalette.blueInk.opacity(0.10), in: Capsule(style: .circular))
      .overlay {
        Capsule(style: .circular).strokeBorder(AtlasPalette.blueInk.opacity(0.28), lineWidth: 0.65)
      }
  }

  private var divider: some View {
    Rectangle().fill(AtlasPalette.line.opacity(0.48)).frame(width: 1, height: 16)
      .accessibilityHidden(true)
  }

  private var statusButtons: some View {
    HStack(spacing: 1) {
      ForEach(Self.statuses, id: \.name) { tag in
        let active = cards.allSatisfy { $0.statusTags.contains { $0.name == tag.name } }
        Button { setStatus(tag.name) } label: {
          HStack(spacing: 4) {
            Circle().fill(tag.color.ink).frame(width: 5, height: 5).accessibilityHidden(true)
            Text(tag.displayName)
          }
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: active, horizontalPadding: 5))
        .accessibilityAddTraits(active ? .isSelected : [])
      }
    }
  }

  @ViewBuilder var synthesisActions: some View {
    ForEach(BoardSynthesisIntent.allCases) { intent in
      Button(intent.label) { synthesize(intent) }
    }
    Divider()
    Button(action: composeEssay) { Label(AtlasL10n.Lens.composeEssay, systemImage: "doc.text.magnifyingglass") }
      .accessibilityIdentifier("board.batch.composeEssay")
    Button(action: lockRecall) { Label(AtlasL10n.Lens.lock, systemImage: "lock.shield") }
      .accessibilityIdentifier("board.batch.lockRecall")
    Button(action: ask) { Label(AtlasL10n.Synthesis.custom, systemImage: "text.bubble") }
      .accessibilityIdentifier("board.batch.synthesize.custom")
  }

  private var synthesisMenu: some View {
    Menu {
      synthesisActions
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(AtlasPalette.blueInk)
        Text(AtlasL10n.Synthesis.menu).foregroundStyle(AtlasPalette.ink)
      }
    }
    .menuStyle(.button).menuIndicator(.hidden)
    .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 6))
    .accessibilityLabel(AtlasL10n.Synthesis.menu)
    .accessibilityIdentifier("board.batch.synthesize")
  }

  private var alignmentButtons: some View {
    HStack(spacing: 1) {
      ForEach(Self.quickAlignment, id: \.self) { action in
        let (symbol, label) = action.control
        Button { align(action) } label: { Image(systemName: symbol).frame(width: 14) }
          .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 5))
          .disabled(action.distribution && cards.count < 3)
          .accessibilityLabel(label).help(label)
      }
      Menu {
        ForEach(CanvasAlignment.allCases.filter { !Self.quickAlignment.contains($0) }, id: \.self) { action in
          Button { align(action) } label: {
            Label(action.control.1, systemImage: action.control.0)
          }.disabled(action.distribution && cards.count < 3)
        }
      } label: {
        Image(systemName: "ellipsis").frame(width: 14)
      }
      .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasChipButtonStyle(horizontalPadding: 5))
      .accessibilityLabel(AtlasL10n.BoardBatch.moreAlignment).help(AtlasL10n.BoardBatch.moreAlignment)
    }
  }

  private var clearButton: some View {
    Button(action: clear) { Image(systemName: "xmark").frame(width: 12) }
      .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 5))
      .accessibilityLabel(AtlasL10n.BoardBatch.clearSelection).help(AtlasL10n.BoardBatch.clearSelection)
  }
}

extension MapOverview {
  var showsBoardBatchToolbar: Bool {
    selection.count >= 2 && !presentationMode.wrappedValue && boardTour == nil && boardReview == nil
      && reviewTarget == nil && canvasDiffPreview == nil && !holdingSpace && drag == .zero && regionDrag == .zero
      && resizeID == nil && resizeRegion == nil && marquee == nil && directConnectDrag == nil
  }

  func clearBoardBatchSelection() {
    selection = []
    selectedRegions = []
    focusLayout()
  }

  func boardBatchToolbar() -> BoardBatchToolbar {
    let ids = Set(selection)
    let selected = entries.filter { ids.contains($0.id) }
    return BoardBatchToolbar(cards: selected, setStatus: { status in
      update { try store.replaceBoardStatusTag(placementIDs: selected.map(\.id), status: status) }
      focusLayout()
    }, align: alignSelectedCards, synthesize: synthesizeSelection,
      composeEssay: { composeEssayDraft(from: selected.map(\.id)) },
      lockRecall: { lockCardsForRecall(selected.map(\.id)); focusLayout() },
      ask: askSelection, clear: clearBoardBatchSelection)
  }

  func alignSelectedCards(_ action: CanvasAlignment) {
    let frames = Dictionary(uniqueKeysWithValues: chosen.map { entry in
      (entry.id, CGRect(origin: CGPoint(x: entry.x, y: entry.y), size: size(entry)))
    })
    update { try store.alignCanvas(action, frames: frames, groups: false) }
    focusLayout()
  }
}
