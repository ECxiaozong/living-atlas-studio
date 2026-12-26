import AtlasCore
import SwiftUI

extension MapOverview {
  func projectionBody(_ entry: MapEntry) -> String {
    if let card = boardCards[entry.target] { return card.body }
    if let draft = item(entry)?.draft { return draft }
    if let page = webPages[entry.target] { return page.body }
    return projections[entry.target]?.body ?? run(entry)?.answer ?? writingFragments[entry.id] ?? ""
  }

  func isPDFRow(_ row: BoardTableRow) -> Bool {
    pinnedPDFs[row.id] != nil || s.docs.contains { $0.id == row.target }
  }

  func toggleTableKanban() {
    guard tableKanbanOpen || (allowsCardStudio && !quickCaptureOpen && !blackboard.enabled) else { return }
    s.commandPalette = false
    if !tableKanbanOpen {
      closeLens()
      refreshRecall()
      clearNeighborhood()
      closeSpotlight()
      cardRelationsEntry = nil
      closeReviewBubble()
    }
    tableKanbanOpen.toggle()
    focusLayout()
  }

  func handleTableShortcut(_ event: NSEvent) -> Bool {
    guard event.window?.attachedSheet == nil, (event.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true
      else { return false }
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if (event.keyCode == 53 && flags.isEmpty) || (event.canvasShortcut == "b" && flags == [.command, .option]) {
      if !event.isARepeat { toggleTableKanban() }
      return true
    }
    if event.canvasShortcut == "z", flags == .command || flags == [.command, .shift],
       !CanvasHistoryRoute.isEditingText(in: event.window) {
      replayClassroomEdit(redo: flags.contains(.shift), source: .shortcut)
      return true
    }
    return false
  }

  var tableKanbanView: BoardTableKanbanView {
    let rows = BoardTableProjection.rows(entries: entries, regions: regions, cards: boardCards,
      linkCounts: cardLinkCounts, marks: reviewMarks, title: title, body: projectionBody, dueRecallCardIDs: dueRecallCardIDs)
    return BoardTableKanbanView(board: self, rows: rows)
  }

  func setTableStatus(_ ids: [String], _ name: String?) {
    update { _ = try store.replaceBoardStatusTag(placementIDs: ids, status: name, exclusive: true) }
    focusLayout()
  }

  func moveRow(_ id: String, to column: BoardKanbanColumn) {
    guard entries.contains(where: { $0.id == id }), !column.rows.contains(where: { $0.id == id }) else { return }
    if column.grouping == .byRegion {
      update { try store.assignPlacementRegion(placementID: id, regionID: column.regionID) }
      focusLayout()
    } else { setTableStatus([id], column.statusName) }
  }

  func createTableCard(in column: BoardKanbanColumn) {
    let center = worldPoint(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
    let tag = BoardTag.statuses.first { $0.name == column.statusName }
    update { try store.quickCaptureCard(title: AtlasL10n.Table.add, body: "", status: tag, regionID: column.regionID, at: center) }
    focusLayout()
  }
}

struct BoardTableKanbanView: View {
  typealias L = AtlasL10n.Table
  let board: MapOverview
  let rows: [BoardTableRow]
  @State private var kanban = false
  @State private var grouping = BoardKanbanGrouping.byStatus
  @State private var query = ""
  @State private var status: String?
  @State private var tag: String?
  @State private var sort = BoardTableSort.title
  @State private var dueOnly = false
  @State private var ascending = true
  @State private var selectedIDs = Set<String>()

  private var filtered: [BoardTableRow] {
    let subset = dueOnly && rows.contains(where: \.isRecallDue) ? rows.filter(\.isRecallDue) : rows
    return BoardTableProjection.filterAndSort(subset, query: query, statusFilter: status, tagFilter: tag,
      sort: sort, ascending: ascending)
  }

  var body: some View {
    let visible = filtered
    VStack(spacing: 14) {
      controls
      PaperRule()
      if kanban { lanes(visible) } else { table(visible) }
      if selectedIDs.count >= 2 { batch }
    }
    .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
    .onChange(of: visible.map(\.id)) { _, ids in selectedIDs.formIntersection(ids) }
    .accessibilityElement(children: .contain).accessibilityIdentifier("board.tableKanban.view")
  }

  private var controls: some View {
    VStack(spacing: 12) {
      HStack(spacing: 14) {
        Picker(L.view, selection: $kanban) {
          Text(L.table).tag(false)
          Text(L.kanban).tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 174)
          .accessibilityIdentifier("board.tableKanban.mode")
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(AtlasPalette.umber)
          TextField(L.search, text: $query).textFieldStyle(.plain)
            .accessibilityIdentifier("board.tableKanban.search")
        }.padding(8).background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 9))
        Button(action: board.toggleTableKanban) { Image(systemName: "xmark") }
          .buttonStyle(AtlasChipButtonStyle()).keyboardShortcut(.cancelAction)
          .accessibilityLabel(AtlasL10n.Canvas.关闭).accessibilityIdentifier("board.tableKanban.close")
      }
      HStack {
        Menu {
          Button(L.allStatus) { status = nil }
          statusChoices { status = $0 ?? "" }
        } label: { pill(status.map(statusTitle) ?? L.allStatus) }.menuStyle(.borderlessButton).fixedSize()
        Menu {
          Button(L.allTags) { tag = nil }
          ForEach(Set(rows.flatMap(\.customTags)).sorted(), id: \.self) { name in
            Button(name) { tag = name }
          }
        } label: { pill(tag ?? L.allTags) }.menuStyle(.borderlessButton).fixedSize()
        if rows.contains(where: \.isRecallDue) {
          Button(AtlasL10n.Lens.due) { dueOnly.toggle() }
            .buttonStyle(AtlasChipButtonStyle(emphasized: dueOnly))
            .accessibilityIdentifier("board.tableKanban.dueFilter")
        }
        Spacer()
        if kanban {
          Picker(L.region, selection: $grouping) {
            Text(L.byStatus).tag(BoardKanbanGrouping.byStatus)
            Text(L.byRegion).tag(BoardKanbanGrouping.byRegion)
          }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
            .accessibilityIdentifier("board.tableKanban.grouping")
        }
      }
    }
  }

  private func pill(_ text: String) -> some View {
    Text(verbatim: text).lineLimit(1).font(.callout.weight(.medium))
      .padding(.horizontal, 10).padding(.vertical, 4)
      .background(AtlasPalette.gold.opacity(0.14), in: Capsule())
  }

  private func statusTitle(_ name: String?) -> String {
    BoardTableProjection.statuses.first { $0.name == name }?.displayName ?? L.unclassified
  }

  @ViewBuilder private func statusChoices(_ set: @escaping (String?) -> Void) -> some View {
    ForEach(BoardTableProjection.statuses, id: \.name) { item in
      Button(item.displayName) { set(item.name) }
    }
    Button(L.unclassified) { set(nil) }
  }

  private func header(_ key: BoardTableSort, _ title: String, width: CGFloat? = nil) -> some View {
    Button {
      if sort == key { ascending.toggle() } else { sort = key; ascending = true }
    } label: {
      HStack(spacing: 3) {
        Text(title)
        if sort == key { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2) }
      }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).frame(width: width).accessibilityIdentifier("board.tableKanban.sort." + key.rawValue)
  }

  private func table(_ visible: [BoardTableRow]) -> some View {
    ScrollView(.horizontal) {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
          Spacer().frame(width: 22)
          header(.title, L.title)
          header(.status, L.status, width: 130)
          header(.region, L.region, width: 135)
          header(.links, L.links, width: 62)
          header(.reviews, L.reviews, width: 100)
          header(.words, L.words, width: 68)
        }.font(.callout.weight(.semibold)).padding(12).background(AtlasPalette.paperHeader)
        ScrollView {
          LazyVStack(spacing: 0) {
            if visible.isEmpty { Text(L.empty).padding(34) }
            ForEach(visible) { row in
              HStack(spacing: 10) {
                checkbox(row).frame(width: 22)
                jump(row)
                Menu { statusChoices { board.setTableStatus([row.id], $0) } }
                  label: { pill(statusTitle(row.primaryStatus)) }
                  .menuStyle(.borderlessButton).frame(width: 130, alignment: .leading)
                  .accessibilityIdentifier("board.tableKanban.status." + row.id)
                Text(row.regionTitle ?? L.ungrouped).lineLimit(1).frame(width: 135, alignment: .leading)
                Text(String(row.linkCount)).frame(width: 62, alignment: .leading)
                Text(String(row.unresolvedReviewCount)).frame(width: 100, alignment: .leading)
                Text(String(row.wordCount)).frame(width: 68, alignment: .leading)
              }.monospacedDigit().padding(12)
                .background(selectedIDs.contains(row.id) ? AtlasPalette.gold.opacity(0.09) : .clear)
              PaperRule()
            }
          }
        }
      }.containerRelativeFrame(.horizontal).frame(minWidth: 790)
    }.accessibilityElement(children: .contain).accessibilityIdentifier("board.tableKanban.table")
  }

  private func checkbox(_ row: BoardTableRow) -> some View {
    Toggle(row.title, isOn: Binding(get: { selectedIDs.contains(row.id) }, set: { enabled in
      if enabled { selectedIDs.insert(row.id) } else { selectedIDs.remove(row.id) }
    })).toggleStyle(.checkbox).labelsHidden().accessibilityIdentifier("board.tableKanban.select." + row.id)
  }

  private func jump(_ row: BoardTableRow) -> some View {
    Button {
      board.toggleTableKanban()
      board.focusStudioCard(row.id)
    } label: {
      Text(verbatim: row.title).font(AtlasTypeface.reading.font(15).weight(.medium)).lineLimit(kanban ? 3 : 1)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityIdentifier("board.tableKanban.title." + row.id)
  }

  private func synthesize(_ intent: BoardSynthesisIntent) {
    let ids = filtered.map(\.id).filter(selectedIDs.contains)
    board.toggleTableKanban()
    board.synthesize(intent, sourceIDs: ids)
  }

  private var batch: some View {
    HStack(spacing: 14) {
      Text(L.selected(selectedIDs.count)).monospacedDigit()
      Menu(L.batch) { statusChoices { board.setTableStatus(Array(selectedIDs), $0) } }.fixedSize()
      Button(AtlasL10n.Studio.analogy) { synthesize(.analogy) }
        .accessibilityIdentifier("board.tableKanban.analogy")
      Button(L.brief) { synthesize(.brief) }.accessibilityIdentifier("board.tableKanban.brief")
    }.buttonStyle(AtlasChipButtonStyle()).padding(8).atlasFloatingBar()
  }

  private func lanes(_ visible: [BoardTableRow]) -> some View {
    let columns = BoardTableProjection.kanbanColumns(from: visible, regions: board.regions, grouping: grouping,
      unclassifiedLabel: grouping == .byStatus ? L.unclassified : L.ungrouped)
    return ScrollView(.horizontal) {
      HStack(alignment: .top, spacing: 14) {
        ForEach(columns) { column in
          VStack(spacing: 12) {
            HStack {
              Text(column.title).font(.headline).lineLimit(1)
              Spacer()
              pill(String(column.rows.count))
            }
            ScrollView {
              LazyVStack(spacing: 10) {
                ForEach(column.rows) { row in
                  tile(row, columns: columns, current: column.id).draggable(row.id)
                }
              }
            }
            Button {
              board.createTableCard(in: column)
              query = ""; status = nil; tag = nil
            } label: { Label(L.add, systemImage: "plus") }
              .buttonStyle(AtlasChipButtonStyle()).accessibilityIdentifier("board.tableKanban.add." + column.id)
          }.padding(12).frame(width: 270).frame(maxHeight: .infinity)
            .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { ids, _ in
              guard let id = ids.first, visible.contains(where: { $0.id == id }) else { return false }
              board.moveRow(id, to: column)
              return true
            }
        }
      }
    }.accessibilityElement(children: .contain).accessibilityIdentifier("board.tableKanban.kanban")
  }

  private func tile(_ row: BoardTableRow, columns: [BoardKanbanColumn], current: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top) {
        checkbox(row)
        jump(row)
        Menu {
          ForEach(columns) { destination in
            Button(destination.title) { board.moveRow(row.id, to: destination) }.disabled(destination.id == current)
          }
        } label: { Image(systemName: "arrow.right.square") }
          .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L.move)
          .accessibilityIdentifier("board.tableKanban.move." + row.id)
      }
      if !row.customTags.isEmpty {
        Text(verbatim: row.customTags.map { "#" + $0 }.joined(separator: "  ")).lineLimit(2).foregroundStyle(AtlasPalette.umber)
      }
      HStack {
        if grouping == .byRegion { pill(statusTitle(row.primaryStatus)) }
        if row.isSynthesis || row.hasPDFSource { pill(row.kindLabel) }
        else if board.isPDFRow(row) { pill("PDF") }
        Spacer()
        Label(String(row.linkCount), systemImage: "link").accessibilityLabel(AtlasL10n.Synthesis.links(row.linkCount))
      }.font(.caption)
    }.padding(12).paperSheet(cornerRadius: 10, elevated: true)
  }
}
