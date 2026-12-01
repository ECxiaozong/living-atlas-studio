import AppKit
import ApplicationServices
import AtlasIPC
import CryptoKit
import Foundation
import Testing

/// Opt-in real GUI smoke. The test grants rights only inside a disposable copy and isolated preferences.
@Suite struct AgentAppTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_R9_LIVE_APP"] != nil))
  @MainActor func packagedAppAndCLI() throws {
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let app = package.appendingPathComponent("dist/Living Atlas.app")
    let bin = app.appendingPathComponent("Contents/MacOS/LivingAtlas")
    let cli = app.appendingPathComponent("Contents/Helpers/atlas")
    let temp = URL(fileURLWithPath: "/private/tmp/la-" + UUID().uuidString.prefix(12))
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    let sample = temp.appendingPathComponent("Atlas")
    let home = temp.appendingPathComponent("home")
    let ipc = temp.appendingPathComponent("ipc")
    try FileManager.default.copyItem(
      at: package.appendingPathComponent("验证/R3原生写作/样本 Atlas"), to: sample)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    let env = ["CFFIXED_USER_HOME": home.path, "LIVING_ATLAS_IPC_DIR": ipc.path]
    var steps: [String] = []
    func command(_ args: [String], code: String = "OK") throws -> AgentValue {
      let proc = Process()
      let out = Pipe()
      proc.executableURL = cli
      proc.arguments = args
      proc.environment = env
      proc.standardOutput = out
      proc.standardError = FileHandle.nullDevice
      try proc.run()
      let data = out.fileHandleForReading.readDataToEndOfFile()
      proc.waitUntilExit()
      let reply = try JSONDecoder().decode(AgentReply.self, from: data)
      guard (reply.error?.code ?? "OK") == code else {
        throw AgentFault("SMOKE_FAILED", args.first! + " " + (reply.error?.code ?? "OK"))
      }
      steps.append(
        args.prefix(while: { !$0.hasPrefix("--") }).joined(separator: " ") + " · " + code)
      return reply.result ?? .null
    }
    guard AXIsProcessTrusted() else { throw AgentFault("AX_REQUIRED", "当前测试进程没有 macOS 辅助功能权限。") }
    _ = try command(["workspace", "list"], code: "APP_NOT_RUNNING")
    let proc = Process()
    proc.executableURL = bin
    proc.arguments = ["-recentAtlas", sample.path]
    proc.environment = ProcessInfo.processInfo.environment.merging(env) { _, r in r }
    proc.standardOutput = FileHandle.nullDevice
    proc.standardError = FileHandle.nullDevice
    try proc.run()
    defer {
      if proc.isRunning {
        proc.terminate()
        proc.waitUntilExit()
      }
    }
    let ax = AXUIElementCreateApplication(proc.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 1)
    func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
        return nil
      }
      return value
    }
    func find(_ label: String, under root: AXUIElement, roles: Set<String> = []) -> AXUIElement? {
      var stack = [root]
      var seen = 0
      while let e = stack.popLast(), seen < 10000 {
        seen += 1
        let role = attr(e, "AXRole") as? String ?? ""
        if roles.isEmpty || roles.contains(role),
          ["AXTitle", "AXDescription", "AXIdentifier"].contains(where: {
            attr(e, $0) as? String == label
          })
        {
          return e
        }
        if let children = attr(e, "AXChildren") as? [AXUIElement] {
          stack.append(contentsOf: children)
        }
      }
      return nil
    }
    func wait<T>(_ hint: String, _ read: () -> T?) throws -> T {
      let deadline = Date(timeIntervalSinceNow: 12)
      repeat {
        if let value = read() { return value }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
      } while Date() < deadline
      throw AgentFault("UI_TIMEOUT", "未找到 " + hint)
    }
    func press(_ label: String, roles: Set<String>, menu: Bool = false) throws {
      let el = try wait(label) { () -> AXUIElement? in
        if menu {
          if let bar = attr(ax, "AXMenuBar") {
            return find(label, under: bar as! AXUIElement, roles: roles)
          }
        } else if let windows = attr(ax, "AXWindows") as? [AXUIElement] {
          for w in windows { if let el = find(label, under: w, roles: roles) { return el } }
        }
        return nil
      }
      let result = AXUIElementPerformAction(el, kAXPressAction as CFString)
      guard result == .success || result == .cannotComplete else {
        throw AgentFault("UI_ACTION_FAILED", label + " " + String(result.rawValue))
      }
    }
    try press("设置…", roles: ["AXMenuItem"], menu: true)
    try press("外部 Agent 与 CLI", roles: ["AXButton"])
    _ = try wait("设备授权") {
      FileManager.default.fileExists(atPath: ipc.appendingPathComponent("client.json").path)
        ? true : nil
    }
    _ = try command(["workspace", "list"])
    let listing = try command(["read", "--limit", "40"])
    let items = try #require(try listing.fields?["items"]?.decoded([AgentValue].self))
    let row = try #require(
      items.first { (try? $0.fields?["placements"]?.decoded([String].self).isEmpty) == false })
    let id = try #require(row.fields?["id"]?.text)
    let place = try #require(try row.fields?["placements"]?.decoded([String].self).first)
    _ = try command(["read", "--id", id])
    let write = ["content", "create", "--request-id", "app-test-id", "--body", "测试终端记录和引用共享版本。"]
    let first = try command(write)
    let second = try command(write)
    #expect(first == second)
    let hit = try command(["search", "--query", "测试终端记录和引用共享版本"])
    #expect(
      try hit.fields?["items"]?.decoded([AgentValue].self).first?.fields?["id"]
        == first.fields?["id"])
    let edit: AgentValue = .object([
      "id": .string("move"), "action": .string("move"), "target": .string(place),
      "reason": .string("复核已授权可逆布局"), "x": .number(518), "y": .number(412), "requires": .list([]),
    ])
    let json: AgentValue = .object([
      "title": .string("终端授权样本"), "placements": .list([.string(place)]), "edits": .list([edit]),
    ])
    let proposal = try command([
      "proposal", "submit", "--json",
      String(decoding: try JSONEncoder().encode(json), as: UTF8.self),
    ])
    let batch = try #require(proposal.fields?["id"]?.text)
    for m in ["diff", "apply", "rollback"] { _ = try command(["batch", m, "--id", batch]) }
    try press("agent.enabled", roles: ["AXButton", "AXCheckBox", "AXSwitch"])
    _ = try wait("撤权") {
      FileManager.default.fileExists(atPath: ipc.appendingPathComponent("atlas.sock").path)
        ? nil : true
    }
    _ = try command(["workspace", "list"], code: "APP_NOT_RUNNING")
    if let out = ProcessInfo.processInfo.environment["ATLAS_R9_LIVE_APP"], !out.isEmpty {
      func sha(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
      }
      let info: [String: Any] = [
        "app_sha256": try sha(bin), "cli_sha256": try sha(cli), "status": "passed",
        "ui": "real macOS app · AX menu and permission controls", "steps": steps,
      ]
      try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
        .write(to: URL(fileURLWithPath: out), options: .atomic)
    }
  }
}
