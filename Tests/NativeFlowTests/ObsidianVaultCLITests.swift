import AtlasCore
import AtlasIPC
import Foundation
import Testing

@MainActor struct ObsidianVaultCLITests {
  @Test func malformedArgumentsUseTheCLIErrorEnvelope() throws {
    let cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/debug/atlas")
    let paths = AgentPaths(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let command = ["board", "export-obsidian"]
    for args in [[], ["--output"], ["--output", ""], ["--output", "--no-cards"],
                 ["--output", "/tmp/Vault", "--scope", "region"], ["--output", "/tmp/Vault", "--format", "html"]] {
      _ = try BoardOfficeTests.runCLI(cli, paths: paths, command + args, error: "INVALID_REQUEST")
    }
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires a local Unix socket"))
  func exportsThroughTheAuthorizedAppWithIndependentScopeAndContentFlags() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    _ = try f.store.addBoardNote(at: .zero, body: "First canvas only")
    let current = try f.store.createCanvasView(title: "Reading")
    let card = try f.store.canvas(current.id).addBoardNote(at: .zero, body: "Reading notes")
    try f.store.canvas(current.id).addBoardReviewMark(targetID: card.id, note: "Confirm the date")
    try f.store.activateCanvas(current.id)

    func check(_ args: [String], scope: String, boards: Int, cards: Int, reviews: Bool) throws {
      let output = f.root.appendingPathComponent(UUID().uuidString)
      let result = try f.call(["board", "export-obsidian", "--output", output.path] + args)
      let expectedPath = output.resolvingSymlinksInPath().standardizedFileURL.path
      #expect(result == .object(["scope": .string(scope), "output": .string(expectedPath),
        "boardCount": .number(Double(boards)), "cardCount": .number(Double(cards)), "assetCount": .number(0)]))
      func notes(_ folder: String) throws -> [String] {
        let files = try FileManager.default.contentsOfDirectory(at: output.appendingPathComponent(folder),
                                                               includingPropertiesForKeys: nil)
        return try files.map { try String(contentsOf: $0, encoding: .utf8) }
      }
      let boardNotes = try notes("Boards")
      let text = boardNotes.joined(separator: "\n")
      #expect(boardNotes.count == boards && text.contains("Reading notes"))
      #expect(text.contains("First canvas only") == (scope == "workspace"))
      #expect(text.contains("Confirm the date") == reviews)
      if cards == 0 {
        #expect(!FileManager.default.fileExists(atPath: output.appendingPathComponent("Cards").path))
      } else {
        let cardNotes = try notes("Cards")
        #expect(cardNotes.count == cards)
        #expect(cardNotes.contains { $0.contains("Confirm the date") } == reviews)
      }
    }
    try check([], scope: "workspace", boards: 2, cards: 2, reviews: true)
    try check(["--workspace", f.store.directory.path, "--scope", "workspace", "--no-cards"],
              scope: "workspace", boards: 2, cards: 0, reviews: true)
    try check(["--scope", "current", "--no-reviews", "--workspace", f.store.workspaceID],
              scope: "current", boards: 1, cards: 1, reviews: false)
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires a local Unix socket"))
  func rejectsUnsafeDestinationsAndRestrictedWorkspaces() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let fm = FileManager.default
    let occupied = f.root.appendingPathComponent("Occupied")
    let marker = occupied.appendingPathComponent("keep")
    try fm.createDirectory(at: occupied, withIntermediateDirectories: false)
    try Data([42]).write(to: marker)
    let empty = f.root.appendingPathComponent("Empty")
    try fm.createDirectory(at: empty, withIntermediateDirectories: false)
    let alias = f.root.appendingPathComponent("Alias")
    try fm.createSymbolicLink(at: alias, withDestinationURL: empty)
    let inside = f.store.directory.appendingPathComponent("Vault")
    let command = ["board", "export-obsidian", "--output"]
    for dest in [occupied, marker, inside, alias] {
      _ = try f.call(command + [dest.path], error: "EXPORT_FAILED")
    }
    #expect(try Data(contentsOf: marker) == Data([42]))
    #expect(!fm.fileExists(atPath: inside.path))
    let target = f.root.appendingPathComponent("Denied")
    _ = try f.call(command + [target.path, "--workspace", empty.path], error: "CAPABILITY_DENIED")
    try f.authorize(objects: [])
    _ = try f.call(command + [target.path], error: "CAPABILITY_DENIED")
    #expect(!fm.fileExists(atPath: target.path))
    #expect(try fm.contentsOfDirectory(atPath: empty.path).isEmpty)
  }
}
