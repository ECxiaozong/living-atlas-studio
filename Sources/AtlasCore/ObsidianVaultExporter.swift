import AtlasIPC
import Darwin
import Foundation
import GRDB
import UniformTypeIdentifiers

public struct ObsidianVaultExportOptions: Equatable, Sendable {
  public enum Scope: Equatable, Sendable { case currentBoard, entireWorkspace }
  public var scope: Scope
  public var splitCardNotes, includeReviewCallouts: Bool

  public init(scope: Scope = .entireWorkspace, splitCardNotes: Bool = true, includeReviewCallouts: Bool = true) {
    self.scope = scope
    self.splitCardNotes = splitCardNotes
    self.includeReviewCallouts = includeReviewCallouts
  }
}

public struct ObsidianVaultExportReport: Equatable, Sendable {
  public let destination: URL
  public let boardCount, cardNoteCount, assetCount: Int
  public let indexFile: URL
}

public enum ObsidianVaultExporter {
  /// Renders the placement as its Cards/*.md note in a whole-workspace vault.
  public static func exportCardNote(store: AtlasStore, cardID: String, includeReviews: Bool = true) throws -> String {
    try store.database.read { db in
      guard let canvasID = try String.fetchOne(db, sql: "SELECT view_id FROM placement WHERE id=?", arguments: [cardID]),
        canvasID != "reading" else { throw AtlasStoreError.boardCardNotFound }
      let vault = try VaultContents(db, canvasID: canvasID, options: .init(includeReviewCallouts: includeReviews), onlyCardID: cardID)
      guard let note = vault.notes.values.first else { throw AtlasStoreError.boardCardNotFound }
      return note
    }
  }

  public static func export(store: AtlasStore, to destination: URL, options: ObsidianVaultExportOptions = .init()) throws -> ObsidianVaultExportReport {
    try export(store: store, to: destination, options: options, publish: { try $0() })
  }

  static func export(store: AtlasStore, to destination: URL, options: ObsidianVaultExportOptions,
                     publish: (() throws -> Void) throws -> Void) throws -> ObsidianVaultExportReport {
    let fm = FileManager.default
    let root = store.directory.resolvingSymlinksInPath()
    let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    let dest = parent.appendingPathComponent(destination.lastPathComponent).standardizedFileURL
    var relation = FileManager.URLRelationship.other
    try fm.getRelationship(&relation, ofDirectoryAt: root, toItemAt: parent)
    guard destination.isFileURL, relation == .other, !dest.pathComponents.starts(with: root.pathComponents),
      (try? fm.destinationOfSymbolicLink(atPath: dest.path)) == nil else {
      throw AtlasStoreError.invalid(CoreL10n.Vault.destination)
    }
    if fm.fileExists(atPath: dest.path) {
      guard try dest.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
        try fm.contentsOfDirectory(atPath: dest.path).isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Vault.destination) }
    }

    let vault = try store.database.read { db in
      let canvasID = try options.scope == .currentBoard && store.canvasID == "atlas" ? AtlasStore.activeCanvasID(db) : store.canvasID
      return try VaultContents(db, canvasID: canvasID, options: options)
    }
    return try withTemporarySibling(dest) { stage in
      for (path, body) in vault.notes {
        let file = stage.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: file, atomically: false, encoding: .utf8)
      }
      if !vault.assets.isEmpty {
        let folder = stage.appendingPathComponent("assets")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        for asset in vault.assets.values {
          try copyAsset(asset.file, from: root, to: folder.appendingPathComponent(asset.name))
        }
      }
      // A single rename accepts a new or empty directory. The kernel rejects a non-empty
      // directory (including one populated after the initial check), a file, or a symlink.
      try publish {
        guard Darwin.rename(stage.path, dest.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
      }
      return .init(destination: dest, boardCount: vault.boards.count, cardNoteCount: vault.cardNoteCount,
                   assetCount: vault.assets.count, indexFile: dest.appendingPathComponent("README.md"))
    }
  }

  private static func copyAsset(_ file: PackageFile, from root: URL, to destination: URL) throws {
    // Open each component relative to its pinned parent. No component can be swapped for a symlink.
    let parts = file.path.split(separator: "/")
    var fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    defer { close(fd) }
    for (index, part) in parts.enumerated() {
      let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (index == parts.count - 1 ? O_NONBLOCK : O_DIRECTORY)
      let next = openat(fd, String(part), flags)
      guard next >= 0 else { throw AtlasStoreError.invalid(CoreL10n.Errors.缺失附件(file.path)) }
      close(fd)
      fd = next
    }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.不是普通文件(file.path))
    }
    let output = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    guard output >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    defer { close(output) }
    guard fcopyfile(fd, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    _ = try verifiedFile(destination, expected: file)
  }
}

private struct VaultContents {
  typealias Copy = CoreL10n.Vault
  var notes: [String: String] = [:]
  var boards: [String] = []
  var assets: [String: (file: PackageFile, name: String)] = [:]
  var cardNoteCount = 0
  private var cardStems = Set<String>()
  private let onlyCardID: String?
  private let lockedRecallIDs: Set<String>

  init(_ db: Database, canvasID: String, options: ObsidianVaultExportOptions, onlyCardID: String? = nil) throws {
    self.onlyCardID = onlyCardID
    self.lockedRecallIDs = Set(try AtlasStore.recallDeck(db, liveOnly: false).map(\.id))
    let marks = try options.includeReviewCallouts ? AtlasStore.boardReviewMarks(db).filter {
      !$0.resolved && (onlyCardID == nil || $0.targetID == onlyCardID)
    } : []
    let reviews = Dictionary(grouping: marks, by: \.targetID)
    for canvas in try AtlasStore.canvasViews(db) where options.scope == .entireWorkspace || canvas.id == canvasID {
      try CanvasScope.$id.withValue(canvas.id) {
        try addCanvas(canvas, db: db, reviews: reviews, split: options.splitCardNotes)
      }
      // Earlier canvases reserve board numbers and disambiguated card filenames.
      if onlyCardID != nil && canvas.id == canvasID { return }
    }
    guard onlyCardID == nil else { return }
    let title = try String.fetchOne(db, sql: "SELECT title FROM workspace WHERE singleton=1") ?? CoreL10n.Titles.未命名图谱
    notes["README.md"] = try ["---", "title: " + writingJSON(title), "exported_at: " + writingJSON(writingDate()),
      "source: living-atlas", "---", "", "# " + title, "", Copy.counts(boards.count, cardNoteCount, assets.count),
      "", boards.joined(separator: "\n"), ""].joined(separator: "\n")
  }

  private static func slug(_ title: String) -> String {
    let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
    // Leave room for the suffix on filesystems with a 255-byte component limit.
    return words.isEmpty ? "note" : String(words.unicodeScalars.prefix(40))
  }

  private static func wiki(_ path: String, _ title: String) -> String {
    let alias = title.components(separatedBy: .newlines).joined(separator: " ")
      .replacingOccurrences(of: "|", with: "｜").replacingOccurrences(of: "[", with: "［").replacingOccurrences(of: "]", with: "］")
    return "[[\(path)|\(alias)]]"
  }

  private mutating func cardStem(_ entry: MapEntry, title: String) -> String {
    let identifier = UUID(uuidString: entry.id)?.uuidString.lowercased() ?? atlasHash(Data(entry.id.utf8))
    let base = Self.slug(title) + "-" + identifier.prefix(10)
    var candidate = base
    var suffix = 1
    while !cardStems.insert(candidate).inserted {
      suffix += 1
      candidate = "\(base)-\(suffix)"
    }
    return candidate
  }

  private struct Card {
    let entry: MapEntry
    let title, body, path: String
    let updated: String?
    var recallLocked: Bool = false
    var links: [String] = []
    var wiki: String { VaultContents.wiki(path, title) }
    var tags: [String] { (entry.board?.tags ?? entry.statusTags).map(\.displayName) }
    var linkList: [String] { Set(links).sorted().map { "- " + $0 } }

    func note(boardTitle: String, boardLink: String, region: CanvasRegion?, callouts: [String]) throws -> String {
      var fields = try ["---", "id: " + writingJSON(entry.id), "title: " + writingJSON(title),
        "board: " + writingJSON(boardTitle), "region: " + writingJSON(region?.title),
        "status: " + writingJSON(entry.statusTags.map(\.displayName)), "tags: " + writingJSON(tags)]
      if recallLocked { fields.append("recall_locked: true") }
      fields.append(try "updated_at: " + writingJSON(updated))
      fields.append("---")
      var note = [fields.joined(separator: "\n"), "# " + title, boardLink, body] + callouts
      if !links.isEmpty { note += ["## " + Copy.links, linkList.joined(separator: "\n")] }
      return note.joined(separator: "\n\n") + "\n"
    }
  }

  private mutating func readCards(_ db: Database, map: AtlasMap, contentByTarget: [String: BoardCard],
                                  split: Bool) throws -> [Card] {
    let metadata = try Row.fetchAll(db, sql: """
      SELECT p.id, coalesce(draft.saved_at, v.created_at, dv.created_at, t.created_at, n.created_at) AS updated, dv.id AS document_version,
        CASE WHEN d.kind='pdf' THEN dv.original_asset_sha256 END AS pdf
      FROM placement p LEFT JOIN inquiry_turn t ON t.id=p.turn_id
      LEFT JOIN content_node n ON n.id=coalesce(p.content_id,t.answer_node_id)
      LEFT JOIN content_version v ON v.id=n.current_version_id LEFT JOIN document d ON d.id=p.document_id
      LEFT JOIN document_version dv ON dv.id=coalesce(json_extract(p.reader_state_json,'$.pdf_page.version'),d.current_version_id)
      LEFT JOIN draft ON json_type(p.reader_state_json,'$.presentation') IS NULL
        AND (draft.content_id=p.content_id OR draft.document_id=p.document_id)
      WHERE p.view_id=atlas_canvas_id()
      """)
    let byID = Dictionary(uniqueKeysWithValues: metadata.map { ($0["id"] as String, $0) })
    var versionImages: [String: [String: String]] = [:]
    var cards: [String: Card] = [:]
    for entry in map.entries {
      let content = contentByTarget[entry.target]
      let title = content.flatMap { $0.title.isEmpty ? nil : $0.title } ?? CoreL10n.Titles.未命名内容
      let path = "Cards/" + cardStem(entry, title: title)
      if let onlyCardID, entry.id != onlyCardID {
        cards[entry.id] = .init(entry: entry, title: title, body: "", path: path, updated: nil)
        continue
      }
      let text = content?.body ?? ""
      let version: String? = entry.board?.versionID ?? byID[entry.id]?["document_version"]
      if let version, text.contains("!["), versionImages[version] == nil {
        versionImages[version] = try AtlasStore.writingImageLinks(db, version: version)
      }
      let aliases = version.flatMap { versionImages[$0] } ?? [:]
      var body = try rewriteAssets(text.isEmpty ? content?.ocr ?? "" : text, aliases: aliases, db: db)
      if entry.board?.role == .diagram, !body.contains("```") { body = "```mermaid\n" + body + "\n```" }
      let mediaFile = entry.board?.media?.source.wholeMatch(of: #/(?:\./)?assets/([0-9a-f]{2})/([0-9a-f]{64})/#)
      let mediaHash = mediaFile.flatMap { $0.2.hasPrefix($0.1) ? String($0.2) : nil }
      let pdf: String? = byID[entry.id]?["pdf"]
      for hash in [entry.board?.imageAsset, mediaHash, entry.board?.media?.posterAssetHash, entry.page?.sourceSHA256 ?? pdf].compactMap({ $0 }) {
        let name = try assetName(hash, db: db)
        if !body.contains("assets/" + name) { body = "![[assets/\(name)]]\n\n" + body }
      }
      let isLocked = lockedRecallIDs.contains(CanvasScope.id + ":" + entry.id)
      cards[entry.id] = .init(entry: entry, title: title, body: body, path: path, updated: byID[entry.id]?["updated"], recallLocked: isLocked)
    }
    let defaults = Dictionary(map.entries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
    for edge in map.edges {
      guard let (from, to) = edge.entrances(defaults: defaults), let source = cards[from.id], let target = cards[to.id] else { continue }
      cards[from.id]?.links.append(split ? target.wiki : target.title)
      if !edge.directed { cards[to.id]?.links.append(split ? source.wiki : source.title) }
    }
    return Array(cards.values)
  }

  private mutating func addCanvas(_ canvas: AtlasCanvasView, db: Database, reviews: [String: [BoardReviewMark]], split: Bool) throws {
    let scene = try AtlasStore.boardSnapshotScene(db, fullText: true)
    let cards = try readCards(db, map: scene.map, contentByTarget: scene.cards, split: split)
    let summaries = try AtlasStore.boardSummaries(db)
    var groups = summaries.map { (id: Optional($0.id), title: $0.title, regions: Set($0.regions.map(\.id))) }
    let regionOwners = Dictionary(summaries.flatMap { board in board.regions.map { ($0.id, board.id) } },
                                  uniquingKeysWith: { first, _ in first })
    let byBoard = Dictionary(grouping: cards) { card in
      card.entry.board?.boardID ?? card.entry.regionID.flatMap { regionOwners[$0] }
    }
    // Keep free-standing cards and groups together under their canvas title.
    let looseRegions = Set(scene.groups.map(\.id)).subtracting(regionOwners.keys)
    if byBoard[nil] != nil || !looseRegions.isEmpty {
      groups.append((nil, canvas.title, looseRegions))
    }
    let regions = scene.groups.sorted { ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id) }
    for group in groups {
      let members = byBoard[group.id, default: []].sorted {
        ($0.entry.y, $0.entry.x, $0.entry.id) < ($1.entry.y, $1.entry.x, $1.entry.id)
      }
      let grouped = Dictionary(grouping: members, by: { $0.entry.regionID })
      let boardTitle = group.title.isEmpty ? canvas.title : group.title
      let sections = regions.filter { group.regions.contains($0.id) || grouped[$0.id] != nil }
      try renderBoard(title: boardTitle, regions: sections, grouped: grouped, reviews: reviews, split: split)
    }
  }

  private mutating func renderBoard(title boardTitle: String, regions: [CanvasRegion], grouped: [String?: [Card]],
                                    reviews: [String: [BoardReviewMark]], split: Bool) throws {
    let path = "Boards/" + String(format: "%02d", boards.count + 1) + "-" + Self.slug(boardTitle)
    let boardLink = Self.wiki(path, boardTitle)
    boards.append("- " + boardLink)
    if let onlyCardID {
      for (regionID, cards) in grouped {
        guard let card = cards.first(where: { $0.entry.id == onlyCardID }) else { continue }
        notes[card.path + ".md"] = try card.note(boardTitle: boardTitle, boardLink: boardLink,
          region: regions.first { $0.id == regionID }, callouts: Self.callouts(reviews[card.entry.id] ?? []))
        break
      }
      return
    }
    var overview = ["# " + boardTitle]
    func section(_ region: CanvasRegion?, cards: [Card]) throws {
      if let region {
        overview.append("## " + region.title)
        overview += Self.callouts(reviews[region.id] ?? [])
      } else if !cards.isEmpty { overview.append("## " + CoreL10n.Status.未分组) }
      for card in cards {
        let suffix = card.tags.map { " [\($0)]" }.joined()
        let callouts = Self.callouts(reviews[card.entry.id] ?? [])
        overview += ["### " + (split ? card.wiki : card.title) + suffix, card.body] + callouts
        if !split, !card.links.isEmpty { overview += ["#### " + Copy.links, card.linkList.joined(separator: "\n")] }
        if split {
          notes[card.path + ".md"] = try card.note(boardTitle: boardTitle, boardLink: boardLink, region: region, callouts: callouts)
          cardNoteCount += 1
        }
      }
    }
    for region in regions { try section(region, cards: grouped[region.id] ?? []) }
    try section(nil, cards: grouped[nil] ?? [])
    notes[path + ".md"] = overview.joined(separator: "\n\n") + "\n"
  }

  private static func callouts(_ marks: [BoardReviewMark]) -> [String] {
    marks.map { mark in
      let kind = mark.kind == .question ? "question" : "warning"
      let note = mark.note.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
      return "> [!\(kind)] \(mark.kind.label)\n" + note
    }
  }

  private mutating func assetName(_ hash: String, db: Database) throws -> String {
    if let asset = assets[hash] { return asset.name }
    guard safeDigest(hash), let row = try Row.fetchOne(db, sql: """
      SELECT relative_path, byte_count, media_type FROM asset WHERE sha256=? AND status='ready'
      """, arguments: [hash]) else { throw AtlasStoreError.invalid(CoreL10n.Errors.缺失附件(hash)) }
    let mime: String = row["media_type"]
    let file = PackageFile(path: row["relative_path"], sha256: hash, bytes: row["byte_count"], media_type: mime)
    try validFile(file, isDatabase: false)
    let type = mime.components(separatedBy: ";")[0].lowercased()
    let ext: String
    switch type {
    case "image/png": ext = "png"
    case "image/jpeg", "image/jpg": ext = "jpg"
    case "image/webp": ext = "webp"
    case "image/gif": ext = "gif"
    case "image/svg+xml": ext = "svg"
    case "application/pdf": ext = "pdf"
    default: ext = UTType(mimeType: type)?.preferredFilenameExtension ?? "bin"
    }
    let name = "\(hash).\(ext)"
    assets[hash] = (file, name)
    return name
  }

  private mutating func rewriteAssets(_ text: String, aliases: [String: String], db: Database) throws -> String {
    guard !aliases.isEmpty || text.contains("atlas-image:") || text.contains("assets/") else { return text }
    var fence: Substring?
    return try text.components(separatedBy: "\n").map { line in
      let trimmed = line.drop(while: { $0 == " " })
      if let first = trimmed.first, first == "`" || first == "~" {
        let run = trimmed.prefix(while: { $0 == first })
        if let open = fence {
          if open.first == first, run.count >= open.count, trimmed.dropFirst(run.count).allSatisfy(\.isWhitespace) { fence = nil }
          return line
        }
        if run.count >= 3 { fence = run; return line }
      }
      guard fence == nil else { return line }
      var output = ""
      var start = line.startIndex
      for code in line.matches(of: #/(`+).*?\1(?!`)/#) {
        output += try rewriteInlineAssets(String(line[start..<code.range.lowerBound]), aliases: aliases, db: db)
        output += code.output.0
        start = code.range.upperBound
      }
      return try output + rewriteInlineAssets(String(line[start...]), aliases: aliases, db: db)
    }.joined(separator: "\n")
  }

  private mutating func rewriteInlineAssets(_ markdown: String, aliases: [String: String], db: Database) throws -> String {
    // Imported Markdown can refer to a registered asset by its original filename.
    let text = aliases.isEmpty ? markdown : markdown.replacing(BoardMarkdownMedia.image) { image in
      guard let ref = image.2 ?? image.3, let hash = aliases[String(ref)] else { return String(image.0) }
      return image.0[..<ref.startIndex] + "atlas-image:" + hash + image.0[ref.endIndex...]
    }
    let pattern = #/(?:atlas-image:(?://)?|(?:\.\.?/)?assets/([0-9a-f]{2})/)([0-9a-f]{64})(?![\w./-])/#
    var output = ""
    var start = text.startIndex
    for match in text.matches(of: pattern) {
      let hash = String(match.2)
      let preceding = text[..<match.range.lowerBound].last
      guard preceding.map({ !$0.isLetter && !$0.isNumber && !"._/:-".contains($0) }) ?? true,
        match.1.map({ hash.hasPrefix($0) }) ?? true else { continue }
      output += text[start..<match.range.lowerBound]
      let name = try assetName(hash, db: db)
      if output.hasSuffix("(") || output.hasSuffix("(<") { output += "../assets/" + name }
      else if output.hasSuffix("[[") { output += "assets/" + name }
      else { output += "![[assets/\(name)]]" }
      start = match.range.upperBound
    }
    return output + text[start...]
  }
}
