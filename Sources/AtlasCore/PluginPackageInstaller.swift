import Foundation

/// Reads release archives into a private staging area. Only the validated plugin is published.
public struct PluginPackageInstaller: Sendable {
  static let maxPackageBytes = 50 * 1024 * 1024
  private let session: URLSession

  public init(session: URLSession = .shared) { self.session = session }

  @discardableResult
  public func installFromZip(_ zipURL: URL, into pluginsDir: URL, expectedSHA256: String? = nil) throws -> LocalPlugin {
    guard zipURL.isFileURL else { throw AtlasStoreError.invalid(CoreL10n.Plugins.packageFile) }
    let info = try zipURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard info.isRegularFile == true else { throw AtlasStoreError.invalid(CoreL10n.Plugins.packageFile) }
    guard let size = info.fileSize, size <= Self.maxPackageBytes else { throw AtlasStoreError.invalid(CoreL10n.Plugins.packageLimit) }
    let handle = try FileHandle(forReadingFrom: zipURL)
    defer { try? handle.close() }
    let data = try handle.read(upToCount: Self.maxPackageBytes + 1) ?? Data()
    return try installArchive(data, into: pluginsDir, digest: expectedSHA256, listing: nil)
  }

  private func installArchive(_ data: Data, into pluginsDir: URL, digest: String?,
                              listing: PluginMarketplaceRegistry.Item?) throws -> LocalPlugin {
    // The digest and the ZIP reader see exactly the same bytes, even if the source is replaced.
    guard data.count <= Self.maxPackageBytes else { throw AtlasStoreError.invalid(CoreL10n.Plugins.packageLimit) }
    if let digest, atlasHash(data) != digest.lowercased() {
      throw AtlasStoreError.invalid(CoreL10n.Plugins.packageDigest)
    }
    let work = try Self.stagingDirectory()
    defer { try? FileManager.default.removeItem(at: work) }
    let archive = work.appendingPathComponent("release.zip")
    try data.write(to: archive)
    let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
    let fs = FileManager.default
    try fs.createDirectory(at: unpacked, withIntermediateDirectories: false)
    try Self.extract(archive, to: unpacked)
    var folder = unpacked
    if !fs.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) {
      let roots = try fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        .filter { $0.lastPathComponent != "__MACOSX" }
      guard roots.count == 1 else { throw AtlasStoreError.invalid(CoreL10n.Plugins.packageRoot) }
      folder = roots[0]
    }
    try WidgetPluginDoctor.diagnose(at: folder, expectedID: listing?.id).requireHealthy()
    if let listing {
      let manifest = try JSONDecoder().decode(LocalPluginManifest.self,
        from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
      guard manifest.version == listing.version else { throw AtlasStoreError.invalid(CoreL10n.Plugins.packageVersion) }
    }
    return try LocalPluginRegistry.installFromFolder(folder, link: false, in: pluginsDir)
  }

  private static func stagingDirectory() throws -> URL {
    let fs = FileManager.default
    let url = fs.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fs.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return url
  }

  private static func extract(_ archive: URL, to folder: URL) throws {
    let fs = FileManager.default
    let root = folder.resolvingSymlinksInPath().standardizedFileURL
    func checkPath(_ url: URL) throws {
      guard url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root.path + "/") else {
        throw AtlasStoreError.invalid(CoreL10n.Plugins.packagePath)
      }
    }
    var count = 0
    var remaining = 200 * 1024 * 1024
    try ProjectZIP(url: archive).visit { member in
      count += 1
      guard count <= 8192, member.size <= remaining else { throw AtlasStoreError.invalid(CoreL10n.Plugins.expandedLimit) }
      remaining -= member.size
      let url = root.appendingPathComponent(member.path, isDirectory: member.directory)
      try checkPath(url)
      let parent = member.directory ? url : url.deletingLastPathComponent()
      try fs.createDirectory(at: parent, withIntermediateDirectories: true)
      if !member.directory {
        // Exclusive creation also rejects aliases on case-insensitive volumes.
        try Data().write(to: url, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: url)
        do {
          try member.stream { try output.write(contentsOf: $0) }
          try output.close()
        } catch {
          try? output.close()
          throw error
        }
        if member.executable { try fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) }
      }
    }
    var walkError: Error?
    guard let walk = fs.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], errorHandler: { _, error in
      walkError = error
      return false
    }) else { throw AtlasStoreError.invalid(CoreL10n.Plugins.packagePath) }
    for case let url as URL in walk {
      try checkPath(url)
      guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
        throw AtlasStoreError.invalid(CoreL10n.Plugins.packagePath)
      }
    }
    if let walkError { throw walkError }
  }

  @discardableResult
  public func installFromURL(_ url: URL, expectedSHA256: String? = nil, into pluginsDir: URL,
                             verifying: @Sendable () async -> Void = {}) async throws -> LocalPlugin {
    try await installRemote(url, digest: expectedSHA256, into: pluginsDir, listing: nil, verifying: verifying)
  }

  func installRemote(_ url: URL, digest: String?, into pluginsDir: URL, listing: PluginMarketplaceRegistry.Item?,
                     verifying: @Sendable () async -> Void = {}) async throws -> LocalPlugin {
    let data = try await PluginHTTPS.fetch(url, limit: Self.maxPackageBytes, session: session)
    await verifying()
    try Task.checkCancellation()
    return try installArchive(data, into: pluginsDir, digest: digest, listing: listing)
  }
}

/// A task delegate checks each redirect before allowing URLSession to follow it.
enum PluginHTTPS {
  static func allowed(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
  }

  private final class Redirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
      completionHandler(request.url.map(PluginHTTPS.allowed) == true ? request : nil)
    }
  }

  static func fetch(_ url: URL, limit: Int, session: URLSession) async throws -> Data {
    guard allowed(url) else { throw AtlasStoreError.invalid(CoreL10n.Plugins.httpsRequired) }
    let config = session.configuration
    config.timeoutIntervalForRequest = 20
    config.timeoutIntervalForResource = 90
    config.httpShouldSetCookies = false
    let transport = URLSession(configuration: config)
    defer { transport.invalidateAndCancel() }
    let (bytes, response) = try await transport.bytes(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20), delegate: Redirects())
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
      http.url.map(allowed) == true else { throw AtlasStoreError.invalid(CoreL10n.Plugins.downloadFailed) }
    guard response.expectedContentLength <= limit else { throw AtlasStoreError.invalid(CoreL10n.Plugins.transferLimit) }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { throw AtlasStoreError.invalid(CoreL10n.Plugins.transferLimit) }
      data.append(byte)
    }
    return data
  }
}
