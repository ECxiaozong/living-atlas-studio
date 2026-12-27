import AppKit
import AtlasCore
import SwiftUI

private struct CanvasSelectionBar<Content: View>: View {
  let rect: CGRect
  let bounds: CGSize
  @ViewBuilder var content: Content
  @ViewState private var measured: CGSize = .zero

  var body: some View {
    let half = measured.width > 0 ? measured.width / 2 + 8 : bounds.width / 2
    let offset = measured.height / 2 + 12
    AtlasFlowLayout(spacing: 2) { content }
      .labelStyle(.titleAndIcon)
      .menuStyle(.button).menuIndicator(.hidden)
      .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 6))
      .atlasFloatingBar()
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGSize.self) { $0.size } action: { measured = $0 }
      .accessibilityIdentifier("canvas.selection.actions")
      .frame(width: max(0, bounds.width - 16))
      .position(x: min(max(half, rect.midX), bounds.width - half),
        y: rect.minY > 2 * offset ? rect.minY - offset : min(bounds.height - offset, rect.maxY + offset))
  }
}

extension MapOverview {
  // MARK: - Selection and gestures

  func select(_ e: MapEntry) {
    if s.assistantUnpinned { s.assistantUnpinned = false }
    if let source = connectFrom.flatMap({ id in entries.first { $0.id == id } }), source.id != e.id {
      connect(source, e)
      return
    }
    if NSEvent.modifierFlags.contains(.shift) {
      if selection.contains(e.id) {
        selection.removeAll { $0 == e.id }
      } else {
        selection.append(e.id)
      }
    } else {
      selection = [e.id]
      selectedRegions.removeAll()
    }
    inspected = nil
  }

  func clearHover() {
    if hoveredEntry != nil { hoveredEntry = nil }
    if hoveredConnectEntry != nil { hoveredConnectEntry = nil }
  }

  var acceptsCardHover: Bool {
    gestureCamera.target == nil && !gestureCamera.needsSave && gestureCamera.frozenReaders == nil
      && !cameraGlide.isRunning && drag == .zero && regionDrag == .zero && resizeID == nil
      && resizeRegion == nil && directConnectDrag == nil && !holdingSpace
  }

  func trackHover(_ id: String, inside: Bool) {
    guard acceptsCardHover else { return }
    if inside {
      guard hoveredEntry != id else { return }
      hoveredEntry = id
      offer(.move)
    } else {
      guard hoveredEntry == id else { return }
      hoveredEntry = nil
    }
    #if DEBUG
    coordinates.surface?.hoverChanged?()
    #endif
  }

  private struct HeaderGrip: ViewModifier {
    let enabled: Bool
    @ViewState private var hovering = false

    func body(content: Content) -> some View {
      content.overlay(alignment: .trailing) {
        if enabled && hovering {
          AtlasGripIcon(prominent: false).opacity(0.48)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }.onHover { hovering = $0 }
    }
  }

  private func titleDrag(_ e: MapEntry) -> some Gesture {
    DragGesture(minimumDistance: 3, coordinateSpace: .named("atlas-region-map"))
      .updating($trackingCardDrag) { _, active, _ in active = true }
      .onChanged { value in
        if focusedReader != e.id { focusedReader = e.id }
        if !selection.contains(e.id) {
          selection = [e.id]
          selectedRegions = []
        }
        trial.action("move-node")
        noteCanvasMotion(cameraMoved: false)
        trackSnap(value.translation, regionsOnly: false)
        activeDrop = !snapCancelled && selection.count == 1 && selectedRegions.isEmpty ? regionDrop(at: value.location) : nil
      }
      .onEnded { value in
        finishCardDrag(e, raw: value.translation, bypassSnap: NSEvent.modifierFlags.contains(.command))
      }
  }

  func finishCardDrag(_ e: MapEntry, raw: CGSize, bypassSnap: Bool) {
    guard !snapCancelled else { clearSnap(); return }
    focusLayout()
    let batch = chosen
    let target = activeDrop
    let final = snapSelection(raw, regionsOnly: false, bypassSnap: bypassSnap).screenTranslation
    clearSnap()
    let dx = final.width / camera.zoom
    let dy = final.height / camera.zoom
    recordMove { id in
      if let target, batch.count == 1, target != e.regionID {
        try store.joinMapRegion(placementID: e.id, regionID: target, x: e.x + dx, y: e.y + dy, batchID: id)
      } else if !selectedRegions.isEmpty {
        try store.moveCanvasSelection(regionIDs: selectedRegions, placementIDs: Set(selection), dx: dx, dy: dy, batchID: id)
      } else {
        let leaving = batch.filter { entry in
          guard let id = entry.regionID, let region = regionTree.regions[id], !region.collapsed else { return false }
          let title = CGPoint(x: entry.x + dx + 18, y: entry.y + dy + 16)
          return !region.frame.contains(title)
        }.map(\.id)
        try store.moveMapEntries(batch, dx: dx, dy: dy, batchID: id, leavingGroups: Set(leaving))
      }
    }
  }

  func previewOffset(_ entry: MapEntry) -> CGSize {
    if let diff = canvasDiffPreview {
      return diff.offset(for: entry, zoom: camera.zoom)
    }
    return .zero
  }

  @ViewBuilder private func selectionActions(_ subject: [MapEntry]) -> some View {
    if subject.count == 1, let entry = subject.first {
      if canBranch(entry) { Button(AtlasL10n.Canvas.追问) { branchFromCard(entry) } }
      boardActions(entry)
      if let answer = run(entry) { Button(AtlasL10n.Canvas.专注阅读) { s.openQuestion(answer) } }
      Button(AtlasL10n.Canvas.聚焦脉络) { setThreadFocus(entry.id) }
      let viewport = CGRect(origin: .zero, size: canvasSize)
      let remote = (connectedEntrances[entry.id] ?? []).filter { !viewport.intersects(displayedEndpoint($0)) }
      if !remote.isEmpty {
        Menu(AtlasL10n.Canvas.相连材料) {
          ForEach(remote) { item in
            Button(title(item)) {
              rememberLocation()
              revealAncestors(of: item.regionID)
              focusEntry(item)
            }
          }
        }
      }
    }
    if subject.count == 2, subject[0].target != subject[1].target {
      Button(AtlasL10n.Canvas.建立连线) { connect(subject[0], subject[1]) }
    }
    if subject.count > 1, let first = subject.first {
      Button(AtlasL10n.Canvas.排开所选) { arrangeOverlap(first, selected: subject) }
    }
    groupActions(subject)
    Divider()
    Button(AtlasL10n.Canvas.整理所选) {
      if !subject.isEmpty { selection = subject.map(\.id); selectedRegions = [] }
      canvasOrganization.wrappedValue = true
    }
    if !subject.isEmpty {
      Button(AtlasL10n.Canvas.复制卡片引用) {
        s.perform { try installObjects(CanvasPasteboard(workspace: store.workspaceID, references: subject.map(entranceReference)), at: materialOrigin()) }
      }
      if subject.count == 1, let entry = subject.first {
        if let card = boardCards[entry.target], entry.board != nil {
          let text = BoardCopyContent.cardCopyText(title: card.title, body: card.body, ocr: card.ocr)
          if !text.isEmpty {
            Button(AtlasL10n.Board.复制正文) {
              s.perform { try copyMarkdown(text, notice: AtlasL10n.Board.已复制内容) }
            }
          }
        }
        Button(AtlasL10n.Share.copyObsidianNote) {
          s.perform {
            let note = try ObsidianVaultExporter.exportCardNote(store: store, cardID: entry.id)
            try copyMarkdown(note, notice: AtlasL10n.Share.copiedObsidianNote)
          }
        }
        Button(AtlasL10n.Share.copyWikiLink) {
          s.perform {
            let link = BoardInlineMarkdown.wikiLink(title: title(entry), fallback: entry.id)
            try copyMarkdown(link, notice: AtlasL10n.Share.copiedWikiLink)
          }
        }
      }
      if subject.count == 1, let entry = subject.first, item(entry)?.kind == .markdown {
        Button(AtlasL10n.Canvas.创建独立副本) {
          s.perform {
            let copy = try store.deriveMarkdown(placement: entry.id, at: materialOrigin())
            openOnMap(copy.id, center: true)
          }
        }
      }
      if subject.count == 1, let entry = subject.first, !regions.isEmpty {
        Menu(AtlasL10n.Groups.复制引用到分组) {
          ForEach(regions.filter { $0.topicID != nil }) { region in
            Button(region.title) { update { _ = try store.copyMapEntrance(placementID: entry.id, regionID: region.id) } }
          }
        }
      }
      Button(AtlasL10n.Canvas.移出画布2) { update { try store.removeMapEntries(subject); showUndoNotice(AtlasL10n.Feedback.已移出画布) } }
    }
  }

  @ViewBuilder var contextCapsule: some View {
    let showOutline = canOpenOutline && (!entries.isEmpty || !regions.isEmpty)
    if showOutline || focusedThread != nil || hasReturn {
      HStack(spacing: 5) {
        if showOutline {
          Button(action: openBoardOutline) {
            Image(systemName: "list.bullet.indent").frame(width: 15)
          }
          .keyboardShortcut("o", modifiers: [.command, .shift])
          .help("\(AtlasL10n.Outline.title) (⇧⌘O)")
          .accessibilityLabel(AtlasL10n.Outline.title)
        }
        if hasReturn {
          if showOutline { Divider().frame(height: 15) }
          Button { _ = goBack() } label: {
            HStack(spacing: 6) {
              Label(AtlasL10n.Canvas.返回, systemImage: "arrow.left")
              if backStack.last?.label != nil {
                Text("⌘[").font(.system(size: 10, design: .monospaced)).foregroundStyle(AtlasPalette.umber)
              }
            }
          }
          .accessibilityIdentifier("canvas.back")
          .help(backStack.last?.label.map { "\($0) (⌘[)" } ?? AtlasL10n.Canvas.返回2)
        }
        if let focusedThread, let entry = entries.first(where: { $0.id == focusedThread }) {
          if showOutline || hasReturn { Divider().frame(height: 15) }
          let count = threadMap?.entries.count { regionTree.collapsedOwner(of: $0.regionID) == nil } ?? 0
          Text(AtlasL10n.Canvas.聚焦("\(title(entry))", "\(count)", "\(entries.count)"))
            .lineLimit(1).frame(maxWidth: 208).font(AtlasTypeface.reading.font(12))
          Button { setThreadFocus(nil) } label: { Image(systemName: "xmark") }
            .accessibilityLabel(AtlasL10n.Canvas.退出聚焦).accessibilityIdentifier("canvas.thread.exit")
        }
      }.buttonStyle(AtlasChipButtonStyle()).fixedSize().atlasFloatingBar()
    }
  }

  var boardStudioCapsule: some View {
    HStack(spacing: 3) {
      Button(action: toggleTableKanban) {
        Image(systemName: "tablecells").frame(width: 15)
      }
      .buttonStyle(AtlasChipButtonStyle(emphasized: tableKanbanOpen, horizontalPadding: 6))
      .help(AtlasL10n.Table.view + " (⌥⌘B)")
      .accessibilityLabel(AtlasL10n.Table.view)
      .accessibilityIdentifier("canvas.tableKanban.toggle")
      .disabled(s.commandPalette)
      if canUseSpotlight {
        Button(action: toggleSpotlight) {
          Image(systemName: "line.3.horizontal.decrease.circle").frame(width: 15)
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: showsSpotlight, horizontalPadding: 6))
        .keyboardShortcut("l", modifiers: [.command, .shift])
        .help("\(showsSpotlight ? AtlasL10n.Spotlight.hide : AtlasL10n.Spotlight.show) (⇧⌘L)")
        .accessibilityLabel(showsSpotlight ? AtlasL10n.Spotlight.hide : AtlasL10n.Spotlight.show)
        .accessibilityIdentifier("canvas.spotlight.toggle")
        .disabled(s.commandPalette)
      }

      Button {
        withAnimation(AtlasMotion.surface(reduceMotion)) {
          if sketchBarOpen {
            sketchBarOpen = false
            sketchTool = .select
            sketchController.cancelActive()
            sketchController.stopLaser()
          } else {
            sketchBarOpen = true
            if sketchTool == .select { sketchTool = .pen }
          }
        }
      } label: {
        Image(systemName: "pencil.and.scribble").frame(width: 15)
      }
      .buttonStyle(AtlasChipButtonStyle(emphasized: sketchBarOpen || sketchTool.isDrawing, horizontalPadding: 6))
      .help(AtlasL10n.Craft.sketchToggle)
      .accessibilityLabel(AtlasL10n.Craft.sketchToggle)
      .accessibilityIdentifier("canvas.sketch.toggle")

      if unresolvedReviewCount > 0 || s.boardReviewHubOpen {
        Button {
          withAnimation(AtlasMotion.surface(reduceMotion)) { s.boardReviewHubOpen.toggle() }
        } label: {
          ZStack(alignment: .topTrailing) {
            Image(systemName: "checklist").frame(width: 15)
            if unresolvedReviewCount > 0 {
              Circle().fill(AtlasPalette.terracotta).frame(width: 6, height: 6).offset(x: 3, y: -2)
            }
          }
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: s.boardReviewHubOpen, horizontalPadding: 6))
        .help("\(AtlasL10n.ReviewHub.title) (⇧⌘R)")
        .accessibilityLabel(AtlasL10n.ReviewHub.title)
      }

      if s.classroomControlsVisible && canStartBoardTour {
        let label = selectedTourRegion == nil ? AtlasL10n.Tour.start : AtlasL10n.Tour.startHere
        Divider().frame(height: 15).padding(.horizontal, 1)
        Button(action: toggleBoardTour) {
          Image(systemName: "play.rectangle").frame(width: 15)
        }
        .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 6))
        .help("\(label) (⇧⌘P)")
        .accessibilityLabel(label)
      }
    }
    .fixedSize()
    .atlasFloatingBar()
    .accessibilityIdentifier("canvas.studio.capsule")
  }

  @ViewBuilder private func askAssistantAction(_ entry: MapEntry) -> some View {
    if !presentationMode.wrappedValue {
      Button(AtlasL10n.Collaborator.ask) {
        if !selection.contains(entry.id) { selection = [entry.id] }
        selectedRegions = []; s.assistantUnpinned = false; s.assistantShown = true
      }
    }
  }

  func microBar(near rect: CGRect, in bounds: CGSize) -> some View {
    let reviewTarget = selectedReviewTarget
    return CanvasSelectionBar(rect: rect, bounds: bounds) {
      if presentationMode.wrappedValue {
        if let reviewTarget {
          Button { openReviewBubble(reviewTarget, mode: .add) } label: {
            Label(AtlasL10n.Canvas.记疑问, systemImage: "pin")
          }.help(AtlasL10n.Canvas.记疑问M)
        }
      } else {
        Button { s.assistantShown = true; s.assistantUnpinned = false } label: {
          Label(AtlasL10n.Canvas.askPupu, systemImage: "sparkles")
        }.help(AtlasL10n.Collaborator.ask)
        if chosen.count == 1, let entry = chosen.first, canBranch(entry) {
          Button { _ = coordinates.surface?.branchSelection?() } label: {
            Label(AtlasL10n.Canvas.branch, systemImage: "arrow.branch")
          }.help(AtlasL10n.Canvas.追问)
        }
        if let entry = chosen.first, chosen.count <= 2, entries.count >= 2 {
          Button {
            if chosen.count == 2 { connect(chosen[0], chosen[1]) }
            else { connectFrom = connectFrom == entry.id ? nil : entry.id }
          } label: {
            Label(AtlasL10n.Canvas.link, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
          }.help(AtlasL10n.Canvas.建立连线)
        }
        Menu { groupActions(chosen) } label: {
          Label(AtlasL10n.Groups.分组, systemImage: "rectangle.dashed")
        }.help(AtlasL10n.Groups.分组)
        Menu {
          if let reviewTarget {
            Button { openReviewBubble(reviewTarget, mode: .add) } label: {
              Label(AtlasL10n.Canvas.记疑问M, systemImage: "pin")
            }
            Divider()
          }
          selectionActions(chosen)
        } label: { Image(systemName: "ellipsis") }
          .accessibilityLabel(AtlasL10n.Canvas.更多卡片操作).help(AtlasL10n.Canvas.更多卡片操作)
      }
    }
    .zIndex(11)
  }

  @ViewBuilder func alignmentBar(in pane: CGSize) -> some View {
    let groups = !selectedRegions.isEmpty
    let screen = groups ? Dictionary(uniqueKeysWithValues: regions.filter { selectedRegions.contains($0.id) }.map { ($0.id, regionFrame($0)) })
      : Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, frame($0)) })
    let bounds = screen.values.reduce(CGRect.null) { $0.union($1) }
    if screen.count >= 2 && bounds.intersects(CGRect(origin: .zero, size: pane)) {
      CanvasAlignmentBar(count: screen.count) { action in
        // Preserve the stored double-precision origin; only the displayed size depends on zoom or folding.
        let world = groups ? Dictionary(uniqueKeysWithValues: regions.filter { selectedRegions.contains($0.id) }.map { r in
          let box = regionFrame(r)
          return (r.id, CGRect(origin: r.frame.origin,
            size: CGSize(width: box.width / camera.zoom, height: box.height / camera.zoom)))
        }) : Dictionary(uniqueKeysWithValues: chosen.map { e in
          (e.id, CGRect(origin: CGPoint(x: e.x, y: e.y), size: size(e)))
        })
        update { try store.alignCanvas(action, frames: world, groups: groups) }
        focusLayout()
      }.position(x: max(142, min(pane.width - 142, bounds.midX)), y: max(40, min(pane.height - 32, bounds.minY - 25)))
    }
  }

  // MARK: - Readers

  private var quickEntry: MapEntry? {
    if case .card(let entry) = quickReader { entry } else { nil }
  }

  func openReader(_ target: CanvasReadingTarget, returningToSource: Bool = false) {
    readerReturnsToSource = returningToSource
    quickReader = target
  }

  private func closeReader() {
    quickReader = nil
  }

  func finishReader() {
    if readerReturnsToSource { returnFromSource() }
    readerReturnsToSource = false
    if question != nil && !collecting { questionFocus = UUID() }
  }

  @ViewBuilder func quickReadingContent(_ target: CanvasReadingTarget) -> some View {
    switch target {
    case .card(let entry):
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Button(AtlasL10n.Canvas.返回画布, action: closeReader).buttonStyle(PaperButton(compact: true))
          Spacer()
          Button(AtlasL10n.Canvas.固定在图中) {
            let size = CGSize(width: entry.readingWidth ?? CanvasFootprint.question.width,
              height: entry.readingHeight ?? CanvasFootprint.question.height)
            let point = CanvasFootprint.available(near: reserved(entry).origin, size: size,
              obstacles: entries.filter { $0.id != entry.id }.map(reserved), viewport: canvasSize)
            s.perform {
              try store.pinMapReader(entry, size: size, near: point)
              closeReader()
              rememberLocation()
              update()
              openOnMap(entry.target, preferred: entry.id, center: true)
            }
          }.buttonStyle(PaperButton(primary: true, compact: true))
        }
        card(entry, mounted: true, overlaps: false, wide: true)
      }.padding(18)
    case .task(let id):
      if let task = s.runs.first(where: { $0.id == id }) {
        VStack(alignment: .leading, spacing: 12) {
          AtlasSheetHeader(title: task.question, subtitle: [task.version.map { AtlasL10n.Canvas.版本(String($0)) }, task.statusText]
            .compactMap { $0 }.joined(separator: " · "), icon: "text.book.closed") {
            Button(AtlasL10n.Canvas.返回画布, action: closeReader).buttonStyle(PaperButton(compact: true))
          }
          PaperRule()
          if !task.answer.isEmpty {
            AnswerReader(text: task.answer, streaming: task.status.isActive, stream: s.answerStream(task.id)).id(task.id)
          }
          if task.status == .failed, let reason = task.reason { Text(reason).textSelection(.enabled) }
          Spacer(minLength: 0)
          HStack {
            Button(AtlasL10n.Canvas.专注阅读) { closeReader(); s.openQuestion(task) }.buttonStyle(PaperButton(primary: true, compact: true))
            if task.status.isActive { Button(AtlasL10n.Canvas.停止生成) { s.stop(task) }.buttonStyle(PaperButton(compact: true)) }
          }
        }.padding(22)
      } else {
        Button(AtlasL10n.Canvas.返回画布, action: closeReader).buttonStyle(PaperButton()).padding()
      }
    case .pdf(let source):
      CanvasPDFSourceSheet(source: source, store: store, returnLabel: AtlasL10n.Canvas.返回画布, close: closeReader)
    case .markdown(let source):
      markdownSourceView(source, returnLabel: AtlasL10n.Canvas.返回画布, close: closeReader)
    case .board(let visit):
      BoardSourceSheet(source: visit.source, anchor: visit.anchor, store: store, close: closeReader)
    }
  }

  func readingEntry(_ entry: MapEntry) -> Bool {
    entry.expanded || locatedEntryID == entry.id || interactingReaders.contains(entry.id)
  }

  func changePresentation(hiding: (String) -> Bool, apply: @escaping () -> Void) {
    settleGestureCamera()
    guard let field = coordinates.surface?.window?.firstResponder as? CanvasTextView,
      hiding(field.placementID)
    else { apply(); return }
    let change = { [weak field] in
      awaitingComposition = false
      guard let field, field.saveBeforeHiding?(field.string) != false else { return }
      editorFocus.returningTo = field.placementID
      apply()
    }
    if field.hasMarkedText() {
      awaitingComposition = true
      field.afterComposition = change
    } else {
      change()
    }
  }

  private func holdReader(_ id: String, run: String, active: Bool, in readers: Binding<[String: String]>) {
    if active { readers.wrappedValue[id] = run }
    else if readers.wrappedValue[id] == run { readers.wrappedValue[id] = nil }
  }

  var interactingReaders: Set<String> {
    var held = editingPlacements.union(streamingReaders.keys).union(selectingReaders.keys).union(mapPDFSelection.keys)
    if let id = coordinates.responderPlacement { held.insert(id) }
    if let original = sourceReturn?.entry.id { held.insert(original) }
    if let anchor = question?.sourcePlacementID { held.insert(anchor) }
    if let id = inlineMarkdown?.entrance?.id ?? (searchVisit?.pdf ?? inlineWholePDF)?.entrance?.id { held.insert(id) }
    if drag != .zero { held.formUnion(selection) }
    return held
  }

  func resumeReader(_ entry: MapEntry) {
    let viewport = CGRect(origin: .zero, size: canvasSize)
    let onScreen = visible(viewport)
    let visibleIDs = onScreen.filter { frame($0).intersects(viewport) }.map(\.id)
    var resumed = readers(onScreen).intersection(visibleIDs)
    resumed.insert(entry.id)
    rememberResumedReaders(resumed)
    focusedReader = entry.id
  }

  private func rememberResumedReaders(_ ids: Set<String>) {
    guard ids != resumedReaders else { return }
    resumedReaders = ids
    s.perform { try store.saveViewState(ids.sorted(), key: "map.resumed-readers") }
  }

  func readers(_ onScreen: [MapEntry]) -> Set<String> {
    let held = interactingReaders
    let selected = Set(selection)
    var protected = Set<String>(), priority = [String](), others = [String]()
    for entry in onScreen {
      let active = held.contains(entry.id)
      if active { protected.insert(entry.id) }
      guard entry.page != nil ? !camera.overview : (active || entry.expanded || locatedEntryID == entry.id) else { continue }
      if entry.id == focusedReader { priority.insert(entry.id, at: 0) }
      else if selected.contains(entry.id) { priority.append(entry.id) }
      else { others.append(entry.id) }
    }
    priority.append(contentsOf: others)
    return CanvasHydration.readers(eligible: priority, protected: protected,
      resumed: resumedReaders, whileMoving: gestureCamera.frozenReaders)
  }

  private func selectAnswer(_ run: AtlasRun, from entry: MapEntry, wide: Bool) {
    if guidedAnswerID == run.id { guidedAnswerID = nil }
    answerOrigin = entry.id
    if wide { returnToFocusedAnswer = entry; closeReader() }
    answerPage = AnswerSourcePage(runID: run.id, body: s.answerStream(run.id)?.value ?? run.answer, title: AtlasL10n.Canvas.从回答选句)
  }

  @ViewBuilder private func answerGuidance(_ run: AtlasRun, entry: MapEntry, wide: Bool) -> some View {
    if guidedAnswerID == run.id && !skippedHints {
      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(CanvasHint.firstAnswer.title)
            .font(AtlasTypeface.reading.font(12.5).weight(.semibold))
            .foregroundStyle(AtlasPalette.ink)
          Text(CanvasHint.firstAnswer.detail)
            .font(.system(size: 11.5))
            .foregroundStyle(AtlasPalette.umber)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Button(AtlasL10n.Canvas.选择一句追问) { selectAnswer(run, from: entry, wide: wide) }
          .buttonStyle(PaperButton(primary: true, compact: true))
        Button(AtlasL10n.Canvas.知道了) { guidedAnswerID = nil }
          .buttonStyle(AtlasChipButtonStyle())
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(AtlasPalette.paperInset.opacity(0.88), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.8)
      }
      .layoutPriority(1)
    }
  }

  // MARK: - Card content

  @ViewBuilder func placedCard(_ e: MapEntry, mounted: Bool, overlaps: Bool, spotlight: Bool?) -> some View {
    let r = frame(e)
    let paper = size(e)
    // Lay out the entire folio in world points. The text origin, fixed paper
    // width and viewport agree before and after the gesture transform settles.
    Group {
      if let meta = e.board, let content = boardCards[e.target] {
        if let synthesis, synthesis.cardID == e.id {
          SynthesisPreview(controller: synthesis, title: content.title, links: linkPill(e))
        } else {
          boardCard(e, meta: meta, content: content)
        }
      } else {
        card(e, mounted: mounted && quickEntry?.id != e.id, overlaps: overlaps)
      }
    }
      .overlay(alignment: .topLeading) { recallBadge(e) }
      .contextMenu {
        recallAction(e)
        if let media = e.board?.media, media.kind == .file {
          let url = availableMediaURL(for: media, workspaceRoot: store.directory)
          let kind = url.map(BoardLocalFileKind.init(url:)) ?? media.fileKind
          Button(kind == .pdf ? AtlasL10n.Media.preview : AtlasL10n.Media.open) {
            openBoardMedia(media, title: boardCards[e.target]?.title ?? media.displayTitle)
          }
          Button(AtlasL10n.Media.revealInFinder) {
            guard let current = availableMediaURL(for: media, workspaceRoot: store.directory) else {
              s.error = AtlasL10n.Media.unavailable
              return
            }
            NSWorkspace.shared.activateFileViewerSelecting([current])
          }
          Divider()
        }
        if e.board?.presentation == .blackboardText {
          Menu(AtlasL10n.Craft.sketchText) {
            ForEach([18,24,32,42], id: \.self) { size in
              Button("\(size) pt") { update { try store.restyleLectureText(e, size: Double(size)) } }
            }
            Divider()
            ForEach(BlackboardSettings.inks, id: \.self) { hex in
              Button { update { try store.restyleLectureText(e, ink: hex) } } label: {
                Label(hex, systemImage: "circle.fill").foregroundStyle(BlackboardPaper.ink(hex))
              }
            }
          }
        }
        askAssistantAction(e)
        inspectCardLinksAction(e)
        if let meta = e.board?.synthesisMeta, synthesis?.cardID != e.id {
          Menu(AtlasL10n.Synthesis.again) { resynthesisMenu(e, meta: meta).actions }
        }
        Button(AtlasL10n.Canvas.记疑问M) { openReviewBubble(e.id, mode: .add) }
        selectionActions(selection.contains(e.id) ? chosen : [e])
      }
      .opacity(boardRevealOrder[e.id] != nil ? 0 : spotlight == nil ? threadOpacity(e.id) : 1)
      .saturation(spotlight == nil && threadOpacity(e.id) < 1 ? 0.25 : 1)
      .scaleEffect(boardRevealOrder[e.id] != nil ? 0.96 : 1, anchor: .topLeading)
      .environment(\.canvasTextCoordinates, coordinates)
      .frame(width: paper.width, height: paper.height)
      .scaleEffect(camera.zoom, anchor: .topLeading)
    .frame(width: r.width, height: r.height, alignment: .topLeading)
    .boardSpotlight(spotlight)
    .offset(
      x: r.minX + previewOffset(e).width, y: r.minY + previewOffset(e).height
    )
    .allowsHitTesting(canvasDiffPreview == nil).zIndex(e.id == focusedReader ? 3 : selection.contains(e.id) ? 2 : 0)

  }

  private func excerptButton(_ entry: MapEntry, anchor: PDFAnchor, wide: Bool = false) -> some View {
    PDFExcerptButton(shortcutEnabled: focusedReader == entry.id || mapPDFSelection.count == 1) {
      s.perform {
        let result = try store.createPDFExcerptCard(documentID: entry.target, anchor: anchor,
          near: entry.id, at: worldPoint(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)))
        if wide { closeReader() }
        mapPDFSelection[entry.id] = nil
        update()
        focusEntry(result.entry)
        focusLayout()
        showUndoNotice(AtlasL10n.Excerpt.done)
      }
    }
  }

  private func citationPill(_ entry: MapEntry) -> PDFCitationPill? {
    guard let source = entry.board?.pdfExcerptSource else { return nil }
    return PDFCitationPill(entryID: entry.id, source: source) { openRecallPDF(entry.id, source) }
  }

  func openRecallPDF(_ id: String, _ source: PDFExcerptSource) {
    focusStudioCard(id)
    if let entry = entries.first(where: { $0.id == id }) {
      s.perform {
        guard let anchor = try store.canvasPDFAnchor(reference: source.referenceID),
          anchor.versionID == source.documentVersionID, anchor.segments.first?.pageIndex == source.pageIndex else {
          throw AtlasStoreError.invalid(AtlasL10n.Media.unavailable)
        }
        let pdf = CanvasPDFSource.resolve(anchor: anchor, store: store, from: entry,
          entries: entries, regions: regions, visits: documentVisits, displayed: file)
        openReader(.pdf(pdf))
      }
    }
  }

  @ViewBuilder func pagePaper(_ e: MapEntry, _ meta: CanvasPDFPage, live: Bool, spotlight: Bool? = nil) -> some View {
    let rect = frame(e)
    let paper = size(e)
    let temporary = visitingPage?.id == e.id
    let historical = s.docs.first(where: { $0.id == e.target })?.versionID != meta.version
    let pageKey = e.id + meta.version
    let isScanned = scannedPages.contains(pageKey)
    let isSelected = selection.contains(e.id)
    let isLineageRelated = !isSelected && connectedToFocus(e.id)
    let isDragging = drag != .zero && (selection.contains(e.id) || (selection.isEmpty && focusedReader == e.id))
    let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        if let file = file(e) {
          HStack(spacing: 6) {
            AtlasKindBadge(kind: .pdf)
            linkPill(e)
            Text((temporary ? AtlasL10n.Canvas.临时查看 : "") + file.title + " · " + meta.caption)
              .font(AtlasTypeface.reading.font(13))
              .foregroundStyle(AtlasPalette.ink)
              .lineLimit(1)
              .truncationMode(.middle)
              .layoutPriority(1)
              .accessibilityLabel(file.title + " · " + meta.caption)
            Text("v" + String(file.ordinal))
              .font(.system(size: 11, design: .monospaced))
              .foregroundStyle(AtlasPalette.umber)
              .fixedSize()
              .accessibilityLabel(AtlasL10n.Canvas.页面版本(String(file.ordinal)))
            if historical {
              Text(AtlasL10n.Canvas.提问时版本)
                .font(.system(size: 10, weight: .medium, design: .serif))
                .foregroundStyle(AtlasPalette.umber)
                .fixedSize()
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(AtlasPalette.umber.opacity(0.11), in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.umber.opacity(0.28), lineWidth: 0.65) }
            }
            Spacer(minLength: 2)
          }
          .frame(maxHeight: .infinity)
          .modifier(HeaderGrip(enabled: !temporary))
          .contentShape(Rectangle())
          .help(temporary ? AtlasL10n.Canvas.提问时的原页 : (isScanned ? AtlasL10n.Canvas.扫描页没有可选文字 : AtlasL10n.Canvas.拖动标题栏移动卡片))
          .canvasMoveCursor(enabled: !temporary, dragging: drag != .zero && selection.contains(e.id))
          .onTapGesture { if !temporary { select(e); focusedReader = e.id; focusLayout() } }
          .gesture(titleDrag(e), including: temporary ? .none : .all)
          if live {
            if temporary {
              Button(AtlasL10n.Canvas.保留这页) { s.perform { try store.putCanvasEntries([e]); visitingPage = nil; update() } }
                .buttonStyle(PaperButton(primary: true, compact: true))
            } else if mapPDFSelection[e.id] != nil {
              Text(AtlasL10n.Canvas.已选原句)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AtlasPalette.blueInk)
                .fixedSize()
            } else if regionSelections[e.id] != nil {
              Text(AtlasL10n.Canvas.已框选区域)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AtlasPalette.blueInk)
                .fixedSize()
            } else if isScanned {
              HStack(spacing: 3.5) {
                Image(systemName: "viewfinder")
                  .font(.system(size: 9.5, weight: .medium))
                Text(AtlasL10n.Canvas.无文字层)
                  .font(.system(size: 10, weight: .medium))
              }
              .foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 6.5)
              .padding(.vertical, 2)
              .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.65) }
              .help(AtlasL10n.Canvas.此页没有文字层)
            } else if !skippedHints && (s.defaults.integer(forKey: CanvasHint.seenKey) & CanvasHint.quotation.rawValue) == 0 && (hoveredEntry == e.id || focusedReader == e.id) {
              Text(AtlasL10n.Canvas.拖选原文可追问).font(.system(size: 11))
                .foregroundStyle(AtlasPalette.umber.opacity(0.78)).lineLimit(1).fixedSize()
                .transition(.opacity)
            }
            Menu {
              Button(AtlasL10n.Canvas.围绕这一页提问) { s.perform { compose(from: e, reference: try store.capturePDFPage(versionID: meta.version, page: meta.index, includePageText: true)) } }
              Button(AtlasL10n.Canvas.把下一页也放到画布) { putPages(file, indices: [meta.index+1], near: CGPoint(x: e.x+meta.width+52, y: e.y)) }
              Button(AtlasL10n.Canvas.打开整本书) { s.openDocument(file) }
            } label: {
              Image(systemName: "ellipsis")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(AtlasPalette.umber)
                .frame(width: 22, height: 22)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(AtlasChipButtonStyle())
            .fixedSize()
            .accessibilityLabel(AtlasL10n.Canvas.页面操作)
          }
        } else {
          Text(AtlasL10n.Canvas.这一版本的原件无法打开)
            .font(.system(size: 12))
            .foregroundStyle(AtlasPalette.umber)
        }
      }
      .padding(.horizontal, 9)
      .frame(height: CanvasPDFPage.header)
      .background(historical ? AtlasPalette.adaptive(red: 0.955, green: 0.928, blue: 0.876, dark: 0x332E29) : AtlasPalette.paperHeader)
      .overlay(alignment: .bottom) { PaperRule() }
      .contentShape(Rectangle())
      if let file = file(e) {
        if live {
          CanvasPageSurface(file: file, page: meta, store: store, placementID: e.id, highlight: sourceHighlights[e.id], region: regionSelections[e.id],
            markRevision: markRevision, select: { anchor in
              if mapPDFSelection[e.id] != anchor {
                mapPDFSelection[e.id] = anchor
                if anchor != nil { focusedReader = e.id; trial.action("select-text"); offer(.quotation) }
              }
            }, selectRegion: { regionSelections[e.id] = $0 }, zoomCanvas: { factor, location in
              guard let surface = coordinates.surface else { return }
              zoomFromGesture(factor, at: surface.convert(location, from: nil))
            }, pan: { dx, dy in
              panFromGesture(dx, dy)
            }, onTextLayerDetected: { hasText in
              if hasText { scannedPages.remove(pageKey) } else { scannedPages.insert(pageKey) }
            }, failure: { s.error = $0 }).id(pageKey)
        } else {
          CanvasPageThumbnail(file: file, meta: meta, store: store, revision: markRevision)
            .onTapGesture { focusedReader = e.id; selection = [e.id]; revealWork(reserved(e)); pulseArrival(e.id); persist() }
        }
      } else { Color.white }
    }
    .frame(width: paper.width, height: paper.height)
    .background(Color(red: 0.994, green: 0.988, blue: 0.973))
    .overlay {
      // Subtle archival warmth veil so stark white PDF pages harmonize with the parchment canvas
      AtlasPalette.cream.opacity(0.065)
        .blendMode(.multiply)
        .allowsHitTesting(false)
    }
    .overlay(alignment: .top) {
      // Terracotta folio hairline signature for PDF source sheets
      Rectangle()
        .fill(AtlasPalette.terracotta.opacity(isSelected || isDragging ? 0.94 : 0.76))
        .frame(height: 2.8)
        .allowsHitTesting(false)
    }
    .clipShape(shape)
    .background {
      if historical {
        ZStack {
          shape.fill(AtlasPalette.earlierLeaf)
            .overlay { shape.strokeBorder(AtlasPalette.umber.opacity(0.32), lineWidth: 0.75) }
            .offset(x: 4, y: 4)
          shape.fill(AtlasPalette.previousLeaf)
            .overlay { shape.strokeBorder(AtlasPalette.umber.opacity(0.36), lineWidth: 0.75) }
            .offset(x: 2, y: 2)
        }.allowsHitTesting(false)
      }
    }
    .overlay {
      shape.strokeBorder(
        isSelected
          ? AtlasPalette.blueInk.opacity(0.84)
          : (isLineageRelated
            ? AtlasPalette.gold.opacity(0.75)
            : (historical ? AtlasPalette.umber.opacity(0.55) : AtlasPalette.line.opacity(0.68))),
        lineWidth: isSelected ? 1.5 : (isLineageRelated ? 1.2 : 0.85)
      )
      .allowsHitTesting(false)
    }
    .overlay(alignment: .bottom) {
      if live, !temporary, let anchor = mapPDFSelection[e.id] {
        HStack(spacing: 6) {
          excerptButton(e, anchor: anchor)
          Button { compose(from: e, anchor: anchor) } label: {
            Label(AtlasL10n.Canvas.追问这句, systemImage: "sparkles")
          }
          .buttonStyle(PaperButton(primary: true, compact: true))
          .accessibilityLabel(AtlasL10n.Canvas.用选句追问)
          Button {
            s.perform { _ = try store.markPDF(anchor, kind: .highlight); markRevision += 1 }
          } label: {
            Label(AtlasL10n.Canvas.高亮, systemImage: "highlighter")
          }
          .buttonStyle(AtlasChipButtonStyle(emphasized: true))
          .accessibilityLabel(AtlasL10n.Canvas.高亮)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .paperSheet(cornerRadius: 10, elevated: true)
        .offset(y: 18)
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
      } else if live, !temporary, let region = regionSelections[e.id] {
        HStack(spacing: 6) {
          Button {
            s.perform { compose(from: e, reference: try store.capturePDFPage(versionID: meta.version, page: meta.index, region: region)) }
          } label: {
            Label(AtlasL10n.Canvas.追问所选区域, systemImage: "sparkles")
          }
          .buttonStyle(PaperButton(primary: true, compact: true))
          .accessibilityLabel(AtlasL10n.Canvas.用区域追问)
          Button(AtlasL10n.Canvas.取消选区) { regionSelections[e.id] = nil }
            .buttonStyle(AtlasChipButtonStyle())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .paperSheet(cornerRadius: 10, elevated: true)
        .offset(y: 18)
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
      }
    }
    .atlasArrivalHalo(active: arrivalPulseID == e.id, cornerRadius: 4)
    .atlasPaperShadow(lifted: isDragging || isSelected || hoveredEntry == e.id)
    .scaleEffect(isDragging && !reduceMotion ? 1.015 : 1)
    .animation(AtlasMotion.lift(reduceMotion), value: isDragging)
    .onHover { trackHover(e.id, inside: $0) }
    .accessibilityElement(children: .contain)
    .accessibilityValue(live && file(e) != nil ? AtlasL10n.Canvas.PDF正文阅读 : AtlasL10n.Canvas.PDF页面预览)
    .accessibilityIdentifier("canvas.entrance." + e.id)
    .overlay(alignment: .topTrailing) { recallBadge(e) }
    .contextMenu {
      recallAction(e)
      askAssistantAction(e)
      inspectCardLinksAction(e)
      Button(AtlasL10n.Canvas.记疑问M) { openReviewBubble(e.id, mode: .add) }
      selectionActions(selection.contains(e.id) ? chosen : [e])
    }
    .scaleEffect(camera.zoom, anchor: .topLeading)
    .frame(width: rect.width, height: rect.height, alignment: .topLeading)
    .boardSpotlight(spotlight)
    .offset(x: rect.minX + previewOffset(e).width, y: rect.minY + previewOffset(e).height)
  }

  private func cardKind(_ e: MapEntry) -> AtlasKindBadge.Kind {
    if e.kind == "turn" {
      let r = run(e)
      let isFollowup = r?.parentAnswer != nil || r?.anchor != nil || r?.sourceReferenceID != nil
      return isFollowup ? .followup : .question
    }
    if item(e)?.kind == .question { return .question }
    if file(e) != nil { return .pdf }
    if item(e)?.kind == .markdown { return .markdown }
    if e.kind == "document" { return .material }
    return .idea
  }

  private func isHistoricalCard(_ e: MapEntry) -> Bool {
    if writingLabels[e.id]?.historical == true { return true }
    if let pinned = pinnedPDFs[e.id],
      let latest = s.docs.first(where: { $0.id == e.target }),
      pinned.versionID != latest.versionID
    {
      return true
    }
    if let shown = shownRuns[e.id],
      let latest = s.runs.first(where: { $0.turnID == e.target }),
      shown != latest.id
    {
      return true
    }
    return false
  }

  func previewText(_ entry: MapEntry) -> String {
    let raw = run(entry)?.answer
      ?? (writingLabels[entry.id]?.followsLatest == true || item(entry)?.currentVersionID == nil || item(entry)?.kind != .markdown ? item(entry)?.draft : nil)
      ?? writingFragments[entry.id] ?? webPages[entry.target]?.body ?? projections[entry.target]?.body ?? ""
    return cleanMarkdownPreview(String(raw.prefix(160))).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  @ViewBuilder private func lightweightPreview(_ entry: MapEntry) -> some View {
    if let pdf = file(entry) {
      PDFPreviewLine(file: pdf)
    } else if !previewText(entry).isEmpty {
      Text(previewText(entry))
        .lineLimit(3).font(AtlasTypeface.reading.font(14)).lineSpacing(4)
        .foregroundStyle(AtlasPalette.ink.opacity(0.84))
    }
  }

  private func questionPrompt(for entry: MapEntry, wide: Bool) -> CanvasQuestionPrompt {
    CanvasQuestionPrompt(connected: s.profile != nil, answer: { writing, text in
      if wide { closeReader() }
      guard s.profile != nil else { s.openSettings(.models); return }
      guard !collecting, let source = entries.first(where: { $0.id == entry.id }) else { return }
      s.perform {
        // A draft has no immutable reference yet. Send only its displayed question.
        let reference = writing.draft == nil ? try store.referenceWriting(writing) : nil
        let previous = question?.id
        compose(from: source, reference: reference, initialText: text)
        if let draft = question, draft.id != previous { s.send(canvas: draft) }
      }
    }, compactChanged: { compact in
      guard compact != compactQuestions.contains(entry.id) else { return }
      if compact { compactQuestions.insert(entry.id) }
      else { compactQuestions.remove(entry.id) }
    })
  }

  private func card(_ e: MapEntry, mounted: Bool, overlaps: Bool, wide: Bool = false) -> some View {
    let expanded = wide || readingEntry(e)
    let isSelected = selection.contains(e.id)
    let isDragging = drag != .zero && isSelected
    let isArriving = arrivalPulseID == e.id
    let isLineageRelated = !wide && !isSelected && connectedToFocus(e.id)
    let isAmbientOther = !wide && !isSelected && !isLineageRelated && !isArriving
      && focusAnchorID != nil && focusAnchorID != e.id && entries.count >= 3
    let isNewlyDiscovered = newlyCompletedEntries.contains(e.id) && run(e)?.status == .completed
    let isPreviewRemoved = canvasDiffPreview?.isMarkedForRemoval(e.id) == true
    let hasPreviewRewrite = canvasDiffPreview?.hasRewriteProposal(e.id) == true
    let historical = isHistoricalCard(e)
    let kind = cardKind(e)
    let isFocusedCard = e.id == focusedReader || isSelected || isDragging
    let isHoveredCard = !wide && hoveredEntry == e.id
    let isStreamingActive = expanded && run(e)?.status.isActive == true
    let version = writingLabels[e.id]?.label ?? file(e).map { file in
      let prefix = pinnedPDFs[e.id] == nil ? AtlasL10n.Canvas.最新
        : (file.versionID == s.docs.first(where: { $0.id == e.target })?.versionID ? AtlasL10n.Canvas.固定 : AtlasL10n.Canvas.历史)
      return prefix + String(file.ordinal)
    }
    let latestOrdinal = writingLabels[e.id].flatMap { $0.followsLatest ? $0.ordinal : nil }
      ?? (pinnedPDFs[e.id] == nil ? file(e)?.ordinal : nil)
    let count = entranceCounts[e.target] ?? 1
    return VStack(alignment: .leading, spacing: 0) {
      if isStreamingActive {
        LinearGradient(
          colors: [.clear, AtlasPalette.gold.opacity(0.85), .clear],
          startPoint: .leading,
          endPoint: .trailing
        )
        .frame(height: 2.5)
        .atlasWorkingBreath(active: true)
      }
      // Editorial archival header strip
      VStack(alignment: .leading, spacing: expanded ? 6 : 4) {
        HStack(spacing: 6) {
          if expanded, run(e)?.status.isActive == true {
            TaskCompanion(pose: .working, size: 24)
          } else if isNewlyDiscovered {
            TaskCompanion(pose: .discovery, size: 22)
          }
          AtlasKindBadge(kind: cardKind(e))
          linkPill(e)
          ForEach(e.statusTags, id: \.name) { tag in
            BoardStamp(name: tag.displayName, ink: tag.color.ink)
          }
          if isNewlyDiscovered {
            Text(AtlasL10n.Canvas.新回答)
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 5.5)
              .padding(.vertical, 1.5)
              .background(AtlasPalette.gold.opacity(0.18), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.48), lineWidth: 0.65) }
          }
          if isPreviewRemoved {
            Text(AtlasL10n.Canvas.将移出画布)
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(AtlasPalette.terracotta)
              .padding(.horizontal, 5.5)
              .padding(.vertical, 1.5)
              .background(AtlasPalette.terracotta.opacity(0.12), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.terracotta.opacity(0.45), lineWidth: 0.65) }
          } else if hasPreviewRewrite {
            Text(AtlasL10n.Canvas.有修订提案)
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(AtlasPalette.blueInk)
              .padding(.horizontal, 5.5)
              .padding(.vertical, 1.5)
              .background(AtlasPalette.blueInk.opacity(0.10), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.blueInk.opacity(0.32), lineWidth: 0.65) }
          }
          if historical {
            Text(AtlasL10n.Canvas.历史版本)
              .font(.system(size: 10, weight: .medium, design: .serif))
              .foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 5.5)
              .padding(.vertical, 1.5)
              .background(AtlasPalette.umber.opacity(0.11), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.umber.opacity(0.28), lineWidth: 0.65) }
          }
          if let version, let latestOrdinal {
            Text("v" + String(latestOrdinal))
              .font(.system(size: 10.5)).foregroundStyle(AtlasPalette.umber)
              .lineLimit(1).help(version).accessibilityLabel(version)
          }
          Spacer(minLength: 4)
          if overlaps {
            Button { arrangeOverlap(e) } label: {
              ViewThatFits(in: .horizontal) {
                Label(AtlasL10n.Canvas.排开重叠, systemImage: "square.2.layers.3d")
                Image(systemName: "square.2.layers.3d")
              }
            }
            .buttonStyle(AtlasChipButtonStyle(emphasized: true))
            .accessibilityLabel(AtlasL10n.Canvas.排开重叠)
          }
          if expanded, let r = run(e) {
            if locatedEntryID == e.id, let version = r.version {
              Text(AtlasL10n.Canvas.版本(String(version))).font(.system(size: 11)).foregroundStyle(AtlasPalette.umber)
            }
            if r.status != .completed {
              HStack(spacing: 4) {
                // PH-04: open/paused thought uses a calm open amber ring; only real failures use muted terracotta
                if r.status == .failed {
                  Circle().fill(AtlasPalette.terracotta).frame(width: 5.5, height: 5.5)
                } else if r.status.isActive {
                  Circle().fill(AtlasPalette.gold).frame(width: 5.5, height: 5.5)
                    .atlasWorkingBreath(active: true)
                } else {
                  Circle().strokeBorder(AtlasPalette.gold, lineWidth: 1.4).frame(width: 6.5, height: 6.5)
                }
                Text(r.statusText).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
              }
            }
            if r.status.isActive {
              Button(AtlasL10n.Canvas.停止) { s.stop(r) }
                .buttonStyle(PaperButton(compact: true))
            } else if r.status != .completed {
              Button(AtlasL10n.Canvas.重试) {
                s.send(retry: r, onMap: true)
                if let next = s.runs.first(where: { $0.turnID == r.turnID && $0.status.isActive }),
                  next.retryOf == r.id
                {
                  if locatedEntryID == e.id { taskRunID = next.id }
                  if shownRuns[e.id] != nil {
                    shownRuns[e.id] = next.id
                    s.perform { try store.saveViewState(shownRuns, key: "map.shown-runs") }
                  }
                }
              }
              .buttonStyle(PaperButton(compact: true))
              .disabled(s.runs.contains { $0.turnID == r.turnID && $0.status.isActive })
            }
          }
          if !wide {
            Button {
              withAnimation(AtlasMotion.lift(reduceMotion)) {
                changePresentation(hiding: { $0 == e.id && expanded }) {
                  update {
                    if locatedEntryID == e.id { locatedEntryID = nil }
                    try store.setCanvasReading(e, expanded: !expanded, sizes: layoutSizes(), openingSize: reserved(e).size)
                    if expanded { rememberResumedReaders(resumedReaders.subtracting([e.id])) }
                    else { resumeReader(e) }
                    focusedReader = e.id
                    if !expanded, e.kind == "turn", e.readingHeight == nil {
                      answerRoomBatch[e.id] = try store.latestCanvasEditID()
                    }
                    persist()
                  }
                }
              }
            } label: { Label(expanded ? AtlasL10n.Canvas.收起 : AtlasL10n.Canvas.打开阅读, systemImage: expanded ? "chevron.up" : "book") }
            .buttonStyle(AtlasBookButtonStyle())
          }
        }
        HStack(spacing: 6) {
          Text(title(e))
            .font(AtlasTypeface.reading.font(expanded ? 17.5 : 15.5).weight(.semibold))
            .lineSpacing(2).foregroundStyle(AtlasPalette.ink).lineLimit(2)
        }
        .padding(.trailing, wide ? 0 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(HeaderGrip(enabled: !wide))
        if let version, latestOrdinal == nil || count > 1 {
          HStack(spacing: 6) {
            if latestOrdinal == nil {
              Text(version).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
            }
            if count > 1 {
              AtlasSharedFolioBadge(count: count)
                .accessibilityLabel(AtlasL10n.Canvas.张卡片共用正文(String(count)))
            }
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.top, 11)
      .padding(.bottom, 10)
      .background(historical ? AtlasPalette.paperHeader.opacity(0.50) : .clear)
      .contentShape(Rectangle())
      .canvasMoveCursor(enabled: !wide, dragging: isDragging)
      .simultaneousGesture(TapGesture().onEnded { focusLayout() })
      .simultaneousGesture(titleDrag(e), including: wide ? .none : .all)

      Rectangle().fill(AtlasPalette.line.opacity(0.25)).frame(height: 0.5)
        .padding(.horizontal, 14)

      VStack(alignment: .leading, spacing: 8) {
      if expanded && !mounted {
        lightweightPreview(e)
        Button(AtlasL10n.Canvas.继续阅读) { resumeReader(e) }.buttonStyle(PaperButton())
      } else if expanded {
        if let run = run(e) {
          if run.extraCitationCount > 0 {
            Button(AtlasL10n.Canvas.附加引用材料2(String(run.extraCitationCount))) { s.showCanvasCitations(run) }
              .buttonStyle(AtlasChipButtonStyle(emphasized: true))
          }
          if let source = run.parentAnswer ?? run.anchor?.quote ?? run.referenceLabel {
            Button {
              if wide {
                if run.parentAnswer != nil { returnToFocusedAnswer = e }
                closeReader()
              }
              revealOrigin(run, from: e)
            } label: {
              AtlasQuoteCallout(text: source, clickable: true)
            }.buttonStyle(.plain).accessibilityLabel(source)
          }
          answerGuidance(run, entry: e, wide: wide)
          AnswerReader(
            text: run.answer, streaming: run.status.isActive, stream: s.answerStream(run.id),
            reading: CanvasAnswerReading(store: store, placementID: e.id, runID: run.id,
              onFailure: { s.error = $0 }),
            measured: { height in
              if e.readingHeight == nil || !run.status.isActive { answerMeasured(e, height: height, wide: wide) }
            },
            naturalCanvasHeight: !wide && e.readingHeight == nil,
            onReaderScroll: trial.active ? { trial.action("reader-scroll") } : nil,
            canvasWheelEnabled: !wide,
            collecting: collecting, onInteraction: { active in
              holdReader(e.id, run: run.id, active: active, in: $selectingReaders)
              if active { focusedReader = e.id }
            },
            onSelectText: { trial.action("select-text"); offer(.quotation) },
            selectedSource: { body, range, screenPoint in
              focusedReader = e.id
              answerOrigin = e.id
              if guidedAnswerID == run.id { guidedAnswerID = nil }
              if let range, range.length > 0, let stringRange = Range(range, in: body) {
                s.perform {
                  if wide { closeReader() }
                  let start = body[..<stringRange.lowerBound].unicodeScalars.count
                  let end = start + body[stringRange].unicodeScalars.count
                  let source = try AnswerExcerpt(runID: run.id, body: body, start: start, end: end)
                  compose(at: screenPoint.flatMap(coordinates.point), from: e, excerpt: source)
                }
              } else {
                answerPage = AnswerSourcePage(runID: run.id, body: body, title: AtlasL10n.Canvas.从回答选句)
              }
            }
          )
          .onChange(of: !run.answer.isEmpty && s.submittedCanvasTurn == e.target
            && focusedReader == e.id && !camera.overview && !collecting
            && (wide || frame(e).intersects(CGRect(origin: .zero, size: canvasSize))), initial: true) { _, ready in
            let seen = s.defaults.integer(forKey: CanvasHint.seenKey)
            guard ready, !skippedHints, seen & CanvasHint.firstAnswer.rawValue == 0 else { return }
            s.defaults.set(seen | CanvasHint.firstAnswer.rawValue, forKey: CanvasHint.seenKey)
            activeHint = nil
            guidedAnswerID = run.id
          }
          .onChange(of: run.status.isActive, initial: true) { _, active in
            holdReader(e.id, run: run.id, active: active, in: $streamingReaders)
          }
          .onDisappear {
            holdReader(e.id, run: run.id, active: false, in: $streamingReaders)
            holdReader(e.id, run: run.id, active: false, in: $selectingReaders)
          }.id(run.id)
          if !run.answer.isEmpty && !collecting && guidedAnswerID != run.id
              && !skippedHints
              && (s.defaults.integer(forKey: CanvasHint.seenKey) & CanvasHint.quotation.rawValue) == 0
              && (hoveredEntry == e.id || focusedReader == e.id)
          {
            HStack(spacing: 6) {
              AtlasArt.compass.resizable().scaledToFit().frame(width: 10, height: 10).opacity(0.45)
              Text(AtlasL10n.Canvas.拖选回答中的一句话)
                .font(.system(size: 11, design: .serif))
                .foregroundStyle(AtlasPalette.umber.opacity(0.78))
            }
            .padding(.top, 2)
            .allowsHitTesting(false)
            .transition(.opacity)
          }
        } else if let file = file(e) {
          DocumentReader(
            file: file, store: store, placementID: e.id, focus: sourceHighlights[e.id],
            focusRequest: sourceRequests[e.id], citation: sourceHighlights[e.id], zoomRequest: pdfZoom[e.id],
            selected: { anchor in
              mapPDFSelection[e.id] = anchor
              if anchor != nil { trial.action("select-text"); focusedReader = e.id; offer(.quotation) }
            }, failure: { s.error = $0 })
          .padding(4)
          .background(AtlasPalette.adaptive(red: 0.941, green: 0.910, blue: 0.855, dark: WarmObsidian.paperHeader),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.75)
              .allowsHitTesting(false)
          }
          .onDisappear {
            if mapPDFSelection[e.id]?.versionID == file.versionID { mapPDFSelection[e.id] = nil }
          }
          HStack(spacing: 6) {
            Button {
              s.perform {
                NotificationCenter.default.post(name: .atlasSavePDFPlace, object: store)
                let index = (try? store.readViewState(PDFReadingPlace.self, key: "map.pdf."+e.id+"."+file.versionID))?.page ?? 0
                putPages(file, indices: [index], near: CGPoint(x: reserved(e).maxX + 52, y: e.y))
              }
            } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(AtlasChipButtonStyle())
            .accessibilityLabel(AtlasL10n.Canvas.拆出此页到画布)
            .help(AtlasL10n.Canvas.拆出此页到画布)
            Menu {
              Button(AtlasL10n.Canvas.适合宽度) {
                pdfZoom[e.id] = PDFZoomRequest(action: .fitWidth, versionID: file.versionID)
              }
              Button(AtlasL10n.Canvas.放大PDF) {
                pdfZoom[e.id] = PDFZoomRequest(action: .zoomIn, versionID: file.versionID)
              }
              Button(AtlasL10n.Canvas.缩小PDF) {
                pdfZoom[e.id] = PDFZoomRequest(action: .zoomOut, versionID: file.versionID)
              }
            } label: {
              AtlasMenuPillLabel(title: AtlasL10n.Canvas.PDF页缩放, compact: true)
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
            .accessibilityLabel(AtlasL10n.Canvas.PDF页缩放)
            Button(AtlasL10n.Canvas.版本(String(file.ordinal)) + (pinnedPDFs[e.id] == nil ? AtlasL10n.Canvas.自动同步最新版2 : AtlasL10n.Canvas.已固定)) {
              s.perform { versionChoice = try VersionChoice(id: e.id, versions: store.pdfVersions(documentID: file.id)) }
            }
            .buttonStyle(AtlasChipButtonStyle())
            Spacer(minLength: 0)
            if let anchor = mapPDFSelection[e.id], anchor.versionID == file.versionID {
              excerptButton(e, anchor: anchor, wide: wide)
              Button(collecting ? AtlasL10n.Canvas.把PDF选句加入本题 : AtlasL10n.Canvas.用选句追问) { if wide { closeReader() }; compose(from: e, anchor: anchor) }
                .buttonStyle(PaperButton(primary: true, compact: true))
            }
          }
        } else if let page = webPages[e.target] {
          AnswerReader(text: page.body)
          Button(AtlasL10n.Canvas.查看网页快照) { s.webSource = page }.buttonStyle(AtlasChipButtonStyle(emphasized: true))
        } else if let node = projections[e.target] {
          AnswerReader(text: node.body)
          Button(AtlasL10n.Canvas.查看原消息) { openProjection = node }.buttonStyle(AtlasChipButtonStyle(emphasized: true))
        } else if let w = item(e) {
          CanvasWritingObject(
            store: store, itemID: w.id, placementID: e.id, editorFocus: editorFocus, addSelection: collecting ? { addMaterial(.markdown(version: $0, selection: $1)) } : nil,
            onSelectText: { trial.action("select-text"); offer(.quotation) },
            onInteraction: { active in
              if active {
                editingPlacements.insert(e.id)
                focusedReader = e.id
              } else {
                editingPlacements.remove(e.id)
              }
            }, questionPrompt: w.kind == .question ? questionPrompt(for: e, wide: wide) : nil,
            onQuestion: { ref in
              if wide { closeReader() }
              guard let current = entries.first(where: { $0.id == e.id }) else { return }
              compose(from: current, reference: ref)
            }).equatable()
        }
      } else {
        lightweightPreview(e)
      }
      Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.top, 9)
      .padding(.bottom, expanded ? 6 : 11)
      .clipped()
      .contentShape(Rectangle())
      .canvasMoveCursor(enabled: !expanded && !wide, dragging: drag != .zero && isSelected)
      .gesture(titleDrag(e), including: !expanded && !wide ? .all : .none)

      if expanded {
        PaperRule().padding(.horizontal, 14)
        HStack(spacing: 6) {
          if let writing = item(e), writing.kind == .question {
            Button(AtlasL10n.Canvas.从此题追问) {
              s.perform { compose(from: e, reference: try store.referenceWriting(writing)) }
            }.buttonStyle(AtlasChipButtonStyle(emphasized: true))
              .disabled(writing.currentVersionID == nil || writing.draft != nil)
          }
          if let r = run(e) {
            if !r.answer.isEmpty {
              Button(collecting ? AtlasL10n.Canvas.从回答选择材料 : AtlasL10n.Canvas.选句追问) {
                guard let source = run(e) else { return }
                selectAnswer(source, from: e, wide: wide)
              }
              .buttonStyle(AtlasChipButtonStyle(emphasized: true))
            }
            Menu {
              Button(AtlasL10n.Canvas.查看材料与用量) { s.openSettings(.backup, materials: true, run: r) }
              Button(AtlasL10n.Canvas.按当前范围重新回答) { s.send(retry: r, reusingContext: false, onMap: true) }
                .disabled(r.status.isActive)
                .disabled(s.runs.contains { $0.turnID == r.turnID && $0.status.isActive })
              Divider()
              if e.readingHeight == nil {
                Button(AtlasL10n.Canvas.固定阅读窗) {
                  update { try store.resizeMapEntry(e, width: size(e).width, height: 340) }
                }
              } else {
                Button(AtlasL10n.Canvas.在画布展开全文) {
                  let height = max(240, (answerHeights[e.id] ?? 200) + 146)
                  if obstructed(e, size: CGSize(width: size(e).width, height: height)) {
                    openReader(.card(e))
                  } else { update { try store.growMapAnswer(e) } }
                }.disabled(r.status.isActive || answerHeights[e.id] == nil)
              }
              if !wide {
                Divider()
                Button(AtlasL10n.Canvas.宽读) { openReader(.card(e)) }
              }
            } label: {
              AtlasMenuPillLabel(title: AtlasL10n.Canvas.阅读方式, compact: true)
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
            .accessibilityLabel(AtlasL10n.Canvas.阅读方式)
            let attempts = s.runs.filter { $0.turnID == e.target }
            if attempts.count > 1 {
              Menu {
                Button(AtlasL10n.Canvas.跟随最新回答) {
                  if locatedEntryID == e.id { taskRunID = nil }
                  shownRuns[e.id] = nil
                  s.perform { try store.saveViewState(shownRuns, key: "map.shown-runs") }
                }
                ForEach(attempts) { v in
                  Button(v.version.map { AtlasL10n.Canvas.版本(String($0)) } ?? v.statusText) {
                    if locatedEntryID == e.id { taskRunID = nil }
                    shownRuns[e.id] = v.id
                    s.perform { try store.saveViewState(shownRuns, key: "map.shown-runs") }
                  }
                }
              } label: {
                AtlasMenuPillLabel(title: AtlasL10n.Canvas.回答历史, compact: true)
              }
              .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
              .accessibilityLabel(AtlasL10n.Canvas.回答历史)
            }
          }
          Spacer()
          if !wide {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(AtlasPalette.umber.opacity(0.48))
              .padding(4)
              .contentShape(Rectangle())
              .accessibilityLabel(AtlasL10n.Canvas.调整卡片尺寸).gesture(
                cardResizeGesture(e))
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
      }
    }
    .paperSheet(cornerRadius: 12, elevated: isFocusedCard, lifted: isDragging || isHoveredCard || isSelected, historical: historical)
    .overlay {
      VStack(spacing: 0) {
        let ink: Color = switch kind {
        case .markdown: AtlasPalette.regionStyles[0].stroke
        case .question, .followup: AtlasPalette.gold
        case .pdf: AtlasPalette.terracotta
        case .idea: AtlasPalette.sage
        case .material: AtlasPalette.line
        }
        Rectangle().fill(ink).frame(height: 3)
        Spacer(minLength: 0)
      }
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .allowsHitTesting(false)
    }
    .overlay {
      if isArriving {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(AtlasPalette.linkGold.opacity(0.92), lineWidth: 1.5)
          .shadow(color: AtlasPalette.gold.opacity(0.38), radius: 9)
          .allowsHitTesting(false)
      } else if isSelected {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(AtlasPalette.blueInk.opacity(0.86), lineWidth: 1.55)
          .shadow(color: AtlasPalette.blueInk.opacity(0.24), radius: 6)
          .allowsHitTesting(false)
      } else if isLineageRelated {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(AtlasPalette.gold.opacity(0.72), lineWidth: 1.2)
          .allowsHitTesting(false)
      } else if isHoveredCard {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(AtlasPalette.gold.opacity(0.46), lineWidth: 1.0)
          .allowsHitTesting(false)
      }
    }
    .opacity(isPreviewRemoved ? 0.48 : (isAmbientOther ? 0.80 : 1))
    .scaleEffect(isDragging && !reduceMotion ? 1.018 : emergingBranchTarget == e.id ? 0.96 + 0.04 * branchReveal : 1)
    .opacity(emergingBranchTarget == e.id ? 0.4 + 0.6 * branchReveal : 1)
    .animation(AtlasMotion.echo(reduceMotion), value: isArriving)
    // Keep an open reader's viewport still as the canvas passes under a resting pointer.
    .offset(y: isHoveredCard && !expanded && !isDragging && !reduceMotion ? -1.5 : 0)
    .animation(AtlasMotion.tactile(reduceMotion), value: isHoveredCard)
    .animation(AtlasMotion.lift(reduceMotion), value: isDragging)
    .contentShape(Rectangle()).simultaneousGesture(
      TapGesture().onEnded {
        newlyCompletedEntries.remove(e.id)
        select(e)
        if expanded { focusedReader = e.id } else { focusLayout() }
      }
    )
    .onHover { if !wide { trackHover(e.id, inside: $0) } }
    .accessibilityElement(children: .contain).accessibilityLabel(title(e))
    .accessibilityIdentifier("canvas.entrance." + e.id)
  }

  // MARK: - Board cards

  func refreshWidgetPlugins() {
    widgetPlugins = Dictionary(LocalPluginRegistry.discoverWidgets().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    disabledPluginIDs = LocalPluginRegistry.disabledIDs(in: s.defaults)
    if let id = activeWidgetCard?.plugin.id, disabledPluginIDs.contains(id) || widgetPlugins[id] == nil {
      activeWidgetCard = nil
    }
    if let id = inlineWidgetCard?.plugin.id, disabledPluginIDs.contains(id) || widgetPlugins[id]?.widget?.inline?.supported != true {
      inlineWidgetCard = nil
    }
  }

  func openRequestedWidget(_ id: String, mode: String?) {
    refreshWidgetPlugins()
    guard let target = try? store.boardWidgets().first(where: { $0.entry.id == id }) else {
      s.error = AtlasL10n.Canvas.这张画布卡片已移除
      return
    }
    let pluginID = target.descriptor.pluginID
    guard let plugin = widgetPlugins[pluginID] else {
      s.error = AtlasL10n.Plugins.widgetMissing(pluginID)
      return
    }
    guard !disabledPluginIDs.contains(pluginID) else {
      s.error = AtlasL10n.Plugins.disabled
      return
    }
    s.area = .overview
    locateDirectoryDestination(.entry(id))
    showWidget(.init(entry: target.entry, title: target.title, descriptor: target.descriptor, plugin: plugin, modeOverride: mode))
  }

  func focusAndOpenWidget(_ card: PluginWidgetCard) {
    guard LocalPluginRegistry.isEnabled(card.plugin.id, defaults: s.defaults) else {
      refreshWidgetPlugins()
      return
    }
    closeMeetingReview()
    locateDirectoryDestination(.entry(card.id))
    if s.openAnchoredWorkbench(card, in: store) {
      activeWidgetCard = nil
      inlineWidgetCard = nil
    } else if card.initialFocusTarget == nil && card.plugin.widget?.inline?.supported == true {
      activeWidgetCard = nil
      clearHover()
      inlineWidgetCard = card
    } else {
      showWidget(card)
    }
  }

  func presentedWidget(for entry: MapEntry) -> PluginWidgetCard? {
    guard presentationMode.wrappedValue, let content = boardCards[entry.target],
      let descriptor = BoardWidgetDescriptor.extract(from: content.body).descriptor,
      let plugin = widgetPlugins[descriptor.pluginID], !disabledPluginIDs.contains(plugin.id),
      plugin.widget?.inline?.supported == true else { return nil }
    return .init(entry: entry, title: content.title, descriptor: descriptor, plugin: plugin)
  }

  private func showWidget(_ card: PluginWidgetCard) {
    inlineWidgetCard = nil
    clearHover()
    activeWidgetCard = card
  }

  func consumeWorkbenchHighlight() {
    guard let id = s.workbenchHighlight else { return }
    if entries.contains(where: { $0.id == id }) {
      s.workbenchHighlight = nil
      locateDirectoryDestination(.entry(id))
      highlightWidget(id)
    } else if let target = try? store.boardReviewTarget(id), target.canvasID != store.canvasID {
      s.perform { try s.switchCanvas(target.canvasID) }
    } else {
      s.workbenchHighlight = nil
    }
  }

  func highlightWidget(_ id: String) {
    if gestureCamera.usingBoardTiles { settleGestureCamera() }
    widgetHighlightTask?.cancel()
    highlightedWidgetCardID = id
    widgetHighlightTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      highlightedWidgetCardID = nil
    }
  }

  func inlineWidget(_ card: PluginWidgetCard, entry: MapEntry, spotlight: Bool?) -> some View {
    let rect = frame(entry)
    let paper = size(entry)
    let offset = previewOffset(entry)
    return VStack(alignment: .leading, spacing: 0) {
      PluginWidgetInlineView(card: card, store: store, focusTarget: highlightWidget, expand: {
        var expanded = card
        expanded.modeOverride = "edit"
        showWidget(expanded)
      }, close: {
        inlineWidgetCard = nil
        focusLayout()
      })
      Text(card.descriptor.title ?? card.title)
        .font(AtlasTypeface.reading.font(12, weight: .semibold))
        .foregroundStyle(AtlasPalette.ink)
        .lineLimit(1)
        .padding(.horizontal, 9).frame(height: 22)
    }
    .id(card.launchID)
    .frame(width: paper.width, height: paper.height)
    .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 8))
    .atlasPaperShadow(lifted: true)
    .scaleEffect(camera.zoom, anchor: .topLeading)
    .frame(width: rect.width, height: rect.height, alignment: .topLeading)
    .boardSpotlight(spotlight)
    .overlay { if highlightedWidgetCardID == entry.id { PluginWidgetFocusHalo() } }
    .offset(x: rect.minX + offset.width, y: rect.minY + offset.height)
  }

  func boardFace(_ e: MapEntry, meta: BoardPlacement, content: BoardCard, interactive: Bool = true) -> some View {
    let style = mineral(for: e.regionID)
    let level = BoardPaperLevel(meta: meta, hasChildren: boardParents.contains(e.id))
    let active = selection.contains(e.id)
    let open = { boardDetail = .init(entry: e, editing: meta.presentation == .stickyNote) }
    let toggle = threads.hasChildren(e.id) ? { toggleBranchFold(e) } : nil
    let source = meta.anchor == nil ? nil : { openBoardSource(e) }
    let widget = BoardWidgetDescriptor.extract(from: content.body)
    let plugin = widget.descriptor.flatMap { widgetPlugins[$0.pluginID] }
    let disabled = plugin.map { disabledPluginIDs.contains($0.id) } ?? false
    let launch = { (descriptor: BoardWidgetDescriptor, plugin: LocalPlugin, inline: Bool) in
      guard LocalPluginRegistry.isEnabled(plugin.id, defaults: s.defaults) else {
        refreshWidgetPlugins()
        s.openSettings(.plugins)
        return
      }
      guard let current = LocalPluginRegistry.widget(id: plugin.id) else { refreshWidgetPlugins(); return }
      let card = PluginWidgetCard(entry: e, title: content.title, descriptor: descriptor, plugin: current)
      if inline {
        interruptCameraGlide()
        settleGestureCamera()
        guard camera.zoom >= 0.45, activeWidgetCard == nil,
          current.widget?.inline?.supported == true else { return }
        clearHover()
        inlineWidgetCard = card
      } else {
        showWidget(card)
      }
    }
    let card = { (image: NSImage?, diagram: NSImage?, isAnimated: Bool) in
      BoardPaperCard(card: content, meta: meta, mineral: style, level: level, lifted: hoveredEntry == e.id,
        selected: active, image: image, isAnimated: isAnimated, diagram: diagram,
        outlineAction: open, openSource: source,
        foldedCount: foldedThreads.contains(e.id) ? threads.descendants(of: [e.id]).count : 0,
        toggleFold: toggle, widgetPlugin: plugin,
        manageDisabledWidget: disabled ? { s.openSettings(.plugins) } : nil,
        openWidget: { launch($0, $1, false) },
        playWidget: interactive && camera.zoom >= 0.45 ? { launch($0, $1, true) } : nil,
        openImage: interactive ? { openBoardImage(e, title: content.title, preview: $0) } : nil,
        previewBookmark: interactive ? { openBoardMedia(.init(kind: .web, source: $0.absoluteString), title: content.title) } : nil,
        changeStatus: interactive ? { current, replacement in
          update {
            if try store.replaceBoardStatusTag(for: e, named: current.name, with: replacement) {
              showUndoNotice(AtlasL10n.Board.statusTagChanged)
            }
          }
        } : nil, copyEnabled: interactive, links: interactive ? linkPill(e) : nil,
        citation: interactive ? citationPill(e) : nil,
        resynthesis: interactive ? meta.synthesisMeta.map { resynthesisMenu(e, meta: $0) } : nil)
    }
    return Group {
      if (blackboard.enabled && meta.media == nil) || meta.presentation == .blackboardImage || meta.presentation == .blackboardText {
        bareMaterial(meta, content: content)
      } else if let media = meta.media {
        if interactive {
          BoardLiveMediaCard(store: store, entry: e, descriptor: media, title: content.title, selected: active,
            coverRevision: mediaCoverRevision, activate: { openBoardMedia(media, title: content.title) },
            titleDrag: media.kind == .audio ? AnyGesture(titleDrag(e).map { _ in () }) : nil,
            onPinTimestamp: media.kind == .audio ? { seconds in
              pinMediaTimestampNote(mediaTitle: content.title, seconds: seconds, mediaEntryID: e.id)
            } : nil,
            showError: { s.error = AtlasL10n.Media.unavailable })
        } else {
          BoardMediaCardFace(descriptor: media, title: content.title,
            preview: BoardMediaPreviewCache.shared.cached(.init(workspace: store.directory, descriptor: media)), selected: active)
        }
      } else if let hash = meta.imageAsset {
        BoardImageCard(hash: hash, store: store, cache: boardImages) {
          card($0, nil, $0 != nil && boardImages.isAnimated(hash: hash))
        }
      } else if meta.role == .diagram {
        BoardDiagramCard(markdown: widget.displayMarkdown) { card(nil, $0, false) }
      } else { card(nil, nil, false) }
    }
  }

  func openBoardMedia(_ media: BoardMediaDescriptor, title: String, fromDetail: Bool = false, startSeconds: Double? = nil) {
    guard let url = availableMediaURL(for: media, workspaceRoot: store.directory) else {
      showUnavailableBoardLink(fromDetail: fromDetail)
      return
    }
    if media.kind == .file, BoardLocalFileKind(url: url) != .pdf {
      if !NSWorkspace.shared.open(url) { showUnavailableBoardLink(fromDetail: fromDetail) }
      return
    }
    guard let surface = coordinates.surface else { return }
    BoardAudioPlayerHub.shared.stop()
    let pinHandler: ((Double) -> Void)? = media.kind == .video || media.kind == .audio ? { [self] seconds in
      pinMediaTimestampNote(mediaTitle: title, seconds: seconds, mediaEntryID: entries.first { $0.board?.media == media }?.id)
    } : nil
    let request = BoardMediaRequest(
      key: .init(workspace: store.directory, descriptor: media),
      title: title, url: url, startSeconds: startSeconds, onPinTimestamp: pinHandler
    )
    boardMediaTheater.show(request, store: store, over: surface, fromDetail: fromDetail, saveCover: { image in
      BoardMediaPreviewCache.shared.saveWebCover(image, for: request.key)
      mediaCoverRevision += 1
    }, onDismiss: { if !fromDetail { focusLayout() } })
  }

  func pinMediaTimestampNote(mediaTitle: String, seconds: Double, mediaEntryID: String?) {
    let stamp = BoardInlineMarkdown.formatMediaTimestamp(seconds)
    let center: CGPoint
    if let mediaEntryID, let host = entries.first(where: { $0.id == mediaEntryID }) {
      center = CGPoint(x: host.x + size(host).width + 48, y: host.y)
    } else {
      center = worldPoint(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
    }
    s.perform {
      let note = try store.quickCaptureCard(
        title: "⏱ \(stamp) · \(mediaTitle)",
        body: "[\(stamp)] ",
        at: center
      )
      if let mediaEntryID {
        _ = try? store.connectCards(fromCardID: note.id, toCardID: mediaEntryID, relation: .depends_on)
      }
      update()
      actionNotice = AtlasL10n.Media.timestampPinned(stamp)
    }
  }

  func seekBoardMediaTimestamp(_ seconds: Double, fromDetail: Bool = false) {
    let hub = BoardAudioPlayerHub.shared
    if let active = hub.track, active.workspace == store.workspaceID, active.canvas == store.canvasID {
      hub.playAt(active, seconds: seconds)
      return
    }
    let mediaEntries = entries.filter {
      let kind = $0.board?.media?.kind
      return kind == .audio || kind == .video
    }
    let preferred = mediaEntries.first { selection.contains($0.id) } ?? mediaEntries.first
    guard let entry = preferred, let media = entry.board?.media else {
      atlasJumpNotice = AtlasL10n.Media.noMediaOnBoard
      return
    }
    if media.kind == .audio, let url = resolveMediaURL(for: media, workspaceRoot: store.directory) {
      let track = BoardAudioPlayerHub.Track(
        workspace: store.workspaceID, canvas: store.canvasID, card: entry.id, url: url, source: media.source
      )
      hub.playAt(track, seconds: seconds, duration: media.durationSeconds)
    } else {
      openBoardMedia(media, title: boardCards[entry.target]?.title ?? media.displayTitle, fromDetail: fromDetail, startSeconds: seconds)
    }
  }

  func openBoardInlineLink(_ url: URL, fromDetail: Bool = false) {
    switch BoardInlineLink.destination(for: url, workspaceRoot: store.directory) {
    case .external(let target):
      if !NSWorkspace.shared.open(target) { showUnavailableBoardLink(fromDetail: fromDetail) }
    case .theater(let media):
      openBoardMedia(media, title: media.displayTitle, fromDetail: fromDetail)
    case .mediaTimestamp(let seconds):
      seekBoardMediaTimestamp(seconds, fromDetail: fromDetail)
    case .atlasJump(let query):
      let source = fromDetail ? boardDetail.map { title($0.entry) } : nil
      if fromDetail, boardDetail != nil {
        pendingAtlasJump = (query, source)
        boardDetail = nil
      } else {
        openAtlasJump(query, from: source)
      }
    case .unavailable:
      showUnavailableBoardLink(fromDetail: fromDetail)
    }
  }

  func openAtlasJump(_ query: String, from source: String?) {
    let canvases = s.canvasViews.filter { $0.id != store.canvasID }
    guard let target = BoardAtlasJumpResolver.resolve(query, regions: regions, entries: entries,
      cards: boardCards, canvases: canvases, workspace: connections?.targets ?? [], currentCanvasID: store.canvasID) else {
      atlasJumpNotice = AtlasL10n.BoardJump.missing(query)
      focusLayout()
      return
    }
    atlasJumpNotice = nil
    if case .card(let id) = target, let destination = connections?.targets.first(where: { $0.cardID == id }),
      destination.canvasID != store.canvasID {
      if presentationMode.wrappedValue { togglePresentation() }
      openGraphCard(destination.canvasID, id)
      return
    }
    let label = source.map(BoardInlineMarkdown.plainText).flatMap { $0.isEmpty ? nil : $0 }
    jumpToAtlasTarget(target, returnLabel: label.map(AtlasL10n.BoardJump.backTo) ?? AtlasL10n.BoardJump.back)
  }

  private func showUnavailableBoardLink(fromDetail: Bool) {
    if fromDetail {
      boardDetailLinkUnavailable = true
    } else {
      s.error = AtlasL10n.Media.unavailable
    }
  }

  func stopBoardMedia() {
    boardMediaTheater.dismiss(restoreFocus: false)
    BoardAudioPlayerHub.shared.stop(workspace: store.workspaceID, canvas: store.canvasID)
  }

  func openBoardImage(_ entry: MapEntry, title: String, preview: NSImage? = nil, editInDetail: (() -> Void)? = nil) {
    guard let surface = coordinates.surface else { return }
    let item = BoardLightboxItem(entry: entry, title: title, preview: preview)
    let items = editInDetail == nil ? BoardLightboxItem.gallery(startingAt: item, entries: entries) {
      boardCards[$0.target]?.title ?? ""
    } : [item]
    let lightbox = BoardImageLightbox(items: items, startID: item.id, readPreview: boardImages.cachedImage(hash:))
    boardImageLightbox.show(lightbox, store: store, over: surface, fromDetail: editInDetail != nil) { entry in
      if let editInDetail { editInDetail() }
      else { boardDetail = .init(entry: entry, editing: true) }
    }
  }

  private func boardCard(_ e: MapEntry, meta: BoardPlacement, content: BoardCard) -> some View {
    let active = selection.contains(e.id)
    return boardFace(e, meta: meta, content: content)
    .overlay(alignment: .topTrailing) {
      if meta.media != nil || blackboard.enabled || meta.presentation == .blackboardText || meta.presentation == .blackboardImage {
        HStack(spacing: 4) { citationPill(e); linkPill(e) }.padding(5)
      }
    }
    .onTapGesture(count: 2) {
      if let media = meta.media, media.kind != .audio {
        openBoardMedia(media, title: content.title)
      } else if meta.presentation == .imageCard || meta.presentation == .blackboardImage, meta.imageAsset != nil {
        openBoardImage(e, title: content.title)
      } else {
        boardDetail = .init(entry: e, editing: meta.presentation == .stickyNote)
      }
    }
    .onTapGesture { select(e); focusedReader = e.id; focusLayout() }
    .gesture(titleDrag(e), including: meta.media?.kind == .audio ? .subviews : .all)
    .onHover { trackHover(e.id, inside: $0) }
    .atlasArrivalHalo(active: arrivalPulseID == e.id, cornerRadius: 7)
    .overlay { if highlightedWidgetCardID == e.id { PluginWidgetFocusHalo() } }
    .overlay(alignment: .bottomTrailing) {
      if active && meta.presentation != .compactNode { boardResize(e) }
    }
  }

  private func boardResize(_ e: MapEntry) -> some View {
    Image(systemName: "arrow.up.left.and.arrow.down.right")
      .font(.system(size: 9)).foregroundStyle(AtlasPalette.umber.opacity(0.7))
      .padding(5).background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 4))
      .accessibilityLabel(AtlasL10n.Canvas.调整卡片尺寸)
      .gesture(cardResizeGesture(e))
  }

  private func cardResizeGesture(_ entry: MapEntry) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
      .updating($trackingCardDrag) { _, active, _ in active = true }
      .onChanged { move in
        if entry.board == nil && focusedReader != entry.id { focusedReader = entry.id }
        resizeCard(entry, raw: move.translation, finished: false, bypassSnap: NSEvent.modifierFlags.contains(.command))
      }.onEnded { move in
        resizeCard(entry, raw: move.translation, finished: true, bypassSnap: NSEvent.modifierFlags.contains(.command))
      }
  }

  func boardBranches(_ onscreen: [MapEntry], overviewFrames: [String: CGRect]? = nil) -> some View {
    let frames = overviewFrames ?? Dictionary(uniqueKeysWithValues: onscreen.lazy.filter { $0.board != nil }.map {
      ($0.id, frame($0))
    })
    let selected = Set(selection)
    // Paths depend on the settled geometry. Reuse them when Canvas redraws
    // its backing at a new presentation scale.
    let zoom = camera.zoom
    let width = max(0.85, 1.65 * zoom)
    let radius = max(1.3, min(3, 2.3 * zoom))
    let strokes = onscreen.compactMap { child -> (Path, Path, Color, Bool)? in
      guard let parent = child.board?.parent, let a = frames[parent], let b = frames[child.id] else { return nil }
      let (path, start) = BoardBranchGeometry.path(from: a, to: b, zoom: zoom,
        lane: child.regionID.map(laneRegions.contains) == true,
        figure: child.board?.presentation == .standard || child.board?.presentation == .imageCard)
      let lit = selected.contains(parent) || selected.contains(child.id) || hoveredEntry == parent
        || hoveredEntry == child.id || focusedScope?.contains(child.id) == true
      let ink = mineral(for: child.regionID).stroke
      let rivet = Path(ellipseIn: CGRect(x: start.x - radius, y: start.y - radius,
        width: 2 * radius, height: 2 * radius))
      return (path, rivet, ink, lit)
    }
    return Canvas { context, _ in
      context.translateBy(x: CanvasHydration.gestureMargin, y: CanvasHydration.gestureMargin)
      for (path, rivet, ink, lit) in strokes {
        context.stroke(path, with: .color(ink.opacity(lit ? 0.92 : 0.56)),
          style: StrokeStyle(lineWidth: width, lineCap: .round))
        context.fill(rivet, with: .color(AtlasPalette.paper))
        context.stroke(rivet, with: .color(ink), lineWidth: max(0.7, zoom))
      }
    }.padding(-CanvasHydration.gestureMargin).allowsHitTesting(false).accessibilityHidden(true)
  }

  @ViewBuilder func boardHighlights() -> some View {
    if let draft = boardReview {
      ForEach(draft.changes.filter { $0.placement != nil }) { change in
        if let existing = entries.first(where: { $0.id == change.placement }), showsEntrance(existing.id),
          regionTree.collapsedOwner(of: existing.regionID) == nil {
          let rect = frame(existing).insetBy(dx: -3, dy: -3)
          RoundedRectangle(cornerRadius: 7).stroke(BoardReviewPanel.ink(change).opacity(boardSelected.contains(change.id) ? 0.9 : 0.55),
            style: StrokeStyle(lineWidth: 2, dash: change.kind == .removed ? [5, 4] : []))
            .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false).zIndex(7)
        }
      }
    }
  }
}

private extension View {
  @ViewBuilder func canvasMoveCursor(enabled: Bool, dragging: Bool) -> some View {
    if !enabled { self }
    else if #available(macOS 15, *) { pointerStyle(dragging ? .grabActive : .grabIdle) }
    else {
      onContinuousHover { phase in
        if case .active = phase { (dragging ? NSCursor.closedHand : .openHand).set() }
      }
    }
  }
}

struct CardLinkPill: View {
  let cardID: String
  let count: Int
  let backlinks, boards: Int
  let inspect: () -> Void

  var body: some View {
    let total = AtlasL10n.Synthesis.links(count)
    let detail = AtlasL10n.Synthesis.breakdown(count - backlinks - boards, backlinks, boards)
    let label = backlinks + boards == 0 ? total : total + " · " + detail
    Button(action: inspect) {
      HStack(spacing: 3) {
        Image(systemName: "link").font(.system(size: 10))
        Text(String(count)).font(.system(size: 10.5, weight: .medium).monospacedDigit())
      }
      .foregroundStyle(AtlasPalette.umber)
      .padding(.horizontal, 6).padding(.vertical, 2)
      .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
      .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.65) }
      .contentShape(Capsule(style: .circular))
    }
    .buttonStyle(.plain).fixedSize().help(detail).accessibilityLabel(label)
    .accessibilityIdentifier("card.links.pill.\(cardID)")
  }
}

extension MapOverview {
  func linkPill(_ e: MapEntry) -> CardLinkPill? {
    guard let count = cardLinkCounts[e.id], count > 0 else { return nil }
    return CardLinkPill(cardID: e.id, count: count, backlinks: connections?.backlinks[e.id] ?? 0,
      boards: connections?.otherBoards[e.id] ?? 0) { openCardLinks(e) }
  }
}
