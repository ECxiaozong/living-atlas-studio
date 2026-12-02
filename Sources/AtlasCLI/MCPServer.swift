import AtlasCore
import AtlasIPC
import Foundation

/// Standard Model Context Protocol (MCP) JSON-RPC 2.0 server over stdio (`atlas mcp`).
enum MCPServer {
  static let protocolVersion = "2024-11-05"
  static let serverName = "living-atlas"
  static let serverVersion = "0.24.0"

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
      return encodeResult(id: id, result: ["tools": toolCatalog])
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
    let workspace = arguments[name == "open_widget" ? "workspace_id" : "workspace"] as? String
    let requestID = (arguments["request_id"] as? String) ?? UUID().uuidString
    var ipcMethod: String
    var ipcParams = [String: AgentValue]()

    func str(_ key: String) -> String? { arguments[key] as? String }
    func num(_ key: String) -> Double? {
      if let d = arguments[key] as? Double { return d }
      if let i = arguments[key] as? Int { return Double(i) }
      return nil
    }
    func flag(_ key: String) -> Bool? {
      guard let value = arguments[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
      return value.boolValue
    }

    switch name {
    case "list_workspaces":
      ipcMethod = "workspace.list"
    case "list_canvases":
      ipcMethod = "canvas.list"
    case "create_canvas":
      ipcMethod = "canvas.create"
      if let t = str("title") { ipcParams["title"] = .string(t) }
      if let f = flag("focus") { ipcParams["focus"] = .bool(f) }
    case "list_boards":
      ipcMethod = "board.list"
      if let bid = str("board_id") { ipcParams["id"] = .string(bid) }
    case "list_card_links":
      guard Set(arguments.keys).isSubset(of: ["card_id", "workspace"]),
        arguments.values.allSatisfy({ ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false })
      else { return encodeError(id: id, code: -32602, message: AgentFault.invalid.message) }
      ipcMethod = "board.link.list"
      if let card = str("card_id") { ipcParams["card"] = .string(card) }
    case "connect_cards", "disconnect_card_link":
      let adding = name == "connect_cards"
      let keys = adding ? ["from_card_id": "from", "to_card_id": "to", "relation": "relation", "note": "note"] : ["link_id": "id"]
      let required = adding ? ["from_card_id", "to_card_id"] : ["link_id"]
      guard Set(arguments.keys).isSubset(of: Set(keys.keys).union(["workspace", "request_id", "apply"])),
        arguments.keys.allSatisfy({ $0 == "apply" ? flag($0) != nil : str($0) != nil }),
        required.allSatisfy({ str($0)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }),
        str("relation").map({ MapRelation(rawValue: $0) != nil }) != false
      else { return encodeError(id: id, code: -32602, message: AgentFault.invalid.message) }
      ipcMethod = adding ? "board.link.add" : "board.link.remove"
      for (argument, parameter) in keys {
        if let value = str(argument) { ipcParams[parameter] = .string(value) }
      }
      if let apply = flag("apply") { ipcParams["apply"] = .bool(apply) }
    case "diagnose_board_health":
      guard Set(arguments.keys).isSubset(of: ["board_id", "workspace"]),
        arguments.values.allSatisfy({ ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false })
      else { return encodeError(id: id, code: -32602, message: AgentFault.invalid.message) }
      ipcMethod = "board.doctor"
      if let board = str("board_id") { ipcParams["board"] = .string(board) }
    case "list_board_templates":
      guard arguments.isEmpty else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
      ipcMethod = "board.templates"
    case "diff_board_changes":
      ipcMethod = "board.diff"
      let keys = ["batch_id": "batch", "since_batch_id": "since", "board_id": "board"]
      guard Set(arguments.keys).isSubset(of: Set(keys.keys).union(["workspace"])),
        arguments.values.allSatisfy({ ($0 as? String)?.isEmpty == false }),
        (str("batch_id") != nil) != (str("since_batch_id") != nil),
        str("board_id") == nil || str("since_batch_id") != nil else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
      for (argument, parameter) in keys {
        if let value = str(argument) { ipcParams[parameter] = .string(value) }
      }
    case "create_board":
      ipcMethod = "board.create"
      let strings = ["workspace", "request_id", "title", "markdown", "canvas_id"]
      let flags = ["new_canvas", "into_current", "apply", "focus"]
      guard Set(arguments.keys).isSubset(of: Set(strings + flags + ["template"])),
        strings.allSatisfy({ arguments[$0] == nil || str($0) != nil }),
        flags.allSatisfy({ arguments[$0] == nil || flag($0) != nil }) else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
      if let t = str("title") { ipcParams["title"] = .string(t) }
      if let md = str("markdown") { ipcParams["markdown"] = .string(md) }
      if arguments["template"] != nil { ipcParams["template"] = str("template").map(AgentValue.string) ?? .null }
      if let cid = str("canvas_id") { ipcParams["canvas"] = .string(cid) }
      if let nc = flag("new_canvas") { ipcParams["new-canvas"] = .bool(nc) }
      if let ic = flag("into_current") { ipcParams["into-current"] = .bool(ic) }
      ipcParams["apply"] = .bool(flag("apply") ?? true)
      if let f = flag("focus") { ipcParams["focus"] = .bool(f) }
    case "sync_board":
      ipcMethod = "board.sync"
      guard ["apply", "prune_protected"].allSatisfy({ arguments[$0] == nil || flag($0) != nil }),
        arguments["workspace"] == nil || str("workspace") != nil else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
      if let bid = str("board_id") { ipcParams["board"] = .string(bid) }
      if let md = str("markdown") { ipcParams["markdown"] = .string(md) }
      if let prune = flag("prune_protected") { ipcParams["prune-protected"] = .bool(prune) }
      if let r = str("relayout") { ipcParams["relayout"] = .string(r) }
      ipcParams["apply"] = .bool(flag("apply") ?? true)
      if let f = flag("focus") { ipcParams["focus"] = .bool(f) }
    case "layout_board":
      ipcMethod = "board.layout"
      if let bid = str("board_id") { ipcParams["board"] = .string(bid) }
      if let m = str("mode") { ipcParams["mode"] = .string(m) }
    case "delete_board_region":
      ipcMethod = "board.delete-region"
      guard let board = str("board_id"), let key = str("key"),
        arguments["workspace"] == nil || str("workspace") != nil,
        arguments["canvas_id"] == nil || str("canvas_id") != nil,
        arguments["force"] == nil || flag("force") != nil else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
      ipcParams = ["board": .string(board), "key": .string(key)]
      if let canvas = str("canvas_id") { ipcParams["canvas"] = .string(canvas) }
      if let force = flag("force") { ipcParams["force"] = .bool(force) }
    case "move_board_region":
      ipcMethod = "board.move"
      if let bid = str("board_id") { ipcParams["board"] = .string(bid) }
      if let k = str("key") { ipcParams["key"] = .string(k) }
      if let x = num("x") { ipcParams["x"] = .number(x) }
      if let y = num("y") { ipcParams["y"] = .number(y) }
    case "open_widget":
      ipcMethod = AgentWidgetOpen.method
      guard ["card", "plugin", "presentation", "mode", "canvas_id", "workspace_id"].allSatisfy({ arguments[$0] == nil || str($0) != nil }) else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
      for key in ["card", "plugin", "presentation", "mode"] {
        if let value = str(key) { ipcParams[key] = .string(value) }
      }
      if let canvas = str("canvas_id") { ipcParams["canvas"] = .string(canvas) }
      guard (try? AgentWidgetOpen(params: ipcParams)) != nil else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
    case "snapshot_canvas":
      ipcMethod = AgentCanvasSnapshot.method
      if let cid = str("canvas_id") { ipcParams["canvas"] = .string(cid) }
      if let out = str("output") { ipcParams["output"] = .string(URL(fileURLWithPath: out).standardizedFileURL.path) }
      if let w = num("width") { ipcParams["width"] = .number(w) }
      for key in ["region", "card"] where arguments[key] != nil {
        guard let query = str(key) else { return encodeError(id: id, code: -32602, message: AgentFault.invalid.message) }
        ipcParams[key] = .string(query)
      }
      guard (try? AgentCanvasSnapshot(params: ipcParams)) != nil else {
        return encodeError(id: id, code: -32602, message: AgentFault.invalid.message)
      }
    case "export_board":
      ipcMethod = "board.export"
      if let cid = str("canvas_id") { ipcParams["canvas"] = .string(cid) }
      if let fmt = str("format") { ipcParams["format"] = .string(fmt) }
      if let out = str("output") { ipcParams["output"] = .string(URL(fileURLWithPath: out).standardizedFileURL.path) }
    case "list_review_marks":
      ipcMethod = "board.marks"
      if let cid = str("canvas_id") { ipcParams["canvas"] = .string(cid) }
      if let bid = str("board_id") { ipcParams["board"] = .string(bid) }
      if let u = flag("unresolved") { ipcParams["unresolved"] = .bool(u) }
    case "resolve_review_mark":
      ipcMethod = "board.mark-resolve"
      if let mid = str("mark_id") { ipcParams["id"] = .string(mid) }
      if let res = str("resolution") { ipcParams["resolution"] = .string(res) }
    default:
      return encodeError(id: id, code: -32602, message: "Unknown tool: \(name)")
    }

    do {
      if ipcMethod == "board.create" { try BoardTemplateCatalog.validateInput(ipcParams) }
      let reply = ipcMethod == "board.templates" ? AgentReply(requestID, result: BoardTemplateCatalog.listing)
        : try AgentClient.request(method: ipcMethod, workspace: workspace, params: ipcParams, id: requestID, paths: paths)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      let text = String(decoding: try encoder.encode(reply), as: UTF8.self)
      return encodeResult(id: id, result: [
        "content": [["type": "text", "text": text]],
        "isError": reply.error != nil,
      ])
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

  private static func schema(properties: [String: [String: Any]], required: [String] = []) -> [String: Any] {
    var obj: [String: Any] = ["type": "object", "properties": properties]
    if !required.isEmpty { obj["required"] = required }
    return obj
  }

  static let toolCatalog: [[String: Any]] = [
    [
      "name": "list_workspaces",
      "description": "List active Living Atlas workspaces available over the local Unix socket.",
      "inputSchema": schema(properties: [:]),
    ],
    [
      "name": "list_canvases",
      "description": "List all canvases in the active Living Atlas workspace.",
      "inputSchema": schema(properties: ["workspace": ["type": "string"]]),
    ],
    [
      "name": "create_canvas",
      "description": "Create a new canvas inside the active Living Atlas workspace.",
      "inputSchema": schema(properties: [
        "title": ["type": "string"],
        "focus": ["type": "boolean"],
      ], required: ["title"]),
    ],
    [
      "name": "list_boards",
      "description": "List boards with region bounds, pin status, and layout_warnings (overlaps, gaps, order mismatches, out_of_bounds_cards).",
      "inputSchema": schema(properties: ["board_id": ["type": "string"]]),
    ],
    [
      "name": "list_card_links",
      "description": CoreL10n.CardLinks.listHelp,
      "annotations": ["readOnlyHint": true],
      "inputSchema": schema(properties: ["card_id": ["type": "string", "minLength": 1], "workspace": ["type": "string"]]),
    ],
    [
      "name": "connect_cards",
      "description": CoreL10n.CardLinks.connectHelp,
      "annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": true],
      "inputSchema": schema(properties: [
        "from_card_id": ["type": "string", "minLength": 1], "to_card_id": ["type": "string", "minLength": 1],
        "relation": ["type": "string", "enum": MapRelation.allCases.map(\.rawValue), "default": "related_to"],
        "note": ["type": "string"], "apply": ["type": "boolean", "default": false],
        "workspace": ["type": "string"], "request_id": ["type": "string"],
      ], required: ["from_card_id", "to_card_id"]),
    ],
    [
      "name": "disconnect_card_link",
      "description": CoreL10n.CardLinks.disconnectHelp,
      "annotations": ["readOnlyHint": false, "destructiveHint": true],
      "inputSchema": schema(properties: [
        "link_id": ["type": "string", "minLength": 1], "apply": ["type": "boolean", "default": false],
        "workspace": ["type": "string"], "request_id": ["type": "string"],
      ], required: ["link_id"]),
    ],
    [
      "name": "diagnose_board_health",
      "description": CoreL10n.BoardDoctor.help,
      "annotations": ["readOnlyHint": true],
      "inputSchema": schema(properties: [
        "board_id": ["type": "string", "minLength": 1],
        "workspace": ["type": "string", "minLength": 1],
      ]),
    ],
    [
      "name": "diff_board_changes",
      "description": CoreL10n.RevisionDiff.help,
      "annotations": ["readOnlyHint": true],
      "inputSchema": schema(properties: [
        "batch_id": ["type": "string", "minLength": 1],
        "since_batch_id": ["type": "string", "minLength": 1],
        "board_id": ["type": "string", "minLength": 1],
        "workspace": ["type": "string", "minLength": 1],
      ]).merging(["oneOf": [
        ["required": ["batch_id"], "not": ["anyOf": [["required": ["since_batch_id"]], ["required": ["board_id"]]]]],
        ["required": ["since_batch_id"], "not": ["required": ["batch_id"]]],
      ]]) { _, mode in mode },
    ],
    [
      "name": "list_board_templates",
      "description": CoreL10n.BoardTemplates.listHelp,
      "annotations": ["readOnlyHint": true],
      "inputSchema": schema(properties: [:]),
    ],
    [
      "name": "create_board",
      "description": CoreL10n.BoardTemplates.createHelp,
      "inputSchema": schema(properties: [
        "title": ["type": "string"],
        "markdown": ["type": "string"],
        "template": ["type": "string", "enum": BoardTemplateCatalog.templates.map(\.id)],
        "canvas_id": ["type": "string"],
        "new_canvas": ["type": "boolean"],
        "into_current": ["type": "boolean"],
        "apply": ["type": "boolean"],
        "focus": ["type": "boolean"],
      ], required: ["title"]).merging(["oneOf": [
        ["required": ["markdown"]], ["required": ["template"]],
      ]]) { _, mode in mode },
    ],
    [
      "name": "sync_board",
      "description": "Synchronize an existing board with revised Markdown while respecting pinned regions and returning layout_warnings.",
      "inputSchema": schema(properties: [
        "board_id": ["type": "string"],
        "markdown": ["type": "string"],
        "prune_protected": ["type": "boolean", "description": BoardCLIHelp.prune],
        "relayout": ["type": "string", "enum": ["auto", "all", "keep"]],
        "apply": ["type": "boolean"],
        "focus": ["type": "boolean"],
      ], required: ["board_id", "markdown"]),
    ],
    [
      "name": "layout_board",
      "description": "Tidy and repack board groups with zero overlaps, snapping escaped unpinned child cards back into their parent lanes.",
      "inputSchema": schema(properties: [
        "board_id": ["type": "string"],
        "mode": ["type": "string", "enum": ["auto", "all"]],
      ], required: ["board_id"]),
    ],
    [
      "name": "delete_board_region",
      "description": BoardCLIHelp.deleteRegion,
      "inputSchema": schema(properties: [
        "board_id": ["type": "string"], "key": ["type": "string"], "canvas_id": ["type": "string"],
        "workspace": ["type": "string"], "force": ["type": "boolean"], "request_id": ["type": "string"],
      ], required: ["board_id", "key"]),
    ],
    [
      "name": "move_board_region",
      "description": "Move and pin a specific board region to exact world coordinates (x, y).",
      "inputSchema": schema(properties: [
        "board_id": ["type": "string"],
        "key": ["type": "string"],
        "x": ["type": "number"],
        "y": ["type": "number"],
      ], required: ["board_id", "key", "x", "y"]),
    ],
    [
      "name": "open_widget",
      "description": BoardCLIHelp.openWidget,
      "inputSchema": schema(properties: [
        "card": ["type": "string"],
        "plugin": ["type": "string"],
        "presentation": ["type": "string", "enum": ["sheet", "workspace"]],
        "mode": ["type": "string", "enum": ["play", "edit"]],
        "workspace_id": ["type": "string"],
        "canvas_id": ["type": "string"],
      ]),
    ],
    [
      "name": "snapshot_canvas",
      "description": BoardCLIHelp.snapshot,
      "inputSchema": schema(properties: [
        "canvas_id": ["type": "string"],
        "output": ["type": "string"],
        "width": ["type": "integer"],
        "region": ["type": "string"],
        "card": ["type": "string"],
      ], required: ["output"]),
    ],
    [
      "name": "export_board",
      "description": "Export a board as paginated PNG atlas, multi-page PDF booklet, offline interactive HTML, or LLM-ready Markdown engineering spec.",
      "inputSchema": schema(properties: [
        "canvas_id": ["type": "string"],
        "format": ["type": "string", "enum": ["atlas", "pdf", "html", "markdown"]],
        "output": ["type": "string"],
      ], required: ["format", "output"]),
    ],
    [
      "name": "list_review_marks",
      "description": "List meeting review pins (questions, risks, todos, approved decisions) on a board.",
      "inputSchema": schema(properties: [
        "canvas_id": ["type": "string"],
        "board_id": ["type": "string"],
        "unresolved": ["type": "boolean"],
      ]),
    ],
    [
      "name": "resolve_review_mark",
      "description": "Resolve a meeting review pin with an agreed decision.",
      "inputSchema": schema(properties: [
        "mark_id": ["type": "string"],
        "resolution": ["type": "string"],
      ], required: ["mark_id", "resolution"]),
    ],
  ]
}
