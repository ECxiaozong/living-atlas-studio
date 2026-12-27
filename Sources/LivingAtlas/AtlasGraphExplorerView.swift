import AtlasCore
import SwiftUI

extension MapOverview {
  func sparkBridge(_ pair: AtlasBridgePair) {
    closeLens()
    if pair.left.canvasID != store.canvasID && pair.right.canvasID != store.canvasID {
      s.perform { try s.switchCanvas(pair.left.canvasID, jump: .analogy(pair)) }
      return
    }
    let sources = pair.right.canvasID == store.canvasID && pair.left.canvasID != store.canvasID
      ? [pair.right, pair.left] : [pair.left, pair.right]
    let boards = Dictionary(uniqueKeysWithValues: sources.map { ($0.cardID, $0.canvasID) })
    synthesize(.analogy, sourceIDs: sources.map(\.cardID),
      sourceCanvases: pair.left.canvasID == pair.right.canvasID ? nil : boards)
  }

  func visitNode(_ node: AtlasGraphNode, focus: Bool = false) {
    closeLens()
    if focus && node.canvasID != store.canvasID {
      s.perform { try s.switchCanvas(node.canvasID, jump: .neighborhood(node.cardID)) }
    } else {
      openGraphCard(node.canvasID, node.cardID)
      if focus { focusNeighborhood(node.cardID) }
    }
  }
}

struct AtlasGraphExplorerView: View {
  typealias L = AtlasL10n.Lens
  enum Tab: String, CaseIterable {
    case bridges, hubs, orphans
    var title: String {
      switch self {
      case .bridges: L.bridges
      case .hubs: L.hubs
      case .orphans: L.orphans
      }
    }
    var icon: String {
      switch self {
      case .bridges: "sparkles"
      case .hubs: "circle.hexagongrid.fill"
      case .orphans: "circle.dotted"
      }
    }
  }

  struct Result: Sendable {
    let graph: AtlasGraphSnapshot
    let points: [String: CGPoint]
    let locked: Set<String>
    let boardCount: Int
  }

  private static let clusterPalette: [Color] = [
    AtlasPalette.blueInk,
    AtlasPalette.sage,
    AtlasPalette.terracotta,
    AtlasPalette.plum,
    AtlasPalette.ochre
  ]

  let board: MapOverview
  @State private var result: Result?
  @State private var errorText: String?
  @State private var enrichedSemantic = false
  @State private var query = ""
  @State private var tab = Tab.bridges
  @State private var selected: AtlasGraphNode?
  @State private var bridge: AtlasBridgePair?
  @State private var added = Set<String>()
  @State private var zoom: CGFloat = 1
  @State private var offset = CGSize.zero
  @GestureState private var drag = CGSize.zero
  @GestureState private var pinch: CGFloat = 1

  static func load(_ store: AtlasStore) async throws -> Result {
    let task = Task.detached(priority: .userInitiated) {
      try Task.checkCancellation()
      let snapshot = try store.atlasGraphSnapshot()
      try Task.checkCancellation()
      let positions = AtlasGraphLayout.positions(for: snapshot, size: CGSize(width: 800, height: 800))
      try Task.checkCancellation()
      return Result(graph: snapshot, points: positions, locked: Set(try store.recallCards().map(\.id)),
                    boardCount: try store.canvasViews().count)
    }
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
  }

  var body: some View {
    VStack(spacing: 14) {
      header
      PaperRule(opacity: 0.34)
      if let result {
        HStack(spacing: 16) {
          plot(result)
          rail(result).frame(width: 344)
        }
      } else if let errorText {
        Text(verbatim: errorText).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(.horizontal, 24).padding(.vertical, 20)
    .foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
    }
    .buttonStyle(AtlasChipButtonStyle())
    .accessibilityElement(children: .contain).accessibilityIdentifier("atlas.graph.explorer")
    .task(id: board.store.canvasID) {
      enrichedSemantic = false
      do {
        let loaded = try await Self.load(board.store)
        try Task.checkCancellation()
        result = loaded
        // Background CoreML semantic enrichment: non-blocking, cancellable, bounded to 24 uncached cards.
        let store = board.store
        let enriched: Result? = try await Task.detached(priority: .utility) {
          try Task.checkCancellation()
          let embeddings = try store.atlasGraphSemanticEmbeddings(limit: 24)
          try Task.checkCancellation()
          guard !embeddings.isEmpty else { return nil }
          let snapshot = try store.atlasGraphSnapshot(semanticEmbeddings: embeddings)
          try Task.checkCancellation()
          guard snapshot.bridgePairs != loaded.graph.bridgePairs else { return nil }
          return Result(graph: snapshot, points: loaded.points, locked: loaded.locked, boardCount: loaded.boardCount)
        }.value
        try Task.checkCancellation()
        if let enriched {
          result = enriched
          enrichedSemantic = true
        }
      } catch is CancellationError {} catch { errorText = error.localizedDescription }
    }
  }

  private var header: some View {
    HStack(spacing: 14) {
      AtlasCompassEmblem(size: 34)
      VStack(alignment: .leading, spacing: 2) {
        Text(L.graph)
          .font(.system(size: 20, weight: .medium, design: .serif))
          .foregroundStyle(AtlasPalette.ink)
          .accessibilityAddTraits(.isHeader)
        if let result {
          HStack(spacing: 8) {
            Text(L.counts(result.boardCount, result.graph.nodes.count, result.graph.edges.count))
              .font(.system(size: 11.5))
              .monospacedDigit()
              .foregroundStyle(AtlasPalette.umber)
            if enrichedSemantic {
              Label(L.coremlActive, systemImage: "sparkles")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(AtlasPalette.sage)
                .padding(.horizontal, 7.5).padding(.vertical, 2)
                .background(AtlasPalette.sage.opacity(0.12), in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.sage.opacity(0.34), lineWidth: 0.65) }
                .accessibilityIdentifier("atlas.graph.semanticStatus")
            }
          }
        }
      }
      Spacer()
      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 12))
          .foregroundStyle(AtlasPalette.umber)
        TextField(L.search, text: $query)
          .textFieldStyle(.plain)
          .accessibilityIdentifier("atlas.graph.search")
        if !query.isEmpty {
          Button { query = "" } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 12))
              .foregroundStyle(AtlasPalette.umber.opacity(0.75))
          }.buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 10).padding(.vertical, 6.5)
      .modifier(AtlasInputWell())
      .frame(maxWidth: 260)
      Button(action: board.closeLens) {
        Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
      }
      .keyboardShortcut(.cancelAction).accessibilityLabel(AtlasL10n.Canvas.关闭)
    }
  }

  private func matches(_ node: AtlasGraphNode) -> Bool {
    query.isEmpty || ([node.title, node.canvasTitle, node.regionTitle ?? ""] + node.tags)
      .contains { $0.localizedCaseInsensitiveContains(query) }
  }

  private func bounded(_ scale: CGFloat) -> CGFloat { min(8, max(0.35, scale)) }

  private func plot(_ result: Result) -> some View {
    GeometryReader { proxy in
      let size = proxy.size
      let scale = min(size.width, size.height) / 800 * bounded(zoom * pinch)
      let points = result.points.mapValues { point in
        CGPoint(x: (point.x - 400) * scale + size.width / 2 + offset.width + drag.width,
                y: (point.y - 400) * scale + size.height / 2 + offset.height + drag.height)
      }
      let visible = result.graph.nodes.filter(matches)
      Canvas { context, canvasSize in
        drawCartography(&context, size: canvasSize)
        draw(&context, points: points, nodes: visible, edges: result.graph.edges)
      }
      .background(AtlasPalette.paperInset)
      .overlay {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(AtlasPalette.line.opacity(0.62), lineWidth: 0.85)
          .allowsHitTesting(false)
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 4).updating($drag) { value, state, _ in state = value.translation }
        .onEnded { value in
          offset.width += value.translation.width
          offset.height += value.translation.height
        })
      .simultaneousGesture(MagnificationGesture().updating($pinch) { value, state, _ in state = value }
        .onEnded { zoom = bounded(zoom * $0) })
      .onTapGesture { point in
        let nearest = visible.compactMap { node -> (AtlasGraphNode, CGFloat)? in
          guard let p = points[node.id] else { return nil }
          let distance = hypot(p.x - point.x, p.y - point.y)
          return distance <= 16 ? (node, distance) : nil
        }.min { $0.1 < $1.1 }
        selected = nearest?.0
        bridge = nil
      }
      .accessibilityElement(children: .ignore).accessibilityLabel(L.graph)
      .accessibilityIdentifier("atlas.graph.canvas")
      .overlay(alignment: .topLeading) {
        HStack(spacing: 6) {
          Button("−") { zoom = bounded(zoom / 1.25) }
          Button("+") { zoom = bounded(zoom * 1.25) }
          Button(L.fit) { zoom = 1; offset = .zero }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .atlasHUDMaterial(cornerRadius: 12)
        .padding(12)
      }
      .overlay(alignment: .bottomLeading) {
        if let selected {
          Button { board.visitNode(selected) } label: {
            HStack(spacing: 10) {
              nodeLabel(selected)
              Image(systemName: "arrow.up.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AtlasPalette.blueInk)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .paperSheet(cornerRadius: 11, elevated: true)
          }
          .buttonStyle(.plain)
          .padding(12)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
  }

  private func drawCartography(_ context: inout GraphicsContext, size: CGSize) {
    let step: CGFloat = 56
    var grid = Path()
    var x = step
    while x < size.width {
      grid.move(to: CGPoint(x: x, y: 0))
      grid.addLine(to: CGPoint(x: x, y: size.height))
      x += step
    }
    var y = step
    while y < size.height {
      grid.move(to: CGPoint(x: 0, y: y))
      grid.addLine(to: CGPoint(x: size.width, y: y))
      y += step
    }
    context.stroke(grid, with: .color(AtlasPalette.line.opacity(0.22)), lineWidth: 0.5)

    let center = CGPoint(x: size.width / 2 + offset.width + drag.width,
                         y: size.height / 2 + offset.height + drag.height)
    let baseRadius = min(size.width, size.height) * 0.28 * bounded(zoom * pinch)
    for factor in [CGFloat(0.65), CGFloat(1.15), CGFloat(1.65)] {
      let r = baseRadius * factor
      let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
      context.stroke(ring, with: .color(AtlasPalette.gold.opacity(0.14)),
                     style: StrokeStyle(lineWidth: 0.75, dash: [3, 6]))
    }
  }

  private func curvedPath(from start: CGPoint, to end: CGPoint, bend: CGFloat) -> Path {
    var path = Path()
    path.move(to: start)
    guard bend != 0 else {
      path.addLine(to: end)
      return path
    }
    let dx = end.x - start.x, dy = end.y - start.y
    let mid = CGPoint(x: (start.x + end.x) / 2 - dy * bend, y: (start.y + end.y) / 2 + dx * bend)
    path.addQuadCurve(to: end, control: mid)
    return path
  }

  private func draw(_ context: inout GraphicsContext, points: [String: CGPoint],
                    nodes: [AtlasGraphNode], edges: [AtlasGraphEdge]) {
    let visible = Set(nodes.map(\.id))
    let highlights = Set([selected?.id, bridge?.left.id, bridge?.right.id].compactMap { $0 })

    for edge in edges where visible.contains(edge.fromID) && visible.contains(edge.toID) {
      guard let start = points[edge.fromID], let end = points[edge.toID] else { continue }
      let active = highlights.contains(edge.fromID) || highlights.contains(edge.toID)
      let path = curvedPath(from: start, to: end, bend: edge.isCrossBoard ? 0.10 : 0.04)
      context.stroke(path,
        with: .color(active ? AtlasPalette.linkGold : AtlasPalette.umber.opacity(edge.isCrossBoard ? 0.40 : 0.28)),
        style: StrokeStyle(lineWidth: active ? 2.1 : 1.05, dash: edge.isCrossBoard ? [5, 4] : []))
    }

    if let bridge,
       visible.contains(bridge.left.id), visible.contains(bridge.right.id),
       let start = points[bridge.left.id], let end = points[bridge.right.id] {
      let path = curvedPath(from: start, to: end, bend: 0.14)
      context.stroke(path, with: .color(AtlasPalette.gold.opacity(0.24)), lineWidth: 10)
      context.stroke(path, with: .color(AtlasPalette.linkGold), style: StrokeStyle(lineWidth: 2.3, dash: [7, 4]))
    }

    let palette = Self.clusterPalette
    for node in nodes {
      guard let p = points[node.id] else { continue }
      let r = min(13, 4.5 + sqrt(CGFloat(node.degree)) * 1.65)
      let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
      let active = highlights.contains(node.id)
      let tint = active ? AtlasPalette.linkGold : palette[node.clusterIndex % palette.count]

      if active || node.degree >= 3 {
        let halo = rect.insetBy(dx: -(active ? 7 : 4), dy: -(active ? 7 : 4))
        context.fill(Path(ellipseIn: halo), with: .color(tint.opacity(active ? 0.22 : 0.11)))
      }
      context.fill(Path(ellipseIn: rect), with: .color(tint))
      context.stroke(Path(ellipseIn: rect), with: .color(AtlasPalette.paper.opacity(0.9)), lineWidth: 1.2)
      if node.isRecallDue || added.contains(node.id) || active {
        context.stroke(Path(ellipseIn: rect.insetBy(dx: -3.2, dy: -3.2)),
                       with: .color(AtlasPalette.gold), lineWidth: 1.8)
      }
      if active || nodes.count <= 14 || zoom > 2.6 {
        let labelText = Text(verbatim: String(node.title.prefix(20)))
          .font(.system(size: active ? 11.5 : 10.5, weight: active ? .semibold : .medium))
          .foregroundStyle(AtlasPalette.ink)
        let resolved = context.resolve(labelText)
        let textSize = resolved.measure(in: CGSize(width: 180, height: 24))
        let pillRect = CGRect(
          x: p.x - textSize.width / 2 - 5,
          y: rect.maxY + 4,
          width: textSize.width + 10,
          height: textSize.height + 3
        )
        context.fill(Path(roundedRect: pillRect, cornerRadius: 5),
                     with: .color(AtlasPalette.paper.opacity(active ? 0.94 : 0.80)))
        context.draw(resolved, at: CGPoint(x: p.x, y: pillRect.midY), anchor: .center)
      }
    }
  }

  private func tabCount(_ item: Tab, in result: Result) -> Int {
    switch item {
    case .bridges: result.graph.bridgePairs.filter { matches($0.left) || matches($0.right) }.count
    case .hubs: result.graph.hubs.filter(matches).count
    case .orphans: result.graph.orphans.filter(matches).count
    }
  }

  private func rail(_ result: Result) -> some View {
    VStack(spacing: 12) {
      AtlasSegmentedControl(
        selection: Binding(
          get: { tab },
          set: { next in
            tab = next
            bridge = nil
            selected = nil
          }
        ),
        options: Tab.allCases.map { item in
          let count = tabCount(item, in: result)
          let label = count > 0 ? "\(item.title) \(count)" : item.title
          return .init(
            value: item,
            title: label,
            icon: item.icon,
            accessibilityID: "atlas.graph.tab." + item.rawValue
          )
        },
        compact: true
      )
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          if tab == .bridges {
            let pairs = result.graph.bridgePairs.filter { matches($0.left) || matches($0.right) }
            if pairs.isEmpty {
              Text(L.noBridges)
                .font(.callout)
                .foregroundStyle(AtlasPalette.umber)
                .padding(.vertical, 20)
            }
            ForEach(Array(pairs.enumerated()), id: \.element.id) { index, pair in
              bridgeRow(pair, index: index)
            }
          } else {
            let nodes = (tab == .hubs ? result.graph.hubs : result.graph.orphans).filter(matches)
            if nodes.isEmpty {
              Text(L.empty)
                .font(.callout)
                .foregroundStyle(AtlasPalette.umber)
                .padding(.vertical, 20)
            }
            ForEach(nodes) { node in
              nodeRow(node, locked: result.locked.contains(node.id) || added.contains(node.id))
            }
          }
        }.padding(4)
      }.id(tab)
    }
    .padding(12)
    .background(AtlasPalette.paperInset.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.75)
    }
    .accessibilityElement(children: .contain).accessibilityIdentifier("atlas.graph.rail")
  }

  private func nodeLabel(_ node: AtlasGraphNode) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(verbatim: node.title)
        .font(AtlasTypeface.reading.font(14.5).weight(.semibold))
        .foregroundStyle(AtlasPalette.ink)
        .lineLimit(2)
      Text(verbatim: [node.canvasTitle, node.regionTitle].compactMap { $0 }.joined(separator: "  /  "))
        .font(.system(size: 11))
        .foregroundStyle(AtlasPalette.umber)
        .lineLimit(1)
        .padding(.horizontal, 7).padding(.vertical, 2.5)
        .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.40), lineWidth: 0.6) }
    }
  }

  private func bridgeRow(_ pair: AtlasBridgePair, index: Int) -> some View {
    let isFocused = bridge?.id == pair.id
    return VStack(alignment: .leading, spacing: 11) {
      Button {
        selected = nil
        bridge = pair
        zoom = 1
        offset = .zero
      } label: {
        VStack(alignment: .leading, spacing: 9) {
          nodeLabel(pair.left)
          HStack(spacing: 5) {
            Image(systemName: "arrow.left.arrow.right")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(AtlasPalette.linkGold)
            if let sim = pair.semanticSimilarity {
              let pct = Int((sim * 100).rounded())
              Label(L.semantic(pct), systemImage: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AtlasPalette.sage)
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(AtlasPalette.sage.opacity(0.14), in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.sage.opacity(0.32), lineWidth: 0.65) }
                .accessibilityIdentifier("atlas.graph.semanticBadge." + pair.id)
            }
            ForEach(pair.sharedSignals.prefix(pair.semanticSimilarity == nil ? 3 : 2), id: \.self) { signal in
              Text(verbatim: signal)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AtlasPalette.linkGold)
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(AtlasPalette.gold.opacity(0.18), in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.35), lineWidth: 0.65) }
            }
          }
          nodeLabel(pair.right)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("atlas.graph.bridgeCard.\(index)")
      Button { board.sparkBridge(pair) } label: {
        Label(L.spark, systemImage: "sparkles")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(AtlasChipButtonStyle(emphasized: isFocused))
      .accessibilityIdentifier(index == 0 ? "atlas.graph.sparkBridge" : "atlas.graph.sparkBridge." + pair.id)
    }
    .padding(13)
    .paperSheet(cornerRadius: 11, elevated: isFocused)
    .overlay {
      if isFocused {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .strokeBorder(AtlasPalette.gold.opacity(0.68), lineWidth: 1.2)
      }
    }
  }

  private func nodeRow(_ node: AtlasGraphNode, locked: Bool) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Button { board.visitNode(node) } label: { nodeLabel(node) }.buttonStyle(.plain)
      if tab == .hubs {
        HStack {
          Text(L.degree(node.degree))
            .font(.system(size: 11.5))
            .monospacedDigit()
            .foregroundStyle(AtlasPalette.umber)
          Spacer()
          Button(L.focus) { board.visitNode(node, focus: true) }
        }
      } else {
        Button(locked ? L.locked : L.lock) {
          board.s.perform {
            try board.store.canvas(node.canvasID).lockCardForRecall(placementID: node.cardID)
            added.insert(node.id)
            board.refreshRecall()
          }
        }.disabled(locked).accessibilityIdentifier("atlas.graph.lock." + node.cardID)
      }
    }
    .padding(12)
    .paperSheet(cornerRadius: 10, elevated: false)
  }
}
