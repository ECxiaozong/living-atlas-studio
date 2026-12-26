import AtlasCore
import SwiftUI

extension MapOverview {
  func sparkBridge(_ pair: AtlasBridgePair) {
    closeLens()
    if pair.left.canvasID != store.canvasID {
      s.perform { try s.switchCanvas(pair.left.canvasID, jump: .analogy(pair)) }
      return
    }
    let sources = [pair.left, pair.right]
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
  }

  struct Result: Sendable {
    let graph: AtlasGraphSnapshot
    let points: [String: CGPoint]
    let locked: Set<String>
    let boardCount: Int
  }

  let board: MapOverview
  @State private var result: Result?
  @State private var errorText: String?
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
      HStack(spacing: 16) {
        Label(L.graph, systemImage: "network").font(.title3.bold())
        if let result {
          Text(L.counts(result.boardCount, result.graph.nodes.count, result.graph.edges.count))
            .font(.callout).foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        TextField(L.search, text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 245)
          .accessibilityIdentifier("atlas.graph.search")
        Button(action: board.closeLens) { Image(systemName: "xmark") }
          .keyboardShortcut(.cancelAction).accessibilityLabel(AtlasL10n.Canvas.关闭)
      }
      PaperRule()
      if let result {
        HStack(spacing: 16) {
          plot(result)
          rail(result).frame(width: 334)
        }
      } else if let errorText {
        Text(verbatim: errorText).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(20).foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
    .buttonStyle(AtlasChipButtonStyle())
    .accessibilityElement(children: .contain).accessibilityIdentifier("atlas.graph.explorer")
    .task(id: board.store.canvasID) {
      do {
        let loaded = try await Self.load(board.store)
        try Task.checkCancellation()
        result = loaded
      } catch is CancellationError {} catch { errorText = error.localizedDescription }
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
      Canvas { context, _ in
        draw(&context, points: points, nodes: visible, edges: result.graph.edges)
      }
      .background(AtlasPalette.paperInset).contentShape(Rectangle())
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
          return distance <= 14 ? (node, distance) : nil
        }.min { $0.1 < $1.1 }
        selected = nearest?.0
        bridge = nil
      }
      .accessibilityElement(children: .ignore).accessibilityLabel(L.graph)
      .accessibilityIdentifier("atlas.graph.canvas")
      .overlay(alignment: .topLeading) {
        HStack {
          Button("−") { zoom = bounded(zoom / 1.25) }
          Button("+") { zoom = bounded(zoom * 1.25) }
          Button(L.fit) { zoom = 1; offset = .zero }
        }.padding(12)
      }
      .overlay(alignment: .bottomLeading) {
        if let selected {
          Button { board.visitNode(selected) } label: { nodeLabel(selected) }.padding(12)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 14))
    }
  }

  private func draw(_ context: inout GraphicsContext, points: [String: CGPoint],
                    nodes: [AtlasGraphNode], edges: [AtlasGraphEdge]) {
    let visible = Set(nodes.map(\.id))
    let highlights = Set([selected?.id, bridge?.left.id, bridge?.right.id].compactMap { $0 })
    func line(_ a: String, _ b: String) -> Path? {
      guard let start = points[a], let end = points[b] else { return nil }
      var path = Path()
      path.move(to: start)
      path.addLine(to: end)
      return path
    }
    for edge in edges where visible.contains(edge.fromID) && visible.contains(edge.toID) {
      guard let path = line(edge.fromID, edge.toID) else { continue }
      let active = highlights.contains(edge.fromID) || highlights.contains(edge.toID)
      context.stroke(path, with: .color(active ? AtlasPalette.linkGold : AtlasPalette.umber.opacity(0.34)),
        style: StrokeStyle(lineWidth: active ? 2 : 1, dash: edge.isCrossBoard ? [5, 4] : []))
    }
    if let bridge, let path = line(bridge.left.id, bridge.right.id) {
      context.stroke(path, with: .color(AtlasPalette.gold.opacity(0.2)), lineWidth: 9)
      context.stroke(path, with: .color(AtlasPalette.linkGold), style: StrokeStyle(lineWidth: 2.2, dash: [6, 4]))
    }
    let colors = [AtlasPalette.blueInk, AtlasPalette.umber, AtlasPalette.adaptive(0x527761, 0xA2CEB0),
                  AtlasPalette.adaptive(0x865451, 0xE9A690)]
    for node in nodes {
      guard let p = points[node.id] else { continue }
      let r = min(12, 4 + sqrt(CGFloat(node.degree)) * 1.6)
      let rect = CGRect(x: p.x - r, y: p.y - r, width: 2*r, height: 2*r)
      let active = highlights.contains(node.id)
      let tint = active ? AtlasPalette.linkGold : colors[node.clusterIndex % colors.count]
      context.fill(Path(ellipseIn: rect), with: .color(tint))
      if node.isRecallDue || added.contains(node.id) || active {
        context.stroke(Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(AtlasPalette.gold), lineWidth: 2)
      }
      if active || nodes.count <= 12 || zoom > 3 {
        let title = Text(verbatim: String(node.title.prefix(20))).font(.caption).foregroundColor(AtlasPalette.ink)
        context.draw(title, at: CGPoint(x: p.x, y: rect.maxY + 6), anchor: .top)
      }
    }
  }

  private func rail(_ result: Result) -> some View {
    VStack(spacing: 12) {
      HStack {
        ForEach(Tab.allCases, id: \.self) { item in
          Button(item.title) { tab = item; bridge = nil; selected = nil }
            .buttonStyle(AtlasChipButtonStyle(emphasized: item == tab))
            .accessibilityIdentifier("atlas.graph.tab." + item.rawValue)
        }
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          if tab == .bridges {
            let pairs = result.graph.bridgePairs.filter { matches($0.left) || matches($0.right) }
            if pairs.isEmpty { Text(L.noBridges).foregroundStyle(AtlasPalette.umber) }
            ForEach(pairs) { pair in bridgeRow(pair) }
          } else {
            let nodes = (tab == .hubs ? result.graph.hubs : result.graph.orphans).filter(matches)
            if nodes.isEmpty { Text(L.empty).foregroundStyle(AtlasPalette.umber) }
            ForEach(nodes) { node in nodeRow(node, locked: result.locked.contains(node.id) || added.contains(node.id)) }
          }
        }.padding(6)
      }.id(tab)
    }.accessibilityElement(children: .contain).accessibilityIdentifier("atlas.graph.rail")
  }

  private func nodeLabel(_ node: AtlasGraphNode) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(verbatim: node.title).font(.headline).lineLimit(2)
      Text(verbatim: [node.canvasTitle, node.regionTitle].compactMap { $0 }.joined(separator: "  /  "))
        .font(.caption).foregroundStyle(AtlasPalette.umber).lineLimit(1).padding(.horizontal, 7).padding(.vertical, 3)
        .background(AtlasPalette.paperInset, in: Capsule())
    }
  }

  private func bridgeRow(_ pair: AtlasBridgePair) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Button {
        selected = nil
        bridge = pair
        query = ""
        zoom = 1
        offset = .zero
      } label: {
        VStack(alignment: .leading, spacing: 10) {
          nodeLabel(pair.left)
          HStack {
            ForEach(pair.sharedSignals.prefix(3), id: \.self) { signal in
              Text(verbatim: signal).font(.caption.bold()).lineLimit(1).padding(5)
                .background(AtlasPalette.gold.opacity(0.22), in: Capsule())
            }
          }
          nodeLabel(pair.right)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
      }.buttonStyle(.plain)
      Button { board.sparkBridge(pair) } label: { Label(L.spark, systemImage: "sparkles") }
        .buttonStyle(AtlasChipButtonStyle(emphasized: bridge?.id == pair.id))
        .accessibilityIdentifier("atlas.graph.sparkBridge")
    }.padding(14).paperSheet(cornerRadius: 10, elevated: false)
  }

  private func nodeRow(_ node: AtlasGraphNode, locked: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Button { board.visitNode(node) } label: { nodeLabel(node) }.buttonStyle(.plain)
      if tab == .hubs {
        HStack {
          Text(L.degree(node.degree)).foregroundStyle(AtlasPalette.umber)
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
      PaperRule()
    }
  }
}
