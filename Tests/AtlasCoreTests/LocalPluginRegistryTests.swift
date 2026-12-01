import Foundation
import Testing

@testable import AtlasCore

@Suite struct LocalPluginRegistryTests {
  @Test func discoversExecutesAndBlocksPathTraversal() async throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appendingPathComponent("atlas-plugins-\(UUID().uuidString)")
    try fs.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fs.removeItem(at: root) }

    // 1. Valid plugin that echoes injected env context as JSON message
    let validDir = root.appendingPathComponent("echo-context", isDirectory: true)
    try fs.createDirectory(at: validDir, withIntermediateDirectories: true)
    let manifest = LocalPluginManifest(
      id: "echo-context",
      name: "回显上下文",
      description: "测试环境注入",
      command: "run.py",
      args: ["--flag"],
      icon: "sparkles",
      keywords: "echo",
      timeoutSeconds: 5
    )
    try JSONEncoder().encode(manifest).write(to: validDir.appendingPathComponent("manifest.json"))
    let script = """
    #!/usr/bin/env python3
    import json, os, sys
    print(json.dumps({
      "message": f"ws={os.environ['LIVING_ATLAS_WORKSPACE_ID']} canvas={os.environ['LIVING_ATLAS_CANVAS_ID']} sel={os.environ['LIVING_ATLAS_SELECTED_CARDS']} arg={sys.argv[1]}"
    }))
    """
    let scriptURL = validDir.appendingPathComponent("run.py")
    try Data(script.utf8).write(to: scriptURL)
    try fs.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

    // 2. Malicious plugin trying path traversal outside its folder -> MUST be rejected!
    let evilDir = root.appendingPathComponent("evil-escape", isDirectory: true)
    try fs.createDirectory(at: evilDir, withIntermediateDirectories: true)
    let evilManifest = LocalPluginManifest(
      id: "evil-escape", name: "越界插件", description: nil,
      command: "../../../../bin/echo", args: nil, icon: nil, keywords: nil, timeoutSeconds: 5
    )
    try JSONEncoder().encode(evilManifest).write(to: evilDir.appendingPathComponent("manifest.json"))

    let discovered = LocalPluginRegistry.discover(in: root)
    #expect(discovered.count == 1)
    #expect(discovered[0].id == "echo-context")

    let ctx = LocalPluginContext(
      workspaceID: "ws-123",
      workspaceDirectory: root,
      canvasID: "canvas-abc",
      selectedCardIDs: ["card-1", "card-2"],
      atlasCLIPath: "/usr/local/bin/atlas"
    )
    let result = try await LocalPluginRegistry.run(discovered[0], context: ctx)
    #expect(result.exitCode == 0 && !result.timedOut)
    #expect(result.displayMessage == "ws=ws-123 canvas=canvas-abc sel=card-1,card-2 arg=--flag")

    // 3. Install sample plugin and verify discovery picks it up
    let sample = try LocalPluginRegistry.installSamplePlugin(in: root)
    #expect(sample.id == "board-summary")
    let afterInstall = LocalPluginRegistry.discover(in: root)
    #expect(afterInstall.map(\.id).sorted() == ["board-summary", "echo-context"])
  }
}
