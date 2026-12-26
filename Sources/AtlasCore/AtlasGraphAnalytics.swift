import Accelerate
import Foundation
import GRDB
import NaturalLanguage

public struct AtlasGraphNode: Identifiable, Equatable, Sendable {
  public var id: String { canvasID + ":" + cardID }
  public let canvasID, canvasTitle, cardID, target, title: String
  public let regionID, regionTitle: String?
  public fileprivate(set) var degree = 0
  public var isOrphan: Bool { degree == 0 }
  public let isRecallDue: Bool
  public fileprivate(set) var clusterIndex = 0
  public let tags: [String]
  public let pdfDocumentID: String?
}

public struct AtlasGraphEdge: Identifiable, Equatable, Sendable {
  public let id, fromID, toID: String
  public let isCrossBoard, isWikiLink: Bool
  public let label: String?
}

public struct AtlasBridgePair: Identifiable, Equatable, Sendable {
  public var id: String { left.id + "|" + right.id }
  public let left, right: AtlasGraphNode
  public let sharedSignals: [String]
  public let graphDistance: Int?
  public let score: Double
  public let semanticSimilarity: Double?

  public init(
    left: AtlasGraphNode,
    right: AtlasGraphNode,
    sharedSignals: [String],
    graphDistance: Int?,
    score: Double,
    semanticSimilarity: Double? = nil
  ) {
    self.left = left
    self.right = right
    self.sharedSignals = sharedSignals
    self.graphDistance = graphDistance
    self.score = score
    self.semanticSimilarity = semanticSimilarity
  }
}

public struct AtlasGraphSnapshot: Equatable, Sendable {
  public let nodes: [AtlasGraphNode]
  public let edges: [AtlasGraphEdge]
  public let hubs, orphans: [AtlasGraphNode]
  public let bridgePairs: [AtlasBridgePair]
}

extension AtlasStore {
  public func atlasGraphSnapshot(
    asOf now: Date = .now,
    semanticEmbeddings: [String: [Float]]? = nil
  ) throws -> AtlasGraphSnapshot {
    let graph = try database.read { db in
      let due = Set(try Self.dueLocks(db, now).map(\.id))
      let index = try BoardGraph(db, collectAtlas: true)
      var entries: [MapEntry] = [], regions: [String: String] = [:]
      for board in try Self.canvasViews(db) {
        try Task.checkCancellation()
        entries += try CanvasScope.$id.withValue(board.id) { try Self.mapEntries(db) }
        for region in try Self.canvasRegions(db, viewID: board.id) { regions[region.id] = region.title }
      }
      let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
      let defaults = Dictionary(entries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
      let pdfIDs = Set(try String.fetchAll(db, sql: "SELECT id FROM document WHERE kind='pdf'"))
      var graph = AtlasGraphAnalytics()
      for card in index.atlasCards {
        let w = card.wiki
        guard let entry = byID[w.cardID] else { continue }
        let pdf = entry.board?.pdfExcerptSource?.documentID ?? (pdfIDs.contains(entry.target) ? entry.target : nil)
        let node = AtlasGraphNode(canvasID: w.canvasID, canvasTitle: w.canvasTitle, cardID: w.cardID,
          target: entry.target, title: w.title, regionID: entry.regionID, regionTitle: entry.regionID.flatMap { regions[$0] },
          isRecallDue: due.contains(w.canvasID + ":" + w.cardID),
          tags: entry.placementTags.filter { !$0.isStatus }.map(\.name), pdfDocumentID: pdf)
        graph.append(node, body: card.body)
      }
      for edge in try Self.semanticMapEdges(db, entries: entries, allBoards: true).sorted(by: { $0.id < $1.id }) {
        guard let (a, b) = edge.entrances(defaults: defaults) else { continue }
        graph.connect(a.id, b.id, id: edge.id, label: edge.label, isWikiLink: false)
      }
      for source in index.atlasLinks.keys.sorted() {
        for target in index.atlasLinks[source, default: []].sorted() {
          graph.connect(source, target, id: "wiki:" + source + ":" + target, label: nil, isWikiLink: true)
        }
      }
      return graph
    }
    let embeddings: [String: [Float]]
    if let semanticEmbeddings {
      embeddings = semanticEmbeddings
    } else {
      let ids = Set(graph.nodes.flatMap { [$0.target, $0.cardID] })
      embeddings = AtlasSearchIndex.cachedObjectEmbeddings(
        directory: directory, workspaceID: workspaceID, objectIDs: ids
      )
    }
    // Release the SQLite queue before tokenization, clustering and ranking.
    return try graph.snapshot(embeddings: embeddings)
  }

  /// Bounded offline CoreML semantic embedding warm-up for cross-cluster bridge discovery.
  public func atlasGraphSemanticEmbeddings(limit: Int = 24) throws -> [String: [Float]] {
    let cards: [(target: String, cardID: String, title: String, body: String)] = try database.read { db in
      let index = try BoardGraph(db, collectAtlas: true)
      var entries: [MapEntry] = []
      for board in try Self.canvasViews(db) {
        entries += try CanvasScope.$id.withValue(board.id) { try Self.mapEntries(db) }
      }
      let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
      return index.atlasCards.compactMap { card in
        guard let entry = byID[card.wiki.cardID] else { return nil }
        return (entry.target, card.wiki.cardID, card.wiki.title, card.body)
      }
    }
    let ids = Set(cards.flatMap { [$0.target, $0.cardID] })
    var embeddings = AtlasSearchIndex.cachedObjectEmbeddings(
      directory: directory, workspaceID: workspaceID, objectIDs: ids
    )
    guard limit > 0, let model = ChinesePassageSearch.shared else { return embeddings }
    var computed = 0
    for card in cards where computed < limit {
      try Task.checkCancellation()
      guard embeddings[card.target] == nil, embeddings[card.cardID] == nil else { continue }
      if let vec = model.passageVector(title: card.title, body: card.body) {
        embeddings[card.target] = vec
        computed += 1
      }
    }
    return embeddings
  }
}

private struct AtlasGraphAnalytics {
  var nodes: [AtlasGraphNode] = []
  var bodies: [String] = []
  var edges: [AtlasGraphEdge] = []
  var lookup: [String: Int] = [:]
  var neighbors: [Set<Int>] = []

  mutating func append(_ node: AtlasGraphNode, body: String) {
    lookup[node.cardID] = nodes.count
    nodes.append(node)
    bodies.append(body)
    neighbors.append([])
  }

  mutating func connect(_ a: String, _ b: String, id: String, label: String?, isWikiLink: Bool) {
    guard let i = lookup[a], let j = lookup[b], i != j else { return }
    neighbors[i].insert(j)
    neighbors[j].insert(i)
    edges.append(.init(id: id, fromID: nodes[i].id, toID: nodes[j].id,
      isCrossBoard: nodes[i].canvasID != nodes[j].canvasID, isWikiLink: isWikiLink, label: label))
  }

  static let stop = Set("""
    the and that this with from into these those for are was have has your about when which where what how
    their then will more some each other through card note notes untitled sticky title body markdown page
    source question answer document evidence example text test pdf can not you they our its also than but
    all were been has had she him her his them some any both between would should could may much many
    into does because such more here there just like use using through out over first second only most
    http https www com org html ctrl link new other about your without their these those todo read
    为什 什么 怎么 这样 它们 这些 那些 就是 如果 因为 所以 这是 并且 可能 已经 但是 没有 这种 成为
    一个 这个 那个 我们 他们 以及 通过 进行 其中 可以 如何 为什么 需要 关系 笔记 卡片 问题 答案 内容 来源 摘录 示例
    """.split(whereSeparator: \.isWhitespace).map(String.init))

  private static func isPureCJKWord(_ word: String) -> Bool {
    guard word.count >= 2 else { return false }
    return word.unicodeScalars.allSatisfy { scalar in
      let v = scalar.value
      return (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v)
        || (0x3041...0x309F).contains(v) || (0x30A1...0x30FF).contains(v)
        || (0xAC00...0xD7AF).contains(v) || (0x20000...0x2FA1F).contains(v)
    }
  }

  func terms(_ i: Int) -> Set<String> {
    let sample = (nodes[i].title + " " + bodies[i].prefix(2400)).lowercased()
    var terms = Set<String>()
    let tokenizer = NLTokenizer(unit: .word)
    tokenizer.string = sample
    tokenizer.enumerateTokens(in: sample.startIndex..<sample.endIndex) { range, _ in
      let token = String(sample[range])
      if token.first?.isASCII == true {
        if token.count >= 3, token.allSatisfy({ $0.isLetter }) {
          terms.insert(token)
        }
      } else if Self.isPureCJKWord(token) {
        terms.insert(token)
      }
      return true
    }
    return terms.subtracting(Self.stop)
  }

  func distances(from i: Int) -> [Int: Int] {
    var queue = [i], d = [i: 0], cursor = 0
    while cursor < queue.count {
      let u = queue[cursor]
      cursor += 1
      for v in neighbors[u] where d[v] == nil {
        d[v] = d[u, default: 0] + 1
        queue.append(v)
      }
    }
    return d
  }

  private static func cosine(_ a: [Float], _ b: [Float]) -> Double {
    guard a.count == b.count, !a.isEmpty else { return 0 }
    let dot = vDSP.dot(a, b)
    guard dot.isFinite else { return 0 }
    return Double(max(-1, min(1, dot)))
  }

  func snapshot(embeddings: [String: [Float]] = [:]) throws -> AtlasGraphSnapshot {
    var cards = nodes, visited = Set<Int>(), cluster = 0
    var regions: [String: Int] = [:]
    var postings: [String: [Int]] = [:]
    for i in cards.indices {
      try Task.checkCancellation()
      cards[i].degree = neighbors[i].count
      if let region = cards[i].regionID {
        if regions[region] == nil { regions[region] = cluster; cluster += 1 }
        cards[i].clusterIndex = regions[region]!
      } else if visited.insert(i).inserted {
        // Ungrouped cards form local connected components. A WikiLink to another board cannot merge them.
        var stack = [i]
        while let u = stack.popLast() {
          cards[u].clusterIndex = cluster
          for v in neighbors[u] where cards[v].canvasID == cards[i].canvasID && cards[v].regionID == nil {
            if visited.insert(v).inserted { stack.append(v) }
          }
        }
        cluster += 1
      }
      var signals = terms(i)
      for tag in cards[i].tags where !tag.isEmpty { signals.insert("#" + tag.lowercased()) }
      if let pdf = cards[i].pdfDocumentID { signals.insert("PDF:" + pdf) }
      for signal in signals { postings[signal, default: []].append(i) }
    }

    // Inverted lists avoid comparing unrelated pairs. Only explicit tags and PDF IDs bypass rarity.
    var signalsByCard = Array(repeating: [String](), count: cards.count)
    for (signal, list) in postings where list.count > 1 {
      let explicit = signal.hasPrefix("#") || signal.hasPrefix("PDF:")
      guard explicit || list.count <= min(32, max(3, cards.count / 8)) else { continue }
      for i in list { signalsByCard[i].append(signal) }
    }

    let vectors: [[Float]?] = cards.map { card in
      embeddings[card.target] ?? embeddings[card.cardID]
    }

    // Score one posting intersection at a time: a popular tag must not allocate an N×N table.
    var pairsByKey: [String: AtlasBridgePair] = [:]
    var pairs: [AtlasBridgePair] = []
    func insertPair(_ pair: AtlasBridgePair) {
      if let existing = pairsByKey[pair.id], existing.score >= pair.score { return }
      pairsByKey[pair.id] = pair
      pairs.removeAll { $0.id == pair.id }
      pairs.append(pair)
      pairs.sort { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }
      if pairs.count > 12 {
        for dropped in pairs[12...] { pairsByKey.removeValue(forKey: dropped.id) }
        pairs.removeLast(pairs.count - 12)
      }
    }

    for i in cards.indices where !signalsByCard[i].isEmpty {
      try Task.checkCancellation()
      var candidates: [Int: [String]] = [:]
      for signal in signalsByCard[i].sorted() {
        for j in postings[signal, default: []] where j > i && cards[i].target != cards[j].target &&
          cards[i].clusterIndex != cards[j].clusterIndex && !neighbors[i].contains(j) {
          candidates[j, default: []].append(signal)
        }
      }
      var distance: [Int: Int]?
      for (j, values) in candidates {
        // Retire pairs that already share a 2-hop synthesis bridge even across boards.
        if !neighbors[i].isDisjoint(with: neighbors[j]) { continue }
        if distance == nil { distance = distances(from: i) }
        let hops = distance?[j]
        if let hops, hops < 3 { continue }
        let cross = cards[i].canvasID != cards[j].canvasID
        var score = cross ? 2.0 : 1.0
        let sortedValues = values.sorted { a, b in
          func rank(_ s: String) -> Int {
            if s.hasPrefix("PDF:") { return 0 }
            if s.hasPrefix("#") { return 1 }
            return 2
          }
          let ra = rank(a), rb = rank(b)
          return ra == rb ? a < b : ra < rb
        }
        let signals = sortedValues.map { value -> String in
          if value.hasPrefix("PDF:") { score += 5; return "PDF" }
          score += value.hasPrefix("#") ? 4 : 2 / Double(postings[value]!.count)
          return value
        }
        var semanticSim: Double?
        if let va = vectors[i], let vb = vectors[j] {
          let sim = Self.cosine(va, vb)
          if sim >= 0.56 {
            semanticSim = sim
            score += sim * 4.0
          }
        }
        insertPair(.init(left: cards[i], right: cards[j], sharedSignals: signals, graphDistance: hops,
          score: score, semanticSimilarity: semanticSim))
      }
    }

    // Zero-keyword-overlap semantic bridge discovery over embedded cross-cluster cards.
    let embeddedIndices = Array(cards.indices.filter { vectors[$0] != nil }.prefix(160))
    if embeddedIndices.count >= 2 {
      for aPos in 0..<(embeddedIndices.count - 1) {
        try Task.checkCancellation()
        let i = embeddedIndices[aPos]
        guard let va = vectors[i] else { continue }
        var distance: [Int: Int]?
        for bPos in (aPos + 1)..<embeddedIndices.count {
          let j = embeddedIndices[bPos]
          guard cards[i].target != cards[j].target,
                cards[i].clusterIndex != cards[j].clusterIndex,
                !neighbors[i].contains(j),
                neighbors[i].isDisjoint(with: neighbors[j]),
                let vb = vectors[j] else { continue }
          let sim = Self.cosine(va, vb)
          guard sim >= 0.64 else { continue }
          if distance == nil { distance = distances(from: i) }
          let hops = distance?[j]
          if let hops, hops < 3 { continue }
          let cross = cards[i].canvasID != cards[j].canvasID
          let pairID = cards[i].id + "|" + cards[j].id
          if pairsByKey[pairID] != nil { continue }
          let score = (cross ? 2.4 : 1.2) + sim * 5.0
          insertPair(.init(left: cards[i], right: cards[j], sharedSignals: [], graphDistance: hops,
            score: score, semanticSimilarity: sim))
        }
      }
    }
    let hubs = cards.filter { !$0.isOrphan }.sorted { (-$0.degree, $0.id) < (-$1.degree, $1.id) }
    return .init(nodes: cards, edges: edges, hubs: Array(hubs.prefix(12)),
      orphans: cards.filter(\.isOrphan).sorted { $0.id < $1.id }, bridgePairs: pairs)
  }
}

public enum AtlasGraphLayout {
  public static func positions(for snapshot: AtlasGraphSnapshot, size: CGSize) -> [String: CGPoint] {
    let nodes = snapshot.nodes
    let boards = Dictionary(grouping: nodes.indices, by: { nodes[$0].canvasID })
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    let radius = max(1, min(size.width, size.height) * 0.45)
    var points = Array(repeating: center, count: nodes.count)
    func orbit(_ origin: CGPoint, _ angle: Double, _ r: CGFloat) -> CGPoint {
      CGPoint(x: origin.x + cos(angle) * r, y: origin.y + sin(angle) * r)
    }
    let ring = boards.count == 1 ? 0.0 : boards.count == 2 ? 0.52 : 0.67
    for (b, key) in boards.keys.sorted().enumerated() {
      let hub = orbit(center, Double(b) * 2 * .pi / Double(boards.count), radius * ring)
      let groups = Dictionary(grouping: boards[key]!, by: { nodes[$0].clusterIndex })
      for (c, key) in groups.keys.sorted().enumerated() {
        let members = groups[key]!
        let local = radius * (1 - ring)
        let offset = groups.count == 1 ? 0 : sqrt((Double(c) + 0.5) / Double(groups.count)) * 0.78
        let anchor = orbit(hub, Double(c) * 2.399963, local * offset)
        let spread = groups.count == 1 ? local : local * min(0.44, 1 / sqrt(Double(groups.count)))
        for (n, i) in members.enumerated() {
          points[i] = orbit(anchor, Double(n) * 2.399963, spread * sqrt(Double(n) / Double(members.count)))
        }
      }
    }
    // Adaptive collision separation keeps constellations airy with zero label overlaps on small/medium graphs
    // while remaining O(N) and < 5ms for 360+ nodes.
    let minGap: CGFloat = nodes.count <= 32 ? 68 : nodes.count <= 96 ? 40 : 20
    let cellSize = max(18, minGap)
    let iterations = nodes.count <= 64 ? 12 : 4
    for _ in 0..<iterations {
      var cells: [Int: Int] = [:]
      for i in points.indices {
        let p = points[i], key = Int(floor(p.x / cellSize)) + 65536 * Int(floor(p.y / cellSize))
        for delta in [-65537,-65536,-65535,-1,0,1,65535,65536,65537] {
          guard let j = cells[key + delta] else { continue }
          let dx = p.x - points[j].x, dy = p.y - points[j].y, d = hypot(dx, dy)
          guard d < minGap else { continue }
          let push = (minGap - d) * 0.42 / max(0.1, d)
          let ux = d < 0.1 ? 1.0 : dx
          let uy = d < 0.1 ? 0.5 : dy
          points[i].x += ux * push
          points[i].y += uy * push
          points[j].x -= ux * push
          points[j].y -= uy * push
        }
        cells[key] = i
      }
    }
    return Dictionary(uniqueKeysWithValues: nodes.indices.map { (nodes[$0].id, points[$0]) })
  }
}
