import AppKit
import AtlasCore
import QuartzCore
import SwiftUI

/// Flatten each group into native-Retina GPU tiles so a moving camera can composite
/// dense boards smoothly without ever downsampling text below screen sharpness.
/// Editing and close-up zoom (>105%) always use the crisp live card hierarchy.
@MainActor @Observable final class BoardNavigationTiles {
  struct Tile: Identifiable {
    let id: String
    let groupID: String
    let frame: CGRect
    let image: CGImage
    let scale: CGFloat
    let compactAtDistance: Bool
  }

  /// Max logical chunk size per GPU tile (2048pt * 2x Retina = 4096px, well within Metal limits).
  static let maxChunkWorldSize: CGFloat = 2048
  /// Generous pixel budget (~96M px ≈ 384MB VRAM) so large 100+ card Retina boards stay razor-sharp.
  static let maxTotalPixels: CGFloat = 96_000_000

  private(set) var tiles: [Tile] = []
  private(set) var rasterScale: CGFloat = 2
  private var groupBounds: [String: CGRect] = [:]
  private var preparedGroups = Set<String>()
  private var generation = UUID()
  var isComplete: Bool { !tiles.isEmpty && preparedGroups.count == groupBounds.count }

  private var displayScale: CGFloat {
    max(2, NSScreen.main?.backingScaleFactor ?? 2)
  }

  func covers(_ pose: MapCamera, viewport: CGSize) -> Bool {
    guard !tiles.isEmpty else { return false }
    // Sharpness gate: NEVER display cached tiles if magnifying them would drop below native Retina clarity.
    let requiredScale = pose.zoom * displayScale
    guard rasterScale >= requiredScale * 0.94 else { return false }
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
    guard Set(byGroup.keys).isSubset(of: groups.map(\.id)),
          groups.allSatisfy({ group in
            (byGroup[group.id] ?? []).allSatisfy { frames[$0.id].map(group.frame.contains) ?? false }
          }),
          bounds.indices.allSatisfy({ i in !bounds[..<i].contains { $0.intersects(bounds[i]) } }) else { return }

    // Always bake at full native Retina scale (2.0x) instead of blurring dense boards.
    let scale = displayScale
    rasterScale = scale

    let topology = BoardSnapshotRenderer.Topology(map: map, groups: groups)
    groupBounds = Dictionary(uniqueKeysWithValues: zip(groups.map(\.id), bounds))

    // Prepare the user's reading position before distant groups.
    let order = groups.indices.sorted { a, b in
      let left = bounds[a], right = bounds[b]
      if left.intersects(viewport) != right.intersects(viewport) { return left.intersects(viewport) }
      return hypot(left.midX - viewport.midX, left.midY - viewport.midY) < hypot(right.midX - viewport.midX, right.midY - viewport.midY)
    }

    var usedPixels: CGFloat = 0
    for index in order {
      let group = groups[index], world = bounds[index]
      let groupPixels = world.width * world.height * scale * scale
      if usedPixels > 0 && usedPixels + groupPixels > Self.maxTotalPixels {
        // Respect memory ceiling by stopping at distant offscreen groups rather than lowering resolution.
        break
      }
      guard !Task.isCancelled, version == generation else { return }
      let entries = byGroup[group.id] ?? []
      let media = await BoardSnapshotRenderer.artwork(store, entries: entries, cards: cards, images: images)
      while flight.moving && !Task.isCancelled && version == generation {
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard !Task.isCancelled, version == generation else { return }

      let chunks = Self.chunkRects(for: world, maxChunk: Self.maxChunkWorldSize)
      var renderedChunks: [Tile] = []
      renderedChunks.reserveCapacity(chunks.count)
      for (chunkIndex, chunk) in chunks.enumerated() {
        guard !Task.isCancelled, version == generation else { return }
        let view = BoardSnapshotRenderer.layer(topology: topology, entries: entries, groups: [group],
          cards: cards, media: media, frames: frames, world: chunk, expandRegions: false, navigationLanes: lanes)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return }
        renderedChunks.append(Tile(
          id: chunks.count == 1 ? group.id : "\(group.id)#\(chunkIndex)",
          groupID: group.id,
          frame: chunk,
          image: image,
          scale: scale,
          compactAtDistance: !lanes.contains(group.id)
        ))
        if chunks.count > 1 { await Task.yield() }
      }
      tiles.append(contentsOf: renderedChunks)
      preparedGroups.insert(group.id)
      usedPixels += groupPixels
      await Task.yield()
    }
  }

  /// Split oversized groups into GPU-friendly Retina chunks so we never exceed texture limits
  /// and never have to downsample text clarity.
  static func chunkRects(for world: CGRect, maxChunk: CGFloat) -> [CGRect] {
    guard world.width > maxChunk || world.height > maxChunk else { return [world] }
    let cols = max(1, Int(ceil(world.width / maxChunk)))
    let rows = max(1, Int(ceil(world.height / maxChunk)))
    let cw = world.width / CGFloat(cols)
    let ch = world.height / CGFloat(rows)
    var rects: [CGRect] = []
    rects.reserveCapacity(cols * rows)
    for row in 0..<rows {
      for col in 0..<cols {
        rects.append(CGRect(
          x: world.minX + CGFloat(col) * cw,
          y: world.minY + CGFloat(row) * ch,
          width: cw,
          height: ch
        ))
      }
    }
    return rects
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
/// navigation only one Core Animation transform changes, at native Retina crispness.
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
          plate.contentsScale = tile.scale
          plate.minificationFilter = .trilinear
          plate.magnificationFilter = .linear
          plate.allowsEdgeAntialiasing = true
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
