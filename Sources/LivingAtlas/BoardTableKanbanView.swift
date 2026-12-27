import AppKit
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
    if event.canvasShortcut == "r" && flags == [.command, .option] {
      if !event.isARepeat { openLens(.recall) }
      return true
    }
    if event.canvasShortcut == "g" && flags == [.command, .shift] {
      if !event.isARepeat { openLens(.graph) }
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
  @State private var hoveredRowID: String?
  @State private var dropTargetColumnID: String?
  @State private var copyNotice: String?

  private var hasDueRows: Bool { rows.contains(where: \.isRecallDue) }
  private var hasActiveFilters: Bool { !query.isEmpty || status != nil || tag != nil || dueOnly }

  private var filtered: [BoardTableRow] {
    let subset = dueOnly && hasDueRows ? rows.filter(\.isRecallDue) : rows
    return BoardTableProjection.filterAndSort(subset, query: query, statusFilter: status, tagFilter: tag,
      sort: sort, ascending: ascending)
  }

  var body: some View {
    let visible = filtered
    VStack(spacing: 14) {
      controls(visible: visible)
      PaperRule(opacity: 0.34)
      if kanban { lanes(visible) } else { table(visible) }
      if selectedIDs.count >= 2 { batch }
    }
    .padding(.horizontal, 24).padding(.vertical, 20)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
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
    .onChange(of: visible.map(\.id)) { _, ids in selectedIDs.formIntersection(ids) }
    .onChange(of: hasDueRows) { _, hasDue in if !hasDue { dueOnly = false } }
    .task(id: copyNotice) {
      guard copyNotice != nil else { return }
      do { try await Task.sleep(for: .seconds(2.0)); copyNotice = nil } catch {}
    }
    .accessibilityElement(children: .contain).accessibilityIdentifier("board.tableKanban.view")
  }

  private func controls(visible: [BoardTableRow]) -> some View {
    let visibleCount = visible.count
    return VStack(spacing: 12) {
      HStack(spacing: 14) {
        AtlasCompassEmblem(size: 32, icon: kanban ? "rectangle.3.group" : "tablecells")
        HStack(spacing: 8) {
          Text(L.view)
            .font(.system(size: 19, weight: .medium, design: .serif))
            .foregroundStyle(AtlasPalette.ink)
            .accessibilityAddTraits(.isHeader)
          Text(verbatim: "\(visibleCount)")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(AtlasPalette.umber)
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.7) }
        }
        AtlasSegmentedControl(
          selection: $kanban,
          options: [
            .init(value: false, title: L.table, icon: "tablecells", accessibilityID: "board.tableKanban.mode.table"),
            .init(value: true, title: L.kanban, icon: "rectangle.split.3x1", accessibilityID: "board.tableKanban.mode.kanban")
          ],
          compact: true
        )
        .frame(width: 186)
        .accessibilityIdentifier("board.tableKanban.mode")
        HStack(spacing: 7) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 12))
            .foregroundStyle(AtlasPalette.umber)
          TextField(L.search, text: $query)
            .textFieldStyle(.plain)
            .accessibilityIdentifier("board.tableKanban.search")
          if !query.isEmpty {
            Button { query = "" } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(AtlasPalette.umber.opacity(0.75))
            }.buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 10).padding(.vertical, 6.5)
        .modifier(AtlasInputWell())
        Button(action: board.toggleTableKanban) {
          Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(AtlasChipButtonStyle()).keyboardShortcut(.cancelAction)
        .accessibilityLabel(AtlasL10n.Canvas.关闭).accessibilityIdentifier("board.tableKanban.close")
      }
      HStack(spacing: 8) {
        Menu {
          Button(L.allStatus) { status = nil }
          statusChoices { status = $0 ?? "" }
        } label: {
          statusPill(status, fallback: L.allStatus, showChevron: true)
        }.menuStyle(.button).buttonStyle(.plain).fixedSize()
        Menu {
          Button(L.allTags) { tag = nil }
          ForEach(Set(rows.flatMap(\.customTags)).sorted(), id: \.self) { name in
            Button(name) { tag = name }
          }
        } label: {
          tagPill(tag ?? L.allTags, active: tag != nil, showChevron: true)
        }.menuStyle(.button).buttonStyle(.plain).fixedSize()
        if hasDueRows {
          Button {
            dueOnly.toggle()
          } label: {
            Label(AtlasL10n.Lens.due, systemImage: "lock.fill")
              .font(.system(size: 12, weight: .medium))
          }
          .buttonStyle(AtlasChipButtonStyle(emphasized: dueOnly))
          .accessibilityIdentifier("board.tableKanban.dueFilter")
        }
        if hasActiveFilters {
          Button {
            query = ""; status = nil; tag = nil; dueOnly = false
          } label: {
            Label(L.resetFilters, systemImage: "xmark.circle")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(AtlasPalette.umber)
          }
          .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 7))
          .accessibilityIdentifier("board.tableKanban.resetFilters")
        }
        Spacer()
        if let copyNotice {
          Label(copyNotice, systemImage: "checkmark.circle.fill")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(AtlasPalette.sage)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(AtlasPalette.sage.opacity(0.12), in: Capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.sage.opacity(0.32), lineWidth: 0.7) }
        }
        if !visible.isEmpty {
          Menu {
            Button {
              let md = BoardTableProjection.markdownTable(visible, isChinese: !AtlasL10n.language.hasPrefix("en"))
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(md, forType: .string)
              copyNotice = L.copiedMarkdown
            } label: {
              Label(L.copyMarkdown, systemImage: "doc.text")
            }
            Button {
              let csv = BoardTableProjection.csv(visible, isChinese: !AtlasL10n.language.hasPrefix("en"))
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(csv, forType: .string)
              copyNotice = L.copiedCSV
            } label: {
              Label(L.copyCSV, systemImage: "tablecells")
            }
          } label: {
            AtlasMenuPillLabel(title: L.exportMenu, icon: "square.and.arrow.up", compact: true)
          }
          .menuStyle(.button).menuIndicator(.hidden)
          .buttonStyle(AtlasMenuButtonStyle(compact: true))
          .fixedSize()
          .accessibilityLabel(L.exportMenu)
          .accessibilityIdentifier("board.tableKanban.exportMenu")
        }
        if kanban {
          AtlasSegmentedControl(
            selection: $grouping,
            options: [
              .init(value: BoardKanbanGrouping.byStatus, title: L.byStatus, accessibilityID: "board.tableKanban.grouping.status"),
              .init(value: BoardKanbanGrouping.byRegion, title: L.byRegion, accessibilityID: "board.tableKanban.grouping.region")
            ],
            compact: true
          )
          .frame(width: 196)
          .accessibilityIdentifier("board.tableKanban.grouping")
        }
      }
    }
  }

  private func statusInk(_ name: String?) -> Color {
    guard let name, !name.isEmpty,
          let preset = BoardTableProjection.statuses.first(where: { $0.name == name }) else {
      return AtlasPalette.umber
    }
    return preset.color.ink
  }

  private func statusPill(_ name: String?, fallback: String? = nil, showChevron: Bool = false) -> some View {
    let label = name == nil ? (fallback ?? L.unclassified) : statusTitle(name)
    let ink = name == nil ? AtlasPalette.umber : statusInk(name)
    return HStack(spacing: 5) {
      Circle().fill(ink.opacity(0.88)).frame(width: 6, height: 6)
      Text(verbatim: label).lineLimit(1)
      if showChevron {
        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).opacity(0.75)
      }
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(ink)
    .padding(.horizontal, 10).padding(.vertical, 4.5)
    .background(ink.opacity(0.11), in: Capsule(style: .circular))
    .overlay { Capsule(style: .circular).strokeBorder(ink.opacity(0.24), lineWidth: 0.7) }
  }

  private func tagPill(_ text: String, active: Bool = false, showChevron: Bool = false) -> some View {
    let ink = active ? AtlasPalette.blueInk : AtlasPalette.umber
    return HStack(spacing: 4) {
      Text(verbatim: text).lineLimit(1)
      if showChevron {
        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).opacity(0.75)
      }
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(ink)
    .padding(.horizontal, 10).padding(.vertical, 4.5)
    .background(ink.opacity(active ? 0.12 : 0.08), in: Capsule(style: .circular))
    .overlay { Capsule(style: .circular).strokeBorder(ink.opacity(active ? 0.28 : 0.18), lineWidth: 0.7) }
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
      HStack(spacing: 4) {
        Text(title)
        if sort == key {
          Image(systemName: ascending ? "chevron.up" : "chevron.down")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(AtlasPalette.blueInk)
        }
      }
      .foregroundStyle(sort == key ? AtlasPalette.ink : AtlasPalette.umber)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }.buttonStyle(.plain).frame(width: width).accessibilityIdentifier("board.tableKanban.sort." + key.rawValue)
  }

  private func table(_ visible: [BoardTableRow]) -> some View {
    ScrollView(.horizontal) {
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          let allSelected = !visible.isEmpty && visible.allSatisfy { selectedIDs.contains($0.id) }
          Toggle(L.selectAll, isOn: Binding(
            get: { allSelected },
            set: { enabled in
              if enabled { selectedIDs = Set(visible.map(\.id)) } else { selectedIDs.removeAll() }
            }
          ))
          .toggleStyle(.checkbox).labelsHidden()
          .disabled(visible.isEmpty)
          .frame(width: 22)
          .help(L.selectAll)
          .accessibilityLabel(L.selectAll)
          .accessibilityIdentifier("board.tableKanban.selectAll")
          header(.title, L.title)
          header(.status, L.status, width: 132)
          header(.region, L.region, width: 140)
          header(.links, L.links, width: 66)
          header(.reviews, L.reviews, width: 96)
          header(.words, L.words, width: 72)
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(AtlasPalette.paperHeader)
        PaperRule(opacity: 0.45)
        ScrollView {
          LazyVStack(spacing: 0) {
            if visible.isEmpty {
              VStack(spacing: 8) {
                Image(systemName: "tray")
                  .font(.system(size: 22))
                  .foregroundStyle(AtlasPalette.umber.opacity(0.6))
                Text(L.empty)
                  .font(.callout)
                  .foregroundStyle(AtlasPalette.umber)
              }.padding(44)
            }
            ForEach(visible) { row in
              let isSelected = selectedIDs.contains(row.id)
              let isHovered = hoveredRowID == row.id
              HStack(spacing: 12) {
                checkbox(row).frame(width: 22)
                HStack(spacing: 6) {
                  if row.isRecallDue {
                    Image(systemName: "lock.fill")
                      .font(.system(size: 10))
                      .foregroundStyle(AtlasPalette.linkGold)
                  }
                  jump(row)
                }
                Menu { statusChoices { board.setTableStatus([row.id], $0) } }
                  label: { statusPill(row.primaryStatus, showChevron: true) }
                  .menuStyle(.button).buttonStyle(.plain).frame(width: 132, alignment: .leading)
                  .accessibilityIdentifier("board.tableKanban.status." + row.id)
                Text(row.regionTitle ?? L.ungrouped)
                  .font(.system(size: 13))
                  .foregroundStyle(row.regionTitle == nil ? AtlasPalette.umber.opacity(0.7) : AtlasPalette.umber)
                  .lineLimit(1).frame(width: 140, alignment: .leading)
                Text(String(row.linkCount))
                  .font(.system(size: 13))
                  .foregroundStyle(row.linkCount > 0 ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.65))
                  .frame(width: 66, alignment: .leading)
                Text(String(row.unresolvedReviewCount))
                  .font(.system(size: 13))
                  .foregroundStyle(row.unresolvedReviewCount > 0 ? AtlasPalette.ochre : AtlasPalette.umber.opacity(0.65))
                  .frame(width: 96, alignment: .leading)
                Text(String(row.wordCount))
                  .font(.system(size: 13))
                  .foregroundStyle(AtlasPalette.umber)
                  .frame(width: 72, alignment: .leading)
              }
              .monospacedDigit()
              .padding(.horizontal, 14).padding(.vertical, 10.5)
              .background(
                isSelected ? AtlasPalette.gold.opacity(0.12)
                  : (isHovered ? AtlasPalette.paperInset.opacity(0.7) : .clear)
              )
              .onHover { inside in hoveredRowID = inside ? row.id : (hoveredRowID == row.id ? nil : hoveredRowID) }
              PaperRule(opacity: 0.24)
            }
          }
        }
      }.containerRelativeFrame(.horizontal).frame(minWidth: 800)
    }
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .paperSheet(cornerRadius: 12, elevated: false)
    .accessibilityElement(children: .contain).accessibilityIdentifier("board.tableKanban.table")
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
      Text(verbatim: row.title).font(AtlasTypeface.reading.font(14.5).weight(.medium)).lineLimit(kanban ? 3 : 1)
        .foregroundStyle(AtlasPalette.ink)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityIdentifier("board.tableKanban.title." + row.id)
  }

  private func synthesize(_ intent: BoardSynthesisIntent) {
    let ids = filtered.map(\.id).filter(selectedIDs.contains)
    board.toggleTableKanban()
    board.synthesize(intent, sourceIDs: ids)
  }

  private func composeEssay() {
    let ids = filtered.map(\.id).filter(selectedIDs.contains)
    board.toggleTableKanban()
    board.composeEssayDraft(from: ids)
  }

  private func lockSelectedForRecall() {
    let ids = filtered.map(\.id).filter(selectedIDs.contains)
    board.lockCardsForRecall(ids)
  }

  private var batch: some View {
    HStack(spacing: 10) {
      Text(L.selected(selectedIDs.count))
        .font(.system(size: 11.5, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(AtlasPalette.blueInk)
        .padding(.horizontal, 8.5).padding(.vertical, 3.5)
        .background(AtlasPalette.blueInk.opacity(0.11), in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.blueInk.opacity(0.28), lineWidth: 0.7) }
      Rectangle().fill(AtlasPalette.line.opacity(0.45)).frame(width: 1, height: 16).accessibilityHidden(true)
      Menu(L.batch) { statusChoices { board.setTableStatus(Array(selectedIDs), $0) } }.fixedSize()
      Button(AtlasL10n.Studio.analogy) { synthesize(.analogy) }
        .accessibilityIdentifier("board.tableKanban.analogy")
      Button(L.brief) { synthesize(.brief) }.accessibilityIdentifier("board.tableKanban.brief")
      Button(AtlasL10n.Lens.composeEssay) { composeEssay() }
        .accessibilityIdentifier("board.tableKanban.composeEssay")
      Button(AtlasL10n.Lens.lock) { lockSelectedForRecall() }
        .accessibilityIdentifier("board.tableKanban.lockRecall")
      Rectangle().fill(AtlasPalette.line.opacity(0.45)).frame(width: 1, height: 16).accessibilityHidden(true)
      Button { selectedIDs.removeAll() } label: {
        Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).frame(width: 14)
      }
      .accessibilityLabel(AtlasL10n.BoardBatch.clearSelection)
      .accessibilityIdentifier("board.tableKanban.clearSelection")
    }
    .buttonStyle(AtlasChipButtonStyle())
    .padding(.horizontal, 12).padding(.vertical, 7)
    .atlasFloatingBar()
    .overlay {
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
  }

  private func laneAccent(_ column: BoardKanbanColumn) -> Color {
    if column.grouping == .byStatus {
      return statusInk(column.statusName)
    }
    return column.regionID == nil ? AtlasPalette.umber : AtlasPalette.blueInk
  }

  private func lanes(_ visible: [BoardTableRow]) -> some View {
    let columns = BoardTableProjection.kanbanColumns(from: visible, regions: board.regions, grouping: grouping,
      unclassifiedLabel: grouping == .byStatus ? L.unclassified : L.ungrouped)
    return ScrollView(.horizontal) {
      HStack(alignment: .top, spacing: 14) {
        ForEach(columns) { column in
          let accent = laneAccent(column)
          let isTargeted = dropTargetColumnID == column.id
          VStack(spacing: 10) {
            HStack(spacing: 8) {
              Circle().fill(accent.opacity(0.9)).frame(width: 7, height: 7)
              Text(column.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(AtlasPalette.ink)
                .lineLimit(1)
              Spacer()
              Text(verbatim: "\(column.rows.count)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(accent.opacity(0.12), in: Capsule(style: .circular))
            }
            .padding(.horizontal, 2)
            ScrollView {
              LazyVStack(spacing: 10) {
                ForEach(column.rows) { row in
                  tile(row, columns: columns, current: column.id).draggable(row.id)
                }
              }
              .padding(.vertical, 2)
            }
            Button {
              board.createTableCard(in: column)
              query = ""; status = nil; tag = nil; dueOnly = false
            } label: {
              Label(L.add, systemImage: "plus")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AtlasPalette.umber)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(AtlasPalette.paper.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.75)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("board.tableKanban.add." + column.id)
          }
          .padding(12).frame(width: 278).frame(maxHeight: .infinity)
          .background(
            (isTargeted ? AtlasPalette.gold.opacity(0.12) : AtlasPalette.paperInset.opacity(0.9)),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
          )
          .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .fill(accent.opacity(0.65))
              .frame(height: 2.5)
              .padding(.horizontal, 14)
          }
          .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .strokeBorder(
                isTargeted ? AtlasPalette.linkGold : AtlasPalette.line.opacity(0.55),
                lineWidth: isTargeted ? 1.5 : 0.75
              )
          }
          .contentShape(Rectangle())
          .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, visible.contains(where: { $0.id == id }) else { return false }
            board.moveRow(id, to: column)
            return true
          } isTargeted: { targeted in
            dropTargetColumnID = targeted ? column.id : (dropTargetColumnID == column.id ? nil : dropTargetColumnID)
          }
        }
      }
      .padding(.bottom, 4)
    }.accessibilityElement(children: .contain).accessibilityIdentifier("board.tableKanban.kanban")
  }

  private func tile(_ row: BoardTableRow, columns: [BoardKanbanColumn], current: String) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .top, spacing: 7) {
        checkbox(row)
        jump(row)
        Menu {
          ForEach(columns) { destination in
            Button(destination.title) { board.moveRow(row.id, to: destination) }.disabled(destination.id == current)
          }
        } label: {
          Image(systemName: "arrow.right.square")
            .font(.system(size: 12))
            .foregroundStyle(AtlasPalette.umber)
        }
        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L.move)
        .accessibilityIdentifier("board.tableKanban.move." + row.id)
      }
      if !row.customTags.isEmpty {
        HStack(spacing: 5) {
          ForEach(row.customTags.prefix(3), id: \.self) { tagName in
            let isFiltered = tag == tagName
            Button { tag = isFiltered ? nil : tagName } label: {
              Text(verbatim: "#" + tagName)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isFiltered ? AtlasPalette.blueInk : AtlasPalette.umber)
                .lineLimit(1)
                .padding(.horizontal, 6.5).padding(.vertical, 2.5)
                .background(
                  isFiltered ? AtlasPalette.blueInk.opacity(0.12) : AtlasPalette.paperInset,
                  in: Capsule(style: .circular)
                )
                .overlay {
                  Capsule(style: .circular).strokeBorder(
                    isFiltered ? AtlasPalette.blueInk.opacity(0.35) : AtlasPalette.line.opacity(0.45),
                    lineWidth: 0.6
                  )
                }
            }
            .buttonStyle(.plain)
          }
        }
      }
      HStack(spacing: 6) {
        if grouping == .byRegion { statusPill(row.primaryStatus) }
        if row.isSynthesis || row.hasPDFSource { tagPill(row.kindLabel, active: true) }
        else if board.isPDFRow(row) { tagPill("PDF", active: true) }
        if row.isRecallDue {
          Image(systemName: "lock.fill")
            .font(.system(size: 10))
            .foregroundStyle(AtlasPalette.linkGold)
        }
        Spacer()
        Label(String(row.linkCount), systemImage: "link")
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(AtlasPalette.umber)
          .accessibilityLabel(AtlasL10n.Synthesis.links(row.linkCount))
      }
    }
    .padding(12)
    .paperSheet(cornerRadius: 11, elevated: true)
  }
}
