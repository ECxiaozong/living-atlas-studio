import Foundation
import GRDB

extension AtlasStore {
  enum BoardInsertion {
    case available       // Find room, then make space around the new card.
    case arranged        // The outline layout supplied an origin; neighbouring groups may need to move.
    case atPointer       // Direct manipulation keeps all existing objects in place.
  }

  public func readBoardImage(hash: String, documentVersion: String) throws -> BoardImage {
    let (bytes, mime) = try readWritingImage(hash: hash, version: documentVersion)
    return try BoardImage.decode(bytes, extensionHint: mime == "image/svg+xml" ? "svg" : nil)
  }

  public func readBoardImage(placement: String) throws -> BoardImage {
    guard let hash = try canvasDatabase.read({ db in
      try String.fetchOne(db, sql: "SELECT json_extract(reader_state_json,'$.image_asset') FROM placement WHERE id=?", arguments: [placement])
    }) else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布图片已移除) }
    return try readBoardImage(hash: hash)
  }

  public func readBoardImage(hash: String) throws -> BoardImage {
    guard let mime = try canvasDatabase.read({ db in
      try String.fetchOne(db, sql: "SELECT media_type FROM asset WHERE sha256=?", arguments: [hash])
    }) else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布图片已移除) }
    let bytes = try Data(contentsOf: directory.appendingPathComponent("assets/\(hash.prefix(2))/\(hash)"), options: .mappedIfSafe)
    guard atlasHash(bytes) == hash else { throw AtlasStoreError.invalid(CoreL10n.Errors.图片内容未通过校验) }
    return try BoardImage.decode(bytes, extensionHint: mime == "image/svg+xml" ? "svg" : nil)
  }

  @discardableResult public func addBoardImage(_ image: BoardImage, caption: String = "", at origin: CGPoint, exact: Bool = false) throws -> MapEntry {
    let asset = try stageAsset(image.bytes, mime: image.mime)
    let bare = try blackboardSettings().enabled
    let width = bare ? image.nativeWidth : min(440, max(150, image.aspect * 220))
    var meta = BoardPlacement(presentation: bare ? .blackboardImage : .imageCard)
    meta.role = .image; meta.imageAsset = asset.hash; meta.aspect = image.aspect; meta.pinnedByUser = true
    return try canvasDatabase.write { db in
      try asset.register(db)
      return try Self.addManualBoardEntry(db, meta: meta, title: caption.isEmpty ? CoreL10n.Status.参考图 : caption, body: caption,
        at: origin, size: CGSize(width: width, height: width / image.aspect + (bare ? 0 : 32)), label: CoreL10n.Status.插入图片, insertion: exact ? .atPointer : .available)
    }
  }

  @discardableResult public func addBoardMediaFiles(_ files: [URL], at origin: CGPoint, exact: Bool = false) throws -> [MapEntry] {
    guard !files.isEmpty else { return [] }
    let root = directory.standardizedFileURL.resolvingSymlinksInPath()
    let prefix = root.path + "/"
    let media = try files.map { file -> BoardMediaDescriptor in
      var isDirectory = ObjCBool(false)
      guard file.isFileURL, FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else {
        throw AtlasStoreError.invalid(CoreL10n.Media.unavailable)
      }
      let kind = isDirectory.boolValue ? .file : BoardMediaDescriptor.kind(forExtension: file.pathExtension) ?? .file
      let path = file.standardizedFileURL.resolvingSymlinksInPath().path
      let relative = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
      let source = relative.trimmingCharacters(in: .whitespacesAndNewlines) == relative && !relative.contains(where: \.isNewline)
        ? relative : URL(fileURLWithPath: path).absoluteString
      let name = kind == .file ? file.lastPathComponent : file.deletingPathExtension().lastPathComponent
      let title = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      let descriptor = BoardMediaDescriptor(kind: kind, source: source, title: title)
      guard let parsed = BoardMediaDescriptor.parse(descriptor.markdown),
        availableMediaURL(for: parsed, workspaceRoot: root)?.path == path else {
        throw AtlasStoreError.invalid(CoreL10n.Media.unavailable)
      }
      return parsed
    }
    return try canvasDatabase.write { db in
      var entries: [MapEntry] = [], edits: [RegionEdit] = []
      var point = origin
      var obstacles = try Self.mapEntries(db).map { CanvasFootprint.reserved($0) } + Array(Self.boardRegions(db).values)
      for descriptor in media {
        var meta = BoardPlacement(presentation: .standard)
        meta.role = .media
        meta.media = descriptor
        meta.pinnedByUser = true
        let size = descriptor.preferredSize
        if !exact || !entries.isEmpty {
          point = CanvasFootprint.available(near: point, size: size, obstacles: obstacles,
            viewport: CGSize(width: 1200, height: 800))
        }
        let (entry, journal) = try Self.prepareManualBoardEntry(db, meta: meta, title: descriptor.displayTitle,
          body: descriptor.markdown, at: point, size: size)
        entries.append(entry)
        edits += journal
        obstacles.append(CGRect(origin: point, size: size))
        point.y += size.height + 22
      }
      try saveRegionBatch(db, edits, title: CoreL10n.Media.importFiles) {
        exact ? [] : try Self.canvasNudge(db, cards: Set(entries.map(\.id)))
      }
      return entries
    }
  }

  @discardableResult public func addBoardDiagram(_ markdown: String, at origin: CGPoint) throws -> MapEntry {
    try canvasDatabase.write { db in
      var meta = BoardPlacement(presentation: .standard)
      meta.role = .diagram; meta.pinnedByUser = true
      return try Self.addManualBoardEntry(db, meta: meta, title: CoreL10n.Status.流程图, body: markdown, at: origin,
        size: BoardNode.Role.diagram.size, label: CoreL10n.Status.插入流程图)
    }
  }

  @discardableResult public func addBoardNote(at origin: CGPoint, body: String = "", exact: Bool = false) throws -> MapEntry {
    try canvasDatabase.write { db in
      let bare = try BlackboardSettings.read(db, CanvasScope.id).enabled
      var meta = BoardPlacement(presentation: bare ? .blackboardText : .stickyNote)
      meta.role = .note; meta.pinnedByUser = true
      return try Self.addManualBoardEntry(db, meta: meta, title: CoreL10n.Status.便签, body: body, at: origin,
        size: BoardReadingText(title: CoreL10n.Status.便签, body: body).size(for: .note, tags: []), label: CoreL10n.Status.添加便签, insertion: exact ? .atPointer : .available)
    }
  }

  @discardableResult
  public func quickCaptureCard(title: String, body: String, status: BoardTag? = nil,
                               regionID: String? = nil, reviewKind: BoardReviewMark.Kind? = nil, at viewportCenter: CGPoint) throws -> MapEntry {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Errors.请输入有效的标题) }
    guard viewportCenter.x.isFinite, viewportCenter.y.isFinite else {
      throw AtlasStoreError.invalid(CoreL10n.CardLinks.invalidPosition)
    }
    return try canvasDatabase.write { db in
      let bare = try BlackboardSettings.read(db, CanvasScope.id).enabled
      var meta = BoardPlacement(presentation: bare ? .blackboardText : regionID == nil ? .stickyNote : .standard)
      meta.role = .note
      meta.pinnedByUser = true
      meta.tags = status.flatMap { status in BoardTag.statuses.first { $0.name == status.name } }.map { [$0] } ?? []
      let size = BoardReadingText(title: title, body: body).size(for: .note, tags: meta.tags)
      let batch = UUID().uuidString
      let entry: MapEntry
      if let regionID {
        let regions = try Self.canvasRegions(db, viewID: CanvasScope.id)
        let tree = CanvasRegionTree(regions)
        guard let region = tree.regions[regionID] else { throw AtlasStoreError.invalid(CoreL10n.Errors.分组不存在) }
        let members = try Self.mapEntries(db).filter { $0.regionID == regionID }.map { CanvasFootprint.reserved($0) }
        let children = regions.filter { $0.parentID == regionID }.map(\.frame)
        let origin = CGPoint(x: region.frame.minX + BoardLayoutEngine.padding,
          y: region.frame.minY + BoardLayoutEngine.header)
        let frame = CanvasFootprint.belowObstacles(CGRect(origin: origin, size: size), obstacles: members + children)
        entry = try Self.addManualBoardEntry(db, meta: meta, title: title, body: body, at: frame.origin, size: size,
          label: CoreL10n.CardLinks.capture, region: regionID, insertion: .arranged, batch: batch)
      } else {
        let origin = CGPoint(x: viewportCenter.x - size.width / 2, y: viewportCenter.y - size.height / 2)
        entry = try Self.addManualBoardEntry(db, meta: meta, title: title, body: body, at: origin, size: size,
          label: CoreL10n.CardLinks.capture, batch: batch)
      }
      if let reviewKind {
        _ = try Self.addBoardReviewMark(db, targetID: entry.id, kind: reviewKind,
          note: title.utf8.count <= 8192 ? title : reviewKind.label, anchor: nil, appendingTo: batch)
      }
      return entry
    }
  }

  package func captureInboxCards(title: String, body: String, tags: [String],
                                 images: [(BoardImage, String?)], status: BoardTag? = nil,
                                 regionID: String? = nil, at center: CGPoint,
                                 firstEntryID: String? = nil, agentBatch: String? = nil) throws -> [MapEntry] {
    guard center.x.isFinite, center.y.isFinite else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.invalidPosition) }
    let staged = try images.map { image, ocr in (image, try stageAsset(image.bytes, mime: image.mime), ocr) }
    let customTags = tags.map { BoardTag($0, .sage) }
    let boardTags = status.map { chosen in customTags.filter { $0.name != chosen.name } + [chosen] } ?? customTags
    return try canvasDatabase.write { db in
      let regions = try Self.canvasRegions(db, viewID: CanvasScope.id)
      let members = try Self.mapEntries(db)
      var start = center
      var obstacles = members.map { CanvasFootprint.reserved($0) } + regions.map(\.frame)
      if let regionID {
        guard let region = regions.first(where: { $0.id == regionID }) else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.分组不存在)
        }
        start = CGPoint(x: region.frame.minX + BoardLayoutEngine.padding, y: region.frame.minY + BoardLayoutEngine.header)
        obstacles = members.filter { $0.regionID == regionID }.map { CanvasFootprint.reserved($0) }
          + regions.filter { $0.parentID == regionID }.map(\.frame)
      }
      var entries: [MapEntry] = [], edits: [RegionEdit] = []
      let bare = try BlackboardSettings.read(db, CanvasScope.id).enabled
      for index in 0..<max(1, staged.count) {
        var meta = BoardPlacement(presentation: bare ? .blackboardText : regionID == nil ? .stickyNote : .standard)
        meta.role = .note
        meta.pinnedByUser = true
        meta.tags = boardTags
        let size: CGSize
        if !staged.isEmpty {
          let (image, asset, _) = staged[index]
          try asset.register(db)
          meta.presentation = bare ? .blackboardImage : .imageCard
          meta.role = .image
          meta.imageAsset = asset.hash
          meta.aspect = image.aspect
          let width = bare ? image.nativeWidth : min(440, max(150, image.aspect * 220))
          size = CGSize(width: width, height: width / image.aspect + (bare ? 0 : 32))
        } else {
          size = BoardReadingText(title: title, body: body).size(for: .note, tags: boardTags)
        }
        let point: CGPoint
        if regionID != nil {
          point = CanvasFootprint.belowObstacles(CGRect(origin: start, size: size), obstacles: obstacles).origin
        } else {
          let origin = CGPoint(x: start.x - size.width / 2, y: start.y - size.height / 2)
          point = CanvasFootprint.available(near: origin, size: size, obstacles: obstacles,
            viewport: CGSize(width: 1200, height: 800))
        }
        let (entry, journal) = try Self.prepareManualBoardEntry(db, meta: meta, title: title, body: body,
          at: point, size: size, region: regionID, entryID: index == 0 ? firstEntryID : nil)
        entries.append(entry)
        edits += journal
        obstacles.append(CGRect(origin: point, size: size))
      }
      try saveRegionBatch(db, edits, title: CoreL10n.CardLinks.capture, id: agentBatch ?? writingID(),
        actor: agentBatch == nil ? "user" : "cli") {
        try Self.canvasNudge(db, cards: Set(entries.map(\.id)), regions: Set(regionID.map { [$0] } ?? []))
      }
      if let agentBatch, let entry = entries.first {
        try DirectAgentBatch(kind: .promotion, target: entry.id, canvas: CanvasScope.id).save(db, id: agentBatch)
      }
      for (entry, image) in zip(entries, staged) {
        if let ocr = image.2 { try Self.saveBoardOCR(db, ocr, for: entry) }
      }
      return entries
    }
  }

  public func capturePhoneNote(_ input: QuickNoteInput, at center: CGPoint) throws -> MapEntry {
    let status = QuickNoteInput.tags.first { $0.name == input.tag }
    let kind: BoardReviewMark.Kind?
    switch input.tag {
    case "待定": kind = .question
    case "风险": kind = .risk
    case "已定稿": kind = .approved
    default: kind = nil
    }
    let title = input.title.isEmpty ? String(input.body.prefix(80)) : input.title
    return try quickCaptureCard(title: title, body: input.body, status: status, reviewKind: kind, at: center)
  }

  public static var quickCaptureStatuses: [BoardTag] {
    ["待定", "已定稿", "风险", "砍项"].compactMap(BoardTag.statusPill)
  }

  public func addLinkedCard(from source: MapEntry, material: MapRelationMaterial, at point: CGPoint) throws -> MapEntry {
    if case .pdf(_, let anchor?) = material { try validate(anchor) }
    return try canvasDatabase.write { db in
      let batch = writingID()
      var meta = BoardPlacement(presentation: .stickyNote)
      meta.role = .note; meta.pinnedByUser = true
      let entry = try Self.addManualBoardEntry(db, meta: meta, title: CoreL10n.Status.新条目, body: "",
        at: point, size: BoardNode.Role.note.size, label: CoreL10n.Craft.linked, insertion: .atPointer, batch: batch)
      guard let version = try String.fetchOne(db, sql: "SELECT current_version_id FROM content_node WHERE id=?", arguments: [entry.target]) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.条目已移除)
      }
      let (_, relation) = try Self.newCanvasRelation(db, material, .writing(id: entry.target, version: version),
        kind: .related_to, reason: "", entrances: (source.id, entry.id))
      try appendCanvasOperations(db, [relation], to: batch)
      return entry
    }
  }

  @discardableResult public func addBoardChild(of entry: MapEntry, asChild: Bool) throws -> MapEntry {
    try canvasDatabase.write { db in
      let entries = try Self.mapEntries(db)
      guard let selected = entries.first(where: { $0.id == entry.id }), let board = selected.board,
        board.presentation == .compactNode else { throw AtlasStoreError.invalid(CoreL10n.Errors.请选择大纲条目) }
      var meta = BoardPlacement(presentation: .compactNode)
      meta.role = .outline; meta.boardID = board.boardID; meta.moduleKey = board.moduleKey; meta.pinnedByUser = true
      // A module already names a region. Enter on it starts the first row in that region.
      let child = asChild || board.role == .module
      meta.parent = child ? selected.id : board.parent
      let parent = CanvasFootprint.reserved(selected)
      let siblings = entries.filter { $0.board?.parent == meta.parent && $0.regionID == selected.regionID }.map { CanvasFootprint.reserved($0) }
      let obstacles = entries.map { CanvasFootprint.reserved($0) }
      let size = BoardReadingText(title: CoreL10n.Status.新条目, body: "").size(for: .outline, tags: [])
      var edits: [RegionEdit] = []
      let frame: CGRect
      if let id = selected.regionID, let region = try Self.boardRegions(db)[id] {
        frame = BoardLayoutEngine.insert(size: size, near: parent, after: siblings,
          avoiding: entries.filter { $0.regionID == id }.map { CanvasFootprint.reserved($0) }, asChild: child)
        let expanded = BoardLayoutEngine.enclosing(frame, in: region)
        if expanded != region { edits.append(try .patch(db, .region, id, try Self.regionGeometry(expanded))) }
      } else {
        frame = BoardLayoutEngine.insert(size: size, near: parent, after: siblings, avoiding: obstacles, asChild: child)
      }
      return try Self.addManualBoardEntry(db, meta: meta, title: CoreL10n.Status.新条目, body: "", at: frame.origin,
        size: size, label: child ? CoreL10n.Status.添加子条目 : CoreL10n.Status.添加同级条目, region: selected.regionID, edits: edits, insertion: .arranged)
    }
  }

  static func addManualBoardEntry(_ db: Database, meta: BoardPlacement, title: String, body: String,
                                         at origin: CGPoint, size: CGSize, label: String, region: String? = nil,
                                         edits: [RegionEdit] = [], insertion: BoardInsertion = .available, batch: String = UUID().uuidString) throws -> MapEntry {
    let point = insertion != .available ? origin : try CanvasFootprint.available(near: origin, size: size,
      obstacles: mapEntries(db).map { CanvasFootprint.reserved($0) } + Array(boardRegions(db).values),
      viewport: CGSize(width: 1200, height: 800))
    let (entry, journal) = try prepareManualBoardEntry(db, meta: meta, title: title, body: body,
      at: point, size: size, region: region)
    try saveRegionBatch(db, edits + journal, title: label, id: batch) {
      if insertion == .atPointer { return [] }
      return try Self.canvasNudge(db, cards: [entry.id], regions: Set(region.map { [$0] } ?? []))
    }
    return entry
  }

  static func prepareManualBoardEntry(_ db: Database, meta: BoardPlacement, title: String, body: String,
                                               at point: CGPoint, size: CGSize, region: String? = nil,
                                               entryID: String? = nil) throws -> (MapEntry, [RegionEdit]) {
    let target = writingID()
    try newBoardContent(db, id: target)
    let entry = MapEntry(id: entryID ?? writingID(), kind: "content", target: target, topic: region, x: point.x, y: point.y,
      readingWidth: size.width, readingHeight: size.height, expanded: false, board: meta)
    let content = try boardContentEdit(db, id: target, title: title, body: body, imageAsset: meta.imageAsset)
    return (entry, [content, try addBoardPlacement(entry)])
  }

  public func editBoardCard(_ entry: MapEntry, title: String, body: String, tags: [BoardTag]? = nil) throws {
    try canvasDatabase.write { db in
      let (edits, grew) = try Self.boardCardEdits(db, entry: entry, title: title, body: body, tags: tags)
      try saveRegionBatch(db, edits, title: CoreL10n.Status.编辑画布条目) {
        try Self.canvasNudge(db, cards: grew ? [entry.id] : [])
      }
    }
  }

  @discardableResult
  public func replaceBoardStatusTag(for entry: MapEntry, named name: String, with replacement: BoardTag?) throws -> Bool {
    try editBoardStatusTags(for: entry) { tags in
      guard tags.contains(where: { $0.name == name && $0.isStatus }) else { return tags }
      let nextTag = replacement.flatMap { proposed in BoardTag.statuses.first { $0.name == proposed.name } }
      guard replacement == nil || nextTag != nil, nextTag?.name != name else { return tags }
      return tags.compactMap { tag -> BoardTag? in
        if tag.name == name { return nextTag }
        if let nextTag {
          if tag.name == nextTag.name { return nil }
          if nextTag.isLifecycleStatus && tag.isLifecycleStatus { return nil }
        }
        return tag
      }
    }
  }

  @discardableResult
  public func finalizeBoardCard(_ entry: MapEntry) throws -> Bool {
    try editBoardStatusTags(for: entry) { tags in
      let names = Set(tags.map(\.name))
      guard BoardTag.finalizedStatuses.isDisjoint(with: names),
        names.contains("风险") || !BoardTag.pendingStatuses.isDisjoint(with: names) else { return tags }
      return BoardTag.applying(.init("已定稿", .sage), to: tags)
    }
  }

  private func editBoardStatusTags(for entry: MapEntry, change: ([BoardTag]) -> [BoardTag]) throws -> Bool {
    try canvasDatabase.write { db in
      let placement = try Self.placementState(db, entry.id)
      guard placement["content_id"] as? String == entry.target,
        let raw = placement["reader_state_json"] as? String,
        let card = try Self.boardCards(db, target: entry.target)[entry.target] else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.条目已移除)
      }
      let meta = try JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8))
      let tags = change(meta.tags)
      guard tags != meta.tags else { return false }
      let (edits, grew) = try Self.boardCardEdits(db, entry: entry, title: card.title, body: card.body, tags: tags)
      try saveRegionBatch(db, edits, title: CoreL10n.Boards.editStatus) {
        try Self.canvasNudge(db, cards: grew ? [entry.id] : [])
      }
      return true
    }
  }

  public func boardWidgetDescriptor(entry: MapEntry) throws -> BoardWidgetDescriptor? {
    try canvasDatabase.read { try Self.boardWidgetDescriptor($0, entry: entry) }
  }

  static func boardWidgetDescriptor(_ db: Database, entry: MapEntry) throws -> BoardWidgetDescriptor? {
    let placement = try placementState(db, entry.id)
    guard placement["content_id"] as? String == entry.target,
      let card = try boardCards(db, target: entry.target)[entry.target] else { return nil }
    return BoardWidgetDescriptor.extract(from: card.body).descriptor
  }

  public func updateBoardWidgetResult(entry: MapEntry, thumbnailData: Data?, updatedParams: [String: String]?) throws {
    try updateBoardWidgetResult(entry: entry, thumbnailData: thumbnailData, updatedParams: updatedParams, matching: nil)
  }

  public func updateBoardWidgetResult(entry: MapEntry, thumbnailData: Data?, updatedParams: [String: String]?,
                                      matching expected: BoardWidgetDescriptor?) throws {
    try updateBoardWidgetResults([(entry, thumbnailData, updatedParams, expected)])
  }

  public func updateBoardWidgetResults(_ results: [(entry: MapEntry, thumbnailData: Data?,
                                                    updatedParams: [String: String]?, matching: BoardWidgetDescriptor?)]) throws {
    try updateWorkspaceWidgetResults([canvasID: results])
  }

  public typealias WidgetResult = (entry: MapEntry, thumbnailData: Data?, updatedParams: [String: String]?, matching: BoardWidgetDescriptor?)
  private typealias PreparedWidgetResult = (MapEntry, BoardImage?, StagedAsset?, [String: String]?, BoardWidgetDescriptor?)

  public func updateWorkspaceWidgetResults(_ groups: [String: [WidgetResult]]) throws {
    let prepared = try groups.mapValues { results in
      try results.compactMap { result -> PreparedWidgetResult? in
        guard result.thumbnailData != nil || result.updatedParams?.isEmpty == false else { return nil }
        let image = try result.thumbnailData.map { try BoardImage.decode($0) }
        let asset = try image.map { try stageAsset($0.bytes, mime: $0.mime) }
        return (result.entry, image, asset, result.updatedParams, result.matching)
      }
    }
    guard prepared.values.contains(where: { !$0.isEmpty }) else { return }
    try canvasDatabase.write { db in
      // A content node can have placements on several canvases. Update the bound card's
      // params last so sibling previews are checked against the descriptor they were sent.
      let siblings = prepared.keys.filter { $0 != canvasID }.sorted()
      for id in siblings + [canvasID] {
        try CanvasScope.$id.withValue(id) { try applyWidgetResults(prepared[id] ?? [], db: db) }
      }
    }
  }

  private func applyWidgetResults(_ prepared: [PreparedWidgetResult], db: Database) throws {
    var edits: [RegionEdit] = []
    var resized = Set<String>()
    var versioned = Set<String>()
    for (entry, image, asset, updatedParams, expected) in prepared {
      let placement = try Self.placementState(db, entry.id)
      guard placement["content_id"] as? String == entry.target,
        let raw = placement["reader_state_json"] as? String,
        var meta = try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8)),
        let card = try Self.boardCards(db, target: entry.target)[entry.target],
        let descriptor = BoardWidgetDescriptor.extract(from: card.body).descriptor,
        expected.map({ descriptor == $0 }) ?? true else {
        throw AtlasStoreError.invalid(CoreL10n.Boards.widgetUnavailable)
      }
      let body = updatedParams.map { BoardWidgetDescriptor.updating(markdown: card.body, params: $0) } ?? card.body
      guard body.utf8.count <= 1_048_576 else { throw AtlasStoreError.invalid(CoreL10n.Boards.widgetParamsTooLarge) }
      let previous = meta.imageAsset
      if let asset, let image {
        try asset.register(db)
        meta.imageAsset = asset.hash
        meta.aspect = image.aspect
      }
      guard body != card.body || meta.imageAsset != previous else { continue }
      meta.pinnedByUser = true
      meta.layoutPinOnly = nil
      var fields: Fields = ["reader_state_json": try Self.mergedBoardState(raw, meta)]
      if previous == nil, meta.imageAsset != nil, meta.presentation != .imageCard, let height = placement["height"] as? Double {
        fields["height"] = height + 112
        resized.insert(entry.id)
      }
      if versioned.insert(entry.target).inserted {
        edits.append(try Self.boardContentEdit(db, id: entry.target, title: card.title, body: body,
          ocr: meta.imageAsset == previous ? card.ocr : nil, imageAsset: meta.imageAsset, preserveOrigins: true))
      }
      edits.append(try .patch(db, .placement, entry.id, fields))
    }
    guard !edits.isEmpty else { return }
    try saveRegionBatch(db, edits, title: CoreL10n.Boards.widgetSave) {
      try Self.canvasNudge(db, cards: resized)
    }
  }

  static func boardCardEdits(_ db: Database, entry: MapEntry, title: String, body: String,
                             tags: [BoardTag]?, actor: String = "user") throws -> ([RegionEdit], Bool) {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name.count <= 240, body.utf8.count <= 1_048_576,
      tags.map({ $0.count <= 12 && Set($0.map(\.name)).count == $0.count &&
        $0.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 40 } }) ?? true
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.请输入有效的标题) }
    let p = try Self.placementState(db, entry.id)
    guard p["content_id"] as? String == entry.target, let raw = p["reader_state_json"] as? String,
      var meta = try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8)) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.条目已移除)
    }
    let row = try Row.fetchOne(db, sql: """
      SELECT n.title,v.body_markdown FROM content_node n JOIN content_version v ON v.id=n.current_version_id WHERE n.id=?
      """, arguments: [entry.target])
    var edits: [RegionEdit] = []
    if row?["title"] as String? != name || row?["body_markdown"] as String? != body {
      edits.append(try Self.boardContentEdit(db, id: entry.target, title: name, body: body, imageAsset: meta.imageAsset, actor: actor,
        preserveOrigins: meta.pdfExcerptSource != nil))
    }
    let previousTags = meta.tags
    if let tags { meta.tags = BoardTag.normalized(tags) }
    guard !edits.isEmpty || meta.tags != previousTags else { return ([], false) }
    meta.pinnedByUser = true
    meta.layoutPinOnly = nil
    let previousMedia = meta.media
    if previousMedia != nil, body != row?["body_markdown"] as String? {
      guard let next = BoardMediaDescriptor.parse(body) else { throw AtlasStoreError.invalid(CoreL10n.Media.invalidMarkdown) }
      meta.media = next
    }
    var fields: Fields = ["reader_state_json": try Self.mergedBoardState(raw, meta)]
    var grew = false
    if let previousMedia, let next = meta.media, previousMedia.kind != next.kind {
      let currentHeight = p["height"] as? Double ?? previousMedia.preferredSize.height
      if currentHeight == previousMedia.preferredSize.height {
        fields["height"] = Double(next.preferredSize.height)
        grew = next.preferredSize.height > currentHeight
      }
    }
    if let role = meta.role, role.presentation == .compactNode || role == .note {
      let previous = BoardReadingText(title: row?["title"] ?? "", body: row?["body_markdown"] ?? "")
      let current = CGSize(width: p["width"] as? Double ?? role.size.width, height: p["height"] as? Double ?? role.size.height)
      // A user-sized note keeps its chosen dimensions.
      if current == previous.size(for: role, tags: previousTags) || current == role.size {
        let measured = BoardReadingText(title: name, body: body).size(for: role, tags: meta.tags)
        fields["width"] = Double(measured.width)
        fields["height"] = Double(measured.height)
        grew = measured.width > current.width || measured.height > current.height
      }
    }
    edits.append(try .patch(db, .placement, entry.id, fields))
    return (edits, grew)
  }

  public func saveBoardOCR(_ text: String, for entry: MapEntry) throws {
    try canvasDatabase.write { db in try Self.saveBoardOCR(db, text, for: entry) }
  }

  static func saveBoardOCR(_ db: Database, _ text: String, for entry: MapEntry) throws {
    guard let hash = entry.board?.imageAsset, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let asset = try String.fetchOne(db, sql: "SELECT sha256 FROM asset WHERE sha256=?", arguments: [hash])
    guard asset != nil else { return }
    try db.execute(sql: """
      INSERT OR IGNORE INTO workspace_settings(key,value_json,revision,updated_at) VALUES (?,json_quote(?),1,?)
      """, arguments: ["board.ocr." + hash, text, writingDate()])
    try db.execute(sql: """
      INSERT INTO index_outbox(entity_kind,entity_id,version_id,operation,created_at)
      SELECT 'content',id,current_version_id,'upsert',? FROM content_node WHERE id=? AND deleted_at IS NULL
      """, arguments: [writingDate(), entry.target])
  }

  static let boardOCRJoin = """
    LEFT JOIN workspace_settings image ON image.key='board.image-version.'||v.id
    LEFT JOIN workspace_settings ocr ON ocr.key='board.ocr.'||json_extract(image.value_json,'$')
    """
  static let boardOCRSQL = """
    coalesce(char(10)||char(10)||'识别文字（OCR）'||char(10)||(
      SELECT json_extract(ocr.value_json,'$') FROM content_version image_version
      LEFT JOIN workspace_settings image ON image.key='board.image-version.'||image_version.id
      LEFT JOIN workspace_settings ocr ON ocr.key='board.ocr.'||json_extract(image.value_json,'$')
      WHERE image_version.id=v.id),'')
    """
}
