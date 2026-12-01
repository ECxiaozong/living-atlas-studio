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
  let byteLimit: Int
  init(byteLimit: Int = 224 * 1024 * 1024) { self.byteLimit = byteLimit }
  static let countLimit = 96

  struct Source: Equatable {
    let workspace, canvas: String
    let snapshot: UUID
    let typeface: String
    var appearance: AtlasAppearance = .light
  }

  struct Request: Equatable {
    let source: Source?
    let viewport: CGRect
  }

  private(set) var tiles: [Tile] = []
  private(set) var rasterScale: CGFloat = 2
  private(set) var source: Source?
  private var groupBounds: [String: CGRect] = [:]
  @ObservationIgnored private var lastUse: [String: Int] = [:]
  @ObservationIgnored private var clock = 0
  private var generation = UUID()

  var byteCount: Int { tiles.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height } }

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
    let visible = tiles.filter { $0.frame.intersects(world) }
    if pose.zoom < 0.68 && visible.contains(where: \.compactAtDistance) { return false }
    for (id, frame) in groupBounds where frame.intersects(world) {
      let needed = frame.intersection(world)
      let covered = visible.lazy.filter { $0.groupID == id }.reduce(CGFloat.zero) { area, tile in
        let overlap = tile.frame.intersection(needed)
        return area + overlap.width * overlap.height
      }
      if covered + 0.0001 < needed.width * needed.height { return false }
    }
    clock += 1
    for tile in visible { lastUse[tile.id] = clock }
    return true
  }

  func select(_ next: Source?) {
    guard source != next else { return }
    source = next
    generation = UUID()
    tiles.removeAll()
    groupBounds.removeAll()
    lastUse.removeAll()
  }

  func prepare(store: AtlasStore, map: AtlasMap, groups: [CanvasRegion], cards: [String: BoardCard],
               frames: [String: CGRect], lanes: Set<String>, images: BoardImageCache, flight: CanvasGestureCamera, viewport: CGRect) async {
    let version = generation
    guard let source, map.entries.count >= 32, map.entries.count <= 512, !groups.isEmpty,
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

    for index in order {
      let group = groups[index], world = bounds[index]
      let chunks = Self.chunks(in: world, viewport: viewport)
      let pending = chunks.filter { lastUse[$0.id(group.id)] == nil }
      guard !pending.isEmpty else { continue }
      guard !Task.isCancelled, version == generation else { return }
      let entries = byGroup[group.id] ?? []
      for chunk in pending {
        while flight.moving && !Task.isCancelled && version == generation {
          try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled, version == generation else { return }
        let visible = chunk.frame.intersects(viewport)
        let estimate = Int(ceil(chunk.frame.width * scale)) * Int(ceil(chunk.frame.height * scale)) * 4
        guard makeRoom(bytes: estimate, viewport: viewport, evict: visible) else { continue }
        // Only retain decoded artwork whose card or shadow can reach this tile.
        let painted = chunk.frame.insetBy(dx: -32, dy: -32)
        let artworkEntries = entries.filter { frames[$0.id]?.intersects(painted) == true }
        let media = await BoardSnapshotRenderer.artwork(store, entries: artworkEntries, cards: cards, images: images)
        guard !Task.isCancelled, version == generation else { return }
        let view = BoardSnapshotRenderer.layer(topology: topology, entries: entries, groups: [group],
          cards: cards, media: media, frames: frames, world: chunk.frame, expandRegions: false, navigationLanes: lanes,
          appearance: source.appearance)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { continue }
        let tile = Tile(id: chunk.id(group.id), groupID: group.id, frame: chunk.frame, image: image,
          scale: scale, compactAtDistance: !lanes.contains(group.id))
        insert(tile, viewport: viewport)
        await Task.yield()
      }
    }
  }

  private func makeRoom(bytes: Int, viewport: CGRect, evict: Bool) -> Bool {
    guard bytes <= byteLimit else { return false }
    while byteCount + bytes > byteLimit || tiles.count >= Self.countLimit {
      guard evict, let victim = tiles.indices.filter({ !tiles[$0].frame.intersects(viewport) })
        .min(by: { lastUse[tiles[$0].id, default: 0] < lastUse[tiles[$1].id, default: 0] }) else { return false }
      lastUse.removeValue(forKey: tiles.remove(at: victim).id)
    }
    return true
  }

  @discardableResult func insert(_ tile: Tile, viewport: CGRect) -> Bool {
    guard source != nil, lastUse[tile.id] == nil,
      makeRoom(bytes: tile.image.bytesPerRow * tile.image.height, viewport: viewport,
               evict: tile.frame.intersects(viewport)) else { return false }
    clock += 1
    lastUse[tile.id] = clock
    tiles.append(tile)
    return true
  }

  struct Chunk {
    let row, column: Int
    let frame: CGRect
    func id(_ group: String) -> String { "\(group)#\(row),\(column)" }
  }

  /// Split oversized groups into GPU-friendly Retina chunks so we never exceed texture limits
  /// and never have to downsample text clarity.
  static func chunks(in world: CGRect, viewport: CGRect) -> [Chunk] {
    let size = maxChunkWorldSize
    let cols = ceil(world.width / size), rows = ceil(world.height / size)
    // On a very large group only enumerate the visible cells. Keep their IDs stable across pans.
    let area = cols * rows <= CGFloat(countLimit) ? world : world.intersection(viewport)
    guard !area.isEmpty, !area.isNull,
          let x0 = Int(exactly: floor((area.minX - world.minX) / size)),
          let y0 = Int(exactly: floor((area.minY - world.minY) / size)),
          let x1 = Int(exactly: ceil((area.maxX - world.minX) / size)),
          let y1 = Int(exactly: ceil((area.maxY - world.minY) / size)),
          x1 > x0, y1 > y0 else { return [] }
    var cells: [Chunk] = []
    for row in y0..<y1 {
      for col in x0..<x1 {
        let frame = CGRect(x: world.minX + CGFloat(col) * size, y: world.minY + CGFloat(row) * size,
          width: size, height: size).intersection(world)
        cells.append(Chunk(row: row, column: col, frame: frame))
        if cells.count == countLimit { return cells }
      }
    }
    return cells.sorted { $0.frame.intersects(viewport) && !$1.frame.intersects(viewport) }
  }
}

@MainActor @Observable final class BoardTileMemoryPressure {
  static let shared = BoardTileMemoryPressure()
  private(set) var elevated = false
  private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)

  private init() {
    source.setEventHandler { [weak self] in
      guard let self else { return }
      elevated = !source.data.intersection([.warning, .critical]).isEmpty
    }
    source.activate()
  }
}

struct BoardNavigationLayer: View {
  let cache: BoardNavigationTiles
  let source: BoardNavigationTiles.Source?
  let flight: CanvasGestureCamera
  let size: CGSize

  var body: some View {
    let isCurrent = cache.source == source
    let pose = isCurrent && flight.usingBoardTiles ? flight.target : nil
    BoardTilePlane(tiles: isCurrent ? cache.tiles : [], pose: pose)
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

  static func dismantleNSView(_ view: Surface, coordinator: ()) { view.display([], at: nil) }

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
        for layer in plates.values { layer.contents = nil; layer.removeFromSuperlayer() }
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
