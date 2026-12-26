import AtlasCore
import SwiftUI

extension MapOverview {
  // MARK: - Regions and groups

  func mineral(for regionID: String?) -> AtlasPalette.RegionStyle {
    AtlasPalette.regionStyles[regionID.flatMap { regionInks[$0] } ?? 0]
  }

  func regionFrame(_ r: CanvasRegion) -> CGRect {
    if let resizeRegion, resizeRegion.id == r.id {
      let frame = resizeRegion.frame
      return CGRect(x: camera.x + frame.minX * camera.zoom, y: camera.y + frame.minY * camera.zoom,
        width: frame.width * camera.zoom, height: frame.height * camera.zoom)
    }
    let delta =
      regionTree.belongsToSelection(r.id, selected: selectedRegions)
      ? (regionDrag == .zero ? drag : regionDrag) : .zero
    return CGRect(
      origin: CGPoint(
        x: camera.x + r.frame.minX * camera.zoom + delta.width,
        y: camera.y + r.frame.minY * camera.zoom + delta.height),
      size: CanvasRegionChrome.displaySize(r, zoom: camera.zoom))
  }

  func regionDrop(at point: CGPoint) -> String? {
    regions.reversed().first { r in
      !regionTree.hides(r) && r.topicID != nil
        && !r.collapsed && regionFrame(r).contains(point)
    }?.id
  }

  private func pickRegion(_ r: CanvasRegion) {
    if s.assistantUnpinned { s.assistantUnpinned = false }
    focusLayout()
    if NSEvent.modifierFlags.contains(.shift) {
      if !selectedRegions.insert(r.id).inserted { selectedRegions.remove(r.id) }
    } else {
      selectedRegions = [r.id]
      selection = []
    }
    inspected = nil
  }

  @ViewBuilder func regionLayer(_ nearby: [CanvasRegion]) -> some View {
    ForEach(nearby) { r in
      let rect = regionFrame(r)
      CanvasRegionChrome(
        region: r, size: rect.size, selected: selectedRegions.contains(r.id),
        accepting: activeDrop == r.id,
        canAccept: drag != .zero && selectedRegions.isEmpty && selection.count == 1
          && r.topicID != nil, externalEdges: externalEdgeCounts[r.id] ?? 0,
        designBoard: boardRegions.contains(r.id), zoom: camera.zoom,
        presentationZoom: { gestureCamera.usingBoardTiles ? camera.zoom : (gestureCamera.target?.zoom ?? camera.zoom) },
        select: { pickRegion(r) },
        track: { delta in
          if !selectedRegions.contains(r.id) {
            if !NSEvent.modifierFlags.contains(.shift) {
              selection = []
              selectedRegions = []
            }
            selectedRegions.insert(r.id)
          }
          if regionDrag == .zero { clearHover() }
          trackSnap(delta, regionsOnly: true)
        },
        finish: { delta in
          guard !snapCancelled else { clearSnap(); return }
          focusLayout()
          let final = snapSelection(delta, regionsOnly: true,
            bypassSnap: NSEvent.modifierFlags.contains(.command)).screenTranslation
          clearSnap()
          recordMove { id in
            try store.moveCanvasSelection(
              regionIDs: selectedRegions, placementIDs: Set(selection),
              dx: final.width / camera.zoom, dy: final.height / camera.zoom, batchID: id)
          }
        },
        toggle: {
          changePresentation(hiding: { id in
            !r.collapsed && regionTree.belongsToSelection(entries.first { $0.id == id }?.regionID, selected: [r.id])
          }) {
            update {
              if directoryUnfolded.remove(r.id) == nil {
                try store.setRegionCollapsed(r.id, collapsed: !r.collapsed)
              }
            }
          }
        }, edit: { startRegionRename(r) }, tidy: { tidyLayout(region: r.id) },
        tour: !presentationMode.wrappedValue && canStartBoardTour && editingRegion != r.id ? { startBoardTour(in: r) } : nil,
        askAI: presentationMode.wrappedValue ? nil : {
          selectedRegions = [r.id]; selection = []; s.assistantUnpinned = false; s.assistantShown = true
        },
        review: { openReviewBubble(r.id, mode: .add) },
        ungroup: { update { try store.deleteMapRegion(r.id); selectedRegions.remove(r.id); showUndoNotice(AtlasL10n.Boards.ungroup) } },
        resize: { edges, delta, finished in
          let frame = edges.resize(r.frame, by: CGSize(width: delta.width / camera.zoom, height: delta.height / camera.zoom))
          if finished {
            resizeRegion = nil
            focusLayout()
            update { try store.resizeMapRegion(r.id, frame: frame); showUndoNotice(AtlasL10n.Groups.已调整分组) }
          } else {
            if resizeRegion == nil { clearHover() }
            resizeRegion = (r.id, frame)
          }
        }, mineral: mineral(for: r.id)
      )
      .atlasArrivalHalo(active: arrivalPulseID == r.id, cornerRadius: 12)
      .overlay(alignment: .topLeading) {
        if editingRegion == r.id {
          TextField(AtlasL10n.Groups.分组名称, text: $regionTitle)
            .textFieldStyle(.plain).font(AtlasTypeface.reading.font(13).weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(width: min(196, max(112, rect.width - 12)))
            .background(AtlasPalette.titlePaper, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(AtlasPalette.linkGold.opacity(0.6), lineWidth: 0.75) }
            .focused($regionTitleFocused)
            .accessibilityIdentifier("canvas.group.name")
            .onSubmit { finishRegionRename(commit: true) }
            .onExitCommand { finishRegionRename(commit: false) }
            .task {
              regionTitleFocused = true
              await Task.yield()
              if editingRegion == r.id, regionTitleFocused,
                let editor = coordinates.surface?.window?.firstResponder as? NSTextView, editor.isFieldEditor {
                editor.selectAll(nil)
              }
            }
            .offset(x: r.collapsed ? 6 : 11, y: r.collapsed ? 4 : 8)
        }
      }
      .opacity(boardRevealGroups.contains(r.id) ? 0 : 1)
      .offset(x: rect.minX, y: rect.minY)
    }
  }

  func semanticWatermarks(_ nearby: [CanvasRegion]) -> some View {
    ForEach(nearby.filter { !$0.collapsed && editingRegion != $0.id && !boardRevealGroups.contains($0.id) }) { region in
      let rect = regionFrame(region)
      let style = mineral(for: region.id)
      let size = min(15.5, max(12.5, 30 * camera.zoom))
      HStack(spacing: 4) {
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        Image(systemName: "mountain.2.fill").font(.system(size: 10)).foregroundStyle(style.stroke)
        Text(region.title).font(AtlasTypeface.reading.font(size).weight(.bold)).lineLimit(1)
      }
      .foregroundStyle(style.badgeInk)
      .padding(.horizontal, 5).padding(.vertical, 1.5)
      .background(style.badgeBg, in: Capsule())
      .overlay { Capsule().strokeBorder(style.stroke.opacity(0.48), lineWidth: 0.75) }
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: max(120, rect.width - 12), height: 0, alignment: .bottomLeading)
      .offset(x: rect.minX + 10, y: rect.minY - 6)
      .accessibilityHidden(true)
      .allowsHitTesting(false)
    }
  }

  func createGroup(at point: CGPoint? = nil, existingTopic: String? = nil) {
    settleGestureCamera()
    let bounds = chosen.map { CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: size($0)) }
      .reduce(CGRect.null) { $0.union($1) }
    let center = worldPoint(point ?? CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
    let width = min(620, max(220, canvasSize.width / camera.zoom * 0.6))
    let height = min(420, max(160, canvasSize.height / camera.zoom * 0.55))
    let frame = bounds.isNull
      ? CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
      : CGRect(x: bounds.minX - 28, y: bounds.minY - 44, width: max(220, bounds.width + 56),
          height: max(160, bounds.height + 72))
    let title = (map?.topics.first { $0.id == existingTopic })?.title ?? AtlasL10n.Groups.新分组
    update {
      let id = try store.createMapRegion(title: title, topicID: existingTopic, frame: frame,
        placementIDs: Set(selection))
      selection = []
      selectedRegions = [id]
      focusedReader = nil
      regionTitle = title
      editingRegion = id
      newGroupBatch = try store.latestCanvasEditID()
      showUndoNotice(AtlasL10n.Groups.已新建分组)
    }
  }

  private func startRegionRename(_ region: CanvasRegion) {
    pickRegion(region)
    regionTitle = region.title
    newGroupBatch = nil
    editingRegion = region.id
  }

  func finishRegionRename(commit: Bool) {
    guard let id = editingRegion else { return }
    let name = regionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let creationBatch = newGroupBatch
    newGroupBatch = nil
    editingRegion = nil
    if commit, !name.isEmpty, regionTree.regions[id]?.title != name {
      update {
        if let creationBatch, try store.nameNewMapRegion(id, title: name, creationBatch: creationBatch) {
          showUndoNotice(AtlasL10n.Groups.已新建分组)
        } else {
          try store.renameMapRegion(id, title: name)
          showUndoNotice(AtlasL10n.Groups.已重命名分组)
        }
      }
    }
    focusLayout()
  }

  @ViewBuilder func groupActions(_ subject: [MapEntry]) -> some View {
    Button(AtlasL10n.Groups.新建分组) {
      if !subject.isEmpty { selection = subject.map(\.id) }
      createGroup()
    }
    if !regions.isEmpty && !subject.isEmpty {
      Menu(AtlasL10n.Groups.归入分组) {
        ForEach(regions.filter { $0.topicID != nil }) { region in
          Button(region.title) {
            update {
              try store.joinMapRegion(placementIDs: Set(subject.map(\.id)), regionID: region.id,
                origin: CGPoint(x: region.frame.minX + 24, y: region.frame.minY + 44))
            }
          }
        }
      }
    }
    if subject.contains(where: { $0.regionID != nil }) {
      Button(AtlasL10n.Groups.移出分组) {
        update {
          try store.leaveMapRegions(placementIDs: Set(subject.filter { $0.regionID != nil }.map(\.id)))
          showUndoNotice(AtlasL10n.Feedback.已移出分组)
        }
      }
    }
    if subject.count == 1, let entry = subject.first {
      let memberships = placementTopics[entry.id] ?? []
      let groups = (map?.topics ?? []).filter { memberships.contains($0.id) }
      if !groups.isEmpty {
        Menu(AtlasL10n.Groups.移出同类分组) {
          ForEach(groups) { group in
            Button(group.title) {
              update {
                try store.leaveMapTopic(placementID: entry.id, topicID: group.id)
                showUndoNotice(AtlasL10n.Feedback.已移出分组)
              }
            }
          }
        }
      }
    }
    if let id = selectedRegions.first, selectedRegions.count == 1, let region = regionTree.regions[id] {
      Button(AtlasL10n.Groups.重命名分组) { startRegionRename(region) }
      Button(AtlasL10n.Canvas.整理排版) { tidyLayout(region: id) }
      Button(AtlasL10n.Canvas.边界适合内容) {
        let cards = entries.filter { regionTree.belongsToSelection($0.regionID, selected: [id]) }
        let groups = regions.filter { $0.id != id && regionTree.belongsToSelection($0.parentID, selected: [id]) }
        let bounds = (cards.map(reserved) + groups.map(\.frame)).reduce(CGRect.null) { $0.union($1) }
        if !bounds.isNull { update { try store.resizeMapRegion(id, frame: bounds.insetBy(dx: -28, dy: -48)) } }
      }
      Menu(AtlasL10n.Groups.上级分组) {
        Button(AtlasL10n.Groups.未分组) { update { try store.setRegionParent(id, parentID: nil) } }
        ForEach(regions.filter { !regionTree.belongsToSelection($0.id, selected: [id]) }) { parent in
          Button(parent.title) { update { try store.setRegionParent(id, parentID: parent.id) } }
        }
      }
      if let topic = region.topicID {
        Button(AtlasL10n.Groups.新建同类分组) { createGroup(existingTopic: topic) }
      }
    }
  }

  // MARK: - Layout

  func size(_ e: MapEntry) -> CGSize {
    if e.page != nil { return reserved(e).size }
    if let board = e.board {
      let base = reserved(e).size
      guard e.id == resizeID else { return base }
      let width = max(150, base.width + resizeDelta.width)
      return CGSize(width: width, height: board.aspect.map { width / $0 + (blackboard.enabled || board.presentation == .blackboardImage ? 0 : 32) } ?? max(80, base.height + resizeDelta.height))
    }
    guard readingEntry(e) else { return CGSize(width: CanvasFootprint.preview.width, height: compactHeights[e.id] ?? CanvasFootprint.preview.height) }
    let base = reserved(e).size
    let delta = e.id == resizeID ? resizeDelta : .zero
    return CGSize(width: max(320, base.width + delta.width), height: max(220, base.height + delta.height))
  }

  func reserved(_ e: MapEntry) -> CGRect {
    var rect = CanvasFootprint.reserved(e, measuredHeight: answerHeights[e.id].map { CGFloat($0) })
    // Preserve manual sizing and the full editor height. Saved questions use the composer footprint.
    if compactQuestions.contains(e.id), e.readingHeight == nil || e.readingHeight == CanvasFootprint.question.height {
      rect.size.height = 232
    }
    if e.board?.role == .table, let height = compactTableHeights[e.id] { rect.size.height = height }
    return rect
  }

  func refreshCompactHeights(for target: String? = nil) {
    var heights: [String: CGFloat] = target == nil ? [:] : compactHeights
    for entry in entries where entry.page == nil && entry.board == nil {
      if target == nil || target == entry.target { heights[entry.id] = compactHeight(entry) }
    }
    compactHeights = heights
  }

  private func compactHeight(_ entry: MapEntry) -> CGFloat {
    func lines(_ text: String, width: Int, maximum: Int) -> Int {
      guard !text.isEmpty else { return 0 }
      return min(maximum, text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { count, line in
        let units = line.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
        return count + max(1, (units + width - 1) / width)
      })
    }
    let titleRows = max(1, lines(title(entry), width: 31, maximum: 2))
    let previewRows = file(entry) != nil ? 1 : lines(previewText(entry), width: 34, maximum: 3)
    let versionRow = file(entry) != nil || writingLabels[entry.id] != nil ? 17.0 : 0
    return 68 + 17 * CGFloat(titleRows - 1) + 21 * CGFloat(previewRows) + versionRow
  }

  func layoutSizes() -> [String: CGSize] {
    Dictionary(uniqueKeysWithValues: entries.map { ($0.id, size($0)) })
  }

  func available(at point: CGPoint, size: CGSize) -> CGPoint {
    let occupied = entries.map(reserved) + regions.filter { $0.parentID == nil }.map(\.frame) + (visitingPage.map { [reserved($0)] } ?? []) + drafts.map {
      CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: CanvasFootprint.question)
    }
    return CanvasFootprint.available(near: point, size: size, obstacles: occupied,
      viewport: CGSize(width: canvasSize.width / camera.zoom, height: canvasSize.height / camera.zoom))
  }

  func obstructed(_ e: MapEntry, size: CGSize) -> Bool {
    let target = CGRect(origin: reserved(e).origin, size: size)
    return entries.contains { $0.id != e.id && reserved($0).intersects(target) }
  }

  func answerMeasured(_ entry: MapEntry, height: Double, wide: Bool) {
    guard !wide, height.isFinite, height > 0 else { return }
    let previous = answerHeights[entry.id]
    let before = reserved(entry).height
    guard abs((previous ?? 0) - height) > 1 else { return }
    let next = CanvasFootprint.reserved(entry, measuredHeight: height)
    guard entry.readingHeight == nil, previous == nil || next.height > before,
      entries.contains(where: { $0.id == entry.id }), readingEntry(entry) else {
      answerHeights[entry.id] = height
      return
    }
    var dimensions = layoutSizes()
    dimensions[entry.id] = next.size
    withAnimation(AtlasMotion.layout(reduceMotion)) {
      answerHeights[entry.id] = height
      s.perform {
        if let batch = try store.makeCanvasRoom(for: [entry.id], sizes: dimensions, continuing: answerRoomBatch[entry.id]) {
          answerRoomBatch[entry.id] = batch
          update()
        }
      }
    }
  }

  func tidyLayout(region: String? = nil) {
    focusLayout()
    let sizes = layoutSizes()
    withAnimation(AtlasMotion.layout(reduceMotion)) {
      update {
        if try store.tidyCanvasLayout(region: region, sizes: sizes) { showUndoNotice(AtlasL10n.Canvas.已整理排版) }
        else { pasteNotice = AtlasL10n.Canvas.排版已整齐 }
      }
    }
  }

  func arrangeOverlap(_ anchor: MapEntry, selected: [MapEntry]? = nil) {
    let neighbours = (selected ?? entries.filter { reserved($0).intersects(reserved(anchor)) })
      .filter { $0.id != anchor.id }
    let targets = Set(neighbours.map(\.id))
    let activeReaders = editingPlacements.union(selectingReaders.keys).union(mapPDFSelection.keys)
    guard targets.count <= 20, targets.isDisjoint(with: activeReaders) else {
      s.error = AtlasL10n.Canvas.请缩小所选范围
      return
    }
    let sizes = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, reserved($0).size) })
    let runs = Dictionary(uniqueKeysWithValues: ([anchor] + neighbours).compactMap { entry in
      run(entry).map { (entry.id, $0.id) }
    })
    focusLayout()
    withAnimation(AtlasMotion.layout(reduceMotion)) {
      update {
        try store.arrangeOverlap(anchor: anchor.id, neighbours: targets, sizes: sizes,
          cameraOrigin: CGPoint(x: camera.x, y: camera.y), zoom: camera.zoom, displayedRuns: runs)
        showUndoNotice(AtlasL10n.Canvas.已排开重叠)
      }
    }
  }

  // MARK: - Organization preview

  struct OrganizationVisit {
    let origin: CanvasLocation
    let unfolded: Set<String>
    let located: String?
    let run: String?
  }

  var showingOrganization: Binding<Bool> {
    canvasOrganization
  }

  func startCanvasDiffPreview(_ plan: OrganizationPlan, picked: Set<String>) {
    reopenOrganizationPlanID = nil
    let preview = CanvasOrganizationPreview(plan: plan, selectedEditIDs: picked, showingAfter: true)
    let affected = Set(plan.edits.flatMap { [$0.target, $0.peer].compactMap { $0 } })
    for entry in entries where affected.contains(entry.id) {
      if regionTree.collapsedOwner(of: entry.regionID) != nil {
        revealAncestors(of: entry.regionID)
      }
    }
    let bounds = preview.worldBounds(entries: entries, entrySize: size)
    if !bounds.isNull, canvasSize.width > 120, canvasSize.height > 140 {
      rememberLocation()
      var next = camera
      let fitted = min(1.0, max(MapCamera.minimumZoom, min(
        (canvasSize.width - 96) / max(240, bounds.width),
        (canvasSize.height - 160) / max(160, bounds.height)
      )))
      next.overview = false
      next.zoom = fitted
      next.x = (canvasSize.width - bounds.width * fitted) / 2 - bounds.minX * fitted
      next.y = (canvasSize.height - 84 - bounds.height * fitted) / 2 - bounds.minY * fitted
      glideCamera(to: next)
    }
    withAnimation(AtlasMotion.layout(reduceMotion)) {
      canvasDiffPreview = preview
    }
  }

  func applyCanvasDiffPreview() {
    guard let preview = canvasDiffPreview else { return }
    s.perform {
      let subset = preview.plan.edits.filter { preview.selectedEditIDs.contains($0.id) }
      guard !subset.isEmpty else { return }
      let approved = try subset.count == preview.plan.edits.count
        ? preview.plan
        : store.reviseOrganization(preview.plan.id, edits: subset)
      _ = try store.applyOrganization(approved.id)
      withAnimation(AtlasMotion.layout(reduceMotion)) {
        canvasDiffPreview = nil
        appliedLayout = approved.id
        update()
      }
    }
  }

  func abandonCanvasDiffPreview() {
    withAnimation(AtlasMotion.surface(reduceMotion)) {
      canvasDiffPreview = nil
    }
  }

  func finishOrganization() {
    if let next = organizationQuestion {
      organizationQuestion = nil
      collectingFor = nil
      let entry = next.source.flatMap { source in
        entries.first { $0.id == source.id && $0.target == source.target }
      }
      if let entry, regionTree.collapsedOwner(of: entry.regionID) != nil || !frame(entry).intersects(CGRect(origin: .zero, size: canvasSize)) {
        rememberLocation()
        revealAncestors(of: entry.regionID)
        positionAtEntrance(entry)
      }
      compose(from: entry, reference: next.reference)
      return
    }
    guard let ids = organizationLocation else { return }
    organizationLocation = nil
    let members = entries.filter { ids.contains($0.id) }
    guard !members.isEmpty, canvasSize.width > 72, canvasSize.height > 64 else { return }
    if organizationVisit == nil {
      let origin = CanvasLocation(camera: camera, selection: selection, regions: selectedRegions, focus: focusedReader)
      organizationVisit = OrganizationVisit(origin: origin, unfolded: directoryUnfolded, located: locatedEntryID, run: taskRunID)
      backStack.append(.organization(origin.camera))
    }
    var ancestors = Set<String>()
    for entry in members {
      var next = entry.regionID
      while let id = next, ancestors.insert(id).inserted { next = regionTree.regions[id]?.parentID }
    }
    directoryUnfolded.formUnion(ancestors)
    update()
    selection = members.map(\.id)
    selectedRegions = []
    focusedReader = nil
    inspected = nil
    let bounds = members.reduce(CGRect.null) { $0.union(reserved($1)) }
    if let next = framedCamera(bounds, inset: 40, maxZoom: 1.1, overview: true) {
      glideCamera(to: next, duration: 0.42)
    }
  }

  func returnFromOrganization() {
    guard let visit = organizationVisit else { return }
    organizationVisit = nil
    backStack.removeAll { if case .organization = $0 { return true }; return false }
    directoryUnfolded = visit.unfolded
    update()
    let ids = Set(entries.map(\.id))
    selection = visit.origin.selection.filter(ids.contains)
    selectedRegions = visit.origin.regions.intersection(regions.map(\.id))
    focusedReader = visit.origin.focus.flatMap { ids.contains($0) ? $0 : nil }
    locatedEntryID = visit.located.flatMap { ids.contains($0) ? $0 : nil }
    taskRunID = locatedEntryID == nil ? nil : visit.run
    glideCamera(to: visit.origin.camera, persistTarget: true)
  }
}
