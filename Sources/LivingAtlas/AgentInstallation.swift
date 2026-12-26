import Darwin
import Foundation

struct AgentInstallation {
  static let cliPath = "~/.local/bin/atlas"
  static let skillPath = "~/.agents/skills"
  static let codexSkillPath = "~/.codex/skills"
  static let prompt = AtlasL10n.Settings.把刚才的方案用atlasboardcreate整

  private let files = FileManager.default
  private var cli: URL { URL(fileURLWithPath: NSString(string: Self.cliPath).expandingTildeInPath) }
  private let skills = ["living-atlas-board", "living-atlas-lecture"]
  private func destination(_ base: String, _ name: String) -> URL {
    URL(fileURLWithPath: NSString(string: base).expandingTildeInPath)
      .appendingPathComponent(name + "/SKILL.md")
  }
  private var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/atlas") }
  var hasCLI: Bool {
    guard let link = try? files.destinationOfSymbolicLink(atPath: cli.path) else { return false }
    return link.hasSuffix("/Contents/Helpers/atlas") && files.isExecutableFile(atPath: cli.path)
  }

  var hasSkill: Bool { skills.allSatisfy { files.isReadableFile(atPath: destination(Self.skillPath, $0).path) } }

  var hasCodexSkill: Bool { skills.allSatisfy { files.isReadableFile(atPath: destination(Self.codexSkillPath, $0).path) } }

  func installCLI() throws {
    guard files.isExecutableFile(atPath: helper.path) else {
      throw InstallationError(AtlasL10n.Settings.请从LivingAtlasapp安装命令行)
    }
    let existing = try? files.destinationOfSymbolicLink(atPath: cli.path)
    guard existing.map({ $0.hasSuffix("/Contents/Helpers/atlas") }) ?? !files.fileExists(atPath: cli.path) else {
      throw InstallationError(AtlasL10n.Settings.已有其他atlas命令)
    }
    if existing == helper.path { return }
    let directory = cli.deletingLastPathComponent()
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    if existing == nil {
      try files.createSymbolicLink(at: cli, withDestinationURL: helper)
    } else {
      let staged = directory.appendingPathComponent(".living-atlas-" + UUID().uuidString)
      defer { try? files.removeItem(at: staged) }
      try files.createSymbolicLink(at: staged, withDestinationURL: helper)
      if rename(staged.path, cli.path) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
  }

  func installSkill() throws {
    for name in skills {
      guard let source = Bundle.main.resourceURL?.appendingPathComponent("Skills/\(name)/SKILL.md"),
        files.isReadableFile(atPath: source.path) else {
        throw InstallationError(AtlasL10n.Settings.请从LivingAtlasapp安装外部Agen)
      }
      let content = try Data(contentsOf: source)
      for base in [Self.skillPath, Self.codexSkillPath] {
        let file = destination(base, name)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? Data(contentsOf: file)) != content { try content.write(to: file, options: .atomic) }
      }
    }
  }

  private struct InstallationError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
  }
}
