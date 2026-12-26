import AtlasIPC
import Foundation
import GRDB

public struct ClassroomLessonSession: Codable, Equatable, Sendable {
  public struct StopVisit: Codable, Equatable, Sendable {
    public var stopID: String?
    public var problemID, title: String
    public var enteredAt, leftAt: Date
    public var durationSeconds: Double
    public var strokeCount, diagramCount: Int

    public init(stopID: String?, problemID: String, title: String, enteredAt: Date, leftAt: Date,
                durationSeconds: Double? = nil, strokeCount: Int = 0, diagramCount: Int = 0) {
      self.stopID = stopID
      self.problemID = problemID
      self.title = title
      self.enteredAt = enteredAt
      self.leftAt = leftAt
      self.durationSeconds = durationSeconds ?? max(0, leftAt.timeIntervalSince(enteredAt))
      self.strokeCount = strokeCount
      self.diagramCount = diagramCount
    }

    var taught: Bool { strokeCount > 0 || diagramCount > 0 || durationSeconds >= 15 }
  }

  public struct ExportRecord: Codable, Equatable, Sendable {
    public var outputPath: String
    public var exportedAt: Date
    public var mode: HandoutExportOptions.Mode
    public var pageCount: Int
    public var pageMap: [ProblemPageRange]

    var value: AgentValue {
      .object(["output_path": .string(outputPath), "exported_at": .string(exportedAt.ISO8601Format()),
        "mode": .string(mode.rawValue), "page_count": .count(pageCount), "page_map": .list(pageMap.map(\.value))])
    }
  }

  public let id: String
  public var startedAt, endedAt: Date
  public var startedLocalDate, endedLocalDate: String
  public var visits: [StopVisit]
  public var taughtProblemIDs: [String]
  public var lastExport: ExportRecord?
  private var visiting: Bool?

  public init(id: String = UUID().uuidString, startedAt: Date = .now, endedAt: Date? = nil,
              startedLocalDate: String? = nil, endedLocalDate: String? = nil, visits: [StopVisit] = [],
              taughtProblemIDs: [String]? = nil, lastExport: ExportRecord? = nil) {
    self.id = id
    self.startedAt = startedAt
    self.endedAt = endedAt ?? startedAt
    self.startedLocalDate = startedLocalDate ?? Self.localDate(startedAt)
    self.endedLocalDate = endedLocalDate ?? Self.localDate(endedAt ?? startedAt)
    self.visits = visits
    var seen = Set<String>()
    self.taughtProblemIDs = (taughtProblemIDs ?? visits.filter(\.taught).map(\.problemID)).filter { seen.insert($0).inserted }
    self.lastExport = lastExport
  }

  fileprivate func owns(_ mark: CanvasSketchElement) -> Bool {
    if let tag = mark.sessionID { return tag == id }
    guard let time = mark.createdAt else { return false }
    return time >= startedAt && time <= endedAt
  }

  static func localDate(_ date: Date) -> String {
    let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }

  var dates: [String] {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(secondsFromGMT: 0)
    format.dateFormat = "yyyy-MM-dd"
    guard var day = format.date(from: startedLocalDate), let end = format.date(from: endedLocalDate) else { return [] }
    var result = [String]()
    while day <= end {
      result.append(format.string(from: day))
      day.addTimeInterval(86400)
    }
    return result
  }

  public mutating func advance(to unit: BlackboardProblemOwnership.Unit?, at now: Date = .now,
                               strokes: Int = 0, diagrams: Int = 0) {
    checkpoint(at: now)
    guard let unit else { visiting = false; return }
    if visiting != true || visits.last?.problemID != unit.problemID {
      visits.append(.init(stopID: unit.stopID, problemID: unit.problemID, title: unit.title, enteredAt: now, leftAt: now))
      visiting = true
    }
    visits[visits.count - 1].strokeCount += strokes
    visits[visits.count - 1].diagramCount += diagrams
    checkpoint(at: now)
  }

  public mutating func checkpoint(at now: Date = .now) {
    endedAt = max(endedAt, now)
    endedLocalDate = Self.localDate(endedAt)
    guard visiting == true, !visits.isEmpty else { return }
    let index = visits.count - 1
    visits[index].leftAt = endedAt
    visits[index].durationSeconds = max(0, endedAt.timeIntervalSince(visits[index].enteredAt))
    let visit = visits[index]
    if visit.taught && !taughtProblemIDs.contains(visit.problemID) { taughtProblemIDs.append(visit.problemID) }
  }
}

struct LessonSnapshot {
  let units: [BlackboardProblemOwnership.Unit]
  let cards: [String: BoardCard]
  let session: ClassroomLessonSession?
  let taught: [String]

  init(ownership: BlackboardProblemOwnership, cards: [String: BoardCard], session: ClassroomLessonSession?) {
    units = ownership.units
    self.cards = cards
    self.session = session
    var ids = [String]()
    for id in session?.taughtProblemIDs ?? [] {
      let unit = ownership.units.first { $0.matches(id) }
      let canonical = unit?.problemID ?? id
      // Older logs counted taps as strokes. Do not discard a timed visit,
      // a placed diagram or a visit whose original ink has since been erased.
      if let session, let unit {
        let visits = session.visits.filter { unit.matches($0.problemID) }
        let ink = unit.nonGuideStrokes.filter(session.owns)
        if !ink.isEmpty, ink.allSatisfy(\.isClassroomTap), !visits.isEmpty,
           visits.allSatisfy({ $0.durationSeconds < 15 && $0.diagramCount == 0 }),
           visits.reduce(0, { $0 + $1.strokeCount }) <= ink.count { continue }
      }
      if !ids.contains(canonical) { ids.append(canonical) }
    }
    let active = ownership.units.compactMap { unit -> (id: String, first: Date, index: Int)? in
      guard unit.primary != nil else { return nil }
      let marks = unit.nonGuideStrokes.filter { !$0.isClassroomTap && (session?.owns($0) ?? true) }
      guard !marks.isEmpty else { return nil }
      return (unit.problemID, marks.compactMap(\.createdAt).min() ?? .distantFuture, unit.firstInkIndex ?? .max)
    }.sorted { ($0.first, $0.index) < ($1.first, $1.index) }
    for unit in active where !ids.contains(unit.id) { ids.append(unit.id) }
    taught = ids
  }
}

extension AtlasStore {
  // One row per lesson. Updating a running lesson never rewrites earlier lessons.
  private static var lessonPrefix: String { CanvasScope.key("canvas.lesson_sessions.v1") + "." }

  public func saveLessonSession(_ session: ClassroomLessonSession) throws {
    try canvasDatabase.write { db in
      guard !session.id.isEmpty else { throw AgentFault.invalid }
      let key = Self.lessonPrefix + session.id
      if let raw = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: ["view." + key]) {
        let previous = try JSONDecoder().decode(ClassroomLessonSession.self, from: Data(raw.utf8))
        guard session.startedAt == previous.startedAt, session.endedAt >= previous.endedAt,
          session.visits.count >= previous.visits.count else { throw AgentFault.invalid }
      }
      try Self.writeViewState(db, key: key, json: writingJSON(session))
    }
  }

  private func sessions(_ db: Database) throws -> [ClassroomLessonSession] {
    let prefix = "view." + Self.lessonPrefix
    return try String.fetchAll(db, sql: "SELECT value_json FROM workspace_settings WHERE key >= ? AND key < ? ORDER BY rowid",
      arguments: [prefix, String(prefix.dropLast()) + "/"]).map {
        try JSONDecoder().decode(ClassroomLessonSession.self, from: Data($0.utf8))
      }.sorted { $0.startedAt < $1.startedAt }
  }

  // Export is a read-only operation on SQLite. Keep page maps out of undo history,
  // including when exporting an older session or a board with no recorded lesson.
  private func exportLog(_ sessionID: String?) -> URL {
    let name = Data((canvasID + "\u{0}" + (sessionID ?? "")).utf8).base64EncodedString()
      .replacingOccurrences(of: "/", with: "_")
    return directory.appendingPathComponent("lesson-exports").appendingPathComponent(name + ".json")
  }

  func recordHandout(_ result: HandoutExportResult, sessionID: String?) throws {
    let url = exportLog(sessionID)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let record = ClassroomLessonSession.ExportRecord(outputPath: result.output, exportedAt: .now, mode: result.mode,
      pageCount: result.pageCount, pageMap: result.problems)
    try JSONEncoder().encode(record).write(to: url, options: .atomic)
  }

  private func lastHandout(_ id: String?) -> ClassroomLessonSession.ExportRecord? {
    guard let data = try? Data(contentsOf: exportLog(id)) else { return nil }
    return try? JSONDecoder().decode(ClassroomLessonSession.ExportRecord.self, from: data)
  }

  public func lessonSessions() throws -> [ClassroomLessonSession] {
    try canvasDatabase.read { try sessions($0) }.map { item in
      var item = item
      item.lastExport = lastHandout(item.id) ?? item.lastExport
      return item
    }
  }

  func lessonSnapshot(_ id: String?, allSessions: Bool = false,
                      currentLesson: ClassroomLessonSession? = nil) throws -> LessonSnapshot {
    try canvasDatabase.read { db in
      // A just-ended visit may have crossed the teaching threshold since the
      // last checkpoint. Preview and render the same frozen visit without saving it.
      let session: ClassroomLessonSession?
      if let currentLesson {
        guard currentLesson.id == id else { throw AgentFault.invalid }
        session = currentLesson
      } else {
        let records = try sessions(db)
        session = id == nil ? records.last : records.first { $0.id == id }
      }
      guard id == nil || session != nil else { throw AgentFault.invalid }
      let cards = try Self.boardCards(db)
      var marks = try Self.canvasSketches(db) + LectureScratchpad(store: self).read(db)
      if let session, !allSessions || id != nil {
        // Undated, untagged ink is the only available history on old boards.
        marks.removeAll { ($0.sessionID != nil || $0.createdAt != nil) && !session.owns($0) }
      }
      let ownership = try BlackboardProblemOwnership(entries: Self.mapEntries(db), cards: cards,
        stops: blackboardRoute(db)?.stops ?? [], strokes: marks)
      return LessonSnapshot(ownership: ownership, cards: cards, session: session)
    }
  }

  public func lessonSummary(sessionID: String? = nil) throws -> AgentValue {
    let snapshot = try lessonSnapshot(sessionID)
    let session = snapshot.session
    let prepared = snapshot.units.filter { $0.primary != nil }
    let last = lastHandout(session?.id) ?? session?.lastExport
    let stamps = snapshot.units.flatMap { $0.strokes.compactMap(\.createdAt) }
    let start = session?.startedAt ?? stamps.min(), end = session?.endedAt ?? stamps.max()
    let dates = session?.dates ?? start.map { ClassroomLessonSession(startedAt: $0, endedAt: end).dates } ?? []
    let taught = snapshot.taught.map { id -> AgentValue in
      let unit = prepared.first { $0.matches(id) }
      let visits = session?.visits.filter { $0.problemID == id || unit?.matches($0.problemID) == true } ?? []
      let pages = last?.pageMap.first { $0.problemID == id }
      let count = visits.reduce(0) { $0 + $1.strokeCount }
      let diagrams = visits.reduce(0) { $0 + $1.diagramCount }
      let imageCount = unit?.materials.filter { $0.role == .diagram }.count ?? 0
      let marks = unit?.nonGuideStrokes.filter { !$0.isClassroomTap && $0.diagramID == nil &&
        (session?.owns($0) ?? true) } ?? []
      return .object(["problem_id": .string(id), "stop_id": .optional(visits.first?.stopID ?? unit?.stopID),
        "title": .string(visits.first?.title ?? unit?.title ?? ""), "visit_count": .count(visits.count),
        "duration_seconds": .number(visits.reduce(0) { $0 + $1.durationSeconds }),
        "stroke_count": .count(max(count, marks.count)), "diagram_count": .count(max(diagrams + imageCount, unit?.diagramCount ?? 0)),
        "supplement_count": .count(unit?.materials.filter { $0.role == .supplement || $0.role == .example }.count ?? 0),
        "has_reference": .bool(unit?.hasReference ?? false),
        "pdf_pages": pages.map { .object(["start": .count($0.startPage), "end": .count($0.endPage)]) } ?? .null])
    }
    return .object(["session_id": .optional(session?.id), "started_at": .optional(start?.ISO8601Format()),
      "ended_at": .optional(end?.ISO8601Format()), "dates": try .encoded(dates), "taught_problems": .list(taught),
      "total_prepped_problems": .count(prepared.count),
      "untaught_problem_ids": try .encoded(prepared.map(\.problemID).filter { !snapshot.taught.contains($0) }),
      "last_export": last?.value ?? .null])
  }
}
