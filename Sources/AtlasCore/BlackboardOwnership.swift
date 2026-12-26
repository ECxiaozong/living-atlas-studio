import AtlasIPC
import Foundation
import GRDB

extension CanvasSketchElement {
  /// A pen-down sample alone is not evidence that a problem was taught.
  public var isClassroomTap: Bool {
    guard kind == .freehand, diagramID == nil, points.count <= 3 else { return false }
    let box = geometryBounds
    return box.width < 4 && box.height < 4
  }
}

public enum BlackboardMaterialRole: String, Codable, CaseIterable, Sendable {
  case problem, reference, diagram, supplement, example
}

/// Spatial order is independent of the route and of the order in which ink was added.
public struct BlackboardProblemOwnership {
  public struct Material {
    public let entry: MapEntry
    public let role: BlackboardMaterialRole
  }

  public struct Unit {
    public let problemID: String
    public let stopID: String?
    public let title: String
    public let primary: MapEntry?
    public fileprivate(set) var materials = [Material]()
    public fileprivate(set) var strokes = [CanvasSketchElement]()
    var firstInkIndex: Int?
    var frame: CGRect { primary.map { CanvasFootprint.displayed($0) } ?? .null }
    fileprivate(set) var guideIDs = Set<String>()
    public var hasClassroomInk: Bool { firstInkIndex != nil }
    var nonGuideStrokes: [CanvasSketchElement] { strokes.filter { !guideIDs.contains($0.id) } }
    var cardFrames: [CGRect] {
      [frame] + materials.compactMap {
        Self.isCompanion($0) ? CanvasFootprint.displayed($0.entry) : nil
      }
    }
    private static func isCompanion(_ material: Material) -> Bool {
      material.role == .diagram || material.role == .reference || BlackboardProblemOwnership.image(material.entry)
    }
    var hasReference: Bool { materials.contains { $0.role == .reference } }
    var diagramCount: Int {
      materials.filter { $0.role == .diagram }.count + Set(strokes.compactMap(\.diagramID)).count
    }
    func matches(_ id: String) -> Bool {
      problemID == id || stopID == id || primary?.id == id || primary?.board?.problemGroupID == id
    }
  }

  public private(set) var units = [Unit]()
  private var zones = [(index: Int, bounds: CGRect)]()

  static func image(_ e: MapEntry) -> Bool {
    e.board?.presentation == .blackboardImage || (e.board?.presentation == .imageCard && e.board?.imageAsset != nil)
  }

  static func before(_ a: MapEntry, _ b: MapEntry) -> Bool { (a.y,a.x,a.id) < (b.y,b.x,b.id) }

  private static func hint(_ title: String) -> BlackboardMaterialRole? {
    let name = title.lowercased()
    // Old pasted images all share this generic caption, regardless of column.
    if name == "参考图" || name == "reference image" { return nil }
    if ["答案","解析","参考","answer","solution","reference"].contains(where: name.contains) { return .reference }
    if ["辅助","示意","配图","附图","diagram","figure"].contains(where: name.contains) { return .diagram }
    if ["原题","题目","problem","question"].contains(where: name.contains) { return .problem }
    if name.hasPrefix("图") || name.hasSuffix("图") { return .diagram }
    return nil
  }

  private static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minY - b.minY) <= 48 || min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height,b.height) * 0.3
  }

  public init(entries: [MapEntry], cards: [String: BoardCard], stops: [BoardTourStop] = [],
              strokes: [CanvasSketchElement] = []) {
    let entries = entries.filter { Self.image($0) || $0.board?.presentation == .blackboardText }.sorted(by: Self.before)
    let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    var used = Set<String>()
    func title(_ e: MapEntry) -> String { cards[e.target]?.title ?? "" }
    func add(_ e: MapEntry, stop: BoardTourStop? = nil) {
      guard used.insert(e.id).inserted else { return }
      let id = e.board?.problemGroupID ?? stop?.id ?? e.id
      guard !units.contains(where: { $0.matches(id) }) else { used.remove(e.id); return }
      units.append(Unit(problemID: id, stopID: stop?.id, title: title(e), primary: e))
    }
    for stop in stops {
      guard case .card(let id) = stop.targetKind, let e = byID[id],
        e.board?.materialRole == nil || e.board?.materialRole == .problem else { continue }
      add(e, stop: stop)
    }
    for e in entries where e.board?.materialRole == .problem { add(e) }

    // Infer one anchor per unclaimed row. A named answer must not win a two-column tie.
    let candidates = entries.filter { Self.image($0) && !used.contains($0.id) && $0.board?.materialRole == nil &&
      $0.board?.problemGroupID == nil }
    if units.isEmpty {
      var rows = [[MapEntry]]()
      for e in candidates {
        if let first = rows.last?.first, Self.sameRow(CanvasFootprint.displayed(first), CanvasFootprint.displayed(e)) {
          rows[rows.count - 1].append(e)
        } else { rows.append([e]) }
      }
      let centers = rows.map { row in row.map(\.x).sorted()[row.count / 2] }.sorted()
      let center = centers.isEmpty ? 0 : centers[centers.count / 2]
      for row in rows {
        func rank(_ e: MapEntry) -> (Int, Double, String) {
          let role = Self.hint(title(e))
          return (role == .problem ? 0 : role == nil ? 1 : 2, abs(e.x - center), e.id)
        }
        if let e = row.min(by: { rank($0) < rank($1) }) { add(e) }
      }
    }

    let vertical = units.indices.sorted { Self.before(units[$0].primary!, units[$1].primary!) }
    for (position, index) in vertical.enumerated() {
      let anchor = units[index].frame
      let previous = vertical[..<position].last { units[$0].frame.minY < anchor.minY - 48 }
      let next = vertical.dropFirst(position + 1).first { units[$0].frame.minY > anchor.minY + 48 }
      let margin = min(160, max(0, (anchor.minY - (previous.map { units[$0].frame.maxY } ?? anchor.minY - 640)) / 4))
      let top = anchor.minY - (previous == nil ? 8000 : margin)
      let end = next.map { units[$0].frame.minY } ?? anchor.maxY + 8000
      zones.append((index, CGRect(x: -1e7, y: top, width: 2e7, height: max(end, anchor.maxY) - top)))
    }
    var extra = Unit(problemID: "freehand", stopID: nil, title: CoreL10n.Lecture.supplement, primary: nil)
    for e in entries where !used.contains(e.id) {
      let frame = CanvasFootprint.displayed(e)
      let explicit = e.board?.problemGroupID.flatMap { id in units.firstIndex { $0.matches(id) } }
      let row = Self.image(e) ? vertical.filter { Self.sameRow(units[$0].frame, frame) }.min { left, right in
        let a = units[left].frame, b = units[right].frame
        return (abs(a.minY - frame.minY), abs(a.midX - frame.midX)) < (abs(b.minY - frame.minY), abs(b.midX - frame.midX))
      } : nil
      let index = explicit ?? row ?? ownerIndex(at: CGPoint(x: frame.midX, y: frame.minY))
      var role = e.board?.materialRole
      if role == nil && e.board?.presentation == .blackboardText && Self.hint(title(e)) == .reference {
        role = .reference
      }
      if role == nil && Self.image(e) {
        role = Self.hint(title(e))
        if let index, role == nil {
          let anchor = units[index].frame
          if frame.minX < anchor.minX && frame.midX < anchor.midX { role = .reference }
          else if frame.midX > anchor.maxX || title(e).contains("图") { role = .diagram }
        }
      }
      let item = Material(entry: e, role: role ?? .supplement)
      if let index { units[index].materials.append(item) } else { extra.materials.append(item) }
    }
    if !strokes.isEmpty {
      assign(strokes, vertical: vertical, extra: &extra)
    }
    if !extra.strokes.isEmpty || !extra.materials.isEmpty { units.append(extra) }
  }

  private mutating func assign(_ marks: [CanvasSketchElement], vertical: [Int], extra: inout Unit) {
    let guides = Self.preparationGuideIDs(in: marks)
    guard let first = vertical.first, let last = vertical.last else {
      extra.strokes = marks
      extra.guideIDs = guides
      return
    }
    let boxes = marks.map(\.geometryBounds)
    let frames = units.map(\.cardFrames)
    let bottoms = units.map { unit in
      unit.materials.reduce(unit.frame.maxY) { max($0, CanvasFootprint.displayed($1.entry).maxY) }
    }
    var owners = marks.map { mark in mark.problemGroupID.flatMap { id in units.firstIndex { $0.matches(id) } } }
    var started = Set<Int>()
    func record(_ i: Int, _ owner: Int) {
      guard !guides.contains(marks[i].id), max(boxes[i].width, boxes[i].height) >= 5 else { return }
      if boxes[i].maxY >= bottoms[owner] - 40 && boxes[i].minY <= bottoms[owner] + 450 {
        started.insert(owner)
      }
    }
    for i in marks.indices {
      if let owner = owners[i] { record(i, owner) }
    }

    func owner(of indices: [Int], box: CGRect) -> Int? {
      // Check actual strokes, not the empty corners of a derivation's bounding box.
      for i in vertical {
        for frame in frames[i] where frame.intersects(box) {
          if indices.contains(where: { frame.intersects(boxes[$0]) }) { return i }
        }
      }
      guard box.maxY >= units[first].frame.minY - 8000, box.minY <= bottoms[last] + 8000 else { return nil }
      let prev = vertical.last { units[$0].frame.minY <= box.minY }
      let next = vertical.first { units[$0].frame.minY > box.minY }
      guard let prev, let next else { return prev ?? next }
      let gapFromPrev = box.minY - bottoms[prev]
      let gapToNext = units[next].frame.minY - box.maxY
      if box.minY >= units[next].frame.minY - 180 ||
         (!started.contains(prev) && gapFromPrev > 480 && (gapToNext <= 560 || gapToNext < gapFromPrev * 0.65)) {
        return next
      }
      return prev
    }

    let unassigned = marks.indices.filter { owners[$0] == nil }
    for cluster in Self.clusters(unassigned, boxes: boxes) {
      let box = cluster.reduce(CGRect.null) { $0.union(boxes[$1]) }
      guard let index = owner(of: cluster, box: box) else { continue }
      for i in cluster {
        owners[i] = index
        record(i, index)
      }
    }
    // Restore drawing order after the vertical sweep, including explicitly tagged ink.
    for i in marks.indices {
      if let index = owners[i] {
        if units[index].firstInkIndex == nil, !guides.contains(marks[i].id), !marks[i].isClassroomTap {
          units[index].firstInkIndex = i
        }
        units[index].strokes.append(marks[i])
        if guides.contains(marks[i].id) { units[index].guideIDs.insert(marks[i].id) }
      } else {
        extra.strokes.append(marks[i])
        if guides.contains(marks[i].id) { extra.guideIDs.insert(marks[i].id) }
      }
    }
  }

  private static func clusters(_ indices: [Int], boxes: [CGRect]) -> [[Int]] {
    let sorted = indices.sorted { (boxes[$0].minY, $0) < (boxes[$1].minY, $1) }
    var parents = Array(boxes.indices)
    func root(_ i: Int) -> Int {
      var p = i
      while parents[p] != p {
        parents[p] = parents[parents[p]]
        p = parents[p]
      }
      return p
    }
    var nearby = [Int](), dots = [Int]()
    for i in sorted {
      let box = boxes[i]
      if max(box.width, box.height) < 5 { dots.append(i); continue }
      // Equivalent to intersecting both rectangles expanded by 110 x 90.
      nearby.removeAll { boxes[$0].maxY < box.minY - 180 }
      let reach = box.insetBy(dx: -220, dy: -180)
      for j in nearby where reach.intersects(boxes[j]) {
        let other = root(j)
        if other != i { parents[other] = i }
      }
      nearby.append(i)
    }
    // Attach punctuation to one nearby line. A dot must never join two lines.
    for i in dots {
      let reach = boxes[i].insetBy(dx: -110, dy: -90)
      if let j = sorted.first(where: { max(boxes[$0].width, boxes[$0].height) >= 5 && reach.intersects(boxes[$0]) }) {
        parents[i] = root(j)
      }
    }
    var result = [[Int]](), positions = [Int: Int]()
    for i in sorted {
      let key = root(i)
      if positions[key] == nil { positions[key] = result.count; result.append([]) }
      result[positions[key]!].append(i)
    }
    return result
  }

  // Older boards have no preparation flag. Require a complete template, including
  // its labels or grid, and never infer a guide from a live classroom diagram.
  private static func preparationGuideIDs(in marks: [CanvasSketchElement]) -> Set<String> {
    var ids = Set(marks.filter { $0.isPreparationGuide == true }.map(\.id))
    let parts = marks.filter {
      $0.isPreparationGuide == nil && $0.diagramID == nil && $0.sessionID == nil && $0.roughness == 0 &&
        ($0.kind == .text || ($0.isConnector && $0.strokeWidth <= 1.6 && $0.points.count == 2))
    }
    func match(_ template: [CanvasSketchElement]) {
      var found = [String]()
      for expected in template {
        guard let part = parts.first(where: { candidate in
          candidate.kind == expected.kind && candidate.text == expected.text &&
            zip(candidate.points, expected.points).allSatisfy { abs($0.x - $1.x) < 1 && abs($0.y - $1.y) < 1 }
        }) else { return }
        found.append(part.id)
      }
      ids.formUnion(found)
    }
    for mark in parts where mark.isConnector && !ids.contains(mark.id) {
      let a = mark.points[0].cgPoint, b = mark.points[1].cgPoint
      let width = b.x - a.x
      guard a.y == b.y, width >= 60 else { continue }
      if mark.kind == .arrow {
        match(BlackboardGuides.axes(origin: CGPoint(x: a.x, y: a.y - width / 2), size: width))
        match(BlackboardGuides.numberLine(origin: a, width: width))
      } else if width <= 1600 {
        for side in parts where side.kind == .line && side.points.first?.cgPoint == a && side.points[1].x == a.x {
          let height = side.points[1].y - a.y
          guard (40...1200).contains(height) else { continue }
          match(BlackboardGuides.table(origin: a, rows: Int(height / 40), columns: Int(width / 80)))
        }
      }
    }
    return ids
  }

  public static func anchor(_ mark: CanvasSketchElement) -> CGPoint {
    let box = mark.geometryBounds
    guard mark.kind == .freehand, let start = mark.points.first else {
      return CGPoint(x: box.midX, y: box.midY)
    }
    // Favor the start and the actual samples over the far corner of a long tail.
    let sum = mark.points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
    let n = CGFloat(mark.points.count)
    return CGPoint(x: (sum.x / n * 3 + start.x) / 4, y: (sum.y / n * 3 + start.y) / 4)
  }

  private func ownerIndex(at point: CGPoint, active: String? = nil) -> Int? {
    func distance(_ frame: CGRect) -> CGFloat {
      let dx = max(0, abs(point.x - frame.midX) - frame.width / 2)
      let dy = max(0, abs(point.y - frame.midY) - frame.height / 2)
      return hypot(dx, dy)
    }
    if let active, let current = units.firstIndex(where: { $0.primary != nil && $0.matches(active) }) {
      let activeDistance = distance(units[current].frame)
      var best = current, nearest = CGFloat.infinity
      for (i, _) in zones {
        let frame = units[i].frame, d = distance(frame)
        // Keep the active margin generous, but a neighbouring answer sheet must
        // not capture writing in the gutter between it and the question.
        let padding: CGFloat = i == current ? 180 : 36
        let onCard = units[i].cardFrames.contains { $0.insetBy(dx: -padding, dy: -60).contains(point) }
        if onCard && i == current { return current }
        let belowQuestion = point.x >= frame.minX - 180 && point.x <= frame.maxX + 180 &&
          point.y >= frame.minY - 60 && point.y <= frame.maxY + 750
        if onCard || (belowQuestion && d < 420 && d * 2.2 < activeDistance) {
          let score = onCard ? 0 : d
          if score < nearest { best = i; nearest = score }
        }
      }
      return best
    }
    return zones.filter { $0.bounds.contains(point) }.min {
      distance(units[$0.index].frame) < distance(units[$1.index].frame)
    }?.index
  }

  public func owner(at point: CGPoint, active: String? = nil) -> Unit? {
    ownerIndex(at: point, active: active).map { units[$0] }
  }
}

extension AtlasStore {
  static func problemGroup(_ db: Database, _ id: String) throws -> String {
    let raw = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?",
      arguments: ["view.board.tour.v1." + CanvasScope.id]) ?? "null"
    let stops = try JSONDecoder().decode(BoardTourRoute?.self, from: Data(raw.utf8))?.stops ?? []
    let entries = try mapEntries(db)
    let ownership = BlackboardProblemOwnership(entries: entries, cards: try boardCards(db), stops: stops)
    let key = entries.first { $0.id == id }?.board?.problemGroupID ?? id
    guard let unit = ownership.units.first(where: { $0.primary != nil && $0.matches(key) }) else { throw AgentFault.invalid }
    return unit.problemID
  }
}
