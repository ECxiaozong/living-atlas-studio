import AppKit
import AtlasIPC
import CoreText
import PDFKit

public enum BlackboardHandout {
  public static func studentFacingTitle(_ raw: String) -> String {
    let cue = #/有余时|时间够|时间充裕|选讲|略讲|只讲思路|仅讲思路|备讲|备用|不讲|可跳过|跳过|教师|老师用|提词|提醒|课后/#
    guard raw.contains(cue) else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
    return raw.components(separatedBy: CharacterSet(charactersIn: "·|—")).compactMap { segment in
      var text = segment.trimmingCharacters(in: .whitespacesAndNewlines)
      while let suffix = text.firstMatch(of: #/\s*[(（][^()（）]*[)）]$/#), suffix.0.contains(cue) {
        text.removeSubrange(suffix.range)
      }
      return text.isEmpty || text.contains(cue) ? nil : text
    }.joined(separator: " · ")
  }
}

private struct HandoutLabel {
  let frame: CGRect
  let lines: [CTLine]
  let size, lineHeight: CGFloat
  let visibleLines: IndexSet

  let isProblem: Bool

  init(_ entry: MapEntry, _ card: BoardCard, isProblem: Bool = false) {
    self.isProblem = isProblem
    let box = CanvasFootprint.displayed(entry)
    let fontSize = entry.board?.lectureSize ?? 24
    let hex = entry.board?.inkHex ?? BlackboardSettings.inks[0]
    let text = card.body.isEmpty ? BlackboardHandout.studentFacingTitle(card.title) : card.body
    let value = NSMutableAttributedString()
    let ink = NSColor(cgColor: color(hex)) ?? .black
    let regular = NSFont.systemFont(ofSize: fontSize)
    let italic = NSFont(name: "TimesNewRomanPS-ItalicMT", size: fontSize) ?? regular
    func append(_ string: String, math: Bool = false) {
      let font = math ? italic : regular
      value.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: ink]))
    }
    // Keep math separate from Markdown so subscripts and multiplication survive.
    let digits = Array("⁰¹²³⁴⁵⁶⁷⁸⁹")
    var start = text.startIndex
    for match in text.matches(of: #/\$\$([^$]+)\$\$|\$([^$\n]+)\$/#) {
      append(BoardInlineMarkdown.plainText(String(text[start..<match.range.lowerBound])))
      let formula = String(match.1 ?? match.2 ?? "")
        .replacing(#/\\frac\{([^{}]+)\}\{([^{}]+)\}/#) { "(\($0.1))/(\($0.2))" }
        .replacing(#/\^(?:\{([0-9]+)\}|([0-9]))/#) { power in
          String((power.1 ?? power.2 ?? "").compactMap { $0.wholeNumberValue.map { digits[$0] } })
        }
        .replacing(#/\\text\{([^{}]+)\}/#) { String($0.1) }
        .replacingOccurrences(of: #"\triangle"#, with: "△")
        .replacingOccurrences(of: #"\angle"#, with: "∠")
        .replacingOccurrences(of: #"^\circ"#, with: "°")
      append(formula, math: true)
      start = match.range.upperBound
    }
    append(BoardInlineMarkdown.plainText(String(text[start...])))
    let typesetter = CTTypesetterCreateWithAttributedString(value)
    let string = value.string as NSString
    var visible = IndexSet()
    var offset = 0, wrapped = [CTLine]()
    while offset < value.length {
      let count = CTTypesetterSuggestLineBreak(typesetter, offset, max(1, box.width))
      guard count > 0 else { break }
      let text = string.substring(with: NSRange(location: offset, length: count))
      if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { visible.insert(wrapped.count) }
      wrapped.append(CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count)))
      offset += count
    }
    lines = wrapped
    size = fontSize
    lineHeight = ceil(fontSize * 1.3)
    visibleLines = visible
    frame = CGRect(origin: box.origin, size: CGSize(width: box.width,
      height: max(lineHeight, CGFloat(lines.count) * lineHeight)))
  }

  func hasText(from top: CGFloat, to bottom: CGFloat) -> Bool {
    guard frame.minY < bottom, frame.maxY > top else { return false }
    let first = max(0, Int(floor((top - frame.minY) / lineHeight)))
    let end = min(lines.count, Int(ceil((bottom - frame.minY) / lineHeight)))
    return first < end && visibleLines.intersects(integersIn: first..<end)
  }

  func breakBeforeLine(at y: CGFloat) -> CGFloat {
    guard y > frame.minY, y < frame.minY + CGFloat(lines.count) * lineHeight else { return y }
    return frame.minY + floor((y - frame.minY) / lineHeight) * lineHeight
  }

  func draw(_ context: CGContext, slice: CGRect) {
    context.saveGState()
    defer { context.restoreGState() }
    context.clip(to: frame)
    context.translateBy(x: frame.minX, y: frame.minY + size)
    context.scaleBy(x: 1, y: -1)
    context.textMatrix = .identity
    for (i, line) in lines.enumerated() {
      let offset = CGFloat(i) * lineHeight
      guard frame.minY + offset < slice.maxY, frame.minY + offset + lineHeight > slice.minY else { continue }
      context.textPosition = CGPoint(x: 0, y: -offset)
      CTLineDraw(line, context)
    }
  }
}

private func color(_ hex: String, _ opacity: CGFloat = 1) -> CGColor {
  let n = UInt32(hex.dropFirst(), radix: 16) ?? 0x1C2127
  return CGColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255,
    blue: CGFloat(n & 255) / 255, alpha: opacity)
}

/// An allow-list of student-visible material. No route notes, presenter state or review metadata.
private struct WorkPage {
  var problem: CGRect = .null
  var image: String?
  let strokes: [CanvasSketchElement]
  let labels: [HandoutLabel]
  var contentBounds: CGRect {
    let box = strokes.reduce(problem) { $0.union($1.bounds) }
    return labels.reduce(box) { $0.union($1.frame) }.integral
  }

  // Pack complete items whenever possible. Clip oversized strokes across contiguous
  // slices and skip vertical gaps without allocating empty pages.
  func slices() throws -> [CGRect] {
    let box = contentBounds
    let height: CGFloat = 2152
    guard box.height.isFinite, box.width.isFinite else { throw AgentFault.invalid }
    let items = (strokes.map(\.bounds) + labels.map(\.frame)).map(\.integral).sorted { $0.minY < $1.minY }
    var result = [CGRect]()
    func appendSlice(from top: CGFloat, to bottom: CGFloat) {
      var bounds = CGRect.null
      for stroke in strokes where stroke.bounds.minY < bottom && stroke.bounds.maxY > top {
        bounds = bounds.union(stroke.bounds)
      }
      for label in labels where label.hasText(from: top, to: bottom) {
        bounds = bounds.union(label.frame)
      }
      guard !bounds.isNull else { return }
      result.append(CGRect(x: bounds.integral.minX, y: top, width: bounds.integral.width, height: bottom - top))
    }
    var top = box.minY, bottom = top
    for rect in items {
      if rect.maxY > top + height, rect.minY >= bottom, bottom > top {
        appendSlice(from: top, to: bottom)
        top = rect.minY
      }
      bottom = max(bottom, rect.maxY)
      while bottom > top + height {
        // Keep a wrapped line together, even if a stroke continues onto the next page.
        let limit = top + height
        let cut = labels.reduce(limit) { min($0, $1.breakBeforeLine(at: limit)) }
        guard cut > top, result.count < 10_000 else { throw AgentFault.invalid }
        appendSlice(from: top, to: cut)
        top = cut
      }
    }
    if bottom > top { appendSlice(from: top, to: bottom) }
    return result
  }

  func render(_ context: CGContext, slice: CGRect, store: AtlasStore, includeInk: Bool) throws {
    let box = slice.insetBy(dx: -24, dy: -24)
    context.saveGState()
    defer { context.restoreGState() }
    context.translateBy(x: -box.minX, y: box.maxY)
    context.scaleBy(x: 1, y: -1)
    context.setFillColor(color(BlackboardSettings.paper))
    context.fill(box)
    let step = BlackboardSettings.grid
    context.setLineWidth(0.5)
    context.setStrokeColor(color("#8C8576", 0.07))
    for x in stride(from: ceil(box.minX / step) * step, through: box.maxX, by: step) {
      context.move(to: .init(x: x, y: box.minY))
      context.addLine(to: .init(x: x, y: box.maxY))
    }
    for y in stride(from: ceil(box.minY / step) * step, through: box.maxY, by: step) {
      context.move(to: .init(x: box.minX, y: y))
      context.addLine(to: .init(x: box.maxX, y: y))
    }
    context.strokePath()
    context.clip(to: slice)
    try draw(context, slice: slice, store: store, includeInk: includeInk)
  }

  func draw(_ context: CGContext, slice: CGRect, store: AtlasStore, printScale: CGFloat = 1, includeInk: Bool = true) throws {
    if let hash = image {
      let image = try store.readBoardImage(hash: hash)
      guard let bitmap = NSImage(data: image.bytes)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
      else { throw AgentFault.invalid }
      context.saveGState()
      context.setBlendMode(.multiply)
      context.translateBy(x: problem.minX, y: problem.maxY)
      context.scaleBy(x: 1, y: -1)
      context.draw(bitmap, in: CGRect(origin: .zero, size: problem.size))
      context.restoreGState()
    }
    for label in labels where slice.intersects(label.frame) { label.draw(context, slice: slice) }
    guard includeInk else { return }
    func label(_ text: String, at point: CGPoint, size: CGFloat, hex: String) {
      context.saveGState()
      defer { context.restoreGState() }
      context.translateBy(x: point.x, y: point.y + size)
      context.scaleBy(x: 1, y: -1)
      context.textMatrix = .identity
      for (i, line) in text.components(separatedBy: "\n").enumerated() {
        context.textPosition = CGPoint(x: 0, y: -CGFloat(i) * size * 1.3)
        let value = NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: size),
          .foregroundColor: NSColor(cgColor: color(hex)) ?? .black])
        CTLineDraw(CTLineCreateWithAttributedString(value), context)
      }
    }
    context.setLineJoin(.round)
    context.setLineCap(.round)
    for mark in strokes where slice.intersects(mark.bounds) {
      let hex = mark.lectureInk ?? mark.ink.hex
      context.saveGState()
      defer { context.restoreGState() }
      context.setAlpha(mark.inkOpacity)
      if mark.kind == .text {
        label(mark.text ?? "", at: mark.geometryBounds.origin, size: mark.textSize, hex: hex)
        continue
      }
      if mark.hasLabel { label(mark.text ?? "", at: mark.labelBounds.origin, size: mark.textSize, hex: hex) }
      let shape = CanvasSketchGeometry.compile(mark)
      if mark.effectiveFill == .solid, let fill = shape.fill {
        context.addPath(fill)
        context.setFillColor(color(hex, 0.16))
        context.fillPath()
      }
      if let hatch = shape.hachure {
        context.addPath(hatch)
        context.setStrokeColor(color(hex, 0.43))
        context.setLineWidth(mark.hatchWidth)
        context.strokePath()
      }
      context.addPath(shape.stroke)
      if shape.isFilledRibbon {
        context.setFillColor(color(hex))
        // Preserve pressure variation, but keep fine strokes legible after
        // reducing a broad blackboard to a phone-sized page.
        if printScale < 1, mark.kind == .freehand, mark.inkOpacity > 0.7,
           mark.strokeWidth * printScale < 1 {
          context.setStrokeColor(color(hex))
          context.setLineWidth(min(4, 1.15 / printScale - mark.strokeWidth))
          context.drawPath(using: .fillStroke)
        } else {
          context.fillPath()
        }
      } else {
        context.setLineWidth(mark.strokeWidth)
        context.setStrokeColor(color(hex))
        context.setLineDash(phase: 0, lengths: mark.dash)
        context.strokePath()
      }
    }
  }
}

public struct HandoutExportOptions: Codable, Equatable, Sendable {
  public enum Mode: String, Codable, CaseIterable, Sendable {
    case classroomNotes = "classroom_notes", completeHandout = "complete_handout", pureInk = "pure_ink", legacy
  }
  public enum Order: String, Codable, CaseIterable, Sendable { case taught, route, original }
  public var mode: Mode
  public var includeReferences, includeDiagrams, includeInk: Bool
  public var order: Order
  public var pageWidth: CGFloat
  public var sessionID: String?

  public init(mode: Mode = .classroomNotes, includeReferences: Bool = false, includeDiagrams: Bool? = nil,
              includeInk: Bool = true, order: Order = .taught, pageWidth: CGFloat = 1080, sessionID: String? = nil) {
    self.mode = mode
    self.includeReferences = includeReferences
    self.includeDiagrams = includeDiagrams ?? (mode != .pureInk)
    self.includeInk = includeInk
    self.order = order
    self.pageWidth = pageWidth
    self.sessionID = sessionID
  }
}

public struct ProblemPageRange: Codable, Equatable, Sendable {
  public let problemID: String
  public let stopID: String?
  public let title: String
  public let startPage, endPage, strokeCount: Int
  public let hasReference: Bool
  public let diagramCount: Int

  var value: AgentValue {
    .object(["problem_id": .string(problemID), "stop_id": .optional(stopID), "title": .string(title),
      "start_page": .count(startPage), "end_page": .count(endPage), "stroke_count": .count(strokeCount),
      "has_reference": .bool(hasReference), "diagram_count": .count(diagramCount)])
  }
}

public struct HandoutExportResult: Codable, Equatable, Sendable {
  public let output: String
  public let pageCount: Int
  public let mode: HandoutExportOptions.Mode
  public let problems: [ProblemPageRange]

  var value: AgentValue {
    .object(["output": .string(output), "pages": .count(pageCount), "mode": .string(mode.rawValue),
      "problems": .list(problems.map(\.value))])
  }
}

private struct HandoutBlock {
  var bounds: CGRect
  var marks = [CanvasSketchElement]()
  var image: String?
  var label: (HandoutLabel, Int)?

  func draw(_ ctx: CGContext, store: AtlasStore, scale: CGFloat) throws {
    if let (label, index) = label {
      ctx.saveGState()
      ctx.translateBy(x: bounds.minX, y: bounds.minY + label.size)
      ctx.scaleBy(x: 1, y: -1)
      ctx.textMatrix = .identity
      ctx.textPosition = .zero
      CTLineDraw(label.lines[index], ctx)
      ctx.restoreGState()
    } else {
      try WorkPage(problem: bounds, image: image, strokes: marks, labels: []).draw(ctx, slice: bounds, store: store, printScale: scale)
    }
  }
}

private struct HandoutPage {
  static func margin(for size: CGSize) -> CGFloat { size.width * 0.07 }

  let size: CGSize
  var cards = [CGRect]()
  var legacy: (WorkPage, CGRect)?
  var blocks = [(items: [HandoutBlock], offset: CGPoint, scale: CGFloat)]()
  var drawingOrder = [String: Int]()
  var header = ""
  var footer = ""

  func render(_ ctx: CGContext, store: AtlasStore, number: Int, total: Int, includeInk: Bool = true) throws {
    if let (work, slice) = legacy { return try work.render(ctx, slice: slice, store: store, includeInk: includeInk) }
    ctx.setFillColor(color("#FFFFFF"))
    ctx.fill(CGRect(origin: .zero, size: size))
    let margin = Self.margin(for: size)
    func caption(_ text: String, top: CGFloat, size font: CGFloat, right: Bool) {
      let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: font, weight: top == margin ? .semibold : .medium),
        .foregroundColor: NSColor(cgColor: color(top == margin ? "#1E2B37" : "#787166"))!]
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style))
      let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: style))
      let width = size.width - margin * 2
      ctx.textMatrix = .identity
      ctx.textPosition = CGPoint(x: margin + (right ? CTLineGetPenOffsetForFlush(line, 1, width) : 0), y: size.height - top)
      CTLineDraw(CTLineCreateTruncatedLine(line, width, .middle, ellipsis) ?? line, ctx)
    }
    caption(header, top: margin, size: size.width * 0.026, right: false)
    caption(footer, top: size.height - margin * 0.65, size: size.width * 0.016, right: false)
    caption("\(number) / \(total)", top: size.height - margin * 0.65, size: size.width * 0.016, right: true)
    let ruleY = size.height - margin * 1.35
    ctx.setFillColor(color("#E5DFD3"))
    ctx.fill(CGRect(x: margin, y: ruleY, width: size.width - margin * 2, height: 0.5))
    ctx.fill(CGRect(x: margin, y: margin * 1.2, width: size.width - margin * 2, height: 0.5))
    ctx.setFillColor(color("#C59E5F"))
    ctx.fill(CGRect(x: margin, y: ruleY - 0.5, width: margin * 0.8, height: 1.5))
    // Paint behind all content, in page coordinates so the border stays 0.75 pt at any scale.
    ctx.setFillColor(color("#F9F7F2"))
    ctx.setStrokeColor(color("#E3DDD0"))
    ctx.setLineWidth(0.75)
    for card in cards {
      ctx.addPath(CGPath(roundedRect: card, cornerWidth: 6, cornerHeight: 6, transform: nil))
      ctx.drawPath(using: .fillStroke)
    }
    for block in blocks {
      ctx.saveGState()
      ctx.translateBy(x: block.offset.x, y: size.height - block.offset.y)
      ctx.scaleBy(x: block.scale, y: -block.scale)
      for item in block.items where includeInk || item.marks.isEmpty { try item.draw(ctx, store: store, scale: block.scale) }
      ctx.restoreGState()
    }
  }
}

private struct HandoutPlan {
  var pages = [HandoutPage]()
  var ranges = [ProblemPageRange]()
  let sessionID: String?

  init(_ snapshot: LessonSnapshot, _ options: HandoutExportOptions) throws {
    guard (240...8192).contains(options.pageWidth) else { throw AgentFault.invalid }
    sessionID = snapshot.session?.id
    var units = snapshot.units
    switch options.order {
    case .route: break
    case .original:
      units.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    case .taught:
      let order = Dictionary(uniqueKeysWithValues: snapshot.taught.enumerated().map { ($1, $0) })
      units.sort { (order[$0.problemID] ?? .max) < (order[$1.problemID] ?? .max) }
    }
    let noActivity = snapshot.session == nil && units.allSatisfy { $0.strokes.isEmpty }
    for unit in units {
      if options.mode == .classroomNotes, unit.primary != nil, !snapshot.taught.contains(unit.problemID),
         !noActivity { continue }
      let start = pages.count
      let pure = options.mode == .pureInk
      let marks = Self.trimTaps(unit.strokes).filter { mark in
        if unit.guideIDs.contains(mark.id) { return !pure && options.includeDiagrams && options.includeInk }
        if mark.diagramID != nil { return options.includeDiagrams }
        return options.includeInk
      }
      var images = [MapEntry](), labels = [HandoutLabel](), references = [MapEntry]()
      func include(_ entry: MapEntry) {
        if BlackboardProblemOwnership.image(entry) { images.append(entry) }
        else if let card = snapshot.cards[entry.target] { labels.append(HandoutLabel(entry, card, isProblem: entry.id == unit.primary?.id)) }
      }
      if let e = unit.primary, !pure || e.board?.presentation == .blackboardText { include(e) }
      for item in unit.materials {
        switch item.role {
        case .reference:
          if options.includeReferences && !pure { references.append(item.entry) }
        case .diagram: if options.includeDiagrams { include(item.entry) }
        default: if !pure || !BlackboardProblemOwnership.image(item.entry) { include(item.entry) }
        }
      }
      if images.isEmpty && labels.isEmpty && marks.isEmpty && references.isEmpty { continue }
      if options.mode == .legacy && images.count <= 1 && references.isEmpty {
        let work = WorkPage(problem: images.first.map { CanvasFootprint.displayed($0) } ?? .null,
          image: images.first?.board?.imageAsset, strokes: marks, labels: labels)
        let slices = try images.isEmpty ? work.slices() : [work.contentBounds]
        for slice in slices {
          let size = slice.insetBy(dx: -24, dy: -24).size
          guard size.width <= 100_000, size.height <= 100_000 else { throw AgentFault.invalid }
          pages.append(HandoutPage(size: size, legacy: (work, slice)))
        }
      } else {
        let size = CGSize(width: options.pageWidth, height: (options.pageWidth * sqrt(2)).rounded())
        var blocks = [HandoutBlock]()
        func labelLines(_ label: HandoutLabel) -> [HandoutBlock] {
          label.visibleLines.map { i in
            let width = CTLineGetTypographicBounds(label.lines[i], nil, nil, nil)
            let box = CGRect(x: label.frame.minX, y: label.frame.minY + CGFloat(i) * label.lineHeight,
              width: max(1, width), height: label.lineHeight)
            return HandoutBlock(bounds: box, label: (label, i))
          }
        }
        for label in labels { blocks += labelLines(label) }
        // Keep each inline diagram intact, including detached annotations.
        var diagrams = [String: [CanvasSketchElement]]()
        for mark in marks {
          if let id = mark.diagramID { diagrams[id, default: []].append(mark) }
          else if mark.kind == .text {
            let layout = mark.textLayout
            for (i, line) in layout.lines.enumerated() where !line.isEmpty {
              var part = mark
              part.text = line
              part.points[0].y += CGFloat(i) * layout.lineHeight
              blocks.append(.init(bounds: part.bounds, marks: [part]))
            }
          } else {
            let pad = max(2, mark.strokeWidth)
            let simple = mark.kind == .freehand || (mark.kind == .line && !mark.hasLabel && mark.roughness == 0)
            let box = simple ? mark.geometryBounds.insetBy(dx: -pad, dy: -pad) : mark.bounds
            blocks.append(.init(bounds: box, marks: [mark]))
          }
        }
        for key in diagrams.keys.sorted() {
          let parts = diagrams[key]!
          blocks.append(.init(bounds: parts.reduce(.null) { $0.union($1.bounds) }, marks: parts))
        }
        var flows = [[HandoutBlock]]()
        for image in images {
          guard let hash = image.board?.imageAsset else { throw AgentFault.invalid }
          let frame = CanvasFootprint.displayed(image)
          let overlay = blocks.filter { frame.intersects($0.bounds) }
          blocks.removeAll { frame.intersects($0.bounds) }
          flows.append([.init(bounds: frame, image: hash)] + overlay)
        }
        flows.append(blocks)
        for reference in references {
          if let hash = reference.board?.imageAsset {
            flows.append([.init(bounds: CanvasFootprint.displayed(reference), image: hash)])
          } else if let card = snapshot.cards[reference.target] {
            flows.append(labelLines(HandoutLabel(reference, card)))
          }
        }
        pages += try Self.paginate(flows, size: size)
      }
      guard pages.count > start else { continue }
      let clean = BlackboardHandout.studentFacingTitle(unit.title)
      let title = clean.isEmpty ? CoreL10n.Lecture.problem(ranges.count + 1) : clean
      let order = Dictionary(marks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: min)
      for index in start..<pages.count {
        pages[index].drawingOrder = order
        switch options.mode {
        case .classroomNotes: pages[index].footer = CoreL10n.Lecture.notes
        case .completeHandout: pages[index].footer = CoreL10n.Lecture.handout
        case .pureInk: pages[index].footer = CoreL10n.Lecture.ink
        case .legacy: break
        }
        pages[index].header = index == start ? title : CoreL10n.Lecture.continued(title, index - start + 1, pages.count - start)
      }
      ranges.append(.init(problemID: unit.problemID, stopID: unit.stopID, title: title, startPage: start + 1,
        endPage: pages.count, strokeCount: marks.filter { $0.diagramID == nil && !unit.guideIDs.contains($0.id) }.count,
        hasReference: unit.hasReference, diagramCount: options.includeDiagrams ? unit.diagramCount : 0))
    }
    guard !pages.isEmpty else {
      if options.mode == .legacy { throw AgentFault.invalid }
      throw AgentFault("NO_HANDOUT_CONTENT", CoreL10n.Lecture.emptyHandout)
    }
  }

  private static func trimTaps(_ marks: [CanvasSketchElement]) -> [CanvasSketchElement] {
    // Render bounds include handles and stroke padding. Test the pen samples instead.
    let boxes = marks.map(\.geometryBounds)
    return marks.indices.compactMap { i in
      let mark = marks[i], box = boxes[i]
      guard mark.isClassroomTap else { return mark }
      let nearby = boxes.indices.contains { j in
        guard i != j, !marks[j].isClassroomTap else { return false }
        let other = boxes[j]
        let dx = max(0, box.minX - other.maxX, other.minX - box.maxX)
        let dy = max(0, box.minY - other.maxY, other.minY - box.maxY)
        return hypot(dx, dy) <= 120
      }
      return nearby ? mark : nil
    }
  }

  /// A wide canvas can have several independent calculations at the same y.
  /// Link nearby strokes before compacting whitespace. Keep touching strokes
  /// together even if the resulting figure is wider than the reading target.
  private static func writingGroups(_ items: [HandoutBlock], width: CGFloat) -> [[HandoutBlock]]? {
    guard items.count >= 60, items.count <= 12000, items.allSatisfy({
      $0.marks.count == 1 && $0.marks[0].diagramID == nil && $0.marks[0].kind == .freehand
    }) else { return nil }
    let boxes = items.map(\.bounds)
    let canvas = boxes.reduce(CGRect.null) { $0.union($1) }
    let sizes = boxes.map { max($0.width, $0.height) }.sorted()
    let pen = max(24, min(160, sizes[sizes.count / 2]))
    let target = max(width * 1.65, pen * 48)
    guard canvas.width > target * 1.25 else { return nil }

    struct Link {
      let a, b: Int
      let gap, cost: CGFloat
    }
    var links = [Link]()
    var open = [Int]()
    for i in boxes.indices.sorted(by: { (boxes[$0].minY, $0) < (boxes[$1].minY, $1) }) {
      let box = boxes[i]
      let radius = pen * 4.5
      open.removeAll { boxes[$0].maxY < box.minY - radius }
      for j in open {
        let other = boxes[j]
        let dx = max(0, box.minX - other.maxX, other.minX - box.maxX)
        let dy = max(0, box.minY - other.maxY)
        let gap = hypot(dx, 1.25 * dy)
        if gap > radius { continue }
        // Prefer neighbours written together over a later pass in the next column.
        let cost = gap == 0 ? 0 : gap + min(5, CGFloat(abs(i-j)) / 12) * pen
        links.append(Link(a: i, b: j, gap: gap, cost: cost))
        if links.count > 200_000 { return nil }
      }
      open.append(i)
    }
    var parent = Array(items.indices), bounds = boxes
    var counts = Array(repeating: 1, count: items.count)
    func root(_ i: Int) -> Int {
      var p = i
      while parent[p] != p { p = parent[p] }
      return p
    }
    for link in links.sorted(by: { $0.cost < $1.cost }) {
      var a = root(link.a), b = root(link.b)
      if a == b { continue }
      if counts[a] < counts[b] { swap(&a, &b) }
      let joined = bounds[a].union(bounds[b])
      let small = counts[b] < 30
      if link.gap > 0 && (joined.width > target * (small ? 1.45 : 1) ||
          joined.height > target * 1.3 || (!small && link.gap > pen * 2.4)) { continue }
      parent[b] = a
      bounds[a] = joined
      counts[a] += counts[b]
    }
    let groups = Dictionary(grouping: items.indices, by: root).values
    guard groups.count > 1, groups.count <= items.count / 8 else { return nil }
    // Use the median writing position so a late circle or correction does not
    // move the entire derivation. Preserve the original order inside each group.
    return groups.sorted { $0[$0.count / 2] < $1[$1.count / 2] }.map { group in
      group.map { items[$0] }
    }
  }

  // Separate at whitespace first. An indivisible object is scaled uniformly, never clipped.
  private static func paginate(_ flows: [[HandoutBlock]], size: CGSize) throws -> [HandoutPage] {
    let margin = HandoutPage.margin(for: size), top = margin * 1.8, bottom = size.height - margin * 1.35
    let width = size.width - margin * 2, height = bottom - top
    struct Band {
      let items: [HandoutBlock]
      let box: CGRect
      let scale, gap: CGFloat
      let artwork: Bool
      var height: CGFloat { box.height * scale }
    }
    var bands = [Band]()
    func append(_ items: [HandoutBlock], box: CGRect, tight: Bool) throws {
      guard !items.isEmpty else { return }
      guard box.width.isFinite, box.height.isFinite, !box.isEmpty else { throw AgentFault.invalid }
      if box.width > size.width * 1.25 && items.count > 1 {
        let sorted = items.sorted { $0.bounds.minX < $1.bounds.minX }
        var start = 0, column = CGRect.null
        for (i, item) in sorted.enumerated() {
          if !column.isNull && item.bounds.minX - column.maxX >= 140 {
            try append(Array(sorted[start..<i]), box: column, tight: tight)
            start = i
            column = .null
          }
          column = column.union(item.bounds)
        }
        if start > 0 {
          try append(Array(sorted[start...]), box: column, tight: tight)
          return
        }
      }
      let pen = items.filter { $0.marks.first?.kind == .freehand }
      let artwork = items.contains { $0.image != nil } || pen.count >= 8
      var scale = min(1, width / box.width)
      if pen.count >= 5, !items.contains(where: { $0.image != nil }) {
        let sizes = pen.map { max($0.bounds.width, $0.bounds.height) }.sorted()
        scale = min(scale, width * 0.033 / max(1, sizes[sizes.count / 2]))
      }
      if items.contains(where: { $0.image != nil }), box.height * scale > height * 0.65 {
        scale = min(scale, max(0.68, height * 0.65 / box.height))
      }
      if !tight && box.height * scale > height && items.count > 1 {
        try group(items, tight: true)
        return
      }
      bands.append(Band(items: items, box: box, scale: min(scale, height / box.height), gap: tight ? 0 : (artwork ? 36 : 20), artwork: artwork))
    }
    func group(_ items: [HandoutBlock], tight: Bool) throws {
      var cluster = [HandoutBlock](), box = CGRect.null
      for item in items.sorted(by: { $0.bounds.minY < $1.bounds.minY }) {
        if !box.isNull && item.bounds.minY >= box.maxY + (tight ? 0 : 18) {
          try append(cluster, box: box, tight: tight)
          cluster = []
          box = .null
        }
        box = box.union(item.bounds)
        cluster.append(item)
      }
      try append(cluster, box: box, tight: tight)
    }
    for flow in flows where !flow.isEmpty {
      if let pieces = writingGroups(flow, width: width) {
        for piece in pieces {
          let box = piece.reduce(CGRect.null) { $0.union($1.bounds) }
          try append(piece, box: box, tight: false)
        }
      } else {
        try group(flow, tight: false)
      }
    }

    // Compare legal breaks across a whole problem. Two reasonably filled pages
    // are easier to read than a packed page followed by one stray line.
    struct Break {
      var end = 0
      var cost = CGFloat.infinity
      var fit: CGFloat = 1
      var gapScale: CGFloat = 1
    }
    var plan = Array(repeating: Break(), count: bands.count + 1)
    plan[bands.count].cost = 0
    for start in bands.indices.reversed() {
      var content: CGFloat = 0, gaps: CGFloat = 0
      var hasArtwork = false
      for i in start..<bands.count {
        let band = bands[i]
        if i > start { gaps += bands[i-1].gap }
        hasArtwork = hasArtwork || band.artwork
        content += band.height
        if content > height / 0.88 + 1 { break }
        let spacing = gaps > 0 ? min(1, max(0.4, (height - content) / gaps)) : 1
        let fit = min(1, (height - gaps * spacing) / max(0.001, content))
        if fit < 0.88 { break }
        // Do not progressively shrink a long run of otherwise uniform pages.
        if fit < 0.9999 && i+1 < bands.count && !hasArtwork { continue }
        let blank = max(0, 1 - (content * fit + gaps * spacing) / height)
        let cost = plan[i+1].cost + 1 + blank * blank + (1 - fit) * 4
        if cost < plan[start].cost {
          plan[start] = Break(end: i+1, cost: cost, fit: fit, gapScale: spacing)
        }
      }
    }
    var result = [HandoutPage]()
    var start = 0
    while start < bands.count {
      let layout = plan[start]
      guard layout.end > start else { throw AgentFault.invalid }
      var page = HandoutPage(size: size), y = top
      for band in bands[start..<layout.end] {
        let fit = band.scale * layout.fit
        let center = (band.artwork && band.box.width >= width * 0.45) ||
          band.items.contains { $0.marks.first?.kind == .freehand }
        let inset = center ? (width - band.box.width * fit) / 2 : 0
        let offset = CGPoint(x: margin + inset - band.box.minX * fit, y: y - band.box.minY * fit)
        let material = band.items.reduce(CGRect.null) { box, item in
          guard item.image != nil || item.marks.first?.diagramID != nil || item.label?.0.isProblem == true else { return box }
          return box.union(item.bounds)
        }
        if !material.isNull {
          let card = CGRect(x: offset.x + material.minX * fit, y: size.height - offset.y - material.maxY * fit,
            width: material.width * fit, height: material.height * fit)
          let pad = min(6, margin * 0.10)
          page.cards.append(card.insetBy(dx: -pad, dy: -pad))
        }
        page.blocks.append((band.items, offset, fit))
        y += band.height * layout.fit + band.gap * layout.gapScale
      }
      result.append(page)
      start = layout.end
    }
    return result
  }
}

extension AtlasStore {
  // Legacy clients depend on tight media boxes, including on text-only boards.
  public func exportHandout(to destination: URL, overwrite: Bool = false) throws -> Int {
    try exportHandout(to: destination, options: .init(mode: .legacy, order: .original), overwrite: overwrite).pageCount
  }

  private func handoutPlan(_ options: HandoutExportOptions, currentLesson: ClassroomLessonSession?) throws -> HandoutPlan {
    let snapshot = try lessonSnapshot(options.sessionID, allSessions: options.mode != .classroomNotes, currentLesson: currentLesson)
    return try HandoutPlan(snapshot, options)
  }

  public func previewHandout(options: HandoutExportOptions, currentLesson: ClassroomLessonSession? = nil) throws -> HandoutExportResult {
    let plan = try handoutPlan(options, currentLesson: currentLesson)
    return .init(output: "", pageCount: plan.pages.count, mode: options.mode, problems: plan.ranges)
  }

  public func exportHandout(to destination: URL, options: HandoutExportOptions, overwrite: Bool = false,
                            currentLesson: ClassroomLessonSession? = nil) throws -> HandoutExportResult {
    let format = destination.pathExtension.lowercased()
    guard ["pdf","html"].contains(format), destination.isFileURL else { throw AgentFault.invalid }
    let plan = try handoutPlan(options, currentLesson: currentLesson)
    let result = HandoutExportResult(output: destination.path, pageCount: plan.pages.count, mode: options.mode, problems: plan.ranges)
    let data: Data
    if format == "pdf" {
      let buffer = NSMutableData()
      guard let sink = CGDataConsumer(data: buffer), let pdf = CGContext(consumer: sink, mediaBox: nil, nil)
      else { throw AgentFault.invalid }
      for (i, page) in plan.pages.enumerated() {
        try autoreleasepool {
          var box = CGRect(origin: .zero, size: page.size)
          pdf.beginPage(mediaBox: &box)
          defer { pdf.endPage() }
          try page.render(pdf, store: self, number: i + 1, total: plan.pages.count)
        }
      }
      pdf.closePDF()
      // PDFKit can reuse the original byte stream when only its outline changed.
      // Reassemble the rendered vector pages to force serialization of the new tree.
      guard let rendered = PDFDocument(data: buffer as Data), rendered.pageCount == plan.pages.count else {
        throw AgentFault.invalid
      }
      let document = PDFDocument()
      for index in plan.pages.indices {
        guard let page = rendered.page(at: index) else { throw AgentFault.invalid }
        document.insert(page, at: index)
      }
      let outline = PDFOutline()
      for (i, range) in plan.ranges.enumerated() {
        guard let page = document.page(at: range.startPage - 1) else { throw AgentFault.invalid }
        let bookmark = PDFOutline()
        bookmark.label = range.title
        bookmark.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: page.bounds(for: .mediaBox).maxY))
        outline.insertChild(bookmark, at: i)
      }
      document.outlineRoot = outline
      guard let bytes = document.dataRepresentation(),
            PDFDocument(data: bytes)?.outlineRoot?.numberOfChildren == plan.ranges.count else { throw AgentFault.invalid }
      data = bytes
    } else {
      var html = HandoutHTML.header(plan.pages[0].header, width: options.pageWidth, ranges: plan.ranges)
      let anchors = Dictionary(uniqueKeysWithValues: plan.ranges.enumerated().map { ($1.startPage, $0 + 1) })
      for (i, page) in plan.pages.enumerated() {
        try autoreleasepool {
          let box = page.size
          let scale = min(2, 8192 / max(box.width,box.height), sqrt(16_000_000 / (box.width * box.height)))
          guard let ctx = CGContext(data: nil, width: Int(ceil(box.width * scale)), height: Int(ceil(box.height * scale)),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
          else { throw AgentFault.invalid }
          ctx.scaleBy(x: CGFloat(ctx.width) / box.width, y: CGFloat(ctx.height) / box.height)
          try page.render(ctx, store: self, number: i + 1, total: plan.pages.count, includeInk: false)
          guard let image = ctx.makeImage(), let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
          else { throw AgentFault.invalid }
          html += HandoutHTML.section(page, number: i + 1, problem: anchors[i + 1], png: bytes)
        }
      }
      html += HandoutHTML.script
      data = Data(html.utf8)
    }
    if overwrite { try data.write(to: destination, options: .atomic) }
    else {
      let temporary = destination.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
      try data.write(to: temporary, options: .withoutOverwriting)
      defer { try? FileManager.default.removeItem(at: temporary) }
      try FileManager.default.moveItem(at: temporary, to: destination)
    }
    try recordHandout(result, sessionID: plan.sessionID)
    return result
  }
}

private enum HandoutHTML {
  typealias L = CoreL10n.Plot

  static func escaped(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
  }

  static func header(_ title: String, width: CGFloat, ranges: [ProblemPageRange]) -> String {
    var navigation = ""
    if ranges.count >= 2 {
      navigation = #"<nav class="toc-bar" aria-label="\#(L.toc)">"#
      for (index, range) in ranges.enumerated() {
        navigation += """
          <a href="#problem-\(index + 1)"><span>\(escaped(range.title))</span><small>\(L.page(range.startPage))</small></a>
          """
      }
      navigation += "</nav>"
    }
    return """
    <!doctype html><html lang="\(CoreL10n.language)"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1"><title>\(escaped(title))</title>
    <style>
    :root{--desk:#EFECE6;--paper:#FBF8F2;--ink:#302b24;--line:#d8cbb5;--chip:#f5efe2;--gold:#7A561E;scroll-behavior:smooth}
    @media (prefers-color-scheme: dark){:root:not([data-theme="light"]){--desk:#181A1D;--paper:#20262C;--ink:#F2EFE9;
      --line:#525960;--chip:#303840;--gold:#E2B55A;--sun:inline;--moon:none}}
    :root[data-theme="dark"]{--desk:#181A1D;--paper:#20262C;--ink:#F2EFE9;
      --line:#525960;--chip:#303840;--gold:#E2B55A;--sun:inline;--moon:none}
    @media (prefers-reduced-motion: reduce){:root{scroll-behavior:auto}}
    body{margin:0;background:var(--desk);color:var(--ink);font:14px system-ui,sans-serif}
    .toolbar{position:sticky;top:0;z-index:2;display:flex;align-items:center;justify-content:flex-end;
      gap:10px;padding:8px max(12px,calc((100% - \(width)px)/2));background:var(--paper);border-bottom:1px solid var(--line)}
    .toc-bar{display:flex;flex:1;gap:8px;overflow-x:auto;scrollbar-width:thin}
    .toc-bar a{display:flex;align-items:center;gap:10px;flex:none;white-space:nowrap;text-decoration:none;
      color:inherit;border:1px solid var(--line);padding:6px 12px;border-radius:20px}
    .toc-bar span{max-width:min(44vw,26em);overflow:hidden;text-overflow:ellipsis}
    .toc-bar small{color:var(--gold);font-variant-numeric:tabular-nums}
    .theme-toggle{flex:none;font-size:19px}.sun{display:var(--sun,none)}.moon{display:var(--moon,inline)}
    section{scroll-margin-top:74px;max-width:\(width)px;margin:24px auto;background:#fff;box-shadow:0 5px 22px #49351f16;border:1px solid var(--line)}
    .page{position:relative} img,.ink-layer{position:absolute;inset:0;width:100%;height:100%}
    .ink-layer{stroke-linecap:round;stroke-linejoin:round;white-space:pre}
    .replay-bar{position:sticky;bottom:0;display:flex;align-items:center;gap:8px;padding:12px;background:var(--paper);border-top:1px solid var(--line)}
    strong{margin-right:6px;font-weight:600}output{font-variant-numeric:tabular-nums;white-space:nowrap}
    input{flex:1;min-width:30px;accent-color:var(--gold)}
    button{font:inherit;color:inherit;background:var(--chip);min-width:34px;height:34px;border:1px solid var(--line);border-radius:9px;cursor:pointer}
    button:hover,.toc-bar a:hover{border-color:var(--gold)}button.play{color:#fff;background:#304c54}
    @media(max-width:560px){strong{display:none}.replay-bar{gap:4px;padding:8px;font-size:12px}}
    @media print{
      html,body,section,.page{background:white!important;color:black!important}
      .toc-bar,.theme-toggle,.replay-bar,.toolbar{display:none!important}
      [data-step] { opacity: 1 !important; visibility: visible !important; }
      section{break-inside:avoid;break-after:page;border:none;box-shadow:none;margin:0 auto;max-width:none}
      section:last-of-type{break-after:auto}
      .page{width:min(100%,var(--print-width));margin:auto}
    }
    </style></head><body>
    <header class="toolbar">\(navigation)<button class="theme-toggle" aria-label="\(L.theme)" title="\(L.theme)">
    <span class="sun">☀</span><span class="moon">☾</span></button></header>
    """
  }

  // Blocks are in page layout order. Recover source order before grouping diagrams
  // and the individually paginated lines of a single text element.
  static func section(_ page: HandoutPage, number: Int, problem: Int?, png: Data) -> String {
    let w = page.size.width, h = page.size.height
    var parts = [(mark: CanvasSketchElement, transform: String)]()
    var clip = ""
    if let (work, slice) = page.legacy {
      let transform = "translate(\(24 - slice.minX) \(24 - slice.minY))"
      for mark in work.strokes where slice.intersects(mark.bounds) { parts.append((mark, transform)) }
      clip = """
        <defs><clipPath id="slice\(number)"><rect x="24" y="24" width="\(slice.width)" height="\(slice.height)"/></clipPath></defs>
        <g clip-path="url(#slice\(number))">
        """
    } else {
      for block in page.blocks {
        let transform = "translate(\(block.offset.x) \(block.offset.y)) scale(\(block.scale))"
        for item in block.items {
          for mark in item.marks { parts.append((mark, transform)) }
        }
      }
    }
    parts.sort {
      let a = $0.mark, b = $1.mark
      return (a.createdAt ?? .distantPast, page.drawingOrder[a.id] ?? 0) <
             (b.createdAt ?? .distantPast, page.drawingOrder[b.id] ?? 0)
    }
    var indices = [String: Int](), steps = [String]()
    for (mark, transform) in parts {
      let key = mark.diagramID.map { "diagram-" + $0 } ?? "mark-" + mark.id
      if indices[key] == nil { indices[key] = steps.count; steps.append("") }
      steps[indices[key]!] += svg(mark, transform: transform)
    }
    let n = steps.count
    let anchor = problem.map { #" id="problem-\#($0)""# } ?? ""
    var html = """
      <section title="\(escaped(page.header))"\(anchor) tabindex="-1"><div class="page" style="aspect-ratio:\(w)/\(h);--print-width:\(96 * w / h)vh">
      <img alt="\(number)" src="data:image/png;base64,\(png.base64EncodedString())">
      """
    if n > 0 {
      html += #"<svg class="ink-layer" viewBox="0 0 \#(w) \#(h)" preserveAspectRatio="xMidYMid meet">"# + clip
      for (i, step) in steps.enumerated() { html += #"<g data-step="\#(i + 1)">\#(step)</g>"# }
      if !clip.isEmpty { html += "</g>" }
      html += "</svg>"
    }
    html += "</div>"
    if n > 0 {
      html += """
        <div class="replay-bar" role="group" aria-label="\(L.replay)">
        <strong>\(L.replay)</strong>
        <button class="play" aria-label="\(L.play)" data-play="\(L.play)" data-pause="\(L.pause)">▶</button>
        <button class="back" aria-label="\(L.back)">−</button><button class="next" aria-label="\(L.forward)">+</button>
        <input type="range" aria-label="\(L.step)" min="0" max="\(n)" value="\(n)">
        <output>\(n) / \(n)</output><button class="speed" title="\(L.speed)">1×</button></div>
        """
    }
    return html + "</section>"
  }

  static func svg(_ mark: CanvasSketchElement, transform: String) -> String {
    let hex = mark.lectureInk ?? mark.ink.hex
    var result = #"<g transform="\#(transform)" opacity="\#(mark.inkOpacity)" fill="\#(hex)">"#
    if mark.kind != .text {
      let shape = CanvasSketchGeometry.compile(mark)
      func path(_ p: CGPath, _ attributes: String) -> String {
        #"<path d="\#(CanvasSketchGeometry.svgPathData(from: p))" \#(attributes)/>"#
      }
      if let fill = shape.fill { result += path(fill, #"fill-opacity="0.16""#) }
      if let hatch = shape.hachure {
        result += path(hatch, #"fill="none" stroke="\#(hex)" stroke-opacity="0.43" stroke-width="\#(mark.hatchWidth)""#)
      }
      let dash = mark.dash.map { String(Double($0)) }.joined(separator: " ")
      let style = #"fill="none" stroke="\#(hex)" stroke-width="\#(mark.strokeWidth)""# +
        (dash.isEmpty ? "" : #" stroke-dasharray="\#(dash)""#)
      result += path(shape.stroke, shape.isFilledRibbon ? "" : style)
      if mark.kind == .arrow, let tip = mark.points.last, let prev = mark.points.dropLast().last {
        let angle = atan2(tip.y - prev.y, tip.x - prev.x)
        let length = min(16, hypot(tip.x - prev.x, tip.y - prev.y) / 3)
        func wing(_ a: Double) -> String { "\(tip.x - length * cos(a)),\(tip.y - length * sin(a))" }
        result += #"<polygon points="\#(tip.x),\#(tip.y) \#(wing(angle - 0.42)) \#(wing(angle + 0.42))"/>"#
      }
    }
    if mark.kind == .text || mark.hasLabel {
      let origin = mark.kind == .text ? mark.geometryBounds.origin : mark.labelBounds.origin
      for (i, line) in (mark.text ?? "").components(separatedBy: "\n").enumerated() {
        let y = origin.y + mark.textSize * (1 + Double(i) * 1.3)
        result += #"<text x="\#(origin.x)" y="\#(y)" font-size="\#(mark.textSize)">\#(escaped(line))</text>"#
      }
    }
    return result + "</g>"
  }

  static let script = """
    <script>
    const root = document.documentElement, theme = document.querySelector('.theme-toggle');
    const systemDark = matchMedia('(prefers-color-scheme: dark)');
    theme.onclick = () => {
      const dark = root.dataset.theme ? root.dataset.theme === 'dark' : systemDark.matches;
      root.dataset.theme = dark ? 'light' : 'dark';
    };
    const speeds = [0.5, 1, 2, 4], intervals = [900, 450, 225, 112];
    for (const bar of document.querySelectorAll('.replay-bar')) {
      const find = selector => bar.querySelector(selector);
      const steps = bar.parentElement.querySelectorAll('[data-step]');
      const play = find('.play'), slider = find('input'), speed = find('.speed');
      let current = steps.length, timer = null, rate = 1;
      function pause() {
        clearInterval(timer);
        timer = null;
        play.textContent = '▶';
        play.setAttribute('aria-label', play.dataset.play);
      }
      function seek(target) {
        const next = Math.max(0, Math.min(steps.length, target));
        for (let i = Math.min(next,current); i < Math.max(next,current); i++)
          steps[i].style.visibility = i < next ? 'visible' : 'hidden';
        current = next;
        slider.value = current;
        find('output').textContent = current + ' / ' + steps.length;
        if (current === steps.length) pause();
      }
      function start() {
        if (current === steps.length) seek(0);
        play.textContent = '⏸';
        play.setAttribute('aria-label', play.dataset.pause);
        timer = setInterval(() => seek(current + 1), intervals[rate]);
      }
      play.onclick = () => timer === null ? start() : pause();
      find('.back').onclick = () => { pause(); seek(current - 1); };
      find('.next').onclick = () => { pause(); seek(current + 1); };
      slider.oninput = () => { pause(); seek(+slider.value); };
      speed.onclick = () => {
        rate = (rate + 1) % speeds.length;
        speed.textContent = speeds[rate] + '×';
        if (timer !== null) { pause(); start(); }
      };
    }
    const sections = document.querySelectorAll('section');
    function activePage() {
      const focus = document.activeElement.closest('section');
      const top = document.querySelector('.toolbar').getBoundingClientRect().bottom;
      let best = null, height = 0;
      for (const page of sections) {
        const rect = page.getBoundingClientRect();
        const visible = Math.min(innerHeight, rect.bottom) - Math.max(top, rect.top);
        if (page === focus && visible > 0) return page;
        if (visible > height) { height = visible; best = page; }
      }
      return best;
    }
    document.addEventListener('keydown', event => {
      if (event.defaultPrevented || event.isComposing || event.metaKey || event.ctrlKey || event.altKey ||
          event.shiftKey || document.activeElement.matches('input,textarea,select,[contenteditable],.theme-toggle')) return;
      const space = event.code === 'Space' || event.key === ' ';
      const action = space ? '.play' : event.key === 'ArrowLeft' ? '.back' : event.key === 'ArrowRight' ? '.next' : null;
      if (!action) return;
      const button = activePage()?.querySelector(action);
      if (!button) return;
      event.preventDefault();
      if (!space || !event.repeat) button.click();
    });
    </script></body></html>
    """
}
