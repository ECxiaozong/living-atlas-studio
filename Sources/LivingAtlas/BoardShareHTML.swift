import AppKit
import AtlasCore
import AtlasIPC
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension BoardShareExporter {
  private func escape(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
  }

  /// Compresses large opaque raster images to high-quality JPEG (max 1600px, q=0.85) so multi-image HTML stays ~2-3 MB.
  private func imageTag(_ asset: BoardImage, alt: String) throws -> String {
    let portable: (String, Data)
    if asset.mime == "image/svg+xml" || asset.mime == "image/gif" {
      portable = (asset.mime, asset.bytes)
    } else if let compressed = Self.compressImageForHTML(asset.bytes, mime: asset.mime) {
      portable = compressed
    } else if ["image/png", "image/jpeg", "image/webp"].contains(asset.mime) {
      portable = (asset.mime, asset.bytes)
    } else {
      guard let bitmap = NSBitmapImageRep(data: asset.bytes),
        let png = bitmap.representation(using: .png, properties: [:])
      else { throw AtlasStoreError.invalid(AtlasL10n.Share.failed) }
      portable = ("image/png", png)
    }
    return "<img alt=\"\(escape(alt))\" src=\"data:\(portable.0);base64,\(portable.1.base64EncodedString())\">"
  }

  private static func compressImageForHTML(_ data: Data, mime: String) -> (String, Data)? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
      let raw = CGImageSourceCreateImageAtIndex(src, 0, nil)
    else { return nil }

    let maxSide = 1600
    let w = raw.width, h = raw.height
    let needsResize = max(w, h) > maxSide
    let isLarge = data.count > 90_000
    guard needsResize || isLarge || (mime != "image/png" && mime != "image/jpeg" && mime != "image/webp") else {
      return (mime, data)
    }

    let scale = needsResize ? Double(maxSide) / Double(max(w, h)) : 1.0
    let targetW = max(1, Int(round(Double(w) * scale)))
    let targetH = max(1, Int(round(Double(h) * scale)))
    let hasTransparency = imageHasMeaningfulTransparency(raw)

    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let bitmapInfo = hasTransparency
      ? CGImageAlphaInfo.premultipliedLast.rawValue
      : CGImageAlphaInfo.noneSkipLast.rawValue
    guard let ctx = CGContext(
      data: nil, width: targetW, height: targetH, bitsPerComponent: 8, bytesPerRow: 0,
      space: srgb, bitmapInfo: bitmapInfo
    ) else { return nil }
    ctx.interpolationQuality = .high
    if !hasTransparency {
      ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
      ctx.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))
    }
    ctx.draw(raw, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
    guard let outputImage = ctx.makeImage() else { return nil }

    let out = NSMutableData()
    let targetType: UTType = hasTransparency ? .png : .jpeg
    let targetMime = hasTransparency ? "image/png" : "image/jpeg"
    guard let dest = CGImageDestinationCreateWithData(out, targetType.identifier as CFString, 1, nil) else {
      return nil
    }
    let options: CFDictionary? = hasTransparency ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary
    CGImageDestinationAddImage(dest, outputImage, options)
    guard CGImageDestinationFinalize(dest) else { return nil }
    let encoded = out as Data
    // Keep original if compression did not reduce size and format is already web-safe
    if encoded.count >= data.count && !needsResize && (mime == "image/png" || mime == "image/jpeg" || mime == "image/webp") {
      return (mime, data)
    }
    return (targetMime, encoded)
  }

  private static func imageHasMeaningfulTransparency(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast:
      return false
    default:
      break
    }
    // Sample onto a small 32x32 alpha buffer to detect opaque PNGs exported with an unused alpha channel.
    let sampleSize = 32
    var bytes = [UInt8](repeating: 255, count: sampleSize * sampleSize)
    guard let ctx = CGContext(
      data: &bytes, width: sampleSize, height: sampleSize, bitsPerComponent: 8, bytesPerRow: sampleSize,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
    ) else { return true }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
    return bytes.contains { $0 < 250 }
  }

  private func tagColorHex(_ tag: BoardTag) -> String {
    switch tag.name {
    case "风险", "P0": return "#9A382B"
    case "联动": return "#286B70"
    default: break
    }
    switch tag.color {
    case .terracotta: return "#A6463A"
    case .sage: return "#3B6E5C"
    case .ochre: return "#8B6328"
    case .slate: return "#2B4F68"
    case .plum: return "#6A5478"
    }
  }

  private func cardClasses(for entry: MapEntry) -> String {
    guard let meta = entry.board else { return "card-leaf" }
    var classes: [String] = []
    let level = BoardPaperLevel(meta: meta, hasChildren: plan.topology.parents.contains(entry.id))
    switch level {
    case .root: classes.append("card-root")
    case .branch: classes.append("card-branch")
    case .sticky: classes.append(meta.bookmarkURL != nil ? "card-bookmark" : "card-note")
    case .leaf: classes.append("card-leaf")
    }
    if meta.role == .table { classes.append("card-table") }
    if meta.imageAsset != nil { classes.append("card-image") }
    if meta.role == .diagram { classes.append("card-diagram") }
    return classes.joined(separator: " ")
  }

  private func material(_ entry: MapEntry, card: BoardCard) async throws -> String {
    let markdown = BoardWidgetDescriptor.extract(from: card.body).displayMarkdown
    if entry.board?.imageAsset != nil {
      let caption = markdown.isEmpty ? "" : "<p class=\"caption\">\(BoardInlineMarkdown.html(markdown))</p>"
      return try imageTag(store.readBoardImage(placement: entry.id), alt: card.title) + caption
    }
    if entry.board?.role == .diagram, let svg = await BoardDiagramRenderer.shared.svg(for: markdown) {
      return "<img class=\"diagram\" alt=\"\(escape(card.title))\" src=\"data:image/svg+xml;base64,\(svg.base64EncodedString())\">"
    }
    if entry.board?.role == .table {
      return "<div class=\"table-wrap\"><table>" + BoardTable(markdown).rows.enumerated().map { i, row in
        let tag = i == 0 ? "th" : "td"
        return "<tr>" + row.map { "<\(tag)>\(BoardInlineMarkdown.html($0))</\(tag)>" }.joined() + "</tr>"
      }.joined() + "</table></div>"
    }
    let matches = markdown.matches(of: BoardMarkdownMedia.image)
    if !matches.isEmpty,
      let source = try? store.boardSource(id: entry.board?.documentID ?? entry.target, version: entry.board?.versionID) {
      var html = "", start = markdown.startIndex
      for match in matches {
        html += BoardInlineMarkdown.html(String(markdown[start..<match.range.lowerBound]))
        if let ref = match.2 ?? match.3, let hash = source.images[String(ref)] {
          html += try imageTag(store.readBoardImage(hash: hash, documentVersion: source.version), alt: String(match.1))
        } else { html += escape(String(match.0)) }
        start = match.range.upperBound
      }
      return "<p>" + html + BoardInlineMarkdown.html(String(markdown[start...])) + "</p>"
    }
    if let url = entry.board?.bookmarkURL {
      let body = markdown.isEmpty ? "" : "<p>" + BoardInlineMarkdown.html(markdown) + "</p>"
      return body + "<a class=\"bookmark-url\" href=\"\(escape(url.absoluteString))\" target=\"_blank\" rel=\"noopener noreferrer\">\(escape(url.absoluteString))</a>"
    }
    let reading = BoardReadingText(title: card.title, body: markdown)
    return reading.summary.isEmpty ? "" : "<p>" + BoardInlineMarkdown.html(reading.summary) + "</p>"
  }

  private func linkSVGPath(from l: CGRect, to r: CGRect, style: CanvasEdgeStyle?, offsetX: CGFloat, offsetY: CGFloat) -> String {
    func fmt(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }
    let paint = style.map { " stroke=\"\($0.ink.hex)\"" } ?? ""
    let dash = style?.dashed == true ? " stroke-dasharray=\"6 4\"" : ""

    // 1. Vertical same-column parent-child trunk line (matches BoardSnapshotRenderer & App canvas)
    if style == nil && r.minY >= l.maxY && abs(l.minX - r.minX) < 24 {
      let x = min(l.minX, r.minX) - 9 + offsetX
      let x1 = l.minX + offsetX, y1 = l.midY + offsetY
      let x2 = r.minX + offsetX, y2 = r.midY + offsetY
      let rad: CGFloat = min(6, abs(y2 - y1) * 0.25)
      return "<path class=\"trunk\" d=\"M\(fmt(x1)) \(fmt(y1)) L\(fmt(x + rad)) \(fmt(y1)) Q\(fmt(x)) \(fmt(y1)) \(fmt(x)) \(fmt(y1 + rad)) L\(fmt(x)) \(fmt(y2 - rad)) Q\(fmt(x)) \(fmt(y2)) \(fmt(x + rad)) \(fmt(y2)) L\(fmt(x2)) \(fmt(y2))\"/>"
    }

    // 2. Stacked vertical relation (overlapping X spans) -> bottom-center to top-center curve
    let horizontalOverlap = min(l.maxX, r.maxX) - max(l.minX, r.minX)
    if horizontalOverlap > min(l.width, r.width) * 0.35 && (r.minY >= l.maxY - 4 || l.minY >= r.maxY - 4) {
      let down = l.midY <= r.midY
      let sx = l.midX + offsetX, sy = (down ? l.maxY : l.minY) + offsetY
      let ex = r.midX + offsetX, ey = (down ? r.minY : r.maxY) + offsetY
      let my = (sy + ey) * 0.5
      var heads = ""
      func vArrow(_ px: CGFloat, _ py: CGFloat, _ sign: CGFloat) -> String {
        "<path\(paint) d=\"M\(fmt(px - 4)) \(fmt(py + sign * 8))L\(fmt(px)) \(fmt(py))L\(fmt(px + 4)) \(fmt(py + sign * 8))\"/>"
      }
      if let style, style.direction != .none {
        heads += vArrow(ex, ey, down ? -1 : 1)
        if style.direction == .both { heads += vArrow(sx, sy, down ? 1 : -1) }
      }
      return heads + "<path\(paint)\(dash) d=\"M\(fmt(sx)) \(fmt(sy)) C\(fmt(sx)) \(fmt(my)),\(fmt(ex)) \(fmt(my)),\(fmt(ex)) \(fmt(ey))\"/>"
    }

    // 3. Horizontal left-to-right or right-to-left calligraphic curve
    let forward = l.midX <= r.midX
    let x = (forward ? l.maxX : l.minX) + offsetX, y = l.midY + offsetY
    let u = (forward ? r.minX : r.maxX) + offsetX, v = r.midY + offsetY
    var heads = ""
    func arrow(_ px: CGFloat, _ py: CGFloat, _ sign: CGFloat) -> String {
      "<path\(paint) d=\"M\(fmt(px + sign * 8)) \(fmt(py - 4))L\(fmt(px)) \(fmt(py))L\(fmt(px + sign * 8)) \(fmt(py + 4))\"/>"
    }
    if let style, style.direction != .none {
      heads += arrow(u, v, forward ? -1 : 1)
      if style.direction == .both { heads += arrow(x, y, forward ? 1 : -1) }
    }
    let midX = (x + u) * 0.5
    return heads + "<path\(paint)\(dash) d=\"M\(fmt(x)) \(fmt(y)) C\(fmt(midX)) \(fmt(y)),\(fmt(midX)) \(fmt(v)),\(fmt(u)) \(fmt(v))\"/>"
  }

  func html(to file: URL, selected: Set<String>) async throws {
    func resource(_ name: String, _ ext: String) throws -> String {
      guard let url = Bundle.module.url(forResource: name, withExtension: ext) else {
        throw AtlasStoreError.invalid(AtlasL10n.Share.failed)
      }
      return try String(contentsOf: url, encoding: .utf8)
    }
    let groups = plan.sections.filter { selected.contains($0.id) }
    let sketches = plan.exportSketches(in: groups)
    let bounds = groups.map(\.bounds) + sketches.map(\.bounds)
    let area = bounds.reduce(CGRect.null) { $0.union($1) }
    let originX: CGFloat = area.isNull ? 40 : -area.minX + 40
    let originY: CGFloat = area.isNull ? 50 : -area.minY + 50
    var nav = "", content = ""
    func regionPosition(_ box: CGRect) -> String {
      "left:\(box.minX + originX)px;top:\(box.minY + originY)px;width:\(box.width)px;height:\(box.height)px"
    }
    func cardPosition(_ box: CGRect, fixedHeight: Bool) -> String {
      let hRule = fixedHeight ? "height:\(box.height)px" : "min-height:\(box.height)px"
      return "left:\(box.minX + originX)px;top:\(box.minY + originY)px;width:\(box.width)px;\(hRule)"
    }
    let colors = ["#467491", "#407e74", "#a6743d", "#73608e", "#ae6456"]
    var visible = Set<String>()
    for (i, group) in groups.enumerated() {
      let label = String(format: "%02d", i + 1), title = escape(group.title)
      nav += "<button data-group=\"g\(i)\"><i>\(label)</i><span>\(title)</span><small>\(group.count)</small></button>"
      let style = "--mineral:\(colors[group.mineral]);"
      content += "<section class=\"region\" id=\"g\(i)\" style=\"\(style)\(regionPosition(bounds[i]))\"><header><span class=\"region-num\">\(label)</span>\(title)</header></section>"
      for entry in group.tiles.flatMap(\.entries) {
        try Task.checkCancellation()
        guard let box = plan.frames[entry.id] else { continue }
        visible.insert(entry.id)
        let card = plan.cards[entry.target]
        let body: String
        if let card { body = try await material(entry, card: card) } else { body = "" }
        let tags = entry.board?.tags ?? []
        let stampsHTML = tags.map { tag in
          "<span class=\"stamp\" style=\"--stamp:\(tagColorHex(tag))\">\(escape(tag.displayName))</span>"
        }.joined()
        let inlineStamps = tags.count <= 2 && !stampsHTML.isEmpty ? "<span class=\"stamps\">\(stampsHTML)</span>" : ""
        let extraStamps = tags.count > 2 ? "<div class=\"stamps-wrap\">\(stampsHTML)</div>" : ""
        let displayTitle = card.map { BoardReadingText(title: $0.title, body: $0.body).title } ?? AtlasL10n.Canvas.材料
        let classes = cardClasses(for: entry)
        let isFixedMedia = entry.board?.imageAsset != nil || entry.board?.role == .diagram
        content += "<article class=\"\(classes)\" tabindex=\"0\" data-section=\"g\(i)\" style=\"\(style)\(cardPosition(box, fixedHeight: isFixedMedia))\"><div class=\"card-head\"><h3>\(BoardInlineMarkdown.html(displayTitle))</h3>\(inlineStamps)</div>\(extraStamps)\(body)</article>"
      }
    }
    let paths = plan.topology.links.compactMap { a, b, style -> String? in
      guard visible.contains(a), visible.contains(b), let l = plan.frames[a], let r = plan.frames[b] else { return nil }
      return linkSVGPath(from: l, to: r, style: style, offsetX: originX, offsetY: originY)
    }.joined()
    let sketchPaths = sketches.map { element -> String in
      let compiled = CanvasSketchGeometry.compile(element)
      let offset = CGPoint(x: originX, y: originY)
      if element.kind == .text, let point = element.points.first {
        let x = point.x + originX
        let layout = element.textLayout
        let spans = layout.lines.enumerated().map { i, line -> String in
          let y = point.y + originY + layout.ascent + CGFloat(i) * layout.lineHeight
          return "<tspan x=\"\(x)\" y=\"\(y)\">\(escape(line))</tspan>"
        }.joined()
        return "<text xml:space=\"preserve\" font-family=\"LXGW WenKai Lite, serif\" font-size=\"\(element.textSize)\" fill=\"\(element.ink.hex)\">\(spans)</text>"
      }
      var out = ""
      if let hatch = compiled.hachure {
        let d = CanvasSketchGeometry.svgPathData(from: hatch, offset: offset)
        out += "<path class=\"hachure\" d=\"\(d)\" fill=\"none\" stroke=\"\(element.ink.hex)\" stroke-opacity=\"0.43\" stroke-width=\"\(element.hatchWidth)\" stroke-linecap=\"round\"/>"
      }
      if let fill = compiled.fill {
        let d = CanvasSketchGeometry.svgPathData(from: fill, offset: offset)
        if !d.isEmpty { out += "<path d=\"\(d)\" fill=\"\(element.ink.hex)\" fill-opacity=\"0.11\" stroke=\"none\"/>" }
      }
      let strokeD = CanvasSketchGeometry.svgPathData(from: compiled.stroke, offset: offset)
      if !strokeD.isEmpty {
        if compiled.isFilledRibbon {
          out += "<path d=\"\(strokeD)\" fill=\"\(element.ink.hex)\" fill-opacity=\"0.92\" stroke=\"none\"/>"
        } else {
          out += "<path d=\"\(strokeD)\" fill=\"none\" stroke=\"\(element.ink.hex)\" stroke-opacity=\"0.90\" stroke-width=\"\(String(format: "%.1f", element.strokeWidth))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>"
        }
      }
      return out
    }.joined()
    let title = escape(plan.title)
    let ridge = Bundle.module.url(forResource: "top-mountains", withExtension: "png", subdirectory: "Art")
    let art = try ridge.map { try Data(contentsOf: $0).base64EncodedString() } ?? ""
    let document = """
      <!doctype html><html lang="zh-Hans"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
      <title>\(title)</title><style>\(try resource("BoardShare", "css"))
      .bar{background-image:linear-gradient(90deg,#1f3141 0%,#263c4d 42%,rgba(49,70,87,.72) 68%,rgba(232,223,205,.88) 100%),url(data:image/png;base64,\(art));background-size:auto,auto 100%;background-position:right;background-repeat:no-repeat}</style></head><body>
      <header class="bar"><button id="menu" aria-label="\(AtlasL10n.Share.directory)" aria-expanded="true">☰</button><em>Living Atlas</em><strong>\(title)</strong><button id="fit">\(AtlasL10n.Canvas.全图)</button></header>
      <main><aside><h2>\(AtlasL10n.Share.directory)</h2><input type="search" id="search" placeholder="\(AtlasL10n.Share.search)" aria-label="\(AtlasL10n.Share.search)">
      <nav>\(nav)</nav><div id="results" aria-live="polite"></div></aside>
      <div id="viewport"><div id="world" style="width:\(area.isNull ? 640 : area.width + 80)px;height:\(area.isNull ? 400 : area.height + 100)px">
      \(content)<svg class="links">\(paths)</svg>\(sketchPaths.isEmpty ? "" : "<svg class=\"sketches\">\(sketchPaths)</svg>")</div><output></output></div></main>
      <dialog><button id="close" aria-label="\(AtlasL10n.Center.done)">×</button><div id="reader"></div></dialog>
      <script>\(try resource("BoardShare", "js"))</script></body></html>
      """
    try Data(document.utf8).write(to: file, options: .atomic)
  }
}
