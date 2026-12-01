import Darwin
import Foundation

struct AgentInstallation {
  static let cliPath = "~/.local/bin/atlas"
  static let skillPath = "~/.agents/skills/living-atlas-board/SKILL.md"
  static let codexSkillPath = "~/.codex/skills/living-atlas-board/SKILL.md"
  static let prompt = AtlasL10n.Settings.把刚才的方案用atlasboardcreate整

  private let files = FileManager.default
  private var cli: URL { URL(fileURLWithPath: NSString(string: Self.cliPath).expandingTildeInPath) }
  private var skill: URL { URL(fileURLWithPath: NSString(string: Self.skillPath).expandingTildeInPath) }
  private var codexSkill: URL { URL(fileURLWithPath: NSString(string: Self.codexSkillPath).expandingTildeInPath) }
  private var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/atlas") }
  private var bundledSkill: URL? {
    Bundle.main.resourceURL?.appendingPathComponent("Skills/living-atlas-board/SKILL.md")
  }

  var hasCLI: Bool {
    guard let link = try? files.destinationOfSymbolicLink(atPath: cli.path) else { return false }
    return link.hasSuffix("/Contents/Helpers/atlas") && files.isExecutableFile(atPath: cli.path)
  }

  var hasSkill: Bool { files.isReadableFile(atPath: skill.path) }

  var hasCodexSkill: Bool { files.isReadableFile(atPath: codexSkill.path) }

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
    guard let source = bundledSkill, files.isReadableFile(atPath: source.path) else {
      throw InstallationError(AtlasL10n.Settings.请从LivingAtlasapp安装外部Agen)
    }
    let content = try Data(contentsOf: source)
    for destination in [skill, codexSkill] {
      try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      if (try? Data(contentsOf: destination)) != content {
        try content.write(to: destination, options: .atomic)
      }
    }
  }

  private struct InstallationError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
  }
}
