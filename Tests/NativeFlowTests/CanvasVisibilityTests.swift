import CryptoKit
import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct CanvasVisibilityTests {
  @Test func offscreenEndpointsAndFoldedProxiesKeepCrossingConnections() throws {
    let fold = CanvasRegion(id: "fold", viewID: "atlas", title: "折叠地域", topicID: nil, parentID: nil,
      frame: CGRect(x: 1400, y: 200, width: 240, height: 240), collapsed: true, revision: 1)
    let left = MapEntry(id: "left", kind: "document", target: "a", x: -900, y: 160, expanded: true)
    let hidden = MapEntry(id: "hidden", kind: "document", target: "b", topic: fold.id, x: 3000, y: 0, expanded: true)
    let duplicate = MapEntry(id: "second", kind: "document", target: "a", topic: fold.id, x: 3000, y: 500, expanded: false)
    let inside = MapEntry(id: "inside", kind: "document", target: "c", topic: fold.id, x: 4000, y: 0, expanded: false)
    func edge(_ target: String) -> MapEdge {
      MapEdge(id: target, from: "b", to: target, label: "比较", explanation: "", directed: false, history: false)
    }
    let map = AtlasMap(entries: [hidden, duplicate, left, inside], edges: [edge("a"), edge("c")], topics: [])
    let bounds = CanvasVisibility(map: map, regions: [fold], tree: CanvasRegionTree([fold]),
      endpoints: ["a": left, "b": hidden, "c": inside], minimumZoom: 0.15)
    let middle = CGRect(x: 0, y: 200, width: 300, height: 100)
    let label = CGRect(origin: fold.frame.origin, size: CanvasRegionChrome.displaySize(fold, zoom: 1))
    #expect(bounds.worldBounds == CanvasFootprint.reserved(left).union(label))
    #expect(bounds.entrances(in: middle, keeping: []).isEmpty)
    #expect(bounds.entrances(in: middle, keeping: [left.id, hidden.id]).map(\.id) == [left.id])
    #expect(bounds.connections(in: middle).map(\.id) == ["a"])
    #expect(bounds.entrances(in: .infinite, keeping: []).map(\.id) == [left.id])
    #expect(bounds.connections(in: .infinite).map(\.id) == ["a"])
    for zoom in [0.15, 0.5, 1, 2] {
      let size = CanvasRegionChrome.displaySize(fold, zoom: zoom)
      let corner = CGRect(x: fold.frame.minX + size.width / zoom - 1,
        y: fold.frame.minY + size.height / zoom - 1, width: 1, height: 1)
      #expect(bounds.connections(in: corner).map(\.id) == ["a"])
    }
  }

  @Test func regionCandidatesMatchFullSceneWhileDraggingAndZooming() {
    let regions = (0..<120).map { i in
      CanvasRegion(id: String(i), viewID: "atlas", title: "地域", topicID: nil,
        parentID: i % 3 == 1 ? String(i - 1) : nil,
        frame: CGRect(x: (i % 12 - 6) * 450, y: (i / 12 - 5) * 220, width: 280, height: 200),
        collapsed: i.isMultiple(of: 6), revision: 1)
    }
    let tree = CanvasRegionTree(regions)
    let index = CanvasVisibility(map: AtlasMap(entries: [], edges: [], topics: []),
      regions: regions, tree: tree, endpoints: [:], minimumZoom: 0.15)
    for zoom in [0.15, 0.3, 1, 2] {
      for dx in [0.0, -800, 970] {
        for x in [-2100, -550, -530, 1600] {
          let viewport = CGRect(x: Double(x), y: -700, width: 850 / zoom, height: 520 / zoom)
          func shown(_ region: CanvasRegion) -> Bool {
            let size = CanvasRegionChrome.displaySize(region, zoom: zoom)
            let shift = tree.belongsToSelection(region.id, selected: ["39","42"]) ? dx / zoom : 0
            return CGRect(x: region.frame.minX + shift, y: region.frame.minY,
              width: size.width / zoom, height: size.height / zoom).intersects(viewport)
          }
          let expected = regions.filter { !tree.hides($0) && shown($0) }
          let nearby = index.regionCandidates(in: viewport.insetBy(dx: -abs(dx) / zoom, dy: 0))
          #expect(nearby.filter(shown).map(\.id) == expected.map(\.id))
        }
      }
    }
  }

  @Test func panningAndZoomingKeepExactIntersectionsAndOriginalOrder() {
    let entries: [MapEntry] = (0..<130).map { i in
      let x = Double((i * 17) % 130) * 450 - 2000
      let y = Double(i % 5) * -370
      return MapEntry(id: String(i), kind: "document", target: String(i), x: x, y: y, expanded: false)
    }
    let edges = (0..<129).map { i in
      MapEdge(id: String(i), from: entries[i].target, to: entries[i+1].target,
              label: "", explanation: "", directed: false, history: false)
    }
    let index = CanvasVisibility(map: AtlasMap(entries: entries, edges: edges, topics: []),
      regions: [], tree: CanvasRegionTree([]), endpoints: Dictionary(uniqueKeysWithValues: entries.map { ($0.target, $0) }),
      minimumZoom: 0.15)
    let held = Set([entries[120].id, entries[2].id, "removed"])
    let bounds = entries.map { CGRect(x: $0.x, y: $0.y, width: 400, height: 346) }
    let queries: [CGRect] = [
      .infinite, CGRect(x: -2100, y: -800, width: 1250, height: 760),
      CGRect(x: -1900, y: -750, width: 1250, height: 760),
      CGRect(x: -1900, y: -750, width: 170, height: 100), .null,
      CGRect(x: 42000, y: -950, width: 860, height: 420), .infinite
    ]
    for rect in queries {
      let expected = entries.indices.filter { bounds[$0].intersects(rect) || held.contains(entries[$0].id) }
      #expect(index.entrances(in: rect, keeping: held).map(\.id) == expected.map { entries[$0].id })
      let crossing = edges.indices.filter { bounds[$0].union(bounds[$0+1]).intersects(rect) }
      #expect(index.connections(in: rect).map(\.id) == crossing.map { edges[$0].id })
    }
  }
}

extension CanvasVisibilityTests {
  @MainActor
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_VISIBILITY_REVIEW"] != nil))
  func movingViewportOnMediumMap() throws {
    let env = ProcessInfo.processInfo.environment
    let source = URL(fileURLWithPath: try #require(env["ATLAS_FRAME_SAMPLE"]))
    let output = URL(fileURLWithPath: try #require(env["ATLAS_VISIBILITY_REVIEW"]))
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
    let copy = output.appendingPathComponent("Atlas")
    try FileManager.default.copyItem(at: source, to: copy)
    let store = try AtlasStore(directory: copy)
    let map = try store.atlasMap(), regions = try store.canvasRegions(), tree = CanvasRegionTree(regions)
    try #require(map.entries.count == 3000 && map.edges.count == 6000)
    let endpoints = Dictionary(map.entries.map { ($0.target, $0) }, uniquingKeysWith: { a, b in
      tree.collapsedOwner(of: a.regionID) != nil && tree.collapsedOwner(of: b.regionID) == nil ? b : a
    })
    let index = CanvasVisibility(map: map, regions: regions, tree: tree, endpoints: endpoints, minimumZoom: 0.15)
    let held: Set<String> = [try #require(map.entries.last { tree.collapsedOwner(of: $0.regionID) == nil }).id]
    var checksum = SHA256(), times = [Double]()
    var regionChecksum = SHA256(), fullScanMS: [Double] = [], indexedMS: [Double] = []
    var candidateCounts: [Int] = [], shownCounts: [Int] = []
    for i in 0..<960 {
      // Visit twenty real entrances. Pan and zoom near each of them, then jump to the next.
      let origin = map.entries[(i / 48 * 137) % map.entries.count]
      let step = CGFloat(i % 48), zoom = 0.7 + step / 180
      let viewport = CGRect(x: origin.x + step * 3, y: origin.y + step, width: 1100/zoom, height: 700/zoom)
      let start = ProcessInfo.processInfo.systemUptime
      let entries = index.entrances(in: viewport, keeping: held), edges = index.connections(in: viewport)
      times.append((ProcessInfo.processInfo.systemUptime-start)*1000)
      checksum.update(data: try JSONEncoder().encode([entries.map(\.id), edges.map(\.id)]))
      func hits(_ region: CanvasRegion) -> Bool {
        let size = CanvasRegionChrome.displaySize(region, zoom: zoom)
        return CGRect(origin: region.frame.origin,
          size: CGSize(width: size.width / zoom, height: size.height / zoom)).intersects(viewport)
      }
      func scan() -> [String] {
        let t = ProcessInfo.processInfo.systemUptime
        defer { fullScanMS.append((ProcessInfo.processInfo.systemUptime - t) * 1000) }
        return regions.filter { !tree.hides($0) && hits($0) }.map(\.id)
      }
      func nearby() -> [String] {
        let t = ProcessInfo.processInfo.systemUptime
        defer { indexedMS.append((ProcessInfo.processInfo.systemUptime - t) * 1000) }
        let candidates = index.regionCandidates(in: viewport)
        candidateCounts.append(candidates.count)
        return candidates.filter(hits).map(\.id)
      }
      let first = i.isMultiple(of: 2) ? scan() : nearby()
      let second = i.isMultiple(of: 2) ? nearby() : scan()
      try #require(first == second)
      shownCounts.append(first.count)
      regionChecksum.update(data: try JSONEncoder().encode(first))
    }
    let digest = checksum.finalize().map { String(format: "%02x", $0) }.joined()
    let report: [String: Any] = ["calls": times.count, "visible_ids_sha256": digest, "elapsed_ms": times,
      "region_ids_sha256": regionChecksum.finalize().map { String(format: "%02x", $0) }.joined(),
      "regions_total": regions.count, "regions_shown": shownCounts, "region_candidates": candidateCounts,
      "region_scan_ms": fullScanMS, "region_index_ms": indexedMS,
      "initial_placements": map.entries.count, "initial_edges": map.edges.count, "workspace": store.workspaceID]
    try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
      .write(to: output.appendingPathComponent("视口.json"))
  }
}
