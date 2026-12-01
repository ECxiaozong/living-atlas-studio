import CryptoKit
import Foundation

public struct SemanticVersion: Comparable, Equatable, Hashable, CustomStringConvertible, Sendable {
  public let major, minor, patch: Int
  public let prerelease: String?

  public init?(_ raw: String) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let stripped = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
    let parts = stripped.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    let numbers = parts[0].split(separator: ".")
    guard !numbers.isEmpty, numbers.count <= 3,
      let maj = Int(numbers[0]), maj >= 0 else { return nil }
    let minVal = numbers.count > 1 ? Int(numbers[1]) : 0
    let patVal = numbers.count > 2 ? Int(numbers[2]) : 0
    guard let minVal, minVal >= 0, let patVal, patVal >= 0 else { return nil }
    self.major = maj
    self.minor = minVal
    self.patch = patVal
    self.prerelease = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
  }

  public var description: String {
    let core = "\(major).\(minor).\(patch)"
    return prerelease.map { "\(core)-\($0)" } ?? core
  }

  public static func < (lhs: Self, rhs: Self) -> Bool {
    if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
      return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
    switch (lhs.prerelease, rhs.prerelease) {
    case (nil, nil): return false
    case (_?, nil): return true
    case (nil, _?): return false
    case (let a?, let b?): return a < b
    }
  }
}

public struct AppUpdateRelease: Codable, Equatable, Sendable {
  public let version: String
  public let build: Int?
  public let tag: String?
  public let publishedAt: String?
  public let minimumMacOS: String?
  public let downloadURL: URL
  public let sha256: String?
  public let sizeBytes: Int64?
  public let notes: String
  public let skillURL: URL?

  enum CodingKeys: String, CodingKey {
    case version, build, tag, notes, sha256
    case publishedAt = "published_at"
    case minimumMacOS = "minimum_macos"
    case downloadURL = "download_url"
    case sizeBytes = "size_bytes"
    case skillURL = "skill_url"
  }

  public init(version: String, build: Int? = nil, tag: String? = nil, publishedAt: String? = nil,
              minimumMacOS: String? = nil, downloadURL: URL, sha256: String? = nil,
              sizeBytes: Int64? = nil, notes: String = "", skillURL: URL? = nil) {
    self.version = version
    self.build = build
    self.tag = tag
    self.publishedAt = publishedAt
    self.minimumMacOS = minimumMacOS
    self.downloadURL = downloadURL
    self.sha256 = sha256
    self.sizeBytes = sizeBytes
    self.notes = notes
    self.skillURL = skillURL
  }
}

public enum AppUpdateError: LocalizedError, Equatable, Sendable {
  case invalidEndpoint
  case badStatus(Int)
  case invalidManifest
  case checksumMismatch(expected: String, actual: String)
  case invalidArchive
  case cannotReplaceCurrentApp

  public var errorDescription: String? {
    switch self {
    case .invalidEndpoint: "更新地址无效。"
    case .badStatus(let code): "检查更新失败（HTTP \(code)）。"
    case .invalidManifest: "无法解析远程版本清单。"
    case .checksumMismatch: "下载包校验失败（SHA-256 不一致），已自动拦截。"
    case .invalidArchive: "更新包内缺少有效的 Living Atlas.app。"
    case .cannotReplaceCurrentApp: "当前运行路径不可直接覆盖替换，请从安装好的 Living Atlas.app 启动后重试。"
    }
  }
}

public struct AppUpdateClient: Sendable {
  public static let defaultManifestURL = URL(string: "https://github.com/ECxiaozong/living-atlas-studio/releases/latest/download/update-manifest.json")!
  public static let defaultGitHubAPIURL = URL(string: "https://api.github.com/repos/ECxiaozong/living-atlas-studio/releases/latest")!
  public static let defaultSkillURL = URL(string: "https://raw.githubusercontent.com/ECxiaozong/living-atlas-studio/main/Resources/Skills/living-atlas-board/SKILL.md")!

  public let manifestURL: URL
  public let fallbackGitHubAPIURL: URL?
  public let skillURL: URL
  public let session: URLSession

  public init(
    manifestURL: URL = defaultManifestURL,
    fallbackGitHubAPIURL: URL? = defaultGitHubAPIURL,
    skillURL: URL = defaultSkillURL,
    session: URLSession = .shared
  ) {
    self.manifestURL = manifestURL
    self.fallbackGitHubAPIURL = fallbackGitHubAPIURL
    self.skillURL = skillURL
    self.session = session
  }

  public func fetchLatestRelease() async throws -> AppUpdateRelease? {
    do {
      let data = try await fetchData(from: manifestURL)
      return try JSONDecoder().decode(AppUpdateRelease.self, from: data)
    } catch {
      guard let apiURL = fallbackGitHubAPIURL else { throw error }
      let data = try await fetchData(from: apiURL)
      return try Self.parseGitHubRelease(data)
    }
  }

  public static func parseGitHubRelease(_ data: Data) throws -> AppUpdateRelease? {
    struct Asset: Decodable {
      let name: String
      let browser_download_url: URL
      let size: Int64?
    }
    struct Payload: Decodable {
      let tag_name: String
      let body: String?
      let published_at: String?
      let assets: [Asset]
    }
    let payload = try JSONDecoder().decode(Payload.self, from: data)
    guard let zip = payload.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) else {
      return nil
    }
    let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
    return AppUpdateRelease(
      version: version,
      tag: payload.tag_name,
      publishedAt: payload.published_at,
      downloadURL: zip.browser_download_url,
      sha256: nil,
      sizeBytes: zip.size,
      notes: payload.body ?? ""
    )
  }

  public func downloadAndStage(_ release: AppUpdateRelease, cacheRoot: URL) async throws -> URL {
    let fs = FileManager.default
    let stageRoot = cacheRoot.appendingPathComponent(release.version, isDirectory: true)
    try? fs.removeItem(at: stageRoot)
    try fs.createDirectory(at: stageRoot, withIntermediateDirectories: true)

    let archiveURL = stageRoot.appendingPathComponent("release.zip")
    let data = try await fetchData(from: release.downloadURL)
    if let expected = release.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !expected.isEmpty {
      let actual = Self.sha256Hex(data)
      guard actual == expected else {
        try? fs.removeItem(at: stageRoot)
        throw AppUpdateError.checksumMismatch(expected: expected, actual: actual)
      }
    }
    try data.write(to: archiveURL, options: .atomic)

    let unpacked = stageRoot.appendingPathComponent("unpacked", isDirectory: true)
    try fs.createDirectory(at: unpacked, withIntermediateDirectories: true)
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-x", "-k", archiveURL.path, unpacked.path]
    try ditto.run()
    ditto.waitUntilExit()
    guard ditto.terminationStatus == 0 else {
      try? fs.removeItem(at: stageRoot)
      throw AppUpdateError.invalidArchive
    }

    guard let appURL = try findAppBundle(in: unpacked) else {
      try? fs.removeItem(at: stageRoot)
      throw AppUpdateError.invalidArchive
    }
    let executable = appURL.appendingPathComponent("Contents/MacOS/LivingAtlas")
    let plist = appURL.appendingPathComponent("Contents/Info.plist")
    guard fs.fileExists(atPath: executable.path), fs.fileExists(atPath: plist.path) else {
      try? fs.removeItem(at: stageRoot)
      throw AppUpdateError.invalidArchive
    }
    try? fs.removeItem(at: archiveURL)
    return appURL
  }

  public func syncExternalSkill(to destination: URL, from overrideURL: URL? = nil) async throws -> String {
    let data = try await fetchData(from: overrideURL ?? skillURL)
    guard let text = String(data: data, encoding: .utf8), text.contains("living-atlas-board") else {
      throw AppUpdateError.invalidManifest
    }
    let fs = FileManager.default
    try fs.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: destination, options: .atomic)
    return text
  }

  public static func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  public static func isNewer(remote: String, current: String) -> Bool {
    guard let r = SemanticVersion(remote), let c = SemanticVersion(current) else { return false }
    return r > c
  }

  /// Generates a detached shell script that waits for `pid` to exit, atomically swaps the
  /// application bundle (restoring backup on failure), refreshes ~/.local/bin/atlas and Skill,
  /// and relaunches the updated app.
  public static func launchSwapHelper(
    stagedApp: URL,
    targetApp: URL,
    currentPID: Int32 = ProcessInfo.processInfo.processIdentifier
  ) throws {
    guard targetApp.pathExtension == "app", FileManager.default.fileExists(atPath: stagedApp.path) else {
      throw AppUpdateError.cannotReplaceCurrentApp
    }
    let parent = targetApp.deletingLastPathComponent()
    guard FileManager.default.isWritableFile(atPath: parent.path) else {
      throw AppUpdateError.cannotReplaceCurrentApp
    }
    let script = """
    #!/bin/sh
    set -eu
    PID="$1"
    STAGED="$2"
    TARGET="$3"
    BACKUP="${TARGET}.previous.$$"
    while kill -0 "$PID" 2>/dev/null; do
      sleep 0.2
    done
    if [ -d "$TARGET" ]; then
      mv "$TARGET" "$BACKUP"
    fi
    if mv "$STAGED" "$TARGET"; then
      rm -rf "$BACKUP"
      if [ -x "$TARGET/Contents/Helpers/atlas" ]; then
        mkdir -p "$HOME/.local/bin"
        ln -sf "$TARGET/Contents/Helpers/atlas" "$HOME/.local/bin/atlas"
      fi
      if [ -f "$TARGET/Contents/Resources/Skills/living-atlas-board/SKILL.md" ]; then
        mkdir -p "$HOME/.agents/skills/living-atlas-board"
        cp "$TARGET/Contents/Resources/Skills/living-atlas-board/SKILL.md" "$HOME/.agents/skills/living-atlas-board/SKILL.md"
      fi
      open -n "$TARGET"
    else
      if [ -d "$BACKUP" ]; then
        mv "$BACKUP" "$TARGET"
      fi
      exit 1
    fi
    """
    let helper = FileManager.default.temporaryDirectory.appendingPathComponent("living-atlas-updater-\(UUID().uuidString).sh")
    try Data(script.utf8).write(to: helper, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/sh")
    proc.arguments = [helper.path, String(currentPID), stagedApp.path, targetApp.path]
    try proc.run()
  }

  private func fetchData(from url: URL) async throws -> Data {
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
    req.setValue("LivingAtlas-Updater/1", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await session.data(for: req)
    guard let http = response as? HTTPURLResponse else { throw AppUpdateError.invalidEndpoint }
    guard (200...299).contains(http.statusCode) else { throw AppUpdateError.badStatus(http.statusCode) }
    return data
  }

  private func findAppBundle(in root: URL) throws -> URL? {
    let items = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    if let direct = items.first(where: { $0.pathExtension == "app" }) { return direct }
    for child in items where child.hasDirectoryPath {
      let nested = try FileManager.default.contentsOfDirectory(at: child, includingPropertiesForKeys: nil)
      if let found = nested.first(where: { $0.pathExtension == "app" }) { return found }
    }
    return nil
  }
}
