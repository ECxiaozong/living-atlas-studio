import AtlasCore
import AtlasIPC
import Darwin
import Foundation

func readInput(_ path: String) throws -> Data {
  let handle = path == "-" ? .standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
  defer { if path != "-" { try? handle.close() } }
  var result = Data()
  while let part = try handle.read(upToCount: 32_768), !part.isEmpty {
    result.append(part)
    guard result.count <= 1_048_576 else { throw AgentFault.invalid }
  }
  return result
}

do {
  var args = Array(CommandLine.arguments.dropFirst())
  if args.first == "mcp" {
    let paths =
      ProcessInfo.processInfo.environment["LIVING_ATLAS_IPC_DIR"].map {
        AgentPaths(directory: URL(fileURLWithPath: $0))
      } ?? AgentPaths()
    MCPServer.run(paths: paths)
  }
  if args.last == "--help" || args == ["help"] {
    let info: [String: [String]] = [
      "commands": [
        "mcp", "workspace list", "canvas list", "canvas create", "read", "search", "content create", "proposal submit", "batch diff",
        "batch apply", "batch rollback", "board layout", "board move", "board delete-region", "board export", "board export-obsidian", "board export-card-obsidian", "board outline", "canvas snapshot", "board list", "board doctor", "board tags", "board templates", "board submit", "board create", "board sync", "board diff", "board marks", "board mark-resolve", "board link list", "board link add", "board link remove", "widget open", "widget spec", "widget doctor", "widget install",
      ],
      "options": [
        "--workspace ID", "--request-id ID", "--id ID", "--version ID", "--query WORDS",
        "--limit N", "--cursor TOKEN", "--offset N", "--scope JSON_ARRAY", "--json -",
        "--title TITLE", "--board BOARD_ID", "--markdown FILE|-", "--json FILE|- (board create/sync)", "--template ID (board create)",
        "--canvas ID", "--new-canvas", "--into-current", "--apply", "--focus", "--unresolved", "--kind question|risk|todo|approved", "--resolution TEXT",
      ],
      "board_usage": [
        "search --query WORDS [--limit N] [--cursor TOKEN] [--format json|markdown]",
        "canvas list [--format json|markdown]",
        "board list [--id BOARD_ID]",
        "board outline [--workspace <path>] [--query <filter>] [--only-open-reviews] [--format json|markdown]",
        "board doctor [--board BOARD_ID] [--format json|markdown]",
        "board tags [--board BOARD_ID] [--format json|markdown]",
        "board templates",
        "canvas create --title TITLE [--focus]",
        "board create --title TITLE (--template ID | --markdown FILE|- | --json FILE|-) [--canvas ID | --new-canvas | --into-current] [--apply] [--focus]",
        "board sync --board BOARD_ID (--markdown FILE|- | --json FILE|-) [--relayout auto|all|keep] [--prune-protected] [--apply] [--focus]",
        "board diff --batch BATCH_ID [--format json|markdown]",
        "board diff --since BATCH_ID [--board BOARD_ID] [--format json|markdown]",
        "board layout --board BOARD_ID [--mode auto|all]",
        "board move --board BOARD_ID --key REGION_KEY_OR_ID --x X --y Y",
        "board delete-region --board BOARD_ID --key REGION_KEY_OR_ID [--workspace ID] [--canvas ID] [--force]",
        "board export [--canvas ID] --format atlas|pdf|html|markdown --output PATH",
        "board export-card-obsidian [--workspace <path>] --id <card-id> [--no-reviews]",
        "board export-obsidian [--workspace <path>] --output <directory> [--scope workspace|current] [--no-cards] [--no-reviews]",
        "canvas snapshot [--canvas ID] --output FILE.png [--region QUERY | --card QUERY] [--width PX]",
        "board marks [--canvas ID] [--board BOARD_ID] [--unresolved] [--kind question|risk|todo|approved] [--offset N] [--limit N]",
        "board mark-resolve --id MARK_ID --resolution TEXT",
        "board link list [--card CARD_ID]",
        "board link add --from CARD_ID --to CARD_ID [--relation \(MapRelation.allCases.map(\.rawValue).joined(separator: "|"))] [--note TEXT] [--apply]",
        "board link remove --id LINK_ID [--apply]",
        "batch diff|apply|rollback --id BATCH_ID",
        "widget open [--card QUERY] [--plugin ID] [--presentation sheet|workspace] [--mode play|edit] [--workspace ID] [--canvas ID]",
        "widget spec",
        "widget install ZIP_OR_FOLDER [--plugins-dir PATH]",
        "widget doctor --plugin ID [--plugins-dir PATH]",
      ],
      "examples": [
        "atlas board create --title '海图计划' --markdown plan.md --apply --focus",
        "cat revised.md | atlas board sync --board BOARD_ID --markdown - --apply",
        "atlas board marks --board BOARD_ID --unresolved",
      ],
      "notes": [
        "board create reuses and names an empty active canvas or opens a separate canvas when it already contains cards or groups.",
        "Use --into-current to append here, --new-canvas for a separate page, or --canvas ID for a specific destination. Sync follows the board ID.",
        "Use # for modules, ## for mechanisms and indented - bullets for details. Keep atlas:KEY comments stable across revisions.",
        "Board JSON accepts a markdown field with optional structure, or nodes with stable key, parent, role, title, optional body and tags, and optional relations.",
        "Mutations honor the app grant. Check result.status for applied, reviewable or unchanged. Reuse --request-id to retry the same write.",
        "Rollbacks revert board changes and keep the immutable source document. Read additional marks with the returned next_offset.",
      ],
    ]
    let help = JSONEncoder()
    help.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let command = args.dropLast().joined(separator: " ")
    let details = ["board list": [BoardCLIHelp.warnings], "board delete-region": [BoardCLIHelp.deleteRegion], "board sync": [BoardCLIHelp.prune, BoardCLIHelp.layout, BoardCLIHelp.warnings],
      "board layout": [BoardCLIHelp.layout, BoardCLIHelp.warnings], "board move": [BoardCLIHelp.move, BoardCLIHelp.warnings],
      "canvas snapshot": [BoardCLIHelp.snapshot], "widget open": [BoardCLIHelp.openWidget],
      "board diff": [CoreL10n.RevisionDiff.help], "board doctor": [CoreL10n.BoardDoctor.help],
      "board tags": [CoreL10n.BoardTags.help],
      "board templates": [CoreL10n.BoardTemplates.listHelp],
      "board link": [CoreL10n.CardLinks.help], "board link add": [CoreL10n.CardLinks.help],
      "board link remove": [CoreL10n.CardLinks.help]]
    var response = info
    if args.count > 1 {
      response = ["usage": (info["board_usage"] ?? []).filter { $0.hasPrefix(command) && !$0.hasPrefix(command + "-") }, "notes": details[command] ?? []]
      if response["usage"]?.isEmpty == true {
        response["usage"] = (info["commands"] ?? []).filter { $0.hasPrefix(command) }
      }
    } else {
      response["notes", default: []] += [BoardCLIHelp.layout, BoardCLIHelp.move, BoardCLIHelp.warnings, BoardCLIHelp.snapshot]
    }
    FileHandle.standardOutput.write(try help.encode(response) + Data("\n".utf8))
    exit(0)
  }
  guard !args.isEmpty else {
    throw AgentFault(
      "USAGE",
      "atlas workspace list | read | search | content create | proposal submit | batch diff/apply/rollback | canvas list/create | board list/submit/create/sync/marks/mark-resolve。用 atlas --help 查看参数和示例。"
    )
  }
  var method = args.removeFirst()
  if ["workspace", "canvas", "content", "proposal", "batch", "board", "widget"].contains(method) {
    guard !args.isEmpty else { throw AgentFault.invalid }
    method += "." + args.removeFirst()
  }
  if method == "board.link" {
    guard let action = args.first, ["list", "add", "remove"].contains(action) else { throw AgentFault.invalid }
    method += "." + args.removeFirst()
  }
  let aliases = [
    "propose": "proposal.submit", "diff": "batch.diff", "apply": "batch.apply",
    "rollback": "batch.rollback",
  ]
  method = aliases[method] ?? method
  if method == "widget.install" {
    guard let path = args.first, !path.hasPrefix("--"), args.count == 1 || (args.count == 3 && args[1] == "--plugins-dir") else {
      throw AgentFault.invalid
    }
    let source = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    let directory = args.count == 3 ? URL(fileURLWithPath: (args[2] as NSString).expandingTildeInPath) : LocalPluginRegistry.defaultDirectory
    struct Receipt: Encodable { let pluginId, version: String; let doctor: WidgetPluginDoctor }
    do {
      let plugin: LocalPlugin
      if try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
        plugin = try LocalPluginRegistry.installFromFolder(source, link: false, in: directory)
      } else {
        plugin = try PluginPackageInstaller().installFromZip(source, into: directory)
      }
      let result = Receipt(pluginId: plugin.id, version: plugin.version,
        doctor: WidgetPluginDoctor.inspect(pluginID: plugin.id, in: directory))
      FileHandle.standardOutput.write(try JSONEncoder().encode(result) + Data("\n".utf8))
      exit(0)
    } catch { throw AgentFault("PLUGIN_INSTALL", error.localizedDescription) }
  }
  if method == "widget.spec" || method == "widget.doctor" {
    if method == "widget.spec" {
      guard args.isEmpty else { throw AgentFault.invalid }
      FileHandle.standardOutput.write(try WidgetProtocolSpec.json() + Data("\n".utf8))
      exit(0)
    }
    var options: [String: String] = [:]
    while !args.isEmpty {
      let flag = args.removeFirst()
      guard ["--plugin", "--plugins-dir"].contains(flag), options[flag] == nil,
        let value = args.first, !value.isEmpty, !value.hasPrefix("--") else { throw AgentFault.invalid }
      options[flag] = args.removeFirst()
    }
    guard let pluginID = options["--plugin"] else { throw AgentFault.invalid }
    let directory = options["--plugins-dir"].map {
      URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true)
    } ?? LocalPluginRegistry.defaultDirectory
    let report = WidgetPluginDoctor.inspect(pluginID: pluginID, in: directory)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    FileHandle.standardOutput.write(try encoder.encode(report) + Data("\n".utf8))
    exit(report.ok ? 0 : 2)
  }
  var workspace: String?
  var id = UUID().uuidString
  var params: [String: AgentValue] = [:]
  let boardWrite = ["board.create", "board.sync"].contains(method)
  let switches: [String: Set<String>] = [
    AgentBoardOutline.method: ["--only-open-reviews"],
    AgentObsidianCardExport.method: ["--no-reviews"],
    AgentObsidianExport.method: ["--no-cards", "--no-reviews"],
    "canvas.create": ["--focus"], "board.sync": ["--apply", "--focus", "--prune-protected"], "board.delete-region": ["--force"],
    "board.create": ["--apply", "--focus", "--into-current", "--new-canvas"], "board.marks": ["--unresolved"],
    "board.link.add": ["--apply"], "board.link.remove": ["--apply"]
  ]
  let acceptsWorkspacePath = [AgentBoardOutline.method, AgentObsidianExport.method, AgentObsidianCardExport.method].contains(method)
  while !args.isEmpty {
    let flag = args.removeFirst()
    if switches[method]?.contains(flag) == true {
      params[String(flag.dropFirst(2))] = .bool(true)
      continue
    }
    if method == AgentBoardOutline.method, !["--query", "--workspace", "--request-id", "--format"].contains(flag) {
      throw AgentFault.invalid
    }
    if method == AgentObsidianCardExport.method, !["--id", "--workspace", "--request-id"].contains(flag) {
      throw AgentFault.invalid
    }
    if method == "board.create", flag == "--template", args.first?.hasPrefix("--") != false {
      _ = try BoardTemplateCatalog.require(id: nil)
    }
    guard !args.isEmpty else { throw AgentFault.invalid }
    let value = args.removeFirst()
    if acceptsWorkspacePath, value.hasPrefix("--") || (value.isEmpty && flag != "--query") { throw AgentFault.invalid }
    switch flag {
    case "--format" where AgentBoardReportFormat.methods.contains(method):
      guard params["format"] == nil else { throw AgentFault.invalid }
      params["format"] = .string(value)
    case "--batch", "--since":
      guard method == AgentBoardDiff.method, !value.isEmpty, !value.hasPrefix("--"),
        params[String(flag.dropFirst(2))] == nil else { throw AgentFault.invalid }
      params[String(flag.dropFirst(2))] = .string(value)
    case "--plugin" where method == AgentWidgetOpen.method, "--presentation" where method == AgentWidgetOpen.method,
         "--card" where [AgentWidgetOpen.method, AgentCanvasSnapshot.method].contains(method),
         "--region" where method == AgentCanvasSnapshot.method:
      params[String(flag.dropFirst(2))] = .string(value)
    case "--card" where method == "board.link.list",
         "--from" where method == "board.link.add", "--to" where method == "board.link.add",
         "--relation" where method == "board.link.add", "--note" where method == "board.link.add":
      guard !value.hasPrefix("--"), params[String(flag.dropFirst(2))] == nil else { throw AgentFault.invalid }
      params[String(flag.dropFirst(2))] = .string(value)
    case "--workspace" where acceptsWorkspacePath:
      // Workspace IDs use the usual credential lookup. Resolve directory arguments in the caller’s cwd.
      if value.contains("/") || FileManager.default.fileExists(atPath: value) {
        workspace = URL(fileURLWithPath: value).resolvingSymlinksInPath().standardizedFileURL.path
      } else { workspace = value }
    case "--workspace": workspace = value
    case "--request-id": id = value
    case "--template" where method == "board.create":
      guard params["template"] == nil else { throw AgentFault.invalid }
      params["template"] = .string(value)
    case "--markdown" where boardWrite, "--json" where boardWrite:
      let key = flag == "--markdown" ? "markdown" : "structure"
      guard params[key] == nil else { throw AgentFault.invalid }
      params[key] = .string(value)
    case "--json":
      let data = value == "-" ? try readInput(value) : Data(value.utf8)
      params = try JSONDecoder().decode([String: AgentValue].self, from: data)
    case "--scope" where method == AgentObsidianExport.method:
      params["scope"] = .string(value)
    case "--output" where method == AgentObsidianExport.method:
      // Preserve the final path component so the exporter can reject symlink destinations.
      params["output"] = .string(URL(fileURLWithPath: value).path)
    case "--scope":
      params["scope"] = try .encoded(JSONDecoder().decode([String].self, from: Data(value.utf8)))
    case "--output":
      params["output"] = .string(URL(fileURLWithPath: value).standardizedFileURL.path)
    case "--x", "--y":
      guard let n = Double(value), n.isFinite else { throw AgentFault.invalid }
      params[String(flag.dropFirst(2))] = .number(n)
    case "--width", "--limit", "--offset":
      guard let n = Int(value) else { throw AgentFault.invalid }
      params[String(flag.dropFirst(2))] = .number(Double(n))
    case "--format", "--mode", "--relayout", "--key", "--id", "--version", "--query", "--cursor", "--body", "--kind", "--source", "--board", "--title", "--canvas", "--resolution":
      params[String(flag.dropFirst(2))] = .string(value)
    default: throw AgentFault.invalid
    }
  }
  if method == "board.create" { try BoardTemplateCatalog.validateInput(params) }
  if boardWrite {
    guard params["markdown"] == nil || params["structure"] == nil else { throw AgentFault.invalid }
    if let path = params["markdown"]?.text {
      guard let markdown = try String(data: readInput(path), encoding: .utf8) else { throw AgentFault.invalid }
      params["markdown"] = .string(markdown)
      let files = BoardMarkdownMedia.localImageFiles(in: markdown, input: path)
      if !files.isEmpty { params["images"] = .object(files) }
    }
    if let path = params["structure"]?.text {
      params["structure"] = try JSONDecoder().decode(AgentValue.self, from: readInput(path))
    }
  }
  let reportFormat: AgentBoardReportFormat?
  switch method {
  case AgentBoardOutline.method: reportFormat = try AgentBoardOutline(params: params).format
  case AgentBoardDiff.method: reportFormat = try AgentBoardDiff(params: params).format
  case _ where AgentBoardReportFormat.methods.contains(method):
    reportFormat = try AgentBoardReportFormat(parameter: params["format"])
  default: reportFormat = nil
  }
  if method == AgentWidgetOpen.method { _ = try AgentWidgetOpen(params: params) }
  if method == AgentObsidianCardExport.method { _ = try AgentObsidianCardExport(params: params) }
  if method == AgentObsidianExport.method { _ = try AgentObsidianExport(params: params) }
  if method == AgentCanvasSnapshot.method { _ = try AgentCanvasSnapshot(params: params) }
  let paths =
    ProcessInfo.processInfo.environment["LIVING_ATLAS_IPC_DIR"].map {
      AgentPaths(directory: URL(fileURLWithPath: $0))
    } ?? AgentPaths()
  let result: AgentReply
  if method == "board.templates" {
    guard workspace == nil, params.isEmpty else { throw AgentFault.invalid }
    result = AgentReply(id, result: BoardTemplateCatalog.listing)
  } else {
    result = try AgentClient.request(method: method, workspace: workspace, params: params, id: id, paths: paths)
  }
  if reportFormat == .markdown, result.error == nil {
    guard let markdown = result.result?.text else { throw AgentFault.invalid }
    FileHandle.standardOutput.write(Data(markdown.utf8))
    exit(0)
  }
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  FileHandle.standardOutput.write(try encoder.encode(result) + Data("\n".utf8))
  if result.error != nil { exit(2) }
} catch {
  let fault = error as? AgentFault ?? .invalid
  let data = try JSONEncoder().encode(AgentReply(nil, error: fault))
  FileHandle.standardOutput.write(data + Data("\n".utf8))
  FileHandle.standardError.write(Data((fault.localizedDescription + "\n").utf8))
  exit(2)
}
