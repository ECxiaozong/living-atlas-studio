import Foundation

public struct BoardTourStop: Identifiable, Codable, Equatable, Sendable {
  public enum TargetKind: Codable, Equatable, Sendable {
    case region(key: String)
    case card(id: String)
    case viewport(x: Double, y: Double, width: Double, height: Double)

    public init(viewport: CGRect) {
      self = .viewport(x: viewport.minX, y: viewport.minY, width: viewport.width, height: viewport.height)
    }

    public func bounds(regions: [String: CanvasRegion], cardFrame: (String) -> CGRect?) -> CGRect? {
      let frame: CGRect?
      switch self {
      case .region(let key): frame = regions[key]?.frame
      case .card(let id): frame = cardFrame(id)
      case .viewport(let x, let y, let width, let height):
        guard width > 0, height > 0 else { return nil }
        frame = CGRect(x: x, y: y, width: width, height: height)
      }
      guard let frame, !frame.isEmpty, frame.minX.isFinite, frame.minY.isFinite,
        frame.maxX.isFinite, frame.maxY.isFinite else { return nil }
      return frame
    }
  }

  public let id: String
  public var title: String
  public var speakerNote: String
  public var fixedZoom: Double?
  public var curtainSummary: String?
  public var curtain: Bool
  public let targetKind: TargetKind

  public init(id: String = UUID().uuidString, title: String, speakerNote: String = "", targetKind: TargetKind, curtain: Bool = false) {
    self.curtain = curtain
    self.id = id
    self.title = title
    self.speakerNote = speakerNote
    self.targetKind = targetKind
  }

  private enum CodingKeys: String, CodingKey { case id, title, speakerNote, targetKind, curtain, regionID, fixedZoom, curtainSummary }

  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    let legacy = try fields.decodeIfPresent(String.self, forKey: .regionID)
    let target = try fields.decodeIfPresent(TargetKind.self, forKey: .targetKind) ?? legacy.map { .region(key: $0) }
    guard let target else { throw DecodingError.keyNotFound(CodingKeys.targetKind,
      .init(codingPath: decoder.codingPath, debugDescription: "Missing tour target")) }
    self.init(id: try fields.decodeIfPresent(String.self, forKey: .id) ?? legacy.map { "region." + $0 } ?? UUID().uuidString,
      title: try fields.decodeIfPresent(String.self, forKey: .title) ?? legacy ?? "",
      speakerNote: try fields.decodeIfPresent(String.self, forKey: .speakerNote) ?? "",
      targetKind: target, curtain: try fields.decodeIfPresent(Bool.self, forKey: .curtain) ?? false)
    fixedZoom = try fields.decodeIfPresent(Double.self, forKey: .fixedZoom)
    curtainSummary = try fields.decodeIfPresent(String.self, forKey: .curtainSummary)
  }

  public func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encodeIfPresent(fixedZoom, forKey: .fixedZoom)
    try fields.encodeIfPresent(curtainSummary, forKey: .curtainSummary)
    try fields.encode(id, forKey: .id)
    try fields.encode(title, forKey: .title)
    try fields.encode(speakerNote, forKey: .speakerNote)
    try fields.encode(targetKind, forKey: .targetKind)
    if curtain { try fields.encode(true, forKey: .curtain) }
  }

  public static func widescreen(around rect: CGRect, padding: CGFloat = 32) -> CGRect {
    let width = max(rect.width + padding * 2, (rect.height + padding * 2) * 16 / 9)
    let height = width * 9 / 16
    return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
  }
}

public struct BoardTourRoute: Codable, Equatable, Sendable {
  public var stops: [BoardTourStop]
  public var spotlight: Bool

  public init(stops: [BoardTourStop], spotlight: Bool = false) {
    self.stops = stops
    self.spotlight = spotlight
  }

  private enum CodingKeys: String, CodingKey { case stops, spotlight }

  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    stops = try fields.decode([BoardTourStop].self, forKey: .stops)
    spotlight = try fields.decodeIfPresent(Bool.self, forKey: .spotlight) ?? false
  }

  public func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encode(stops, forKey: .stops)
    if spotlight { try fields.encode(true, forKey: .spotlight) }
  }

  public static func byRegion(_ regions: [CanvasRegion], entries: [MapEntry], title: (MapEntry) -> String) -> Self {
    let roots = regions.filter { $0.parentID == nil }.sorted {
      ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id)
    }
    if !roots.isEmpty {
      return .init(stops: roots.map { .init(id: "region." + $0.id, title: $0.title, targetKind: .region(key: $0.id)) })
    }
    let topLevel = entries.filter { $0.board?.parent == nil && $0.regionID == nil }
      .sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }
    return .init(stops: topLevel.map { .init(id: "card." + $0.id, title: title($0), targetKind: .card(id: $0.id)) })
  }
}

extension AtlasStore {
  var boardTourKey: String { "board.tour.v1." + canvasID }

  public func boardTourRoute() throws -> BoardTourRoute? {
    try readViewState(BoardTourRoute?.self, key: boardTourKey) ?? nil
  }

  // A null value resets the override and lets the board generate fresh stops on its next tour.
  public func saveBoardTourRoute(_ route: BoardTourRoute?) throws {
    try saveViewState(route, key: boardTourKey)
  }
}
