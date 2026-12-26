import AppKit
import AtlasIPC
import GRDB
import PDFKit

public enum BlackboardGuides {
  private static func line(_ a: CGPoint, _ b: CGPoint, arrow: Bool = false) -> CanvasSketchElement {
    .init(kind: arrow ? .arrow : .line, points: [.init(a), .init(b)], strokeWidth: 1.2, roughness: 0)
  }

  private static func label(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat = 16) -> CanvasSketchElement {
    .init(kind: .text, points: [.init(x: x, y: y)], text: text, fontSize: size, roughness: 0)
  }

  public static func axes(origin: CGPoint, size: CGFloat = 320) -> [CanvasSketchElement] {
    guard origin.x.isFinite, origin.y.isFinite, (60...1200).contains(size) else { return [] }
    let cx = origin.x + size / 2, cy = origin.y + size / 2
    return [
      line(.init(x: origin.x, y: cy), .init(x: origin.x + size, y: cy), arrow: true),
      line(.init(x: cx, y: origin.y + size), .init(x: cx, y: origin.y), arrow: true),
      label("x", x: origin.x + size + 6, y: cy - 10),
      label("y", x: cx + 8, y: origin.y + 2),
      label("O", x: cx - 16, y: cy + 4, size: 15)
    ]
  }

  public static func table(origin: CGPoint, rows: Int = 3, columns: Int = 4) -> [CanvasSketchElement] {
    guard origin.x.isFinite, origin.y.isFinite, (1...30).contains(rows), (1...20).contains(columns) else { return [] }
    let width = CGFloat(columns * 80), height = CGFloat(rows * 40)
    var marks = [CanvasSketchElement]()
    for row in 0...rows {
      let y = origin.y + CGFloat(row * 40)
      marks.append(line(.init(x: origin.x, y: y), .init(x: origin.x + width, y: y)))
    }
    for column in 0...columns {
      let x = origin.x + CGFloat(column * 80)
      marks.append(line(.init(x: x, y: origin.y), .init(x: x, y: origin.y + height)))
    }
    return marks
  }

  public static func numberLine(origin: CGPoint, width: CGFloat = 420) -> [CanvasSketchElement] {
    guard origin.x.isFinite, origin.y.isFinite, width.isFinite, width >= 60 else { return [] }
    var marks = [line(origin, .init(x: origin.x + width, y: origin.y), arrow: true)]
    for tick in 1...9 {
      let x = origin.x + width * (CGFloat(tick) / 10)
      marks.append(line(.init(x: x, y: origin.y - 6), .init(x: x, y: origin.y + 6)))
    }
    marks.append(label("0", x: origin.x + width / 2 - 5, y: origin.y + 10))
    return marks
  }
}

public enum BlackboardScope {
  public static func verticalRange(for stop: BoardTourStop, in stops: [BoardTourStop],
                                   entries: [MapEntry]) -> ClosedRange<CGFloat>? {
    guard case .card(let id) = stop.targetKind, let entry = entries.first(where: { $0.id == id }),
      entry.y.isFinite else { return nil }
    let top = entry.y, frame = CanvasFootprint.displayed(entry)
    let targets = Set(stops.compactMap { stop -> String? in
      if case .card(let id) = stop.targetKind { return id }
      return nil
    })
    var next: CGFloat?
    for other in entries where other.id != id && targets.contains(other.id) {
      // A vertical cut cannot distinguish adjacent questions with overlapping rows.
      if abs(other.y - top) < 1 || (other.y <= frame.maxY && CanvasFootprint.displayed(other).maxY >= top) {
        return nil
      }
      if other.y > top { next = min(next ?? other.y, other.y) }
    }
    // Represent the exclusive boundary exactly, including for fractional coordinates.
    return top...(next?.nextDown ?? .greatestFiniteMagnitude)
  }

  public static func removingStrokes(in range: ClosedRange<CGFloat>,
                                     from strokes: [CanvasSketchElement]) -> [CanvasSketchElement] {
    strokes.filter { !range.contains($0.geometryBounds.minY) }
  }
}

public enum BlackboardSpace {
  static func valid(_ threshold: CGFloat, _ delta: CGFloat) -> Bool {
    threshold.isFinite && (40...10_000).contains(delta)
  }

  @discardableResult
  public static func shiftScratchpad(_ strokes: inout [CanvasSketchElement], belowY threshold: CGFloat,
                                     delta: CGFloat) -> Int {
    guard valid(threshold, delta) else { return 0 }
    var count = 0
    for index in strokes.indices where strokes[index].geometryBounds.minY >= threshold {
      strokes[index] = strokes[index].translated(by: CGSize(width: 0, height: delta))
      count += 1
    }
    return count
  }
}

extension LectureScratchpad {
  // Keep temporary ink out of board history. Only record the displacement and
  // affected IDs, so replay never resurrects cleared or committed strokes.
  struct SpaceShift: Codable {
    let batch: String
    let ids: Set<String>
    let delta: CGFloat
  }

  var spaceKey: String { "view." + key + ".space" }

  func replaySpace(_ db: Database, edit: RegionEdit, redo: Bool) throws {
    guard let json = (redo ? edit.after : edit.before)?["value_json"] as? String else { throw AgentFault.invalid }
    let shift = try JSONDecoder().decode(SpaceShift.self, from: Data(json.utf8))
    var strokes = try read(db)
    let offset = CGSize(width: 0, height: redo ? shift.delta : -shift.delta)
    var changed = false
    for index in strokes.indices where shift.ids.contains(strokes[index].id) {
      strokes[index] = strokes[index].translated(by: offset)
      changed = true
    }
    if changed { try replace(db, json: writingJSON(strokes)) }
  }
}

extension AtlasStore {
  // Read within the writer transaction so an append or shift never overwrites a newer route.
  func blackboardRoute(_ db: Database) throws -> BoardTourRoute? {
    let raw = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?",
      arguments: ["view." + boardTourKey]) ?? "null"
    return try JSONDecoder().decode(BoardTourRoute?.self, from: Data(raw.utf8))
  }

  @discardableResult
  public func insertBlackboardSpace(belowY threshold: CGFloat, delta: CGFloat = 600,
                                    batchID: String = UUID().uuidString) throws -> Int {
    guard BlackboardSpace.valid(threshold, delta) else { throw AgentFault.invalid }
    return try canvasDatabase.write { db in
      var edits = [RegionEdit]()
      for entry in try Self.mapEntries(db) where entry.y >= threshold {
        edits.append(try .patch(db, .placement, entry.id, ["y": entry.y + delta]))
      }
      var marks = try Self.canvasSketches(db)
      let shifted = BlackboardSpace.shiftScratchpad(&marks, belowY: threshold, delta: delta)
      let count = edits.count + shifted
      if shifted > 0 {
        edits += try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey, value: writingJSON(marks))
      }
      let pad = LectureScratchpad(store: self)
      var scratch = try pad.read(db)
      let ids = Set(scratch.lazy.filter { $0.geometryBounds.minY >= threshold }.map(\.id))
      if !ids.isEmpty {
        BlackboardSpace.shiftScratchpad(&scratch, belowY: threshold, delta: delta)
        try pad.replace(db, json: writingJSON(scratch))
        let shift = LectureScratchpad.SpaceShift(batch: batchID, ids: ids, delta: delta)
        edits += try BoardSpatialLayout.setting(db, key: pad.spaceKey, value: writingJSON(shift))
      }
      if var route = try blackboardRoute(db) {
        var changed = false
        for index in route.stops.indices {
          let stop = route.stops[index]
          guard case .viewport(let x, let y, let width, let height) = stop.targetKind, y >= threshold else { continue }
          var moved = BoardTourStop(id: stop.id, title: stop.title, speakerNote: stop.speakerNote,
            targetKind: .viewport(x: x, y: y + delta, width: width, height: height), curtain: stop.curtain)
          moved.fixedZoom = stop.fixedZoom
          moved.curtainSummary = stop.curtainSummary
          route.stops[index] = moved
          changed = true
        }
        if changed {
          edits += try BoardSpatialLayout.setting(db, key: "view." + boardTourKey, value: writingJSON(route))
        }
      }
      if !edits.isEmpty { try saveRegionBatch(db, edits, title: CoreL10n.Lecture.insertSpace, id: batchID) }
      return count + ids.count
    }
  }
}

public struct BlackboardImportResult: Sendable {
  public let batchID: String
  public let count: Int
  public let firstStopID: String
  public let firstFrame: CGRect
  public let ocrBatchID: String
}

public struct BlackboardProblemImport: Sendable {
  public var urls: [URL]
  public var workspaceHeight: CGFloat
  public var includeAxes, includeTable, appendBelowExisting: Bool

  public init(urls: [URL], workspaceHeight: CGFloat = 2400, includeAxes: Bool = false,
              includeTable: Bool = false, appendBelowExisting: Bool = true) {
    self.urls = urls
    self.workspaceHeight = workspaceHeight
    self.includeAxes = includeAxes
    self.includeTable = includeTable
    self.appendBelowExisting = appendBelowExisting
  }

  fileprivate struct Source {
    let asset: StagedAsset
    let title: String
    let aspect: Double
    let size: CGSize
  }

  // Stage one page at a time. The writer only needs placement metadata and immutable asset references.
  fileprivate func stage(in store: AtlasStore) throws -> [Source] {
    guard (0...100_000).contains(workspaceHeight), !urls.isEmpty else { throw AgentFault.invalid }
    var sources = [Source]()
    var total = 0
    func add(_ image: BoardImage, title: String) throws {
      total += image.bytes.count
      guard sources.count < 150, total <= 512_000_000 else { throw AgentFault.invalid }
      let asset = try store.stageAsset(image.bytes, mime: image.mime)
      let width = image.nativeWidth
      sources.append(Source(asset: asset, title: title, aspect: image.aspect,
        size: CGSize(width: width, height: width / image.aspect)))
    }
    for url in urls {
      guard url.isFileURL else { throw AgentFault.invalid }
      let name = String(BoardInlineMarkdown.oneLine(url.deletingPathExtension().lastPathComponent).prefix(210))
      if url.pathExtension.lowercased() == "pdf" {
        guard let document = PDFDocument(url: url), !document.isLocked else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.PDF没有可读取的页)
        }
        for index in 0..<document.pageCount {
          try autoreleasepool {
            guard let page = document.page(at: index), let image = try Self.render(page) else { return }
            try add(image, title: name + " · " + CoreL10n.Status.第页(String(index + 1)))
          }
        }
      } else {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try add(BoardImage.decode(data, extensionHint: url.pathExtension), title: name)
      }
    }
    guard !sources.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Errors.PDF没有可读取的页) }
    return sources
  }

  private static func render(_ page: PDFPage) throws -> BoardImage? {
    guard let reference = page.pageRef else { return nil }
    let crop = reference.getBoxRect(.cropBox).intersection(reference.getBoxRect(.mediaBox))
    guard !crop.isEmpty, crop.width.isFinite, crop.height.isFinite else { return nil }
    let rotated = page.rotation % 180 != 0
    let width = rotated ? crop.height : crop.width, height = rotated ? crop.width : crop.height
    let scale = min(2, 1440 / width, 8192 / height)
    let w = Int(ceil(width * scale)), h = Int(ceil(height * scale))
    guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let rect = CGRect(x: 0, y: 0, width: w, height: h)
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(rect)
    ctx.concatenate(reference.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
    ctx.drawPDFPage(reference)
    // Test rendered pixels instead of the text layer so scanned worksheets survive.
    guard let pixels = ctx.data, !isBlank(pixels, count: w * h) else { return nil }
    guard let bitmap = ctx.makeImage(),
      let data = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.无法保存图片) }
    return try BoardImage.decode(data, extensionHint: "png")
  }

  private static func isBlank(_ data: UnsafeMutableRawPointer, count: Int) -> Bool {
    let pixels = data.assumingMemoryBound(to: UInt32.self)
    for i in 0..<count where pixels[i] != UInt32.max { return false }
    return true
  }
}

extension AtlasStore {
  public func importBlackboardProblems(urls: [URL], workspaceHeight: CGFloat = 2400,
                                       includeAxes: Bool = false, includeTable: Bool = false) throws -> BlackboardImportResult {
    try importBlackboardProblems(.init(urls: urls, workspaceHeight: workspaceHeight,
      includeAxes: includeAxes, includeTable: includeTable))
  }

  public func importBlackboardProblems(_ request: BlackboardProblemImport) throws -> BlackboardImportResult {
    let sources = try request.stage(in: self)
    let result = try canvasDatabase.write { db in
      let route = try blackboardRoute(db) ?? BoardTourRoute(stops: [])
      var origin = CGPoint.zero
      if request.appendBelowExisting {
        let entries = try Self.mapEntries(db)
        let marks = try Self.canvasSketches(db) + LectureScratchpad(store: self).read(db)
        let regions = try Self.canvasRegions(db, viewID: canvasID)
        let bottoms = entries.map { CanvasFootprint.reserved($0).maxY } + marks.map { $0.bounds.maxY }
          + regions.map { $0.frame.maxY }
        if let bottom = bottoms.max() { origin.y = bottom + max(60, request.workspaceHeight) }
      }
      var problems = [BlackboardProblem]()
      for source in sources {
        let number = route.stops.count + problems.count + 1
        let title = String(format: "%02d · ", number) + source.title
        let frame = CGRect(origin: origin, size: source.size)
        var item = BlackboardProblem(aspect: source.aspect, title: title,
          tags: try BlackboardTopics.resolve(nil, text: title), frame: frame)
        var guide = CGPoint(x: frame.maxX + 60, y: frame.minY)
        if request.includeAxes {
          item.guides += BlackboardGuides.axes(origin: guide)
          guide.x += 320 + 72
        }
        if request.includeTable { item.guides += BlackboardGuides.table(origin: guide) }
        problems.append(item)
        origin.y = item.nextY(space: request.workspaceHeight)
      }
      let (_, stops, job) = try saveBlackboardProblems(db, problems, assets: sources.map(\.asset), route: route)
      return BlackboardImportResult(batchID: job.id, count: problems.count, firstStopID: stops[0].id,
        firstFrame: problems[0].frame, ocrBatchID: job.id)
    }
    DispatchQueue.main.async {
      NotificationCenter.default.post(name: .atlasAgentCommitted, object: self,
        userInfo: ["method": "blackboard.layout-problems"])
    }
    return result
  }
}
