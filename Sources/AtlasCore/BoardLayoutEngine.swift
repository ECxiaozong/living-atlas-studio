import Foundation

public enum BoardLayoutEngine {
  public static let padding: CGFloat = 30
  public static let trailingPadding: CGFloat = 46
  // Leave a continuous strip for the lower-right landmark (56 pt + 12 pt inset).
  public static let bottomPadding: CGFloat = 84
  public static let header: CGFloat = 65
  public static let columnGap: CGFloat = 56
  public static let rowGap: CGFloat = 28

  public static let moduleColumnGap: CGFloat = 68
  public static let moduleRowGap: CGFloat = 54

  public struct Layout: Sendable {
    public let modules: [String: CGRect]
    public let nodes: [String: CGRect]
  }

  /// Lay out contiguous subtree bands, then reserve each complete region on the canvas.
  public static func arrange(_ structure: BoardStructure, at origin: CGPoint, avoiding existing: [CGRect],
                             sizes: [String: CGSize] = [:]) -> Layout {
    let ordered = structure.nodes.sorted { ($0.anchor.line, $0.key) < ($1.anchor.line, $1.key) }
    let forest = CanvasForest(items: ordered.map {
      .init(id: $0.key, parent: $0.parent, size: sizes[$0.key] ?? $0.preferredSize)
    })
    let roles = Dictionary(uniqueKeysWithValues: ordered.map { ($0.key, $0.role) })
    var local: [String: [String: CGRect]] = [:]
    var frames: [String: CGRect] = [:]
    var moduleFrames: [String: CGRect] = [:]
    var obstacles = existing
    let twoColumns = forest.roots.count >= 4
    var bottoms = [origin.y, origin.y]
    var leftWidth: CGFloat = 0
    var modules: [(root: String, column: Int, size: CGSize)] = []
    for root in forest.roots {
      let cards = forest.lanes(root: root, roles: roles) ?? forest.frames(root: root, at: .zero)
      local[root] = cards
      let bounds = cards.values.reduce(CGRect.null) { $0.union($1) }
      let size = CGSize(width: bounds.width + padding + trailingPadding, height: bounds.height + header + bottomPadding)
      let column = twoColumns && bottoms[1] < bottoms[0] ? 1 : 0
      modules.append((root, column, size))
      bottoms[column] += size.height + moduleRowGap
      if column == 0 { leftWidth = max(leftWidth, size.width) }
    }

    bottoms = [origin.y, origin.y]
    for (root, column, size) in modules {
      let x = column == 0 ? origin.x : origin.x + leftWidth + moduleColumnGap
      let requested = CGRect(origin: CGPoint(x: x, y: bottoms[column]), size: size)
      // Moving down keeps the measured column widths valid even with a tall obstacle.
      let region = CanvasFootprint.belowObstacles(requested, obstacles: obstacles)
      moduleFrames[root] = region
      obstacles.append(region)
      for (key, rect) in local[root] ?? [:] {
        frames[key] = rect.offsetBy(dx: region.minX + padding, dy: region.minY + header)
      }
      bottoms[column] = region.maxY + moduleRowGap
    }
    return Layout(modules: moduleFrames, nodes: frames)
  }

  public static func enclosing(_ card: CGRect, in region: CGRect) -> CGRect {
    region.union(CGRect(x: card.minX - padding, y: card.minY - header,
      width: card.width + padding + trailingPadding, height: card.height + header + bottomPadding))
  }

  public static func insert(size: CGSize, near parent: CGRect, after siblings: [CGRect],
                            avoiding obstacles: [CGRect], asChild: Bool) -> CGRect {
    let x = asChild ? parent.maxX + columnGap : parent.minX
    let y = max(asChild ? parent.minY : parent.maxY + rowGap,
      siblings.map(\.maxY).max().map { $0 + rowGap } ?? -.infinity)
    return CanvasFootprint.belowObstacles(CGRect(x: x, y: y, width: size.width, height: size.height),
      obstacles: obstacles)
  }

  /// A group with a pinned member cannot move as a unit. Find another opening before
  /// expanding its boundary into another fixed group or a loose card.
  static func keepingFixedBoundaries(_ preferred: CGRect, in region: CGRect, cards: [CGRect],
                                     boundaries: [CGRect]) throws -> CGRect {
    func preserves(_ card: CGRect) -> Bool {
      let expanded = enclosing(card, in: region)
      return boundaries.allSatisfy { obstacle in
        let overlap = expanded.intersection(obstacle)
        return overlap.isNull || overlap.isEmpty || region.contains(overlap)
      }
    }
    guard !preserves(preferred) else { return preferred }
    let size = preferred.size
    let innerLeft = region.minX + padding, innerTop = region.minY + header
    let obstacles = cards + boundaries
    let xs = [preferred.minX, innerLeft, region.maxX - trailingPadding - size.width] + obstacles.flatMap {
      [$0.maxX + rowGap, $0.minX - rowGap - size.width]
    }
    let ys = [preferred.minY, innerTop, region.maxY - bottomPadding - size.height] + obstacles.flatMap {
      [$0.maxY + rowGap, $0.minY - rowGap - size.height]
    }
    let nearX = Set(xs).sorted { (abs($0 - preferred.minX), $0) < (abs($1 - preferred.minX), $1) }.prefix(36)
    let nearY = Set(ys).sorted { (abs($0 - preferred.minY), $0) < (abs($1 - preferred.minY), $1) }.prefix(36)
    let options = nearX.flatMap { x in nearY.map { y in CGRect(origin: CGPoint(x: x, y: y), size: size) } }
      .sorted {
        let a = abs($0.minX - preferred.minX) + abs($0.minY - preferred.minY)
        let b = abs($1.minX - preferred.minX) + abs($1.minY - preferred.minY)
        return (a, $0.minY, $0.minX) < (b, $1.minY, $1.minX)
      }
    guard let chosen = options.first(where: { candidate in
      preserves(candidate) && !obstacles.contains { CanvasFootprint.collides(candidate, $0) }
    }) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.分组周围的手摆卡片挡住了新条目)
    }
    return chosen
  }

}

/// An explicit DFS postorder keeps subtree dimensions independent of input topology order.
/// The original sibling order is retained. Invalid cycles are broken into roots.
struct CanvasForest {
  struct Item {
    let id: String
    let parent: String?
    let size: CGSize
  }
  let roots: [String]
  let dimensions: [String: CGSize]
  private let items: [String: Item]
  private let branches: [String: [String]]

  init(items source: [Item]) {
    let items = Dictionary(source.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let children = Dictionary(grouping: source.filter { $0.parent.map { items[$0] != nil } ?? false }, by: { $0.parent! })
    var sizes = [String: CGSize](), branches = [String: [String]]()
    var visited = Set<String>(), roots = [String]()
    func measure(_ id: String) {
      guard let item = items[id], visited.insert(id).inserted else { return }
      var childrenHeight: CGFloat = 0, childrenWidth: CGFloat = 0
      for child in children[id] ?? [] where !visited.contains(child.id) {
        measure(child.id)
        guard let size = sizes[child.id] else { continue }
        if branches[id] != nil { childrenHeight += BoardLayoutEngine.rowGap }
        branches[id, default: []].append(child.id)
        childrenHeight += size.height
        childrenWidth = max(childrenWidth, BoardLayoutEngine.columnGap + size.width)
      }
      sizes[id] = CGSize(width: item.size.width + childrenWidth, height: max(item.size.height, childrenHeight))
    }
    let initialRoots = source.filter { $0.parent.map { items[$0] == nil } ?? true }
    for item in initialRoots + source where !visited.contains(item.id) {
      roots.append(item.id)
      measure(item.id)
    }
    self.roots = roots
    self.dimensions = sizes
    self.items = items
    self.branches = branches
  }

  var preorder: [String] {
    var result: [String] = [], pending = Array(roots.reversed())
    while let id = pending.popLast() {
      result.append(id)
      pending.append(contentsOf: branches[id, default: []].reversed())
    }
    return result
  }

  /// Use local coordinates so the region packer can place either layout identically.
  func lanes(root: String, roles: [String: BoardNode.Role]) -> [String: CGRect]? {
    guard roles[root] == .module else { return nil }
    let children = branches[root, default: []]
    let lanes = children.filter { roles[$0] == .outline && branches[$0] != nil }
    guard lanes.count >= 2 else { return nil }

    var visuals: [String] = []
    func column(_ id: String, depth: Int) -> [(String, Int)] {
      let visual = roles[id]?.isFigure == true
      if visual { visuals.append(id) }
      let descendants = branches[id, default: []].flatMap { column($0, depth: depth + 1) }
      return (visual ? [] : [(id, depth)]) + descendants
    }
    let columns = lanes.map { column($0, depth: 0) }
    let remaining = children.filter { !lanes.contains($0) }.flatMap { column($0, depth: 0) }
    let details = (columns.flatMap { $0.dropFirst() } + remaining).filter { key, _ in
      branches[key, default: []].allSatisfy { roles[$0]?.isFigure == true }
    }
    guard details.count >= 6 else { return nil }

    let gap: CGFloat = 28, stack: CGFloat = 15
    var frames: [String: CGRect] = [:]
    func place(_ key: String, x: CGFloat, y: CGFloat, width: CGFloat? = nil) -> CGRect {
      var size = items[key]!.size
      if let width { size.width = width }
      let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
      frames[key] = rect
      return rect
    }
    let laneWidth = columns.flatMap { $0 }.map { key, depth in
      items[key]!.size.width + CGFloat(max(0, depth - 1)) * 18
    }.max()!
    let span = CGFloat(min(3, lanes.count)) * (laneWidth + gap) - gap
    var x: CGFloat = 0, y: CGFloat = 0, bottom: CGFloat = 0
    for key in [root] + remaining.map({ $0.0 }) {
      if x > 0 && x + items[key]!.size.width > span { x = 0; y = bottom + stack }
      let frame = place(key, x: x, y: y)
      x = frame.maxX + gap
      bottom = max(bottom, frame.maxY)
    }
    var first = 0
    while first < columns.count {
      let left = columns.count - first
      let rows = (left + 2) / 3
      let count = (left + rows - 1) / rows
      let top = bottom + gap
      for col in 0..<count {
        var next = top
        for (key, depth) in columns[first + col] {
          let indent = CGFloat(max(0, depth - 1)) * 18
          let frame = place(key, x: CGFloat(col) * (laneWidth + gap) + indent,
            y: next, width: laneWidth - indent)
          next = frame.maxY + stack
          bottom = max(bottom, frame.maxY)
        }
      }
      first += count
    }
    x = 0
    y = bottom + gap
    let widestFigure = visuals.map { max(460, items[$0]!.size.width) }.max() ?? 0
    let exhibitionWidth = max(span, 2 * widestFigure + gap)
    for key in visuals {
      let width = max(460, items[key]!.size.width)
      // Two adjacent figures share the exhibition row, including a two-lane module.
      if x > 0 && x + width > exhibitionWidth { x = 0; y = bottom + gap }
      var rect = place(key, x: x, y: y, width: width)
      if roles[key] == .image {
        rect.size.height = max(240, min(340, rect.height))
        frames[key] = rect
      }
      x = rect.maxX + gap
      bottom = max(bottom, rect.maxY)
    }
    return frames
  }

  func frames(root: String, at origin: CGPoint) -> [String: CGRect] {
    var result = [String: CGRect]()
    var pending = [(root, origin)]
    while let (id, origin) = pending.popLast() {
      guard let item = items[id], let band = dimensions[id] else { continue }
      let children = branches[id, default: []]
      let stack = children.reduce(CGFloat(0)) { $0 + dimensions[$1]!.height }
        + BoardLayoutEngine.rowGap * CGFloat(max(0, children.count - 1))
      result[id] = CGRect(x: origin.x, y: origin.y + (band.height - item.size.height) / 2,
        width: item.size.width, height: item.size.height)
      var y = origin.y + (band.height - stack) / 2
      for child in children {
        pending.append((child, CGPoint(x: origin.x + item.size.width + BoardLayoutEngine.columnGap, y: y)))
        y += dimensions[child]!.height + BoardLayoutEngine.rowGap
      }
    }
    return result
  }
}
