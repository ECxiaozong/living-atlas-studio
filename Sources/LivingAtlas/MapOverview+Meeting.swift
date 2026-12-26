import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

struct StickyDraft {
  let id = UUID()
  let frame: CGRect
}

struct PresentationState {
  let camera: MapCamera
  let selection: [String]
  let selectedRegions: Set<String>
  let unfolded: Set<String>
  let foldedThreads: Set<String>
  let thread: String?
  let preFocusCamera: MapCamera?
  let sketch: (tool: CanvasSketchTool, open: Bool)
  var index = 0
  var spotlight = false
}

struct PresentationStop {
  let id, title: String
  let frame: CGRect
  let isRegion: Bool
}

/// Tracks the camera's presentation pose without invalidating the mounted canvas cards.
private struct ReviewAttachment<Content: View>: View {
  let flight: CanvasGestureCamera
  let camera: MapCamera
  let target: CGRect?
  let pane: CGSize
  let inspector: Bool
  let content: Content
  @ViewState private var height: CGFloat = 154
  private let width: CGFloat = 324

  var body: some View {
    let pose = flight.target ?? camera
    let availableWidth = pane.width - (inspector ? 372 : 12)
    let world = target.map { rect in
      CGRect(x: pose.x + rect.minX * pose.zoom, y: pose.y + rect.minY * pose.zoom,
        width: rect.width * pose.zoom, height: rect.height * pose.zoom)
    } ?? CGRect(x: 24, y: 30, width: 0, height: 0)
    let right = world.maxX + 13, left = world.minX - width - 13
    let beside = right + width <= availableWidth || left >= 12
    let x = beside ? (right + width <= availableWidth ? right : left) : world.minX
    let y = beside ? world.minY - 8 : world.maxY + 11
    let top = min(max(12, y), max(12, pane.height - height - 60))
    let leading = min(max(12, x), max(12, availableWidth - width))
    let anchor = CGPoint(x: min(max(0, world.midX), availableWidth), y: min(max(0, world.midY), pane.height))
    ZStack(alignment: .topLeading) {
      if target != nil && world.intersects(CGRect(origin: .zero, size: pane)) {
        Path { path in
          let end = CGPoint(x: beside ? (leading >= world.midX ? leading : leading + width) : leading + 20,
            y: beside ? top + 20 : top)
          let start = CGPoint(x: beside ? (end.x >= world.midX ? world.maxX : world.minX) : anchor.x,
            y: beside ? min(world.maxY, world.minY + 19) : world.maxY)
          path.move(to: start)
          path.addLine(to: end)
        }
        .stroke(AtlasPalette.linkGold.opacity(0.72), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        .allowsHitTesting(false)
      }
      content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .offset(x: leading, y: top)
    }
    .frame(width: pane.width, height: pane.height, alignment: .topLeading)
  }
}

extension MapOverview {
  // MARK: - Board review

  func consumeBoardAssistantRequest() {
    guard let request = s.boardAssistantRequest else { return }
    s.boardAssistantRequest = nil
    DispatchQueue.main.async { chooseBoardSource(sync: request.sync, matching: request.name) }
  }

  func boardSourceChoice(_ entry: MapEntry) -> BoardReviewChoices.Source? {
    if let pdf = file(entry) {
      return .init(id: pdf.id, title: pdf.title, version: pdf.versionID, ordinal: pdf.ordinal, format: "PDF")
    }
    if let document = item(entry), document.kind == .markdown, let version = document.currentVersionID {
      let shown = (try? store.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(entry.id)))?.pinnedVersion ?? version
      let title = (try? store.boardDocumentName(version: shown)) ?? document.displayTitle
      let ext = URL(fileURLWithPath: title).pathExtension.uppercased()
      return .init(id: document.id, title: title, version: shown,
        ordinal: try? store.boardSourceOrdinal(version: shown), format: ["DOCX", "CSV"].contains(ext) ? ext : "MD")
    }
    if entry.board?.presentation == .imageCard, boardCards[entry.target]?.ocr != nil {
      return .init(id: entry.target, title: title(entry) + AtlasL10n.Canvas.识别文字, version: nil, format: "OCR")
    }
    return nil
  }

  func chooseBoardSource(_ entry: MapEntry? = nil, sync: Bool = false, matching name: String? = nil) {
    s.perform {
      var seen = Set<String>()
      var sources = entry.flatMap(boardSourceChoice).map { [$0] } ?? (entry == nil
        ? entries.compactMap(boardSourceChoice).filter { seen.insert($0.id).inserted } : [])
      if sources.isEmpty, entry == nil, let name {
        sources = s.docs.filter { $0.title.localizedCaseInsensitiveContains(name) }
          .map { .init(id: $0.id, title: $0.title, version: $0.versionID, ordinal: $0.ordinal, format: "PDF") }
      }
      if let name, !name.isEmpty, !AssistantIntent.refersToCurrent(name) {
        sources = sources.filter { $0.title.localizedCaseInsensitiveContains(name) }
      } else if name != nil, chosen.count == 1, let picked = chosen.first.flatMap(boardSourceChoice) {
        sources = [picked]
      }
      guard !sources.isEmpty else {
        throw AtlasStoreError.invalid(AtlasL10n.Canvas.还没有可展开的文档)
      }
      let boards = sync ? try store.allBoardSummaries() : []
      guard !sync || !boards.isEmpty else { throw AtlasStoreError.invalid(AtlasL10n.Canvas.请先从文档生成画板) }
      closeBoardReview()
      let first = sources[0]
      let previous = boards.first { $0.sourceIDs.contains(first.id) }
      boardOptions = .init(sources: sources, boards: boards)
      boardSourceID = first.id
      boardTargetID = (previous ?? boards.first)?.id
      prepareBoard(first, board: boardTargetID, enhanced: false)
    }
  }

  var boardReviewOptions: BoardReviewOptions? {
    guard let options = boardOptions, let source = options.sources.first(where: { $0.id == boardSourceID }) else { return nil }
    return BoardReviewOptions(request: options, source: source.id, board: boardTargetID, enhanced: enhancedBoard,
      sourceChanged: { id in
        guard let next = options.sources.first(where: { $0.id == id }) else { return }
        boardSourceID = id
        if let board = options.boards.first(where: { $0.sourceIDs.contains(id) }) { boardTargetID = board.id }
        prepareBoard(next, board: boardTargetID, enhanced: false)
      }, boardChanged: { id in
        boardTargetID = id
        prepareBoard(source, board: id, enhanced: false)
      }, enhance: {
        if s.profile == nil { s.openSettings() }
        else { prepareBoard(source, board: boardTargetID, enhanced: !enhancedBoard) }
      })
  }

  private func prepareBoard(_ choice: BoardReviewChoices.Source, board: String?, enhanced: Bool) {
    boardWorking?.cancel()
    boardWorking = nil
    boardError = nil
    if !enhanced { enhancedBoard = false }
    s.perform {
      let source = try store.boardSource(id: choice.id, version: choice.version)
      if enhanced {
        boardWorking = Task { @MainActor in
          do {
            let previous = try store.allBoardSummaries().first { $0.id == board }
            let structure = try await s.structureDesignBoard(source, existing: previous)
            try Task.checkCancellation()
            showBoardReview(try store.planBoard(source: source, updating: board, structure: structure))
            enhancedBoard = true
          } catch {
            if !Task.isCancelled { boardError = error.localizedDescription }
          }
          if !Task.isCancelled { boardWorking = nil }
        }
      } else {
        showBoardReview(try store.planBoard(source: source, updating: board))
      }
    }
  }

  func showBoardReview(_ plan: BoardSyncPlan) {
    boardSelected = Set(plan.changes.filter(\.selectedByDefault).map(\.id))
    boardReview = plan
    boardError = nil
  }

  func closeBoardReview() {
    boardWorking?.cancel()
    boardWorking = nil
    boardReview = nil
    boardError = nil
    reviewedProposalID = nil
    boardOptions = nil
    boardSourceID = nil
    boardTargetID = nil
    enhancedBoard = false
    separateCanvas = false
  }

  func applyBoardReview() {
    guard let plan = boardReview else { return }
    do {
      let shouldFocus = boardProposals.first { $0.id == reviewedProposalID }?.focusOnApply == true
      let newID = separateCanvas && !plan.synchronizing && reviewedProposalID == nil ? UUID().uuidString : nil
      let target = newID ?? plan.canvasID ?? store.canvasID
      let batch = try store.applyBoard(plan, selected: boardSelected, at: reviewedProposalID == nil && target == store.canvasID ? materialOrigin() : CGPoint(x: 80, y: 100),
        accepting: reviewedProposalID, newCanvasID: newID)
      if batch != nil && target != store.canvasID {
        closeBoardReview()
        try s.switchCanvas(target, jump: .board(plan.boardID))
        return
      }
      closeBoardReview()
      update()
      if batch != nil {
        if !plan.synchronizing || shouldFocus {
          setThreadFocus(nil)
          fitDesignBoard(plan.boardID)
          let images = entries.filter { $0.board?.boardID == plan.boardID && $0.board?.presentation == .imageCard }
          for image in images { recognizeBoardImage(image) }
        }
        focusLayout()
      }
    } catch { boardError = error.localizedDescription }
  }

  func focusBoardChange(_ change: BoardSyncPlan.Change) {
    if let id = change.placement, let e = entries.first(where: { $0.id == id }) {
      revealThreadEntrance(id)
      focusedReader = id
      select(e)
      positionAtEntrance(e)
    }
  }

  func openBoardSource(_ entry: MapEntry) {
    s.perform {
      guard let meta = entry.board, let document = meta.documentID, let version = meta.versionID, let anchor = meta.anchor else { return }
      openReader(.board(.init(source: try store.boardSource(id: document, version: version), anchor: anchor)))
    }
  }

  // MARK: - Meeting controls

  func handleMeetingShortcut(_ event: NSEvent) -> Bool {
    guard !s.commandPalette, boardReview == nil, canvasDiffPreview == nil else { return false }
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let key = event.charactersIgnoringModifiers?.lowercased()
    if !lecturing && !blackboard.enabled && handleSketchShortcut(event) { return true }
    if modifiers == .command, key == "l" {
      if !event.isARepeat { s.toggleAssistant() }; return true
    }
    if !blackboard.enabled, modifiers == [.command, .option], key == "p" {
      if !event.isARepeat { togglePresentation() }
      return true
    }
    guard modifiers.isEmpty, boardTour == nil else { return false }
    if presentationMode.wrappedValue {
      switch event.keyCode {
      case 123: if !event.isARepeat { stepPresentation(-1) }; return true
      case 124: if !event.isARepeat { stepPresentation(1) }; return true
      case 53 where !blackboard.enabled:
        if !event.isARepeat { escapePresentation() }
        return true
      default: break
      }
    }
    if meetingReview && (event.keyCode == 125 || event.keyCode == 126) {
      stepReview(event.keyCode == 125 ? 1 : -1)
      return true
    }
    if event.keyCode == 53 && (reviewTarget != nil || meetingReview) {
      if reviewTarget != nil { closeReviewBubble() } else { closeMeetingReview() }
      return true
    }
    if key == "m", let target = selectedReviewTarget ?? (presentationMode.wrappedValue ? currentPresentationStop?.id : nil) {
      if !event.isARepeat { openReviewBubble(target, mode: .add) }
      return true
    }
    if key == "n", selection.isEmpty, selectedRegions.isEmpty, !presentationMode.wrappedValue {
      if !event.isARepeat { createBoardNote() }
      return true
    }
    return false
  }

  func handleSketchShortcut(_ event: NSEvent) -> Bool {
    guard question == nil, stickyDraft == nil, editingRegion == nil,
      boardReview == nil, canvasDiffPreview == nil, !quickCaptureOpen else { return false }
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let active = lecturing || blackboard.enabled || sketchBarOpen
    if let key = event.canvasShortcut, let preset = Int(key),
       (active && modifiers == .option && (1...5).contains(preset)) ||
       ((lecturing || blackboard.enabled) && modifiers.isEmpty && (1...4).contains(preset)) {
      if !event.isARepeat { choosePen(preset) }
      return true
    }
    if sketchBarOpen, sketchTool == .select, !sketchController.selection.ids.isEmpty,
       modifiers.isEmpty || modifiers == .shift, (123...126).contains(event.keyCode) {
      let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
      let dx = event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0
      let dy = event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0
      let originals = editableSketches.filter { sketchController.selection.ids.contains($0.id) }
      replaceSketches(originals, originals.map { $0.translated(by: CGSize(width: dx, height: dy)) })
      return true
    }
    guard modifiers.isEmpty else { return false }
    if sketchBarOpen, sketchTool == .select {
      let ids = sketchController.selection.ids
      if event.keyCode == 53, !ids.isEmpty || sketchController.marquee != nil {
        sketchController.cancelActive()
        return true
      }
      if [51, 117].contains(event.keyCode) {
        if !event.isARepeat && !ids.isEmpty {
          sketchController.cancelActive()
          if lecturing { editScratch { $0.removeAll { ids.contains($0.id) } } }
          else { update { _ = try store.removeCanvasSketches(ids: ids) } }
        }
        return true
      }
    }
    let key = event.canvasShortcut
    if sketchBarOpen, key == "[" || key == "]" {
      if sketchTool == .eraser {
        sketchController.eraserSize = min(40, max(2.5, sketchController.eraserSize + (key == "]" ? 2.5 : -2.5)))
        return true
      }
      if sketchTool == .pen {
        penBinding.wrappedValue.adjustWidth(key == "]")
        return true
      }
    }
    if active && key == "c" {
      if !event.isARepeat { cyclePen() }
      return true
    }
    guard let key, let tool = CanvasSketchTool.excalidraw(for: key) else { return false }
    if tool == .text && !lecturing && !blackboard.enabled && event.window?.firstResponder !== coordinates.surface {
      return false
    }
    if tool == .select && !active && key != "1" { return false }
    if !event.isARepeat {
      focusLayout()
      if tool != .eraser {
        activateSketchTool(tool)
      } else if sketchBarOpen && sketchTool == .eraser {
        activateSketchTool(previousInkTool)
      } else {
        let preset = activePenPreset
        activateSketchTool(.eraser)
        sketchController.eraserHold = .init(keyCode: event.keyCode, previousPenPreset: preset)
      }
    }
    return true
  }

  func commitErasedInk(_ ids: Set<String>) {
    if lecturing { editScratch { $0.removeAll { ids.contains($0.id) } } }
    else { update { _ = try store.removeCanvasSketches(ids: ids) } }
  }

  // A lost key window may never deliver the release. Restore without reclaiming focus.
  @discardableResult func eraserKeyUp(_ keyCode: UInt16?) -> Bool {
    guard let hold = sketchController.eraserHold, keyCode == nil || keyCode == hold.keyCode else { return false }
    sketchController.eraserHold = nil
    guard sketchBarOpen, sketchTool == .eraser else { return false }
    guard keyCode == nil || hold.shouldRestore(at: ProcessInfo.processInfo.systemUptime) else {
      if hold.keyCode == 14, lecturing || blackboard.enabled, !eraserTipShown {
        eraserTipShown = true
        showingEraserTip = true
      }
      return true
    }
    if sketchController.contactTool == .eraser {
      sketchController.finishErase(telemetry: blackboard.enabled || lecturing ? classroomStats : nil, commit: commitErasedInk)
    }
    if let preset = hold.previousPenPreset {
      sketchStyle = .savedPen(preset, defaults: s.defaults)
    }
    activateSketchTool(previousInkTool)
    track(.tool, .shortcut, activePenPreset.map(ClassroomTelemetry.Detail.pen) ?? .tool(sketchTool))
    return true
  }

  func activateSketchTool(_ next: CanvasSketchTool) {
    sketchController.eraserHold = nil
    if next == .eraser && sketchTool != .eraser {
      previousInkTool = sketchBarOpen ? sketchTool : .pen
    }
    sketchBarOpen = true
    sketchTool = next
    if next != .laser { sketchController.stopLaser() }
  }

  @ViewBuilder func meetingOverlays(_ pane: CGSize) -> some View {
    if let stickyDraft {
      stickyEditor(stickyDraft, pane: pane).zIndex(14)
    }
    if let target = reviewTarget, !holdingSpace {
      let name = entries.first { $0.id == target }.map(title) ?? regionTree.regions[target]?.title
        ?? reviewByTarget[target]?.first?.targetTitle ?? AtlasL10n.Canvas.疑问
      ReviewAttachment(flight: gestureCamera, camera: camera, target: reviewFrame(target),
        pane: pane, inspector: meetingReview, content: reviewBubble(target, title: name))
        .zIndex(15)
    }
    if meetingReview {
      MeetingReviewPanel(marks: filteredReviewMarks, count: wholeLibraryReview ? libraryMarks.filter { !$0.resolved }.count : unresolvedReviewCount, filter: $reviewFilter,
        wholeLibrary: s.canvasViews.count > 1 ? $wholeLibraryReview : nil,
        active: reviewedMark, height: max(110, min(430, pane.height - 174)),
        choose: { mark in
          if let open = widgetReviewAction(mark) { open() } else { locateReviewMark(mark) }
        }, step: stepReview, copy: copyMeetingMinutes,
        export: exportMeetingMinutes, close: closeMeetingReview, widgetLocation: widgetReviewAction)
        .padding(.top, 12).padding(.trailing, 12).padding(.bottom, 52)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .zIndex(16)
    }
    if presentationMode.wrappedValue && boardTour == nil {
      let stops = presentationStops
      let index = min(presentation?.index ?? 0, max(0, stops.count - 1))
      HStack(spacing: 8) {
        BoardPresentationBar(title: currentPresentationStop?.title ?? "", index: index, count: stops.count,
          step: stepPresentation, mark: {
            if let id = selectedReviewTarget ?? currentPresentationStop?.id { openReviewBubble(id, mode: .add) }
          }, close: {
            sketchTool = .select
            sketchController.stopLaser()
            togglePresentation()
          }, canMark: selectedReviewTarget != nil || currentPresentationStop != nil,
          labelsGroups: stops.first?.isRegion ?? true)
      }
      .padding(.bottom, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
      .transition(AtlasMotion.surfaceTransition(reduceMotion))
      .zIndex(13)
    }
  }

  // MARK: - Review marks

  func reloadReviewMarks() throws {
    invalidateReviewHub()
    let marks = try store.boardReviewMarks(viewID: store.canvasID)
    if wholeLibraryReview { libraryMarks = try store.boardReviewMarks().filter { try store.boardReviewTarget($0.targetID) != nil } }
    guard marks != reviewMarks else { return }
    reviewMarks = marks
    reviewByTarget = Dictionary(grouping: marks, by: \.targetID)
  }

  var unresolvedReviewCount: Int { reviewMarks.filter { !$0.resolved }.count }

  private var filteredReviewMarks: [BoardReviewMark] { (wholeLibraryReview ? libraryMarks : reviewMarks).filter(reviewFilter.matches) }

  var selectedReviewTarget: String? {
    if selection.count == 1, selectedRegions.isEmpty { return selection.first }
    if selectedRegions.count == 1, selection.isEmpty { return selectedRegions.first }
    return nil
  }

  var reviewSummary: some View {
    Button(action: openMeetingReview) {
      Label(AtlasL10n.Canvas.条待处理("\(unresolvedReviewCount)"), systemImage: "pin.fill")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(AtlasPalette.terracotta)
        .padding(.horizontal, 7).padding(.vertical, 3)
    }
    .buttonStyle(.plain)
    .atlasFloatingBar()
    .accessibilityIdentifier("board.review.summary")
    .help(AtlasL10n.Canvas.打开评审待办)
  }

  @ViewBuilder func reviewBadges(candidates: [MapEntry], regions: [CanvasRegion], viewport: CGRect) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(candidates) { entry in
        let marks = reviewByTarget[entry.id]?.filter { !$0.resolved } ?? []
        let box = camera.distant ? overviewRect(entry) : frame(entry).offsetBy(
          dx: previewOffset(entry).width, dy: previewOffset(entry).height)
        if !marks.isEmpty && box.intersects(viewport) {
          BoardReviewBadge(marks: marks) {
            if marks.count == 1, let mark = marks.first, let open = widgetReviewAction(mark) { open() }
            else { openReviewBubble(entry.id, mode: .list) }
          }
            .accessibilityIdentifier("board.review.badge." + entry.id)
            .position(x: box.maxX - 10, y: max(10, box.minY - 4))
        }
      }
      ForEach(regions) { region in
        let marks = reviewByTarget[region.id]?.filter { !$0.resolved } ?? []
        let box = regionFrame(region)
        if !marks.isEmpty && box.intersects(viewport) {
          BoardReviewBadge(marks: marks) { openReviewBubble(region.id, mode: .list) }
            .accessibilityIdentifier("board.review.badge." + region.id)
            .position(x: box.maxX - 20, y: max(10, box.minY + 9))
        }
      }
    }.frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
  }

  private func reviewFrame(_ id: String) -> CGRect? {
    if let entry = entries.first(where: { $0.id == id }) {
      return CanvasFootprint.displayed(entry)
    }
    if let region = regionTree.regions[id] {
      return CGRect(origin: region.frame.origin, size: CGSize(width: min(210, region.frame.width), height: 34))
    }
    return nil
  }

  private func reviewBubble(_ target: String, title: String) -> some View {
    ReviewBubble(title: title, marks: reviewByTarget[target] ?? [], mode: reviewMode, selected: reviewedMark,
      change: changeReviewMode, save: { kind, text in
        changeReview(AtlasL10n.Canvas.已保存疑问) {
          if case .edit(let mark) = reviewMode {
            return try store.editBoardReviewMark(mark, kind: kind, note: text)
          }
          _ = try store.addBoardReviewMark(targetID: target, kind: kind, note: text)
          return true
        } completion: {
          if meetingReview { changeReviewMode(.list); focusLayout() } else { closeReviewBubble() }
        }
      }, resolve: { mark, text in
        changeReview(AtlasL10n.Canvas.已解决疑问) { try store.resolveBoardReviewMark(mark, resolution: text) }
      }, reopen: { mark in
        changeReview(AtlasL10n.Canvas.已重开疑问) { try store.resolveBoardReviewMark(mark, resolved: false) }
      }, remove: { mark in
        changeReview(AtlasL10n.Canvas.已删除疑问) { try store.deleteBoardReviewMark(mark) } completion: {
          if reviewByTarget[target, default: []].isEmpty { closeReviewBubble() }
          else { changeReviewMode(.list) }
        }
      }, ask: askReviewMark, close: closeReviewBubble, error: reviewMessage,
      cancelInput: { if presentationMode.wrappedValue { escapePresentation() } else { closeReviewBubble() } },
      widgetLocation: widgetReviewAction)
      .id(reviewEditorID)
  }

  private func changeReview(_ notice: String, operation: () throws -> Bool, completion: (() -> Void)? = nil) {
    do {
      if try operation() {
        try reloadReviewMarks()
        showUndoNotice(notice)
      }
      if let completion { completion() }
      else { changeReviewMode(.list); focusLayout() }
    } catch {
      reviewMessage = error.localizedDescription
    }
  }

  private func changeReviewMode(_ mode: ReviewBubble.Mode) {
    reviewMode = mode
    reviewEditorID = UUID()
    reviewMessage = nil
  }

  func openReviewBubble(_ id: String, mode: ReviewBubble.Mode) {
    if let entry = entries.first(where: { $0.id == id }) {
      if regionTree.collapsedOwner(of: entry.regionID) != nil { revealAncestors(of: entry.regionID) }
      selection = [id]
      selectedRegions = []
    } else if let region = regionTree.regions[id] {
      revealAncestors(of: region.parentID)
      selection = []
      selectedRegions = [id]
    }
    reviewTarget = id
    changeReviewMode(mode)
  }

  func closeReviewBubble() {
    guard reviewTarget != nil else { return }
    reviewTarget = nil
    changeReviewMode(.list)
    focusLayout()
  }

  func openMeetingReview() {
    s.perform { try reloadReviewMarks() }
    meetingReview = true
    reviewFilter = unresolvedReviewCount > 0 ? .pending : .all
    reviewedMark = nil
    if let first = filteredReviewMarks.first { locateReviewMark(first) }
  }

  func closeMeetingReview() {
    meetingReview = false
    reviewedMark = nil
    closeReviewBubble()
    focusLayout()
  }

  private func stepReview(_ offset: Int) {
    let marks = filteredReviewMarks
    guard !marks.isEmpty else { return }
    if let id = reviewedMark, let index = marks.firstIndex(where: { $0.id == id }) {
      locateReviewMark(marks[(index + offset + marks.count) % marks.count])
    } else if let id = reviewedMark, let current = reviewMarks.firstIndex(where: { $0.id == id }) {
      // A just-resolved row left the filter. Continue from its place in the meeting.
      let candidates = offset > 0 ? Array(reviewMarks.dropFirst(current + 1)) : Array(reviewMarks.prefix(current).reversed())
      if let next = candidates.first(where: reviewFilter.matches) { locateReviewMark(next) }
      else { locateReviewMark(offset > 0 ? marks[0] : marks[marks.count - 1]) }
    } else {
      locateReviewMark(offset > 0 ? marks[0] : marks[marks.count - 1])
    }
  }

  private func widgetReviewAction(_ mark: BoardReviewMark) -> (() -> Void)? {
    guard let anchor = mark.anchor, !anchor.isEmpty else { return nil }
    let targetCanvas: String
    let entry: MapEntry
    let descriptor: BoardWidgetDescriptor
    let cardTitle: String
    if let local = entries.first(where: { $0.id == mark.targetID }),
      let content = boardCards[local.target], let widget = BoardWidgetDescriptor.extract(from: content.body).descriptor {
      targetCanvas = store.canvasID
      entry = local
      descriptor = widget
      cardTitle = content.title
    } else {
      guard let target = try? store.boardReviewTarget(mark.targetID), !target.isRegion, target.canvasID != store.canvasID,
        let widget = try? store.canvas(target.canvasID).boardWidgets().first(where: { $0.entry.id == mark.targetID }) else { return nil }
      targetCanvas = target.canvasID
      entry = widget.entry
      descriptor = widget.descriptor
      cardTitle = widget.title
    }
    guard let plugin = widgetPlugins[descriptor.pluginID], !disabledPluginIDs.contains(plugin.id) else { return nil }
    return {
      if targetCanvas != store.canvasID {
        s.perform { try s.switchCanvas(targetCanvas, jump: .widgetMark(mark)) }
      } else {
        focusAndOpenWidget(.init(entry: entry, title: cardTitle, descriptor: descriptor,
          plugin: plugin, initialFocusTarget: anchor))
      }
    }
  }

  func locateWidgetReviewMark(_ mark: BoardReviewMark) {
    widgetReviewAction(mark)?()
  }

  func jumpToReviewMark(_ mark: BoardReviewMark) {
    if let openAnchor = widgetReviewAction(mark) { openAnchor() }
    else { locateReviewMark(mark) }
  }

  func locateReviewMark(_ mark: BoardReviewMark) {
    if let target = try? store.boardReviewTarget(mark.targetID), target.canvasID != store.canvasID {
      s.perform { try s.switchCanvas(target.canvasID, jump: .mark(mark)) }
      return
    }
    reviewedMark = mark.id
    setThreadFocus(nil)
    openReviewBubble(mark.targetID, mode: .list)
    guard let world = reviewFrame(mark.targetID) else { return }
    revealThreadEntrance(mark.targetID)
    var target = camera
    target.overview = false
    let openWidth = max(360, canvasSize.width - (meetingReview ? 368 : 0))
    target.zoom = min(1.12, max(0.70, (openWidth - 366) / max(1, world.width)))
    target.x = min(100, max(22, (openWidth - world.width * target.zoom - 346) / 2)) - world.minX * target.zoom
    target.y = canvasSize.height * 0.31 - world.minY * target.zoom
    glideCamera(to: target, locate: mark.targetID)
  }

  private func askReviewMark(_ mark: BoardReviewMark) {
    s.perform {
      let target = try store.boardReviewTarget(mark.targetID)
      let name = target?.title ?? mark.targetTitle
      let excerpt = target?.excerpt ?? ""
      let context = excerpt.isEmpty ? "" : "\n\n当前内容：\n" + excerpt
      let prompt = "为「\(name)」提出可落地的修订备选方案。\n会议疑问（\(mark.kind.label)）：\(mark.note)" + context
      if presentationMode.wrappedValue { togglePresentation() } else { closeMeetingReview() }
      let previous = question?.id
      if let entry = entries.first(where: { $0.id == mark.targetID }), canBranch(entry) {
        branchFromCard(entry, initialText: prompt)
      } else {
        compose(from: entries.first(where: { $0.id == mark.targetID }), initialText: prompt,
          regionOverride: target?.isRegion == true ? target?.id : nil)
      }
      if let draft = question, draft.id != previous, s.profile != nil { s.send(canvas: draft) }
    }
  }

  private var meetingMinutes: String {
    BoardMeetingMinutes.markdown(title: store.directory.lastPathComponent, marks: reviewMarks)
  }

  private func copyMeetingMinutes() {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(meetingMinutes, forType: .string)
    undoNotice = nil
    pasteNotice = AtlasL10n.Review.已复制会议纪要
  }

  private func exportMeetingMinutes() {
    guard let window = coordinates.surface?.window else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
    panel.nameFieldStringValue = AtlasL10n.Review.会议纪要md
    let contents = meetingMinutes
    panel.beginSheetModal(for: window) { result in
      guard result == .OK, let url = panel.url else { return }
      s.perform {
        try contents.write(to: url, atomically: true, encoding: .utf8)
        undoNotice = nil
        pasteNotice = AtlasL10n.Review.已导出会议纪要
      }
    }
  }

  // MARK: - Sticky notes

  func createBoardNote(at point: CGPoint? = nil) {
    guard stickyDraft == nil else { return }
    closeReviewBubble()
    let size = BoardNode.Role.note.size
    let center = worldPoint(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
    let origin = point ?? CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    let obstacles = entries.map(reserved) + regions.map(\.frame)
    let placement = CanvasFootprint.available(near: origin, size: size, obstacles: obstacles, viewport: canvasSize)
    stickyDraft = .init(frame: CGRect(origin: placement, size: size))
    revealWork(CGRect(origin: placement, size: size))
  }

  private func stickyEditor(_ draft: StickyDraft, pane: CGSize) -> some View {
    let box = screenRect(draft.frame)
    return VStack(alignment: .leading, spacing: 7) {
      Label(AtlasL10n.Canvas.便签, systemImage: "note.text").font(AtlasTypeface.reading.font(13).weight(.medium))
        .foregroundStyle(AtlasPalette.umber)
      ReviewEditor(placeholder: AtlasL10n.Canvas.写下刚想到的事, identifier: "board.note.input", initial: "",
        submit: { finishSticky(draft, text: $0) }, cancel: { stickyDraft = nil; focusLayout() },
        blur: { finishSticky(draft, text: $0) })
        .frame(height: 74)
    }
    .padding(10)
    .frame(width: draft.frame.width, alignment: .topLeading)
    .background(AtlasPalette.stickyPaper, in: RoundedRectangle(cornerRadius: 9))
    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(AtlasPalette.gold.opacity(0.46), lineWidth: 0.8).allowsHitTesting(false) }
    .shadow(color: AtlasPalette.umber.opacity(0.18), radius: 8, y: 3)
    .offset(x: min(max(12, box.minX), max(12, pane.width - draft.frame.width - 12)),
      y: min(max(16, box.minY), max(16, pane.height - draft.frame.height - 48)))
  }

  private func finishSticky(_ draft: StickyDraft, text: String) {
    guard stickyDraft?.id == draft.id else { return }
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { stickyDraft = nil; return }
    let ownsFocus = coordinates.surface?.window?.firstResponder is ReviewEditor.Field
    update {
      let entry = try store.addBoardNote(at: draft.frame.origin, body: body)
      stickyDraft = nil
      selection = [entry.id]
      selectedRegions = []
      showUndoNotice(AtlasL10n.Canvas.已贴便签)
    }
    if ownsFocus, stickyDraft == nil { focusLayout() }
  }

  // MARK: - Presentation

  var presentationStops: [PresentationStop] {
    let groups = regions.filter { $0.parentID == nil }
    let stops = groups.isEmpty ? entries.filter { $0.board?.parent == nil }.map {
      PresentationStop(id: $0.id, title: title($0), frame: CanvasFootprint.displayed($0), isRegion: false)
    } : groups.map { PresentationStop(id: $0.id, title: $0.title, frame: $0.frame, isRegion: true) }
    return stops.sorted { ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id) }
  }

  private var currentPresentationStop: PresentationStop? {
    let stops = presentationStops
    guard !stops.isEmpty else { return nil }
    return stops[min(presentation?.index ?? 0, stops.count - 1)]
  }

  func escapePresentation() {
    if sketchTool == .laser {
      sketchTool = .select
      sketchController.stopLaser()
      if inlineWidgetCard == nil { return }
    }
    if inlineWidgetCard != nil {
      inlineWidgetCard = nil
      focusLayout()
    } else {
      togglePresentation()
    }
  }

  func togglePresentation() {
    if presentationMode.wrappedValue {
      withAnimation(AtlasMotion.surface(reduceMotion)) { presentationMode.wrappedValue = false }
      restorePresentation()
      return
    }
    beginPresentation()
    selection = []
    selectedRegions = []
    framePresentationStep()
    focusLayout()
  }

  func beginPresentation() {
    interruptCameraGlide(save: false)
    settleGestureCamera()
    persist()
    closeMeetingReview()
    presentation = .init(camera: camera, selection: selection, selectedRegions: selectedRegions,
      unfolded: directoryUnfolded, foldedThreads: foldedThreads, thread: focusedThread,
      preFocusCamera: preFocusCamera, sketch: (sketchTool, sketchBarOpen))
    framePreview = nil
    sketchController.cancelActive()
    sketchController.stopLaser()
    sketchTool = .select
    sketchBarOpen = false
    resetScratch()
    s.perform { scratchState = try scratchpad.snapshot() }
    setThreadFocus(nil, moveCamera: false)
    withAnimation(AtlasMotion.surface(reduceMotion)) { presentationMode.wrappedValue = true }
  }

  func restorePresentation(animateCamera: Bool = false) {
    finishLessonSession()
    presenter?.close()
    presenter = nil
    guard let saved = presentation else { return }
    let removed = !s.canvasViews.isEmpty && !s.canvasViews.contains { $0.id == store.canvasID }
    if scratchState != nil && !removed { s.perform { try scratchpad.checkpoint() } }
    sketchController.cancelActive()
    resetScratch()
    inlineWidgetCard = nil
    interruptCameraGlide(save: false)
    settleGestureCamera()
    if boardTour != nil { foldedThreads = saved.foldedThreads }
    boardTour = nil
    s.boardTourActive = false
    tourError = nil
    presentation = nil
    if removed { return }
    closeMeetingReview()
    sketchTool = saved.sketch.tool
    sketchBarOpen = saved.sketch.open
    if sketchTool != .laser { sketchController.stopLaser() }
    directoryUnfolded = saved.unfolded
    update()
    setThreadFocus(saved.thread, moveCamera: false)
    preFocusCamera = saved.preFocusCamera
    selection = saved.selection
    selectedRegions = saved.selectedRegions
    if animateCamera { glideCamera(to: saved.camera, persistTarget: false, duration: 0.36) }
    else { camera = saved.camera }
    focusLayout()
  }

  func stepPresentation(_ offset: Int) {
    guard var state = presentation else { return }
    let next = state.index + offset
    guard sketchController.activeStroke == nil, presentationStops.indices.contains(next) else { return }
    rememberTeachingPosition(before: presentationStops[next].id)
    inlineWidgetCard = nil
    closeReviewBubble()
    state.index = next
    presentation = state
    selection = []
    selectedRegions = []
    framePresentationStep()
    focusLayout()
  }

  func framePresentationStep() {
    guard sketchController.activeStroke == nil else { return }
    visitLessonStop(playback.current)
    guard let stop = currentPresentationStop else { return }
    if stop.isRegion, regionTree.regions[stop.id]?.collapsed == true { revealAncestors(of: stop.id) }
    guard let target = framedCamera(stop.frame, inset: 68, maxZoom: 1.12) else { return }
    glideCamera(to: target, persistTarget: false, duration: 0.46)
  }
}
