import AppKit
import AtlasCore
import SwiftUI

struct BoardRevisionHistory: View {
  let store: AtlasStore
  let locate: (BoardRevisionDiff.Card) -> Void
  @ViewState private var batches: [BoardRevisionDiff.Batch] = []
  @ViewState private var expandedID: String?
  @ViewState private var result: BoardRevisionDiff?
  @ViewState private var canRollback = false
  @ViewState private var confirmingRollback = false
  @ViewState private var rollbackError: String?
  @ViewState private var failed = false
  @ViewState private var listFailed = false
  @ViewState private var hasMore = false
  private let pageSize = 30

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 9) {
        AtlasCompassEmblem(size: 26, icon: "clock.arrow.circlepath")
        Text(AtlasL10n.RevisionDiff.history)
          .font(.system(size: 16, weight: .semibold, design: .serif))
          .foregroundStyle(AtlasPalette.ink)
        if !batches.isEmpty {
          Text(batches.count.formatted())
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(AtlasPalette.umber)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 99, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 99, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.7) }
        }
        Spacer(minLength: 0)
      }
      if listFailed {
        Text(AtlasL10n.RevisionDiff.loadFailed).foregroundStyle(AtlasPalette.terracotta)
      } else if batches.isEmpty {
        Text(AtlasL10n.RevisionDiff.noHistory).font(.callout).foregroundStyle(AtlasPalette.umber)
      }
      ForEach(batches) { batch in
        DisclosureGroup(isExpanded: Binding(
          get: { expandedID == batch.id },
          set: { open in
            result = nil
            canRollback = false
            confirmingRollback = false
            rollbackError = nil
            failed = false
            expandedID = open ? batch.id : nil
          }
        )) {
          Group {
            if let result, result.batch.id == batch.id {
              VStack(alignment: .leading, spacing: 8) {
                HStack {
                  CopyDiffButton(diff: result).id(batch.id)
                  if batch.status == "applied", canRollback {
                    Button(AtlasL10n.RevisionDiff.rollback) { confirmingRollback = true }
                      .buttonStyle(PaperButton(compact: true))
                      .confirmationDialog(AtlasL10n.RevisionDiff.confirmRollback,
                        isPresented: $confirmingRollback, titleVisibility: .visible) {
                        Button(AtlasL10n.RevisionDiff.rollback, role: .destructive) { rollback(batch.id) }
                        Button(AtlasL10n.Navigation.取消, role: .cancel) {}
                      } message: {
                        Text(batch.summary)
                      }
                  }
                }
                if let rollbackError {
                  Label(AtlasL10n.RevisionDiff.rollbackFailed + " · " + rollbackError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(AtlasPalette.terracotta).textSelection(.enabled)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AtlasPalette.terracotta.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                BoardDiffInspector(diff: result, locate: locate)
              }
            } else if failed {
              Text(AtlasL10n.RevisionDiff.loadFailed).font(.callout).foregroundStyle(AtlasPalette.terracotta)
            } else {
              ProgressView().controlSize(.small).accessibilityLabel(AtlasL10n.RevisionDiff.loading)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, 10)
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(batch.summary.isEmpty ? AtlasL10n.RevisionDiff.untitledChange : batch.summary)
              .foregroundStyle(AtlasPalette.ink)
            if batch.status == "rolled_back" {
              Text(AtlasL10n.RevisionDiff.rolledBack)
                .font(.caption.weight(.medium))
                .foregroundStyle(AtlasPalette.terracotta)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(AtlasPalette.terracotta.opacity(0.11), in: RoundedRectangle(cornerRadius: 99, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 99, style: .continuous).strokeBorder(AtlasPalette.terracotta.opacity(0.32), lineWidth: 0.7) }
            }
            Spacer(minLength: 4)
            if let date = BoardRevisionDateParser.parse(batch.appliedAt) {
              Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .monospacedDigit().foregroundStyle(AtlasPalette.umber)
            }
          }.font(.callout)
        }
        .tint(AtlasPalette.blueInk)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.75)
        }
      }
      if hasMore {
        Button(AtlasL10n.RevisionDiff.moreHistory) { loadPage() }
          .buttonStyle(PaperButton(compact: true))
      }
    }
    .task { if batches.isEmpty { loadPage() } }
    .task(id: expandedID) {
      guard let id = expandedID else { return }
      do {
        let (diff, supported) = try await Task.detached(priority: .userInitiated) { [store] in
          try (store.batchDiff(batchID: id), store.canRollbackRevisionBatch(batchID: id))
        }.value
        if !Task.isCancelled, expandedID == id {
          result = diff
          canRollback = supported
        }
      } catch {
        if !Task.isCancelled, expandedID == id { failed = true }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasAgentCommitted)) { note in
      guard store.sharesWorkspace(with: note.object as? AtlasStore) else { return }
      confirmingRollback = false
      rollbackError = nil
      batches = []
      expandedID = nil
      result = nil
      loadPage()
    }
  }

  private func rollback(_ id: String) {
    guard id == expandedID else { return }
    do {
      try store.rollbackRevisionBatch(batchID: id)
      // The commit observer also reloads this history, including the compensating batch.
      NotificationCenter.default.post(name: .atlasAgentCommitted, object: store)
      NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    } catch {
      rollbackError = error.localizedDescription
    }
  }

  private func loadPage() {
    do {
      let page = try store.boardRevisionBatches(limit: pageSize + 1, offset: batches.count)
      hasMore = page.count > pageSize
      batches += page.prefix(pageSize)
      listFailed = false
    } catch {
      listFailed = true
    }
  }
}

private struct CopyDiffButton: View {
  let diff: BoardRevisionDiff
  @ViewState private var copied = false
  @ViewState private var copyReset: Task<Void, Never>?

  var body: some View {
    let label = copied ? AtlasL10n.RevisionDiff.copied : AtlasL10n.RevisionDiff.copyMarkdown
    Button(action: copy) {
      Label(label, systemImage: copied ? "checkmark" : "doc.on.clipboard")
        .foregroundStyle(copied ? AtlasPalette.sage : AtlasPalette.umber)
    }
    .buttonStyle(AtlasChipButtonStyle())
    .help(label)
    .accessibilityLabel(label)
    .onDisappear {
      copyReset?.cancel()
      copied = false
    }
  }

  private func copy() {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    guard pasteboard.setString(BoardDiffMarkdown.render(diff), forType: .string) else { return }
    copyReset?.cancel()
    copied = true
    copyReset = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1600))
      if !Task.isCancelled { copied = false }
    }
  }
}

enum BoardRevisionDateParser {
  private static func sqliteFormatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = format
    return formatter
  }

  private static let seconds = sqliteFormatter("yyyy-MM-dd HH:mm:ss")
  private static let milliseconds = sqliteFormatter("yyyy-MM-dd HH:mm:ss.SSS")

  static func parse(_ raw: String) -> Date? {
    let fractional = raw.contains(".")
    if raw.contains(" ") {
      return (fractional ? milliseconds : seconds).date(from: raw)
    }
    let formatter = ISO8601DateFormatter()
    if fractional { formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }
    return formatter.date(from: raw)
  }
}

enum BoardDiffFilter: CaseIterable {
  case all, added, edited, removed

  var label: String {
    switch self {
    case .all: AtlasL10n.RevisionDiff.filterAll
    case .added: AtlasL10n.RevisionDiff.filterAdded
    case .edited: AtlasL10n.RevisionDiff.filterEdited
    case .removed: AtlasL10n.RevisionDiff.filterRemoved
    }
  }

  func count(in diff: BoardRevisionDiff) -> Int {
    switch self {
    case .all: Self.added.count(in: diff) + Self.edited.count(in: diff) + Self.removed.count(in: diff)
    case .added: diff.addedCards.count + diff.addedRegions.count + diff.addedEdges.count
    case .edited: diff.modifiedCards.count + diff.renamedRegions.count
    case .removed: diff.removedCards.count + diff.removedRegions.count + diff.removedEdges.count
    }
  }

  static func choices(for diff: BoardRevisionDiff) -> [Self] {
    let kinds = [Self.added, .edited, .removed].filter { $0.count(in: diff) > 0 }
    return kinds.count >= 2 ? [.all] + kinds : []
  }
}

/// The inspector projects the selected rows while the history keeps the complete diff for copying.
struct BoardDiffSections {
  let addedCards, removedCards: [BoardRevisionDiff.Card]
  let modifiedCards: [BoardRevisionDiff.ModifiedCard]
  let addedRegions, removedRegions: [BoardRevisionDiff.Region]
  let renamedRegions: [BoardRevisionDiff.RenamedRegion]
  let addedEdges, removedEdges: [BoardRevisionDiff.Edge]

  init(_ diff: BoardRevisionDiff, filter: BoardDiffFilter) {
    let added = filter == .all || filter == .added
    let edited = filter == .all || filter == .edited
    let removed = filter == .all || filter == .removed
    addedCards = added ? diff.addedCards : []
    modifiedCards = edited ? diff.modifiedCards : []
    removedCards = removed ? diff.removedCards : []
    addedRegions = added ? diff.addedRegions : []
    renamedRegions = edited ? diff.renamedRegions : []
    removedRegions = removed ? diff.removedRegions : []
    addedEdges = added ? diff.addedEdges : []
    removedEdges = removed ? diff.removedEdges : []
  }
}

struct BoardDiffInspector: View {
  let diff: BoardRevisionDiff
  let locate: (BoardRevisionDiff.Card) -> Void

  @ViewState private var filter: BoardDiffFilter = .all

  var body: some View {
    let choices = BoardDiffFilter.choices(for: diff)
    let selection = choices.contains(filter) ? filter : .all
    let rows = BoardDiffSections(diff, filter: selection)
    VStack(alignment: .leading, spacing: 12) {
      if BoardDiffFilter.all.count(in: diff) == 0 {
        Text(AtlasL10n.RevisionDiff.noChanges).font(.callout).foregroundStyle(AtlasPalette.umber)
      } else {
        if !choices.isEmpty { filterBar(choices, selected: selection) }
        if !rows.addedRegions.isEmpty || !rows.removedRegions.isEmpty || !rows.renamedRegions.isEmpty {
          section(AtlasL10n.RevisionDiff.regions) {
            ForEach(rows.addedRegions) { item in changeRow(item.title, added: true) }
            ForEach(rows.removedRegions) { item in changeRow(item.title, added: false) }
            ForEach(rows.renamedRegions) { item in compare(item.title.before, item.title.after) }
          }
        }
        if !rows.addedCards.isEmpty || !rows.modifiedCards.isEmpty || !rows.removedCards.isEmpty {
          section(AtlasL10n.RevisionDiff.cards) {
            ForEach(rows.addedCards) { card in
              cardHeader(card) { changeRow(card.title, added: true) }
            }
            ForEach(rows.modifiedCards) { change in modified(change) }
            ForEach(rows.removedCards) { card in
              cardHeader(card) { changeRow(card.title, added: false) }
            }
          }
        }
        if !rows.addedEdges.isEmpty || !rows.removedEdges.isEmpty {
          section(AtlasL10n.RevisionDiff.edges) {
            ForEach(Array(rows.addedEdges.enumerated()), id: \.offset) { _, edge in edgeRow(edge, added: true) }
            ForEach(Array(rows.removedEdges.enumerated()), id: \.offset) { _, edge in edgeRow(edge, added: false) }
          }
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.75)
    }
  }

  private func filterBar(_ choices: [BoardDiffFilter], selected: BoardDiffFilter) -> some View {
    HStack(spacing: 2) {
      ForEach(choices, id: \.self) { choice in
        Button { filter = choice } label: {
          Text("\(choice.label) \(choice.count(in: diff).formatted())")
            .font(.caption.weight(choice == selected ? .semibold : .regular)).monospacedDigit()
            .foregroundStyle(choice == selected ? AtlasPalette.ink : AtlasPalette.umber)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background { if choice == selected { Capsule(style: .circular).fill(AtlasPalette.paper) } }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice == selected ? .isSelected : [])
      }
    }
    .padding(3)
    .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
    .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
  }

  private func section<T: View>(_ title: String, @ViewBuilder content: () -> T) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(AtlasPalette.umber)
        .accessibilityAddTraits(.isHeader)
      content()
    }
  }

  private func cardHeader<T: View>(_ card: BoardRevisionDiff.Card, @ViewBuilder title: () -> T) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      title().frame(maxWidth: .infinity, alignment: .leading)
      if card.canLocate {
        Button { locate(card) } label: {
          Label(AtlasL10n.RevisionDiff.locate, systemImage: "location")
        }.buttonStyle(PaperButton(compact: true))
      }
    }
  }

  private func modified(_ change: BoardRevisionDiff.ModifiedCard) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      cardHeader(change.card) {
        if let title = change.title {
          compare(title.before, title.after).fontWeight(.medium)
        } else {
          Text(change.card.title).font(.callout.weight(.medium)).foregroundStyle(AtlasPalette.ink)
        }
      }
      if let tags = change.statusTags {
        compare(tagNames(tags.before), tagNames(tags.after))
      }
      if let movement = change.movement {
        Text(AtlasL10n.RevisionDiff.movement(formatted(movement.deltaX), formatted(movement.deltaY)))
          .font(.caption).foregroundStyle(AtlasPalette.umber)
      }
      if change.region != nil {
        Text(AtlasL10n.RevisionDiff.regrouped).font(.caption).foregroundStyle(AtlasPalette.umber)
      }
      if let body = change.body {
        VStack(alignment: .leading, spacing: 3) {
          Text(AtlasL10n.RevisionDiff.lines(body.addedCount, body.removedCount))
            .font(.caption).foregroundStyle(AtlasPalette.umber)
          ForEach(Array(body.lines.enumerated()), id: \.offset) { _, line in
            let added = line.kind == .added
            let ink = added ? AtlasPalette.sage : AtlasPalette.terracotta
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(added ? "+" : "−").foregroundStyle(ink).accessibilityHidden(true)
              Text(line.number, format: .number).foregroundStyle(AtlasPalette.umber)
              Text(line.text + (line.truncated ? "…" : "")).foregroundStyle(AtlasPalette.ink)
                .textSelection(.enabled)
            }
            .font(.system(.caption, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 3).padding(.horizontal, 6)
            .background(ink.opacity(0.13), in: RoundedRectangle(cornerRadius: 3))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(added
              ? AtlasL10n.RevisionDiff.addedLine(line.number, line.text)
              : AtlasL10n.RevisionDiff.removedLine(line.number, line.text))
          }
          if body.lines.count < body.addedCount + body.removedCount {
            Text(AtlasL10n.RevisionDiff.moreLines(body.addedCount + body.removedCount - body.lines.count))
              .font(.caption).foregroundStyle(AtlasPalette.umber)
          }
        }
      }
    }
  }

  private func compare(_ before: String, _ after: String) -> some View {
    Text(AtlasL10n.RevisionDiff.compare(before, after)).font(.callout).foregroundStyle(AtlasPalette.ink)
      .textSelection(.enabled)
  }

  private func tagNames(_ tags: [BoardTag]) -> String {
    tags.isEmpty ? AtlasL10n.RevisionDiff.noTags : tags.map(\.displayName).joined(separator: " · ")
  }

  private func formatted(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))
  }

  private func changeRow(_ title: String, added: Bool) -> some View {
    Label {
      Text(title).foregroundStyle(AtlasPalette.ink)
    } icon: {
      Image(systemName: added ? "plus" : "minus").foregroundStyle(added ? AtlasPalette.sage : AtlasPalette.terracotta)
    }
    .font(.callout)
    .accessibilityLabel(added ? AtlasL10n.RevisionDiff.addedItem(title) : AtlasL10n.RevisionDiff.removedItem(title))
  }

  private func edgeRow(_ edge: BoardRevisionDiff.Edge, added: Bool) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      let endpoints = edge.directed ? AtlasL10n.RevisionDiff.compare(edge.fromTitle, edge.toTitle)
        : AtlasL10n.RevisionDiff.linked(edge.fromTitle, edge.toTitle)
      changeRow(AtlasL10n.RevisionDiff.edge(edge.label, endpoints), added: added)
      if !edge.explanation.isEmpty {
        Text(edge.explanation).font(.caption).foregroundStyle(AtlasPalette.umber)
      }
    }
  }
}
