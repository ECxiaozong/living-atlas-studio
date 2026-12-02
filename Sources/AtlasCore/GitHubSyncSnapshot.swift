import Foundation
import GRDB
import zlib

public struct GitHubSyncManifest: Codable, Equatable, Sendable {
  public struct DatabaseFile: Codable, Equatable, Sendable {
    public let path, sha256, gzip_sha256: String
    public let bytes, gzip_bytes: Int
  }

  public struct Asset: Codable, Equatable, Sendable {
    public let path, sha256: String
    public let bytes: Int
    public let media_type: String
    var file: PackageFile { .init(path: path, sha256: sha256, bytes: bytes, media_type: media_type) }
  }

  public struct Board: Codable, Equatable, Sendable {
    public let id, title, file: String
  }

  public let format_version: String
  public let schema_version: Int
  public let workspace_id, title, device_name, synced_at, producer_app_version: String
  public let database: DatabaseFile
  public let assets: [Asset]
  public let boards: [Board]

  static func decode(_ bytes: Data, id: String) throws -> Self {
    guard let m = try? JSONDecoder().decode(Self.self, from: bytes),
      UUID(uuidString: id)?.uuidString.lowercased() == id, id == m.workspace_id,
      m.format_version == "1.0", m.schema_version == 1, packageDate(m.synced_at) != nil, m.synced_at.hasSuffix("Z"),
      m.database.path == "workspace.sqlite.gz", m.database.bytes > 0, m.database.gzip_bytes > 0,
      safeDigest(m.database.sha256), safeDigest(m.database.gzip_sha256),
      Set(m.assets.map(\.path)).count == m.assets.count else { throw GitHubSyncError.invalidData }
    guard Set(m.boards.map(\.file)).count == m.boards.count,
      m.boards.allSatisfy({ board in
        let parts = board.file.components(separatedBy: "/")
        return parts.count == 2 && parts[0] == "boards" && parts[1].hasSuffix(".md") && !parts[1].contains("\\")
      }) else { throw GitHubSyncError.invalidData }
    for asset in m.assets { try validFile(asset.file, isDatabase: false) }
    return m
  }
}

extension GitHubSyncManifest.Board {
  init(_ board: BoardSummary, index: Int) {
    let words = board.title.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
    let slug = words.isEmpty ? "board" : String(words.prefix(60))
    self.init(id: board.id, title: board.title, file: "boards/" + String(format: "%02d", index + 1) + "-" + slug + ".md")
  }
}

enum GitHubGzip {
  static func compress(_ data: Data) throws -> Data {
    var result = Data()
    try transform(data, compress: true) { result.append(contentsOf: $0) }
    return result
  }

  static func decompress(_ data: Data, limit: Int = Int.max) throws -> Data {
    var result = Data()
    try transform(data, compress: false, limit: limit) { result.append(contentsOf: $0) }
    return result
  }

  static func transform(_ data: Data, compress: Bool, limit: Int = Int.max,
                        emit: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
    var stream = z_stream()
    let size = Int32(MemoryLayout<z_stream>.size)
    let status = compress
      ? deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, size)
      : inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, size)
    guard status == Z_OK else { throw GitHubSyncError.invalidData }
    defer { if compress { deflateEnd(&stream) } else { inflateEnd(&stream) } }
    try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
      let start = input.bindMemory(to: UInt8.self).baseAddress
      var offset = 0
      var output = [UInt8](repeating: 0, count: 64 * 1024)
      while true {
        try Task.checkCancellation()
        if stream.avail_in == 0 {
          let length = min(data.count - offset, 1 << 30)
          stream.next_in = UnsafeMutablePointer(mutating: start?.advanced(by: offset))
          stream.avail_in = UInt32(length)
          offset += length
        }
        let result = try output.withUnsafeMutableBufferPointer { buffer in
          stream.next_out = buffer.baseAddress
          stream.avail_out = UInt32(buffer.count)
          let rc = compress ? deflate(&stream, offset == data.count ? Z_FINISH : Z_NO_FLUSH) : inflate(&stream, Z_NO_FLUSH)
          guard rc == Z_OK || rc == Z_STREAM_END, stream.total_out <= UInt(limit) else { throw GitHubSyncError.invalidData }
          try emit(.init(start: buffer.baseAddress, count: buffer.count - Int(stream.avail_out)))
          return rc
        }
        if result == Z_STREAM_END {
          guard offset == data.count, stream.avail_in == 0 else { throw GitHubSyncError.invalidData }
          return
        }
      }
    }
  }
}

struct GitHubLocalSnapshot {
  let url: URL
  let gzipURL: URL
  let digest: String
  let bytes: Int
  let title: String
  let assets: [GitHubSyncManifest.Asset]
  let changeCount: Int

  /// The immutable backup can be inspected after the remote comparison without borrowing the live queue.
  func boardInventory() throws -> [GitHubSyncManifest.Board] {
    var config = Configuration()
    config.readonly = true
    config.prepareDatabase { db in
      db.add(function: DatabaseFunction("atlas_canvas_id", argumentCount: 0) { _ in CanvasScope.id })
    }
    let snapshot = try DatabaseQueue(path: url.path, configuration: config)
    return try snapshot.read { db in
      try AtlasStore.allBoardSummaries(db).enumerated().map { .init($0.element, index: $0.offset) }
    }
  }

  init(store: AtlasStore, folder: URL) throws {
    url = folder.appendingPathComponent("workspace.sqlite")
    store.recoveryLock.lock()
    defer { store.recoveryLock.unlock() }
    changeCount = store.database.inDatabase { $0.totalChangesCount }
    let snapshot = try cleanDatabaseSnapshot(of: store.database, at: url)
    (title, assets) = try snapshot.read { db in
      let title = try String.fetchOne(db, sql: "SELECT title FROM workspace WHERE singleton=1") ?? ""
      return (title, try assetsInDatabase(db).map {
        .init(path: $0.path, sha256: $0.sha256, bytes: $0.bytes, media_type: $0.media_type!)
      })
    }
    try snapshot.close()
    let file = try verifiedFile(url)
    digest = file.sha256
    bytes = file.bytes
    gzipURL = folder.appendingPathComponent("workspace.sqlite.gz")
    guard FileManager.default.createFile(atPath: gzipURL.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    let handle = try FileHandle(forWritingTo: gzipURL)
    defer { try? handle.close() }
    try GitHubGzip.transform(Data(contentsOf: url, options: .mappedIfSafe), compress: true) {
      try handle.write(contentsOf: Data(buffer: $0))
    }
  }
}

func syncAssetURL(_ asset: GitHubSyncManifest.Asset, in root: URL) throws -> URL {
  let url = root.resolvingSymlinksInPath().appendingPathComponent(asset.path).standardizedFileURL
  guard url.resolvingSymlinksInPath().path == url.path,
    url.deletingLastPathComponent().resolvingSymlinksInPath().path == url.deletingLastPathComponent().path
  else { throw AtlasStoreError.invalid(CoreL10n.Errors.附件路径包含链接(asset.path)) }
  return url
}
