import Foundation

public enum GitHubSyncError: LocalizedError, Equatable {
  case invalidConfig, invalidData, offline, remoteWorkspaceMissing, incompleteTree, busy, localChanged
  case missingAsset(String), http(Int)

  public var errorDescription: String? {
    let copy = CoreL10n.GitHubSync.self
    switch self {
    case .invalidConfig: return copy.invalidConfig
    case .invalidData: return copy.invalidData
    case .offline: return copy.offline
    case .remoteWorkspaceMissing: return copy.remoteMissing
    case .incompleteTree: return copy.incompleteTree
    case .localChanged: return copy.localChanged
    case .busy: return copy.busy
    case .missingAsset(let path): return copy.missingAsset(path)
    case .http(401), .http(403): return copy.permission
    case .http(404): return copy.notFound
    case .http(409): return copy.refConflict
    case .http(422): return copy.rejected
    case .http(let code): return copy.http(code)
    }
  }
}

public struct GitHubConnectionInfo: Sendable {
  public let username, repoFullName, defaultBranch: String
  public let isPrivate, isEmpty: Bool
  public let htmlURL: URL
}

public struct GitHubRemoteWorkspaceSummary: Identifiable, Sendable {
  public let id, title, deviceName, syncedAt: String
  public let assetCount, boardCount: Int
}

public struct GitHubSyncCommit: Identifiable, Sendable {
  public var id: String { sha }
  public let sha, message, author, date: String
  public let htmlURL: URL
}

struct GitHubHead {
  let commit, tree: String
  let files: [String: String]
}

private struct GitObject: Decodable { let sha: String }
private struct GitRef: Decodable { let object: GitObject }
private struct GitCommit: Decodable { let tree: GitObject }
private struct GitTree: Decodable {
  struct Entry: Decodable { let type, path, sha: String }
  let tree: [Entry]
  let truncated: Bool
}
private struct GitBlob: Decodable { let content, encoding: String }
private struct GitUser: Decodable { let login: String }
private struct GitRepo: Decodable {
  let full_name, default_branch: String
  let html_url: URL
  let owner: GitUser
  let isPrivate: Bool
  enum CodingKeys: String, CodingKey { case full_name, default_branch, html_url, owner, isPrivate = "private" }

  func info(user: String, empty: Bool) -> GitHubConnectionInfo {
    .init(username: user, repoFullName: full_name, defaultBranch: default_branch,
      isPrivate: isPrivate, isEmpty: empty, htmlURL: html_url)
  }
}
private struct ListedCommit: Decodable {
  struct Detail: Decodable {
    struct Author: Decodable { let name, date: String }
    let message: String
    let author: Author
  }
  let sha: String
  let html_url: URL
  let commit: Detail
}

private final class GitHubRequestPolicy: NSObject, URLSessionDataDelegate {
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                  completionHandler: @escaping (CachedURLResponse?) -> Void) {
    completionHandler(nil)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

struct GitHubAPI {
  let session: URLSession
  let base: URL
  let token: String
  let repo: String
  let branch: String

  init(engine: GitHubSyncEngine, config: GitHubSyncConfig, token: String) throws {
    guard let key = config.repositoryKey, config.validBranch else { throw GitHubSyncError.invalidConfig }
    guard !token.isEmpty, !token.contains(where: \.isWhitespace) else { throw GitHubSyncError.http(401) }
    session = engine.session
    base = engine.apiBaseURL
    repo = "repos/" + key
    branch = config.branch
    self.token = token
  }

  private func request<T: Decodable>(_ path: String, _ method: String = "GET", body: [String: Any]? = nil,
                                     query: [URLQueryItem] = []) async throws -> T {
    var url = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
    if !query.isEmpty { url.queryItems = query }
    var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData)
    request.httpMethod = method
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
    request.setValue("LivingAtlas-GitHubSync/1.0", forHTTPHeaderField: "User-Agent")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let data: Data
    let response: URLResponse
    do { (data, response) = try await session.data(for: request, delegate: GitHubRequestPolicy()) }
    catch let error as URLError {
      if error.code == .cancelled { throw CancellationError() }
      throw GitHubSyncError.offline
    }
    guard let status = (response as? HTTPURLResponse)?.statusCode else { throw GitHubSyncError.invalidData }
    guard (200..<300).contains(status) else { throw GitHubSyncError.http(status) }
    guard let result = try? JSONDecoder().decode(T.self, from: data) else { throw GitHubSyncError.invalidData }
    return result
  }

  private func reference(_ name: String) async throws -> String? {
    do {
      let ref: GitRef = try await request(repo + "/git/ref/heads/" + name)
      return ref.object.sha
    } catch GitHubSyncError.http(404) { return nil }
      catch GitHubSyncError.http(409) { return nil }
  }

  func verify() async throws -> GitHubConnectionInfo {
    let user: GitUser = try await request("user")
    let repository: GitRepo = try await request(repo)
    return try await repository.info(user: user.login, empty: reference(repository.default_branch) == nil)
  }

  func create(name: String, description: String) async throws -> GitHubConnectionInfo {
    guard GitHubSyncConfig.safeSegment(name) else { throw GitHubSyncError.invalidConfig }
    let repository: GitRepo = try await request("user/repos", "POST",
      body: ["name": name, "description": description, "private": true, "auto_init": true])
    return repository.info(user: repository.owner.login, empty: false)
  }

  func head() async throws -> GitHubHead? {
    guard let sha = try await reference(branch) else {
      let _: GitRepo = try await request(repo) // Distinguish an inaccessible repository from a missing branch.
      return nil
    }
    let commit: GitCommit = try await request(repo + "/git/commits/" + sha)
    return try await .init(commit: sha, tree: commit.tree.sha, files: files(in: commit.tree.sha))
  }

  private func files(in root: String) async throws -> [String: String] {
    let trees = repo + "/git/trees/"
    let recursive: GitTree = try await request(trees + root, query: [.init(name: "recursive", value: "1")])
    var files = [String: String]()
    if !recursive.truncated {
      for entry in recursive.tree where entry.type == "blob" { files[entry.path] = entry.sha }
      return files
    }

    // A truncated recursive response can omit assets and manifests. Walk complete subtrees before diffing.
    var pending = [(prefix: "", sha: root)]
    while let item = pending.popLast() {
      let tree: GitTree = try await request(trees + item.sha)
      guard !tree.truncated else { throw GitHubSyncError.incompleteTree }
      for entry in tree.tree {
        let path = item.prefix + entry.path
        if entry.type == "tree" { pending.append((path + "/", entry.sha)) }
        else if entry.type == "blob" { files[path] = entry.sha }
      }
    }
    return files
  }

  func bootstrap() async throws -> GitHubHead {
    let message = CoreL10n.GitHubSync.readme
    let repository: GitRepo = try await request(repo)
    if branch != repository.default_branch, let sha = try await reference(repository.default_branch) {
      let _: GitRef = try await request(repo + "/git/refs", "POST", body: ["ref": "refs/heads/" + branch, "sha": sha])
    } else {
      struct Created: Decodable {}
      let _: Created = try await request(repo + "/contents/README.md", "PUT", body: [
        "branch": branch, "message": message, "content": Data(("# Living Atlas\n\n" + message + "\n").utf8).base64EncodedString()])
    }
    guard let head = try await head() else { throw GitHubSyncError.http(409) }
    return head
  }

  func blob(_ path: String, at head: GitHubHead) async throws -> Data {
    guard let sha = head.files[path] else { throw GitHubSyncError.missingAsset(path) }
    let blob: GitBlob = try await request(repo + "/git/blobs/" + sha)
    guard blob.encoding == "base64",
      let data = Data(base64Encoded: blob.content.filter { !$0.isWhitespace }) else { throw GitHubSyncError.invalidData }
    return data
  }

  func manifest(id: String, at head: GitHubHead) async throws -> GitHubSyncManifest? {
    let path = "workspaces/\(id)/sync-manifest.json"
    guard head.files[path] != nil else { return nil }
    return try await GitHubSyncManifest.decode(blob(path, at: head), id: id)
  }

  func upload(_ data: Data) async throws -> String {
    let blob: GitObject = try await request(repo + "/git/blobs", "POST", body: [
      "encoding": "base64", "content": data.base64EncodedString()])
    return blob.sha
  }

  func publish(_ changes: [[String: Any]], from head: GitHubHead, message: String) async throws -> String {
    let tree: GitObject = try await request(repo + "/git/trees", "POST", body: ["base_tree": head.tree, "tree": changes])
    let commit: GitObject = try await request(repo + "/git/commits", "POST", body: [
      "tree": tree.sha, "parents": [head.commit], "message": message])
    let _: GitRef = try await request(repo + "/git/refs/heads/" + branch, "PATCH", body: ["sha": commit.sha, "force": false])
    return commit.sha
  }

  func commits(limit: Int) async throws -> [GitHubSyncCommit] {
    do {
      let entries: [ListedCommit] = try await request(repo + "/commits", query: [
        .init(name: "sha", value: branch), .init(name: "per_page", value: String(min(100, max(1, limit))))])
      return entries.map { .init(sha: $0.sha, message: $0.commit.message, author: $0.commit.author.name,
                                  date: $0.commit.author.date, htmlURL: $0.html_url) }
    } catch GitHubSyncError.http(409) { return [] }
      catch GitHubSyncError.http(404) {
        if try await head() == nil { return [] }
        throw GitHubSyncError.http(404)
      }
  }
}
