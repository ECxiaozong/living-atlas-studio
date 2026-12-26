import AppKit
import AtlasCore
import SwiftUI
import WebKit

extension BoardTourRoute {
  static func forRegion(_ region: CanvasRegion, regions: [CanvasRegion], entries: [MapEntry],
                        cards: [String: BoardCard], title: (MapEntry) -> String) -> Self {
    let tree = CanvasRegionTree(regions)
    let members = entries.filter { tree.belongsToSelection($0.regionID, selected: [region.id]) }
      .sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }
    let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    var overview = BoardTourStop(id: "region." + region.id, title: region.title, targetKind: .region(key: region.id))
    var stops = [overview]
    var visited = Set<BoardAtlasJumpTarget>()
    for entry in members {
      let card = cards[entry.target]
      let cardTitle = card?.title ?? title(entry)
      let reading = BoardReadingText(title: cardTitle, body: card?.body ?? "")
      let queries = [cardTitle, reading.summary].flatMap(BoardInlineMarkdown.parse)
        .compactMap { $0.link.flatMap(BoardInlineMarkdown.atlasTarget(from:)) }
      let heading = BoardInlineMarkdown.plainText(reading.title).trimmingCharacters(in: .whitespacesAndNewlines)
      let summary = BoardInlineMarkdown.plainText(reading.summary).trimmingCharacters(in: .whitespacesAndNewlines)
      let excerpt = summary.count > 320 ? String(summary.prefix(320)) + "…" : summary
      let note = [heading, excerpt].filter { !$0.isEmpty }.joined(separator: "\n")
      for query in queries {
        guard let target = BoardAtlasJumpResolver.resolve(query, regions: regions, entries: entries, cards: cards),
          visited.insert(target).inserted else { continue }
        switch target {
        case .region(let id) where id == region.id:
          overview.speakerNote = note
        case .region(let id):
          if let group = tree.regions[id] {
            stops.append(.init(id: "region." + id, title: group.title, speakerNote: note, targetKind: .region(key: id)))
          }
        case .card(let id):
          if let destination = byID[id] {
            stops.append(.init(id: "card." + id, title: BoardInlineMarkdown.plainText(title(destination)),
              speakerNote: note, targetKind: .card(id: id)))
          }
        case .board: break
        }
      }
    }
    if !visited.isEmpty || members.isEmpty {
      stops[0] = overview
      return .init(stops: stops)
    }
    return .init(stops: members.map { .init(id: "card." + $0.id, title: BoardInlineMarkdown.plainText(title($0)),
      targetKind: .card(id: $0.id)) })
  }

  mutating func move(_ id: String, _ direction: BoardTourPlayback.Direction) {
    guard let index = stops.firstIndex(where: { $0.id == id }),
      let destination = direction.index(after: index, count: stops.count) else { return }
    stops.swapAt(index, destination)
  }

  mutating func edit(_ stop: BoardTourStop) {
    guard let index = stops.firstIndex(where: { $0.id == stop.id }) else { return }
    stops[index] = stop
  }

  mutating func remove(_ id: String) {
    stops.removeAll { $0.id == id }
  }
}

struct BoardTourPlayback: Equatable {
  enum Direction: Int {
    case previous = -1, next = 1

    func index(after current: Int, count: Int) -> Int? {
      guard (0..<count).contains(current) else { return nil }
      let destination = current + rawValue
      return (0..<count).contains(destination) ? destination : nil
    }
  }

  private(set) var route: BoardTourRoute
  let isTemporary: Bool
  private(set) var index = 0
  var notesShown = false
  var spotlight: Bool
  private(set) var revealed = Set<String>()
  var covered: Bool { current.map { $0.curtain && !revealed.contains($0.id) } ?? false }
  mutating func reveal() { if let current { revealed.insert(current.id) } }

  init(route: BoardTourRoute, isTemporary: Bool = false) {
    self.route = route
    self.isTemporary = isTemporary
    spotlight = route.spotlight
  }

  var current: BoardTourStop? { route.stops.indices.contains(index) ? route.stops[index] : nil }
  var visibleNote: String? {
    guard current?.fixedZoom == nil, notesShown, let note = current?.speakerNote.trimmingCharacters(in: .whitespacesAndNewlines),
      !note.isEmpty else { return nil }
    return note
  }

  func canStep(_ direction: Direction) -> Bool {
    direction.index(after: index, count: route.stops.count) != nil
  }

  @discardableResult mutating func step(_ direction: Direction) -> Bool {
    guard let destination = direction.index(after: index, count: route.stops.count) else { return false }
    index = destination
    return true
  }

  @discardableResult mutating func select(_ id: String) -> Bool {
    guard let destination = route.stops.firstIndex(where: { $0.id == id }) else { return false }
    index = destination
    return true
  }

  mutating func replaceRoute(_ route: BoardTourRoute) {
    let previous = Dictionary(uniqueKeysWithValues: self.route.stops.map { ($0.id, $0) })
    for stop in route.stops {
      if let old = previous[stop.id],
         old.curtain != stop.curtain || old.curtainSummary != stop.curtainSummary || old.targetKind != stop.targetKind {
        revealed.remove(stop.id)
      }
    }
    revealed.formIntersection(Set(route.stops.map(\.id)))
    let currentID = current?.id
    if self.route.spotlight != route.spotlight { spotlight = route.spotlight }
    self.route = route
    if let currentID, select(currentID) { return }
    index = min(index, max(0, route.stops.count - 1))
  }
}

extension MapOverview {
  var canStartBoardTour: Bool { isVisible && boardReview == nil && canvasDiffPreview == nil }

  var regionalTourRoute: BoardTourRoute { .byRegion(regions, entries: entries, title: title) }

  // Standalone blackboards can gain questions after import, without entering presentation.
  var navigationTour: BoardTourPlayback? {
    if let boardTour { return boardTour }
    guard blackboard.enabled, !lecturing, !problems.isEmpty else { return nil }
    var tour = BoardTourPlayback(route: .init(stops: problems))
    if let id = lessonSession?.visits.last?.stopID { tour.select(id) }
    return tour
  }

  // Resolve legacy spatial ink only when the catalog opens, never on each pen sample.
  func taughtStops() -> Set<String> {
    let taught = Set(lessonSession?.taughtProblemIDs ?? [])
    let ownership = BlackboardProblemOwnership(entries: entries, cards: boardCards,
      stops: boardTour?.route.stops ?? problems, strokes: sketches + scratch)
    return Set(ownership.units.compactMap { unit in
      taught.contains(unit.problemID) || unit.hasClassroomInk ? unit.stopID : nil
    })
  }

  func jumpToQuestion(_ id: String) {
    guard sketchController.activeStroke == nil else { return }
    if boardTour != nil {
      selectLesson(id, source: .hud)
    } else if let problem = problems.first(where: { $0.id == id }),
              let bounds = tourBounds(for: problem.targetKind) {
      rememberTeachingPosition(before: id)
      visitLessonStop(problem)
      glideCamera(to: problemCamera(bounds))
      focusLayout()
      track(.jump, .hud)
    }
  }

  func toggleBoardTour() {
    guard !blackboard.enabled || boardTour == nil else { return }
    if boardTour != nil { finishBoardTour() }
    else if let region = selectedTourRegion { startBoardTour(in: region) }
    else { startBoardTour(byRegion: false) }
  }

  var selectedTourRegion: CanvasRegion? {
    guard selection.isEmpty, selectedRegions.count == 1, let id = selectedRegions.first else { return nil }
    return regionTree.regions[id]
  }

  func startBoardTour(in region: CanvasRegion) {
    startBoardTour(byRegion: false, region: region)
  }

  func startBoardTour(byRegion: Bool, region: CanvasRegion? = nil) {
    guard canStartBoardTour else { return }
    if boardTour == nil {
      if presentationMode.wrappedValue { togglePresentation() }
      closeSpotlight()
      beginPresentation()
    }
    tourError = nil
    var customRoute: BoardTourRoute?
    if !byRegion && region == nil {
      do { customRoute = try store.boardTourRoute() }
      catch { tourError = AtlasL10n.Tour.loadFailed }
    }
    let route = region.map { BoardTourRoute.forRegion($0, regions: regions, entries: entries, cards: boardCards, title: title) }
      ?? customRoute ?? regionalTourRoute
    boardTour = .init(route: route, isTemporary: region != nil)
    s.boardTourActive = true
    frameBoardTourStop()
    focusLayout()
  }

  func finishBoardTour() {
    withAnimation(AtlasMotion.surface(reduceMotion)) { presentationMode.wrappedValue = false }
    restorePresentation(animateCamera: true)
  }

  var spaceAdvancesTour: Bool { boardTour != nil && !blackboard.enabled && !sketchBarOpen }

  func tourPreview(_ stop: BoardTourStop) -> String {
    let note = stop.speakerNote.trimmingCharacters(in: .whitespacesAndNewlines)
    if !note.isEmpty { return note }
    switch stop.targetKind {
    case .region(let id): return AtlasL10n.Table.cards(regionCounts[id] ?? 0)
    case .card(let id):
      guard let entry = entries.first(where: { $0.id == id }) else { return stop.title }
      let snippet = projectionBody(entry).prefix(140).trimmingCharacters(in: .whitespacesAndNewlines)
      return snippet.isEmpty ? title(entry) : snippet
    case .viewport: return AtlasL10n.Tour.currentViewport
    }
  }

  func handleBoardTourShortcut(_ event: NSEvent) -> Bool {
    guard (lecturing || blackboard.enabled), !s.commandPalette, !quickCaptureOpen, endSummary == nil,
      let window = coordinates.surface?.window, window.attachedSheet == nil, !window.isSheet,
      !CanvasHistoryRoute.isEditingText(in: event.window ?? window),
      !PluginWidgetFocusableWebView.hasFocus(in: window) else { return false }
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let key = event.charactersIgnoringModifiers?.lowercased()
    if let tour = boardTour, !blackboard.enabled {
      if modifiers.isEmpty, event.canvasShortcut == "g" {
        if !event.isARepeat && !tourPopoverOpen { toggleTourGrid() }
        return true
      }
      if showsTourGrid {
        let stops = tour.route.stops
        guard modifiers.isEmpty else { return [49, 116, 121, 123, 124, 125, 126].contains(event.keyCode) }
        switch event.keyCode {
        case 53: if !event.isARepeat { toggleTourGrid() }
        case 36, 76:
          if !event.isARepeat && stops.indices.contains(tourGridFocus) {
            let id = stops[tourGridFocus].id
            toggleTourGrid()
            selectTourStop(id)
          }
        case 123, 124, 125, 126:
          let delta = [123: -1, 124: 1, 125: tourGridColumns, 126: -tourGridColumns][Int(event.keyCode)] ?? 0
          tourGridFocus = max(0, min(stops.count - 1, tourGridFocus + delta))
        default: break
        }
        return true
      }
    }
    // The floating panel normally leaves keyboard focus with the drawing surface.
    if let presenter, presenter.isVisible, presenter.handleFontShortcut(event) { return true }
    if blackboard.enabled, modifiers == [.option, .command], event.canvasShortcut == "g" {
      if !event.isARepeat { classroomAction(.plotFunction, source: .shortcut) }
      return true
    }
    if modifiers.isEmpty, event.keyCode == 48, let presenter {
      guard !(event.window?.className.contains("Popover") ?? false),
            !CanvasHistoryRoute.isEditingText(in: presenter),
            !chosen.contains(where: { $0.board?.presentation == .compactNode }),
            !CanvasHistoryRoute.isEditingText(in: window), coordinates.surface?.canvasOverlayOpen != true,
            !showClassroomGuide, plotRequest == nil, !confirmClearScratch, !spotlightOpen.wrappedValue,
            question == nil, stickyDraft == nil, editingRegion == nil, reviewTarget == nil,
            boardReview == nil, canvasDiffPreview == nil, sketchController.draft == nil,
            presenter.assistant?.circling != true else { return false }
      if !event.isARepeat {
        presenter.setCompact(!presenter.controls.compact)
        focusLayout()
      }
      return true
    }
    if modifiers == .command, event.canvasShortcut == "[", !teachingBackStack.isEmpty {
      if !event.isARepeat { restoreTeachingPosition() }
      return true
    }
    if event.keyCode == 53, presenter?.assistant?.circling == true {
      if !event.isARepeat { presenter?.assistant?.toggleCircle() }
      return true
    }
    if modifiers == [.option, .command], ["5","6"].contains(event.canvasShortcut ?? "") {
      if !event.isARepeat {
        if presenter == nil { openBlackboardTeleprompter() }
        presenter?.setCompact(false)
        if event.canvasShortcut == "5" { presenter?.assistant?.toggleCircle() }
        else { presenter?.assistant?.choose(.diagram) }
      }
      return true
    }
    if lecturing, playback.current != nil, modifiers == [.option, .command],
       let key = event.canvasShortcut, let index = Int(key), (1...4).contains(index) {
      if !event.isARepeat {
        if presenter == nil { togglePresenter() }
        if presenter?.controls.compact == true { presenter?.setCompact(false) }
        presenter?.assistant?.choose(LectureAction.quick[index - 1])
      }
      return true
    }
    if modifiers == [.option, .command], key == "t" {
      if !event.isARepeat {
        if lecturing { togglePresenter() } else { openBlackboardTeleprompter() }
      }
      return true
    }
    if handleSketchShortcut(event) { return true }
    guard modifiers.isEmpty else { return false }
    // Let the popover or LectureMath zoom monitor see Escape before the canvas.
    if event.keyCode == 53, blackboard.enabled { return false }
    guard boardTour != nil else { return false }
    if key == "u" { boardTour?.reveal(); return true }
    switch event.keyCode {
    case 49 where spaceAdvancesTour: if !event.isARepeat { stepTour(.next) }
    case 124, 121: if !event.isARepeat { stepTour(.next) }
    case 123, 116: if !event.isARepeat { stepTour(.previous) }
    case 53: if !event.isARepeat { finishBoardTour() }
    default: return false
    }
    return true
  }

  func stepTour(_ direction: BoardTourPlayback.Direction) {
    guard let tour = boardTour, let next = direction.index(after: tour.index, count: tour.route.stops.count) else { return }
    selectTourStop(tour.route.stops[next].id)
  }

  func selectTourStop(_ id: String) {
    guard sketchController.activeStroke == nil, var tour = boardTour, tour.select(id) else { return }
    rememberTeachingPosition(before: id)
    boardTour = tour
    frameBoardTourStop()
  }

  func showTourNotes(_ show: Bool) {
    let hadNote = boardTour?.visibleNote != nil
    boardTour?.notesShown = show && presenter == nil
    if hadNote != (boardTour?.visibleNote != nil) { frameBoardTourStop() }
  }

  func tourBounds(for target: BoardTourStop.TargetKind) -> CGRect? {
    target.bounds(regions: regionTree.regions) { id in
      entries.first { $0.id == id }.map { CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: size($0)) }
    }
  }

  func revealTourTarget(_ target: BoardTourStop.TargetKind) {
    let revealRegion: String?
    switch target {
    case .region(let key): revealRegion = key
    case .card(let id):
      if !showsEntrance(id) {
        foldedThreads.subtract(threads.ancestors(of: id))
        refreshThreads()
      }
      revealRegion = entries.first { $0.id == id }?.regionID
    case .viewport: revealRegion = nil
    }
    if regionTree.collapsedOwner(of: revealRegion) != nil { revealAncestors(of: revealRegion) }
  }

  func frameBoardTourStop() {
    guard endSummary == nil, sketchController.activeStroke == nil, let tour = boardTour, let stop = tour.current else { return }
    visitLessonStop(stop)
    revealTourTarget(stop.targetKind)
    guard let bounds = tourBounds(for: stop.targetKind) else {
      interruptCameraGlide(save: false)
      return
    }
    if stop.fixedZoom == 1 {
      glideCamera(to: problemCamera(bounds), persistTarget: false, duration: 0.32)
      return
    }
    let clearance = BoardPresentationHUD.bottomClearance(hasNote: tour.visibleNote != nil)
    let inset = BoardPresentationHUD.framingInset(in: canvasSize, clearance: clearance)
    guard let target = framedCamera(bounds, inset: inset, maxZoom: MapCamera.maximumZoom,
      bottomClearance: clearance) else { return }
    let preview = CameraFlight(from: cameraPose(gestureCamera.target ?? camera), to: cameraPose(target), viewport: canvasSize)
    let shouldArc = preview.distance > 0.55
    let zoomDelta = abs(log(max(0.05, target.zoom) / max(0.05, camera.zoom)))
    let tourDuration = min(0.94, max(0.54, 0.46 + 0.19 * preview.distance + 0.12 * zoomDelta))
    glideCamera(to: target, persistTarget: false, duration: tourDuration, pullBack: shouldArc)
  }

  var selectedTourTarget: (title: String, kind: BoardTourStop.TargetKind)? {
    if selection.count == 1, selectedRegions.isEmpty, let entry = chosen.first {
      return (title(entry), .card(id: entry.id))
    }
    if selection.isEmpty, selectedRegions.count == 1, let key = selectedRegions.first, let group = regionTree.regions[key] {
      return (group.title, .region(key: key))
    }
    return nil
  }

  func appendTourSelection() {
    guard let selectedTourTarget else { return }
    changeTourRoute { $0.stops.append(.init(title: selectedTourTarget.title, targetKind: selectedTourTarget.kind)) }
  }

  func appendTourViewport() {
    let pose = cameraPose(gestureCamera.target ?? camera)
    let clearance = BoardPresentationHUD.bottomClearance(hasNote: boardTour?.visibleNote != nil)
    let inset = BoardPresentationHUD.framingInset(in: canvasSize, clearance: clearance)
    let size = CGSize(width: canvasSize.width, height: canvasSize.height - clearance)
    guard size.width > 2 * inset, size.height > 2 * inset else { return }
    let rect = pose.worldRect(in: size).insetBy(dx: inset / pose.zoom, dy: inset / pose.zoom)
    changeTourRoute { $0.stops.append(.init(title: AtlasL10n.Tour.currentViewport, targetKind: .init(viewport: rect))) }
  }

  @discardableResult func changeTourRoute(_ change: (inout BoardTourRoute) -> Void) -> Bool {
    guard var route = boardTour?.route else { return false }
    change(&route)
    return saveTourRoute(route, override: route)
  }

  func resetTourRoute() {
    guard boardTour?.isTemporary == false else { return }
    _ = saveTourRoute(regionalTourRoute, override: nil)
  }

  private func saveTourRoute(_ route: BoardTourRoute, override: BoardTourRoute?) -> Bool {
    guard var tour = boardTour else { return false }
    do {
      if !tour.isTemporary { try store.saveBoardTourRoute(override) }
      tourError = nil
      let previousID = tour.current?.id
      let hadNote = tour.visibleNote != nil
      tour.replaceRoute(route)
      boardTour = tour
      if previousID != tour.current?.id || hadNote != (tour.visibleNote != nil) { frameBoardTourStop() }
      return true
    } catch {
      tourError = AtlasL10n.Tour.saveFailed
      return false
    }
  }
}
