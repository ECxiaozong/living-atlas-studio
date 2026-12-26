import AppKit
import AtlasIPC
import GRDB
import ImageIO

public struct BlackboardSettings: Codable, Equatable, Sendable {
  public static let paper = "#FAF8F2", darkPaper = "#181A1D"
  public static let grid: CGFloat = 20
  public static let inks = ["#1C2127", "#C93B32", "#1F5FA8", "#247A4B", "#C96A14"]
  public var enabled: Bool
  public var zoomLocked: Bool
  public init(_ enabled: Bool = false, zoomLocked: Bool = false) {
    self.enabled = enabled
    self.zoomLocked = zoomLocked
  }

  /// Keep the exit controls available on saved blackboards even after plugin removal.
  public static func shouldExposeClassroomControls(pluginEnabled: Bool, blackboardEnabled: Bool) -> Bool {
    pluginEnabled || blackboardEnabled
  }

  static func key(_ id: String) -> String { "canvas.blackboard.v1." + id }
  static func read(_ db: Database, _ id: String) throws -> Self {
    guard let raw = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?",
      arguments: ["view." + key(id)]) else { return .init() }
    return try JSONDecoder().decode(Self.self, from: Data(raw.utf8))
  }
  func edits(_ db: Database, _ id: String) throws -> [RegionEdit] {
    try BoardSpatialLayout.setting(db, key: "view." + Self.key(id), value: writingJSON(self))
  }
}

extension AtlasStore {
  public func restyleLectureText(_ entry: MapEntry, size: Double? = nil, ink: String? = nil) throws {
    try canvasDatabase.write { db in
      let fields = try Self.placementState(db, entry.id)
      guard fields["view_id"] as? String == canvasID, let raw = fields["reader_state_json"] as? String,
        var meta = try? JSONDecoder().decode(BoardPlacement.self, from: Data(raw.utf8)),
        meta.presentation == .blackboardText, ink.map(BlackboardSettings.inks.contains) ?? true,
        [18,24,32,42].contains(size ?? 24) else { throw AgentFault.invalid }
      var patch = Fields()
      if let size {
        let ratio = size / (meta.lectureSize ?? 24)
        let current = CanvasFootprint.displayed(entry)
        patch["width"] = max(current.width, current.width * ratio)
        patch["height"] = max(current.height, current.height * ratio)
        meta.lectureSize = size
      }
      if let ink { meta.inkHex = ink }
      patch["reader_state_json"] = try Self.mergedBoardState(raw, meta)
      try saveRegionBatch(db, [.patch(db, .placement, entry.id, patch)], title: CoreL10n.Status.编辑画布条目)
    }
  }
  public func blackboardSettings() throws -> BlackboardSettings {
    try canvasDatabase.read { try BlackboardSettings.read($0, canvasID) }
  }
  public func setBlackboardSettings(_ settings: BlackboardSettings) throws {
    try saveViewState(settings, key: BlackboardSettings.key(canvasID))
  }
}

extension BoardImage {
  var nativeWidth: CGFloat {
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
      return NSImage(data: bytes)?.size.width ?? 500
    }
    let rotated = (5...8).contains(info[kCGImagePropertyOrientation] as? Int ?? 1)
    return info[rotated ? kCGImagePropertyPixelHeight : kCGImagePropertyPixelWidth] as? Double ?? 500
  }
}

enum BlackboardTopics {
  // Conservative labels from the visible problem only. Speaker notes can
  // contain the solution or student information and must not become tags.
  static func resolve(_ input: AgentValue?, text: String) throws -> [BoardTag] {
    if let input {
      guard case .list(let items) = input, items.count <= 12 else { throw AgentFault.invalid }
      let names = items.compactMap { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }
      let tags = names.map { BoardTag($0, .sage) }
      guard names.count == items.count, Set(names).count == names.count,
        tags.allSatisfy({ !$0.isStatus && !$0.name.isEmpty && $0.name.count <= 40 }) else { throw AgentFault.invalid }
      return tags
    }
    let compact = text.filter { !$0.isWhitespace }
    let topics = [
      ("导数", ["导数","求导","导函数","切线方程","f'(","f′("]), ("切线", ["切线","切点"]),
      ("单调性", ["单调","递增区间","递减区间"]), ("极值", ["极大值","极小值","极值"]),
      ("数列", ["数列","等差中项","等比中项","递推公式"]), ("奇偶性", ["奇偶性","模2","偶函数","奇函数"]),
      ("集合", ["集合","子集","交集","并集"]), ("概率", ["概率","随机变量","分布列"]),
      ("解析几何", ["椭圆","抛物线","双曲线","圆锥曲线"]), ("向量", ["向量","数量积"]),
      ("三角函数", ["正弦","余弦","三角函数","sin(","cos("]), ("不等式", ["不等式","恒成立"])
    ]
    return topics.compactMap { title, words in
      words.contains(where: { compact.contains($0) }) ? BoardTag(title, .sage) : nil
    }
  }
}

struct BlackboardProblem {
  let aspect: Double
  let title: String
  var text = "", note = ""
  let tags: [BoardTag]
  var summary: String?
  var autoTopics = true
  let frame: CGRect
  var guides = [CanvasSketchElement]()
  var materialRole: BlackboardMaterialRole?
  var problemGroupID: String?

  func nextY(space: CGFloat) -> CGFloat {
    max(frame.maxY + space, (guides.map { $0.bounds.maxY }.max() ?? frame.minY) + 20)
  }
}

private extension BlackboardProblem {
  init(_ p: [String: AgentValue], image: BoardImage, name: String, origin: CGPoint) throws {
    aspect = image.aspect
    title = try AtlasStore.canvasTitle(p["title"]?.text ?? name)
    note = p["speakerNote"]?.text ?? ""
    summary = p["curtainSummary"]?.text
    text = p["problemText"]?.text ?? p["body"]?.text ?? ""
    autoTopics = p["tags"] == nil
    tags = try BlackboardTopics.resolve(p["tags"], text: title + " " + text)
    let width = image.nativeWidth
    frame = CGRect(origin: origin, size: CGSize(width: width, height: width / aspect))
    var x = frame.maxX + 60
    if let axes = p["axes"], axes != .bool(false) {
      guard axes == .bool(true) || axes.fields?.allSatisfy({ $0.key == "size" && $0.value.integer != nil }) == true else { throw AgentFault.invalid }
      let side = CGFloat(axes.fields?["size"]?.integer ?? 320)
      let marks = BlackboardGuides.axes(origin: .init(x: x, y: origin.y), size: side)
      guard !marks.isEmpty else { throw AgentFault.invalid }
      guides += marks
      x += side + 72
    }
    if let table = p["table"], table != .bool(false) {
      guard table == .bool(true) || table.fields?.allSatisfy({ ["rows","columns"].contains($0.key) && $0.value.integer != nil }) == true else { throw AgentFault.invalid }
      let rows = table.fields?["rows"]?.integer ?? 3, columns = table.fields?["columns"]?.integer ?? 4
      let marks = BlackboardGuides.table(origin: .init(x: x, y: origin.y), rows: rows, columns: columns)
      guard !marks.isEmpty else { throw AgentFault.invalid }
      guides += marks
    }
  }
}

package enum BlackboardDiagramCheck {
  package static let method = "blackboard.validate-diagram"

  package static func report(_ params: [String: AgentValue]) throws -> AgentValue {
    guard params.count == 1, let (key, value) = params.first, ["json", "markdown"].contains(key),
          let input = value.text else { throw AgentFault.invalid }
    let reports = key == "json" ? [LectureInlineDiagram.validateJSON(input)] : LectureInlineDiagram.validateMarkdown(input)
    let errors = reports.reduce(0) { $0 + $1.errors.count }
    let warnings = reports.reduce(0) { $0 + $1.warnings.count }
    return .object(["valid": .bool(errors == 0), "count": .number(Double(reports.count)),
                    "error_count": .number(Double(errors)), "warning_count": .number(Double(warnings)),
                    "diagrams": try .encoded(reports)])
  }
}

extension AtlasAgentService {
  func blackboardCommand(_ req: AgentRequest, _ root: AtlasStore) throws -> AgentValue {
    let p = req.params, apply = p["apply"] == .bool(true)
    if req.method == BlackboardDiagramCheck.method { return try BlackboardDiagramCheck.report(p) }
    if req.method == "blackboard.ocr-status" || req.method == "blackboard.ocr-next" {
      guard let key = p["batch"]?.text, let job = try root.ocrBatch(key) else { throw AgentFault.invalid }
      // The desktop drains the queue automatically. Never run Vision on its IPC worker.
      if req.method == "blackboard.ocr-next", grantID == nil {
        return try root.performOCRStep(job).report
      }
      return job.report
    }
    let store = root.canvas(p["canvas"]?.text ?? root.canvasID)
    try store.canvasDatabase.read { try AtlasStore.requireCanvas($0, store.canvasID) }
    if req.method == "blackboard.lesson-summary" { return try store.lessonSummary(sessionID: p["session"]?.text) }
    if req.method == "blackboard.export-handout" {
      guard let output = p["output"]?.text else { throw AgentFault.invalid }
      let mode = p["mode"]?.text.flatMap(HandoutExportOptions.Mode.init) ?? .legacy
      let options = HandoutExportOptions(mode: mode, includeReferences: p["include-references"] == .bool(true),
        includeDiagrams: p["include-diagrams"].map { $0 == .bool(true) }, includeInk: p["include-ink"] != .bool(false),
        order: p["order"]?.text.flatMap(HandoutExportOptions.Order.init) ?? (mode == .legacy ? .original : .taught),
        sessionID: p["session"]?.text)
      return try store.exportHandout(to: URL(fileURLWithPath: output), options: options, overwrite: p["overwrite"] == .bool(true)).value
    }
    let layout = req.method == "blackboard.layout-problems"
    guard p["ink"] == nil, p["font-size"] == nil else { throw AgentFault.invalid }
    var inputs = [p]
    if layout {
      guard case .list(let items) = p["problems"], (1...150).contains(items.count) else { throw AgentFault.invalid }
      inputs = try items.map {
        guard let fields = $0.fields, Set(fields.keys).isSubset(of: ["image","title","workspaceHeight","axes","table","curtainSummary","speakerNote","problemText","tags"]),
          ["image","title","curtainSummary","speakerNote","problemText"].allSatisfy({ fields[$0] == nil || fields[$0]?.text != nil })
        else { throw AgentFault.invalid }
        return fields
      }
    }
    var point = CGPoint.zero
    if case .number(let x) = p["x"] { point.x = x }
    if case .number(let y) = p["y"] { point.y = y }
    guard abs(point.x) < 1e7, abs(point.y) < 1e7 else { throw AgentFault.invalid }
    var problems = [BlackboardProblem](), images = [BoardImage]()
    var total = 0
    for input in inputs {
      guard case .number(let space) = input["workspaceHeight"] ?? .number(2600), (0...100_000).contains(space)
      else { throw AgentFault.invalid }
      guard let path = input["image"]?.text, !path.isEmpty else { throw AgentFault.invalid }
      let url = URL(fileURLWithPath: path)
      let image = try BoardImage.decode(Data(contentsOf: url, options: .mappedIfSafe), extensionHint: url.pathExtension)
      var problem = try BlackboardProblem(input, image: image, name: url.deletingPathExtension().lastPathComponent, origin: point)
      if !layout {
        problem.materialRole = input["role"]?.text.flatMap(BlackboardMaterialRole.init)
        if let id = input["problem"]?.text {
          problem.problemGroupID = try store.canvasDatabase.read { try AtlasStore.problemGroup($0, id) }
        }
      }
      images.append(image)
      total += image.bytes.count
      guard total <= 512_000_000 else { throw AgentFault.invalid }
      problems.append(problem)
      point.y = problem.nextY(space: space)
    }
    var result: [String:AgentValue] = ["status": .string(apply ? "applied" : "preview"),
      "canvas_id": .string(store.canvasID), "count": .count(problems.count),
      "ocr_count": .count(problems.filter { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count),
      "tags": try .encoded(problems.map { $0.tags.map(\.name) }),
      "frames": .list(problems.map { BoardSpatialLayout.boundsValue($0.frame) })]
    guard apply else { return .object(result) }
    let assets = try images.map { try store.stageAsset($0.bytes, mime: $0.mime) }
    return try mutate(req, store) { db in
      let region = try p["region"]?.text.map { try AgentBoardSelection(db).region($0).id }
      let (ids, _, job) = try store.saveBlackboardProblems(db, problems, assets: assets,
        region: region, route: layout ? BoardTourRoute(stops: []) : nil, actor: "cli")
      let batch = job.id
      try DirectAgentBatch(kind: .placementChange, target: ids[0], canvas: store.canvasID).save(db, id: batch)
      result["id"] = .string(ids[0])
      result["placement_id"] = .string(ids[0])
      result["placement_ids"] = try .encoded(ids)
      result["batch_id"] = .string(batch)
      result["ocr"] = job.report
      return .object(result)
    }
  }
}

extension AtlasStore {
  /// A nil route is the CLI's single-image placement, which leaves the tour untouched.
  func saveBlackboardProblems(_ db: Database, _ problems: [BlackboardProblem], assets: [StagedAsset],
                              region: String? = nil, route: BoardTourRoute?, actor: String = "user") throws
    -> (ids: [String], stops: [BoardTourStop], job: BlackboardOCRBatch) {
    guard !problems.isEmpty, problems.count == assets.count else { throw AgentFault.invalid }
    let batch = writingID()
    var edits = [RegionEdit](), stops = [BoardTourStop]()
    var ids = [String]()
    var tickets = [BlackboardOCRBatch.Ticket]()
    for (item, asset) in zip(problems, assets) {
      try asset.register(db)
      var meta = BoardPlacement(presentation: .blackboardImage)
      meta.imageAsset = asset.hash
      meta.aspect = item.aspect
      meta.role = .image
      meta.tags = item.tags
      let stopID = UUID().uuidString
      meta.materialRole = route == nil ? item.materialRole : .problem
      meta.problemGroupID = route == nil ? item.problemGroupID : stopID
      let (entry, changes) = try AtlasStore.prepareManualBoardEntry(db, meta: meta, title: item.title,
        body: item.text, at: item.frame.origin, size: item.frame.size, region: region)
      if item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        tickets.append(.init(placement: entry.id, hash: asset.hash, initial: item.autoTopics ? item.tags : nil))
      }
      ids.append(entry.id)
      edits += changes
      var stop = BoardTourStop(id: stopID, title: item.title, speakerNote: item.note, targetKind: .card(id: entry.id),
        curtain: item.summary?.isEmpty == false)
      stop.fixedZoom = 1
      stop.curtainSummary = item.summary
      stops.append(stop)
    }
    if var route {
      if try actor == "cli" || !BlackboardSettings.read(db, canvasID).enabled {
        edits += try BlackboardSettings(true).edits(db, canvasID)
      }
      route.stops += stops
      edits += try BoardSpatialLayout.setting(db, key: "view." + boardTourKey, value: writingJSON(route))
      let marks = zip(problems, stops).flatMap { item, stop in
        item.guides.map { guide in
          var mark = guide
          mark.problemGroupID = stop.id
          mark.isPreparationGuide = true
          return mark
        }
      }
      if !marks.isEmpty {
        edits += try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey,
          value: writingJSON(Self.canvasSketches(db) + marks))
      }
    }
    try saveRegionBatch(db, edits, title: CoreL10n.Status.插入图片, id: batch, actor: actor)
    let job = BlackboardOCRBatch(id: batch, canvas: canvasID, tickets: tickets)
    try job.save(db)
    return (ids, stops, job)
  }
}
