import AppKit
import AtlasCore
import QuartzCore
import SwiftUI

/// Flatten each group separately so a moving camera can composite the papers without
/// mounting or laying them out again. Editing always uses the live card hierarchy.
@MainActor @Observable final class BoardNavigationTiles {
  struct Tile: Identifiable {
    let id: String
    let frame: CGRect
    let image: CGImage
    let compactAtDistance: Bool
  }

  private(set) var tiles: [Tile] = []
  private var groupBounds: [String: CGRect] = [:]
  private var preparedGroups = Set<String>()
  private var generation = UUID()
  var isComplete: Bool { !tiles.isEmpty && tiles.count == groupBounds.count }

  func covers(_ pose: MapCamera, viewport: CGSize) -> Bool {
    guard !tiles.isEmpty else { return false }
    let world = CGRect(x: -pose.x / pose.zoom, y: -pose.y / pose.zoom,
      width: viewport.width / pose.zoom, height: viewport.height / pose.zoom)
    if !isComplete && groupBounds.contains(where: { !preparedGroups.contains($0.key) && $0.value.intersects(world) }) { return false }
    if pose.zoom >= 0.68 { return true }
    return !tiles.contains { $0.compactAtDistance && $0.frame.intersects(world) }
  }

  func invalidate() {
    generation = UUID()
    tiles.removeAll()
    groupBounds.removeAll()
    preparedGroups.removeAll()
  }

  func prepare(store: AtlasStore, map: AtlasMap, groups: [CanvasRegion], cards: [String: BoardCard],
               frames: [String: CGRect], lanes: Set<String>, images: BoardImageCache, flight: CanvasGestureCamera, viewport: CGRect) async {
    let version = generation
    guard map.entries.count >= 32, map.entries.count <= 512, !groups.isEmpty,
          map.edges.isEmpty, groups.allSatisfy({ !$0.collapsed && $0.parentID == nil }),
          map.entries.allSatisfy({ $0.board != nil && $0.regionID != nil }) else { return }
    let byGroup = Dictionary(grouping: map.entries) { $0.regionID ?? "" }
    let owners = Dictionary(uniqueKeysWithValues: map.entries.map { ($0.id, $0.regionID) })
    guard map.entries.allSatisfy({ entry in
      entry.board?.parent.map { owners[$0] == entry.regionID } ?? true
    }) else { return }
    let bounds = groups.map { $0.frame.insetBy(dx: -8, dy: -8) }
    let area = bounds.reduce(0) { $0 + $1.width * $1.height }
    let scale = min(1.25, sqrt(12_000_000 / max(1, area)))
    guard scale >= 0.55,
          bounds.allSatisfy({ max($0.width, $0.height) * scale <= 8192 }),
          Set(byGroup.keys).isSubset(of: groups.map(\.id)),
          groups.allSatisfy({ group in
            (byGroup[group.id] ?? []).allSatisfy { frames[$0.id].map(group.frame.contains) ?? false }
          }),
          bounds.indices.allSatisfy({ i in !bounds[..<i].contains { $0.intersects(bounds[i]) } }) else { return }

    let topology = BoardSnapshotRenderer.Topology(map: map, groups: groups)
    groupBounds = Dictionary(uniqueKeysWithValues: zip(groups.map(\.id), bounds))
    // Prepare the user's reading position before distant groups. A partial cache
    // can serve a gesture as soon as every group in its viewport is ready.
    let order = groups.indices.sorted { a, b in
      let left = bounds[a], right = bounds[b]
      if left.intersects(viewport) != right.intersects(viewport) { return left.intersects(viewport) }
      return hypot(left.midX - viewport.midX, left.midY - viewport.midY) < hypot(right.midX - viewport.midX, right.midY - viewport.midY)
    }
    for index in order {
      let group = groups[index], world = bounds[index]
      guard !Task.isCancelled, version == generation else { return }
      let entries = byGroup[group.id] ?? []
      let media = await BoardSnapshotRenderer.artwork(store, entries: entries, cards: cards, images: images)
      // Layout and rasterization use the main actor. Let an ongoing gesture finish
      // before preparing the next group, even if its media arrived mid-gesture.
      while flight.moving && !Task.isCancelled && version == generation {
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard !Task.isCancelled, version == generation else { return }
      let view = BoardSnapshotRenderer.layer(topology: topology, entries: entries, groups: [group],
        cards: cards, media: media, frames: frames, world: world, expandRegions: false, navigationLanes: lanes)
      let renderer = ImageRenderer(content: view)
      renderer.scale = scale
      guard let image = renderer.cgImage else { return }
      tiles.append(Tile(id: group.id, frame: world, image: image, compactAtDistance: !lanes.contains(group.id)))
      preparedGroups.insert(group.id)
      await Task.yield()
    }
  }
}

struct BoardNavigationLayer: View {
  let cache: BoardNavigationTiles
  let flight: CanvasGestureCamera
  let size: CGSize

  var body: some View {
    let pose = flight.usingBoardTiles ? flight.target : nil
    BoardTilePlane(tiles: cache.tiles, pose: pose)
      .frame(width: size.width, height: size.height)
      .clipped().allowsHitTesting(false).accessibilityHidden(true)
  }
}

/// Keep the same paper and grid mounted when a gesture begins. Re-anchor only
/// when a long pan or pinch would expose the edge of the overscanned ground.
struct CanvasNavigationGround: View {
  let flight: CanvasGestureCamera
  let base: MapCamera
  let size: CGSize
  let prominent: Bool

  var body: some View {
    let pose = flight.target ?? base
    let anchor = flight.usingBoardTiles ? (flight.boardGround ?? base) : base
    let ratio = pose.zoom / anchor.zoom
    let padding = CanvasHydration.gestureMargin
    let origin = CGPoint(x: anchor.x + padding, y: anchor.y + padding)
    CanvasWorldGround(projection: .init(origin: origin, zoom: anchor.zoom), prominent: prominent)
      .equatable()
      .frame(width: size.width + 2 * padding, height: size.height + 2 * padding)
      .transformEffect(CGAffineTransform(a: ratio, b: 0, c: 0, d: ratio,
        tx: pose.x - origin.x * ratio, ty: pose.y - origin.y * ratio))
      .frame(width: size.width, height: size.height, alignment: .topLeading)
      .allowsHitTesting(false)
  }
}

/// The backing images stay installed while the editable scene is visible. During
/// navigation only one Core Animation transform changes, including on Retina.
private struct BoardTilePlane: NSViewRepresentable {
  let tiles: [BoardNavigationTiles.Tile]
  let pose: MapCamera?

  func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }

  func updateNSView(_ view: Surface, context: Context) { view.display(tiles, at: pose) }

  final class Surface: NSView {
    private let world = CALayer()
    private var plates = [String: CALayer]()
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      layer?.masksToBounds = true
      world.anchorPoint = .zero
      layer?.addSublayer(world)
    }

    required init?(coder: NSCoder) { nil }

    func display(_ tiles: [BoardNavigationTiles.Tile], at pose: MapCamera?) {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }
      if plates.count != tiles.count || tiles.contains(where: { (plates[$0.id]?.contents as AnyObject?) !== $0.image }) {
        for layer in plates.values { layer.removeFromSuperlayer() }
        plates.removeAll(keepingCapacity: true)
        for tile in tiles {
          let plate = CALayer()
          plate.frame = tile.frame
          plate.contents = tile.image
          world.addSublayer(plate)
          plates[tile.id] = plate
        }
      }
      world.isHidden = pose == nil
      if let pose {
        world.setAffineTransform(CGAffineTransform(a: pose.zoom, b: 0, c: 0, d: pose.zoom, tx: pose.x, ty: pose.y))
      }
    }
  }
}
