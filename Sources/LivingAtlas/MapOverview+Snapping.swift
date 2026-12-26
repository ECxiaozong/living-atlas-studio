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
    let result = CanvasSnapEngine.snap(moving: moving, against: candidates, zoom: z)
    return (CGSize(width: raw.width + result.adjustment.width * z,
                   height: raw.height + result.adjustment.height * z), result.guides)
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
    if snapMonitor == nil {
      snapMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseUp, .leftMouseDown]) { event in
        switch event.type {
        case .flagsChanged:
          if !snapCancelled { previewSnap(rawDrag, regionsOnly: regionsOnly, bypass: event.modifierFlags.contains(.command)) }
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
    guard !snapCancelled else { return }
    rawDrag = raw
    previewSnap(raw, regionsOnly: regionsOnly, bypass: NSEvent.modifierFlags.contains(.command))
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
