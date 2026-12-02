import AppKit
import AtlasCore
import SwiftUI

struct BoardTourStop: Identifiable, Codable, Equatable {
  enum TargetKind: Codable, Equatable {
    case region(key: String)
    case card(id: String)
    case viewport(x: Double, y: Double, width: Double, height: Double)

    init(viewport: CGRect) {
      self = .viewport(x: viewport.minX, y: viewport.minY, width: viewport.width, height: viewport.height)
    }

    func bounds(regions: [String: CanvasRegion], cardFrame: (String) -> CGRect?) -> CGRect? {
      let frame: CGRect?
      switch self {
      case .region(let key): frame = regions[key]?.frame
      case .card(let id): frame = cardFrame(id)
      case .viewport(let x, let y, let width, let height):
        guard width > 0, height > 0 else { return nil }
        frame = CGRect(x: x, y: y, width: width, height: height)
      }
      guard let frame, !frame.isEmpty, frame.minX.isFinite, frame.minY.isFinite,
        frame.maxX.isFinite, frame.maxY.isFinite else { return nil }
      return frame
    }
  }

  let id: String
  var title: String
  var speakerNote: String
  let targetKind: TargetKind

  init(id: String = UUID().uuidString, title: String, speakerNote: String = "", targetKind: TargetKind) {
    self.id = id
    self.title = title
    self.speakerNote = speakerNote
    self.targetKind = targetKind
  }

  private enum CodingKeys: String, CodingKey { case id, title, speakerNote, targetKind }

  init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    self.init(id: try fields.decode(String.self, forKey: .id),
      title: try fields.decode(String.self, forKey: .title),
      speakerNote: try fields.decodeIfPresent(String.self, forKey: .speakerNote) ?? "",
      targetKind: try fields.decode(TargetKind.self, forKey: .targetKind))
  }
}

struct BoardTourRoute: Codable, Equatable {
  var stops: [BoardTourStop]

  static func byRegion(_ regions: [CanvasRegion], entries: [MapEntry], title: (MapEntry) -> String) -> Self {
    let roots = regions.filter { $0.parentID == nil }.sorted {
      ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id)
    }
    if !roots.isEmpty {
      return .init(stops: roots.map { .init(id: "region." + $0.id, title: $0.title, targetKind: .region(key: $0.id)) })
    }
    let topLevel = entries.filter { $0.board?.parent == nil && $0.regionID == nil }
      .sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }
    return .init(stops: topLevel.map { .init(id: "card." + $0.id, title: title($0), targetKind: .card(id: $0.id)) })
  }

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

extension AtlasStore {
  private var boardTourKey: String { "board.tour.v1." + canvasID }

  func boardTourRoute() throws -> BoardTourRoute? {
    try readViewState(BoardTourRoute?.self, key: boardTourKey) ?? nil
  }

  // A null value resets the override and lets the board generate fresh stops on its next tour.
  func saveBoardTourRoute(_ route: BoardTourRoute?) throws {
    try saveViewState(route, key: boardTourKey)
  }
}

struct BoardTourPlayback {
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
  var notesShown = true

  init(route: BoardTourRoute, isTemporary: Bool = false) {
    self.route = route
    self.isTemporary = isTemporary
  }

  var current: BoardTourStop? { route.stops.indices.contains(index) ? route.stops[index] : nil }
  var visibleNote: String? {
    guard notesShown, let note = current?.speakerNote.trimmingCharacters(in: .whitespacesAndNewlines),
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
    let currentID = current?.id
    self.route = route
    if let currentID, select(currentID) { return }
    index = min(index, max(0, route.stops.count - 1))
  }
}

extension MapOverview {
  var canStartBoardTour: Bool { isVisible && boardReview == nil && canvasDiffPreview == nil }

  private var regionalTourRoute: BoardTourRoute { .byRegion(regions, entries: entries, title: title) }

  func toggleBoardTour() {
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
      sketchTool = .select
      sketchBarOpen = false
      sketchController.stopLaser()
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

  func handleBoardTourShortcut(_ event: NSEvent) -> Bool {
    guard boardTour != nil, !s.commandPalette,
      event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
      let window = coordinates.surface?.window, window.attachedSheet == nil, !window.isSheet,
      (window.firstResponder as? NSTextView)?.isEditable != true,
      (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
      !PluginWidgetFocusableWebView.hasFocus(in: window) else { return false }
    switch event.keyCode {
    case 49, 124: if !event.isARepeat { stepTour(.next) }
    case 123: if !event.isARepeat { stepTour(.previous) }
    case 53: if !event.isARepeat { finishBoardTour() }
    default: return false
    }
    return true
  }

  func stepTour(_ direction: BoardTourPlayback.Direction) {
    guard boardTour?.step(direction) == true else { return }
    frameBoardTourStop()
  }

  func selectTourStop(_ id: String) {
    guard boardTour?.select(id) == true else { return }
    frameBoardTourStop()
  }

  func showTourNotes(_ show: Bool) {
    let hadNote = boardTour?.visibleNote != nil
    boardTour?.notesShown = show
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
    guard let tour = boardTour, let stop = tour.current else { return }
    revealTourTarget(stop.targetKind)
    guard let bounds = tourBounds(for: stop.targetKind) else {
      interruptCameraGlide(save: false)
      return
    }
    let clearance = BoardPresentationHUD.bottomClearance(hasNote: tour.visibleNote != nil)
    let inset = BoardPresentationHUD.framingInset(in: canvasSize, clearance: clearance)
    guard let target = framedCamera(bounds, inset: inset, maxZoom: MapCamera.maximumZoom,
      bottomClearance: clearance) else { return }
    glideCamera(to: target, persistTarget: false, duration: 0.46)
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
