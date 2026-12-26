import Foundation
import Darwin

/// Only the closed vocabulary below can reach the log. Never accept free-form
/// strings, even for details (no titles, IDs, paths, prompts or coordinates).
final class ClassroomTelemetry: Sendable {
  static let shared = ClassroomTelemetry()
  private static let sid = String(UUID().uuidString.prefix(8))
  private let queue = DispatchQueue(label: "com.livingatlas.telemetry", qos: .utility)
  let directory: URL?

  enum Source: String, Sendable {
    case bar, topbar, menu, shortcut, rail, teleprompter, palette, welcome, guide, canvas, hud
  }

  enum Kind: String, Sendable {
    case enter = "class.enter", exit = "class.exit"
    case tool = "tool.select", stroke = "stroke.finish", eraser = "eraser.finish"
    case duplicate = "selection.duplicate", copy = "selection.copy", paste = "selection.paste"
    case undo = "history.undo", redo = "history.redo"
    case actual = "zoom.reset100", zoomIn = "zoom.in", zoomOut = "zoom.out", lock = "zoom.lock"
    case imported = "problem.import", jump = "problem.jump", pin = "problem.pin"
    case insert = "guide.insert", space = "space.insert"
    case clearOne = "scratch.clear_one", clearAll = "scratch.clear_all", commit = "scratch.commit"
    case start = "countdown.start", toggle = "countdown.toggle", plus = "countdown.plus1m"
    case reset = "countdown.reset", closeTimer = "countdown.close"
    case open = "prompter.open", close = "prompter.close", compact = "prompter.compact"
    case tab = "prompter.tab", check = "prompter.check_step", journal = "prompter.journal_add"
    case ai = "ai.action", diagram = "ai.place_diagram", practice = "ai.place_practice"
    case reveal = "curtain.reveal", spotlight = "spotlight.toggle", export = "handout.export"
    case openStage = "stage.open", closeStage = "stage.close", freeze = "stage.freeze"
    case welcome = "welcome.action", guide = "help.guide_open", guideAction = "help.guide_action"
  }

  enum Detail {
    case tool(CanvasSketchTool), pen(Int), ai(LectureAction), count(Int), minutes(Int)
    case erased, restoredWithOption, on, off, axes, numberLine, plotFunction, table, lesson, solution
    case pdf, html, load, guide, write, space, prompter, openStage

    var token: String {
      switch self {
      case .tool(let tool): return tool.rawValue
      case .pen(let slot): return (1...5).contains(slot) ? "pen.\(slot)" : "pen"
      case .ai(let action): return action.rawValue
      case .count(let count): return "count:\(count)"
      case .minutes(let minutes): return "\(minutes)m"
      case .erased: return "erased"
      case .restoredWithOption: return "restored_with_option"
      case .on: return "on"
      case .off: return "off"
      case .plotFunction: return "plotFunction"
      case .axes: return "axes"
      case .numberLine: return "numberLine"
      case .table: return "table"
      case .lesson: return "lesson"
      case .solution: return "solution"
      case .pdf: return "pdf"
      case .html: return "html"
      case .load: return "load"
      case .guide: return "guide"
      case .write: return "write"
      case .space: return "space"
      case .prompter: return "prompter"
      case .openStage: return "openStage"
      }
    }
  }

  struct Event: Codable, Sendable {
    let ts, sid, event, source: String
    let detail: String?
    let blackboard, lecturing: Bool

    func encode(to encoder: Encoder) throws {
      var row = encoder.container(keyedBy: CodingKeys.self)
      try row.encode(ts, forKey: .ts)
      try row.encode(sid, forKey: .sid)
      try row.encode(event, forKey: .event)
      try row.encode(source, forKey: .source)
      try row.encode(detail, forKey: .detail)
      try row.encode(blackboard, forKey: .blackboard)
      try row.encode(lecturing, forKey: .lecturing)
    }
  }

  struct Context: Sendable {
    let logger: ClassroomTelemetry
    let blackboard, lecturing: Bool

    func record(_ kind: Kind, _ source: Source, _ detail: Detail? = nil) {
      logger.record(kind, source: source, detail: detail, blackboard: blackboard, lecturing: lecturing)
    }
  }

  init(directory: URL? = nil) {
    let process = ProcessInfo.processInfo
    let testing = process.environment["XCTestConfigurationFilePath"] != nil
      || process.environment["XCTestBundlePath"] != nil
      || Bundle.main.bundleURL.pathExtension == "xctest"
      || CommandLine.arguments.first?.contains(".xctest") == true
      || ["xctest", "swiftpm-testing-helper"].contains(process.processName)
      || NSClassFromString("XCTestCase") != nil
    self.directory = directory ?? (testing ? nil : FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Logs/Living Atlas/授课操作统计", isDirectory: true))
  }

  func record(_ kind: Kind, source: Source, detail: Detail? = nil, blackboard: Bool, lecturing: Bool) {
    guard let directory else { return }
    let now = Date(), token = detail?.token
    queue.async {
      let stamp = now.ISO8601Format(.init(includingFractionalSeconds: true))
      let day = now.ISO8601Format(.init(timeZone: .current).year().month().day())
      let row = Event(ts: stamp, sid: Self.sid, event: kind.rawValue, source: source.rawValue,
        detail: token, blackboard: blackboard, lecturing: lecturing)
      do {
        var data = try JSONEncoder().encode(row)
        data.append(0x0A)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent(day + ".jsonl")
        // O_APPEND also protects against overwriting another running instance.
        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
      } catch {
        // A read-only or full disk must never interrupt a lesson.
      }
    }
  }

  func flush() { queue.sync {} }

  static func summarize(file url: URL) throws -> [String: Int] {
    let decoder = JSONDecoder()
    var counts: [String: Int] = [:]
    for line in try Data(contentsOf: url).split(separator: 0x0A) {
      let row = try decoder.decode(Event.self, from: line)
      counts[row.event + (row.detail.map { ":" + $0 } ?? ""), default: 0] += 1
    }
    return counts
  }
}

extension MapOverview {
  var classroomStats: ClassroomTelemetry.Context {
    .init(logger: s.telemetry, blackboard: blackboard.enabled, lecturing: lecturing)
  }

  func track(_ kind: ClassroomTelemetry.Kind, _ source: ClassroomTelemetry.Source,
             _ detail: ClassroomTelemetry.Detail? = nil) {
    guard blackboard.enabled || lecturing || kind == .exit else { return }
    classroomStats.record(kind, source, detail)
  }
}
