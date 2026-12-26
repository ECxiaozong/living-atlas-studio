import AppKit

public enum BoardPresentation: String, Codable, Sendable {
  case blackboardImage = "blackboard_image", blackboardText = "blackboard_text"
  case standard, compactNode = "compact_node", stickyNote = "sticky_note", imageCard = "image_card"
}

public struct BoardTag: Codable, Equatable, Hashable, Sendable {
  public enum Color: String, CaseIterable, Codable, Sendable {
    case terracotta, sage, ochre, slate, plum
  }
  public var name: String
  public var color: Color
  public init(_ name: String, _ color: Color) { self.name = name; self.color = color }

  public var displayName: String {
    switch name {
    case "核心机制": CoreL10n.Titles.coreMechanic
    case "待定": CoreL10n.Titles.pending
    case "未定稿": CoreL10n.ActionBrief.draftTag
    case "待确认": CoreL10n.Status.待确认
    case "已定稿": CoreL10n.Titles.approved
    case "风险": CoreL10n.Titles.risk
    case "核心": CoreL10n.Tag.core
    case "砍项": CoreL10n.Tag.cut
    case "去重": CoreL10n.Tag.dedup
    case "边界": CoreL10n.Tag.boundary
    case "知识锁": CoreL10n.Tag.knowledge
    case "联动": CoreL10n.Tag.combo
    case "进阶": CoreL10n.Tag.advanced
    case "已确认": CoreL10n.Tag.confirmed
    case "P0": CoreL10n.Tag.priority
    default: name
    }
  }

  public static let statuses = [
    Self("待定", .ochre), Self("已定稿", .sage), Self("风险", .terracotta),
    Self("核心", .slate), Self("砍项", .plum),
  ]
  public var isStatus: Bool { Self.statuses.contains { $0.name == name } || Self.lifecycleGroup.contains(name) }

  /// Mutually exclusive decision-lifecycle tags (a card can only hold one at a time).
  public static let pendingStatuses: Set<String> = ["待定", "未定稿", "待确认"]
  public static let finalizedStatuses: Set<String> = ["已定稿", "已确认"]
  public static let lifecycleGroup = pendingStatuses.union(finalizedStatuses).union(["砍项"])
  public var isLifecycleStatus: Bool { Self.lifecycleGroup.contains(name) }

  /// Applies a tag while keeping lifecycle statuses mutually exclusive (`待定` ↔ `已定稿` ↔ `砍项`)
  /// and letting additive tags (`核心`, `风险`, etc.) coexist.
  public static func applying(_ tag: BoardTag, to existing: [BoardTag]) -> [BoardTag] {
    if tag.isLifecycleStatus {
      var inserted = false
      var next: [BoardTag] = []
      for item in existing {
        if item.name == tag.name || item.isLifecycleStatus {
          if !inserted { next.append(tag); inserted = true }
        } else {
          next.append(item)
        }
      }
      if !inserted { next.append(tag) }
      return next
    }
    if existing.contains(where: { $0.name == tag.name }) { return existing }
    return existing + [tag]
  }

  static func normalized(_ tags: [BoardTag]) -> [BoardTag] {
    tags.reduce([]) { applying($1, to: $0) }
  }

  private static let englishStatuses = [
    CoreL10n.Titles.pendingName(language: "en").lowercased(): "待定",
    CoreL10n.Titles.approvedName(language: "en").lowercased(): "已定稿",
    CoreL10n.Titles.riskName(language: "en").lowercased(): "风险",
    CoreL10n.Tag.cutName(language: "en").lowercased(): "砍项",
  ]

  /// Parses a standalone table cell like `[已定稿]` or `待定` into a semantic status pill tag.
  public static func statusPill(forCell raw: String) -> BoardTag? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("[") && text.hasSuffix("]") && text.count >= 2 {
      text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    } else if text.hasPrefix("【") && text.hasSuffix("】") && text.count >= 2 {
      text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    }
    let name = englishStatuses[text.lowercased()] ?? text
    switch name {
    case "已定稿": return Self("已定稿", .sage)
    case "已确认": return Self("已确认", .sage)
    case "待定", "未定稿", "待确认": return Self(name, .ochre)
    case "风险": return Self("风险", .terracotta)
    case "核心", "P0": return Self(name, .slate)
    case "砍项", "已砍项": return Self(name, .plum)
    default: return nil
    }
  }

  public static let presets = [
    Self("核心机制", .slate), Self("P0", .terracotta),
  ] + statuses + [
    Self("去重", .terracotta),
    Self("边界", .terracotta),
    Self("知识锁", .plum),
    Self("联动", .sage),
    Self("进阶", .plum),
    Self("已确认", .sage),

  ]
}

public struct BoardAnchor: Codable, Equatable, Sendable {
  public var heading: String
  public var line: Int
  public var quote: String
  public var page: Int? = nil
}

/// Additive placement metadata. Other reader-state keys belong to their existing readers.
public struct BoardPlacement: Codable, Equatable, Sendable {
  public var materialRole: BlackboardMaterialRole?
  public var problemGroupID: String?
  public var inkHex: String?
  public var lectureSize: Double?
  public var presentation: BoardPresentation
  public var tags: [BoardTag] = []
  public var parent: String?
  public var sourceKey: String?
  public var documentID: String?
  public var versionID: String?
  public var anchor: BoardAnchor?
  public var synthesisMeta: BoardSynthesisMeta?
  public var journalDate: String?
  public var pdfExcerptSource: PDFExcerptSource?
  public var bookmarkURL: URL?
  public var imageAsset: String?
  public var media: BoardMediaDescriptor?
  public var pinnedByUser = false
  var layoutPinOnly: Bool?

  mutating func pinLayout() {
    if !pinnedByUser { layoutPinOnly = true }
    pinnedByUser = true
  }
  public var boardID: String?
  public var role: BoardNode.Role?
  public var moduleKey: String?
  public var aspect: Double?

  public init(presentation: BoardPresentation) { self.presentation = presentation }

  enum CodingKeys: String, CodingKey {
    case materialRole = "material_role", problemGroupID = "problem_group_id"
    case synthesisMeta, pdfExcerptSource, journalDate
    case inkHex, lectureSize, presentation, tags, anchor, role, aspect, bookmarkURL, media
    case parent = "board_parent", sourceKey = "source_key", documentID = "source_doc_id"
    case versionID = "source_version_id", imageAsset = "image_asset", pinnedByUser = "pinned_by_user"
    case boardID = "board_id", moduleKey = "board_module"
    case layoutPinOnly = "layout_pin_only"
    case heading = "source_heading"
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    materialRole = try c.decodeIfPresent(BlackboardMaterialRole.self, forKey: .materialRole)
    problemGroupID = try c.decodeIfPresent(String.self, forKey: .problemGroupID)
    inkHex = try c.decodeIfPresent(String.self, forKey: .inkHex)
    lectureSize = try c.decodeIfPresent(Double.self, forKey: .lectureSize)
    presentation = try c.decode(BoardPresentation.self, forKey: .presentation)
    tags = BoardTag.normalized(try c.decodeIfPresent([BoardTag].self, forKey: .tags) ?? [])
    parent = try c.decodeIfPresent(String.self, forKey: .parent)
    sourceKey = try c.decodeIfPresent(String.self, forKey: .sourceKey)
    documentID = try c.decodeIfPresent(String.self, forKey: .documentID)
    versionID = try c.decodeIfPresent(String.self, forKey: .versionID)
    synthesisMeta = try c.decodeIfPresent(BoardSynthesisMeta.self, forKey: .synthesisMeta)
    journalDate = try c.decodeIfPresent(String.self, forKey: .journalDate)
    pdfExcerptSource = try c.decodeIfPresent(PDFExcerptSource.self, forKey: .pdfExcerptSource)
    anchor = try c.decodeIfPresent(BoardAnchor.self, forKey: .anchor)
    imageAsset = try c.decodeIfPresent(String.self, forKey: .imageAsset)
    pinnedByUser = try c.decodeIfPresent(Bool.self, forKey: .pinnedByUser) ?? false
    layoutPinOnly = try c.decodeIfPresent(Bool.self, forKey: .layoutPinOnly)
    boardID = try c.decodeIfPresent(String.self, forKey: .boardID)
    role = try c.decodeIfPresent(BoardNode.Role.self, forKey: .role)
    moduleKey = try c.decodeIfPresent(String.self, forKey: .moduleKey)
    bookmarkURL = try c.decodeIfPresent(URL.self, forKey: .bookmarkURL)
    aspect = try c.decodeIfPresent(Double.self, forKey: .aspect)
    media = try c.decodeIfPresent(BoardMediaDescriptor.self, forKey: .media)
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encodeIfPresent(materialRole, forKey: .materialRole)
    try c.encodeIfPresent(problemGroupID, forKey: .problemGroupID)
    try c.encodeIfPresent(inkHex, forKey: .inkHex)
    try c.encodeIfPresent(lectureSize, forKey: .lectureSize)
    try c.encode(presentation, forKey: .presentation)
    try c.encode(BoardTag.normalized(tags), forKey: .tags)
    try c.encodeIfPresent(parent, forKey: .parent)
    try c.encodeIfPresent(sourceKey, forKey: .sourceKey)
    try c.encodeIfPresent(documentID, forKey: .documentID)
    try c.encodeIfPresent(versionID, forKey: .versionID)
    try c.encodeIfPresent(synthesisMeta, forKey: .synthesisMeta)
    try c.encodeIfPresent(journalDate, forKey: .journalDate)
    try c.encodeIfPresent(pdfExcerptSource, forKey: .pdfExcerptSource)
    try c.encodeIfPresent(anchor, forKey: .anchor)
    try c.encodeIfPresent(anchor?.heading, forKey: .heading)
    try c.encodeIfPresent(imageAsset, forKey: .imageAsset)
    try c.encode(pinnedByUser, forKey: .pinnedByUser)
    try c.encodeIfPresent(layoutPinOnly, forKey: .layoutPinOnly)
    try c.encodeIfPresent(boardID, forKey: .boardID)
    try c.encodeIfPresent(role, forKey: .role)
    try c.encodeIfPresent(moduleKey, forKey: .moduleKey)
    try c.encodeIfPresent(bookmarkURL, forKey: .bookmarkURL)
    try c.encodeIfPresent(aspect, forKey: .aspect)
    try c.encodeIfPresent(media, forKey: .media)
  }
}

extension BoardReadingText {
  func size(for role: BoardNode.Role, tags: [BoardTag], narrative: Bool = false) -> CGSize {
    let note = role == .note
    let plainTitle = BoardInlineMarkdown.plainText(title)
    let plainSummary = BoardInlineMarkdown.plainText(summary)
    let short = plainTitle.count <= 13 && plainSummary.isEmpty
    let width: CGFloat = narrative ? 392 : note ? (plainTitle.count + plainSummary.count <= 24 ? 268 : 296) : (short ? 256 : 292)
    let titleFont = NSFont.systemFont(ofSize: role == .module ? 16.5 : 14.5, weight: role == .module ? .bold : .semibold)
    let badgeWidth = tags.prefix(2).reduce(CGFloat.zero) { total, tag in
      total + (tag.displayName as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10.5)]).width + 17
    }
    let stackedTags = tags.count > 2
    func textHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
      guard !text.isEmpty else { return 0 }
      return ceil((text as NSString).boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height)
    }
    let titleHeight = textHeight(plainTitle, font: titleFont, width: width - 34 - (stackedTags ? 0 : badgeWidth))
    let font = NSFont.systemFont(ofSize: note ? 13 : (narrative ? 13.5 : 12.5))
    let bodyHeight = textHeight(plainSummary, font: font, width: width - 36)
    let tagHeight: CGFloat = stackedTags ? ceil(CGFloat(tags.count) / 3) * 20 : 0
    let height = 28 + titleHeight + bodyHeight * 1.24 + tagHeight
    return CGSize(width: width, height: max(note ? 96 : (short ? 58 : 68), ceil(height)) + (hasWidget ? 30 : 0))
  }
}

public struct BoardNode: Codable, Equatable, Sendable {
  public enum Role: String, Codable, Sendable {
    case module, outline, table, note, image, diagram, media
    var isFigure: Bool { self == .diagram || self == .table || self == .image || self == .media }
    public var presentation: BoardPresentation {
      switch self {
      case .module, .outline: .compactNode
      case .note: .stickyNote
      case .image: .imageCard
      case .table, .diagram, .media: .standard
      }
    }
    public var size: CGSize {
      switch self {
      case .module, .outline: CGSize(width: 254, height: 58)
      case .note: CGSize(width: 254, height: 136)
      case .image: CGSize(width: 300, height: 220)
      case .table, .diagram, .media: CGSize(width: 420, height: 260)
      }
    }
  }

  public var preferredSize: CGSize {
    switch role {
    case .module, .outline, .note:
      return BoardReadingText(title: title, body: body).size(for: role, tags: tags, narrative: isNarrative)
    case .table:
      let table = BoardTable(body)
      return CGSize(width: table.width, height: table.height)
    case .diagram: return CGSize(width: 500, height: 250)
    case .media: return media?.preferredSize ?? role.size
    default:
      return role.size
    }
  }

  public var isNarrative: Bool {
    Self.isNarrative(anchor: anchor, body: BoardWidgetDescriptor.extract(from: body).displayMarkdown, role: role)
  }
  public static func isNarrative(anchor: BoardAnchor?, body: String, role: Role?) -> Bool {
    (role == .module || role == .outline) && !body.isEmpty && anchor?.quote.hasPrefix("#") == true
  }

  public var key: String
  public var parent: String?
  public var role: Role
  public var title: String
  public var body: String
  public var tags: [BoardTag]
  public var anchor: BoardAnchor
  public var imageReference: String?
  public var media: BoardMediaDescriptor? { role == .media ? BoardMediaDescriptor.parse(body) : nil }
}

public struct BoardRelation: Codable, Equatable, Sendable {
  public let from: String
  public let to: String
  public let type: MapRelation
  public let explanation: String
  public var key: String { from + "|" + type.rawValue + "|" + to }
}

public struct BoardStructure: Codable, Equatable, Sendable {
  public var nodes: [BoardNode]
  public var relations: [BoardRelation]
  
  /// Check shape, evidence, and image aliases before a model proposal is eligible for layout.
  public func validated(against source: BoardSource) throws -> Self {
    guard !nodes.isEmpty, nodes.count <= 1_200, relations.count <= 300 else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.画板需包含1至1200个条目)
    }
    let lines = source.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    var byKey: [String: BoardNode] = [:]
    for node in nodes {
      guard !node.key.isEmpty, node.key.utf8.count <= 240, !node.key.contains("|"),
        byKey[node.key] == nil, !node.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        node.title.count <= 240, node.body.utf8.count <= 1_048_576,
        node.tags.count <= 12, Set(node.tags.map(\.name)).count == node.tags.count,
        node.tags.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 40 }),
        lines.indices.contains(node.anchor.line), !node.anchor.quote.isEmpty,
        lines[node.anchor.line].contains(node.anchor.quote),
        node.anchor.page == source.pages[node.anchor.line],
        node.anchor.heading.count <= 400,
        (node.role == .image ? node.imageReference.flatMap { source.images[$0] } != nil : node.imageReference == nil),
        node.role != .media || node.media != nil
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.画板条目) }
      guard (node.parent == nil) == (node.role == .module) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.画板条目需要归入分组)
      }
      byKey[node.key] = node
    }
    for node in nodes {
      var parent = node.parent
      var visited: Set<String> = [node.key]
      while let id = parent {
        guard visited.count <= 32, visited.insert(id).inserted, let ancestor = byKey[id] else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.画板父条目缺失)
        }
        parent = ancestor.parent
      }
    }
    var keys = Set<String>()
    for relation in relations {
      guard relation.from != relation.to, byKey[relation.from] != nil, byKey[relation.to] != nil,
        keys.insert(relation.key).inserted,
        !relation.explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        relation.explanation.count <= 800 else { throw AtlasStoreError.invalid(CoreL10n.Errors.画板关系无效) }
    }
    var structure = self
    for index in structure.nodes.indices { structure.nodes[index].tags = BoardTag.normalized(nodes[index].tags) }
    return structure
  }

  public static func decodeModel(_ data: Data, source: BoardSource) throws -> Self {
    guard data.count <= 2_000_000,
      let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      Set(object.keys) == ["nodes", "relations"],
      let nodes = object["nodes"] as? [[String: Any]],
      let relations = object["relations"] as? [[String: Any]],
      nodes.allSatisfy({ node in
        Set(node.keys).isSubset(of: ["key", "parent", "role", "title", "body", "tags", "anchor", "imageReference"])
          && (node["anchor"] as? [String: Any]).map { Set($0.keys).isSubset(of: ["heading", "line", "quote", "page"]) } == true
          && (node["tags"] as? [[String: Any]]).map { $0.allSatisfy { Set($0.keys) == ["name", "color"] } } == true
      }),
      relations.allSatisfy({ Set($0.keys) == ["from", "to", "type", "explanation"] })
    else { throw AtlasStoreError.invalid(CoreL10n.Errors.模型返回了无效的画板结构) }
    return try JSONDecoder().decode(Self.self, from: data).validated(against: source)
  }
}

public struct BoardSource: Equatable, Sendable {
  public let id, version, title, body: String
  public var images: [String: String] = [:]
  /// Maps a source line to its zero-based PDF page, when the source is a PDF.
  public var pages: [Int: Int] = [:]
  public var isOCR = false

  public init(id: String, version: String, title: String, body: String, images: [String: String] = [:],
              pages: [Int: Int] = [:], isOCR: Bool = false) {
    self.id = id; self.version = version; self.title = title; self.body = body
    self.images = images; self.pages = pages; self.isOCR = isOCR
  }
}


/// A pipe table's dimensions and cells are shared by placement and the native preview.
public struct BoardTable: Sendable {
  public static let rowHeight: CGFloat = 24
  public static let chromeHeight: CGFloat = 62
  public let rows: [[String]]

  public init(_ markdown: String) {
    rows = markdown.split(separator: "\n").enumerated().compactMap { index, line in
      guard index != 1 else { return nil }
      let protected = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "\u{1f}")
      var cells = Self.splitCells(protected)
      if cells.first == "" { cells.removeFirst() }
      if cells.last == "" { cells.removeLast() }
      return cells.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1f}", with: "|") }
    }
  }

  private static func splitCells(_ line: String) -> [Substring] {
    guard line.contains("[[") else { return line.split(separator: "|", omittingEmptySubsequences: false) }
    var remaining = line[...], cells: [Substring] = []
    while let divider = BoardInlineMarkdown.firstSeparator(in: remaining, matching: "|") {
      cells.append(remaining[..<divider])
      remaining = remaining[remaining.index(after: divider)...]
    }
    cells.append(remaining)
    return cells
  }

  public var columns: Int { max(1, rows.map(\.count).max() ?? 1) }
  public var width: CGFloat { max(460, CGFloat(columns) * 118 + 24) }

  /// Distributes table width proportionally by visual column text density so short ID/status columns
  /// stay compact on one line while long description columns gain breathing room.
  public func columnWidths(for contentWidth: CGFloat) -> [CGFloat] {
    let count = columns
    guard count > 1 else { return [max(1, contentWidth)] }
    let total = max(CGFloat(count) * 44, contentWidth)
    var rawWeights = Array(repeating: CGFloat(4), count: count)
    for (rowIdx, row) in rows.enumerated() {
      for col in 0..<min(count, row.count) {
        let len = Self.visualLength(row[col])
        let weighted = rowIdx == 0 ? max(len * 1.05, 4) : len
        if weighted > rawWeights[col] { rawWeights[col] = weighted }
      }
    }
    let softened: [CGFloat] = rawWeights.map { CGFloat(pow(Double(min(max($0, 4), 72)), 0.72)) }
    let minCol = min(max(68, total * 0.085), total / CGFloat(count))
    let sum = max(1, softened.reduce(0, +))
    var widths = softened.map { max(minCol, total * ($0 / sum)) }
    let allocated = widths.reduce(0, +)
    if allocated > 0 && abs(allocated - total) > 0.5 {
      let scale = total / allocated
      widths = widths.map { $0 * scale }
    }
    return widths
  }

  private static func visualLength(_ cell: String) -> CGFloat {
    let cleaned = cell
      .replacingOccurrences(of: "**", with: "")
      .replacingOccurrences(of: "`", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    var length: CGFloat = 0
    for scalar in cleaned.unicodeScalars {
      length += scalar.isASCII ? 0.55 : 1.0
    }
    return length
  }

  public func heights(at width: CGFloat) -> [CGFloat] {
    let colWidths = columnWidths(for: max(1, width - 24))
    return rows.enumerated().map { index, row in
      let font = NSFont.systemFont(ofSize: 12, weight: index == 0 ? .semibold : .regular)
      return row.enumerated().reduce(Self.rowHeight) { height, pair in
        let (col, cell) = pair
        let space = max(24, (col < colWidths.count ? colWidths[col] : 100) - 16)
        let box = (cell as NSString).boundingRect(with: CGSize(width: space, height: .greatestFiniteMagnitude),
          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return max(height, ceil(box.height) + (index == 0 ? 12 : 14))
      }
    }
  }
  public var height: CGFloat { Self.chromeHeight + heights(at: width).reduce(0, +) }
}
