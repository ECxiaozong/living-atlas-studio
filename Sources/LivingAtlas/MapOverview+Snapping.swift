import AppKit
import AtlasCore
import SwiftUI

extension MapOverview {
  /// The selection bounds stay in their original world coordinates throughout the drag.
  func snappedDragTranslation(movingWorldRect: CGRect, excludedEntryIDs: Set<String>,
    excludedRegionIDs: Set<String>, rawScreenTranslation raw: CGSize, bypassSnap: Bool)
    -> (screenTranslation: CGSize, guides: [CanvasSnapGuide]) {
    let z = camera.zoom
    guard !bypassSnap, z.isFinite, z > 0, !movingWorldRect.isNull else { return (raw, []) }
    let moving = movingWorldRect.offsetBy(dx: raw.width / z, dy: raw.height / z)
    let candidates = snapCandidates(excludedEntryIDs: excludedEntryIDs, excludedRegionIDs: excludedRegionIDs)
    let result = CanvasSnapEngine.snap(moving: moving, against: candidates, zoom: z)
    return (CGSize(width: raw.width + result.adjustment.width * z,
                   height: raw.height + result.adjustment.height * z), result.guides)
  }

  private func snapCandidates(excludedEntryIDs: Set<String>, excludedRegionIDs: Set<String>) -> [CGRect] {
    let viewport = CGRect(origin: .zero, size: canvasSize)
    let candidates: [CGRect]
    if excludedEntryIDs.isEmpty {
      candidates = visibility.regionCandidates(in: worldViewport(viewport)).compactMap { region in
        guard !regionTree.hides(region),
          !regionTree.belongsToSelection(region.id, selected: excludedRegionIDs),
          regionFrame(region).intersects(viewport) else { return nil }
        return regionSnapRect(region)
      }
    } else {
      // The visibility index already excludes descendants of collapsed regions.
      // Candidate positions never include a live drag offset or a held offscreen reader.
      let world = worldViewport(viewport, extraHeight: answerGrowth)
      candidates = visibility.entrances(in: world, keeping: []).compactMap { entry in
        guard !excludedEntryIDs.contains(entry.id), showsEntrance(entry.id),
          !regionTree.belongsToSelection(entry.regionID, selected: excludedRegionIDs) else { return nil }
        let rect = cardSnapRect(entry)
        return screenRect(rect).intersects(viewport) ? rect : nil
      }
    }
    return candidates
  }

  func resizeCard(_ entry: MapEntry, raw: CGSize, finished: Bool, bypassSnap: Bool) {
    guard !snapCancelled else { if finished { clearSnap() }; return }
    let base = reserved(entry)
    let minimum = entry.board == nil ? CGSize(width: 320, height: 220) : CGSize(width: 150, height: 80)
    let candidates = bypassSnap ? [] : snapCandidates(excludedEntryIDs: [entry.id], excludedRegionIDs: [])
    let rawSize = CGSize(width: base.width + raw.width / camera.zoom, height: base.height + raw.height / camera.zoom)
    let result = CanvasSnapEngine.resizeFrame(original: base, rawSize: rawSize, minSize: minimum,
      against: candidates, zoom: camera.zoom, x: .end, y: entry.board?.aspect == nil ? .end : nil,
      maxSize: CGSize(width: 2400, height: 6000))
    var next = result.snappedSize
    if let board = entry.board, let aspect = board.aspect {
      next.height = board.presentation == .blackboardImage ? next.width / aspect : next.width / max(0.05, aspect) + 32
    }
    if finished {
      clearSnap()
      if entry.board == nil && obstructed(entry, size: next) { openReader(.card(entry)) }
      else { update { try store.resizeMapEntry(entry, width: next.width, height: next.height) } }
    } else {
      if resizeID == nil { clearHover() }
      resizeID = entry.id
      resizeDelta = CGSize(width: next.width - base.width, height: next.height - base.height)
      previewResize(CGRect(origin: base.origin, size: next), edges: [.right, .bottom], guides: result.guides)
      monitorSnap(raw) { delta, bypass in
        resizeCard(entry, raw: delta, finished: false, bypassSnap: bypass)
      }
    }
  }

  func resizeGroup(_ region: CanvasRegion, edges: CanvasRegionEdges, raw: CGSize, finished: Bool, bypassSnap: Bool) {
    guard !snapCancelled else { if finished { clearSnap() }; return }
    let base = region.frame
    var frame = edges.resize(base, by: CGSize(width: raw.width / camera.zoom, height: raw.height / camera.zoom))
    let candidates = bypassSnap ? [] : snapCandidates(excludedEntryIDs: [], excludedRegionIDs: [region.id])
    let result = CanvasSnapEngine.resizeFrame(original: base, rawSize: frame.size,
      minSize: CGSize(width: 96, height: 64), against: candidates, zoom: camera.zoom,
      x: edges.contains(.left) ? .start : edges.contains(.right) ? .end : nil,
      y: edges.contains(.top) ? .start : edges.contains(.bottom) ? .end : nil)
    frame.size = result.snappedSize
    if edges.contains(.left) { frame.origin.x = base.maxX - frame.width }
    if edges.contains(.top) { frame.origin.y = base.maxY - frame.height }
    if finished {
      clearSnap()
      focusLayout()
      update { try store.resizeMapRegion(region.id, frame: frame); showUndoNotice(AtlasL10n.Groups.已调整分组) }
    } else {
      if resizeRegion == nil { clearHover() }
      resizeRegion = (region.id, frame)
      previewResize(frame, edges: edges, guides: result.guides)
      monitorSnap(raw) { delta, bypass in
        resizeGroup(region, edges: edges, raw: delta, finished: false, bypassSnap: bypass)
      }
    }
  }

  private func previewResize(_ frame: CGRect, edges: CanvasRegionEdges, guides: [CanvasSnapGuide]) {
    snapGuides = guides
    let corner = CGPoint(x: edges.contains(.left) ? frame.minX : frame.maxX,
                         y: edges.contains(.top) ? frame.minY : frame.maxY)
    resizeFeedback = (corner, frame.size)
  }

  private func clearResize() {
    resizeFeedback = nil
    resizeID = nil
    resizeDelta = .zero
    resizeRegion = nil
  }

  private func cardSnapRect(_ entry: MapEntry) -> CGRect {
    CGRect(origin: CGPoint(x: entry.x, y: entry.y), size: size(entry))
  }

  private func regionSnapRect(_ region: CanvasRegion) -> CGRect {
    let display = CanvasRegionChrome.displaySize(region, zoom: camera.zoom)
    return CGRect(origin: region.frame.origin,
      size: CGSize(width: display.width / camera.zoom, height: display.height / camera.zoom))
  }

  func snapSelection(_ raw: CGSize, regionsOnly: Bool, bypassSnap: Bool)
    -> (screenTranslation: CGSize, guides: [CanvasSnapGuide]) {
    guard !bypassSnap else { return (raw, []) }
    let ids = regionsOnly ? Set<String>() : Set(selection)
    let bounds: CGRect
    if regionsOnly {
      bounds = selectedRegions.compactMap { regionTree.regions[$0] }.reduce(CGRect.null) {
        $0.union(regionSnapRect($1))
      }
    } else {
      bounds = entries.reduce(CGRect.null) { ids.contains($1.id) ? $0.union(cardSnapRect($1)) : $0 }
    }
    return snappedDragTranslation(movingWorldRect: bounds, excludedEntryIDs: ids,
      excludedRegionIDs: selectedRegions, rawScreenTranslation: raw, bypassSnap: bypassSnap)
  }

  // Listen only during an object drag. Command can be pressed or released while the mouse is still.
  func trackSnap(_ raw: CGSize, regionsOnly: Bool) {
    guard !snapCancelled else { return }
    monitorSnap(raw) { delta, bypass in previewSnap(delta, regionsOnly: regionsOnly, bypass: bypass) }
    previewSnap(raw, regionsOnly: regionsOnly, bypass: NSEvent.modifierFlags.contains(.command))
  }

  private func monitorSnap(_ raw: CGSize, onFlags: @escaping (CGSize, Bool) -> Void) {
    rawDrag = raw
    if snapMonitor == nil {
      snapMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseUp, .leftMouseDown]) { event in
        switch event.type {
        case .flagsChanged:
          if !snapCancelled { onFlags(rawDrag, event.modifierFlags.contains(.command)) }
        case .keyDown where event.keyCode == 53 && !snapCancelled:
          cancelSnap()
          return nil
        case .leftMouseDown:
          clearSnap()
        case .leftMouseUp:
          // A cancelled recognizer may never deliver onEnded. Let normal mouse-up commit first.
          DispatchQueue.main.async { if snapMonitor != nil { clearSnap() } }
        default: break
        }
        return event
      }
    }
  }

  private func previewSnap(_ raw: CGSize, regionsOnly: Bool, bypass: Bool) {
    let result = snapSelection(raw, regionsOnly: regionsOnly, bypassSnap: bypass)
    if regionsOnly { regionDrag = result.screenTranslation } else { drag = result.screenTranslation }
    snapGuides = result.guides
  }

  func cancelSnap() {
    guard snapMonitor != nil else { return }
    snapCancelled = true
    snapGuides = []
    clearResize()
    drag = .zero
    regionDrag = .zero
    activeDrop = nil
  }

  func clearSnap() {
    if let snapMonitor { NSEvent.removeMonitor(snapMonitor) }
    snapMonitor = nil
    snapCancelled = false
    rawDrag = .zero
    snapGuides = []
    clearResize()
    drag = .zero
    regionDrag = .zero
    activeDrop = nil
  }
}

extension MapCamera {
  func screen(_ point: CGPoint) -> CGPoint {
    CGPoint(x: x + point.x * zoom, y: y + point.y * zoom)
  }
}

struct CanvasSnapGuidesOverlay: View {
  let guides: [CanvasSnapGuide]
  let camera: MapCamera
  @Environment(\.displayScale) private var scale

  var body: some View {
    Canvas { context, _ in
      for guide in guides {
        let axis: CanvasSnapAxis
        let start, end, cross: CGFloat
        let gap: CGFloat?
        switch guide {
        case let .alignment(direction, coordinate, a, b):
          (axis, start, end, cross, gap) = (direction, a, b, coordinate, nil)
        case let .equalSpacing(direction, a, b, coordinate, value):
          (axis, start, end, cross, gap) = (direction, a, b, coordinate, value)
        }
        func pixel(_ value: CGFloat) -> CGFloat { ((value - 0.5) * scale).rounded() / scale + 0.5 }
        func point(_ value: CGFloat) -> CGPoint {
          let p = camera.screen(axis == .horizontal ? CGPoint(x: value, y: cross) : CGPoint(x: cross, y: value))
          return CGPoint(x: pixel(p.x), y: pixel(p.y))
        }
        let a = point(start), b = point(end)
        var path = Path()
        path.move(to: a)
        path.addLine(to: b)
        let dx: CGFloat = axis == .vertical ? 3 : 0
        let dy: CGFloat = axis == .horizontal ? 3 : 0
        for p in [a, b] {
          path.move(to: CGPoint(x: p.x - dx, y: p.y - dy))
          path.addLine(to: CGPoint(x: p.x + dx, y: p.y + dy))
        }
        context.stroke(path, with: .color(AtlasPalette.gold), lineWidth: 1)
        if let gap {
          let label = context.resolve(Text(verbatim: String(format: "%.0f", gap))
            .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundColor(AtlasPalette.ink))
          let width = label.measure(in: CGSize(width: 120, height: 18)).width + 10
          let center = CGPoint(x: (a.x + b.x) / 2 + (axis == .vertical ? width / 2 + 6 : 0),
            y: (a.y + b.y) / 2 - (axis == .horizontal ? 14 : 0))
          let pill = Path(roundedRect: CGRect(x: center.x - width / 2, y: center.y - 9, width: width, height: 18),
            cornerRadius: 9)
          context.fill(pill, with: .color(AtlasPalette.paper))
          context.stroke(pill, with: .color(AtlasPalette.gold), lineWidth: 1)
          context.draw(label, at: center)
        }
      }
    }
  }
}
