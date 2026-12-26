import AtlasIPC
import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

struct CLIParityGateTests {
  @MainActor @Test func paletteIsMapped() throws {
    // Scan declarations independently of the mapping. This also catches commands hidden by
    // selection, plugin state, feature flags, or an empty board during a test run.
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/LivingAtlas")
    let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
    var declared = Set<String>()
    for case let file as URL in files where file.pathExtension == "swift" && file.lastPathComponent != "CanvasCommandPalette+CLI.swift" {
      let text = try String(contentsOf: file, encoding: .utf8)
      for match in text.matches(of: #/"(cmd\.[a-zA-Z0-9_.-]+)"/#) {
        let id = String(match.1)
        if id != "cmd.spotlight." { declared.insert(id) }
      }
    }
    declared.formUnion(CanvasCommandPalette.spotlightItems(isOpen: true, toggle: {}, clear: {}, apply: { _ in }).map(\.id))
    let map = CanvasCommandPalette.cliCommandMap
    #expect(declared.contains("cmd.presentation"))
    #expect(declared == Set(map.keys))
    for id in declared {
      let method = try #require(map[id], "Missing CLI equivalent for \(id)")
      let command = try #require(AtlasCommandCatalog.lookup(method), "Unknown method \(method) for \(id)")
      #expect(command.tool != nil)
      #expect(!command.usage.isEmpty)
      if method == "ui.command" { try command.validate(["id": .string(id)]) }
    }
  }

  @Test func executableDiscoveryMatchesCatalog() throws {
    let f = try Wave1CLITests.Fixture()
    let help = try JSONDecoder().decode([String:[String]].self, from: f.run(["--help"]))
    let listed = try #require(help["commands"])
    let line = #"{"jsonrpc":"2.0","method":"tools/list","id":1}"# + "\n"
    let rpc = try JSONDecoder().decode(AgentValue.self, from: f.run(["mcp"], input: line))
    let tools = try #require(try rpc.fields?["result"]?.fields?["tools"]?.decoded([[String:AgentValue]].self))
    let catalog = AtlasCommandCatalog.commands
    #expect(tools.count == catalog.count)
    #expect(Set(catalog.map(\.path)).count == catalog.count)
    #expect(Set(tools.compactMap { $0["name"]?.text }).count == tools.count)
    for command in catalog {
      #expect(listed.contains(command.path), "Missing from --help: \(command.path)")
      let name = try #require(command.toolName, "Missing MCP name: \(command.method)")
      let tool = try #require(tools.first { $0["name"]?.text == name })
      #expect(tool["inputSchema"]?.fields?["additionalProperties"] == .bool(false))
      #expect(AtlasCommandCatalog.lookup(command.method, action: command.action)?.toolName == name)
    }
  }
}
