import Foundation
import Security

public protocol GitHubTokenStore: Sendable {
  func readToken() throws -> String?
  func writeToken(_ token: String?) throws
}

public struct KeychainGitHubTokenStore: GitHubTokenStore {
  public init() {}

  private var account: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "LivingAtlas.GitHubSync.Token",
     kSecAttrAccount as String: "default"]
  }

  public func readToken() throws -> String? {
    var query = account
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data,
          let token = String(data: data, encoding: .utf8) else { throw ServiceError.keychain(status) }
    return token
  }

  public func writeToken(_ token: String?) throws {
    guard let token, !token.isEmpty else {
      let status = SecItemDelete(account as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw ServiceError.keychain(status) }
      return
    }
    let value = [kSecValueData as String: Data(token.utf8)]
    var status = SecItemUpdate(account as CFDictionary, value as CFDictionary)
    if status == errSecItemNotFound {
      var item = account.merging(value) { _, new in new }
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw ServiceError.keychain(status) }
  }
}

public struct GitHubSyncConfig: Codable, Equatable, Sendable {
  public var repository: String
  public var branch: String
  public var exportMarkdownBoards: Bool
  public var autoSyncEnabled: Bool
  public var autoSyncIntervalMinutes: Int {
    didSet { autoSyncIntervalMinutes = Self.clamp(autoSyncIntervalMinutes) }
  }

  private static func clamp(_ minutes: Int) -> Int { min(120, max(2, minutes)) }

  public init(repository: String = "", branch: String = "main", exportMarkdownBoards: Bool = true,
              autoSyncEnabled: Bool = false, autoSyncIntervalMinutes: Int = 10) {
    self.repository = repository
    self.branch = branch
    self.exportMarkdownBoards = exportMarkdownBoards
    self.autoSyncEnabled = autoSyncEnabled
    self.autoSyncIntervalMinutes = Self.clamp(autoSyncIntervalMinutes)
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(repository: c.decode(String.self, forKey: .repository),
      branch: c.decode(String.self, forKey: .branch),
      exportMarkdownBoards: c.decode(Bool.self, forKey: .exportMarkdownBoards),
      autoSyncEnabled: c.decode(Bool.self, forKey: .autoSyncEnabled),
      autoSyncIntervalMinutes: c.decode(Int.self, forKey: .autoSyncIntervalMinutes))
  }

  static func safeSegment(_ value: String) -> Bool {
    value != "." && value != ".." && value.wholeMatch(of: #/[A-Za-z0-9_.-]+/#) != nil
  }

  public var normalizedRepository: (owner: String, repo: String)? {
    var path = repository.trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in ["https://github.com/", "git@github.com:"] where path.hasPrefix(prefix) {
      path.removeFirst(prefix.count)
      break
    }
    if path.hasSuffix(".git") { path.removeLast(4) }
    let parts = path.components(separatedBy: "/")
    guard parts.count == 2, parts.allSatisfy(Self.safeSegment) else { return nil }
    return (parts[0], parts[1])
  }

  public var validBranch: Bool {
    let forbidden = CharacterSet(charactersIn: " ~^:?*[\\").union(.controlCharacters)
    return branch != "@" && !branch.hasPrefix("-") && !branch.hasSuffix(".") &&
      !branch.contains("..") && !branch.contains("@{") && branch.rangeOfCharacter(from: forbidden) == nil &&
      branch.components(separatedBy: "/").allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".lock") }
  }

  var repositoryKey: String? { normalizedRepository.map { "\($0.owner)/\($0.repo)".lowercased() } }

  public static func load(from defaults: UserDefaults = .standard) -> Self {
    defaults.data(forKey: "githubSync.config.v1").flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
  }

  public func save(to defaults: UserDefaults = .standard) {
    defaults.set(try? JSONEncoder().encode(self), forKey: "githubSync.config.v1")
  }
}

public struct GitHubWorkspaceSyncCursor: Codable, Equatable, Sendable {
  public let repository, branch, lastCommitSHA, lastLocalDBSHA256, lastRemoteDBSHA256, lastSyncedAt, lastDeviceName: String

  public static func load(workspaceID: String, from defaults: UserDefaults = .standard) -> Self? {
    defaults.data(forKey: "githubSync.cursor.\(workspaceID)").flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
  }

  public func save(workspaceID: String, to defaults: UserDefaults = .standard) {
    defaults.set(try? JSONEncoder().encode(self), forKey: "githubSync.cursor.\(workspaceID)")
  }

  public static func clear(workspaceID: String, from defaults: UserDefaults = .standard) {
    defaults.removeObject(forKey: "githubSync.cursor.\(workspaceID)")
  }
}
