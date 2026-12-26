import AtlasIPC
import Foundation

/// Transport names and types live here. Handler-specific domain checks still run in the store.
package struct AtlasCommandDescriptor {
  package enum Mode { case store, appUI }
  enum Handler { case blackboard, existing, lifecycle, boardEdit, inbox, flow, remote, peripheral }
  enum Permission { case full, create, apply, propose, previewable, removal, history }
  package enum Kind {
    case text, number, integer, toggle, boolean, strings, array, object, payload, path, body
    var schema: [String: Any] {
      switch self {
      case .number: ["type": "number"]
      case .integer: ["type": "integer"]
      case .toggle, .boolean: ["type": "boolean"]
      case .strings: ["type": "array", "items": ["type": "string"]]
      case .array: ["type": "array"]
      case .object, .payload: ["type": "object"]
      default: ["type": "string"]
      }
    }
  }
  package struct Field {
    let key: String
    package let kind: Kind
    let required: Bool
    let choices: [String]
    let name: String
    let cli: String?
    init(_ key: String, _ kind: Kind = .text, required: Bool = false, name: String? = nil,
         choices: [String] = [], flag: String? = nil) {
      self.key = key
      self.kind = kind
      self.required = required
      self.name = name ?? key.replacingOccurrences(of: "-", with: "_")
      self.choices = choices
      cli = flag == "" ? nil : flag ?? key.replacingOccurrences(of: "_", with: "-")
    }
  }

  package let method, path, summary: String
  package let usage: [String]
  package let mode: Mode
  let handler: Handler
  let permissions: [Permission]
  package let toolName: String?
  package let action: String?
  package let fields: [Field]
  package let local: Bool
  private let custom: [String: Any]
  private let readOnly: Bool
  package var switches: Set<String> { Set(fields.filter { $0.kind == .toggle }.compactMap(\.cli)) }
  package var flags: [String: Kind] {
    var result: [String: Kind] = [:]
    for field in fields { if let flag = field.cli { result[flag] = field.kind } }
    return result
  }
  init(_ method: String, _ name: String?, _ summary: String, _ fields: [Field] = [],
       handler: Handler = .existing, permissions: [Permission] = [], mode: Mode = .store, action: String? = nil, usage: [String] = [], readOnly: Bool = false,
       local: Bool = false, custom: [String: Any] = [:]) {
    self.method = method
    self.handler = handler
    self.permissions = permissions
    self.mode = mode
    self.action = action
    self.local = local
    self.custom = custom
    self.readOnly = readOnly
    self.fields = fields
    toolName = name
    self.summary = summary
    let base = method.replacingOccurrences(of: ".", with: " ") + (action.map { " " + $0 } ?? "")
    path = base
    self.usage = usage.isEmpty ? [base + fields.compactMap { field -> String? in
      guard let flag = field.cli else { return nil }
      let value: String
      switch field.kind {
      case .boolean: value = "true|false"
      case .array where flag == "json", .object where flag == "json": value = "FILE|-"
      case .body: value = !method.hasPrefix("inbox.") ? "FILE_OR_TEXT|-" : "TEXT|-"
      case .strings: value = flag == "scope" ? "JSON_ARRAY" : flag == "tags" ? "a,b" : "ID1,ID2"
      case .path: value = flag == "path" || method == "package.import" && flag == "output" ? "DIR" : "FILE"
      default: value = field.choices.isEmpty ? flag.uppercased() : field.choices.joined(separator: "|")
      }
      let token = "--" + flag + (field.kind == .toggle ? "" : " " + value)
      return field.required ? " " + token : " [" + token + "]"
    }.joined()] : usage
  }

  func authorize(_ params: [String: AgentValue], grant: AtlasAgentGrant) throws {
    if handler != .existing && method != "app.status" && grant.objects != nil { throw AgentFault.denied }
    for permission in permissions {
      let permitted: Bool
      switch permission {
      case .full: permitted = grant == .full
      case .create: permitted = grant.create
      case .apply: permitted = grant.apply
      case .propose: permitted = grant.propose
      case .history: permitted = grant.history
      case .removal: permitted = grant.removeEntrance
      case .previewable: permitted = params["apply"] == .bool(true) ? grant.apply : grant.propose
      }
      guard permitted else { throw AgentFault.denied }
    }
    if method == "workspace.trash" && params["action"]?.text != "list" {
      guard grant.removeEntrance, params["apply"] == .bool(true) ? grant.apply : grant.propose else { throw AgentFault.denied }
    }
  }

  package func supportsHeadless(_ params: [String: AgentValue]) -> Bool {
    if method == "inquiry.locate-source", params["focus"] == .bool(true) { return false }
    return mode == .store || (method == "board.export" && params["format"]?.text == "markdown")
  }

  package var tool: [String: Any]? {
    guard let toolName else { return nil }
    var schema = custom["inputSchema"] as? [String: Any] ?? [:]
    var properties = schema["properties"] as? [String: [String: Any]] ?? [:]
    if !local {
      properties[method == "widget.open" ? "workspace_id" : "workspace"] = ["type": "string"]
      // Keep the closed legacy widget field set. Project routing is optional transport metadata.
      if method == AgentWidgetOpen.method {
        schema["patternProperties"] = ["^project_dir$": ["type": "string"]]
      } else {
        properties["project_dir"] = ["type": "string"]
        if !readOnly { properties["request_id"] = ["type": "string"] }
      }
    }
    var required = [String]()
    for field in fields where field.kind != .payload {
      var spec = properties[field.name] ?? field.kind.schema
      if !field.choices.isEmpty { spec["enum"] = field.choices }
      if field.key == "format", AgentBoardReportFormat.methods.contains(method) { spec["enum"] = ["json","markdown"] }
      if field.required && field.kind == .text { spec["minLength"] = 1 }
      if field.key == "apply" { spec["default"] = defaultApply }
      properties[field.name] = spec
      if field.required { required.append(field.name) }
    }
    schema["type"] = "object"
    schema["properties"] = properties
    schema["additionalProperties"] = false
    if !required.isEmpty { schema["required"] = required }
    var tool = custom
    tool["name"] = toolName
    tool["inputSchema"] = schema
    tool["description"] = summary + (fields.contains { $0.key == "apply" } && !defaultApply && !summary.contains("Preview") ? " Preview unless apply is true." : "")
    if tool["annotations"] == nil { tool["annotations"] = ["readOnlyHint": readOnly] }
    return tool
  }
  // Legacy MCP board writes default to apply. New commands always preview by default.
  var defaultApply: Bool { method == "board.create" || method == "board.sync" }

  package func parameters(_ arguments: [String: AgentValue]) throws -> [String: AgentValue] {
    var params = [String: AgentValue]()
    if let action { params["action"] = .string(action) }
    for (name, value) in arguments {
      if !local && ["project_dir", "request_id", method == "widget.open" ? "workspace_id" : "workspace"].contains(name) {
        guard value.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { throw AgentFault.invalid }
        continue
      }
      guard let f = fields.first(where: { $0.name == name && $0.kind != .payload }) else { throw AgentFault.invalid }
      if f.kind == .path, let path = value.text, !path.isEmpty {
        params[f.key] = .string(URL(fileURLWithPath: path).path)
      } else { params[f.key] = value }
    }
    if ["board.doctor", "board.link.list"].contains(method),
       params.values.contains(where: { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false }) {
      throw AgentFault.invalid
    }
    if defaultApply && params["apply"] == nil { params["apply"] = .bool(true) }
    try validate(params)
    return params
  }

  package func validate(_ params: [String: AgentValue]) throws {
    if method == BlackboardDiagramCheck.method, params.count != 1 { throw AgentFault.invalid }
    for f in fields where f.required && params[f.key] == nil { throw AgentFault.invalid }
    for (key, value) in params {
      if let action, key == "action", value.text == action { continue }
      guard let f = fields.first(where: { $0.key == key }), f.kind != .payload else { throw AgentFault.invalid }
      switch (f.kind, value) {
      case (.toggle, .bool), (.boolean, .bool), (.array, .list), (.object, .object): break
      case (.strings, .list(let items)) where items.allSatisfy({ $0.text != nil }): break
      case (.integer, .number) where value.integer != nil: break
      case (.number, .number(let number)) where number.isFinite: break
      case (.text, .string(let s)), (.body, .string(let s)), (.path, .string(let s)):
        guard f.choices.isEmpty || f.choices.contains(s),
          !f.required || f.kind == .body || !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          f.kind != .path || (s.hasPrefix("/") && !s.utf8.contains(0)) else { throw AgentFault.invalid }
      default: throw AgentFault.invalid
      }
    }
  }
}

package enum AtlasCommandCatalog {
  typealias Command = AtlasCommandDescriptor
  typealias Field = Command.Field

  package static func lookup(_ method: String, action: String? = nil) -> AtlasCommandDescriptor? {
    commands.first { $0.method == method && ($0.action == nil || $0.action == action || (method == "board.tour" && action == nil && $0.action == "get")) }
  }
  package static let commands: [AtlasCommandDescriptor] = {
    let apply = Field("apply", .toggle), focus = Field("focus", .toggle)
    let id = Field("id", required: true), title = Field("title", required: true)
    let canvas = Field("canvas", name: "canvas_id"), board = Field("board", name: "board_id")
    let requiredBoard = Field("board", required: true, name: "board_id")
    let format = Field("format"), region = Field("region"), tags = Field("tags", .strings)
    let body = Field("body", .body), pinned = Field("pinned", .boolean)
    let xy = [Field("x", .number), Field("y", .number)]
    let geometry = xy + [Field("width", .number), Field("height", .number)]
    let states = ["pending", "approved", "risk", "cut"]
    let input = Field("input", .path, required: true), output = Field("output", .path, required: true)
    let path = Field("path", .path, required: true)
    let page = [Field("kind"), Field("version"), Field("limit", .integer), Field("cursor"), Field("scope", .strings)]
    let json = Field("json", .payload)
    var commands: [Command] = [
      Command("app.status", "app_status", "Report the running app and active project.",
        handler: .lifecycle, mode: .appUI, readOnly: true),
      Command("app.launch", "launch_app", "Launch Living Atlas and optionally wait for IPC.", [Field("wait", .toggle)], mode: .appUI, usage: ["app launch [--project DIR] [--wait]"]),
      Command("workspace.create", "create_workspace", "Create a new project.", [path, Field("title")],
        handler: .lifecycle, permissions: [.create, .apply]),
      Command("workspace.open", "open_workspace", "Open an existing project in the app.", [path], mode: .appUI),
      Command("workspace.rename", "rename_workspace", "Rename the project.", [title, apply],
        handler: .lifecycle, permissions: [.previewable]),
      Command("workspace.trash", "workspace_trash", "List, recycle or restore project objects.", [
        Field("action", required: true, choices: ["list","trash","restore"]),
        Field("kind", choices: ["turn","document","content","archive"]), Field("id"), apply],
        handler: .lifecycle, permissions: [.history]),
      Command("package.export", "export_package", "Export a complete .latlas project.", [output],
        handler: .lifecycle, permissions: [.history]),
      Command("package.import", "import_package", "Restore a .latlas archive into a new folder.", [input, output],
        handler: .lifecycle, permissions: [.create, .apply]),
      Command("package.verify", "verify_package", "Validate the manifest, assets and database.", [input],
        handler: .lifecycle, readOnly: true),
      Command("card.get", "get_card", "Read a card by placement ID or stable key.", [id, canvas],
        handler: .boardEdit, readOnly: true),
      Command("canvas.mode", "set_canvas_mode", "Change the paper and default zoom lock.", [id, Field("mode", required: true, choices: ["standard","blackboard"])], handler: .boardEdit, permissions: [.apply]),
      Command(BlackboardDiagramCheck.method, "validate_blackboard_diagram",
        "Validate one diagram JSON or all atlas-diagram fences in Markdown. Supply exactly one inline string or local UTF-8 file path. No project required.",
        [Field("json"), Field("markdown")], handler: .blackboard,
        usage: ["blackboard validate-diagram (--json FILE_OR_TEXT | --markdown FILE_OR_TEXT) [--project DIR]"],
        readOnly: true, custom: ["inputSchema": ["oneOf": [["required": ["json"]], ["required": ["markdown"]]]]]),
      Command("blackboard.place-image", "place_blackboard_image", "Place an image, optionally linked to a problem by stop or placement ID.", [Field("image", .path, required: true), Field("title"), canvas, apply,
        Field("role", choices: BlackboardMaterialRole.allCases.map(\.rawValue)), Field("problem")] + xy, handler: .blackboard, permissions: [.create,.previewable]),
      Command("blackboard.layout-problems", "layout_blackboard_problems", "Stack images and set the problem tour. Each item has image, optional title, problemText, tags, workspaceHeight, axes, table, curtainSummary and speakerNote. Omit tags for math topics or use [] to disable.", [Field("problems", .array, required: true, flag: "json"), canvas, apply], handler: .blackboard, permissions: [.create,.previewable],
        custom: ["inputSchema": schema(properties: ["problems": ["type":"array","minItems":1,"maxItems":150,"items":problemSchema]])]),
      Command("blackboard.ocr-status", "blackboard_ocr_status", "Read persistent OCR progress by import batch ID. Missing problem text is recognized when the project is open.", [Field("batch", required: true)], handler: .blackboard, readOnly: true),
      Command("blackboard.ocr-next", "blackboard_ocr_next", "Offline only, process one pending problem. The desktop automatically runs pending jobs and returns progress.", [Field("batch", required: true)], handler: .blackboard, permissions: [.apply]),
      Command("blackboard.export-handout", "export_blackboard_handout", "Export student PDF or HTML with a problem page map.", [
        Field("output", .path, required: true), canvas, Field("mode", choices: HandoutExportOptions.Mode.allCases.map(\.rawValue)),
        Field("include-references", .boolean), Field("include-diagrams", .boolean), Field("include-ink", .boolean),
        Field("order", choices: HandoutExportOptions.Order.allCases.map(\.rawValue)), Field("session"), Field("overwrite", .boolean)
      ], handler: .blackboard),
      Command("blackboard.lesson-summary", "get_blackboard_lesson_summary", "Read teaching activity and page ranges for a lesson.",
        [canvas, Field("session")], handler: .blackboard, readOnly: true),
      Command("card.create", "create_card", "Create a board card.", [title, body, canvas, region, Field("status", choices: states), tags,
        Field("presentation", choices: ["blackboard_image","blackboard_text"]), Field("image", .path),
        Field("role", choices: BlackboardMaterialRole.allCases.map(\.rawValue)), Field("problem"),
        Field("ink", choices: BlackboardSettings.inks), Field("font-size", .integer)] + xy + [apply],
        handler: .boardEdit, permissions: [.create, .previewable]),
      Command("card.edit", "edit_card", "Edit card content and tags.", [id, Field("title"), body, Field("status", choices: ["none"] + states), tags, canvas, apply],
        handler: .boardEdit, permissions: [.previewable]),
      Command("card.move", "move_card", "Change card position, size, group or display state.", [id] + geometry + [region, pinned, Field("folded", .boolean), canvas, apply],
        handler: .boardEdit, permissions: [.previewable]),
      Command("card.align", "align_cards", "Align or distribute selected cards.", [Field("ids", .strings, required: true),
        Field("mode", required: true, choices: ["left","right","top","bottom","center-x","center-y","distribute-h","distribute-v"]), canvas, apply],
        handler: .boardEdit, permissions: [.previewable]),
      Command("card.remove", "remove_card", "Remove a placement while retaining shared content.", [id, canvas, apply],
        handler: .boardEdit, permissions: [.removal, .previewable]),
      Command("region.create", "create_region", "Create a group.", [title, canvas] + geometry + [Field("parent"), apply],
        handler: .boardEdit, permissions: [.create, .previewable]),
      Command("region.edit", "edit_region", "Edit a group.", [id, canvas, Field("title")] + geometry + [Field("collapsed", .boolean), pinned, apply],
        handler: .boardEdit, permissions: [.previewable]),
      Command("canvas.switch", "switch_canvas", "Activate a canvas.", [id],
        handler: .boardEdit, permissions: [.apply]),
      Command("canvas.rename", "rename_canvas", "Rename a canvas.", [id, title, apply],
        handler: .boardEdit, permissions: [.previewable]),
      Command("canvas.duplicate", "duplicate_canvas", "Copy the layout with shared content.", [id, Field("title"), apply],
        handler: .boardEdit, permissions: [.create, .previewable]),
      Command("canvas.delete", "delete_canvas", "Remove a non-default canvas.", [id, apply],
        handler: .boardEdit, permissions: [.removal, .previewable]),
      Command("inbox.list", "list_inbox", "Search quick notes.", [Field("include-archived", .toggle), Field("tag"), Field("query")],
        handler: .inbox, readOnly: true),
      Command("inbox.add", "add_inbox_note", "Capture a quick note.", [Field("body", .body, required: true), Field("title"), tags, Field("image", .path), Field("pinned", .toggle)],
        handler: .inbox, permissions: [.create, .apply]),
      Command("inbox.edit", "edit_inbox_note", "Update a quick note.", [id, body, Field("title"), tags, pinned],
        handler: .inbox, permissions: [.apply]),
      Command("inbox.promote", "promote_inbox_note", "Place a quick note on a board and archive it.", [id, canvas, region, apply],
        handler: .inbox, permissions: [.create, .previewable]),
      Command("inbox.delete", "delete_inbox_note", "Delete a quick note.", [id],
        handler: .inbox, permissions: [.removal, .apply]),
      Command("read", "read", "Read objects and versions.", page + [Field("id")], readOnly: true),
      Command("search", "search", "Search the project.", page + [Field("query", required: true), format], usage: ["search --query WORDS [--limit N] [--cursor TOKEN] [--format json|markdown]"], readOnly: true),
      Command("content.create", "create_content", "Create an idea.", [Field("kind"), Field("body", required: true), json]),
      Command("proposal.submit", "submit_proposal", "Submit a proposal.",
        [json, title, Field("placements", .strings, required: true, flag: ""), Field("regions", .strings, flag: ""),
          Field("edits", .array, required: true, flag: "")], usage: ["proposal submit --json JSON|-"]),
      Command("batch.diff", "diff_batch", "Read batch changes.", [id, Field("offset", .integer), Field("limit", .integer)], readOnly: true),
      Command("batch.apply", "apply_batch", "Apply a proposal.", [id]),
      Command("batch.rollback", "rollback_batch", "Roll back a batch.", [id]),
      Command("board.submit", "submit_board", "Propose a board from a source.", [Field("source", required: true), Field("version"), board, Field("structure", .object, flag: ""), json]),
      Command("board.outline", "board_outline", "Read a board outline.", [Field("query"), Field("only-open-reviews", .toggle), format], usage: ["board outline [--workspace <path>] [--query <filter>] [--only-open-reviews] [--format json|markdown]"], readOnly: true),
      Command("board.tags", "board_tags", CoreL10n.BoardTags.help, [board, format], usage: ["board tags [--board BOARD_ID] [--format json|markdown]"], readOnly: true),
      Command("board.export-obsidian", "export_obsidian", "Export a vault.", [output, Field("scope"), Field("no-cards", .toggle), Field("no-reviews", .toggle)], usage: ["board export-obsidian [--workspace <path>] --output <directory> [--scope workspace|current] [--no-cards] [--no-reviews]"]),
      Command("board.export-card-obsidian", "export_card_obsidian", "Render a single card.", [id, Field("no-reviews", .toggle)], usage: ["board export-card-obsidian [--workspace <path>] --id <card-id> [--no-reviews]"], readOnly: true),
      Command("widget.spec", "widget_spec", "Print the widget protocol.", local: true),
      Command("widget.install", "widget_install", "Install a local plugin through the authorized registry.",
        [Field("source", .path, required: true, flag: "")], handler: .peripheral, permissions: [.full],
        usage: ["widget install ZIP_OR_FOLDER [--plugins-dir PATH]"]),
      Command("widget.doctor", "widget_doctor", "Inspect a plugin.", [Field("plugin", required: true), Field("plugins-dir", .path)], usage: ["widget doctor --plugin ID [--plugins-dir PATH]"], local: true),
      Command("workspace.list", "list_workspaces", "List active Living Atlas workspaces available over the local Unix socket.", [], readOnly: true),
      Command("canvas.list", "list_canvases", "List all canvases in the active Living Atlas workspace.", [format], usage: ["canvas list [--format json|markdown]"], readOnly: true),
      Command("canvas.create", "create_canvas", "Create a new canvas inside the active Living Atlas workspace.", [title, focus, Field("mode", choices: ["blackboard","standard"])]),
      Command("board.list", "list_boards", "List boards with region bounds, pin status, and layout_warnings (overlaps, gaps, order mismatches, out_of_bounds_cards).", [Field("id", name: "board_id")], usage: ["board list [--id BOARD_ID]"], readOnly: true),
      Command("board.link.list", "list_card_links", CoreL10n.CardLinks.listHelp, [Field("card", name: "card_id")], usage: ["board link list [--card CARD_ID]"], readOnly: true),
      Command("board.link.add", "connect_cards", CoreL10n.CardLinks.connectHelp, [Field("from", required: true, name: "from_card_id"), Field("to", required: true, name: "to_card_id"), Field("relation", choices: MapRelation.allCases.map(\.rawValue)), Field("note"), apply], usage: ["board link add --from CARD_ID --to CARD_ID [--relation \(MapRelation.allCases.map(\.rawValue).joined(separator: "|"))] [--note TEXT] [--apply]"],
        custom: ["annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": true],
          "inputSchema": schema(properties: ["relation": ["type": "string", "default": "related_to"]])]),
      Command("board.link.remove", "disconnect_card_link", CoreL10n.CardLinks.disconnectHelp, [Field("id", required: true, name: "link_id"), apply], usage: ["board link remove --id LINK_ID [--apply]"],
        custom: ["annotations": ["readOnlyHint": false, "destructiveHint": true]]),
      Command("board.doctor", "diagnose_board_health", CoreL10n.BoardDoctor.help, [board, format], usage: ["board doctor [--board BOARD_ID] [--format json|markdown]"], readOnly: true),
      Command("board.diff", "diff_board_changes", CoreL10n.RevisionDiff.help, [Field("batch", name: "batch_id"), Field("since", name: "since_batch_id"), board, format], usage: ["board diff --batch BATCH_ID [--format json|markdown]", "board diff --since BATCH_ID [--board BOARD_ID] [--format json|markdown]"], readOnly: true,
        custom: ["inputSchema": ["oneOf": [
          ["required": ["batch_id"], "not": ["anyOf": [["required": ["since_batch_id"]], ["required": ["board_id"]]]]],
          ["required": ["since_batch_id"], "not": ["required": ["batch_id"]]],
        ]]]),
      Command("board.templates", "list_board_templates", CoreL10n.BoardTemplates.listHelp, [], usage: ["board templates"], readOnly: true, local: true),
      Command("board.create", "create_board", CoreL10n.BoardTemplates.createHelp, [title, Field("template"), Field("markdown"), Field("structure", .object, flag: "json"), Field("images", .object, flag: ""), apply, focus, canvas, Field("new-canvas", .toggle), Field("into-current", .toggle)], usage: ["board create --title TITLE (--template ID | --markdown FILE|- | --json FILE|-) [--canvas ID | --new-canvas | --into-current] [--apply] [--focus]"],
        custom: ["inputSchema": [
          "properties": ["template": ["type": "string", "enum": BoardTemplateCatalog.templates.map(\.id)]],
          "oneOf": ["markdown", "template", "structure"].map { ["required": [$0]] },
        ]]),
      Command("board.sync", "sync_board", "Synchronize an existing board with revised Markdown while respecting pinned regions and returning layout_warnings.", [requiredBoard, Field("prune-protected", .toggle), Field("relayout", choices: ["auto","all","keep"]), Field("markdown"), Field("structure", .object, flag: "json"), Field("images", .object, flag: ""), apply, focus], usage: ["board sync --board BOARD_ID (--markdown FILE|- | --json FILE|-) [--relayout auto|all|keep] [--prune-protected] [--apply] [--focus]"],
        custom: ["inputSchema": [
          "properties": ["prune_protected": ["type": "boolean", "description": BoardCLIHelp.prune]],
          "oneOf": ["markdown", "structure"].map { ["required": [$0]] },
        ]]),
      Command("board.layout", "layout_board", "Tidy and repack board groups with zero overlaps, snapping escaped unpinned child cards back into their parent lanes.", [requiredBoard, Field("mode", choices: ["auto","all"])], usage: ["board layout --board BOARD_ID [--mode auto|all]"]),
      Command("board.delete-region", "delete_board_region", BoardCLIHelp.deleteRegion, [requiredBoard, Field("key", required: true), canvas, Field("force", .toggle)], usage: ["board delete-region --board BOARD_ID --key REGION_KEY_OR_ID [--workspace ID] [--canvas ID] [--force]"]),
      Command("board.move", "move_board_region", "Move and pin a specific board region to exact world coordinates (x, y).", [requiredBoard, Field("key", required: true), Field("x", .number, required: true), Field("y", .number, required: true)], usage: ["board move --board BOARD_ID --key REGION_KEY_OR_ID --x X --y Y"]),
      Command("widget.open", "open_widget", BoardCLIHelp.openWidget, [Field("card"), Field("plugin"), Field("presentation", choices: ["sheet","workspace"]), Field("mode", choices: ["play","edit"]), canvas], mode: .appUI, usage: ["widget open [--card QUERY] [--plugin ID] [--presentation sheet|workspace] [--mode play|edit] [--workspace ID] [--canvas ID]"]),
      Command("canvas.snapshot", "snapshot_canvas", BoardCLIHelp.snapshot, [canvas, output, Field("width", .integer), region, Field("card")], mode: .appUI, usage: ["canvas snapshot [--canvas ID] --output FILE.png [--region QUERY | --card QUERY] [--width PX]"]),
      Command("board.export", "export_board", "Export a board as paginated PNG atlas, multi-page PDF booklet, offline interactive HTML, or LLM-ready Markdown engineering spec.", [canvas, Field("format", required: true, choices: ["atlas","pdf","html","markdown"]), output], mode: .appUI, usage: ["board export [--canvas ID] --format atlas|pdf|html|markdown --output PATH"]),
      Command("board.marks", "list_review_marks", "List meeting review pins (questions, risks, todos, approved decisions) on a board.", [canvas, board, Field("unresolved", .toggle), Field("kind"), Field("offset", .integer), Field("limit", .integer)], usage: ["board marks [--canvas ID] [--board BOARD_ID] [--unresolved] [--kind question|risk|todo|approved] [--offset N] [--limit N]"], readOnly: true),
      Command("board.mark-resolve", "resolve_review_mark", "Resolve a meeting review pin with an agreed decision.", [Field("id", required: true, name: "mark_id"), Field("resolution", required: true)], usage: ["board mark-resolve --id MARK_ID --resolution TEXT"]),
    ]
    commands.append(tourTool(.get, fields: [canvas, board, format], usage: ["board tour [get] [--canvas ID] [--board BOARD_ID] [--format json|markdown]"]))
    commands.append(tourTool(.set, fields: [canvas, board, apply, focus, Field("stops", .array, required: true, flag: "json"), Field("spotlight", .boolean, flag: "")], usage: ["board tour set [--canvas ID] [--board BOARD_ID] --json FILE|- [--apply] [--focus]"]))
    commands.append(tourTool(.reset, fields: [canvas, board, apply], usage: ["board tour reset [--canvas ID] [--board BOARD_ID] [--apply]"]))
    commands.append(sketchTool("list_board_sketches", action: .list, fields: [canvas, board, Field("layer")], usage: ["board sketch list [--canvas ID] [--board BOARD_ID] [--layer board|scratchpad]"]))
    commands.append(sketchTool("draw_board_sketch", action: .draw, fields: [canvas, board, Field("layer"), apply, Field("elements", .array, required: true, flag: "json"), Field("clear", .toggle)], usage: ["board sketch draw [--canvas ID] [--board BOARD_ID] [--layer board|scratchpad] --json FILE|- [--clear] [--apply]"]))
    commands.append(sketchTool("remove_board_sketches", action: .remove, fields: [canvas, board, Field("layer"), apply, Field("ids", .strings, required: true)], usage: ["board sketch remove [--canvas ID] [--board BOARD_ID] --ids ID1,ID2 [--apply]"]))
    commands.append(sketchTool("clear_board_sketches", action: .clear, fields: [canvas, board, Field("layer"), apply], usage: ["board sketch clear [--canvas ID] [--board BOARD_ID] [--layer board|scratchpad] [--apply]"]))
    commands.append(sketchTool("import_excalidraw_sketch", action: .importExcalidraw, fields: [canvas, board, apply, Field("document", .object, required: true, flag: "file"), Field("offset_x", .number), Field("offset_y", .number)], usage: ["board sketch import-excalidraw [--canvas ID] [--board BOARD_ID] --file FILE|- [--offset-x X --offset-y Y] [--apply]"]))
    return commands + inquiryCommands + remoteCommands
  }()

  private static var problemSchema: [String:Any] {
    let text = ["type":"string"]
    func guide(_ fields: [String:[String:Any]]) -> [String:Any] {
      ["oneOf": [["type":"boolean"],schema(properties: fields)]]
    }
    var item = schema(properties: [
      "image": ["type":"string","minLength":1], "title": text, "speakerNote": text,
      "problemText": text, "curtainSummary": text,
      "tags":["type":"array","items":text,"uniqueItems":true,"maxItems":12],
      "workspaceHeight":["type":"number","minimum":0,"maximum":100000,"default":2600],
      "axes":guide(["size":["type":"integer","minimum":60,"maximum":1200]]),
      "table":guide(["rows":["type":"integer","minimum":1,"maximum":30],
        "columns":["type":"integer","minimum":1,"maximum":20]])], required:["image"])
    item["additionalProperties"] = false
    return item
  }

  private static func schema(properties: [String: [String: Any]], required: [String] = []) -> [String: Any] {
    var obj: [String: Any] = ["type": "object", "properties": properties]
    if !required.isEmpty { obj["required"] = required }
    return obj
  }

  private static func tourTool(_ action: AgentBoardTour.Action, fields: [Field], usage: [String]) -> Command {
    let string = ["type": "string"], flag = ["type": "boolean"]
    var properties: [String: [String: Any]] = ["workspace": string, "canvas_id": string, "board_id": string]
    if action == .get {
      properties["format"] = ["type": "string", "enum": ["json", "markdown"]]
    } else {
      properties["request_id"] = string
      properties["apply"] = flag
    }
    if action == .set {
      let positive: [String: Any] = ["type": "number", "exclusiveMinimum": 0]
      let viewport = schema(properties: ["x": ["type": "number"], "y": ["type": "number"],
        "width": positive, "height": positive], required: ["x", "y", "width", "height"])
      var stop = schema(properties: ["key": string, "region": string, "card": string, "viewport": viewport,
        "id": string, "title": string, "speakerNote": string, "speaker_note": string, "curtain": flag, "aspect16x9": flag])
      stop["oneOf"] = ["key", "card", "region", "viewport"].map { ["required": [$0]] }
      properties["stops"] = ["type": "array", "items": stop]
      properties["spotlight"] = flag
      properties["focus"] = flag
    }
    return Command("board.tour", action.rawValue + "_board_tour", action == .get ? "Read the effective lecture route and notes." :
        action == .reset ? "Restore regional playback. Preview unless apply is true." :
        "Replace the canvas route. Target a stable atlas:key, region, card or viewport. Preview unless apply is true.",
      fields, action: action.rawValue, usage: usage, readOnly: action == .get, custom: ["inputSchema": schema(properties: properties, required: action == .set ? ["stops"] : []),
      "annotations": ["readOnlyHint": action == .get]])
  }

  private static func sketchTool(_ name: String, action: AgentBoardSketch.Action, fields: [Field], usage: [String]) -> Command {
    let string = ["type": "string"], flag = ["type": "boolean"], number = ["type": "number"]
    var props: [String: [String: Any]] = ["workspace": string, "board_id": string, "canvas_id": string]
    var required: [String] = []
    if action != .list { props["request_id"] = string; props["apply"] = flag }
    if action != .importExcalidraw { props["layer"] = ["type": "string", "enum": ["board", "scratchpad"]] }
    if action == .draw {
      let edge: [String: Any] = ["type": "string", "enum": ["auto", "top", "bottom", "left", "right"]]
      let endpoint: [String: Any] = ["oneOf": [string, schema(properties: ["target": string, "edge": edge], required: ["target"])]]
      let near = schema(properties: ["target": string, "gap": number, "width": number, "height": number,
        "placement": ["enum": ["right", "left", "above", "below"], "type": "string"]], required: ["target", "placement"])
      let point = schema(properties: ["x": number, "y": number, "p": number], required: ["x", "y"])
      let item = schema(properties: [
        "id": string, "kind": ["type": "string", "enum": CanvasSketchElement.Kind.allCases.map(\.rawValue)],
        "text": string, "ink": string, "fillInk": string, "fontSize": number, "strokeWidth": number,
        "roughness": ["type":"number","minimum":0,"maximum":1], "isHighlighter": flag,
        "thinning": ["type":"number","minimum":0,"maximum":1],
        "strokeHex": ["type":"string","pattern":"^#[0-9a-fA-F]{6}$"],
        "strokeOpacity": ["type":"number","minimum":0,"maximum":1],
        "fillStyle": ["type": "string", "enum": ["none", "solid", "hachure"]],
        "strokeStyle": ["type": "string", "enum": ["solid", "dashed", "dotted"]],
        "x": number, "y": number, "width": number, "height": number, "near": near,
        "from": endpoint, "to": endpoint, "points": ["type": "array", "items": point]
      ], required: ["kind"])
      props["elements"] = ["type": "array", "items": item]
      props["clear"] = flag
      required = ["elements"]
    } else if action == .importExcalidraw {
      props["document"] = schema(properties: ["type": ["const": "excalidraw"],
        "elements": ["type": "array", "items": ["type": "object"]]], required: ["type", "elements"])
      props["offset_x"] = number
      props["offset_y"] = number
      required = ["document"]
    }
    let help = switch action {
    case .list: "List all sketch elements in a canvas layer."
    case .draw: "Upsert elements in order. Anchor near, from and to by ID or atlas:key. Clear replaces the entire layer."
    case .importExcalidraw: "Import an Excalidraw document into editable board sketches with optional world offsets."
    case .remove: "Remove selected sketch elements."
    default: "Clear the entire selected sketch layer on the canvas."
    }
    return Command("board.sketch", name, help + (action == .list ? "" : " Preview unless apply is true."),
      fields, action: action.rawValue, usage: usage, readOnly: action == .list, custom: ["inputSchema": schema(properties: props, required: required), "annotations": ["readOnlyHint": action == .list]])
  }

}
