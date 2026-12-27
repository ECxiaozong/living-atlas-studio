import AppKit
import AtlasCore
import SwiftUI

extension MapOverview {
  // MARK: - Routing and rendering

  struct Connection: Identifiable {
    let edge: MapEdge
    let points: [CGPoint]
    let direct: Bool
    var id: String { edge.id }
    var labelPoint: CGPoint {
      if points.count == 4, let a = points.first, let b = points.last {
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
      }
      let mid = points.count / 2
      return CGPoint(x: (points[mid-1].x + points[mid].x)/2, y: (points[mid-1].y + points[mid].y)/2)
    }
    var arrows: Path {
      var path = Path()
      guard let first = points.first, let last = points.last else { return path }
      let forward = first.x <= last.x
      if edge.strokeStyle.direction != .none { path.addEdgeArrow(at: last, towardRight: forward) }
      if edge.strokeStyle.direction == .both {
        // Leave a little air between the arrow and the selected card's brass handle.
        let space = direct ? min(13, abs(last.x - first.x) / 4) : 0
        let tip = CGPoint(x: first.x + (forward ? space : -space), y: first.y)
        path.addEdgeArrow(at: tip, towardRight: !forward)
      }
      return path
    }
    var path: Path {
      Path { path in
        guard let first = points.first, let last = points.last else { return }
        path.move(to: first)
        if points.count == 4 {
          // Graceful S-shaped calligraphic cubic Bezier curve for clean unobstructed connections
          let span = abs(last.x - first.x)
          let dir: CGFloat = last.x >= first.x ? 1 : -1
          let tension = max(24, min(110, span * 0.48))
          let c1 = CGPoint(x: first.x + dir * tension, y: first.y)
          let c2 = CGPoint(x: last.x - dir * tension, y: last.y)
          path.addCurve(to: last, control1: c1, control2: c2)
        } else if points.count <= 2 {
          for point in points.dropFirst() { path.addLine(to: point) }
        } else {
          for i in 1 ..< points.count - 1 {
            let prev = points[i - 1], curr = points[i], next = points[i + 1]
            let r = min(10.0, hypot(curr.x - prev.x, curr.y - prev.y) * 0.4, hypot(next.x - curr.x, next.y - curr.y) * 0.4)
            if r > 1.5 {
              path.addArc(tangent1End: curr, tangent2End: next, radius: r)
            } else {
              path.addLine(to: curr)
            }
          }
          path.addLine(to: last)
        }

      }
    }
  }

  func displayedEndpoint(_ e: MapEntry) -> CGRect {
    if let id = regionTree.collapsedOwner(of: e.regionID), let region = regionTree.regions[id] {
      return regionFrame(region)
    }
    let offset = previewOffset(e)
    return frame(e).offsetBy(dx: offset.width, dy: offset.height)
  }

  /// Screen-space geometry is shared by routing, masking and label placement.
  /// Limit obstruction checks to papers whose horizontal span can intersect.
  struct EdgePapers {
    typealias Paper = (id: String, rect: CGRect)
    let frames: [String: CGRect]
    let ordered: [Paper]
    private let maxWidth: CGFloat

    init(_ papers: [Paper]) {
      frames = Dictionary(uniqueKeysWithValues: papers)
      ordered = papers.count > 64 ? papers.sorted { $0.rect.minX < $1.rect.minX } : papers
      maxWidth = ordered.lazy.map { $0.rect.width }.max() ?? 0
    }

    func candidates(from left: CGFloat, to right: CGFloat) -> ArraySlice<Paper> {
      guard ordered.count > 64 else { return ordered[...] }
      func lowerBound(_ x: CGFloat) -> Int {
        var lo = 0, hi = ordered.count
        while lo < hi {
          let mid = (lo + hi) / 2
          if ordered[mid].rect.minX < x { lo = mid + 1 } else { hi = mid }
        }
        return lo
      }
      return ordered[lowerBound(left - maxWidth)..<lowerBound(right.nextUp)]
    }
  }

  private func routed(_ edge: MapEdge, from a: CGRect, to b: CGRect, direct: Bool,
                      papers: EdgePapers?, source: String, target: String) -> Connection {
    let direction: CGFloat = a.midX <= b.midX ? 1 : -1
    let start = CGPoint(x: direction > 0 ? a.maxX : a.minX, y: a.midY)
    let end = CGPoint(x: direction > 0 ? b.minX : b.maxX, y: b.midY)
    let gap = min(26 * camera.zoom, max(8, abs(end.x-start.x)/2))
    let exitX = start.x + gap * direction, enterX = end.x - gap * direction
    let adjacent = [start, CGPoint(x: exitX,y: start.y), CGPoint(x: exitX,y: end.y), end]
    guard let papers else { return Connection(edge: edge, points: adjacent, direct: direct) }
    func clear(_ points: [CGPoint]) -> Bool {
      zip(points,points.dropFirst()).allSatisfy { p,q in
        let segment = CGRect(x: min(p.x,q.x),y: min(p.y,q.y),width: max(1,abs(q.x-p.x)),height: max(1,abs(q.y-p.y)))
        return !papers.candidates(from: segment.minX, to: segment.maxX).contains {
          $0.id != source && $0.id != target && $0.rect.intersects(segment)
        }
      }
    }
    if !clear(adjacent) {
      let bounds = a.union(b)
      var above = bounds.minY, below = bounds.maxY
      for paper in papers.candidates(from: bounds.minX, to: bounds.maxX)
        where paper.id != source && paper.id != target && paper.rect.intersects(bounds) {
        above = min(above, paper.rect.minY)
        below = max(below, paper.rect.maxY)
      }
      for lane in [above - 9, below + 9].sorted(by: { abs($0-start.y) < abs($1-start.y) }) {
        let detour = [start,CGPoint(x:exitX,y:start.y),CGPoint(x:exitX,y:lane),CGPoint(x:enterX,y:lane),CGPoint(x:enterX,y:end.y),end]
        if clear(detour) { return Connection(edge:edge, points:detour, direct:true) }
      }
    }
    return Connection(edge:edge, points:adjacent, direct:direct)
  }

  func visibleLines(_ viewport: CGRect, papers: EdgePapers) -> [Connection] {
    let labelArea = viewport.insetBy(dx: -64, dy: -24)
    let world = worldViewport(labelArea, extraHeight: answerGrowth)
    let selected = Set(selection)
    return visibility.connections(in: world).compactMap { edge -> Connection? in
      guard let (from,to) = visibleEndpoints(edge) else { return nil }
      let a = papers.frames[from.id] ?? displayedEndpoint(from)
      let b = papers.frames[to.id] ?? displayedEndpoint(to)
      guard a.union(b).intersects(labelArea) else { return nil }
      let direct = inspected?.id == edge.id || selected.contains(from.id) || selected.contains(to.id)
      let avoid = direct && !edge.history && gestureCamera.frozenReaders == nil
      return routed(edge, from: a, to: b, direct: direct, papers: avoid ? papers : nil,
        source: from.id, target: to.id)
    }
  }

  @ViewBuilder func edgeLayer(_ viewport: CGRect, papers: EdgePapers, lines: [Connection]) -> some View {
    // Draw and hit-test the same routed curve.
    Canvas { context, _ in
      context.translateBy(x: CanvasHydration.gestureMargin, y: CanvasHydration.gestureMargin)
      // Mask occupied paper even when two old entrances overlap and no local route is clear.
      var mask = Path()
      for paper in papers.ordered { mask.addRoundedRect(in: paper.rect.insetBy(dx: 0.75, dy: 0.75), cornerSize: CGSize(width: 12, height: 12)) }
      context.clip(to: mask, options: .inverse)
      for line in lines {
        let warmOchre = Color(red: 0.565, green: 0.420, blue: 0.255)
        let ink = line.edge.style?.ink.color ?? (line.edge.history ? warmOchre : AtlasPalette.umber)
        let active = inspected?.id == line.id
          let pair = line.edge.resolvedEntrances(defaults: endpoint)
        let isEmerging = emergingBranchTarget != nil && pair.to?.id == emergingBranchTarget
        let inScope = focusedScope.map { set in
          pair.from.map { set.contains($0.id) } == true && pair.to.map { set.contains($0.id) } == true
        }
        let emphasis = isEmerging || active || line.direct || inScope == true
        if isEmerging { continue }
        let drawnPath = line.path
        if active || line.direct {
          context.stroke(
            drawnPath,
            with: .color((line.edge.history ? AtlasPalette.gold : ink).opacity(active ? 0.22 : 0.12)),
            style: StrokeStyle(lineWidth: active ? 5.2 : 3.8, lineCap: .round, lineJoin: .round)
          )
        }
        context.stroke(
          drawnPath,
          with: .color((line.edge.style == nil && emphasis ? AtlasPalette.linkGold : ink).opacity(inScope == false ? 0.16 : emphasis ? 0.93 : 0.56)),
          style: StrokeStyle(
            lineWidth: active ? 2.0 : (line.direct ? 1.5 : 1.2),
            lineCap: .round,
            lineJoin: .round,
            dash: line.edge.strokeStyle.dashed || (line.edge.history && !emphasis) ? [5.5, 3.5] : []
          )
        )
        context.stroke(line.arrows, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        if active, line.edge.style == nil, edgePulse > 0.01, edgePulse < 0.99 {
          let head = min(1, edgePulse)
          let tail = max(0, head - 0.26)
          let spark = drawnPath.trimmedPath(from: tail, to: head)
          let fade = sin(Double(head) * .pi)
          context.stroke(
            spark,
            with: .color(AtlasPalette.gold.opacity(0.42 * fade)),
            style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round)
          )
          context.stroke(
            spark,
            with: .color(Color(red: 0.985, green: 0.935, blue: 0.785).opacity(0.95 * fade)),
            style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
          )
        }
        if !line.edge.history, line.edge.strokeStyle.direction != .both, let start = line.points.first {
          let r: CGFloat = line.direct ? 3.2 : 2.5
          let anchor = Path(ellipseIn: CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2))
          context.fill(anchor, with: .color(AtlasPalette.paper))
          context.stroke(
            anchor,
            with: .color((line.edge.history ? AtlasPalette.gold : ink).opacity(line.direct ? 0.92 : 0.58)),
            lineWidth: line.direct ? 1.35 : 1.05
          )
        }
        // PH-02: Undirected semantic relations terminate with symmetric open-circle anchors (no arrow)
        if line.edge.strokeStyle.direction == .none, let end = line.points.last {
          let r: CGFloat = line.direct ? 3.1 : 2.5
          let endAnchor = Path(ellipseIn: CGRect(x: end.x - r, y: end.y - r, width: r * 2, height: r * 2))
          context.fill(endAnchor, with: .color(AtlasPalette.paper))
          context.stroke(endAnchor, with: .color(ink.opacity(line.direct ? 0.9 : 0.55)), lineWidth: 1.2)
        }
      }
    }.padding(-CanvasHydration.gestureMargin).allowsHitTesting(false).accessibilityHidden(true)
    ForEach(lines.filter { line in
      emergingBranchTarget != nil && line.edge.resolvedEntrances(defaults: endpoint).to?.id == emergingBranchTarget
    }) { line in
      line.path.trim(from: 0, to: branchReveal)
        .stroke(AtlasPalette.linkGold, style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
        .allowsHitTesting(false)
    }
    ForEach(lines.filter { $0.edge.history }) { line in
      if let start = line.points.first {
        let lit = line.edge.resolvedEntrances(defaults: endpoint).to?.id == emergingBranchTarget && emergingBranchTarget != nil
        Circle().fill(AtlasPalette.brass)
          .overlay { Circle().inset(by: 1.3).strokeBorder(.white.opacity(0.72), lineWidth: 0.7) }
          .overlay { Circle().strokeBorder(AtlasPalette.linkGold.opacity(0.7), lineWidth: 0.65) }
          .frame(width: 9.5, height: 9.5)
          .shadow(color: AtlasPalette.brass.opacity(lit ? 0.8 : 0.25), radius: lit ? 5 : 1, y: 1)
          .position(start).zIndex(8).allowsHitTesting(false)
      }
    }
    ForEach(lines.filter { line in
      guard (line.direct || !line.edge.label.isEmpty),
        gestureCamera.frozenReaders == nil || line.id == inspected?.id else { return false }
      let point = line.labelPoint
      return viewport.contains(point) && !papers.candidates(from: point.x - 18, to: point.x + 18).contains {
        $0.rect.insetBy(dx: -18, dy: -9).contains(point)
      }
    }) { line in
      let isSelected = inspected?.id == line.id
      let warmOchre = Color(red: 0.545, green: 0.400, blue: 0.240)
      let ink = line.edge.history ? warmOchre : AtlasPalette.blueInk
      Button {
        withAnimation(AtlasMotion.surface(reduceMotion)) { inspected = line.edge }
      } label: {
        Text(line.edge.label)
          .font(AtlasTypeface.reading.font(11.5).weight(isSelected || line.direct ? .medium : .regular))
          .foregroundStyle(isSelected ? Color.white : ink.opacity(line.direct ? 0.96 : 0.78))
          .fixedSize()
          .padding(.horizontal, 8.5)
          .padding(.vertical, 3)
          .background {
            Capsule(style: .circular)
              .fill(isSelected ? ink : AtlasPalette.paper.opacity(line.direct ? 0.96 : 0.88))
          }
          .overlay {
            if !isSelected {
              Capsule(style: .circular)
                .stroke(ink.opacity(line.direct ? 0.46 : 0.28), lineWidth: 0.8)
            }
          }
          .shadow(color: Color(red: 0.24, green: 0.18, blue: 0.11).opacity(line.direct ? 0.10 : 0.05), radius: 3, y: 1)
      }
      .buttonStyle(.plain)
      .contextMenu {
        if line.edge.relationVersion != nil { Button(AtlasL10n.Canvas.移除连线) { removeRelation(line.edge) } }
      }
      .accessibilityLabel(line.edge.label)
      .position(line.labelPoint)
    }
  }

  func overviewEdges(_ candidates: [MapEntry], frames: [String: CGRect], coverage: CGRect) -> some View {
    let selected = Set(selection)
    var active = Path(), background = Path()
    var styled = [(curve: Path, arrows: Path, style: CanvasEdgeStyle)]()
    func add(_ from: String, _ to: String, history: Bool, style: CanvasEdgeStyle?) {
      guard let first = frames[from], let last = frames[to] else { return }
      let direction = first.midX <= last.midX ? 1.0 : -1.0
      let a = CGPoint(x: direction > 0 ? first.maxX : first.minX, y: first.midY)
      let b = CGPoint(x: direction > 0 ? last.minX : last.maxX, y: last.midY)
      let tension = abs(b.x - a.x) * 0.45 * direction
      let emphasized = history && (focusedScope.map { $0.contains(from) && $0.contains(to) }
        ?? (selected.contains(from) || selected.contains(to)))
      func draw(_ line: inout Path) {
        line.move(to: a)
        line.addCurve(to: b, control1: CGPoint(x: a.x + tension, y: a.y),
          control2: CGPoint(x: b.x - tension, y: b.y))
      }
      if let style {
        var curve = Path(), arrows = Path()
        draw(&curve)
        if style.direction != .none { arrows.addEdgeArrow(at: b, towardRight: direction > 0) }
        if style.direction == .both { arrows.addEdgeArrow(at: a, towardRight: direction < 0) }
        styled.append((curve, arrows, style))
      } else if emphasized { draw(&active) } else { draw(&background) }
    }
    for edge in visibility.connections(in: worldViewport(coverage)) where !edge.citation {
      if let (from, to) = visibleEndpoints(edge) { add(from.id, to.id, history: edge.history, style: edge.style) }
    }
    return ZStack {
      if !boardParents.isEmpty { boardBranches(candidates, overviewFrames: frames) }
      background.stroke(AtlasPalette.umber.opacity(focusedScope == nil ? 0.39 : 0.16), lineWidth: 0.8)
      active.stroke(AtlasPalette.linkGold.opacity(0.85), lineWidth: 1.2)
      if !styled.isEmpty {
        Canvas { context, _ in
          for line in styled {
            let ink = GraphicsContext.Shading.color(line.style.ink.color)
            context.stroke(line.curve, with: ink, style: StrokeStyle(lineWidth: 1.1, dash: line.style.dashed ? [4, 3] : []))
            context.stroke(line.arrows, with: ink, lineWidth: 1.1)
          }
        }
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }

  func edgeInspector(_ edge: MapEdge) -> some View {
    let pair = edge.resolvedEntrances(defaults: endpoint)
    let ink = edge.history ? Color(red: 0.565, green: 0.420, blue: 0.255) : AtlasPalette.blueInk
    return VStack(alignment: .leading, spacing: 8) {
      // Compact editorial header with secondary edit/manage actions tucked cleanly on the right
      HStack(spacing: 6) {
        Circle().fill(ink).frame(width: 7.5, height: 7.5)
        Text(edge.relationVersion != nil
          ? [pair.from.map(title), pair.to.map(title)].compactMap { $0 }.joined(separator: " · ") : edge.label)
          .lineLimit(1)
          .font(AtlasTypeface.reading.font(16).weight(.semibold))
          .foregroundStyle(AtlasPalette.ink)
        Spacer(minLength: 4)
        if edge.relationVersion != nil {
          Button { removeRelation(edge) } label: { Image(systemName: "trash") }
            .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Canvas.移除连线).help(AtlasL10n.Canvas.移除连线)
        }
        Button {
          withAnimation(AtlasMotion.surface(reduceMotion)) { inspected = nil }
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(AtlasPalette.umber)
            .frame(width: 24, height: 24)
        }
        .buttonStyle(AtlasChipButtonStyle())
        .accessibilityLabel(AtlasL10n.Canvas.关闭)
      }

      PaperRule()

      if edge.relationVersion == nil {
        Text((pair.from.map(title) ?? AtlasL10n.Canvas.卡片已移除) + (edge.directed ? " → " : " ↔ ")
        + (pair.to.map(title) ?? AtlasL10n.Canvas.卡片已移除))
        .font(AtlasTypeface.reading.font(12)).lineLimit(2).foregroundStyle(AtlasPalette.umber)
      }
      if edge.relationVersion != nil {
        CanvasEdgeControls(style: edge.strokeStyle) { value in
          update { try store.setEdgeStyle(value, for: edge) }
        }
        CanvasRelationFields(edge: edge, compact: true) { kind, note, reversed in
          update {
            try store.reviseMapRelation(edge, kind: kind, explanation: note, reverse: reversed)
            showUndoNotice(AtlasL10n.Canvas.已更新连线)
          }
        }.id(edge.relationVersion)
      }

      // Single clean primary/secondary footer row
      HStack(spacing: 8) {
        if let version = edge.relationVersion {
          Button(AtlasL10n.Canvas.就这条关系提问) {
            let previous = question?.id
            compose(relationVersion: version)
            if let current = question?.id, current != previous { inspected = nil }
          }
          .buttonStyle(PaperButton(primary: true, compact: true))

          Button(AtlasL10n.Canvas.查看依据) { s.perform { inspected = nil; s.relationSource = try store.canvasRelationSource(version: version) } }
            .buttonStyle(PaperButton(compact: true))
            .accessibilityLabel(AtlasL10n.Canvas.查看关系依据)
        }
        Spacer(minLength: 0)
        if let run = s.runs.first(where: { $0.turnID == edge.to && (edge.toVersion == nil || $0.versionID == edge.toVersion) }) {
          Button(edge.history ? AtlasL10n.Canvas.打开追问 : AtlasL10n.Canvas.阅读回答) {
            inspected = nil
            if let entry = pair.to {
              rememberLocation()
              if regionTree.collapsedOwner(of: entry.regionID) != nil { revealAncestors(of: entry.regionID) }
              focusEntry(entry, runID: run.id)
            } else { openReader(.task(run.id)) }
          }
          .buttonStyle(PaperButton(primary: edge.relationVersion == nil, compact: true))
          .accessibilityLabel(edge.history ? AtlasL10n.Canvas.打开这条追问 : AtlasL10n.Canvas.阅读回答)
        } else if let entry = pair.to, item(entry)?.kind == .question {
          Button(AtlasL10n.Canvas.打开这个问题) {
            inspected = nil
            rememberLocation()
            openOnMap(entry.target, preferred: entry.id)
          }
          .buttonStyle(PaperButton(primary: edge.relationVersion == nil, compact: true))
        }
      }
    }
    .padding(15)
    .frame(width: 352)
    .paperSheet(cornerRadius: 13, elevated: true)
  }

  // MARK: - Creating and editing relations

  func handleDirectConnectChanged(
    source: MapEntry,
    side: ConnectAnchorSide,
    point: CGPoint,
    onScreen: [MapEntry]
  ) {
    let target = CanvasDirectConnectGeometry.magneticTarget(
      at: point,
      excluding: source.id,
      entries: onScreen,
      frameForEntry: frame
    )
    directConnectDrag = CanvasDirectConnectDrag(
      sourceEntryID: source.id,
      anchorSide: side,
      currentPoint: point,
      hoveredTargetEntryID: target?.id
    )
  }

  func handleDirectConnectEnded(source: MapEntry, point: CGPoint, onScreen: [MapEntry]) {
    let target = CanvasDirectConnectGeometry.magneticTarget(
      at: point,
      excluding: source.id,
      entries: onScreen,
      frameForEntry: frame
    )
    directConnectDrag = nil
    hoveredConnectEntry = nil
    if let target { connect(source, target); return }
    guard CGRect(origin: .zero, size: canvasSize).contains(point),
      !frame(source).insetBy(dx: -14, dy: -14).contains(point) else { return }
    s.perform {
      let next = try store.addLinkedCard(from: source, material: relationInput(source), at: worldPoint(point))
      update()
      select(next)
      boardDetail = .init(entry: next, editing: true)
    }
  }

  func connect(_ source: MapEntry, _ target: MapEntry) {
    guard source.target != target.target else { return }
    focusLayout()
    withAnimation(AtlasMotion.surface(reduceMotion)) {
      update {
        let first = try relationInput(source)
        let second = try relationInput(target)
        try store.relate(first, second, as: .related_to, reason: "",
          entrances: (source.id, target.id))
        showUndoNotice(AtlasL10n.Canvas.已建立连线)
      }
    }
    connectFrom = nil
    pulseArrival(target.id)
  }

  private func removeRelation(_ edge: MapEdge) {
    focusLayout()
    update {
      try store.removeMapRelation(edge)
      showUndoNotice(AtlasL10n.Canvas.已移除连线)
    }
  }

  private func relationInput(_ entry: MapEntry) throws -> MapRelationMaterial {
    if entry.board != nil, let version = try store.writing(id: entry.target).currentVersionID {
      return .writing(id: entry.target, version: version)
    }
    if let run = run(entry), run.version != nil {
      return .answer(run)
    }
    if let file = file(entry) {
      let selected = mapPDFSelection[entry.id].flatMap { $0.versionID == file.versionID ? $0 : nil }
      return .pdf(file, selection: selected)
    }
    let item = try store.writing(id: entry.target)
    if item.kind != .markdown, item.draft == nil, let version = try store.writingVersions(item).first {
      return .writing(id: item.id, version: version.id)
    }
    let state = try store.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(entry.id))
    guard item.kind == .markdown, let id = state?.pinnedVersion ?? (item.draft == nil ? item.currentVersionID : nil)
    else { throw AtlasStoreError.invalid(AtlasL10n.Feedback.请先保存这份笔记) }
    var parts = [WritingSelection]()
    if readingEntry(entry), state?.editing != true {
      let key = "markdown.selection." + CanvasWritingState.positionPrefix(entry.id) + id
      parts = try store.readViewState(WritingPreview.Coordinator.SelectionBookmark.self, key: key)?.parts ?? []
    }
    return .markdown(documentID: item.id, versionID: id, selection: parts)
  }

  // MARK: - Threads and branches

  func showsEntrance(_ id: String) -> Bool {
    !hiddenBranches.contains(id)
  }

  private func visibleEndpoints(_ edge: MapEdge) -> (MapEntry, MapEntry)? {
    guard !edge.citation || focusedThread != nil, let pair = edge.entrances(defaults: endpoint),
      showsEntrance(pair.0.id), showsEntrance(pair.1.id) else { return nil }
    return pair
  }

  private func showsEdge(_ edge: MapEdge) -> Bool { visibleEndpoints(edge) != nil }

  func refreshThreads() {
    if let id = focusedThread, !entries.contains(where: { $0.id == id }) { focusedThread = nil }
    focusedScope = focusedThread.map(threads.focus)
    hiddenBranches = threads.hidden(by: foldedThreads)
    if let focusedScope {
      var ancestors = Set<String>()
      for entry in entries where focusedScope.contains(entry.id) {
        var parent = entry.regionID
        while let id = parent, ancestors.insert(id).inserted { parent = regionTree.regions[id]?.parentID }
      }
      threadRegions = ancestors
    } else { threadRegions = nil }
    if focusedThread != nil || !hiddenBranches.isEmpty {
      threadMap = map?.filtering(entrances: { showsEntrance($0.id) && (focusedScope?.contains($0.id) ?? true) }, edges: showsEdge, includingCitations: focusedThread != nil)
    } else { threadMap = nil }
    snapshotID = UUID()
    selection = selection.filter(showsEntrance)
    selectedRegions = selectedRegions.filter { threadRegions?.contains($0) ?? true }
    if let inspected, !showsEdge(inspected) { self.inspected = nil }
  }

  func setThreadFocus(_ id: String?, moveCamera: Bool = true) {
    guard id != focusedThread else { return }
    let before = focusedScope
    if before == nil, id != nil { preFocusCamera = gestureCamera.target ?? camera }
    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.36)) {
      focusedThread = id
      refreshThreads()
    }
    if moveCamera, let scope = focusedScope ?? before {
      let subject = entries.filter { scope.contains($0.id) && showsEntrance($0.id) }
      let bounds = subject.reduce(CGRect.null) { $0.union(reserved($1)) }
      if id != nil, let target = framedCamera(bounds, inset: 70, maxZoom: 1.1) {
        glideCamera(to: target, duration: 0.36)
      } else if id == nil, let prior = preFocusCamera {
        glideCamera(to: prior, duration: 0.36)
      }
    }
    if id == nil { preFocusCamera = nil }
  }

  func toggleThreadFocus() {
    setThreadFocus(focusedThread == nil ? (selection.count == 1 ? selection.first : focusedReader) : nil)
  }

  private func setFoldedThreads(_ ids: Set<String>) {
    guard foldedThreads != ids else { return }
    s.perform {
      try store.saveViewState(ids.sorted(), key: "map.folded-follow-ups")
      foldedThreads = ids
      refreshThreads()
    }
  }

  func toggleBranchFold(_ entry: MapEntry) {
    let children = threads.descendants(of: [entry.id])
    guard !children.isEmpty else { return }
    let opening = foldedThreads.contains(entry.id)
    let next = opening ? foldedThreads.subtracting([entry.id]) : foldedThreads.union([entry.id])
    let revealed = opening ? hiddenBranches.subtracting(threads.hidden(by: next)) : []
    let sizes = layoutSizes()
    let apply = {
      withAnimation(AtlasMotion.layout(reduceMotion)) {
        update {
          try store.setCanvasBranchFolds(next, reopening: revealed, sizes: sizes)
          foldedThreads = next
        }
      }
    }
    if opening { apply() }
    else { changePresentation(hiding: children.contains, apply: apply) }
  }

  /// Explicit navigation reveals the destination before it moves the camera.
  func revealThreadEntrance(_ id: String) {
    setFoldedThreads(foldedThreads.subtracting(threads.ancestors(of: id)))
    if focusedScope?.contains(id) == false { setThreadFocus(nil) }
  }

  func followUpLaunched(from source: String?, to id: String) {
    guard let source else {
      if focusedThread != nil { setThreadFocus(nil) }
      return
    }
    setFoldedThreads(foldedThreads.subtracting([source]).subtracting(threads.ancestors(of: id)))
    if focusedScope?.contains(id) == false { setThreadFocus(source) }
  }

  func triggerBranchDrawIn(targetID: String) {
    branchRevealTask?.cancel()
    guard !reduceMotion else {
      emergingBranchTarget = nil
      branchReveal = 1
      return
    }
    emergingBranchTarget = targetID
    branchReveal = 0
    withAnimation(.easeOut(duration: 0.24)) {
      branchReveal = 1
    }
    branchRevealTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(320))
      guard !Task.isCancelled else { return }
      emergingBranchTarget = nil
      branchReveal = 1
    }
  }

  var focusAnchorID: String? {
    focusedReader ?? (selection.count == 1 ? selection.first : nil)
  }

  /// Principle 3: directly connected sources and branches of the currently focused subject.
  func connectedToFocus(_ entryID: String) -> Bool {
    guard let anchor = focusAnchorID else { return false }
    return connectedEntrances[anchor]?.contains { $0.id == entryID } == true
  }

  func threadOpacity(_ id: String) -> Double { focusedScope?.contains(id) == false ? 0.16 : 1 }

  func canBranch(_ entry: MapEntry) -> Bool {
    if let run = run(entry) { return !(s.answerStream(run.id)?.value ?? run.answer).isEmpty }
    return file(entry) != nil || item(entry)?.currentVersionID != nil
      || webPages[entry.target] != nil || projections[entry.target] != nil
  }

  func branchFromCard(_ entry: MapEntry, initialText: String = "") {
    guard !collecting else { return }
    s.perform {
      if let run = run(entry) {
        compose(from: entry, wholeAnswer: run.id, wholeCard: true, initialText: initialText)
      } else if let page = entry.page {
        let reference = try store.capturePDFPage(versionID: page.version, page: page.index, includePageText: true)
        compose(from: entry, reference: reference, wholeCard: true, initialText: initialText)
      } else {
        let state = try store.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(entry.id))
        guard let version = file(entry)?.versionID ?? state?.pinnedVersion ?? item(entry)?.currentVersionID
          ?? webPages[entry.target]?.version ?? projections[entry.target]?.versionID else { return }
        let reference = try store.referenceCanvasMaterial(version: version, target: entry.target)
        compose(from: entry, reference: reference, wholeCard: true, initialText: initialText)
      }
    }
  }

  @ViewBuilder func threadActions(_ entry: MapEntry, in viewport: CGRect) -> some View {
    let folded = foldedThreads.contains(entry.id)
    let count = folded ? threads.descendants(of: [entry.id]).count : 0
    let open = hoveredEntry == entry.id || selection.contains(entry.id)
    let box = frame(entry).offsetBy(dx: previewOffset(entry).width, dy: previewOffset(entry).height)
    if box.intersects(viewport), (open && threads.hasChildren(entry.id)) || count > 0 {
      let label = folded ? AtlasL10n.Canvas.展开个追问("\(count)") : AtlasL10n.Canvas.折叠下游追问
      Button { toggleBranchFold(entry) } label: {
        Group {
          if folded { Text("+\(count)").monospacedDigit() }
          else { Image(systemName: "minus") }
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 6).frame(minWidth: 24, minHeight: 24)
        .background(folded ? AtlasPalette.gold : AtlasPalette.paper, in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.umber.opacity(0.52), lineWidth: 0.75) }
      }
      .buttonStyle(.plain).foregroundStyle(AtlasPalette.ink)
      .accessibilityLabel(label).help(label).accessibilityIdentifier("canvas.fold." + entry.id)
      .shadow(color: AtlasPalette.umber.opacity(0.18), radius: 3, y: 1)
      .fixedSize()
      .position(x: min(viewport.maxX - 20, box.maxX - 3), y: max(22, box.minY + min(42, box.height * 0.24)))
    }
  }
}
