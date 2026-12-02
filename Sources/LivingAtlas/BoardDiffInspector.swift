import AppKit
import AtlasCore
import SwiftUI

struct BoardRevisionHistory: View {
  let store: AtlasStore
  let locate: (BoardRevisionDiff.Card) -> Void
  @ViewState private var batches: [BoardRevisionDiff.Batch] = []
  @ViewState private var expandedID: String?
  @ViewState private var result: BoardRevisionDiff?
  @ViewState private var failed = false
  @ViewState private var listFailed = false
  @ViewState private var hasMore = false
  private let pageSize = 30

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(AtlasL10n.RevisionDiff.history).font(AtlasTypeface.reading.font(16).weight(.medium))
          .foregroundStyle(AtlasPalette.ink)
        Spacer()
        CopyDiffButton(diff: result).id(result?.batch.id)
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
            failed = false
            expandedID = open ? batch.id : nil
          }
        )) {
          Group {
            if let result, result.batch.id == batch.id {
              BoardDiffInspector(diff: result, locate: locate)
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
              Text(AtlasL10n.RevisionDiff.rolledBack).foregroundStyle(AtlasPalette.terracotta)
            }
            Spacer(minLength: 4)
            if let date = ISO8601DateFormatter().date(from: batch.appliedAt)
              ?? ISO8601DateFormatter.withRevisionFraction.date(from: batch.appliedAt) {
              Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .monospacedDigit().foregroundStyle(AtlasPalette.umber)
            }
          }.font(.callout)
        }
        .tint(AtlasPalette.blueInk)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AtlasPalette.paperInset.opacity(0.50), in: RoundedRectangle(cornerRadius: 8))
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
        let diff = try await Task.detached(priority: .userInitiated) { [store] in
          try store.batchDiff(batchID: id)
        }.value
        if !Task.isCancelled, expandedID == id { result = diff }
      } catch {
        if !Task.isCancelled, expandedID == id { failed = true }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasAgentCommitted)) { note in
      guard store.sharesWorkspace(with: note.object as? AtlasStore) else { return }
      batches = []
      expandedID = nil
      result = nil
      loadPage()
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
  let diff: BoardRevisionDiff?
  @ViewState private var copied = false
  @ViewState private var copyReset: Task<Void, Never>?

  var body: some View {
    let label = copied ? AtlasL10n.RevisionDiff.copied : AtlasL10n.RevisionDiff.copyMarkdown
    Button(action: copy) {
      Image(systemName: copied ? "checkmark" : "doc.on.clipboard")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(copied ? AtlasPalette.sage : AtlasPalette.umber)
        .frame(width: 30, height: 30)
        .background(AtlasPalette.paper, in: Circle())
        .overlay { Circle().strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(diff == nil)
    .opacity(diff == nil ? 0.45 : 1)
    .help(label)
    .accessibilityLabel(label)
    .onDisappear {
      copyReset?.cancel()
      copied = false
    }
  }

  private func copy() {
    guard let diff else { return }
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

private extension ISO8601DateFormatter {
  static var withRevisionFraction: ISO8601DateFormatter {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }
}

struct BoardDiffInspector: View {
  let diff: BoardRevisionDiff
  let locate: (BoardRevisionDiff.Card) -> Void

  var body: some View {
    let counts = diff.summaryCounts
    VStack(alignment: .leading, spacing: 12) {
      if counts.addedCards + counts.modifiedCards + counts.removedCards + counts.regionChanges + counts.edgeChanges == 0 {
        Text(AtlasL10n.RevisionDiff.noChanges).font(.callout).foregroundStyle(AtlasPalette.umber)
      } else {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 6) { badges }
          VStack(alignment: .leading, spacing: 4) { badges }
        }
        if counts.regionChanges > 0 {
          section(AtlasL10n.RevisionDiff.regions) {
            ForEach(diff.addedRegions) { item in changeRow(item.title, added: true) }
            ForEach(diff.removedRegions) { item in changeRow(item.title, added: false) }
            ForEach(diff.renamedRegions) { item in compare(item.title.before, item.title.after) }
          }
        }
        if counts.addedCards + counts.modifiedCards + counts.removedCards > 0 {
          section(AtlasL10n.RevisionDiff.cards) {
            ForEach(diff.addedCards) { card in
              cardHeader(card) { changeRow(card.title, added: true) }
            }
            ForEach(diff.modifiedCards) { change in modified(change) }
            ForEach(diff.removedCards) { card in
              cardHeader(card) { changeRow(card.title, added: false) }
            }
          }
        }
        if counts.edgeChanges > 0 {
          section(AtlasL10n.RevisionDiff.edges) {
            ForEach(Array(diff.addedEdges.enumerated()), id: \.offset) { _, edge in edgeRow(edge, added: true) }
            ForEach(Array(diff.removedEdges.enumerated()), id: \.offset) { _, edge in edgeRow(edge, added: false) }
          }
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 6))
  }

  @ViewBuilder private var badges: some View {
    let counts = diff.summaryCounts
    badge(AtlasL10n.RevisionDiff.added(counts.addedCards), AtlasPalette.sage)
    badge(AtlasL10n.RevisionDiff.modified(counts.modifiedCards), AtlasPalette.blueInk)
    badge(AtlasL10n.RevisionDiff.removed(counts.removedCards), AtlasPalette.terracotta)
  }

  private func badge(_ title: String, _ color: Color) -> some View {
    Text(title).font(.caption.weight(.semibold)).monospacedDigit()
      .foregroundStyle(AtlasPalette.ink).padding(.vertical, 4).padding(.horizontal, 8)
      .background(color.opacity(0.12), in: Capsule())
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
