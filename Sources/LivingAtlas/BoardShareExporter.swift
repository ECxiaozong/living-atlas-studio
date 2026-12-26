import AppKit
import AtlasCore
import SwiftUI

/// Pages own placements, not rectangular crops. Even overlapping placements on opposite
/// sides of a split are drawn only on the page that owns them.
struct BoardSharePlan {
  struct Tile {
    let entries: [MapEntry]
    let world: CGRect
  }
  struct Section: Identifiable {
    let id, title: String
    let bounds: CGRect
    let tiles: [Tile]
    let mineral: Int
    var count: Int { tiles.reduce(0) { $0 + $1.entries.count } }
  }
  let title: String
  let sections: [Section]
  let map: AtlasMap
  let regions: [CanvasRegion]
  let cards: [String: BoardCard]
  let topology: BoardSnapshotRenderer.Topology
  let frames: [String: CGRect]
  let printFrames: [String: CGRect]
  let sketches: [CanvasSketchElement]

  @MainActor init(store: AtlasStore) throws {
    title = try store.canvasViews().first { $0.id == store.canvasID }?.title ?? AtlasL10n.Navigation.画布
    (map, regions, cards) = try store.boardSnapshotScene(fullText: true)
    sketches = (try? store.canvasSketches()) ?? []
    let boxes = Dictionary(uniqueKeysWithValues: map.entries.map { ($0.id, CanvasFootprint.displayed($0)) })
    frames = boxes
    let text = cards
    let printed = Dictionary(uniqueKeysWithValues: map.entries.map { entry in
      (entry.id, Self.printFrame(entry, frame: boxes[entry.id]!, card: text[entry.target]))
    })
    printFrames = printed
    topology = .init(map: map, groups: regions)
    let colors = topology.colors
    let ids = Set(regions.map(\.id))
    let loose = "share.ungrouped"
    let members = Dictionary(grouping: map.entries) { e in e.regionID.flatMap { ids.contains($0) ? $0 : nil } ?? loose }
    var ordered = regions.sorted { ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id) }
      .compactMap { region -> Section? in
        guard let entries = members[region.id] else { return nil }
        let tiles = Self.split(entries, printed)
        return Section(id: region.id, title: region.title, bounds: entries.reduce(region.frame) { $0.union(boxes[$1.id]!) }, tiles: tiles,
          mineral: colors[region.id] ?? 0)
      }
    if let entries = members[loose] {
      let tiles = Self.split(entries, printed)
      ordered.append(.init(id: loose, title: AtlasL10n.Share.other, bounds: entries.reduce(.null) { $0.union(boxes[$1.id]!) },
        tiles: tiles, mineral: 0))
    }
    sections = ordered
  }

  func lectureStops(store: AtlasStore, regionIDs: Set<String>, cardIDs: Set<String>,
                    entireBoard: Bool) throws -> [(BoardTourStop, CGRect)] {
    let route = try store.boardTourRoute() ?? .byRegion(regions, entries: map.entries) { cards[$0.target]?.title ?? $0.id }
    let tree = CanvasRegionTree(regions)
    return route.stops.compactMap { stop in
      switch stop.targetKind {
      case .region(let key): guard regionIDs.contains(key) else { return nil }
      case .card(let id): guard cardIDs.contains(id) else { return nil }
      case .viewport: guard entireBoard else { return nil }
      }
      guard let bounds = stop.targetKind.bounds(regions: tree.regions, cardFrame: { frames[$0] }) else { return nil }
      return (stop, bounds)
    }
  }

  func exportSketches(in groups: [Section]) -> [CanvasSketchElement] {
    if groups.count == sections.count { return sketches }
    return sketches.filter { mark in groups.contains { $0.bounds.intersects(mark.bounds) } }
  }

  // Reflow ordinary reading cards and unusually large frames at reading size.
  // Keep original world geometry for the HTML, overview and viewport snapshot.
  static func printFrame(_ entry: MapEntry, frame: CGRect, card: BoardCard?) -> CGRect {
    guard let card, entry.board == nil || frame.width > 1900 || frame.height > 1400 else { return frame }
    var width = min(1800, max(286, frame.width))
    func readingHeight(_ width: CGFloat) -> CGFloat {
      let measure = { (string: String, font: NSFont) in
        (string as NSString).boundingRect(with: CGSize(width: width - 42, height: .greatestFiniteMagnitude),
          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
      }
      return ceil(56 + measure(card.title, .boldSystemFont(ofSize: 17)) * 1.22 +
        measure(card.body, .systemFont(ofSize: 15)) * 1.22)
    }
    let height: CGFloat
    switch entry.board?.role {
    case .media:
      if let size = entry.board?.media?.preferredSize { return CGRect(origin: frame.origin, size: size) }
      height = min(1300, frame.height)
    case .image, .diagram:
      let ratio = min(1, 1800 / frame.width, 1300 / frame.height)
      width = max(286, frame.width * ratio)
      height = max(160, frame.height * ratio)
    case .table:
      let table = BoardTable(card.body)
      width = min(1800, max(460, table.width))
      height = BoardTable.chromeHeight + table.heights(at: width).reduce(0,+)
    default:
      if readingHeight(width) > 1300 { width = max(width, 1120) }
      if readingHeight(width) > 1300 { width = 1800 }
      height = max(min(450, frame.height), readingHeight(width))
    }
    return CGRect(origin: frame.origin, size: CGSize(width: ceil(width), height: ceil(height)))
  }

  static func split(_ entries: [MapEntry], _ boxes: [String: CGRect]) -> [Tile] {
    guard !entries.isEmpty else { return [] }
    let area = entries.reduce(CGRect.null) { $0.union(boxes[$1.id]!) }
    if entries.count <= 12 && area.width <= 1900 && area.height <= 1400 {
      let overlap = entries.enumerated().contains { i, entry in
        entries.dropFirst(i + 1).contains { other in !boxes[entry.id]!.intersection(boxes[other.id]!).isEmpty }
      }
      if !overlap { return [Tile(entries: entries, world: area)] }
    }
    if entries.count == 1 { return [Tile(entries: entries, world: area)] }
    // Evaluate both axes. Prefer two finished leaves, then a whitespace gutter,
    // then a balanced card count. Prefix/suffix bounds keep the scan linear.
    let preferredX = area.width / 1900 > area.height / 1400
    var best: (CGFloat, Int, Int, Int)?
    var left: ArraySlice<MapEntry> = [], right: ArraySlice<MapEntry> = []
    for alongX in [preferredX, !preferredX] {
      let ordered = entries.sorted { a, b in
        let x = boxes[a.id]!, y = boxes[b.id]!
        if alongX { return (x.midX, x.minY, a.id) < (y.midX, y.minY, b.id) }
        return (x.midY, x.minX, a.id) < (y.midY, y.minX, b.id)
      }
      var suffix = ordered.map { boxes[$0.id]! }
      for i in (0..<ordered.count - 1).reversed() { suffix[i] = suffix[i].union(suffix[i + 1]) }
      var prefix = CGRect.null
      for i in 1..<ordered.count {
        prefix = prefix.union(boxes[ordered[i - 1].id]!)
        let next = suffix[i], remaining = ordered.count - i
        func estimate(_ box: CGRect, _ count: Int) -> CGFloat {
          if count == 1 { return 1 }
          return max(CGFloat((count + 11) / 12), ceil(box.width / 1900), ceil(box.height / 1400))
        }
        let gap = alongX ? next.minX - prefix.maxX : next.minY - prefix.maxY
        let score = (estimate(prefix, i) + estimate(next, remaining), gap >= 0 ? 0 : 1,
                     abs(i - remaining), alongX == preferredX ? 0 : 1)
        if best == nil || score < best! {
          best = score
          left = ordered[..<i]
          right = ordered[i...]
        }
      }
    }
    return split(Array(left), boxes) + split(Array(right), boxes)
  }

  static func filename(_ name: String) -> String {
    let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
      .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    var result = ""
    for character in clean {
      if result.utf8.count + String(character).utf8.count > 185 { break }
      result.append(character)
    }
    return result.isEmpty ? AtlasL10n.Navigation.画布 : result
  }

  struct Page {
    let section: Section?
    let tile: Tile?
    let number, part, parts: Int
    var name: String {
      let base = String(format: "%02d-", number) + BoardSharePlan.filename(section?.title ?? AtlasL10n.Share.overview)
      return parts > 1 ? "\(base)（\(part)-\(parts)）" : base
    }
  }

  func pages(_ selected: Set<String>) -> [Page] {
    var pages = [Page(section: nil, tile: nil, number: 0, part: 1, parts: 1)]
    for (index, section) in sections.filter({ selected.contains($0.id) }).enumerated() {
      for (part, tile) in section.tiles.enumerated() {
        pages.append(Page(section: section, tile: tile, number: index + 1, part: part + 1, parts: section.tiles.count))
      }
    }
    return pages
  }
}

@MainActor struct BoardShareExporter {
  let store: AtlasStore
  let plan: BoardSharePlan

  init(_ store: AtlasStore) throws {
    self.store = store
    plan = try BoardSharePlan(store: store)
  }

  static func export(_ store: AtlasStore, format: String, to file: URL) async throws -> Int {
    let exporter = try Self(store), all = Set(exporter.plan.sections.map(\.id))
    switch format {
    case "atlas": try await exporter.album(to: file, selected: all)
    case "pdf": try await exporter.pdf(to: file, selected: all)
    case "html": try await exporter.html(to: file, selected: all); return 1
    case "markdown": _ = try exporter.markdown(to: file, selected: all); return 1
    case "all": try await exporter.allFormats(to: file, selected: all, asZip: false); return 4
    case "all-zip": try await exporter.allFormats(to: file, selected: all, asZip: true); return 4
    default: throw AtlasStoreError.invalid(AtlasL10n.Share.failed)
    }
    return exporter.plan.pages(all).count
  }

  private func content(_ page: BoardSharePlan.Page, index: Int, total: Int,
                       selected: Set<String>) async throws -> some View {
    let tile = page.tile
    let world = tile?.world.integral.insetBy(dx: -26, dy: -26) ?? .zero
    let width = max(620, tile == nil ? 1024 : world.width)
    let height = tile == nil ? min(1400, max(410, CGFloat(selected.count) * 44 + 50)) : max(170, world.height)
    try validate(CGSize(width: width, height: height + 106), scale: 2)
    let media = await BoardSnapshotRenderer.artwork(store, entries: tile?.entries ?? [], cards: plan.cards)
    return VStack(spacing: 0) {
      HStack(spacing: 17) {
        Text(String(format: "%02d", page.number)).font(.custom("Georgia-Italic", size: 37)).foregroundStyle(AtlasPalette.gold)
        VStack(alignment: .leading, spacing: 4) {
          Text(page.section == nil ? AtlasL10n.Share.overview : plan.title)
            .font(.system(size: 12, weight: .medium)).foregroundStyle(AtlasPalette.cream)
          Text(page.section?.title ?? plan.title).font(AtlasTypeface.reading.font(25).weight(.semibold))
        }
        Spacer()
        if page.parts > 1 { Text(AtlasL10n.Share.page(page.part, page.parts)).font(.headline) }
        AtlasArt.compass.resizable().scaledToFit().frame(width: 38, height: 38)
      }.padding(.horizontal, 26).frame(width: width, height: 78)
        .foregroundStyle(AtlasPalette.paper).background(alignment: .trailing) {
          AtlasArt.topMountains.resizable().scaledToFill().frame(width: width * 0.52, height: 78)
            .clipped().opacity(0.22).allowsHitTesting(false)
        }.background(AtlasPalette.navy)
      ZStack {
        CanvasWorldGround(projection: .init(origin: .zero, zoom: 1), prominent: false)
        if let tile {
          let frames = Dictionary(uniqueKeysWithValues: tile.entries.map { ($0.id, plan.printFrames[$0.id]!) })
          BoardSnapshotRenderer.layer(topology: plan.topology, entries: tile.entries, groups: [], cards: plan.cards,
            media: media, frames: frames, world: world, sketches: plan.sketches)
        } else {
          overview(plan.sections.filter { selected.contains($0.id) })
        }
      }.frame(width: width, height: height)
      HStack {
        Text("Living Atlas").font(.custom("Georgia-Italic", size: 13))
        Spacer()
        Text(AtlasL10n.Share.page(index + 1, total))
      }.font(.caption).padding(.horizontal, 22).frame(width: width, height: 28)
        .foregroundStyle(AtlasPalette.umber).background(AtlasPalette.paperHeader)
    }.environment(\.colorScheme, .light)
  }

  private func overview(_ groups: [BoardSharePlan.Section]) -> some View {
    let sketches = plan.exportSketches(in: groups)
    let world = (groups.map(\.bounds) + sketches.map(\.bounds)).reduce(CGRect.null) { $0.union($1) }
    return HStack(spacing: 26) {
      GeometryReader { geo in
        let scale = min(geo.size.width / max(1, world.width), geo.size.height / max(1, world.height))
        ForEach(Array(groups.enumerated()), id: \.element.id) { i, group in
          let box = group.bounds
          let ink = AtlasPalette.regionStyles[group.mineral]
          ZStack {
            RoundedRectangle(cornerRadius: 9).fill(ink.badgeBg)
              .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(ink.stroke, lineWidth: 1.5) }
            Canvas { context, _ in
              for tile in group.tiles {
                for entry in tile.entries {
                  guard let f = plan.frames[entry.id] else { continue }
                  let r = CGRect(x: (f.minX - box.minX) * scale, y: (f.minY - box.minY) * scale,
                    width: f.width * scale, height: f.height * scale)
                  context.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(ink.fill.opacity(0.45)))
                }
              }
            }.clipped()
            Text(String(format: "%02d", i + 1)).font(.system(size: 14, weight: .bold, design: .rounded))
              .fixedSize().padding(5).background(ink.badgeInk, in: RoundedRectangle(cornerRadius: 5)).foregroundStyle(.white)
          }.frame(width: max(1, box.width * scale), height: max(1, box.height * scale))
            .position(x: (box.midX - world.midX) * scale + geo.size.width / 2,
                      y: (box.midY - world.midY) * scale + geo.size.height / 2)
        }
        if !sketches.isEmpty {
          Canvas { context, _ in
            context.translateBy(x: geo.size.width / 2 - world.midX * scale, y: geo.size.height / 2 - world.midY * scale)
            context.scaleBy(x: scale, y: scale)
            for mark in sketches { CanvasSketchPathCache.draw(mark, in: &context) }
          }
        }
      }.padding(16)
      if !groups.isEmpty && groups.count <= 30 {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(groups.enumerated()), id: \.element.id) { i, group in
            HStack {
              Text(String(format: "%02d", i + 1)).font(.custom("Georgia-Italic", size: 20))
                .foregroundStyle(AtlasPalette.regionStyles[group.mineral].stroke)
              Text(group.title).font(AtlasTypeface.reading.font(16)).lineLimit(2)
              Spacer()
              Text(AtlasL10n.Share.cards(group.count)).font(.caption).foregroundStyle(AtlasPalette.umber)
            }.frame(height: 43)
            Divider()
          }
        }.frame(width: 290).padding(.horizontal, 18).background(AtlasPalette.paper.opacity(0.90))
      }
    }.padding(24)
  }

  private func validate(_ size: CGSize, scale: CGFloat) throws {
    let w = size.width * scale, h = size.height * scale
    guard w.isFinite, h.isFinite, w > 0, h > 0, max(w,h) < 10000, w*h <= 40_000_000
    else { throw AtlasStoreError.invalid(AtlasL10n.Share.oversize) }
  }

  func album(to destination: URL, selected: Set<String>) async throws {
    let fs = FileManager.default
    let staging = destination.deletingLastPathComponent().appendingPathComponent(".atlas-" + UUID().uuidString)
    try fs.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? fs.removeItem(at: staging) }
    let pages = plan.pages(selected)
    for (i, page) in pages.enumerated() {
      try Task.checkCancellation()
      let view = try await content(page, index: i, total: pages.count, selected: selected)
      try autoreleasepool {
        try BoardSnapshotRenderer.png(view, scale: 2).write(to: staging.appendingPathComponent(page.name + ".png"))
      }
      await Task.yield()
    }
    try fs.moveItem(at: staging, to: destination)
  }

  func pdf(to file: URL, selected: Set<String>) async throws {
    let staging = file.deletingLastPathComponent().appendingPathComponent(".atlas-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: staging) }
    guard let context = CGContext(staging as CFURL, mediaBox: nil, nil)
      else { throw AtlasStoreError.invalid(AtlasL10n.Share.failed) }
    let pages = plan.pages(selected)
    for (i, page) in pages.enumerated() {
      try Task.checkCancellation()
      let view = try await content(page, index: i, total: pages.count, selected: selected)
      autoreleasepool {
        ImageRenderer(content: view).render(rasterizationScale: 2) { size, draw in
          var box = CGRect(origin: .zero, size: size)
          context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
          draw(context)
          context.endPDFPage()
        }
      }
      await Task.yield()
    }
    context.closePDF()
    guard Darwin.rename(staging.path, file.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
  }

  func single(selected: Set<String>, viewport: CGRect, zoom: CGFloat) async throws -> Data {
    let tree = CanvasRegionTree(plan.regions)
    let chosenRegions = plan.regions.filter { tree.belongsToSelection($0.id, selected: selected) }
    let inViewport = chosenRegions.isEmpty
    let entries = plan.map.entries.filter { entry in
      if inViewport {
        return tree.collapsedOwner(of: entry.regionID) == nil && plan.frames[entry.id]!.intersects(viewport)
      }
      return tree.belongsToSelection(entry.regionID, selected: selected)
    }
    let regions = inViewport ? plan.regions.filter { !tree.hides($0) && $0.frame.intersects(viewport) } : chosenRegions
    let extent = regions.map(\.frame).reduce(CGRect.null) { $0.union($1) }
    let world = inViewport ? viewport : entries.reduce(extent) { $0.union(plan.frames[$1.id]!) }.insetBy(dx: -24, dy: -24)
    let scale = inViewport ? zoom : 1
    let size = CGSize(width: ceil(world.width * scale), height: ceil(world.height * scale))
    try validate(size, scale: 2)
    let frames = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, plan.frames[$0.id]!) })
    let media = await BoardSnapshotRenderer.artwork(store, entries: entries, cards: plan.cards)
    let view = ZStack(alignment: .topLeading) {
      CanvasWorldGround(projection: .init(origin: .init(x: -world.minX * scale, y: -world.minY * scale), zoom: scale), prominent: false)
      BoardSnapshotRenderer.layer(topology: plan.topology, entries: entries, groups: regions, cards: plan.cards, media: media,
        frames: frames, world: world, expandRegions: !inViewport, sketches: plan.sketches).scaleEffect(scale, anchor: .topLeading)
    }.frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
    return try BoardSnapshotRenderer.png(view, scale: 2)
  }

  func copy(selected: Set<String>, viewport: CGRect, zoom: CGFloat, to board: NSPasteboard = .general) async throws {
    let data = try await single(selected: selected, viewport: viewport, zoom: zoom)
    board.clearContents()
    guard board.setData(data, forType: .png) else { throw AtlasStoreError.invalid(AtlasL10n.Share.failed) }
  }

  @discardableResult
  func markdown(to file: URL, selected: Set<String>, actionItemsOnly: Bool = false) throws -> BoardMarkdownSpecResult {
    try BoardMarkdownSpecExporter.export(store: store, to: file, selectedRegionIDs: selected, actionItemsOnly: actionItemsOnly)
  }

  @discardableResult
  func markdownPackage(to folder: URL, selected: Set<String>, actionItemsOnly: Bool = false) throws -> BoardMarkdownSpecResult {
    try BoardMarkdownSpecExporter.exportPackage(store: store, to: folder, selectedRegionIDs: selected, actionItemsOnly: actionItemsOnly)
  }

  /// Export every board format (Markdown + assets, interactive HTML, PNG album, and PDF booklet)
  /// into a single clean directory or a Finder-compatible UTF-8 `.zip` archive.
  func allFormats(to destination: URL, selected: Set<String>, asZip: Bool) async throws {
    let fs = FileManager.default
    let parent = destination.deletingLastPathComponent()
    try fs.createDirectory(at: parent, withIntermediateDirectories: true)
    let staging = parent.appendingPathComponent(".atlas-all-" + UUID().uuidString, isDirectory: true)
    try fs.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? fs.removeItem(at: staging) }

    let baseName = BoardSharePlan.filename(
      asZip ? destination.deletingPathExtension().lastPathComponent : destination.lastPathComponent
    )
    let packageRoot = staging.appendingPathComponent(baseName, isDirectory: true)
    try fs.createDirectory(at: packageRoot, withIntermediateDirectories: true)

    try Task.checkCancellation()
    _ = try markdownPackage(to: packageRoot.appendingPathComponent("Markdown", isDirectory: true), selected: selected)
    try Task.checkCancellation()
    try await html(to: packageRoot.appendingPathComponent(baseName + ".html"), selected: selected)
    try Task.checkCancellation()
    try await album(to: packageRoot.appendingPathComponent("PNG图集", isDirectory: true), selected: selected)
    try Task.checkCancellation()
    try await pdf(to: packageRoot.appendingPathComponent(baseName + ".pdf"), selected: selected)

    if asZip {
      let stagedZip = staging.appendingPathComponent(baseName + ".zip")
      try await Task.detached(priority: .userInitiated) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", packageRoot.path, stagedZip.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
          throw AtlasStoreError.invalid("ZIP archive creation failed (\(process.terminationStatus))")
        }
      }.value
      if fs.fileExists(atPath: destination.path) { try fs.removeItem(at: destination) }
      try fs.moveItem(at: stagedZip, to: destination)
    } else {
      if fs.fileExists(atPath: destination.path) { try fs.removeItem(at: destination) }
      try fs.moveItem(at: packageRoot, to: destination)
    }
  }

  @discardableResult
  func copyMarkdown(selected: Set<String>, actionItemsOnly: Bool = false, to board: NSPasteboard = .general) throws -> BoardMarkdownSpecResult {
    let result = try BoardMarkdownSpecExporter.render(store: store, selectedRegionIDs: selected, actionItemsOnly: actionItemsOnly)
    board.clearContents()
    guard board.setString(result.markdown, forType: .string) else { throw AtlasStoreError.invalid(AtlasL10n.Share.failed) }
    return result
  }
}
