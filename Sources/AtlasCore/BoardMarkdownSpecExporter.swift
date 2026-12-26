import Foundation

public struct BoardMarkdownSpecResult: Equatable, Sendable {
  public let markdown: String
  public let regionCount: Int
  public let cardCount: Int
  public let cutCount: Int
  public let pendingOrRiskCount: Int
  public let openReviewCount: Int
  public let assetsDir: String?
  public let exportedAssets: [String]
}

public struct BoardSketchAnnotation: Codable, Equatable, Identifiable, Sendable {
  public let id: String
  public let text: String
  public let ink: String
  public let x: Double
  public let y: Double
  public let width: Double
  public let height: Double
  public let targetCardID: String?
  public let targetCardTitle: String?
  public let regionID: String?
  public let regionTitle: String?
  public let relation: String
}

public enum BoardMarkdownSpecExporter {
  public static let ungroupedID = "share.ungrouped"

  /// Collects freehand canvas text annotations (`T` tool) and maps each one to the card/region
  /// it overlaps or sits closest to, so external Agents can read casual meeting stickers without screenshots.
  public static func sketchAnnotations(
    sketches: [CanvasSketchElement],
    entries: [MapEntry],
    regions: [CanvasRegion],
    cards: [String: BoardCard],
    preciseCoordinates: Bool = false
  ) -> [BoardSketchAnnotation] {
    let regionsByID = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0) })
    let textSketches = sketches.filter { sketch in
      (sketch.kind == .text || sketch.hasLabel) && !(sketch.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }.sorted { ($0.bounds.minY, $0.bounds.minX, $0.id) < ($1.bounds.minY, $1.bounds.minX, $1.id) }

    return textSketches.map { sketch in
      let label = sketch.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let box = sketch.bounds
      let center = CGPoint(x: box.midX, y: box.midY)

      var bestCard: MapEntry?
      var overlapping = false
      var bestDistance = CGFloat.greatestFiniteMagnitude
      for entry in entries {
        let frame = CanvasFootprint.displayed(entry)
        if frame.intersects(box) {
          let dist = hypot(frame.midX - center.x, frame.midY - center.y)
          if !overlapping || dist < bestDistance {
            overlapping = true
            bestDistance = dist
            bestCard = entry
          }
        } else if !overlapping {
          let clampedX = min(max(center.x, frame.minX), frame.maxX)
          let clampedY = min(max(center.y, frame.minY), frame.maxY)
          let dist = hypot(clampedX - center.x, clampedY - center.y)
          if dist < bestDistance {
            bestDistance = dist
            bestCard = entry
          }
        }
      }
      if !overlapping && bestDistance > 480 { bestCard = nil }

      let cardTitle: String? = bestCard.map { entry in
        let raw = cards[entry.target]?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? CoreL10n.Titles.未命名内容 : raw
      }
      let region = bestCard?.regionID.flatMap { regionsByID[$0] }
        ?? regions.first { $0.frame.intersects(box) }

      return BoardSketchAnnotation(
        id: sketch.id,
        text: label,
        ink: sketch.ink.rawValue,
        x: Double(preciseCoordinates ? box.minX : box.minX.rounded()),
        y: Double(preciseCoordinates ? box.minY : box.minY.rounded()),
        width: Double(preciseCoordinates ? box.width : box.width.rounded()),
        height: Double(preciseCoordinates ? box.height : box.height.rounded()),
        targetCardID: bestCard?.id,
        targetCardTitle: cardTitle,
        regionID: region?.id,
        regionTitle: region?.title,
        relation: overlapping ? "overlap" : (bestCard != nil ? "nearby" : "free")
      )
    }
  }

  public static func render(
    store: AtlasStore,
    board: BoardSummary? = nil,
    selectedRegionIDs: Set<String>? = nil,
    assetsRelativeDir: String? = nil,
    writeAssetsTo assetsDirURL: URL? = nil,
    actionItemsOnly: Bool = false
  ) throws -> BoardMarkdownSpecResult {
    let canvasTitle = try board?.title ?? store.canvasViews().first { $0.id == store.canvasID }?.title ?? CoreL10n.Titles.未命名内容
    let (map, regions, cards) = try store.boardSnapshotScene(fullText: true)
    let marks = try store.boardReviewMarks(viewID: store.canvasID)
    let boardID = try board?.id ?? store.boardSummaries().first?.id
    let entries = map.entries.filter { board == nil || $0.board?.boardID == boardID }

    let boardRegions = board.map { Set($0.regions.map(\.id)).union(entries.compactMap(\.regionID)) }
    let regionIDs = Set(regions.map(\.id))
    let orderedRegions = regions.filter { boardRegions?.contains($0.id) ?? true }
      .sorted { ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id) }
      .filter { selectedRegionIDs == nil || selectedRegionIDs!.contains($0.id) }
    let keptRegionIDs = Set(orderedRegions.map(\.id))

    let membersByRegion = Dictionary(grouping: entries) { entry -> String in
      if let rid = entry.regionID, regionIDs.contains(rid) { return rid }
      return ungroupedID
    }
    let includeUngrouped = (selectedRegionIDs == nil || selectedRegionIDs!.contains(ungroupedID))
      && !(membersByRegion[ungroupedID] ?? []).isEmpty

    var includedEntries = [MapEntry]()
    for region in orderedRegions {
      includedEntries.append(contentsOf: membersByRegion[region.id] ?? [])
    }
    if includeUngrouped {
      includedEntries.append(contentsOf: membersByRegion[ungroupedID] ?? [])
    }
    let includedEntryIDs = Set(includedEntries.map(\.id))
    let includedTargetIDs = Set(includedEntries.map(\.target))
    let regionTitleByID = Dictionary(uniqueKeysWithValues: orderedRegions.map { ($0.id, $0.title) })

    func title(for entry: MapEntry) -> String {
      let raw = cards[entry.target]?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return raw.isEmpty ? CoreL10n.Titles.未命名内容 : raw
    }

    func body(for entry: MapEntry) -> String {
      (cards[entry.target]?.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func tags(for entry: MapEntry) -> [String] {
      (entry.board?.tags ?? []).map(\.displayName)
    }

    func rawTags(for entry: MapEntry) -> Set<String> {
      var set = Set<String>()
      for tag in entry.board?.tags ?? [] {
        set.insert(tag.name)
        set.insert(tag.displayName)
      }
      return set
    }

    func snippet(_ text: String) -> String {
      let line = text
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty && !$0.hasPrefix("```") && !$0.hasPrefix("<!--") } ?? ""
      if line.count <= 96 { return line }
      return String(line.prefix(96)) + "…"
    }

    let cutTags: Set<String> = ["砍项"]
    let lockedTags: Set<String> = ["已定稿", "已确认", "核心", "核心机制", "P0"]
    let pendingTags: Set<String> = ["待定", "风险"]
    let actionTags = pendingTags.union(["未定稿"])

    let cutEntries = includedEntries.filter { !rawTags(for: $0).isDisjoint(with: cutTags) }
    let lockedEntries = includedEntries.filter { !rawTags(for: $0).isDisjoint(with: lockedTags) && rawTags(for: $0).isDisjoint(with: cutTags) }
    let pendingEntries = includedEntries.filter { entry in
      if actionItemsOnly { return entry.board?.tags.contains { actionTags.contains($0.name) } == true }
      let names = rawTags(for: entry)
      return !names.isDisjoint(with: pendingTags) && names.isDisjoint(with: cutTags)
    }

    let includesAllReviews = selectedRegionIDs == nil
      || (actionItemsOnly && Set(membersByRegion.keys).isSubset(of: selectedRegionIDs ?? []))
    let relevantMarks = marks.filter { mark in
      (board == nil && includesAllReviews) || includedEntryIDs.contains(mark.targetID) || keptRegionIDs.contains(mark.targetID)
    }
    let openMarks = relevantMarks.filter { !$0.resolved }
    let resolvedMarks = relevantMarks.filter(\.resolved)

    var lines = [String]()
    lines.append("---")
    lines.append("title: \(yamlString(canvasTitle))")
    lines.append("canvas_id: \(yamlString(store.canvasID))")
    if let boardID { lines.append("board_id: \(yamlString(boardID))") }
    lines.append("exported_at: \(yamlString(Date.now.ISO8601Format()))")
    lines.append("region_count: \(orderedRegions.count)")
    lines.append("card_count: \(includedEntries.count)")
    lines.append("cut_count: \(cutEntries.count)")
    lines.append("pending_or_risk_count: \(pendingEntries.count)")
    lines.append("open_review_count: \(openMarks.count)")
    lines.append("---")
    lines.append("")
    lines.append("# \(canvasTitle)")
    lines.append("")

    if actionItemsOnly {
      lines.append("## \(CoreL10n.ActionBrief.title)")
      lines.append("")
    }

    if !actionItemsOnly && !cutEntries.isEmpty {
      lines.append("## 已砍项（请勿实现）")
      lines.append("")
      for entry in cutEntries {
        let groupName = entry.regionID.flatMap { regionTitleByID[$0] } ?? "其他卡片"
        let desc = snippet(body(for: entry))
        lines.append("- **\(title(for: entry))**（分组：\(groupName)）\(desc.isEmpty ? "" : "：\(desc)")")
      }
      lines.append("")
    }

    if !actionItemsOnly && !lockedEntries.isEmpty {
      lines.append("## 已定稿与核心约束")
      lines.append("")
      for entry in lockedEntries {
        let groupName = entry.regionID.flatMap { regionTitleByID[$0] } ?? "其他卡片"
        let badge = tags(for: entry).map { "[\($0)]" }.joined(separator: " ")
        let desc = snippet(body(for: entry))
        lines.append("- **\(title(for: entry))** \(badge)（分组：\(groupName)）\(desc.isEmpty ? "" : "：\(desc)")")
      }
      lines.append("")
    }

    if !pendingEntries.isEmpty {
      lines.append(actionItemsOnly ? "### \(CoreL10n.ActionBrief.decisions)" : "## 待定与风险项")
      lines.append("")
      for entry in pendingEntries {
        let group = entry.regionID.flatMap { regionTitleByID[$0] }
        if actionItemsOnly {
          let badge = (entry.board?.tags ?? []).map { tag in
            "[\(tag.name == "未定稿" ? CoreL10n.ActionBrief.draftTag : tag.displayName)]"
          }.joined(separator: " ")
          let location = group.map { " · \($0)" } ?? ""
          lines.append("- **\(title(for: entry))** \(badge)\(location)")
          let details = body(for: entry)
          if !details.isEmpty {
            lines.append("")
            lines.append(contentsOf: details.components(separatedBy: .newlines).map { $0.isEmpty ? "" : "  " + $0 })
          }
          lines.append("")
        } else {
          let badge = tags(for: entry).map { "[\($0)]" }.joined(separator: " ")
          let desc = snippet(body(for: entry))
          lines.append("- **\(title(for: entry))** \(badge)（分组：\(group ?? "其他卡片")）\(desc.isEmpty ? "" : "：\(desc)")")
        }
      }
      if !actionItemsOnly { lines.append("") }
    }

    if actionItemsOnly ? !openMarks.isEmpty : !relevantMarks.isEmpty {
      lines.append(actionItemsOnly ? "### \(CoreL10n.ActionBrief.openReviews)" : "## 会议评审记录")
      lines.append("")
      for mark in openMarks {
        let area = mark.regionTitle.map { "（\($0)）" } ?? ""
        if actionItemsOnly {
          let note = mark.note.replacingOccurrences(of: "\n", with: "\n  ")
          lines.append("- [ ] **[\(mark.kind.label)]** \(mark.targetTitle)\(area) — \(note)")
        } else {
          lines.append("- [ ] **[\(mark.kind.label)]** \(mark.targetTitle)\(area)：\(mark.note)")
        }
      }
      for mark in resolvedMarks where !actionItemsOnly {
        let area = mark.regionTitle.map { "（\($0)）" } ?? ""
        let res = mark.resolution.map { " → 结论：\($0)" } ?? ""
        lines.append("- [x] **[\(mark.kind.label)]** \(mark.targetTitle)\(area)：\(mark.note)\(res)")
      }
      lines.append("")
    }

    var exportedAssets = [String]()
    var assetFileByHash = [String: String]()
    var createdAssetsDir = false

    func exportImage(for entry: MapEntry) -> String? {
      guard let hash = entry.board?.imageAsset, !hash.isEmpty else { return nil }
      if let writeDir = assetsDirURL, let relDir = assetsRelativeDir {
        if let existing = assetFileByHash[hash] {
          return "./\(relDir)/\(existing)"
        }
        if let image = try? store.readBoardImage(placement: entry.id) {
          let ext = fileExtension(for: image.mime)
          let stem = sanitizeFilename(title(for: entry))
          let filename = "\(stem)-\(hash.prefix(8)).\(ext)"
          do {
            if !createdAssetsDir {
              try FileManager.default.createDirectory(at: writeDir, withIntermediateDirectories: true)
              createdAssetsDir = true
            }
            try image.bytes.write(to: writeDir.appendingPathComponent(filename), options: .atomic)
            assetFileByHash[hash] = filename
            exportedAssets.append(filename)
            return "./\(relDir)/\(filename)"
          } catch {
            return "atlas-image://\(hash)"
          }
        }
      }
      if board != nil, safeDigest(hash) { return "../assets/\(hash.prefix(2))/\(hash)" }
      return "atlas-image://\(hash)"
    }

    func emitCard(_ entry: MapEntry, headingLevel: Int) {
      if entry.board?.media != nil, let raw = cards[entry.target]?.body, BoardMediaDescriptor.parse(raw) != nil {
        lines.append(raw)
        lines.append("")
        return
      }
      let hashes = String(repeating: "#", count: min(6, max(3, headingLevel)))
      let tagSuffix = tags(for: entry).isEmpty ? "" : " " + tags(for: entry).map { "[\($0)]" }.joined(separator: " ")
      lines.append("\(hashes) \(title(for: entry))\(tagSuffix)")
      if let key = entry.board?.sourceKey {
        lines.append("<!-- key: \(key) -->")
      }
      lines.append("")

      let text = body(for: entry)
      if let imagePath = exportImage(for: entry) {
        let caption = title(for: entry)
        lines.append("![\(caption)](\(imagePath))")
        lines.append("")
      }

      if !text.isEmpty {
        if entry.board?.role == .diagram && !text.contains("```") {
          lines.append("```mermaid")
          lines.append(text)
          lines.append("```")
        } else {
          lines.append(text)
        }
        lines.append("")
      } else if let ocr = cards[entry.target]?.ocr, !ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        lines.append("> OCR：\(ocr.trimmingCharacters(in: .whitespacesAndNewlines))")
        lines.append("")
      }
    }

    func emitTree(entries groupEntries: [MapEntry], startLevel: Int) {
      let sorted = groupEntries.sorted {
        ($0.board?.anchor?.line ?? Int.max, $0.y, $0.x, $0.id) < ($1.board?.anchor?.line ?? Int.max, $1.y, $1.x, $1.id)
      }
      let idSet = Set(sorted.map(\.id))
      let childrenMap = Dictionary(grouping: sorted.filter { e in
        if let parent = e.board?.parent, idSet.contains(parent) { return true }
        return false
      }, by: { $0.board!.parent! })
      let roots = sorted.filter { e in
        guard let parent = e.board?.parent else { return true }
        return !idSet.contains(parent)
      }

      var visited = Set<String>()
      func walk(_ entry: MapEntry, depth: Int) {
        guard visited.insert(entry.id).inserted else { return }
        if entry.board?.role == .module && depth == 0 {
          if let key = entry.board?.sourceKey {
            lines.append("<!-- key: \(key) -->")
            lines.append("")
          }
          let rootBody = body(for: entry)
          if !rootBody.isEmpty {
            lines.append(rootBody)
            lines.append("")
          }
          for child in childrenMap[entry.id] ?? [] {
            walk(child, depth: depth + 1)
          }
        } else {
          let level = startLevel + max(0, depth - 1)
          emitCard(entry, headingLevel: level)
          for child in childrenMap[entry.id] ?? [] {
            walk(child, depth: depth + 1)
          }
        }
      }

      for root in roots {
        walk(root, depth: 0)
      }
      for orphan in sorted where !visited.contains(orphan.id) {
        walk(orphan, depth: 1)
      }
    }

    for (index, region) in orderedRegions.enumerated() where !actionItemsOnly {
      let groupEntries = membersByRegion[region.id] ?? []
      lines.append("## \(index + 1). \(region.title)")
      lines.append("<!-- region_id: \(region.id) -->")
      lines.append("")
      emitTree(entries: groupEntries, startLevel: 3)
    }

    if !actionItemsOnly, includeUngrouped, let loose = membersByRegion[ungroupedID], !loose.isEmpty {
      lines.append("## 其他卡片")
      lines.append("")
      emitTree(entries: loose, startLevel: 3)
    }

    let entryByTarget = Dictionary(includedEntries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
    let visibleEdges = map.edges.filter { includedTargetIDs.contains($0.from) && includedTargetIDs.contains($0.to) }
    if !actionItemsOnly && !visibleEdges.isEmpty {
      lines.append("## 跨卡片连线关系")
      lines.append("")
      for edge in visibleEdges {
        let fromTitle = entryByTarget[edge.from].map(title(for:)) ?? edge.from
        let toTitle = entryByTarget[edge.to].map(title(for:)) ?? edge.to
        let detail = [edge.label, edge.explanation]
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
          .joined(separator: " · ")
        let arrow = edge.relationKind?.directed == false ? "↔" : "→"
        lines.append("- **\(fromTitle)** \(arrow) **\(toTitle)**\(detail.isEmpty ? "" : "（\(detail)）")")
      }
      lines.append("")
    }

    let sketchNotes = Self.sketchAnnotations(
      sketches: ((try? store.canvasSketches()) ?? []).filter { sketch in
        board == nil || orderedRegions.contains { $0.frame.intersects(sketch.bounds) }
          || includedEntries.contains { CanvasFootprint.displayed($0).intersects(sketch.bounds) }
      },
      entries: includedEntries,
      regions: orderedRegions,
      cards: cards
    )
    if !sketchNotes.isEmpty {
      lines.append(actionItemsOnly ? "### \(CoreL10n.ActionBrief.stickers)" : "## 画板手绘文字标注（Sketches）")
      lines.append("")
      for note in sketchNotes {
        if actionItemsOnly {
          let text = note.text.replacingOccurrences(of: "\n", with: "\n  ")
          let location = (note.targetCardTitle ?? note.regionTitle).map { " — \($0)" } ?? ""
          lines.append("- \(text)\(location) (`x=\(Int(note.x)), y=\(Int(note.y))`)")
          continue
        }
        let loc: String
        if let cardTitle = note.targetCardTitle {
          let whereText = note.relation == "overlap" ? "叠放在卡片" : "紧邻卡片"
          let groupSuffix = note.regionTitle.map { "（分组：\($0)）" } ?? ""
          loc = "\(whereText) **《\(cardTitle)》**\(groupSuffix)"
        } else if let regionTitle = note.regionTitle {
          loc = "位于分组 **\(regionTitle)** 内"
        } else {
          loc = "位于画板自由区域"
        }
        lines.append("- **「\(note.text)」** — \(loc)（坐标 `x=\(Int(note.x)), y=\(Int(note.y))`）")
      }
      lines.append("")
    }

    let markdown = lines.joined(separator: "\n")
    return BoardMarkdownSpecResult(
      markdown: markdown,
      regionCount: orderedRegions.count,
      cardCount: includedEntries.count,
      cutCount: cutEntries.count,
      pendingOrRiskCount: pendingEntries.count,
      openReviewCount: openMarks.count,
      assetsDir: createdAssetsDir ? assetsDirURL?.path : nil,
      exportedAssets: exportedAssets
    )
  }

  @discardableResult
  public static func export(
    store: AtlasStore,
    to destination: URL,
    selectedRegionIDs: Set<String>? = nil,
    actionItemsOnly: Bool = false
  ) throws -> BoardMarkdownSpecResult {
    let stem = destination.deletingPathExtension().lastPathComponent
    let relDir = stem + "_assets"
    let assetsURL = destination.deletingLastPathComponent().appendingPathComponent(relDir)
    let result = try render(
      store: store,
      selectedRegionIDs: selectedRegionIDs,
      assetsRelativeDir: relDir,
      writeAssetsTo: assetsURL,
      actionItemsOnly: actionItemsOnly
    )
    try Data(result.markdown.utf8).write(to: destination, options: .atomic)
    return result
  }

  /// Exports Markdown and referenced image assets into a single self-contained folder:
  /// `<folder>/<stem>.md` alongside `<folder>/assets/...` (created only when images exist).
  @discardableResult
  public static func exportPackage(
    store: AtlasStore,
    to folder: URL,
    fileName: String? = nil,
    selectedRegionIDs: Set<String>? = nil,
    actionItemsOnly: Bool = false
  ) throws -> BoardMarkdownSpecResult {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let rawStem = (fileName ?? folder.lastPathComponent).trimmingCharacters(in: .whitespacesAndNewlines)
    let stem = rawStem.isEmpty ? "board" : rawStem
    let mdURL = folder.appendingPathComponent(stem + ".md")
    let relDir = "assets"
    let assetsURL = folder.appendingPathComponent(relDir, isDirectory: true)
    let result = try render(
      store: store,
      selectedRegionIDs: selectedRegionIDs,
      assetsRelativeDir: relDir,
      writeAssetsTo: assetsURL,
      actionItemsOnly: actionItemsOnly
    )
    try Data(result.markdown.utf8).write(to: mdURL, options: .atomic)
    return result
  }

  private static func yamlString(_ text: String) -> String {
    let escaped = text
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "\n", with: " ")
    return "\"\(escaped)\""
  }

  private static func fileExtension(for mime: String) -> String {
    switch mime.lowercased() {
    case "image/jpeg", "image/jpg": "jpg"
    case "image/webp": "webp"
    case "image/gif": "gif"
    case "image/svg+xml": "svg"
    default: "png"
    }
  }

  private static func sanitizeFilename(_ name: String) -> String {
    let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\*?\"<>|").union(.controlCharacters))
      .joined(separator: "-")
      .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    let limited = String(clean.prefix(40))
    return limited.isEmpty ? "asset" : limited
  }
}
