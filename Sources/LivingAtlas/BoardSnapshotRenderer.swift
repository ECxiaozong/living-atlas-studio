import AppKit
import AtlasCore
import AtlasIPC
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Full-detail world coordinates, independent of the active camera, viewport and selection.
@MainActor enum BoardSnapshotRenderer {
  static func render(_ store: AtlasStore, width: Int, target: AgentCanvasSnapshot.Target? = nil) async throws -> (Data, Int, Int, Int) {
    let (map, groups, cards) = try store.boardSnapshotScene()
    let sketches = (try? store.canvasSketches()) ?? []
    let frames = Dictionary(uniqueKeysWithValues: map.entries.map { entry in
      (entry.id, snapshotFrame(entry, card: cards[entry.target]))
    })
    let world: CGRect
    if let target {
      world = try target.bounds(entries: map.entries, regions: groups, cards: cards, frames: frames)
    } else {
      let extent = (groups.map(\.frame) + Array(frames.values) + sketches.map(\.bounds)).reduce(CGRect.null) { $0.union($1) }
      world = extent.isNull ? CGRect(x: 0, y: 0, width: 960, height: 600) : extent.insetBy(dx: -36, dy: -36)
    }
    let scale = CGFloat(width) / world.width
    let pixels = ceil(world.height * scale)
    guard pixels.isFinite, pixels > 0, pixels <= 16384, pixels * CGFloat(width) <= 40_000_000 else { throw AgentFault.invalid }
    let visibleEntries = map.entries.filter { frames[$0.id]?.intersects(world) == true }
    let visibleGroups = groups.filter { $0.frame.intersects(world) }
    let visibleSketches = sketches.filter { $0.bounds.intersects(world) }
    let ink = await artwork(store, entries: visibleEntries, cards: cards)
    let view = layer(topology: Topology(map: map, groups: groups), entries: visibleEntries, groups: visibleGroups,
      cards: cards, media: ink, frames: frames, world: world, sketches: visibleSketches)
    let output = ZStack(alignment: .topLeading) {
      CanvasWorldGround(projection: .init(origin: CGPoint(x: -world.minX * scale, y: -world.minY * scale), zoom: scale), prominent: false)
      view.scaleEffect(scale, anchor: .topLeading)
    }.frame(width: CGFloat(width), height: pixels, alignment: .topLeading).clipped()
    let data = try png(output, scale: 1)
    return (data, Int(pixels), visibleGroups.count, visibleEntries.count)
  }

  private static func snapshotFrame(_ entry: MapEntry, card: BoardCard?) -> CGRect {
    var frame = CanvasFootprint.displayed(entry)
    guard let meta = entry.board, meta.role == .table, let card else { return frame }
    let table = BoardTable(BoardWidgetDescriptor.extract(from: card.body).displayMarkdown)
    let rows = table.heights(at: frame.width).reduce(0, +)
    let stamps: CGFloat
    if meta.tags.count > 2 {
      let font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
      var used: CGFloat = 0
      var lines: CGFloat = 1
      for tag in meta.tags {
        let width = (tag.displayName as NSString).size(withAttributes: [.font: font]).width + 16
        if used > 0, used + width > frame.width - 24 {
          lines += 1
          used = 0
        }
        used += width
      }
      stamps = lines * 24
    } else {
      stamps = 0
    }
    let thumbnail: CGFloat = meta.imageAsset == nil ? 0 : 112
    frame.size.height = max(frame.height, rows + BoardTable.chromeHeight + stamps + thumbnail)
    return frame
  }

  static func png(_ view: some View, scale: CGFloat) throws -> Data {
    let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
    renderer.scale = scale
    guard let bitmap = renderer.cgImage else { throw AgentFault.invalid }
    return try encodeOpaque8BitPNG(bitmap)
  }

  /// Flattens wide-gamut 16-bit RGBA snapshots into opaque 8-bit sRGB RGB PNG (~75-80% smaller with identical visual quality).
  static func encodeOpaque8BitPNG(_ source: CGImage) throws -> Data {
    let width = source.width
    let height = source.height
    guard width > 0, height > 0, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { throw AgentFault.invalid }
    context.setFillColor(red: 0.969, green: 0.953, blue: 0.910, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let flattened = context.makeImage() else { throw AgentFault.invalid }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
      throw AgentFault.invalid
    }
    CGImageDestinationAddImage(dest, flattened, nil)
    guard CGImageDestinationFinalize(dest) else { throw AgentFault.invalid }
    return data as Data
  }

  struct Artwork {
    var images: [String: NSImage] = [:]
    var richMedia: [String: BoardMediaPreview] = [:]
  }

  static func artwork(_ store: AtlasStore, entries: [MapEntry], cards: [String: BoardCard], images imageCache: BoardImageCache? = nil) async -> Artwork {
    var result = Artwork()
    let images = imageCache ?? BoardImageCache()
    for entry in entries {
      if let media = entry.board?.media {
        result.richMedia[entry.id] = await BoardMediaPreviewCache.shared.preview(
          .init(workspace: store.directory, descriptor: media), store: store)
      } else if let hash = entry.board?.imageAsset {
        result.images[entry.id] = await images.image(hash: hash, store: store)
      } else if entry.board?.role == .diagram, let card = cards[entry.target] {
        result.images[entry.id] = await BoardDiagramRenderer.shared.image(for: BoardWidgetDescriptor.extract(from: card.body).displayMarkdown)
      }
    }
    return result
  }

  struct Topology {
    let colors: [String: Int]
    let parents: Set<String>
    let links: [(String, String, CanvasEdgeStyle?)]

    @MainActor init(map: AtlasMap, groups: [CanvasRegion]) {
      colors = CanvasRegionChrome.mineralIndices(for: groups)
      parents = Set(map.entries.compactMap { $0.board?.parent })
      let endpoints = Dictionary(map.entries.map { ($0.target, $0) }, uniquingKeysWith: { a, _ in a })
      links = map.edges.compactMap { edge in
        edge.entrances(defaults: endpoints).map { ($0.0.id, $0.1.id, edge.strokeStyle) }
      }
        + map.entries.compactMap { entry in entry.board?.parent.map { ($0, entry.id, nil) } }
    }
  }

  static func layer(topology: Topology, entries: [MapEntry], groups: [CanvasRegion], cards: [String: BoardCard],
                    media: Artwork, frames: [String: CGRect], world: CGRect, expandRegions: Bool = true,
                    sketches: [CanvasSketchElement] = [], navigationLanes: Set<String>? = nil,
                    appearance: AtlasAppearance = .light) -> some View {
    func style(_ id: String?) -> AtlasPalette.RegionStyle { AtlasPalette.regionStyles[id.flatMap { topology.colors[$0] } ?? 0] }
    return ZStack(alignment: .topLeading) {
      ForEach(groups) { region in
        // Export the complete contents even when the interactive group is folded.
        let open = expandRegions ? expanded(region) : region
        let size = CanvasRegionChrome.displaySize(open, zoom: 1)
        CanvasRegionChrome(region: open, size: size, selected: false, accepting: false, canAccept: false,
          externalEdges: 0, interactive: false, designBoard: true, select: {}, track: { _ in }, finish: { _ in },
          toggle: {}, edit: {}, mineral: style(open.id))
          .position(x: open.frame.minX + size.width / 2 - world.minX, y: open.frame.minY + size.height / 2 - world.minY)
      }
      Canvas { context, _ in
        context.translateBy(x: -world.minX, y: -world.minY)
        if let lanes = navigationLanes {
          for entry in entries {
            guard let meta = entry.board, let parent = meta.parent,
                  let a = frames[parent], let b = frames[entry.id] else { continue }
            let (path, start) = BoardBranchGeometry.path(from: a, to: b, zoom: 1,
              lane: entry.regionID.map(lanes.contains) == true,
              figure: meta.presentation == .standard || meta.presentation == .imageCard)
            let ink = style(entry.regionID).stroke
            let pin = Path(ellipseIn: CGRect(x: start.x - 2.3, y: start.y - 2.3, width: 4.6, height: 4.6))
            context.stroke(path, with: .color(ink.opacity(0.56)), style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
            context.fill(pin, with: .color(AtlasPalette.paper))
            context.stroke(pin, with: .color(ink), lineWidth: 1)
          }
          return
        }
        for (from, to, style) in topology.links {
          guard let a = frames[from], let b = frames[to] else { continue }
          var path = Path()
          if style == nil && b.minY >= a.maxY && abs(a.minX - b.minX) < 20 {
            let x = min(a.minX, b.minX) - 8
            path.move(to: CGPoint(x: a.minX, y: a.midY))
            path.addLines([CGPoint(x: x, y: a.midY), CGPoint(x: x, y: b.midY), CGPoint(x: b.minX, y: b.midY)])
          } else {
            let start = CGPoint(x: a.midX < b.midX ? a.maxX : a.minX, y: a.midY)
            let end = CGPoint(x: a.midX < b.midX ? b.minX : b.maxX, y: b.midY)
            let middle = (start.x + end.x) / 2
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
          }
          guard path.boundingRect.insetBy(dx: -8, dy: -8).intersects(world) else { continue }
          let ink = style?.ink.color ?? AtlasPalette.umber.opacity(0.55)
          context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: style?.dashed == true ? [6, 4] : []))
          if let style, style.direction != .none {
            let forward = a.midX < b.midX
            var heads = Path()
            heads.addEdgeArrow(at: CGPoint(x: forward ? b.minX : b.maxX, y: b.midY), towardRight: forward)
            if style.direction == .both {
              heads.addEdgeArrow(at: CGPoint(x: forward ? a.maxX : a.minX, y: a.midY), towardRight: !forward)
            }
            context.stroke(heads, with: .color(ink), lineWidth: 1.5)
          }
        }
      }
      ForEach(entries) { entry in
        let box = frames[entry.id]!
        Group {
          if let descriptor = entry.board?.media {
            BoardMediaCardFace(descriptor: descriptor, title: cards[entry.target]?.title ?? descriptor.displayTitle,
              preview: media.richMedia[entry.id])
          } else if let meta = entry.board, let card = cards[entry.target] {
            BoardPaperCard(card: card, meta: meta, mineral: style(entry.regionID),
              level: BoardPaperLevel(meta: meta, hasChildren: topology.parents.contains(entry.id)), lifted: false, selected: false,
              image: meta.imageAsset == nil ? nil : media.images[entry.id],
              diagram: meta.role == .diagram && meta.imageAsset == nil ? media.images[entry.id] : nil,
              outlineAction: nil, openSource: nil, foldedCount: 0, toggleFold: nil)
          } else {
            let text = cards[entry.target]
            VStack(alignment: .leading) {
              Text(text?.title ?? AtlasL10n.Canvas.材料).font(.headline)
              Text(BoardWidgetDescriptor.extract(from: text?.body ?? "").displayMarkdown).font(.body)
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
              .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 8)).clipped()
          }
        }.frame(width: box.width, height: box.height)
          .position(x: box.midX - world.minX, y: box.midY - world.minY)
      }
      if !sketches.isEmpty {
        Canvas { context, _ in
          context.translateBy(x: -world.minX, y: -world.minY)
          for element in sketches where element.bounds.intersects(world) {
            CanvasSketchPathCache.draw(element, in: &context, cached: true)
          }
        }.allowsHitTesting(false)
      }
    }.frame(width: world.width, height: world.height, alignment: .topLeading)
      .clipped()
      .environment(\.colorScheme, appearance.colorScheme)
  }

  private static func expanded(_ region: CanvasRegion) -> CanvasRegion {
    var region = region
    region.collapsed = false
    return region
  }
}
