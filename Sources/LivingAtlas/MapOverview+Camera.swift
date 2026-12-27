import AppKit
import AtlasCore
import SwiftUI

extension MapOverview {
  // MARK: - Projection and visibility

  var answerGrowth: Double {
    guard !camera.overview else { return 0 }
    let tallest = answerHeights.compactMap { naturalAnswers.contains($0.key) ? $0.value : nil }.max() ?? 200
    return max(0, tallest - 200)
  }

  func worldPoint(_ p: CGPoint) -> CGPoint {
    let view = gestureCamera.target ?? camera
    return CGPoint(x: (p.x - view.x) / view.zoom, y: (p.y - view.y) / view.zoom)
  }

  func screenRect(_ world: CGRect) -> CGRect {
    CGRect(x: camera.x + world.minX * camera.zoom, y: camera.y + world.minY * camera.zoom,
      width: world.width * camera.zoom, height: world.height * camera.zoom)
  }

  func worldViewport(_ rect: CGRect, extraHeight: Double = 0) -> CGRect {
    let z = camera.zoom
    let rect = CGRect(x: (rect.minX - camera.x) / z, y: (rect.minY - camera.y) / z,
      width: rect.width / z, height: rect.height / z)
    // A growing answer and a live drag or resize can extend past the persisted bounds.
    return rect.insetBy(dx: -(max(abs(drag.width), abs(regionDrag.width)) / z + abs(resizeDelta.width)),
      dy: -(max(abs(drag.height), abs(regionDrag.height)) / z + abs(resizeDelta.height) + extraHeight))
  }

  func frame(_ e: MapEntry) -> CGRect {
    let delta = regionDrag == .zero ? drag : regionDrag
    let d = delta != .zero && (regionTree.belongsToSelection(e.regionID, selected: selectedRegions)
      || selection.contains(e.id)) ? delta : .zero
    let z = camera.zoom
    let w = size(e)
    return CGRect(
      x: camera.x + e.x * z + d.width, y: camera.y + e.y * z + d.height, width: w.width * z,
      height: w.height * z)
  }

  func visible(_ viewport: CGRect, margin: CGFloat = CanvasHydration.margin) -> [MapEntry] {
    let padded = viewport.insetBy(dx: -margin, dy: -margin)
    let world = worldViewport(padded, extraHeight: answerGrowth)
    let held = interactingReaders
    return visibility.entrances(in: world, keeping: held).filter { entry in
      showsEntrance(entry.id) && (held.contains(entry.id) || frame(entry).intersects(padded))
    }
  }

  func overviewRect(_ entry: MapEntry) -> CGRect {
    let rect = screenRect(CanvasFootprint.displayed(entry))
    if entry.regionID.map(laneRegions.contains) == true, entry.board != nil { return rect }
    return CGRect(origin: rect.origin, size: CGSize(
      width: max(3, min(rect.width, CanvasFootprint.preview.width * camera.zoom)),
      height: max(3, min(rect.height, 58 * camera.zoom))))
  }

  func sourcePageSize(in pane: CGSize) -> CGSize {
    CGSize(width: min(610, max(0, pane.width - 32)), height: min(510, max(0, pane.height - 32)))
  }

  // MARK: - Gestures and camera flights

  func noteCanvasMotion(cameraMoved: Bool = true) {
    if !gestureCamera.needsSave && gestureCamera.frozenReaders == nil {
      clearHover()
      if entries.contains(where: { $0.board == nil }) {
        gestureCamera.frozenReaders = readers(visible(CGRect(origin: .zero, size: canvasSize)))
      }
    }
    if cameraMoved { gestureCamera.needsSave = true }
    hydrationIdle.schedule(after: .milliseconds(300)) {
      settleGestureCamera()
      gestureCamera.frozenReaders = nil
      if gestureCamera.needsSave { gestureCamera.needsSave = false; persist() }
    }
  }

  func settleGestureCamera() {
    guard let target = gestureCamera.target else { return }
    camera = target
    gestureCamera.target = nil
  }

  func panFromGesture(_ dx: CGFloat, _ dy: CGFloat) {
    trial.action("pan")
    interruptCameraGlide()
    noteCanvasMotion()
    var next = gestureCamera.target ?? camera
    next.x += dx
    next.y += dy
    presentGestureCamera(next)
  }

  func zoomFromGesture(_ factor: CGFloat, at point: CGPoint) {
    interruptCameraGlide()
    let prior = gestureCamera.target ?? camera
    var next = prior
    next.scale(factor, at: point)
    guard next.zoom != prior.zoom else { return }
    noteCanvasMotion()
    presentGestureCamera(next)
  }

  // Keep a longer vertical strip around handwritten sheets. The static ink
  // canvas uses this same padding so the camera cannot outrun its pixels.
  var verticalOverscan: CGFloat {
    blackboard.enabled && (!sketches.isEmpty || !scratch.isEmpty) ? 720 : CanvasHydration.gestureMargin
  }

  private func presentGestureCamera(_ next: MapCamera) {
    if next.zoom < 0.45, inlineWidgetCard != nil { inlineWidgetCard = nil }
    // Floating drafts and inspectors have their own screen-space placement rules.
    // An ink-only sheet still has transformed layers and overscan.
    guard !entries.isEmpty || !regions.isEmpty || !sketches.isEmpty || !scratch.isEmpty,
      question == nil, inspected == nil, marquee == nil,
      canvasDiffPreview == nil,
      inlineMarkdown == nil, inlineWholePDF == nil, searchVisit?.pdf == nil,
      drag == .zero, regionDrag == .zero, resizeID == nil
    else {
      settleGestureCamera()
      camera = next
      return
    }
    if !spotlightActive, neighborhood == nil, inlineWidgetCard == nil, highlightedWidgetCardID == nil,
       navigationTiles.covers(next, viewport: canvasSize), selection.isEmpty, selectedRegions.isEmpty,
       sketches.isEmpty, reviewByTarget.isEmpty, boardReview == nil, foldedThreads.isEmpty,
       focusedScope == nil, editingRegion == nil, boardRevealOrder.isEmpty, !sketchBarOpen,
       !presentationMode.wrappedValue, !camera.overview || camera.readingPlace == nil {
      gestureCamera.presentBoard(next, from: camera, viewport: canvasSize)
      return
    }
    gestureCamera.usingBoardTiles = false
    let ratio = next.zoom / camera.zoom
    let x = next.x - camera.x * ratio, y = next.y - camera.y * ratio
    let overscan = CanvasHydration.gestureMargin
    // Rebase long gestures before the inverse viewport moves outside the
    // pre-drawn area. Both projections agree at the rebase point.
    let projected = CGRect(x: -x / ratio, y: -y / ratio, width: canvasSize.width / ratio, height: canvasSize.height / ratio)
    if !CGRect(origin: .zero, size: canvasSize).insetBy(dx: -overscan, dy: -verticalOverscan).contains(projected)
      || ratio < 0.72 || ratio > 1.45
      || (camera.zoom >= 0.68 && next.zoom < 0.68) || (camera.zoom <= 0.42 && next.zoom > 0.42) {
      camera = next
    }
    gestureCamera.target = next
  }

  private func clearFlightPresentation() {
    pendingGlideTarget = nil
    flightCoverage = nil
    detailFlightCoverage = []
    flightNeedsOverview = false
    gestureCamera.target = nil
    gestureCamera.frozenReaders = nil
  }

  func interruptCameraGlide(save: Bool = true) {
    guard cameraGlide.isRunning, let pose = cameraGlide.cancel() else { return }
    camera.x = pose.x
    camera.y = pose.y
    camera.zoom = pose.zoom
    clearFlightPresentation()
    if save { saveCamera(camera) }
  }

  func cameraPose(_ value: MapCamera) -> CameraPose {
    CameraPose(x: value.x, y: value.y, zoom: value.zoom)
  }

  func glideCamera(to target: MapCamera, persistTarget: Bool = true, duration: TimeInterval? = nil,
                           locate arrival: String? = nil, pullBack: Bool = false) {
    clearHover()
    interruptCameraGlide(save: false)
    hydrationIdle.cancel()
    gestureCamera.needsSave = false
    gestureCamera.frozenReaders = nil
    paintSave.cancel()
    settleGestureCamera()
    guard canvasSize.width > 0, canvasSize.height > 0 else { camera = target; return }
    var flight = CameraFlight(from: cameraPose(camera), to: cameraPose(target), viewport: canvasSize)
    let isFar = arrival != nil && flight.distance > 1.4
    let nearest = min(flight.from.zoom, flight.to.zoom)
    if pullBack {
      let factor = max(0.56, 0.88 - 0.13 * min(2.4, flight.distance))
      flight.apex = max(0.28, nearest * factor)
    } else if isFar {
      flight.apex = min(nearest, max(0.38, nearest * 0.62))
    }
    let time = arrival == nil ? duration : isFar ? max(0.52, flight.duration) : 0.32
    pendingGlideTarget = target
    if !reduceMotion {
      // A single zoom detent is already covered by the regular viewport overscan.
      // Longer glides prepare the world beyond that margin just once.
      let ratio = flight.to.zoom / flight.from.zoom
      if duration != 0.18 || !(0.79...1.26).contains(ratio) {
        flightCoverage = flight.coverage
        detailFlightCoverage = [flight.from.worldRect(in: canvasSize), flight.to.worldRect(in: canvasSize)]
      }
      flightNeedsOverview = min(flight.from.zoom, flight.to.zoom, flight.apex ?? 2) < 0.68
      gestureCamera.frozenReaders = readers(visible(CGRect(origin: .zero, size: canvasSize)))
    }
    var pulsed = false
    cameraGlide.glide(flight, in: coordinates.surface, duration: time, reduceMotion: reduceMotion,
      step: { pose, progress in
        var next = camera
        next.x = pose.x
        next.y = pose.y
        next.zoom = pose.zoom
        if target.zoom < 0.45, pose.zoom < 0.45 { inlineWidgetCard = nil }
        gestureCamera.target = next
        if let arrival, progress >= 0.82, !pulsed {
          pulsed = true
          pulseArrival(arrival)
        }
      }, finish: {
        camera = target
        clearFlightPresentation()
        if persistTarget { persist() }
      })
  }

  func framedCamera(_ bounds: CGRect, inset: Double, maxZoom: Double, overview: Bool = false,
                    bottomClearance: Double = 0) -> MapCamera? {
    let height = canvasSize.height - bottomClearance
    guard !bounds.isNull, bounds.width > 0, bounds.height > 0, canvasSize.width > 2 * inset,
      height > 2 * inset else { return nil }
    var next = camera
    next.overview = overview
    next.zoom = min(maxZoom, (canvasSize.width - 2 * inset) / bounds.width, (height - 2 * inset) / bounds.height)
    next.overviewFloor = next.zoom < MapCamera.minimumZoom ? next.zoom : nil
    next.x = canvasSize.width / 2 - bounds.midX * next.zoom
    next.y = height / 2 - bounds.midY * next.zoom
    return next
  }

  private func locateCamera(_ world: CGRect, id: String, fixedSize: CGSize? = nil) {
    let current = gestureCamera.target ?? camera
    var next = current
    next.overview = false
    next.zoom = max(0.75, current.zoom)
    let w = fixedSize?.width ?? world.width * next.zoom
    let h = fixedSize?.height ?? min(240, world.height * next.zoom)
    let x = max(20, (canvasSize.width - w) / 2)
    let y = max(20, min(canvasSize.height - h - 20, canvasSize.height * 0.44 - h / 2))
    next.x = x - world.minX * next.zoom
    next.y = y - world.minY * next.zoom
    glideCamera(to: next, locate: id)
  }

  func twoShot(from source: MapEntry, to target: CGRect, composer: Bool = false) {
    let parent = CGRect(origin: CGPoint(x: source.x, y: source.y), size: size(source))
    let bounds = parent.union(target)
    guard var next = framedCamera(bounds, inset: 36, maxZoom: min(1.04, max(camera.zoom, 0.85))) else { return }
    let childWidth = composer ? CameraPose.composerWidth(in: canvasSize) : target.width * next.zoom
    let availableX = max(36, canvasSize.width - childWidth - 36)
    let idealX = canvasSize.width / 3 - parent.midX * next.zoom
    next.x = min(availableX - target.minX * next.zoom, max(36 - parent.minX * next.zoom, idealX))
    glideCamera(to: next, duration: 0.34)
  }

  func pulseArrival(_ id: String) {
    arrivalTask?.cancel()
    arrivalPulseID = id
    arrivalTask = Task { @MainActor in
      // The 420 ms echo then finishes within the 900 ms pulse window.
      try? await Task.sleep(for: .milliseconds(reduceMotion ? 900 : 480))
      guard !Task.isCancelled else { return }
      if arrivalPulseID == id { arrivalPulseID = nil }
    }
  }

  func saveCamera(_ pose: MapCamera) {
    guard s.canvasViews.contains(where: { $0.id == store.canvasID }) || s.canvasViews.isEmpty else { return }
    guard !presentationMode.wrappedValue, boardTour == nil else { return }
    s.perform { try store.saveViewState(pose, key: "map.camera") }
  }

  func persist() {
    guard !cameraGlide.isRunning else { return }
    guard !presentationMode.wrappedValue else { return }
    let lastSwitch = backStack.lastIndex {
      if case .board = $0 { return true }
      return false
    }
    let localStart = lastSwitch.map { $0 + 1 } ?? 0
    saveCamera(backStack[localStart...].first?.camera ?? gestureCamera.target ?? camera)
  }

  func queueSave() {
    paintSave.schedule(after: .milliseconds(180)) {
      guard !cameraGlide.isRunning else { return }
      saveCamera(gestureCamera.target ?? camera)
    }
  }

  // MARK: - Overview and minimap

  func adjustZoom(_ factor: Double, available: CGSize) {
    var next = pendingGlideTarget ?? gestureCamera.target ?? camera
    next.scale(factor, at: CGPoint(x: available.width / 2, y: available.height / 2))
    glideCamera(to: next, persistTarget: !lecturing, duration: 0.18)
  }

  /// Principle 6: returns radians pointing from viewport center to the atlas content centroid
  /// when the user has panned completely away from all visible entries and regions.
  private func offscreenContentAngle(in available: CGSize) -> Double? {
    guard available.width > 40, available.height > 40 else { return nil }
    let viewport = CGRect(origin: .zero, size: available)
    let world = worldViewport(viewport, extraHeight: answerGrowth)
    if visibility.firstEntrance(in: world, matching: { frame($0).intersects(viewport) }) != nil {
      return nil
    }
    let nearby = camera.zoom < MapCamera.minimumZoom ? regions : visibility.regionCandidates(in: world)
    if nearby.contains(where: { !regionTree.hides($0) && regionFrame($0).intersects(viewport) }) { return nil }

    let bounds = visibility.worldBounds
    guard !bounds.isNull else { return nil }
    let dx = camera.x + bounds.midX * camera.zoom - available.width / 2
    let dy = camera.y + bounds.midY * camera.zoom - available.height / 2
    guard hypot(dx, dy) > 20 else { return nil }
    return atan2(dy, dx)
  }

  private func showLocalContext(_ entry: MapEntry) {
    var next = camera
    if !next.overview {
      next.readingPlace = .init(x: camera.x, y: camera.y, zoom: camera.zoom, viewport: canvasSize,
        selection: selection, regions: selectedRegions, focus: focusedReader)
    }
    next.overview = true
    var family = connectedEntrances[entry.id] ?? []
    let parents = Set((map?.edges ?? []).filter { $0.history && $0.to == entry.target }.map(\.from))
    for edge in map?.edges ?? [] where edge.history && parents.contains(edge.from) {
      if let sibling = edge.resolvedEntrances(defaults: endpoint).to { family.append(sibling) }
    }
    let subject = CGRect(origin: CGPoint(x: entry.x, y: entry.y), size: DistantCanvas.cardSize)
    let bounds = family.filter { regionTree.collapsedOwner(of: $0.regionID) == nil }.reduce(subject) {
      $0.union(CGRect(origin: CGPoint(x: $1.x, y: $1.y), size: DistantCanvas.cardSize))
    }
    let fitted = min((canvasSize.width - 80) / bounds.width, (canvasSize.height - 100) / bounds.height)
    next.zoom = min(0.9, max(0.55, fitted))
    let center = fitted < 0.55 ? subject : bounds
    next.x = canvasSize.width / 2 - center.midX * next.zoom
    next.y = canvasSize.height / 2 - center.midY * next.zoom
    glideCamera(to: next, persistTarget: true)
  }

  func toggleOverview() {
    let current = pendingGlideTarget ?? camera
    if current.overview && (current.readingPlace != nil || current.zoom <= 0.42) {
      var next = current
      if let place = current.readingPlace {
        next.x = place.x; next.y = place.y; next.zoom = place.zoom
        let visibleIDs = Set(entries.filter { regionTree.collapsedOwner(of: $0.regionID) == nil }.map(\.id))
        selection = place.selection.filter { visibleIDs.contains($0) }
        selectedRegions = place.regions.filter { regionTree.regions[$0].map { !regionTree.hides($0) } ?? false }
        focusedReader = place.focus.flatMap { visibleIDs.contains($0) ? $0 : nil }
      } else {
        next.overviewFloor = nil
        next.scale(0.82 / next.zoom, at: CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
      }
      next.overview = false
      glideCamera(to: next, duration: 0.42)
    } else {
      fit(canvasSize, overview: true)
    }
  }

  func fit(_ available: CGSize, overview: Bool = false) {
    let rects = entries.filter {
      showsEntrance($0.id) && regionTree.collapsedOwner(of: $0.regionID) == nil
        && (focusedScope?.contains($0.id) ?? true)
    }.map(reserved) + (focusedScope == nil ? regions.filter { !regionTree.hides($0) }.map(\.frame) : [])
    let world = rects.reduce(CGRect.null) { $0.union($1) }
    // The view may invoke this before its first live geometry pass.
    guard available.width > 0, available.height > 0,
      var next = framedCamera(world, inset: 40, maxZoom: overview ? 0.42 : 1.25, overview: overview) else { return }
    if overview {
      next.readingPlace = camera.readingPlace ?? .init(x: camera.x, y: camera.y, zoom: camera.zoom, viewport: canvasSize,
        selection: selection, regions: selectedRegions, focus: focusedReader)
    }
    glideCamera(to: next, duration: 0.42)
  }

  private func focusOverviewEntry(_ entry: MapEntry) {
    rememberLocation()
    revealAncestors(of: entry.regionID)
    focusEntry(entry)
  }

  /// Keep native controls at their original z positions. Most boards have one
  /// uninterrupted run of paper, but a lane or widget can lie between runs.
  private struct OverviewRun: Identifiable {
    let native: Bool
    var entries: [MapEntry]
    var id: String { entries[0].id }
  }

  func overviewCards(_ candidates: [MapEntry], frames: [String: CGRect], spotlight: Set<String>?) -> some View {
    let selected = Set(selection)
    // A long flight can span much more than the overscanned surface. Retain
    // independent views there, and during the staggered reveal animation.
    let batch = candidates.count >= 64 && flightCoverage == nil && boardRevealOrder.isEmpty
    var runs = [OverviewRun]()
    for entry in candidates where entry.id != inlineWidgetCard?.id {
      let native = !batch || (entry.board != nil && entry.regionID.map(laneRegions.contains) == true)
        || entry.id == highlightedWidgetCardID || presentedWidget(for: entry) != nil
      if runs.last?.native != native { runs.append(OverviewRun(native: native, entries: [])) }
      runs[runs.count - 1].entries.append(entry)
    }
    return ForEach(runs) { run in
      if run.native || run.entries.count < 8 {
        overviewButtons(run.entries, frames: frames, spotlight: spotlight)
      } else {
        DenseOverview(cards: run.entries.compactMap { entry in
          guard let rect = frames[entry.id] else { return nil }
          let level = BoardPaperLevel(meta: entry.board, hasChildren: boardParents.contains(entry.id))
          let paper = BoardNodePaper(level: level, mineral: mineral(for: entry.regionID),
            selected: selected.contains(entry.id), scale: camera.zoom)
          let name = title(entry)
          return .init(entry: entry, rect: rect, paper: paper, title: overviewTitle(entry, fallback: name),
            label: AtlasL10n.Canvas.locateCard(name), spotlight: spotlight?.contains(entry.id),
            threadOpacity: threadOpacity(entry.id))
        }, zoom: camera.zoom, focus: focusOverviewEntry, hover: trackHover)
      }
    }
  }

  private func overviewButtons(_ candidates: [MapEntry], frames: [String: CGRect], spotlight: Set<String>?) -> some View {
    ForEach(candidates) { entry in
      let rect = frames[entry.id] ?? overviewRect(entry)
      let width = rect.width, height = rect.height
      Button {
        focusOverviewEntry(entry)
      } label: {
        if entry.regionID.map(laneRegions.contains) == true, let meta = entry.board, let card = boardCards[entry.target] {
          let paper = CanvasFootprint.reserved(entry)
          boardFace(entry, meta: meta, content: card, interactive: false)
            .frame(width: paper.width, height: paper.height)
            .scaleEffect(camera.zoom, anchor: .topLeading)
            .frame(width: width, height: height, alignment: .topLeading)
            .allowsHitTesting(false)
        } else {
          let style = mineral(for: entry.regionID)
          let level = BoardPaperLevel(meta: entry.board, hasChildren: boardParents.contains(entry.id))
          BoardNodePaper(level: level, mineral: style, selected: selection.contains(entry.id), scale: camera.zoom)
            .shadow(color: AtlasPalette.shadowInk.opacity(0.12), radius: 2 * camera.zoom, y: camera.zoom)
            .overlay(alignment: .leading) {
              if width > 38 && height > 10 {
                Text(overviewTitle(entry))
                  .font(AtlasTypeface.reading.font(max(6, (level == .root ? 20 : 17) * camera.zoom))
                    .weight(level == .leaf ? .medium : .bold))
                  .lineLimit(1).foregroundStyle(level.titleInk(for: style))
                  .padding(.horizontal, max(5, (level == .root || level == .branch ? 14 : 12) * camera.zoom))
              }
            }
            .frame(width: width, height: height)
        }
      }
      .buttonStyle(.plain)
      .onHover { trackHover(entry.id, inside: $0) }
      .accessibilityLabel(AtlasL10n.Canvas.locateCard(title(entry)))
      .boardSpotlight(spotlight?.contains(entry.id))
      .opacity(boardRevealOrder[entry.id] != nil ? 0 : spotlight == nil ? threadOpacity(entry.id) : 1)
      .overlay { if highlightedWidgetCardID == entry.id { PluginWidgetFocusHalo() } }
      .overlay(alignment: .bottomTrailing) {
        if width >= 46, height >= 26, let card = presentedWidget(for: entry) {
          let label = card.plugin.widget?.inline?.actionLabel ?? AtlasL10n.Plugins.widgetPlay
          Button { focusAndOpenWidget(card) } label: {
            Image(systemName: "play.fill").font(.system(size: 10, weight: .semibold))
              .frame(width: 22, height: 20)
          }
          .buttonStyle(AtlasChipButtonStyle(emphasized: true))
          .accessibilityLabel(label).help(label)
        }
      }
      .position(x: rect.minX + width / 2, y: rect.minY + height / 2)
    }
  }

  private func overviewTitle(_ entry: MapEntry, fallback: String? = nil) -> String {
    if entry.board?.presentation == .stickyNote, entry.board?.sourceKey == nil,
      let text = boardCards[entry.target]?.body.split(whereSeparator: \.isNewline).first {
      return String(text)
    }
    return fallback ?? title(entry)
  }

  private func navigationEntry(in available: CGSize) -> MapEntry? {
    if let entry = chosen.first ?? entries.first(where: { $0.id == focusedReader }) { return entry }
    let viewport = CGRect(origin: .zero, size: available)
    guard camera.distant else { return visible(viewport).first }
    let padded = viewport.insetBy(dx: -50, dy: -50)
    return visibility.firstEntrance(in: worldViewport(padded)) { frame($0).intersects(padded) }
  }

  func navigationControls(_ available: CGSize) -> some View {
    let zoomLabel = camera.zoom < 0.01 ? "<1%" : String(Int(camera.zoom * 100)) + "%"
    return HStack(spacing: 4) {
      Button { adjustZoom(0.8, available: available) } label: { Image(systemName: "minus") }
        .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Canvas.缩小)
      if let angle = offscreenContentAngle(in: available) {
        Button { fit(available) } label: {
          Image(systemName: "arrow.right").rotationEffect(.radians(angle))
            .font(.system(size: 11, weight: .semibold))
        }.buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Canvas.回到图谱)
      }
      Menu {
        Button(focusedThread == nil ? AtlasL10n.Canvas.全图 : AtlasL10n.Canvas.定位脉络) { fit(available, overview: focusedThread == nil) }.keyboardShortcut("0")
        Button(camera.overview ? AtlasL10n.Canvas.返回阅读视图 : AtlasL10n.Canvas.概览视图) {
          changePresentation(hiding: { _ in !camera.overview }, apply: toggleOverview)
        }
        Button(AtlasL10n.Canvas.放大) { adjustZoom(1.25, available: available) }.keyboardShortcut("+")
        Button(AtlasL10n.Canvas.缩小) { adjustZoom(0.8, available: available) }.keyboardShortcut("-")
        Button("100%") { adjustZoom(1 / camera.zoom, available: available) }
        if let entry = navigationEntry(in: available) {
          Divider()
          Button(AtlasL10n.Canvas.阅读所选内容) { changePresentation(hiding: { $0 != entry.id }) { positionAtEntrance(entry) } }
          Button(AtlasL10n.Canvas.局部脉络) { changePresentation(hiding: { _ in true }) { showLocalContext(entry) } }
        }
      } label: {
        AtlasMenuPillLabel(title: zoomLabel, compact: true)
      }
      .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
      .accessibilityLabel(AtlasL10n.Canvas.缩放与视图(zoomLabel)).accessibilityIdentifier("canvas.zoom")
      Button { adjustZoom(1.25, available: available) } label: { Image(systemName: "plus") }
        .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Canvas.放大)
      if !entries.isEmpty || !regions.isEmpty {
        Divider().frame(height: 15)
        Button(action: s.toggleBoardMinimap) {
          Image(systemName: "map").frame(width: 15)
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: s.boardMinimapVisible, horizontalPadding: 6))
        .help("\(AtlasL10n.BoardMinimap.toggle(isVisible: s.boardMinimapVisible)) (⇧⌘M)")
        .accessibilityLabel(AtlasL10n.BoardMinimap.toggle(isVisible: s.boardMinimapVisible))
      }
      if s.classroomControlsVisible && !lecturing {
        Divider().frame(height: 15)
        Button(action: toggleFramePreview) { Image(systemName: "rectangle.dashed") }
          .buttonStyle(AtlasChipButtonStyle(emphasized: framePreview != nil))
          .help(AtlasL10n.Lecture.preview).accessibilityLabel(AtlasL10n.Lecture.preview)
      }
    }.fixedSize().atlasFloatingBar()
  }

  private func panFromMiniMap(to point: CGPoint, glide: Bool) {
    let zoom = (gestureCamera.target ?? camera).zoom
    guard let origin = BoardMinimapProjection.cameraOrigin(centering: point, viewportSize: canvasSize, zoom: zoom) else { return }
    var next = gestureCamera.target ?? camera
    next.x = origin.x
    next.y = origin.y
    if glide {
      glideCamera(to: next, duration: 0.24)
    } else {
      interruptCameraGlide(save: false)
      noteCanvasMotion()
      presentGestureCamera(next)
    }
  }

  func miniMapView(_ available: CGSize) -> some View {
    let selected = Set(selection)
    let movingObjects = drag != .zero || regionDrag != .zero
    func worldOrigin(_ screen: CGRect) -> CGPoint {
      CGPoint(x: (screen.minX - camera.x) / camera.zoom, y: (screen.minY - camera.y) / camera.zoom)
    }
    let cards: [BoardMinimapView.Card] = entries.map { entry in
      let origin = movingObjects ? worldOrigin(frame(entry)) : CGPoint(x: entry.x, y: entry.y)
      return .init(frame: CGRect(origin: origin, size: size(entry)), selected: selected.contains(entry.id), status: entry.primaryStatusTag)
    }
    let areas: [BoardMinimapView.Region] = regions.map { region in
      var worldFrame = region.frame
      if let resizeRegion, resizeRegion.id == region.id {
        worldFrame = resizeRegion.frame
      } else if movingObjects {
        worldFrame.origin = worldOrigin(regionFrame(region))
      }
      return .init(frame: worldFrame, color: mineral(for: region.id))
    }
    return BoardMinimapView(cards: cards, regions: areas, camera: camera, flight: gestureCamera,
      viewportSize: available, navigate: panFromMiniMap)
  }

  // MARK: - Navigation history

  struct CanvasLocation {
    let camera: MapCamera
    let selection: [String]
    let regions: Set<String>
    let focus: String?
    var unfolded: Set<String> = []
    var located: String?
    var run: String?
    var thread: String?
    var label: String?
    var folded: Set<String>?
    var preFocus: MapCamera?
  }

  enum BackStep {
    case location(CanvasLocation)
    case board(canvasID: String, origin: CanvasLocation)
    case source(MapCamera), search(MapCamera), relation(MapCamera), organization(MapCamera)

    var camera: MapCamera {
      switch self {
      case .location(let place), .board(_, let place): place.camera
      case .source(let camera), .search(let camera), .relation(let camera), .organization(let camera): camera
      }
    }

    var label: String? {
      switch self {
      case .location(let place), .board(_, let place): place.label
      default: nil
      }
    }

    // The source, search, relation and organization overlays belong to their original view.
    var acrossBoards: Self {
      switch self {
      case .location, .board: self
      default: .location(.init(camera: camera, selection: [], regions: [], focus: nil))
      }
    }
  }

  var hasReturn: Bool { !backStack.isEmpty }

  @discardableResult func goBack() -> Bool {
    guard let step = backStack.last else { return false }
    switch step {
    case .location(let place): backStack.removeLast(); returnFromLocation(place)
    case .board(let id, let place):
      if presentationMode.wrappedValue { togglePresentation() }
      s.perform { try s.switchCanvas(id, jump: .atlasHistory(Array(backStack.dropLast()), returning: place)) }
    case .source: returnFromSource()
    case .search: returnFromSearch()
    case .relation: returnToRelation()
    case .organization: returnFromOrganization()
    }
    return true
  }

  func rememberLocation() {
    backStack.append(.location(captureLocation()))
  }

  private func captureLocation(label: String? = nil) -> CanvasLocation {
    settleGestureCamera()
    return .init(camera: pendingGlideTarget ?? camera, selection: selection,
      regions: selectedRegions, focus: focusedReader, unfolded: directoryUnfolded,
      located: locatedEntryID, run: taskRunID, thread: focusedThread, label: label,
      folded: label == nil ? nil : foldedThreads, preFocus: preFocusCamera)
  }

  private func returnFromLocation(_ back: CanvasLocation) {
    directoryUnfolded = back.unfolded
    if let folded = back.folded { foldedThreads = folded }
    update()
    setThreadFocus(back.thread, moveCamera: false)
    if back.label != nil { preFocusCamera = back.preFocus }
    let ids = Set(entries.map(\.id))
    locatedEntryID = back.located.flatMap { ids.contains($0) ? $0 : nil }
    taskRunID = locatedEntryID == nil ? nil : back.run
    selectedRegions = back.regions.intersection(regions.map(\.id))
    selection = back.selection.filter(ids.contains)
    focusedReader = back.focus.flatMap { ids.contains($0) ? $0 : nil }
    glideCamera(to: back.camera, persistTarget: true)
    if back.label != nil { focusLayout() }
  }

  func jumpToAtlasTarget(_ target: BoardAtlasJumpTarget, returnLabel: String) {
    if case .board(let id) = target {
      if presentationMode.wrappedValue { togglePresentation() }
      let origin = captureLocation(label: returnLabel)
      let history = backStack.map(\.acrossBoards) + [.board(canvasID: store.canvasID, origin: origin)]
      s.perform { try s.switchCanvas(id, jump: .atlasHistory(history, returning: nil)) }
      return
    }
    let arrival: String
    let stop: BoardTourStop.TargetKind
    switch target {
    case .region(let id):
      guard regionTree.regions[id] != nil else { return }
      arrival = id
      stop = .region(key: id)
    case .card(let id):
      guard entries.contains(where: { $0.id == id }) else { return }
      arrival = id
      stop = .card(id: id)
    case .board: return
    }
    backStack.append(.location(captureLocation(label: returnLabel)))
    closeSpotlight()
    if case .region = target, threadRegions?.contains(arrival) == false { setThreadFocus(nil, moveCamera: false) }
    if case .card = target, focusedScope?.contains(arrival) == false { setThreadFocus(nil, moveCamera: false) }
    revealTourTarget(stop)
    locatedEntryID = nil
    taskRunID = nil
    focusedReader = nil
    if case .region = target {
      selectedRegions = [arrival]
      selection = []
    } else {
      selectedRegions = []
      selection = [arrival]
    }
    let inset = min(56, canvasSize.width / 6, canvasSize.height / 6)
    if let bounds = tourBounds(for: stop), let camera = framedCamera(bounds, inset: inset, maxZoom: 1.5) {
      glideCamera(to: camera, locate: arrival)
    }
    focusLayout()
  }

  func focusEntry(_ entrance: MapEntry, runID: String? = nil) {
    revealThreadEntrance(entrance.id)
    locatedEntryID = entrance.id
    taskRunID = runID
    positionAtEntrance(entrance)
  }

  func positionAtEntrance(_ entrance: MapEntry) {
    revealThreadEntrance(entrance.id)
    selectedRegions.removeAll()
    selection = [entrance.id]
    focusedReader = entrance.id
    locateCamera(reserved(entrance), id: entrance.id)
  }

  func locateRequestedRun() {
    guard let id = requestedRun.wrappedValue else { return }
    requestedRun.wrappedValue = nil
    guard let task = s.runs.first(where: { $0.id == id }) else {
      s.error = AtlasL10n.Canvas.这次生成已不在当前图谱中
      return
    }
    returnFromSearch()
    if sourceReturn != nil { returnFromSource() }
    let matches = entries.filter { $0.kind == "turn" && $0.target == task.turnID && (storedRun($0)?.id == id || ($0.id == locatedEntryID && taskRunID == id)) }
    let origin = chosen.first ?? entries.first { $0.id == focusedReader }
    let visible = matches.sorted { (regionTree.collapsedOwner(of: $0.regionID) == nil ? 0 : 1) < (regionTree.collapsedOwner(of: $1.regionID) == nil ? 0 : 1) }
    let entrance = visible.first { $0.id == origin?.id }
      ?? visible.first { $0.regionID == origin?.regionID }
      ?? visible.first
    guard let entrance else {
      openReader(.task(id))
      return
    }
    rememberLocation()
    if regionTree.collapsedOwner(of: entrance.regionID) != nil { revealAncestors(of: entrance.regionID) }
    focusEntry(entrance, runID: task.id)
  }

  struct RelationReturn {
    let origin: CanvasLocation
    let unfolded: Set<String>
    let source: CanvasRelationSource
  }

  func locateRelationEntrance() {
    guard let visit = relationVisit.wrappedValue else { return }
    relationVisit.wrappedValue = nil
    update()
    guard let entry = entries.first(where: { $0.id == visit.entrance }) else {
      s.error = AtlasL10n.Canvas.这张画布卡片已移除
      return
    }
    if relationReturn == nil {
      let origin = CanvasLocation(camera: camera, selection: selection, regions: selectedRegions, focus: focusedReader)
      relationReturn = RelationReturn(origin: origin, unfolded: directoryUnfolded, source: visit.source)
      backStack.append(.relation(origin.camera))
    }
    if regionTree.collapsedOwner(of: entry.regionID) != nil { revealAncestors(of: entry.regionID) }
    positionAtEntrance(entry)
  }

  private func returnToRelation() {
    guard let back = relationReturn else { return }
    directoryUnfolded = back.unfolded
    update()
    let ids = Set(entries.map(\.id))
    selection = back.origin.selection.filter(ids.contains)
    focusedReader = back.origin.focus.flatMap { ids.contains($0) ? $0 : nil }
    selectedRegions = back.origin.regions.intersection(regions.map(\.id))
    relationReturn = nil
    backStack.removeAll { if case .relation = $0 { return true }; return false }
    s.relationSource = back.source
    glideCamera(to: back.origin.camera, persistTarget: true)
  }

  // MARK: - Sources and search

  struct SourceReturn {
    let camera: MapCamera
    let entry: MapEntry
    let runID: String
    let selection: [String]
    let focus: String?
    let unfolded: Set<String>
  }

  struct VersionChoice: Identifiable {
    let id: String
    let versions: [AtlasPDF]
  }

  func changePDF(_ id: String, to file: AtlasPDF?) {
    s.perform {
      if let file { _ = try store.pdf(versionID: file.versionID) }
      pinnedPDFs[id] = file
      sourceHighlights[id] = nil
      mapPDFSelection[id] = nil
      try store.saveViewState(pinnedPDFs.mapValues(\.versionID), key: "map.pdf-versions")
      try store.saveViewState(sourceHighlights, key: "map.source-highlights")
    }
    versionChoice = nil
  }

  private func visitPage(_ file: AtlasPDF, index: Int, anchor: PDFAnchor?, region: CGRect?, from entry: MapEntry, run: AtlasRun) throws {
    rememberSourceOrigin(entry, run: run)
    let origin = try store.readViewState(String.self, key: "map.source."+run.turnID)
    let matches = entries.filter { $0.page?.version == file.versionID && $0.page?.index == index }
    let target: MapEntry
    if let existing = matches.first(where: { $0.id == origin }) ?? matches.min(by: { hypot($0.x-entry.x,$0.y-entry.y) < hypot($1.x-entry.x,$1.y-entry.y) }) {
      target = existing
      revealThreadEntrance(target.id)
      revealAncestors(of: target.regionID)
    } else {
      var paper = try store.canvasPage(file, index: index, at: CGPoint(x: entry.x, y: entry.y))
      let point = available(at: CGPoint(x: entry.x - reserved(paper).width - 52, y: entry.y), size: reserved(paper).size)
      paper.x = point.x; paper.y = point.y; target = paper; visitingPage = paper
    }
    pageFiles[file.versionID] = file
    sourceHighlights[target.id] = anchor; regionSelections[target.id] = region
    selection = [target.id]; focusedReader = target.id; locateCamera(reserved(target), id: target.id)
  }

  func returnFromSource() {
    guard let back = sourceReturn else { return }
    visitingPage = nil
    markdownVisit = nil
    inlineWholePDF = nil
    directoryUnfolded = back.unfolded
    update()
    revealThreadEntrance(back.entry.id)
    selection = back.selection.filter { id in entries.contains { $0.id == id } }
    focusedReader = entries.contains { $0.id == back.focus } ? back.focus : nil
    changedOrigin = CanvasReturnLocation.locate(back.entry, in: entries) == .unchanged ? nil : back
    clearSourceReturn()
    if let moved = entries.first(where: { $0.id == back.entry.id }), (moved.x != back.entry.x || moved.y != back.entry.y) {
      camera = back.camera
      revealWork(reserved(moved))
      pulseArrival(moved.id)
      persist()
    } else {
      glideCamera(to: back.camera, persistTarget: true)
      if let focus = focusedReader { pulseArrival(focus) }
    }
  }

  private func rememberSourceOrigin(_ entry: MapEntry, run: AtlasRun) {
    clearSourceReturn()
    backStack.append(.source(camera))
    changedOrigin = nil
    markdownVisit = nil
    inlineWholePDF = nil
    sourceReturn = SourceReturn(camera: camera, entry: entry, runID: run.id,
      selection: selection, focus: focusedReader, unfolded: directoryUnfolded)
  }

  private func clearSourceReturn() {
    sourceReturn = nil
    backStack.removeAll { if case .source = $0 { return true }; return false }
  }

  private func sourceNeedsFocus(_ target: MapEntry) -> Bool {
    let pane = sourcePageSize(in: canvasSize)
    let zoom = max(0.75, camera.zoom)
    return obstructed(target, size: CGSize(width: max(reserved(target).width, pane.width / zoom),
      height: max(reserved(target).height, pane.height / zoom)))
  }

  func revealOrigin(_ run: AtlasRun, from entry: MapEntry) {
    returnFromSearch()
    s.perform {
      if let excerpt = try store.parentExcerpt(of: run) {
        let parentID = s.runs.first { $0.id == excerpt.runID }?.turnID
        let parents = entries.filter { $0.target == parentID }
        answerOrigin = (parents.first { $0.regionID == entry.regionID } ?? parents.first)?.id
        if let answerOrigin, let parent = entries.first(where: { $0.id == answerOrigin }) {
          rememberLocation()
          revealThreadEntrance(answerOrigin)
          locateCamera(reserved(parent), id: parent.id)
        }
        answerPage = AnswerSourcePage(
          runID: excerpt.runID, body: excerpt.body, title: AtlasL10n.Canvas.历史回答, initial: excerpt.nativeRange,
          historical: true)
      } else if let anchor = run.anchor {
        if let page = anchor.segments.first?.pageIndex {
          try visitPage(store.pdf(versionID: anchor.versionID), index: page, anchor: anchor, region: nil, from: entry, run: run)
        }
      } else if let ref = run.sourceReferenceID {
        if let source = (map?.edges ?? []).first(where: { $0.history && $0.to == run.turnID })?
          .resolvedEntrances(defaults: endpoint).from {
          revealThreadEntrance(source.id)
        }
        if let target = try store.pdfPageSourceTarget(ref) {
          try visitPage(target.file, index: target.page, anchor: nil, region: store.canvasRegionRect(ref), from: entry, run: run)
          return
        }
        if let pdf = try store.wholePDFSourceInfo(ref) {
          let source = CanvasPDFSource.resolve(version: pdf.versionID, frozenQuote: run.sourceQuote, store: store, from: entry,
            entries: entries, regions: regions, visits: documentVisits, displayed: file)
          rememberSourceOrigin(entry, run: run)
          if let target = source.entrance, !sourceNeedsFocus(target) {
            revealAncestors(of: target.regionID)
            inlineWholePDF = source
            revealSourcePage(at: target)
            rememberDocumentVisit(target.id)
          } else {
            if let target = source.entrance { locateCamera(reserved(target), id: target.id) }
            openReader(.pdf(source), returningToSource: true)
          }
          return
        }
        guard let source = try CanvasMarkdownSource.resolve(reference: ref, quote: run.sourceQuote ?? "",
          store: store, from: entry, entries: entries, regions: regions, visits: documentVisits) else {
          s.openReference(ref)
          return
        }
        rememberSourceOrigin(entry, run: run)
        if let target = source.entrance, !sourceNeedsFocus(target) {
          revealAncestors(of: target.regionID)
          markdownVisit = source
          revealSourcePage(at: target)
          rememberDocumentVisit(target.id)
        } else {
          if let target = source.entrance { locateCamera(reserved(target), id: target.id) }
          openReader(.markdown(source), returningToSource: true)
        }
      }
    }
  }

  var inlineMarkdown: CanvasMarkdownSource? { searchVisit == nil ? markdownVisit : searchVisit?.markdown }

  func markdownSourceView(_ source: CanvasMarkdownSource, returnLabel: String = AtlasL10n.Canvas.返回提问处, close: (() -> Void)? = nil) -> some View {
    CanvasMarkdownSourceView(source: source, store: store, collecting: collecting,
      draftSelection: draftMarkdownSource?.version == source.version.id ? draftMarkdownSource?.selection : nil,
      ask: question == nil || collecting ? { parts in
        let isQuickReader: Bool
        if case .markdown(let current) = quickReader { isQuickReader = current.id == source.id }
        else { isQuickReader = false }
        guard inlineMarkdown?.id == source.id || isQuickReader else { return }
        let previous = question?.id
        let adding = collecting
        compose(from: source.entrance, markdown: (source.version.id, parts))
        if adding ? !collecting : question?.id != previous {
          // The explicit follow-up owns the camera after the temporary source sheet closes.
          if isQuickReader && readerReturnsToSource && !adding { clearSourceReturn() }
          close?()
        }
      } : nil, returnLabel: returnLabel, close: close)
  }

  enum SearchAction {
    case read(AtlasSearchSource)
    case ask(String)
  }

  struct SearchVisit {
    let camera: MapCamera
    let unfolded: Set<String>
    let selection: [String]
    var pdf: CanvasPDFSource?
    var markdown: CanvasMarkdownSource?
  }

  func finishSearch() {
    refreshRecall()
    let action = searchAction
    searchAction = nil
    switch action {
    case .ask(let reference):
      returnFromSearch()
      collectingFor = nil
      compose(reference: reference)
    case .read(let source):
      returnFromSearch()
      guard source.pdfAnchor != nil || source.markdownSelection != nil else {
        let run = source.runID.flatMap { id in s.runs.first { $0.id == id } }
        if let entry = entries.first(where: { $0.target == (run?.turnID ?? source.hit.objectID) }) {
          rememberLocation()
          revealAncestors(of: entry.regionID)
          focusEntry(entry, runID: run?.id)
        }
        s.revealSearch(source)
        return
      }
      let origin = chosen.first ?? entries.first { $0.id == focusedReader }
      var visit = SearchVisit(camera: camera, unfolded: directoryUnfolded, selection: selection)
      if let anchor = source.pdfAnchor {
        let pdf = CanvasPDFSource.resolve(anchor: anchor, store: store, from: origin,
          entries: entries, regions: regions, visits: documentVisits, displayed: file)
        guard let target = pdf.entrance else { openReader(.pdf(pdf)); return }
        visit.pdf = pdf
        openSearchVisit(visit, at: target)
      } else {
        s.perform {
          guard let page = try CanvasMarkdownSource.resolve(search: source, store: store, from: origin,
            entries: entries, regions: regions, visits: documentVisits) else { s.revealSearch(source); return }
          guard let target = page.entrance else { openReader(.markdown(page)); return }
          visit.markdown = page
          openSearchVisit(visit, at: target)
        }
      }
    case nil: break
    }
  }

  private func openSearchVisit(_ visit: SearchVisit, at target: MapEntry) {
    searchVisit = visit
    backStack.append(.search(visit.camera))
    if regionTree.collapsedOwner(of: target.regionID) != nil { revealAncestors(of: target.regionID) }
    rememberDocumentVisit(target.id)
    revealSourcePage(at: target)
  }

  private func revealSourcePage(at entry: MapEntry) {
    revealThreadEntrance(entry.id)
    locateCamera(reserved(entry), id: entry.id, fixedSize: sourcePageSize(in: canvasSize))
  }

  func rememberDocumentVisit(_ id: String) {
    let available = Set(entries.map(\.id))
    documentVisits = [id] + documentVisits.filter { $0 != id && available.contains($0) }
    s.perform { try store.saveViewState(documentVisits, key: "map.document-visits") }
  }

  func returnFromSearch() {
    guard let visit = searchVisit else { return }
    if directoryUnfolded != visit.unfolded {
      directoryUnfolded = visit.unfolded
      update()
    }
    selection = visit.selection.filter { id in entries.contains { $0.id == id } }
    searchVisit = nil
    backStack.removeAll { if case .search = $0 { return true }; return false }
    glideCamera(to: visit.camera, persistTarget: true)
  }

  // MARK: - Canvas destinations

  func directoryRows(writingItems: [WritingItem]) -> [CanvasDirectory.Row] {
    let runs = Dictionary(s.runs.map { ($0.turnID, $0) }, uniquingKeysWith: { first, _ in first })
    let documents = Dictionary(uniqueKeysWithValues: s.docs.map { ($0.id, $0) })
    let written = Dictionary(uniqueKeysWithValues: writingItems.map { ($0.id, $0) })
    func regionName(_ region: CanvasRegion) -> String { region.title }
    let paths = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, regionTree.path(to: $0.id, naming: regionName)) })
    func parentPath(_ id: String?) -> String { id.flatMap { paths[$0] } ?? AtlasL10n.Groups.未分组 }
    var rows = regions.map { region in
      CanvasDirectory.Row(id: .region(region.id), title: regionName(region),
        detail: region.collapsed ? AtlasL10n.Canvas.已折叠 : AtlasL10n.Groups.分组, path: region.parentID.flatMap { paths[$0] } ?? AtlasL10n.Groups.topLevel, icon: "map")
    }
    for entry in entries {
      let title: String, kind: String, icon: String
      if let turn = runs[entry.target] { (title, kind, icon) = (turn.question, AtlasL10n.Canvas.问答, "bubble.left") }
      else if let page = entry.page {
        title = documents[entry.target]?.title ?? "PDF"
        let version = pageFiles[page.version].map { AtlasL10n.Canvas.版本(String($0.ordinal)) } ?? AtlasL10n.Canvas.版本无法打开
        kind = "PDF · " + page.caption + " · " + version
        icon = "doc.richtext"
      } else if let pdf = pinnedPDFs[entry.id] ?? documents[entry.target] {
        (title, kind, icon) = (pdf.title, AtlasL10n.Canvas.PDF(String(pdf.ordinal)), "doc.richtext")
      } else if let item = written[entry.target] {
        let identity = writingLabels[entry.id].map { " · " + $0.label } ?? ""
        (title, kind, icon) = (item.displayTitle, item.kind.label + identity, "pencil")
      } else if let page = webPages[entry.target] { (title, kind, icon) = (page.title, AtlasL10n.Canvas.网页, "globe") }
      else if let node = projections[entry.target] { (title, kind, icon) = (node.title, AtlasL10n.Canvas.聊天, "bubble.left") }
      else { (title, kind, icon) = (AtlasL10n.Canvas.材料, AtlasL10n.Canvas.卡片, "doc") }
      rows.append(.init(id: .entry(entry.id), title: title, detail: kind, path: parentPath(entry.regionID), icon: icon))
    }
    // Two copies can even share a title and region. Keep both independently addressable.
    let counts = Dictionary(grouping: rows, by: \.label).mapValues(\.count)
    var indices: [String: Int] = [:]
    let labeled: [CanvasDirectory.Row] = rows.map { row in
      guard counts[row.label, default: 0] > 1 else { return row }
      let index = indices[row.label, default: 0] + 1
      indices[row.label] = index
      return .init(id: row.id, title: row.title, detail: row.detail + AtlasL10n.Canvas.第处(String(index)),
        path: row.path, icon: row.icon)
    }
    return labeled
  }

  func arriveAtAssistantEdit() {
    guard let change = s.assistantArrival, change.canvas == store.canvasID else { return }
    s.assistantArrival = nil
    update()
    let edited = change.changed.compactMap { id in entries.first { $0.id == id } }
    if let entry = edited.first {
      revealAncestors(of: entry.regionID)
      revealThreadEntrance(entry.id)
      let area = edited.reduce(CGRect.null) { $0.union(reserved($1)) }
      if let source = entries.first(where: { $0.id == change.origin }) {
        twoShot(from: source, to: area)
      } else { locateCamera(area, id: entry.id) }
      selection = [entry.id]; selectedRegions = []; pulseArrival(entry.id)
    } else if let id = change.changed.first, let region = regionTree.regions[id] { focusRegion(region) }
    showUndoNotice(change.notice)
    focusLayout()
  }

  func consumeAssistantDestination() {
    guard let id = s.assistantDestination else { return }
    s.assistantDestination = nil
    if regionTree.regions[id] != nil { locateDirectoryDestination(.region(id)) }
    else { locateDirectoryDestination(.entry(id)) }
  }

  func consumeCanvasJump() {
    guard let jump = s.canvasJump, jump.id == store.canvasID else { return }
    s.canvasJump = nil
    DispatchQueue.main.async {
      switch jump.target {
      case .excerpt(let id, let source): openRecallPDF(id, source)
      case .neighborhood(let id): focusStudioCard(id); focusNeighborhood(id)
      case .analogy(let pair): sparkBridge(pair)
      case .entry(let id): locateDirectoryDestination(.entry(id))
      case .region(let id): locateDirectoryDestination(.region(id))
      case .board(let id): fitDesignBoard(id)
      case .mark(let mark): meetingReview = true; locateReviewMark(mark)
      case .widgetMark(let mark): locateWidgetReviewMark(mark)
      case .widget(let id, let mode): openRequestedWidget(id, mode: mode)
      case .atlasHistory(let history, let place):
        backStack = history
        if let place { returnFromLocation(place) }
        else { focusLayout() }
      }
    }
  }

  func locateDirectoryDestination(_ destination: CanvasDirectory.Destination) {
    returnFromSearch()
    if sourceReturn != nil { returnFromSource() }
    update()
    let parent: String?
    switch destination {
    case .entry(let id):
      guard let entry = entries.first(where: { $0.id == id }) else { s.error = AtlasL10n.Canvas.这张画布卡片已移除; return }
      parent = entry.regionID
    case .region(let id):
      guard let region = regionTree.regions[id] else { s.error = AtlasL10n.Groups.这个分组已移除; return }
      parent = region.parentID
    }
    rememberLocation()
    revealAncestors(of: parent)
    switch destination {
    case .entry(let id):
      if let entry = entries.first(where: { $0.id == id }) { focusEntry(entry) }
    case .region(let id):
      guard let region = regionTree.regions[id] else { return }
      focusRegion(region)
    }
  }

  func revealAncestors(of parent: String?) {
    // Reveal only the target's ancestors for this visit. No layout command or membership change.
    var next = parent, seen = Set<String>(), unfold = Set<String>()
    while let id = next, seen.insert(id).inserted, let region = regionTree.regions[id] {
      if region.collapsed || directoryUnfolded.contains(id) { unfold.insert(id) }
      next = region.parentID
    }
    directoryUnfolded = unfold
    update()
  }

  private func focusRegion(_ region: CanvasRegion) {
    if threadRegions?.contains(region.id) == false { setThreadFocus(nil) }
    locatedEntryID = nil
    taskRunID = nil
    focusedReader = nil
    selection = []
    selectedRegions = [region.id]
    var next = camera
    if region.collapsed && next.distant { next.zoom = 0.75 }
    if !region.collapsed {
      next.zoom = min(1.25, max(MapCamera.minimumZoom, min((canvasSize.width - 64) / max(1, region.frame.width),
        (canvasSize.height - 64) / max(1, region.frame.height))))
    }
    let size = CanvasRegionChrome.displaySize(region, zoom: next.zoom)
    next.x = (canvasSize.width - size.width) / 2 - region.frame.minX * next.zoom
    next.y = (canvasSize.height - size.height) / 2 - region.frame.minY * next.zoom
    glideCamera(to: next)
  }

  func openOnMap(_ target: String, preferred: String? = nil, center: Bool = false) {
    update()
    guard
      let e = entries.first(where: { $0.target == target && $0.id == preferred })
        ?? entries.first(where: { $0.target == target })
    else { return }
    revealThreadEntrance(e.id)
    update {
      var parent = e.regionID
      while let id = parent, let region = regions.first(where: { $0.id == id }) {
        if region.collapsed { try store.setRegionCollapsed(id, collapsed: false) }
        parent = region.parentID
      }
      if !e.expanded { try store.setCanvasReading(e, expanded: true, sizes: layoutSizes(), openingSize: reserved(e).size) }
      resumeReader(e)
      selection = [e.id]
    }
    guard let live = entries.first(where: { $0.id == e.id }) else { return }
    if center || camera.zoom < 0.68 || !frame(live).intersects(CGRect(origin: .zero, size: canvasSize)) {
      locateCamera(reserved(live), id: live.id)
    }
  }

  func revealModule(_ bounds: CGRect, pullBack: Bool = false) {
    if let target = framedCamera(bounds, inset: 68, maxZoom: min(1, max(0.82, camera.zoom))) {
      glideCamera(to: target, duration: 0.46, pullBack: pullBack)
    }
  }

  func revealWork(_ world: CGRect) {
    var next = camera
    next.overview = false
    next.zoom = max(0.85, next.zoom)
    let safe = CGRect(x: 20, y: 52, width: max(100,canvasSize.width-40), height: max(100,canvasSize.height-110))
    let box = CGRect(x: next.x + world.minX*next.zoom, y: next.y + world.minY*next.zoom,
      width: world.width*next.zoom, height: world.height*next.zoom)
    func correction(_ lo: CGFloat, _ hi: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
      if hi-lo > end-start || lo < start { return start-lo }
      return min(0, end-hi)
    }
    next.x += correction(box.minX,box.maxX,safe.minX,safe.maxX)
    next.y += correction(box.minY,box.maxY,safe.minY,safe.maxY)
    glideCamera(to: next)
  }

  func fitDesignBoard(_ id: String) {
    let members = entries.filter { $0.board?.boardID == id }
    let regionIDs = Set(members.compactMap(\.regionID))
    let bounds = regions.filter { regionIDs.contains($0.id) }.reduce(CGRect.null) { $0.union($1.frame) }
    guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return }
    if !reduceMotion {
      boardRevealGroups = regionIDs
      let byID = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })
      func depth(_ entry: MapEntry) -> Int {
        var parent = entry.board?.parent, seen: Set<String> = [entry.id]
        while let id = parent, seen.insert(id).inserted { parent = byID[id]?.board?.parent }
        return seen.count
      }
      let ordered = members.sorted { (depth($0), $0.y, $0.x, $0.id) < (depth($1), $1.y, $1.x, $1.id) }
      boardRevealOrder = Dictionary(uniqueKeysWithValues: ordered.prefix(12).enumerated().map { ($0.element.id, $0.offset) })
      DispatchQueue.main.async {
        withAnimation(.easeOut(duration: 0.24)) { boardRevealGroups.removeAll() }
        for (index, entry) in ordered.prefix(12).enumerated() {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.028 * Double(index)) {
            withAnimation(.spring(response: 0.27, dampingFraction: 0.84)) { boardRevealOrder[entry.id] = nil }
          }
        }
      }
    }
    revealModule(bounds, pullBack: true)
  }
}
