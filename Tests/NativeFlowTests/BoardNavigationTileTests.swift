import AppKit
@testable import AtlasCore
import Testing
@testable import LivingAtlas

@MainActor struct BoardNavigationTileTests {
  @Test func byteBudgetRecencyAndBoardLifetime() throws {
    let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
      bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(context.makeImage())
    let bytes = image.bytesPerRow * image.height
    let cache = BoardNavigationTiles(byteLimit: 2 * bytes)
    let snapshot = UUID()
    let source = BoardNavigationTiles.Source(workspace: "w", canvas: "a", snapshot: snapshot, typeface: "default")
    cache.select(source)
    func tile(_ x: Int) -> BoardNavigationTiles.Tile {
      .init(id: String(x), groupID: "g", frame: CGRect(x: x, y: 0, width: 2, height: 2),
        image: image, scale: 2, compactAtDistance: false)
    }
    let a = tile(0), b = tile(10), c = tile(20)
    #expect(cache.insert(a, viewport: a.frame))
    #expect(cache.insert(b, viewport: a.frame))
    #expect(cache.covers(MapCamera(x: 0, y: 0, zoom: 1), viewport: a.frame.size))
    #expect(cache.insert(c, viewport: c.frame))
    #expect(cache.tiles.map(\.id) == [a.id, c.id])
    #expect(cache.byteCount == 2 * bytes)
    #expect(!cache.insert(b, viewport: a.frame))

    for next in [
      BoardNavigationTiles.Source(workspace: "w", canvas: "a", snapshot: snapshot, typeface: "default", appearance: .dark),
      BoardNavigationTiles.Source(workspace: "w", canvas: "b", snapshot: snapshot, typeface: "default"),
      .init(workspace: "other", canvas: "b", snapshot: snapshot, typeface: "default"),
    ] {
      cache.select(next)
      #expect(cache.tiles.isEmpty && cache.byteCount == 0)
      #expect(cache.insert(a, viewport: a.frame))
      cache.select(next)
      #expect(cache.tiles.count == 1)
    }
    cache.select(nil)
    #expect(cache.tiles.isEmpty && !cache.insert(a, viewport: a.frame))
    let tiny = BoardNavigationTiles(byteLimit: bytes - 1)
    tiny.select(source)
    #expect(!tiny.insert(a, viewport: a.frame))
    #expect(tiny.byteCount == 0)

    let many = BoardNavigationTiles()
    many.select(source)
    for index in 0...BoardNavigationTiles.countLimit {
      let next = tile(index * 10)
      #expect(many.insert(next, viewport: next.frame))
    }
    #expect(many.tiles.count == BoardNavigationTiles.countLimit)
    #expect(!many.tiles.contains { $0.id == a.id })
  }

  @Test func rendererPreservesRetinaResolutionWhileReplacingOffscreenChunks() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try AtlasStore(directory: url)
    let group = CanvasRegion(id: "g", viewID: store.canvasID, title: "Group", topicID: nil, parentID: nil,
      frame: CGRect(x: 8, y: 8, width: 4080, height: 80), collapsed: false, revision: 1)
    let entries = (0..<32).map { index in
      MapEntry(id: "e\(index)", kind: "content", target: "c\(index)", topic: group.id,
        x: Double(16 + index * 120), y: 32, expanded: false, board: .init(presentation: .standard))
    }
    let frames = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, CGRect(x: $0.x, y: $0.y, width: 96, height: 28)) })
    let map = AtlasMap(entries: entries, edges: [], topics: [])
    // The group plus its margins makes two 2048 × 96 pt tiles. Allow one and a half.
    let scale = max(2, NSScreen.main?.backingScaleFactor ?? 2)
    let budget = Int(2048 * 96 * scale * scale) * 6
    let cache = BoardNavigationTiles(byteLimit: budget)
    cache.select(.init(workspace: store.workspaceID, canvas: store.canvasID, snapshot: UUID(), typeface: "default"))
    for x in [0, 2048] {
      let viewport = CGRect(x: x, y: 0, width: 512, height: 96)
      await cache.prepare(store: store, map: map, groups: [group], cards: [:], frames: frames,
        lanes: [group.id], images: BoardImageCache(), flight: CanvasGestureCamera(), viewport: viewport)
      let tile = try #require(cache.tiles.first)
      #expect(cache.tiles.count == 1 && cache.byteCount <= budget)
      #expect(tile.image.width == Int(tile.frame.width * scale) && tile.image.height == Int(tile.frame.height * scale))
      #expect(cache.covers(.init(x: -viewport.minX, y: 0, zoom: 1), viewport: viewport.size))
      #expect(!cache.covers(.init(x: 0, y: 0, zoom: 1), viewport: CGSize(width: 4096, height: 96)))
    }
  }

  @Test func oversizedGroupEnumeratesVisibleRetinaChunks() {
    let world = CGRect(x: -100, y: 10, width: 1_000_000, height: 1_000_000)
    let view = CGRect(x: 4000, y: 4070, width: 400, height: 420)
    let cells = BoardNavigationTiles.chunks(in: world, viewport: view)
    #expect(cells.count == 2)
    #expect(cells.allSatisfy { $0.frame.intersects(view) && $0.frame.width == 2048 && $0.frame.height == 2048 })
    #expect(cells.map { $0.id("g") } == ["g#1,2", "g#2,2"])
  }
}
