import Foundation
import Testing
@testable import AtlasCore

struct CanvasArrangementTests {
  private func clear(_ frames: [CGRect], gap: CGFloat = 24, source: SourceLocation = #_sourceLocation) {
    for (index, frame) in frames.enumerated() {
      for other in frames.dropFirst(index + 1) {
        let overlap = frame.insetBy(dx: -gap, dy: -gap).intersection(other)
        #expect(overlap.width * overlap.height == 0, sourceLocation: source)
      }
    }
  }

  private func workspace(_ body: (AtlasStore) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(AtlasStore(directory: directory))
  }

  private func writing(_ store: AtlasStore, _ title: String, _ point: CGPoint) throws -> (WritingItem, MapEntry) {
    let draft = try store.createWriting(.markdown, canvasOrigin: point, initialText: "# " + title)
    let written = try store.publishWriting(draft, blocks: [.init(kind: "paragraph", start: 0, end: title.count, text: title)])
    return (written, try #require(store.atlasMap().entries.first { $0.target == written.id }))
  }

  @Test func denseModulesWrapLanesKeepProseAndReserveEveryFigure() throws {
    let story = String(repeating: "潮池住着两位潜水员。潮水退去后，他们必须一起穿过刺池。", count: 15)
    let branches = (1...5).map { n in
      "## 能力\(n) <!-- atlas:b\(n) -->\n- [核心][联动] 刺池接力：先浮水，再向后出拳。 <!-- atlas:d\(n) -->\n- [TODO][风险] 落点：检查出口。\n  - 观察刺池边缘"
    }.joined(separator: "\n")
    let markdown = """
      # 三项能力 <!-- atlas:game -->
      \(story)

      \(story)
      \(branches)

      ```mermaid
      %% title: 三项能力联动循环
      flowchart LR
        A --> B
      ```

      **去重对照**
      | 能力 | 边界 |
      | --- | --- |
      | 河豚 | \(story) |

      ![参考图](sea.png)
      # 小模块
      ## 单机制
      - 一个条目
      """
    let source = BoardSource(id: "", version: "", title: "", body: markdown, images: ["sea.png": "asset"])
    let structure = try BoardDocumentParser.parse(source, moduleHeadingLevel: 1)
    let layout = BoardLayoutEngine.arrange(structure, at: .zero, avoiding: [])
    clear(Array(layout.nodes.values), gap: 0)
    clear(Array(layout.modules.values), gap: 0)
    let headers = try (1...5).map { try #require(layout.nodes["id/b\($0)"]) }
    #expect(headers[0].minY == headers[2].minY)
    #expect(headers[1].minX - headers[0].maxX == 28)
    #expect(headers[3].minX == headers[0].minX && headers[3].minY > headers[0].maxY)
    #expect(headers[4].minY == headers[3].minY)
    for i in 1...5 {
      let first = try #require(layout.nodes["id/d\(i)"])
      let header = headers[i - 1]
      #expect(first.minX == header.minX && first.width == header.width && first.minY - header.maxY == 15)
    }
    let nodes = structure.nodes
    let card = try #require(nodes.first { $0.key == "id/d1" })
    #expect(card.tags.map(\.name) == ["核心", "联动"])
    #expect(card.title == "刺池接力" && card.body == "先浮水，再向后出拳。")
    #expect(nodes.first { $0.role == .note }?.tags.map(\.name) == ["待定", "风险"])
    let root = try #require(nodes.first)
    #expect(root.isNarrative && root.body == story + "\n\n" + story)
    #expect((340...420).contains(root.preferredSize.width) && root.preferredSize.height > 200)
    #expect(nodes.first { $0.role == .diagram }?.title == "三项能力联动循环")
    #expect(nodes.first { $0.role == .table }?.title == "去重对照")
    for figure in nodes.filter({ $0.role.isFigure }) {
      let frame = try #require(layout.nodes[figure.key])
      #expect(frame.width >= 460 && frame.minY > headers[4].maxY)
      if figure.role == .table { #expect(frame.height > 300) }
    }
    let small = try #require(nodes.first { $0.title == "小模块" })
    let single = try #require(nodes.first { $0.title == "单机制" })
    let singleFrame = try #require(layout.nodes[single.key])
    let smallFrame = try #require(layout.nodes[small.key])
    #expect(singleFrame.minX > smallFrame.maxX)
  }

  @Test func automaticWritingsClearKeptQuestionAndRespectExplicitOrigin() throws {
    try workspace { store in
      let draft = try store.beginCanvasQuestion(x: 64, y: 72, text: "潮汐如何变化？")
      let question = try store.keepCanvasQuestion(draft)
      let notes = try (1...3).map { try store.createWriting(.markdown, canvasOrigin: nil, initialText: "# 记录 \($0)") }
      let entries = try store.atlasMap().entries
      #expect(entries.count == 4)
      #expect(Set(entries.map(\.target)) == Set([question.id] + notes.map(\.id)))
      let first = try #require(entries.first { $0.target == question.id })
      #expect(CanvasFootprint.reserved(first).size == CanvasFootprint.question)
      clear(entries.map { CanvasFootprint.displayed($0) }, gap: 36)
      clear(entries.map { CanvasFootprint.reserved($0) }, gap: 36)

      let origin = CanvasFootprint.displayed(first).origin
      let explicit = try store.createWriting(.markdown, canvasOrigin: origin)
      let placed = try #require(store.atlasMap().entries.first { $0.target == explicit.id })
      #expect(CanvasFootprint.displayed(placed).origin == origin)
    }
  }

  @Test func automaticPlacementReservesResizedCardsOnlyOnTheCurrentCanvas() throws {
    try workspace { store in
      let origin = CGPoint(x: 64, y: 72)
      _ = try store.createWriting(.markdown, canvasOrigin: origin)
      let board = store.canvas(try store.createCanvasView(title: "观察").id)
      _ = try board.createWriting(.markdown)
      let note = try #require(board.atlasMap().entries.first)
      #expect(CanvasFootprint.reserved(note).origin == origin)
      try board.toggleMapEntry(note)
      let expanded = try #require(board.atlasMap().entries.first)
      try board.resizeMapEntry(expanded, width: 780, height: 620)
      _ = try board.createWriting(.markdown)
      let draft = try board.beginCanvasQuestion(x: origin.x, y: origin.y, text: "下一步？")
      _ = try board.keepCanvasQuestion(draft)
      let entries = try board.atlasMap().entries
      #expect(entries.count == 3)
      clear(entries.map { CanvasFootprint.reserved($0) }, gap: 36)
      #expect(try store.atlasMap().entries.count == 1)
    }
  }

  @Test func fourFollowUpsShareTheRightColumnAndUndoRemovesOnlyTheLastEntrance() throws {
    try workspace { store in
      let (writing, parent) = try writing(store, "航线", CGPoint(x: 60, y: 90))
      let version = try #require(writing.currentVersionID)
      let ref = try store.referenceCanvasMaterial(version: version, target: writing.id)
      var childIDs = [String]()
      for step in 1...4 {
        let draft = try store.beginCanvasQuestion(x: 0, y: 0, text: "追问 \(step)",
          sourcePlacementID: parent.id, reference: ref, automaticBranchPlacement: true)
        childIDs.append(try store.keepCanvasQuestion(draft).id)
      }
      let cards = try store.atlasMap().entries.filter { childIDs.contains($0.target) }.map { CanvasFootprint.displayed($0) }
      #expect(cards.count == 4)
      #expect(Set(cards.map(\.minX)) == [CanvasFootprint.reserved(parent).maxX + CanvasFootprint.columnGap])
      #expect(cards.map(\.minY).sorted() == cards.map(\.minY))
      clear(cards + [CanvasFootprint.displayed(parent)], gap: 36)
      #expect(try store.replayMapEdit(redo: false))
      #expect(try store.atlasMap().entries.count == 4)
      #expect(try store.replayMapEdit(redo: true))
      #expect(try store.atlasMap().entries.count == 5)
    }
  }

  @Test func expansionMovesTheCollisionChainAndOneUndoRestoresSizesAndPositions() throws {
    try workspace { store in
      let (_, initial) = try writing(store, "航线复盘", CGPoint(x: 40, y: 48))
      let (_, lower) = try writing(store, "旧日志", CGPoint(x: 40, y: 205))
      let (_, port) = try writing(store, "港口观察", CGPoint(x: 350, y: 239))
      try store.toggleMapEntry(initial)
      try store.toggleMapEntry(lower)
      try store.toggleMapEntry(port)
      let before = try store.atlasMap().entries
      let upper = try #require(before.first { $0.id == initial.id })
      try store.setCanvasReading(upper, expanded: true, sizes: [:], openingSize: CanvasFootprint.reserved(upper).size)
      let after = try store.atlasMap().entries
      clear(after.map { CanvasFootprint.displayed($0) })
      #expect(after.first { $0.id == upper.id }?.y == upper.y)
      #expect(after.first { $0.id == lower.id }?.y != lower.y)
      #expect(after.first { $0.id == port.id }?.y != port.y || after.first { $0.id == port.id }?.x != port.x)
      #expect(try store.replayMapEdit(redo: false))
      #expect(try store.atlasMap().entries == before)
      #expect(try store.replayMapEdit(redo: true))
      #expect(try store.atlasMap().entries == after)
    }
  }

  @Test func reversedAndInterleavedNodesStayInsideTheirGroupWithSafetyMargins() throws {
    func node(_ key: String, _ parent: String?, _ role: BoardNode.Role) -> BoardNode {
      BoardNode(key: key, parent: parent, role: role, title: key, body: key, tags: [],
        anchor: .init(heading: key, line: 0, quote: key))
    }
    let nodes = [node("root", nil, .module), node("a", "root", .outline), node("mid", "a", .outline),
      node("large", "mid", .diagram), node("b", "root", .image), node("small", "b", .note),
      node("other", nil, .module), node("other-child", "other", .outline)]
    for order in [nodes, nodes.reversed().map { $0 }, [nodes[3], nodes[6], nodes[1], nodes[5], nodes[4], nodes[0], nodes[7], nodes[2]]] {
      let layout = BoardLayoutEngine.arrange(.init(nodes: order, relations: []), at: .zero, avoiding: [])
      #expect(layout.nodes.count == nodes.count)
      clear(Array(layout.nodes.values))
      clear(Array(layout.modules.values))
      for node in nodes {
        let group = try #require(layout.modules[node.key.hasPrefix("other") ? "other" : "root"])
        let safe = CGRect(x: group.minX + BoardLayoutEngine.padding, y: group.minY + BoardLayoutEngine.header,
          width: group.width - BoardLayoutEngine.padding - BoardLayoutEngine.trailingPadding,
          height: group.height - BoardLayoutEngine.header - BoardLayoutEngine.bottomPadding)
        #expect(safe.contains(try #require(layout.nodes[node.key])))
      }
    }
  }

  @Test func masonryBalancesMeasuredSubtreesAndClearsExistingContent() throws {
    let origin = CGPoint(x: -100, y: 72)
    let long = String(repeating: "长标题", count: 8)
    let prose = String(repeating: "风势改变时重新分配风压。", count: 9)
    for count in [3, 4, 6] {
      let markdown = (1...count).map { index in
        """
        # 模块\(index) <!-- atlas:r\(index) -->
        - 简短 <!-- atlas:s\(index) -->
        - \(long)：\(prose) <!-- atlas:l\(index) -->
        - [TODO] 风险：\(prose) <!-- atlas:n\(index) -->
        """ + (index == 3 ? "\n- 更多机制\n  - 更深一级" : "")
      }.joined(separator: "\n")
      let source = BoardSource(id: "doc", version: "one", title: "航行", body: markdown)
      let tree = try BoardDocumentParser.parse(source, moduleHeadingLevel: 1)
      let blocker = CGRect(x: -80, y: 50, width: 4600, height: 3700)
      for obstacles in [[], [blocker]] {
        let layout = BoardLayoutEngine.arrange(tree, at: origin, avoiding: obstacles)
        let groups = Array(layout.modules.values)
        #expect(groups.count == count)
        #expect(layout.nodes.count == tree.nodes.count)
        let columns = Dictionary(grouping: groups, by: \.minX)
        #expect(columns.count == (count <= 3 ? 1 : 2))
        let left = try #require(columns[origin.x])
        if count > 3 {
          let rightX = try #require(left.map(\.maxX).max()) + BoardLayoutEngine.moduleColumnGap
          #expect(columns[rightX] != nil)
          #expect(layout.modules["id/r1"]?.minX == origin.x)
          #expect(layout.modules["id/r2"]?.minX == rightX)
          if count == 6 { #expect(layout.modules["id/r5"]?.minX == rightX) }
        }
        for column in columns.values {
          let rows = column.sorted { $0.minY < $1.minY }
          for (previous, next) in zip(rows, rows.dropFirst()) {
            #expect(next.minY - previous.maxY == BoardLayoutEngine.moduleRowGap)
          }
        }
        clear(groups + obstacles, gap: 0)
        clear(Array(layout.nodes.values) + obstacles, gap: 0)
        var groupFor = [String: CGRect]()
        for item in tree.nodes {
          let group = try #require(layout.modules[item.key] ?? item.parent.flatMap { groupFor[$0] })
          groupFor[item.key] = group
          let frame = try #require(layout.nodes[item.key])
          #expect(frame.size == item.preferredSize)
          #expect(group.contains(frame))
        }
        #expect(layout.nodes["id/s1"]?.height == 58)
        #expect(try #require(layout.nodes["id/l1"]).height > 68)
        #expect(try #require(layout.nodes["id/n1"]).height > 96)
      }
    }
  }

  @Test func appendingToBoardMovesTheNextGroupAndItsContentsThenUndoRestoresThem() throws {
    try workspace { store in
      let original = "# 航海\n\n## 出航\n\n- 潮汐\n\n## 观察\n\n- 港口"
      let draft = try store.createWriting(.markdown, canvasOrigin: nil, initialText: original)
      let item = try store.publishWriting(draft, blocks: [])
      let source = try store.boardSource(id: item.id)
      let initial = try store.planBoard(source: source)
      _ = try store.applyBoard(initial, selected: Set(initial.changes.filter(\.selectedByDefault).map(\.id)), at: .zero)
      let first = try #require(try store.atlasMap().entries.first { $0.board?.role == .module })
      let group = try #require(first.regionID)
      let initialGroups = try store.canvasRegions()
      let lower = try #require(initialGroups.sorted { $0.frame.minY < $1.frame.minY }.last)
      #expect(lower.id != group)
      for _ in 0..<3 { _ = try store.addBoardChild(of: first, asChild: true) }
      let beforeLast = try store.canvasRegions()
      _ = try store.addBoardChild(of: first, asChild: true)
      let updated = try store.canvasRegions()
      clear(updated.map(\.frame))
      let moved = try #require(updated.first { $0.id == lower.id })
      #expect(moved.frame.minY > lower.frame.minY)
      let all = try store.atlasMap().entries
      clear(all.filter { $0.board != nil }.map { CanvasFootprint.reserved($0) })
      #expect(all.filter { $0.regionID == moved.id }.allSatisfy { moved.frame.contains(CanvasFootprint.reserved($0)) })
      #expect(try store.replayMapEdit(redo: false))
      #expect(try store.canvasRegions().map(\.frame) == beforeLast.map(\.frame))
    }
  }
}
