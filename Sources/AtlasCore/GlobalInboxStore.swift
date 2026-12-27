import Darwin
import Foundation
import ImageIO

public struct GlobalInboxImage: Codable, Equatable, Sendable, Identifiable {
  public let hash: String
  public let ext: String
  public let width: Int
  public let height: Int
  public var ocr: String?
  public var id: String { hash }

  public init(hash: String, ext: String, width: Int, height: Int, ocr: String? = nil) {
    self.hash = hash
    self.ext = ext
    self.width = width
    self.height = height
    self.ocr = ocr
  }

  private enum CodingKeys: String, CodingKey { case hash, ext, width, height, ocr }

  public func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encode(hash, forKey: .hash)
    try fields.encode(ext, forKey: .ext)
    try fields.encode(width, forKey: .width)
    try fields.encode(height, forKey: .height)
    try fields.encode(ocr, forKey: .ocr)
  }
}

public struct GlobalInboxBoardTarget: Codable, Equatable, Sendable {
  public let workspaceID: String
  public let canvasID: String
  public let entryID: String
  public let boardTitle: String
  public let archivedAt: String

  private enum CodingKeys: String, CodingKey {
    case workspaceID = "workspace_id", canvasID = "canvas_id", entryID = "entry_id"
    case boardTitle = "board_title", archivedAt = "archived_at"
  }
}

public struct GlobalInboxNote: Codable, Equatable, Sendable, Identifiable {
  public let id: String
  public var title: String?
  public var body: String
  public var tags: [String]
  public var images: [GlobalInboxImage]
  public let createdAt: String
  public var updatedAt: String
  public var pinned: Bool
  public var archivedTo: GlobalInboxBoardTarget?

  private enum CodingKeys: String, CodingKey {
    case id, title, body, tags, images, pinned
    case createdAt = "created_at", updatedAt = "updated_at", archivedTo = "archived_to"
  }

  public func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encode(id, forKey: .id)
    try fields.encode(title, forKey: .title)
    try fields.encode(body, forKey: .body)
    try fields.encode(tags, forKey: .tags)
    try fields.encode(images, forKey: .images)
    try fields.encode(createdAt, forKey: .createdAt)
    try fields.encode(updatedAt, forKey: .updatedAt)
    try fields.encode(pinned, forKey: .pinned)
    try fields.encode(archivedTo, forKey: .archivedTo)
  }

  public var cardTitle: String { Self.cardTitle(title: title, body: body) }

  package var firstLine: String { title ?? Self.firstBodyLine(body) ?? CoreL10n.Inbox.photoNote }

  package static func cardTitle(title: String?, body: String) -> String {
    let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let trimmed, !trimmed.isEmpty { return trimmed }
    return firstBodyLine(body).map { String($0.prefix(42)) } ?? CoreL10n.Inbox.photoNote
  }

  private static func firstBodyLine(_ body: String) -> String? {
    body.split(whereSeparator: \.isNewline).lazy
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first { !$0.isEmpty }
  }
}

public struct GlobalInboxImageAttachment: Sendable {
  public let data: Data
  public let width: Int?
  public let height: Int?
  public let ocr: String?

  public init(data: Data, width: Int? = nil, height: Int? = nil, ocr: String? = nil) {
    self.data = data
    self.width = width
    self.height = height
    self.ocr = ocr
  }
}

public enum GlobalInboxTags {
  private static let fences = try! NSRegularExpression(pattern: #"^ {0,3}(\x60{3,}|~{3,})(.*)$"#)
  private static let code = try! NSRegularExpression(pattern: #"(?<!\x60)(\x60+)(?!\x60)[\s\S]*?(?<!\x60)\1(?!\x60)"#)
  private static let tag = try! NSRegularExpression(pattern: #"(?:^|[\s\p{Ps}\p{Pi}"'])#([\p{L}\p{M}\p{N}_/\-]+)"#)

  public static func extract(from text: String) -> [String] {
    var fence: Substring?
    let lines = text.components(separatedBy: .newlines).map { line -> String in
      let fields = line as NSString
      if let match = fences.firstMatch(in: line, range: NSRange(location: 0, length: fields.length)),
         let range = Range(match.range(at: 1), in: line) {
        let marker = line[range]
        let suffix = fields.substring(with: match.range(at: 2))
        if let active = fence {
          if marker.first == active.first, marker.count >= active.count,
             suffix.trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
          return "\u{FFFC}"
        }
        if marker.first == "~" || !suffix.utf8.contains(96) {
          fence = marker
          return "\u{FFFC}"
        }
      }
      return fence == nil ? line : "\u{FFFC}"
    }
    let visible = lines.joined(separator: "\n")
    let prose = code.stringByReplacingMatches(in: visible, range: NSRange(visible.startIndex..., in: visible), withTemplate: "\u{FFFC}")
    let found = tag.matches(in: prose, range: NSRange(prose.startIndex..., in: prose)).map {
      (prose as NSString).substring(with: $0.range(at: 1))
    }
    return merge(extracted: found, explicit: [])
  }

  public static func merge(extracted: [String], explicit: [String]) -> [String] {
    var seen = Set<String>()
    return (extracted + explicit).compactMap { value in
      let name = value.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "#" })
      guard !name.isEmpty, seen.insert(key(name)).inserted else { return nil }
      return String(name)
    }
  }

  static func key(_ tag: some StringProtocol) -> String {
    String(tag).folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
  }
}

public final class GlobalInboxStore: @unchecked Sendable {
  public static let didChange = Notification.Name("LivingAtlas.GlobalInbox.didChange")
  // Store instances targeting the same directory share the read-modify-write lock.
  private static let lock = NSLock()

  private struct Document: Codable {
    var version = 1
    var notes: [GlobalInboxNote] = []
  }

  public let directory: URL
  private var file: URL { directory.appendingPathComponent("inbox.json") }
  private var assets: URL { directory.appendingPathComponent("assets", isDirectory: true) }

  public init(directory: URL = GlobalInboxStore.defaultDirectory()) {
    self.directory = directory.standardizedFileURL.resolvingSymlinksInPath()
  }

  public static func defaultDirectory() -> URL {
    defaultDirectory(environment: ProcessInfo.processInfo.environment)
  }

  package static func defaultDirectory(environment: [String: String]) -> URL {
    if let path = environment["LIVING_ATLAS_INBOX_DIR"], !path.isEmpty {
      return URL(fileURLWithPath: path, isDirectory: true)
    }
    if let path = environment["LIVING_ATLAS_TRIAL_HOME"] ?? environment["CFFIXED_USER_HOME"], !path.isEmpty {
      return URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("Inbox", isDirectory: true)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("LivingAtlas/Inbox", isDirectory: true)
  }

  public func list(query: String? = nil, tag: String? = nil, imagesOnly: Bool = false,
                   pinnedOnly: Bool = false) throws -> [GlobalInboxNote] {
    let notes = try Self.lock.withLock { try read().notes }
    let dated = notes.map { (note: $0, date: Self.date($0.createdAt) ?? .distantPast) }
    let ordered = dated.sorted {
      if $0.note.pinned != $1.note.pinned { return $0.note.pinned }
      return $0.date > $1.date
    }.map(\.note)
    return Self.filtered(ordered, query: query, tag: tag, imagesOnly: imagesOnly, pinnedOnly: pinnedOnly)
  }

  package static func filtered(_ notes: [GlobalInboxNote], query: String?, tag: String?,
                               imagesOnly: Bool, pinnedOnly: Bool) -> [GlobalInboxNote] {
    let tokens = (query ?? "").split(whereSeparator: \.isWhitespace).map(GlobalInboxTags.key)
    let tagKey = tag.flatMap { GlobalInboxTags.merge(extracted: [], explicit: [$0]).first }.map(GlobalInboxTags.key)
    return notes.filter { note in
      guard (!imagesOnly || !note.images.isEmpty), (!pinnedOnly || note.pinned),
        tagKey.map({ key in note.tags.contains { GlobalInboxTags.key($0) == key } }) ?? true
      else { return false }
      guard !tokens.isEmpty else { return true }
      let fields = ([note.title ?? "", note.body] + note.tags + note.images.compactMap(\.ocr)).map(GlobalInboxTags.key)
      return tokens.allSatisfy { token in fields.contains { $0.contains(token) } }
    }
  }

  public func allTags() throws -> [(tag: String, count: Int)] { Self.countTags(try list()) }

  package static func countTags(_ notes: [GlobalInboxNote]) -> [(tag: String, count: Int)] {
    var counts = [String: (tag: String, count: Int)]()
    for note in notes {
      for name in GlobalInboxTags.merge(extracted: note.tags, explicit: []) {
        let key = GlobalInboxTags.key(name)
        let prior = counts[key] ?? (tag: name, count: 0)
        counts[key] = (prior.tag, prior.count + 1)
      }
    }
    return counts.sorted { lhs, rhs in
      lhs.value.count == rhs.value.count ? lhs.key < rhs.key : lhs.value.count > rhs.value.count
    }.map(\.value)
  }

  public func add(title: String? = nil, body: String = "", manualTags: [String] = [],
                  images: [GlobalInboxImageAttachment] = [], pinned: Bool = false) throws -> GlobalInboxNote {
    let title = Self.cleanedTitle(title)
    try Self.validate(title: title, body: body, hasImages: !images.isEmpty)
    return try mutate { document in
      var seen = Set<String>()
      let attachments = try images.compactMap { attachment -> GlobalInboxImage? in
        let image = try install(attachment)
        return seen.insert(image.hash).inserted ? image : nil
      }
      let now = Self.timestamp()
      let note = GlobalInboxNote(id: UUID().uuidString.lowercased(), title: title, body: body,
        tags: GlobalInboxTags.merge(extracted: GlobalInboxTags.extract(from: body), explicit: manualTags),
        images: attachments, createdAt: now, updatedAt: now, pinned: pinned, archivedTo: nil)
      document.notes.insert(note, at: 0)
      return note
    }
  }

  public func update(id: String, title: String?? = nil, body: String? = nil, manualTags: [String]? = nil,
                     pinned: Bool? = nil) throws -> GlobalInboxNote {
    try mutate { document in
      guard let index = document.notes.firstIndex(where: { $0.id == id }) else { throw Self.missingNote }
      let prior = document.notes[index]
      var note = prior
      if let title { note.title = Self.cleanedTitle(title) }
      if let body { note.body = body }
      if let pinned { note.pinned = pinned }
      if body != nil || manualTags != nil {
        let oldInline = Set(GlobalInboxTags.extract(from: prior.body).map(GlobalInboxTags.key))
        let explicit = manualTags ?? prior.tags.filter { !oldInline.contains(GlobalInboxTags.key($0)) }
        note.tags = GlobalInboxTags.merge(extracted: GlobalInboxTags.extract(from: note.body), explicit: explicit)
      }
      try Self.validate(title: note.title, body: note.body, hasImages: !note.images.isEmpty)
      if note != prior {
        note.updatedAt = Self.timestamp()
        document.notes[index] = note
      }
      return note
    }
  }

  public func updateImageOCR(noteID: String, hash: String, ocr: String?) throws -> GlobalInboxNote? {
    try mutate { document in
      guard let index = document.notes.firstIndex(where: { $0.id == noteID }),
        let image = document.notes[index].images.firstIndex(where: { $0.hash == hash }) else { return nil }
      if document.notes[index].images[image].ocr != ocr {
        document.notes[index].images[image].ocr = ocr
        document.notes[index].updatedAt = Self.timestamp()
      }
      return document.notes[index]
    }
  }

  public func delete(id: String) throws -> GlobalInboxNote? {
    try mutate { document in
      guard let index = document.notes.firstIndex(where: { $0.id == id }) else { return nil }
      // Assets stay available for undo and other notes sharing the same bytes.
      return document.notes.remove(at: index)
    }
  }

  public func restore(_ note: GlobalInboxNote) throws {
    guard note.images.allSatisfy({ assetURL(for: $0) != nil }) else { throw Self.invalidImage }
    try mutate { document in
      guard !document.notes.contains(where: { $0.id == note.id }) else { return }
      document.notes.insert(note, at: 0)
    }
  }

  public func assetURL(for image: GlobalInboxImage) -> URL? {
    guard image.hash.utf8.count == 64,
      image.hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
      ["png", "jpg", "webp", "gif"].contains(image.ext) else { return nil }
    let url = assets.appendingPathComponent(image.hash + "." + image.ext)
    let manager = FileManager.default
    guard (try? manager.destinationOfSymbolicLink(atPath: assets.path)) == nil,
      (try? manager.destinationOfSymbolicLink(atPath: url.path)) == nil else { return nil }
    return url
  }

  public func sendToBoard(noteID: String, into store: AtlasStore, regionID: String? = nil,
                          at point: CGPoint, agentBatch: String? = nil) throws -> (entry: MapEntry, note: GlobalInboxNote) {
    try mutate { document in
      guard let index = document.notes.firstIndex(where: { $0.id == noteID }) else { throw Self.missingNote }
      var note = document.notes[index]
      guard let board = try store.canvasViews().first(where: { $0.id == store.canvasID }) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.画布视图不存在)
      }
      // A retry can adopt the placement if SQLite committed before the JSON write failed.
      let entryID = Self.boardEntryID(note: note.id, workspace: store.workspaceID, canvas: board.id)
      let existing = try store.canvasDatabase.read { db in try AtlasStore.mapEntries(db).first { $0.id == entryID } }
      let entry: MapEntry
      if let existing {
        entry = existing
      } else {
        let images = try note.images.prefix(1).map { image -> (BoardImage, String?) in
          guard let url = assetURL(for: image) else { throw Self.invalidImage }
          let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
          guard atlasHash(bytes) == image.hash else { throw Self.invalidImage }
          return (try BoardImage.decode(bytes), image.ocr)
        }
        entry = try store.captureInboxCards(title: note.cardTitle, body: note.body, tags: note.tags,
          images: images, regionID: regionID, at: point, firstEntryID: entryID, agentBatch: agentBatch)[0]
        if RecallClozeParse.parse(note.body) != nil {
          _ = try? store.lockCardForRecall(placementID: entry.id)
        }
      }
      if existing == nil || note.archivedTo?.entryID != entry.id || note.archivedTo?.workspaceID != store.workspaceID {
        let date = Self.timestamp()
        note.archivedTo = .init(workspaceID: store.workspaceID, canvasID: board.id, entryID: entry.id,
          boardTitle: board.title, archivedAt: date)
        note.updatedAt = date
        document.notes[index] = note
      }
      return (entry, note)
    }
  }

  func undoPromotion(entry: String, workspace: String) throws {
    try mutate { document in
      guard let index = document.notes.firstIndex(where: {
        $0.archivedTo?.entryID == entry && $0.archivedTo?.workspaceID == workspace
      }) else { return }
      document.notes[index].archivedTo = nil
      document.notes[index].updatedAt = Self.timestamp()
    }
  }

  private static func boardEntryID(note: String, workspace: String, canvas: String) -> String {
    let identifier = "global-inbox:\(workspace):\(canvas.count):\(canvas):\(note)"
    let hex = Array(atlasHash(Data(identifier.utf8)).prefix(32))
    return [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(hex[$0]) }.joined(separator: "-")
  }

  private func read() throws -> Document {
    do {
      let result = try JSONDecoder().decode(Document.self, from: Data(contentsOf: file))
      guard result.version == 1 else { throw AtlasStoreError.invalid(CoreL10n.Inbox.unsupportedVersion) }
      return result
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return Document()
    }
  }

  private func mutate<T>(_ edit: (inout Document) throws -> T) throws -> T {
    let (result, changed) = try Self.lock.withLock {
      // Atomic publication alone cannot protect two separate CLI processes from lost updates.
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let fd = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
      guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
      defer { Darwin.close(fd) }
      guard flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
      var document = try read()
      let previous = document.notes
      let result = try edit(&document)
      guard document.notes != previous else { return (result, false) }
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      // The atomic write uses a temporary sibling and renames it over the destination.
      try encoder.encode(document).write(to: file, options: .atomic)
      return (result, true)
    }
    if changed { NotificationCenter.default.post(name: Self.didChange, object: directory) }
    return result
  }

  private func install(_ attachment: GlobalInboxImageAttachment) throws -> GlobalInboxImage {
    let data = attachment.data
    guard !data.isEmpty, data.count <= 100_000_000 else { throw Self.invalidImage }
    let source = CGImageSourceCreateWithData(data as CFData, nil)
    let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
    let image = GlobalInboxImage(hash: atlasHash(data), ext: Self.imageExtension(data),
      width: max(0, attachment.width ?? properties?[kCGImagePropertyPixelWidth] as? Int ?? 0),
      height: max(0, attachment.height ?? properties?[kCGImagePropertyPixelHeight] as? Int ?? 0), ocr: attachment.ocr)
    guard let url = assetURL(for: image) else { throw Self.invalidImage }
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    if FileManager.default.fileExists(atPath: url.path) {
      guard try Data(contentsOf: url, options: .mappedIfSafe) == data else { throw Self.invalidImage }
    } else {
      try data.write(to: url, options: .atomic)
    }
    return image
  }

  static func imageExtension(_ data: Data) -> String {
    if data.starts(with: [0xff, 0xd8, 0xff]) { return "jpg" }
    if data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8) { return "gif" }
    if data.starts(with: "RIFF".utf8), data.dropFirst(8).starts(with: "WEBP".utf8) { return "webp" }
    return "png"
  }

  private static func cleanedTitle(_ title: String?) -> String? {
    let value = title?.trimmingCharacters(in: .whitespacesAndNewlines)
    return value?.isEmpty == false ? value : nil
  }

  private static func validate(title: String?, body: String, hasImages: Bool) throws {
    guard title != nil || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasImages else {
      throw AtlasStoreError.invalid(CoreL10n.Inbox.emptyNote)
    }
  }

  private static let fractionalISO8601: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = .gmt
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  package static func date(_ value: String) -> Date? {
    fractionalISO8601.date(from: value) ?? (try? Date(value, strategy: .iso8601))
  }

  private static func timestamp() -> String { fractionalISO8601.string(from: .now) }

  private static var missingNote: AtlasStoreError { .invalid(CoreL10n.Inbox.missingNote) }
  private static var invalidImage: AtlasStoreError { .invalid(CoreL10n.Inbox.invalidImage) }
}
