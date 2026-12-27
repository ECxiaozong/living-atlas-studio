import AtlasCore
import AtlasIPC
import Foundation

/// Standard Model Context Protocol (MCP) JSON-RPC 2.0 server over stdio (`atlas mcp`).
enum MCPServer {
  static let protocolVersion = "2024-11-05"
  static let serverName = "living-atlas"
  static let serverVersion = "0.54.0"

  static func run(paths: AgentPaths) -> Never {
    let stdin = FileHandle.standardInput
    let stdout = FileHandle.standardOutput
    var buffer = Data()
    while true {
      let chunk = stdin.availableData
      if chunk.isEmpty { break }
      buffer.append(chunk)
      while let newline = buffer.firstIndex(of: 0x0A) {
        let lineData = buffer[..<newline]
        buffer.removeSubrange(...newline)
        let trimmed = lineData.filter { $0 != 0x0D }
        guard !trimmed.isEmpty else { continue }
        if let reply = handleMessage(Data(trimmed), paths: paths) {
          stdout.write(reply + Data("\n".utf8))
        }
      }
    }
    exit(0)
  }

  static func handleMessage(_ data: Data, paths: AgentPaths) -> Data? {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let method = obj["method"] as? String else {
      return encodeError(id: NSNull(), code: -32700, message: "Parse error")
    }
    let id = obj["id"]
    let params = obj["params"] as? [String: Any] ?? [:]

    // Notifications (no `id`) receive no response per JSON-RPC 2.0.
    guard let id else { return nil }

    switch method {
    case "initialize":
      return encodeResult(id: id, result: [
        "protocolVersion": protocolVersion,
        "capabilities": ["tools": ["listChanged": false]],
        "serverInfo": ["name": serverName, "version": serverVersion],
      ])
    case "ping":
      return encodeResult(id: id, result: [:])
    case "tools/list":
      return encodeResult(id: id, result: ["tools": AtlasCommandCatalog.commands.compactMap(\.tool)])
    case "tools/call":
      guard let toolName = params["name"] as? String else {
        return encodeError(id: id, code: -32602, message: "Missing tool name")
      }
      let arguments = params["arguments"] as? [String: Any] ?? [:]
      return callTool(id: id, name: toolName, arguments: arguments, paths: paths)
    default:
      return encodeError(id: id, code: -32601, message: "Method not found: \(method)")
    }
  }

  private static func callTool(id: Any, name: String, arguments: [String: Any], paths: AgentPaths) -> Data {
    guard let command = AtlasCommandCatalog.commands.first(where: { $0.toolName == name }) else {
      return encodeError(id: id, code: -32602, message: "Unknown tool: \(name)")
    }
    let ipcMethod = command.method
    let ipcParams: [String: AgentValue]
    do {
      let values = try JSONDecoder().decode([String: AgentValue].self, from: JSONSerialization.data(withJSONObject: arguments))
      ipcParams = try command.parameters(values)
      switch ipcMethod {
      case AgentBoardTour.method: _ = try AgentBoardTour(params: ipcParams)
      case AgentBoardSketch.method: _ = try AgentBoardSketch(params: ipcParams)
      case AgentBoardDiff.method: _ = try AgentBoardDiff(params: ipcParams)
      case AgentWidgetOpen.method: _ = try AgentWidgetOpen(params: ipcParams)
      case AgentCanvasSnapshot.method: _ = try AgentCanvasSnapshot(params: ipcParams)
      default: break
      }
    } catch { return encodeError(id: id, code: -32602, message: AgentFault.invalid.message) }
    let requestID = arguments["request_id"] as? String ?? UUID().uuidString
    let workspace = arguments[name == "open_widget" ? "workspace_id" : "workspace"] as? String
    do {
      if ipcMethod == "board.create" { try BoardTemplateCatalog.validateInput(ipcParams) }
      let reply = try execute(command, workspace: workspace, project: arguments["project_dir"] as? String,
                              params: ipcParams, id: requestID, paths: paths)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      let text = String(decoding: try encoder.encode(reply), as: UTF8.self)
      var result: [String: Any] = [
        "content": [["type": "text", "text": text]],
        "isError": reply.error != nil,
      ]
      if [BlackboardDiagramCheck.method, "blackboard.lesson-summary", "blackboard.export-handout"].contains(ipcMethod), let report = reply.result {
        result["structuredContent"] = try JSONSerialization.jsonObject(with: encoder.encode(report))
      }
      return encodeResult(id: id, result: result)
    } catch {
      return encodeResult(id: id, result: [
        "content": [["type": "text", "text": error.localizedDescription]],
        "isError": true,
      ])
    }
  }

  private static func encodeResult(id: Any, result: [String: Any]) -> Data {
    let payload: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
    return (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
  }

  private static func encodeError(id: Any, code: Int, message: String) -> Data {
    let payload: [String: Any] = [
      "jsonrpc": "2.0",
      "id": id,
      "error": ["code": code, "message": message],
    ]
    return (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
  }

}
