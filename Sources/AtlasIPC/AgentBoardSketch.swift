import Foundation

public struct AgentBoardSketch {
  public static let method = "board.sketch"
  public enum Action: String { case list, draw, remove, clear, importExcalidraw = "import-excalidraw" }
  public enum Layer: String { case board, scratchpad }
  public static let parameters: Set<String> = ["action", "canvas", "board", "apply", "layer", "elements",
    "clear", "ids", "document", "offset_x", "offset_y"]

  public let action: Action
  public let layer: Layer
  public let apply, clear: Bool
  public let canvas, board: String?
  public let elements: [AgentValue]
  public let ids: Set<String>
  public let document: AgentValue?
  public let offsetX, offsetY: Double

  public init(params: [String: AgentValue]) throws {
    guard let action = Action(rawValue: params["action"]?.text ?? ""),
      let layer = Layer(rawValue: (params["layer"] ?? .string("board")).text ?? ""),
      case .bool(let apply) = params["apply"] ?? .bool(false),
      case .bool(let clear) = params["clear"] ?? .bool(false),
      case .number(let dx) = params["offset_x"] ?? .number(0),
      case .number(let dy) = params["offset_y"] ?? .number(0),
      case .list(let ids) = params["ids"] ?? .list([]),
      case .list(let elements) = params["elements"] ?? .list([]),
      ["canvas", "board"].compactMap({ params[$0] }).allSatisfy({ $0.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false })
    else { throw AgentFault.invalid }
    var keys: Set<String> = ["action", "canvas", "board"]
    if action != .list { keys.insert("apply") }
    if action != .importExcalidraw { keys.insert("layer") }
    switch action {
    case .list, .clear: break
    case .draw:
      guard params["elements"] != nil, !elements.isEmpty || clear else { throw AgentFault.invalid }
      keys.formUnion(["clear", "elements"])
    case .remove:
      guard !ids.isEmpty, ids.allSatisfy({ $0.text?.isEmpty == false }) else { throw AgentFault.invalid }
      keys.insert("ids")
    case .importExcalidraw:
      guard params["document"]?.fields?["type"]?.text == "excalidraw" else { throw AgentFault.invalid }
      keys.formUnion(["document", "offset_x", "offset_y"])
    }
    guard Set(params.keys).isSubset(of: keys) else { throw AgentFault.invalid }
    self.action = action
    self.layer = layer
    self.apply = apply
    self.clear = clear
    self.canvas = params["canvas"]?.text
    self.board = params["board"]?.text
    self.elements = elements
    self.ids = Set(ids.compactMap(\.text))
    self.document = params["document"]
    self.offsetX = dx
    self.offsetY = dy
  }
}
