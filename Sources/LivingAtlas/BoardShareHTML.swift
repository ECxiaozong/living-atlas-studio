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
    if meta.media != nil { classes.append("card-media") }
    return classes.joined(separator: " ")
  }

  private func richMedia(_ descriptor: BoardMediaDescriptor, title: String) async -> String {
    let preview = await BoardMediaPreviewCache.shared.preview(.init(workspace: store.directory, descriptor: descriptor), store: store)
    let type = escape(preview.fileKind?.label ?? descriptor.typeLabel)
    let duration = preview.duration ?? descriptor.durationSeconds
    let metadata = duration.map { type + " · " + boardMediaTime($0) } ?? type
    let artwork: String
    switch descriptor.kind {
    case .audio:
      let samples = preview.waveform.isEmpty ? BoardMediaPreviewCache.fallbackWaveform(descriptor.source) : preview.waveform
      let bars = samples.map { "<i style=\"height:\(Int($0 * 100))%\"></i>" }.joined()
      artwork = "<div class=\"media-wave\" aria-hidden=\"true\">\(bars)</div>"
    case .video, .web, .file:
      let portrait: String
      if let bitmap = preview.image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
         let bytes = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:]) {
        portrait = "<img class=\"media-cover\" alt=\"\(escape(title))\" src=\"data:image/png;base64,\(bytes.base64EncodedString())\">"
      } else if descriptor.kind == .file {
        portrait = "<span class=\"media-filename\">\(escape(descriptor.fileName))</span>"
      } else {
        portrait = ""
      }
      let mark = descriptor.kind == .video ? "<span class=\"media-play\" aria-hidden=\"true\">&#9654;</span>" : ""
      let style = descriptor.kind == .file ? (preview.isPDFCover ? " media-pdf" : " media-file") : ""
      let hidden = descriptor.kind == .file ? "" : " aria-hidden=\"true\""
      artwork = "<div class=\"media-preview\(style)\"\(hidden)>\(portrait)\(mark)</div>"
    }
    if descriptor.kind == .file {
      let fileType = preview.pageCount.map { escape(AtlasL10n.Media.pdfPages($0)) } ?? type
      return artwork + "<div class=\"media-info\">\(fileType)</div>"
    }
    return artwork + "<div class=\"media-info\">\(metadata)</div><div class=\"media-path\">\(escape(descriptor.source))</div>"
  }

  /// Preserve local images and board links by using the same inline renderer inside headings and paragraphs.
  private func prose(_ markdown: String, inline: (String) throws -> String) rethrows -> String {
    guard !markdown.isEmpty else { return "" }
    var html = "", paragraph: [Substring] = [], fence: Substring?
    func flush() throws {
      if !paragraph.isEmpty {
        html += "<p>" + (try inline(paragraph.joined(separator: "\n"))) + "</p>"
        paragraph.removeAll(keepingCapacity: true)
      }
    }
    for line in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let marker = line.prefixMatch(of: #/^ {0,3}(`{3,}|~{3,})/#)
      if let open = fence {
        if let marker, marker.1.hasPrefix(open), line[marker.range.upperBound...].allSatisfy(\.isWhitespace) {
          html += "</code></pre>"
          fence = nil
        } else {
          html += escape(String(line))
          if line.endIndex < markdown.endIndex { html += "\n" }
        }
        continue
      }
      if let marker {
        let info = line[marker.range.upperBound...]
        if marker.1.first == "~" || !info.contains("`") {
          try flush()
          fence = marker.1
          let language = info.split(whereSeparator: \.isWhitespace).first
          let attribute = language.map { " class=\"language-\(escape(String($0)))\"" } ?? ""
          html += "<pre><code\(attribute)>"
          continue
        }
      }
      if let heading = line.wholeMatch(of: #/ {0,3}(#{1,3})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*/#) {
        try flush()
        let level = heading.1.count
        html += "<h\(level)>" + (try inline(String(heading.2 ?? ""))) + "</h\(level)>"
        continue
      }
      paragraph.append(line)
    }
    if fence != nil { html += "</code></pre>" }
    try flush()
    return html
  }

  private func material(_ entry: MapEntry, card: BoardCard, atlasHref: @escaping (String) -> String?) async throws -> String {
    func inline(_ text: String) -> String { BoardInlineMarkdown.html(text, atlasHref: atlasHref) }
    if let media = entry.board?.media { return await richMedia(media, title: card.title) }
    let markdown = BoardWidgetDescriptor.extract(from: card.body).displayMarkdown
    if entry.board?.imageAsset != nil {
      let caption = markdown.isEmpty ? "" : "<div class=\"caption\">\(prose(markdown, inline: inline))</div>"
      return try imageTag(store.readBoardImage(placement: entry.id), alt: card.title) + caption
    }
    if entry.board?.role == .diagram, let svg = await BoardDiagramRenderer.shared.svg(for: markdown) {
      return "<img class=\"diagram\" alt=\"\(escape(card.title))\" src=\"data:image/svg+xml;base64,\(svg.base64EncodedString())\">"
    }
    if entry.board?.role == .table {
      return "<div class=\"table-wrap\"><table>" + BoardTable(markdown).rows.enumerated().map { i, row in
        let tag = i == 0 ? "th" : "td"
        return "<tr>" + row.map { "<\(tag)>\(inline($0))</\(tag)>" }.joined() + "</tr>"
      }.joined() + "</table></div>"
    }
    let matches = markdown.matches(of: BoardMarkdownMedia.image)
    if !matches.isEmpty,
      let source = try? store.boardSource(id: entry.board?.documentID ?? entry.target, version: entry.board?.versionID) {
      return try prose(markdown) { text in
        var html = "", start = text.startIndex
        for match in text.matches(of: BoardMarkdownMedia.image) {
          html += inline(String(text[start..<match.range.lowerBound]))
          if let ref = match.2 ?? match.3, let hash = source.images[String(ref)] {
            html += try imageTag(store.readBoardImage(hash: hash, documentVersion: source.version), alt: String(match.1))
          } else { html += escape(String(match.0)) }
          start = match.range.upperBound
        }
        return html + inline(String(text[start...]))
      }
    }
    if let url = entry.board?.bookmarkURL {
      let body = prose(markdown, inline: inline)
      return body + "<a class=\"bookmark-url\" href=\"\(escape(url.absoluteString))\" target=\"_blank\" rel=\"noopener noreferrer\">\(escape(url.absoluteString))</a>"
    }
    let reading = BoardReadingText(title: card.title, body: markdown)
    return prose(reading.summary, inline: inline)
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
    let document = try await htmlDocument(selected: selected)
    try Data(document.utf8).write(to: file, options: .atomic)
  }

  func htmlDocument(selected: Set<String>, phonePreview: Bool = false) async throws -> String {
    func resource(_ name: String, _ ext: String) throws -> String {
      guard let url = Bundle.module.url(forResource: name, withExtension: ext) else {
        throw AtlasStoreError.invalid(AtlasL10n.Share.failed)
      }
      return try String(contentsOf: url, encoding: .utf8)
    }
    let groups = plan.sections.filter { selected.contains($0.id) }
    let sketches = plan.exportSketches(in: groups)
    let marks = try store.boardReviewMarks(viewID: store.canvasID)
    let groupIDs = Set(groups.map(\.id))
    let entireBoard = groups.count == plan.sections.count
    let emptyRegions = entireBoard ? plan.regions.filter { !groupIDs.contains($0.id) } : []
    let markedTargets = Set(marks.map(\.targetID))
    let reviewedEmptyRegions = emptyRegions.filter { markedTargets.contains($0.id) }
    let reviewAnchors = Dictionary(uniqueKeysWithValues: reviewedEmptyRegions.enumerated().map {
      ($1.id, "review-region-\($0)")
    })
    let regionAnchors = Dictionary(uniqueKeysWithValues:
      groups.enumerated().map { ($1.id, "g\($0)") }
      + emptyRegions.enumerated().map { ($1.id, reviewAnchors[$1.id] ?? "g\(groups.count + $0)") })
    let exportedIDs = Set(groups.flatMap(\.tiles).flatMap(\.entries)
      .filter { plan.frames[$0.id] != nil }.map(\.id))
    let fragmentCharacters = CharacterSet.urlFragmentAllowed.subtracting(.init(charactersIn: "%#"))
    func atlasHref(_ query: String) -> String? {
      let target = BoardAtlasJumpResolver.resolve(query, regions: plan.regions, entries: plan.map.entries, cards: plan.cards)
      switch target {
      case .region(let id): return regionAnchors[id].map { "#" + $0 }
      case .card(let id) where exportedIDs.contains(id):
        return ("card-" + id).addingPercentEncoding(withAllowedCharacters: fragmentCharacters).map { "#" + $0 }
      default: return nil
      }
    }
    let bounds = groups.map(\.bounds) + sketches.map(\.bounds) + emptyRegions.map(\.frame)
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
    let presets = BoardSpotlightFilter.Preset.allCases.filter { !$0.requiredTags.isEmpty }
    var statusCounts: [BoardSpotlightFilter.Preset: Int] = [:]
    var reviewTargets: [String: String] = [:]
    var visible = Set<String>()
    for (i, group) in groups.enumerated() {
      let label = String(format: "%02d", i + 1), title = escape(group.title)
      let region = group.id == BoardMarkdownSpecExporter.ungroupedID ? "" : " data-region=\"\(title)\""
      nav += "<button data-group=\"g\(i)\"><i>\(label)</i><span>\(title)</span><small>\(group.count)</small></button>"
      let style = "--mineral:\(colors[group.mineral]);"
      content += "<section class=\"region\" id=\"g\(i)\" tabindex=\"-1\" style=\"\(style)\(regionPosition(bounds[i]))\"><header><span class=\"region-num\">\(label)</span>\(title)</header></section>"
      reviewTargets[group.id] = "g\(i)"
      for entry in group.tiles.flatMap(\.entries) {
        try Task.checkCancellation()
        guard let box = plan.frames[entry.id] else { continue }
        visible.insert(entry.id)
        let card = plan.cards[entry.target]
        let body: String
        if let card { body = try await material(entry, card: card, atlasHref: atlasHref) } else { body = "" }
        let tags = entry.board?.tags ?? []
        let names = Set(tags.map(\.name))
        let statuses = presets.filter { !names.isDisjoint(with: $0.requiredTags) }
        for status in statuses { statusCounts[status, default: 0] += 1 }
        let statusList = statuses.map(\.rawValue).joined(separator: " ")
        let cardID = "card-" + entry.id
        reviewTargets[entry.id] = cardID
        let stampsHTML = tags.map { tag in
          "<span class=\"stamp\" style=\"--stamp:\(tagColorHex(tag))\">\(escape(tag.displayName))</span>"
        }.joined()
        let inlineStamps = tags.count <= 2 && !stampsHTML.isEmpty ? "<span class=\"stamps\">\(stampsHTML)</span>" : ""
        let extraStamps = tags.count > 2 ? "<div class=\"stamps-wrap\">\(stampsHTML)</div>" : ""
        let displayTitle = card.map { BoardReadingText(title: $0.title, body: $0.body).title } ?? AtlasL10n.Canvas.材料
        let classes = cardClasses(for: entry)
        let isFixedMedia = entry.board?.imageAsset != nil || entry.board?.role == .diagram || entry.board?.media != nil
        content += "<article class=\"\(classes)\" id=\"\(escape(cardID))\" tabindex=\"0\" data-section=\"g\(i)\"\(region) data-status=\"\(statusList)\" style=\"\(style)\(cardPosition(box, fixedHeight: isFixedMedia))\"><div class=\"card-head\"><h3>\(BoardInlineMarkdown.html(displayTitle, atlasHref: atlasHref))</h3>\(inlineStamps)</div>\(extraStamps)\(body)</article>"
      }
    }
    for region in emptyRegions {
      guard let id = regionAnchors[region.id] else { continue }
      reviewTargets[region.id] = id
      content += """
        <section class="region" id="\(id)" tabindex="-1" style="--mineral:\(colors[0]);\(regionPosition(region.frame))"><header>\(escape(region.title))</header></section>
        """
    }
    statusCounts[.all] = visible.count
    let filters = ([BoardSpotlightFilter.Preset.all] + presets).compactMap { preset -> String? in
      guard let count = statusCounts[preset] else { return nil }
      return """
        <button type="button" data-filter="\(preset.rawValue)" data-match-label="\(escape(AtlasL10n.Spotlight.matches(count)))" aria-pressed="\(preset == .all)">\(escape(preset.label)) <span>\(count)</span></button>
        """
    }.joined()
    let sketchNotes = BoardMarkdownSpecExporter.sketchAnnotations(
      sketches: sketches, entries: plan.map.entries.filter { visible.contains($0.id) },
      regions: entireBoard ? plan.regions : plan.regions.filter { groupIDs.contains($0.id) }, cards: plan.cards
    )
    let annotations = annotationDrawer(marks: marks, targets: reviewTargets, sketches: sketchNotes, origin: CGPoint(x: originX, y: originY))
    let paths = plan.topology.links.compactMap { a, b, style -> String? in
      guard visible.contains(a), visible.contains(b), let l = plan.frames[a], let r = plan.frames[b] else { return nil }
      return linkSVGPath(from: l, to: r, style: style, offsetX: originX, offsetY: originY)
    }.joined()
    let sketchPaths = sketches.map { element -> String in
      let compiled = CanvasSketchGeometry.compile(element)
      let hex = element.lectureInk ?? element.ink.hex
      let offset = CGPoint(x: originX, y: originY)
      @MainActor func label() -> String {
        guard let first = element.points.first else { return "" }
        let point = element.kind == .text ? first.cgPoint : element.labelBounds.origin
        let x = (element.kind == .text ? point.x : element.labelCenter.x) + originX
        let anchor = element.kind == .text ? "start" : "middle"
        let layout = element.textLayout
        let spans = layout.lines.enumerated().map { i, line -> String in
          let y = point.y + originY + layout.ascent + CGFloat(i) * layout.lineHeight
          return "<tspan x=\"\(x)\" y=\"\(y)\">\(escape(line))</tspan>"
        }.joined()
        var backing = ""
        if element.isConnector {
          let box = element.labelBounds.insetBy(dx: -6, dy: -3)
          backing = "<rect x=\"\(box.minX + originX)\" y=\"\(box.minY + originY)\" width=\"\(box.width)\" height=\"\(box.height)\" rx=\"6\" style=\"fill:var(--paper)\"/>"
        }
        return backing + "<text xml:space=\"preserve\" text-anchor=\"\(anchor)\" font-family=\"LXGW WenKai Lite, serif\" font-size=\"\(element.textSize)\" fill=\"\(hex)\">\(spans)</text>"
      }
      if element.kind == .text { return label() }
      let tint = element.fillInk?.hex ?? hex
      let dash = element.dash.isEmpty ? "" : " stroke-dasharray=\"\(element.dash.map { String(Double($0)) }.joined(separator: " "))\""
      var out = ""
      if let hatch = compiled.hachure {
        let d = CanvasSketchGeometry.svgPathData(from: hatch, offset: offset)
        out += "<path class=\"hachure\" d=\"\(d)\" fill=\"none\" stroke=\"\(tint)\" stroke-opacity=\"0.43\" stroke-width=\"\(element.hatchWidth)\" stroke-linecap=\"round\"/>"
      }
      if let fill = compiled.fill {
        let d = CanvasSketchGeometry.svgPathData(from: fill, offset: offset)
        if !d.isEmpty { out += "<path d=\"\(d)\" fill=\"\(tint)\" fill-opacity=\"0.16\" stroke=\"none\"/>" }
      }
      let strokeD = CanvasSketchGeometry.svgPathData(from: compiled.stroke, offset: offset)
      if !strokeD.isEmpty {
        if compiled.isFilledRibbon {
          out += "<path d=\"\(strokeD)\" fill=\"\(hex)\" fill-opacity=\"\(element.inkOpacity)\" stroke=\"none\"/>"
        } else {
          out += "<path d=\"\(strokeD)\" fill=\"none\" stroke=\"\(hex)\" stroke-opacity=\"\(String(format: "%.2f", element.inkOpacity))\" stroke-width=\"\(String(format: "%.1f", element.strokeWidth))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(dash)/>"
        }
      }
      if element.hasLabel { out += label() }
      return out
    }.joined()
    let readingFormats = ["en", "zh"].map { language -> String in
      let single = CoreL10n.ReadingStats.template(singular: true, language: language)
      let multiple = CoreL10n.ReadingStats.template(singular: false, language: language)
      return #"data-\#(language)-single="\#(escape(single))" data-\#(language)-multiple="\#(escape(multiple))""#
    }.joined(separator: " ")
    let title = escape(plan.title)
    typealias Reader = CoreL10n.ShareReader
    let backToTop = escape(Reader.backToTop)
    let shortcutsTitle = escape(Reader.shortcuts)
    let frameMatches = escape(Reader.frameMatches)
    let toggleZoom = escape(CoreL10n.ShareReader.toggleZoom(language: AtlasL10n.language))
    let fitZoom = escape(CoreL10n.ShareReader.fitZoom(language: AtlasL10n.language))
    let stops = phonePreview ? [] : try plan.lectureStops(store: store, regionIDs: Set(regionAnchors.keys),
      cardIDs: exportedIDs, entireBoard: entireBoard)
    let options: String = stops.enumerated().map { index, item in
      let (stop, box) = item
      return """
        <option data-x="\(box.minX + originX)" data-y="\(box.minY + originY)" data-width="\(box.width)" data-height="\(box.height)"
          data-note="\(escape(stop.speakerNote))">\(index + 1) · \(escape(stop.title))</option>
        """
    }.joined()
    let tour = stops.isEmpty ? "" : """
      <div id="lecture-tour" role="group" aria-label="\(escape(AtlasL10n.Lecture.playback))">
        <div id="lecture-note" hidden aria-live="polite"></div>
        <div class="lecture-controls">
          <button id="lecture-prev" disabled aria-label="\(escape(AtlasL10n.Tour.previous))">←</button>
          <select id="lecture-stops" aria-label="\(escape(AtlasL10n.Tour.route))">
            <option disabled selected>\(escape(AtlasL10n.Lecture.playback))</option>\(options)
          </select>
          <button id="lecture-next" aria-label="\(escape(AtlasL10n.Tour.next))">→</button>
          <button id="lecture-notes" aria-controls="lecture-note" aria-pressed="false">\(escape(AtlasL10n.Tour.speakerNote))</button>
        </div>
      </div>
      """
    let ridge = Bundle.module.url(forResource: "top-mountains", withExtension: "png", subdirectory: "Art")
    let art = try ridge.map { try Data(contentsOf: $0).base64EncodedString() } ?? ""
    let hasCloze = content.contains("atlas-cloze")
    let clozeStudyButton = hasCloze
      ? "<button type=\"button\" id=\"cloze-study\" aria-pressed=\"false\" aria-keyshortcuts=\"C\">\(escape(AtlasL10n.Share.clozeStudy))</button>"
      : ""
    return """
      <!doctype html><html class="\(phonePreview ? "phone-preview" : "")" lang="\(AtlasL10n.language)"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
      <title>\(title)</title><style>\(try resource("BoardShare", "css"))
      .bar{background-image:var(--bar-gradient),url(data:image/png;base64,\(art));background-size:auto,auto 100%;background-position:right;background-repeat:no-repeat}</style></head><body>
      <header class="bar"><button id="menu" aria-label="\(AtlasL10n.Share.directory)" aria-expanded="true">☰</button><em>Living Atlas</em><strong>\(title)</strong>
      <div class="bar-actions"><button type="button" id="frame-matches" aria-keyshortcuts="F" hidden>\(frameMatches)</button>\(clozeStudyButton)
      <button id="fit" aria-keyshortcuts="0">\(AtlasL10n.Canvas.全图)</button></div></header>
      <main><aside><div class="sidebar-head"><h2>\(AtlasL10n.Share.directory)</h2>
      <div class="sidebar-tools">
      <button type="button" id="theme-toggle" aria-label="\(escape(AtlasL10n.Share.darkMode))" title="\(escape(AtlasL10n.Share.darkMode))" data-dark-label="\(escape(AtlasL10n.Share.darkMode))" data-light-label="\(escape(AtlasL10n.Share.lightMode))"><span class="theme-icon" aria-hidden="true"></span></button>
      <button type="button" id="shortcuts-btn" aria-keyshortcuts="?" aria-label="\(shortcutsTitle)" title="\(shortcutsTitle)" aria-haspopup="dialog" aria-controls="shortcuts-help">?</button>
      </div></div>
      <input type="search" id="search" aria-keyshortcuts="/" aria-controls="results" placeholder="\(AtlasL10n.Share.search)" aria-label="\(AtlasL10n.Share.search)">
      <div id="status-filters" role="group" aria-label="\(escape(AtlasL10n.Spotlight.title))">\(filters)</div><p id="status-count" role="status">\(escape(AtlasL10n.Spotlight.matches(visible.count)))</p>
      <nav>\(nav)</nav><div id="results" aria-live="polite"></div>\(annotations)</aside>
      <div id="viewport"><div id="world" style="--board-width:\(area.isNull ? 640 : area.width + 80)px;--board-height:\(area.isNull ? 400 : area.height + 100)px">
      \(content)<svg class="links">\(paths)</svg>\(sketchPaths.isEmpty ? "" : "<svg class=\"sketches\">\(sketchPaths)</svg>")</div>
      \(tour)
      <output role="button" tabindex="0" title="\(toggleZoom)" aria-label="\(toggleZoom)" data-fit-label="\(fitZoom)"></output></div></main>
      <dialog id="card-reader" aria-labelledby="reader-title">
      <div class="reader-toolbar">
      <button type="button" id="reader-locate" aria-keyshortcuts="G">\(escape(CoreL10n.ShareReader.locate))</button>
      <button type="button" id="close" aria-label="\(escape(AtlasL10n.Center.done))">×</button>
      </div>
      <div id="reader" \(readingFormats)><header id="reader-meta"></header>
      <p id="reader-reading-meta" hidden></p>
      <nav id="reader-toc" class="reader-toc" hidden aria-label="\(escape(CoreL10n.ShareReader.headings))"></nav>
      <div id="reader-body" data-copy="\(escape(CoreL10n.ShareReader.copyCode))" data-copied="\(escape(CoreL10n.ShareReader.copied))"></div></div>
      <footer id="reader-pager" hidden>
      <button type="button" id="reader-prev" aria-keyshortcuts="[">\(escape(CoreL10n.ShareReader.previous))</button>
      <span id="reader-position" role="status"></span>
      <button type="button" id="reader-next" aria-keyshortcuts="]">\(escape(CoreL10n.ShareReader.next))</button>
      </footer>
      <div class="reader-top-slot"><button type="button" id="reader-top" hidden aria-keyshortcuts="T" aria-label="\(backToTop)" title="\(backToTop)">↑</button></div>
      </dialog>
      <dialog id="shortcuts-help" aria-labelledby="shortcuts-title">
      <header class="shortcuts-header"><h2 id="shortcuts-title">\(shortcutsTitle)</h2>
      <button type="button" id="shortcuts-close" aria-label="\(escape(AtlasL10n.Canvas.关闭))" autofocus>×</button></header>
      <dl class="shortcut-list">
      <div><dt><kbd>/</kbd></dt><dd>\(escape(Reader.searchCards))</dd></div>
      <div><dt><kbd>0</kbd></dt><dd>\(escape(Reader.fitBoard))</dd></div>
      <div><dt><kbd>1</kbd></dt><dd>\(escape(Reader.actualSize))</dd></div>
      <div><dt><kbd>+</kbd> <kbd>-</kbd></dt><dd>\(escape(Reader.zoomInOut))</dd></div>
      <div><dt><kbd>F</kbd></dt><dd>\(frameMatches)</dd></div>
      <div><dt><kbd>R</kbd></dt><dd>\(escape(Reader.clearFilters))</dd></div>
      <div><dt><kbd>[</kbd> <kbd>]</kbd></dt><dd>\(escape(Reader.previousNextCard))</dd></div>
      <div><dt><kbd>G</kbd></dt><dd>\(escape(Reader.locate))</dd></div>
      <div><dt><kbd>T</kbd></dt><dd>\(backToTop)</dd></div>
      \(hasCloze ? "<div><dt><kbd>C</kbd></dt><dd>\(escape(AtlasL10n.Share.clozeStudy))</dd></div>" : "")
      <div><dt><kbd>?</kbd></dt><dd>\(shortcutsTitle)</dd></div>
      </dl></dialog>
      <script>\(try resource("BoardShare", "js"))</script></body></html>
      """
  }

  private func annotationDrawer(marks: [BoardReviewMark], targets: [String: String],
                                sketches: [BoardSketchAnnotation], origin: CGPoint) -> String {
    let reviews = marks.compactMap { mark -> String? in
      guard let target = targets[mark.targetID] else { return nil }
      let resolution = mark.resolution.map { " data-resolution=\"\(escape($0))\"" } ?? ""
      return """
        <li data-resolved="\(mark.resolved)"\(resolution)\(mark.resolved ? " hidden" : "")><button type="button" data-target="\(escape(target))"><strong>\(escape(mark.note))</strong><small>\(escape(mark.kind.label)) · \(escape(mark.targetTitle))</small></button></li>
        """
    }
    let stickers = sketches.map { note in
      let context = (note.targetCardTitle ?? note.regionTitle).map { "<small>\(escape($0))</small>" } ?? ""
      return """
        <li><button type="button" data-ink="\(escape(note.ink))" data-x="\(note.x + origin.x)" data-y="\(note.y + origin.y)" data-width="\(note.width)" data-height="\(note.height)"><strong>\(escape(note.text))</strong>\(context)</button></li>
        """
    }
    guard !reviews.isEmpty || !stickers.isEmpty else { return "" }
    func section(_ id: String, _ label: String, _ items: [String], hidden: Bool = false) -> String {
      guard !items.isEmpty else { return "" }
      return "<section id=\"\(id)\"\(hidden ? " hidden" : "")><h3>\(escape(label))</h3><ul>\(items.joined())</ul></section>"
    }
    let hasOpenReviews = marks.contains { !$0.resolved && targets[$0.targetID] != nil }
    let reviewSection = section("review-marks", AtlasL10n.Spotlight.marks, reviews, hidden: !hasOpenReviews)
    let sketchSection = section("sketch-stickers", AtlasL10n.Spotlight.sketches, stickers)
    return """
      <details id="annotations"\(hasOpenReviews || !stickers.isEmpty ? " open" : " hidden")><summary>\(escape(AtlasL10n.Share.annotations))</summary>\(reviewSection)\(sketchSection)</details>
      """
  }
}
