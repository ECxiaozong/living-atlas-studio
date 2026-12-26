import Foundation

public enum AgentValue: Codable, Equatable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case list([AgentValue])
  case object([String: AgentValue])
  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let v = try? c.decode(Bool.self) {
      self = .bool(v)
    } else if let v = try? c.decode(Double.self) {
      self = .number(v)
    } else if let v = try? c.decode(String.self) {
      self = .string(v)
    } else if let v = try? c.decode([AgentValue].self) {
      self = .list(v)
    } else {
      self = .object(try c.decode([String: AgentValue].self))
    }
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .null: try c.encodeNil()
    case .bool(let v): try c.encode(v)
    case .number(let v): try c.encode(v)
    case .string(let v): try c.encode(v)
    case .list(let v): try c.encode(v)
    case .object(let v): try c.encode(v)
    }
  }
  public var text: String? {
    if case .string(let s) = self { return s }
    return nil
  }
  public var integer: Int? {
    if case .number(let s) = self { return Int(exactly: s) }
    return nil
  }
  public var fields: [String: AgentValue]? {
    if case .object(let o) = self { return o }
    return nil
  }
  public static func encoded<T: Encodable>(_ value: T) throws -> Self {
    try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(value))
  }
  public func decoded<T: Decodable>(_ type: T.Type) throws -> T {
    try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
  }
}

public struct AgentFault: Error, LocalizedError, Codable, Equatable, Sendable {
  public let code, message: String
  public init(_ code: String, _ message: String) {
    self.code = code
    self.message = message
  }
  public var errorDescription: String? { "\(code) · \(message)" }
  public static let denied = Self("CAPABILITY_DENIED", IPCL10n.denied)
  public static let invalid = Self("INVALID_REQUEST", IPCL10n.invalidRequest)
  public static let absent = Self("APP_NOT_RUNNING", IPCL10n.appRequired)
}

public struct AgentRequest: Codable, Sendable {
  enum CodingKeys: String, CodingKey {
    case protocolVersion = "protocol_version"
    case requestID = "request_id"
    case method, capability, workspace, params
    case projectDirectory = "project_dir"
  }
  public let protocolVersion: Int
  public let requestID, method, capability: String
  public let workspace: String?
  public let projectDirectory: String?
  public let params: [String: AgentValue]
  public init(
    method: String, workspace: String?, params: [String: AgentValue] = [:], capability: String,
    requestID: String = UUID().uuidString, protocolVersion: Int = 1, projectDirectory: String? = nil
  ) {
    self.protocolVersion = protocolVersion
    self.projectDirectory = projectDirectory
    self.requestID = requestID
    self.method = method
    self.workspace = workspace
    self.params = params
    self.capability = capability
  }
}
public struct AgentReply: Codable, Sendable {
  enum CodingKeys: String, CodingKey {
    case protocolVersion = "protocol_version"
    case requestID = "request_id"
    case result, error
  }
  public let protocolVersion: Int
  public let requestID: String?
  public let result: AgentValue?
  public let error: AgentFault?
  public init(_ request: String?, result: AgentValue) {
    protocolVersion = 1
    requestID = request
    self.result = result
    error = nil
  }
  public init(_ request: String?, error: AgentFault) {
    protocolVersion = 1
    requestID = request
    result = nil
    self.error = error
  }
}
public struct AgentCredential: Codable, Sendable {
  public let workspace, token: String
  public init(workspace: String, token: String) {
    self.workspace = workspace
    self.token = token
  }
}

public struct AgentWidgetOpen: Sendable {
  public enum Mode: String, Sendable { case play, edit }
  public static let method = "widget.open"
  public enum Presentation: String, Sendable { case sheet, workspace }
  public let presentation: Presentation
  public let plugin: String?
  public let card: String?
  public let mode: Mode?
  public let canvas: String?

  public init(params: [String: AgentValue]) throws {
    func query(_ key: String) throws -> String? {
      guard let raw = params[key] else { return nil }
      guard let text = raw.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw AgentFault.invalid }
      return text
    }
    let card = try query("card")
    plugin = try query("plugin")
    guard let presentation = Presentation(rawValue: try query("presentation") ?? (card == nil ? "workspace" : "sheet")),
      card != nil || (plugin != nil && presentation == .workspace),
      Set(params.keys).isSubset(of: ["card", "plugin", "presentation", "mode", "canvas"]),
      params["canvas"] == nil || params["canvas"]?.text?.isEmpty == false else { throw AgentFault.invalid }
    let mode = params["mode"]?.text.flatMap(Mode.init(rawValue:))
    guard params["mode"] == nil || mode != nil else { throw AgentFault.invalid }
    self.presentation = presentation
    self.card = card
    self.mode = mode
    self.canvas = params["canvas"]?.text
  }
}

public enum AgentBoardReportFormat: String, Sendable {
  case json, markdown

  public static let methods: Set<String> = [
    "search", "canvas.list", "board.doctor", "board.tags", AgentBoardOutline.method, AgentBoardDiff.method,
  ]

  public init(parameter: AgentValue?) throws {
    guard let format = Self(rawValue: (parameter ?? .string("json")).text ?? "") else {
      throw AgentFault("INVALID_REQUEST", IPCL10n.boardReportFormat)
    }
    self = format
  }
}

public struct AgentBoardOutline: Sendable {
  public static let method = "board.outline"
  public typealias Format = AgentBoardReportFormat
  public let format: Format
  public let query: String
  public let onlyOpenReviews: Bool

  public init(params: [String: AgentValue]) throws {
    self.format = try Format(parameter: params["format"])
    guard Set(params.keys).isSubset(of: ["query", "only-open-reviews", "format"]),
      case .bool(let onlyOpenReviews) = params["only-open-reviews"] ?? .bool(false),
      let query = (params["query"] ?? .string("")).text else { throw AgentFault.invalid }
    self.query = query
    self.onlyOpenReviews = onlyOpenReviews
  }
}

public struct AgentBoardDiff: Sendable {
  public static let method = "board.diff"
  public let checkpoint: String
  public let isRange: Bool
  public let board: String?
  public let format: AgentBoardReportFormat

  public init(params: [String: AgentValue]) throws {
    format = try AgentBoardReportFormat(parameter: params["format"])
    let batch = params["batch"]?.text, since = params["since"]?.text
    guard Set(params.keys).isSubset(of: ["batch", "since", "board", "format"]),
      params.values.allSatisfy({ $0.text?.isEmpty == false }),
      (batch != nil) != (since != nil), params["board"] == nil || since != nil,
      let checkpoint = batch ?? since else { throw AgentFault.invalid }
    self.checkpoint = checkpoint
    isRange = since != nil
    board = params["board"]?.text
  }
}

public struct AgentObsidianCardExport: Sendable {
  public static let method = "board.export-card-obsidian"
  public let id: String
  public let includeReviews: Bool

  public init(params: [String: AgentValue]) throws {
    guard Set(params.keys).isSubset(of: ["id", "no-reviews"]),
      let id = params["id"]?.text, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      case .bool(let noReviews) = params["no-reviews"] ?? .bool(false) else { throw AgentFault.invalid }
    self.id = id
    includeReviews = !noReviews
  }
}

public struct AgentObsidianExport: Sendable {
  public static let method = "board.export-obsidian"
  public enum Scope: String, Sendable { case workspace, current }
  public let output: String
  public let scope: Scope
  public let noCards, noReviews: Bool

  public init(params: [String: AgentValue]) throws {
    guard Set(params.keys).isSubset(of: ["output", "scope", "no-cards", "no-reviews"]),
      let output = params["output"]?.text, output.hasPrefix("/"), !output.utf8.contains(0),
      let scope = Scope(rawValue: (params["scope"] ?? .string("workspace")).text ?? "") else { throw AgentFault.invalid }
    func flag(_ key: String) throws -> Bool {
      guard case .bool(let enabled) = params[key] ?? .bool(false) else { throw AgentFault.invalid }
      return enabled
    }
    self.output = output
    self.scope = scope
    noCards = try flag("no-cards")
    noReviews = try flag("no-reviews")
  }
}

public struct AgentCanvasSnapshot: Sendable {
  public static let method = "canvas.snapshot"

  public enum Target: Equatable, Sendable {
    case region(String)
    case card(String)
  }

  public let output: String
  public let width: Int
  public let target: Target?

  public init(params: [String: AgentValue]) throws {
    guard Set(params.keys).isSubset(of: ["canvas", "output", "width", "region", "card"]),
      params["canvas"] == nil || params["canvas"]?.text != nil,
      let output = params["output"]?.text, output.hasPrefix("/"), !output.utf8.contains(0),
      URL(fileURLWithPath: output).pathExtension.lowercased() == "png",
      params["region"] == nil || params["card"] == nil else { throw AgentFault.invalid }

    func query(_ key: String) throws -> String? {
      guard let value = params[key] else { return nil }
      guard let text = value.text?.trimmingCharacters(in: .whitespacesAndNewlines),
        !text.isEmpty else { throw AgentFault.invalid }
      return text
    }
    let target = try query("region").map(Target.region) ?? query("card").map(Target.card)
    let width = params["width"] == nil ? (target == nil ? 3200 : 1600) : params["width"]?.integer ?? 0
    guard (64...8192).contains(width) else { throw AgentFault.invalid }
    self.output = output
    self.width = width
    self.target = target
  }
}

public struct AgentBoardTour: Sendable {
  public static let method = "board.tour"
  public enum Action: String, Sendable { case get, set, reset }
  public let action: Action
  public let canvas, board: String?
  public let apply, focus: Bool
  public let format: AgentBoardReportFormat
  public let stops: [AgentValue]
  public let spotlight: Bool

  public init(params: [String: AgentValue]) throws {
    guard let action = Action(rawValue: (params["action"] ?? .string("get")).text ?? ""),
      case .bool(let apply) = params["apply"] ?? .bool(false),
      case .bool(let focus) = params["focus"] ?? .bool(false) else { throw AgentFault.invalid }
    var allowed: Set<String> = ["action", "canvas", "board"]
    switch action {
    case .get: allowed.insert("format")
    case .reset: allowed.insert("apply")
    case .set: allowed.formUnion(["apply", "focus", "stops", "spotlight"])
    }
    guard Set(params.keys).isSubset(of: allowed),
      ["canvas", "board"].compactMap({ params[$0] }).allSatisfy({ $0.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }),
      case .list(let stops) = params["stops"] ?? .list([]), action != .set || params["stops"] != nil,
      case .bool(let spotlight) = params["spotlight"] ?? .bool(false) else { throw AgentFault.invalid }
    self.action = action
    self.canvas = params["canvas"]?.text
    self.board = params["board"]?.text
    self.apply = apply
    self.focus = focus
    self.stops = stops
    self.spotlight = spotlight
    format = try AgentBoardReportFormat(parameter: params["format"])
  }
}
