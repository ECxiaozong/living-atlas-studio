import AtlasIPC
import CryptoKit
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

// Preflight bytes with the caller's file permissions. Only the path and its digest
// cross the small socket frame. The host verifies the same bytes before importing.
func imageFiles(_ markdown: String, input: String) -> [String: AgentValue] {
  let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
  let base = input == "-" ? cwd : URL(fileURLWithPath: input, relativeTo: cwd).deletingLastPathComponent()
  var files: [String: AgentValue] = [:]
  for ref in BoardMarkdownMedia.references(in: markdown) {
    guard !ref.contains("://"), !ref.hasPrefix("//") else { continue }
    let url = URL(fileURLWithPath: ref.removingPercentEncoding ?? ref, relativeTo: base).standardizedFileURL
    guard BoardMarkdownMedia.extensions.contains(url.pathExtension.lowercased()),
      let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
      info.isRegularFile == true, let size = info.fileSize, size <= 100_000_000,
      let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
    let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    files[ref] = .object(["path": .string(url.path), "sha256": .string(hash)])
  }
  return files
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
        "batch apply", "batch rollback", "board layout", "board move", "board export", "canvas snapshot", "board list", "board submit", "board create", "board sync", "board marks", "board mark-resolve",
      ],
      "options": [
        "--workspace ID", "--request-id ID", "--id ID", "--version ID", "--query WORDS",
        "--limit N", "--cursor TOKEN", "--offset N", "--scope JSON_ARRAY", "--json -",
        "--title TITLE", "--board BOARD_ID", "--markdown FILE|-", "--json FILE|- (board create/sync)",
        "--canvas ID", "--new-canvas", "--into-current", "--apply", "--focus", "--unresolved", "--kind question|risk|todo|approved", "--resolution TEXT",
      ],
      "board_usage": [
        "board list [--id BOARD_ID]",
        "canvas create --title TITLE [--focus]",
        "board create --title TITLE (--markdown FILE|- | --json FILE|-) [--canvas ID | --new-canvas | --into-current] [--apply] [--focus]",
        "board sync --board BOARD_ID (--markdown FILE|- | --json FILE|-) [--relayout auto|all|keep] [--apply] [--focus]",
        "board layout --board BOARD_ID [--mode auto|all]",
        "board move --board BOARD_ID --key REGION_KEY_OR_ID --x X --y Y",
        "board export [--canvas ID] --format atlas|pdf|html|markdown --output PATH",
        "canvas snapshot [--canvas ID] --output FILE.png [--width PX]",
        "board marks [--canvas ID] [--board BOARD_ID] [--unresolved] [--kind question|risk|todo|approved] [--offset N] [--limit N]",
        "board mark-resolve --id MARK_ID --resolution TEXT",
        "batch diff|apply|rollback --id BATCH_ID",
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
    let details = ["board list": [BoardCLIHelp.warnings], "board sync": [BoardCLIHelp.layout, BoardCLIHelp.warnings],
      "board layout": [BoardCLIHelp.layout, BoardCLIHelp.warnings], "board move": [BoardCLIHelp.move, BoardCLIHelp.warnings],
      "canvas snapshot": [BoardCLIHelp.snapshot]]
    var response = info
    if args.count > 1 {
      response = ["usage": (info["board_usage"] ?? []).filter { $0.hasPrefix(command) }, "notes": details[command] ?? []]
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
  if ["workspace", "canvas", "content", "proposal", "batch", "board"].contains(method) {
    guard !args.isEmpty else { throw AgentFault.invalid }
    method += "." + args.removeFirst()
  }
  let aliases = [
    "propose": "proposal.submit", "diff": "batch.diff", "apply": "batch.apply",
    "rollback": "batch.rollback",
  ]
  method = aliases[method] ?? method
  var workspace: String?
  var id = UUID().uuidString
  var params: [String: AgentValue] = [:]
  let boardWrite = ["board.create", "board.sync"].contains(method)
  let switches: [String: Set<String>] = [
    "canvas.create": ["--focus"], "board.sync": ["--apply", "--focus"],
    "board.create": ["--apply", "--focus", "--into-current", "--new-canvas"], "board.marks": ["--unresolved"]
  ]
  while !args.isEmpty {
    let flag = args.removeFirst()
    if switches[method]?.contains(flag) == true {
      params[String(flag.dropFirst(2))] = .bool(true)
      continue
    }
    guard !args.isEmpty else { throw AgentFault.invalid }
    let value = args.removeFirst()
    switch flag {
    case "--workspace": workspace = value
    case "--request-id": id = value
    case "--markdown" where boardWrite:
      guard params["structure"] == nil, params["markdown"] == nil,
        let markdown = try String(data: readInput(value), encoding: .utf8) else { throw AgentFault.invalid }
      params["markdown"] = .string(markdown)
      let files = imageFiles(markdown, input: value)
      if !files.isEmpty { params["images"] = .object(files) }
    case "--json" where boardWrite:
      guard params["structure"] == nil, params["markdown"] == nil else { throw AgentFault.invalid }
      params["structure"] = try JSONDecoder().decode(AgentValue.self, from: readInput(value))
    case "--json":
      let data = value == "-" ? try readInput(value) : Data(value.utf8)
      params = try JSONDecoder().decode([String: AgentValue].self, from: data)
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
  let paths =
    ProcessInfo.processInfo.environment["LIVING_ATLAS_IPC_DIR"].map {
      AgentPaths(directory: URL(fileURLWithPath: $0))
    } ?? AgentPaths()
  let result = try AgentClient.request(
    method: method, workspace: workspace, params: params, id: id, paths: paths)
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
