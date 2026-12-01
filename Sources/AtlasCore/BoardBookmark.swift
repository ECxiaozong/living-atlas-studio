import Foundation
import GRDB

public struct BoardBookmark: Sendable {
  public let entry: MapEntry
  let batch: String
  let version: String

  public static func address(_ input: String) -> URL? {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.contains(where: \.isWhitespace), let url = try? ExternalResearch.address(text),
      url.host?.isEmpty == false else { return nil }
    return url
  }

  public struct Metadata: Equatable, Sendable {
    public let title, summary: String
  }

  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 4
    config.httpShouldSetCookies = false
    return URLSession(configuration: config)
  }()

  public static func metadata(for url: URL, session: URLSession? = nil) async -> Metadata? {
    await withTaskGroup(of: Metadata?.self) { tasks in
      tasks.addTask {
        do {
          var request = URLRequest(url: url, timeoutInterval: 4)
          request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
          let (bytes, response) = try await (session ?? Self.session).bytes(for: request)
          defer { bytes.task.cancel() }
          guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            response.mimeType.map({ ["text/html", "application/xhtml+xml"].contains($0) }) != false else { return nil }
          let bytesTask = bytes.task
          return try await withTaskCancellationHandler {
            var data = Data()
            for try await byte in bytes {
              data.append(byte)
              if data.count >= 262144 || (byte == 62 && data.suffix(7).elementsEqual("</head>".utf8)) { break }
            }
            return parse(data)
          } onCancel: { bytesTask.cancel() }
        } catch { return nil }
      }
      tasks.addTask { try? await Task.sleep(for: .seconds(4)); return nil }
      defer { tasks.cancelAll() }
      return await tasks.next() ?? nil
    }
  }

  private static func parse(_ bytes: Data) -> Metadata? {
    var data = bytes
    // Foundation's HTML tidy parser otherwise defaults to Latin-1 on UTF-8 pages with a short charset tag.
    if !data.starts(with: [0xef, 0xbb, 0xbf]), String(data: data, encoding: .utf8) != nil {
      data.insert(contentsOf: [0xef, 0xbb, 0xbf], at: 0)
    }
    guard !Task.isCancelled, !data.isEmpty,
      let doc = try? XMLDocument(data: data, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]) else { return nil }
    func value(_ xpath: String, limit: Int) -> String {
      let text = (try? doc.nodes(forXPath: xpath).first?.stringValue) ?? ""
      return String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
    let title = value("//head/title", limit: 240)
    let summary = value("//head/meta[translate(@name,'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz')='description']/@content", limit: 1024)
    return title.isEmpty && summary.isEmpty ? nil : Metadata(title: title, summary: summary)
  }
}

extension AtlasStore {
  public func addBookmark(_ url: URL, at point: CGPoint) throws -> BoardBookmark {
    guard BoardBookmark.address(url.absoluteString) != nil, let host = url.host else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.请输入带主机名的http或https网页地址)
    }
    return try canvasDatabase.write { db in
      let batch = writingID()
      var meta = BoardPlacement(presentation: .stickyNote)
      meta.role = .note; meta.bookmarkURL = url; meta.pinnedByUser = true
      let entry = try Self.addManualBoardEntry(db, meta: meta, title: host, body: "", at: point,
        size: CGSize(width: 336, height: 146), label: CoreL10n.Craft.bookmark, insertion: .atPointer, batch: batch)
      guard let version = try String.fetchOne(db, sql: "SELECT current_version_id FROM content_node WHERE id=?", arguments: [entry.target]) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.条目已移除)
      }
      return BoardBookmark(entry: entry, batch: batch, version: version)
    }
  }

  /// Enrichment belongs to the original paste. A late response cannot revive an undone paste or overwrite an edit.
  public func finishBookmark(_ bookmark: BoardBookmark, metadata: BoardBookmark.Metadata) throws {
    try canvasDatabase.write { db in
      let entry = bookmark.entry
      guard try Bool.fetchOne(db, sql: """
        SELECT EXISTS(SELECT 1 FROM placement p JOIN content_node n ON n.id=p.content_id JOIN change_batch b ON b.id=?
          WHERE p.id=? AND n.current_version_id=? AND n.deleted_at IS NULL AND b.status='applied')
        """, arguments: [bookmark.batch, entry.id, bookmark.version]) == true else { return }
      let name = metadata.title.isEmpty ? entry.board?.bookmarkURL?.host ?? "" : metadata.title
      let edit = try Self.boardContentEdit(db, id: entry.target, title: name, body: metadata.summary)
      try appendCanvasOperations(db, [edit], to: bookmark.batch)
    }
  }
}
