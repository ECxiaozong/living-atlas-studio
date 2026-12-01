import AppKit
import Combine
@testable import AtlasCore
import AtlasIPC
@testable import LivingAtlas
import PDFKit
import ScreenCaptureKit
import SwiftUI
import Testing
import WebKit

@MainActor struct LivingDesignBoardTests {
  private var samples: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("验证/活设计画板_v11/样本")
  }

  private func importDoc(_ url: URL, store: AtlasStore, at point: CGPoint? = nil) throws -> WritingItem {
    let bytes = try Data(contentsOf: url)
    let doc = try BoardImportedDocument.decode(bytes, filename: url.lastPathComponent)
    let parsed = try WrittenMarkdown.parse(doc.markdown)
    return try store.importBoardDocument(from: url, original: bytes, document: doc, blocks: parsed.blocks.map(\.content), canvasOrigin: point)
  }

  private func firstBoard(_ store: AtlasStore, at point: CGPoint = CGPoint(x: 30, y: 55)) throws -> (WritingItem, BoardSyncPlan) {
    let v1 = try importDoc(samples.appendingPathComponent("徽章与奖励体系-v1.md"), store: store)
    let plan = try store.planBoard(source: store.boardSource(id: v1.id))
    _ = try store.applyBoard(plan, selected: defaults(plan), at: point)
    return (v1, plan)
  }

  private func defaults(_ plan: BoardSyncPlan) -> Set<String> {
    Set(plan.changes.filter(\.selectedByDefault).map(\.id))
  }

  @Test func documentExpansionCreatesCanvasOnlyOnApplyAndSyncFollowsItsBoard() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let (document, _) = try firstBoard(store)
    let initial = try store.atlasMap().entries
    let plan = try store.planBoard(source: store.boardSource(id: document.id))
    let canvas = UUID().uuidString
    #expect(throws: AtlasStoreError.self) { try store.applyBoard(plan, selected: ["unknown"], at: .zero, newCanvasID: canvas) }
    #expect(try store.canvasViews().count == 1)
    _ = try store.applyBoard(plan, selected: defaults(plan), at: .zero, newCanvasID: canvas)
    #expect(try store.atlasMap().entries == initial)
    let remote = store.canvas(canvas)
    let sticky = try remote.addBoardNote(at: CGPoint(x: 1600, y: 40))
    let next = try importDoc(samples.appendingPathComponent("徽章与奖励体系-v2.md"), store: store)
    let sync = try store.planBoard(source: store.boardSource(id: next.id), updating: plan.boardID)
    #expect(sync.canvasID == canvas)
    _ = try store.applyBoard(sync, selected: defaults(sync), at: .zero)
    let entries = try remote.atlasMap().entries
    #expect(entries.contains(sticky))
    #expect(entries.contains { $0.board?.sourceKey == "id/weekend" })
    #expect(!(try store.atlasMap().entries.contains { $0.board?.sourceKey == "id/weekend" }))
  }

  @Test func offlineTreeLayoutSyncProtectsManualWorkAndReplaysAtomically() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let (v1, initial) = try firstBoard(store)
    var entries = try store.atlasMap().entries.filter { $0.board != nil }
    func rect(_ item: MapEntry) -> CGRect { CanvasFootprint.reserved(item) }
    #expect(entries.count == initial.structure.nodes.count)
    let initialRegions = try store.canvasRegions()
    #expect(initialRegions.count == 3)
    let table = try #require(entries.first { $0.board?.role == .table })
    #expect(rect(table).height == BoardTable.chromeHeight + 4 * BoardTable.rowHeight)
    #expect(BoardTable("|  | 航线\\|星砂 |  |\n| --- | --- | --- |\n| 1 | 2 | 3 |").rows[0] == ["", "航线|星砂", ""])
    let longTable = BoardTable("| 标题 |\n| --- |\n" + (0..<24).map { "| \($0) |" }.joined(separator: "\n"))
    #expect(longTable.rows.count == 25)
    #expect(longTable.height == BoardTable.chromeHeight + 25 * BoardTable.rowHeight)
    let roles = Set(entries.compactMap { $0.board?.role })
    #expect(roles.isSuperset(of: [.module, .outline, .image, .note, .table, .diagram]))
    for (index, entry) in entries.enumerated() {
      let region = try #require(initialRegions.first { $0.id == entry.regionID })
      #expect(region.frame.maxY - rect(entry).maxY >= BoardLayoutEngine.bottomPadding - 0.01)
      #expect(region.frame.maxX - rect(entry).maxX >= BoardLayoutEngine.trailingPadding - 0.01)
      #expect(!entries.dropFirst(index + 1).contains { rect($0).intersects(rect(entry)) })
    }
    let moved = try #require(entries.first { $0.board?.sourceKey == "id/first-voyage" })
    try store.moveMapEntries([moved], dx: 10, dy: 4)
    let children = try store.addBoardChild(of: try #require(try store.atlasMap().entries.first { $0.id == moved.id }), asChild: true)
    _ = try store.addBoardChild(of: children, asChild: false)
    let photo = try BoardImage.decode(Data(contentsOf: samples.appendingPathComponent("徽章二级页.png")))
    let pasted = try store.addBoardImage(photo, caption: "手工贴图", at: CGPoint(x: 1800, y: 50))
    let sticky = try store.addBoardNote(at: CGPoint(x: 1800, y: 360))
    try store.editBoardCard(sticky, title: "美术评审", body: "沿用远航手册的装裱边框。", tags: [.init("美术", .plum)])
    entries = try store.atlasMap().entries
    let childrenByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.target, $0) })
    let map = try store.atlasMap()
    let thread = CanvasThreads(map: map, endpoints: childrenByID)
    let parent = try #require(moved.board?.parent)
    #expect(thread.hidden(by: [parent, moved.id]).contains(children.id))
    #expect(thread.focus(moved.id).contains(parent))
    let v2 = try importDoc(samples.appendingPathComponent("徽章与奖励体系-v2.md"), store: store)
    entries = try store.atlasMap().entries
    let changed = try store.planBoard(source: store.boardSource(id: v2.id), updating: initial.boardID)
    #expect(changed.changes.filter { $0.kind == .added }.map(\.id) == ["id/weekend", "id/boss"])
    #expect(changed.changes.filter { $0.kind == .updated }.map(\.id) == ["id/daily-stardust"])
    #expect(changed.changes.filter { $0.kind == .removed }.map(\.id) == ["id/legacy-grant"])
    #expect(!defaults(changed).contains("id/legacy-grant"))
    let cards = try store.boardCards()
    let batch = try store.applyBoard(changed, selected: defaults(changed), at: .zero)
    #expect(batch != nil)
    let after = try store.atlasMap().entries
    let updatedRegions = try store.canvasRegions()
    for key in ["id/weekend", "id/boss"] {
      let added = try #require(after.first { $0.board?.sourceKey == key })
      let region = try #require(updatedRegions.first { $0.id == added.regionID })
      #expect(region.frame.maxY - rect(added).maxY >= BoardLayoutEngine.bottomPadding - 0.01)
      #expect(region.frame.maxX - rect(added).maxX >= BoardLayoutEngine.trailingPadding - 0.01)
    }
    for id in [moved.id, children.id, pasted.id, sticky.id] {
      #expect(after.first { $0.id == id } == entries.first { $0.id == id })
    }
    #expect(try store.boardCards()[sticky.target] == cards[sticky.target])
    let rule = try #require(after.first { $0.board?.sourceKey == "id/daily-stardust" })
    let meta = try #require(rule.board)
    #expect(meta.documentID == v2.id)
    #expect(meta.versionID == v2.currentVersionID)
    #expect(meta.anchor?.heading == "奖励档位")
    #expect(meta.anchor?.quote.contains("领取 4 次") == true)
    #expect(try store.writingVersions(store.writing(id: rule.target)).count == 2)
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: batch))
    #expect(try store.atlasMap().entries == entries)
    #expect(try store.boardCards() == cards)
    #expect(try store.replayMapEdit(redo: true, expectedBatchID: batch))
    #expect(try store.atlasMap().entries == after)
    #expect(try store.boardSource(id: v1.id).version == v1.currentVersionID)
  }

  @Test func officeImportsAndStrictSemanticProposal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let work = root.appendingPathComponent("office")
    try FileManager.default.createDirectory(at: work.appendingPathComponent("word/_rels"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: work.appendingPathComponent("word/media"), withIntermediateDirectories: true)
    let xml = """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><w:body>
        <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>徽章档位</w:t></w:r></w:p>
        <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>领取奖励：完成远航。</w:t></w:r></w:p>
        <w:tbl><w:tr><w:tc><w:p><w:r><w:t>积分</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>奖励</w:t></w:r></w:p></w:tc></w:tr>
        <w:tr><w:tc><w:p><w:r><w:t>120</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>星砂</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
        <w:p><w:r><w:drawing><a:blip r:embed="rImage"/></w:drawing></w:r></w:p></w:body></w:document>
        """
    try Data(xml.utf8).write(to: work.appendingPathComponent("word/document.xml"))
    let rel = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rImage" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/picture.png"/></Relationships>
        """
    try Data(rel.utf8).write(to: work.appendingPathComponent("word/_rels/document.xml.rels"))
    try FileManager.default.copyItem(at: samples.appendingPathComponent("徽章二级页.png"), to: work.appendingPathComponent("word/media/picture.png"))
    let docx = root.appendingPathComponent("徽章.docx")
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); zip.currentDirectoryURL = work
    zip.arguments = ["-rq", docx.path, "word"]
    try zip.run(); zip.waitUntilExit()
    #expect(zip.terminationStatus == 0)
    let store = try AtlasStore(directory: root.appendingPathComponent("atlas"))
    let item = try importDoc(docx, store: store)
    let source = try store.boardSource(id: item.id)
    #expect(source.body.contains("# 徽章档位"))
    #expect(source.body.contains("- 领取奖励"))
    #expect(source.images.count == 1)
    let shape = try BoardDocumentParser.parse(source)
    #expect(shape.nodes.contains { $0.role == .image })
    #expect(shape.nodes.contains { $0.role == .table })
    let data = try JSONEncoder().encode(shape)
    #expect(try BoardStructure.decodeModel(data, source: source) == shape)
    var extra = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    var nodes = try #require(extra["nodes"] as? [[String: Any]])
    nodes[0]["x"] = 400.0
    extra["nodes"] = nodes
    #expect(throws: AtlasStoreError.self) { try BoardStructure.decodeModel(JSONSerialization.data(withJSONObject: extra), source: source) }
    let fixtures = [
      ("数值.csv", "条件,奖励\n\"首次,清图\",20\n", "| 首次,清图 | 20 |", BoardNode.Role.table),
      ("数值.tsv", "条件\t奖励\n首次\t20\n", "| 首次 | 20 |", .table),
      ("策划.txt", "## 触发机制\n\n- 礼包：发放星砂", "礼包", .outline),
      ("配置.json", "{\"daily\":3}", "```json", .outline),
      ("配置.yaml", "daily: 3", "```yaml", .outline),
      ("回调.swift", "let reward = 20", "```swift", .outline),
      ("网页.html", "<h2>远航</h2><ul><li>领取星砂</li></ul>", "## 远航", .outline),
      ("流程.mmd", "flowchart LR\n A --> B", "```mermaid", .diagram),
    ]
    for (name, body, expected, kind) in fixtures {
      let url = root.appendingPathComponent(name)
      try Data(body.utf8).write(to: url)
      let item = try importDoc(url, store: store)
      let source = try store.boardSource(id: item.id)
      #expect(source.body.contains(expected))
      #expect(try BoardDocumentParser.parse(source).nodes.contains { $0.role == kind })
    }
    let rtf = try BoardImportedDocument.decode(Data("{\\rtf1\\ansi Voyage reward}".utf8), filename: "reward.rtf")
    #expect(rtf.markdown.contains("Voyage reward"))
  }

  @Test func imageOCRNativeSearchAndBackup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root.appendingPathComponent("first"))
    let image = try BoardImage.decode(Data(contentsOf: samples.appendingPathComponent("徽章二级页.png")))
    let prompt = try store.addBoardImage(image, caption: "航海图版", at: .zero)
    let fixture = try #require(NSBitmapImageRep(data: image.bytes))
    for (format, hint) in [(NSBitmapImageRep.FileType.jpeg, "jpeg"), (.gif, "gif"), (.tiff, "tiff")] {
      let bytes = try #require(fixture.representation(using: format, properties: [:]))
      let decoded = try BoardImage.decode(bytes, extensionHint: hint)
      #expect(abs(decoded.aspect - image.aspect) < 0.0001)
      if hint == "tiff" { #expect(decoded.mime == "image/png") }
    }
    let svg = Data("""
      <svg xmlns="http://www.w3.org/2000/svg" width="96" height="48"><rect width="96" height="48" fill="#2A4C5D"/></svg>
      """.utf8)
    let vector = try BoardImage.decode(svg, extensionHint: "svg")
    #expect(vector.bytes == svg)
    #expect(vector.aspect == 2)

    let index = try AtlasSearchIndex(store: store, cacheDirectory: root.appendingPathComponent("search"))
    #expect(try index.matches("VOYAGE").isEmpty)
    let text = try await BoardOCRQueue.shared.recognize(prompt, image: image, store: store)
    #expect(text.localizedCaseInsensitiveContains("VOYAGE"))
    #expect(text.contains("远航手册"))
    try store.saveBoardOCR(text, for: prompt)
    #expect(try store.boardSource(id: prompt.target).isOCR)
    #expect(try store.boardCards()[prompt.target]?.ocr == text)
    let note = try store.addBoardNote(at: CGPoint(x: 500, y: 80))
    try store.editBoardCard(note, title: "评审", body: "安排美术核对各档位边框。")
    let version = try #require(store.writing(id: prompt.target).currentVersionID)
    _ = try store.referenceCanvasMaterial(version: version, target: prompt.target)
    let hits = try index.matches("VOYAGE")
    let hit = try #require(hits.first { $0.objectID == prompt.target })
    #expect(try store.searchSource(hit, scope: .init()).fullText.contains("识别文字（OCR）"))
    let zip = root.appendingPathComponent("板.latlas")
    _ = try store.exportProject(to: zip)
    let dest = root.appendingPathComponent("opened")
    _ = try AtlasStore.restoreProject(from: zip, to: dest)
    let restored = try AtlasStore(directory: dest)
    #expect(try restored.atlasMap().entries == store.atlasMap().entries)
    #expect(try restored.readBoardImage(placement: prompt.id).bytes == image.bytes)
    #expect(try restored.boardCards()[note.target]?.body == "安排美术核对各档位边框。")
    #expect(try restored.replayMapEdit(redo: false))
    #expect(try restored.boardCards()[note.target]?.body == "")
  }

  @Test func agentCanSubmitOnlyReviewableBoardChangesInScope() throws {
    let root = URL(fileURLWithPath: "/private/tmp/lab-" + UUID().uuidString.prefix(10))
    defer { try? FileManager.default.removeItem(at: root) }
    let session = UserDefaults(suiteName: root.lastPathComponent)!
    defer { session.removePersistentDomain(forName: root.lastPathComponent) }
    let store = try AtlasStore(directory: root.appendingPathComponent("atlas"))
    let item = try importDoc(samples.appendingPathComponent("徽章与奖励体系-v1.md"), store: store)
    let paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
    let service = AtlasAgentService(paths: paths, preferences: session)
    defer { service.revoke() }
    service.attach(store: store)
    var grant = AtlasAgentGrant()
    grant.objects = [item.id]; grant.propose = true
    try service.authorize(grant, for: store)
    let result = try AgentClient.request(method: "board.submit", workspace: store.workspaceID,
      params: ["source": .string(item.id)], id: "board-request-1", paths: paths)
    #expect(result.result?.fields?["status"]?.text == "reviewable")
    let retry = try AgentClient.request(method: "board.submit", workspace: store.workspaceID,
      params: ["source": .string(item.id)], id: "board-request-1", paths: paths)
    #expect(retry.result?.fields?["id"]?.text == result.result?.fields?["id"]?.text)
    #expect(try store.boardSummaries().isEmpty)
    let proposal = try #require(try store.pendingBoardProposals().first)
    let plan = try store.previewBoardProposal(proposal)
    _ = try store.applyBoard(plan, selected: defaults(plan), at: .zero)
    let outside = try AgentClient.request(method: "board.list", workspace: store.workspaceID, params: [:], id: "board-list", paths: paths)
    #expect(try outside.result?.fields?["boards"]?.decoded([BoardSummary].self).isEmpty == true)
    grant.objects = nil
    try service.authorize(grant, for: store)
    let allowed = try AgentClient.request(method: "board.list", workspace: store.workspaceID, params: [:], id: "board-list", paths: paths)
    #expect(try allowed.result?.fields?["boards"]?.decoded([BoardSummary].self).count == 1)
  }

  @Test func semanticProposalRelationsShareTheBoardTransaction() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let item = try importDoc(samples.appendingPathComponent("徽章与奖励体系-v1.md"), store: store)
    let source = try store.boardSource(id: item.id)
    var proposed = try BoardDocumentParser.parse(source)
    let from = try #require(proposed.nodes.first { $0.key == "id/reward-chest" })
    let to = try #require(proposed.nodes.first { $0.key == "id/first-voyage" })
    proposed.relations = [.init(from: from.key, to: to.key, type: .depends_on, explanation: "宝箱进度在远航结算后更新。")]
    let structure = try BoardStructure.decodeModel(JSONEncoder().encode(proposed), source: source)
    let plan = try store.planBoard(source: source, structure: structure)
    let before = try store.atlasMap().entries
    _ = try store.applyBoard(plan, selected: defaults(plan), at: .zero)
    let applied = try store.atlasMap()
    let edge = try #require(applied.edges.first { $0.relationVersion != nil })
    #expect(edge.explanation == "宝箱进度在远航结算后更新。")
    #expect(edge.evidence.count == 2)
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: plan.id))
    #expect(try store.atlasMap().entries == before)
    #expect(try store.atlasMap().edges.isEmpty)
    #expect(try store.replayMapEdit(redo: true, expectedBatchID: plan.id))
    #expect(try store.atlasMap().edges.first?.relationVersion == edge.relationVersion)
  }

  @Test func answerStreamAndMarkdownPreviewLoadMermaidWhenNeeded() async throws {
    let raw = "```mermaid\nflowchart LR\n A[远航] --> B{满足条件} -->|满足| C[领取奖励]"
    let complete = raw + "\n```"
    let stream = CurrentValueSubject<String, Never>(raw)
    let window = NSWindow(contentRect: CGRect(x: 30, y: 70, width: 820, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let parsed = try WrittenMarkdown.parse(complete)
    var preview: WKWebView?
    let host = NSHostingView(rootView: HStack {
      AnswerReader(text: raw, streaming: true, stream: stream).frame(width: 390)
      WritingPreview(page: parsed, marks: [], focus: nil, onReady: { preview = $0 }, onSelect: { _ in }).frame(width: 390)
    })
    window.contentView = host
    window.orderFront(nil)

    func answer(in view: NSView) -> WKWebView? {
      if let web = view as? WKWebView, web.accessibilityIdentifier() == "canvas.reader.web" { return web }
      return view.subviews.lazy.compactMap { answer(in: $0) }.first
    }
    func state(_ view: WKWebView?, selector: String) async -> Bool {
      guard let view else { return false }
      return (try? await view.callAsyncJavaScript("return Boolean(document.querySelector(selector))",
        arguments: ["selector": selector], in: nil, contentWorld: .defaultClient)) as? Bool ?? false
    }
    func waitUntil(_ predicate: () async -> Bool) async throws -> Bool {
      let limit = ContinuousClock.now.advanced(by: .seconds(5))
      while ContinuousClock.now < limit {
        if await predicate() { return true }
        try await Task.sleep(for: .milliseconds(30))
      }
      return false
    }
    #expect(try await waitUntil { await state(answer(in: host), selector: "figure[data-mermaid=pending] pre") })
    #expect(try await waitUntil { await state(preview, selector: "figure[data-mermaid=rendered] svg") })
    stream.send(complete)
    #expect(try await waitUntil { await state(answer(in: host), selector: "figure[data-mermaid=rendered] svg") })
    for canvasReader in [preview, answer(in: host)] {
      let view = try #require(canvasReader)
      let ink = try await view.callAsyncJavaScript("""
        const svg = document.querySelector('figure[data-mermaid=rendered] svg');
        const color = (selector, property) => getComputedStyle(svg.querySelector(selector))[property];
        return {
          foreign: svg.querySelectorAll('foreignObject').length,
          text: color('g.node text', 'fill'),
          size: color('g.node text', 'fontSize'),
          textOpacity: color('g.node text', 'opacity'),
          node: color('g.node rect', 'stroke'),
          edge: color('.flowchart-link', 'stroke'),
          plate: color('.edgeLabel rect', 'fill'),
          bronze: !!svg.querySelector('[stroke="#8A6A38"]')
        };
        """, arguments: [:], in: nil, contentWorld: .defaultClient)
      let colors = try #require(ink as? [String: Any])
      #expect(colors["foreign"] as? Int == 0)
      #expect(colors["text"] as? String == "rgb(37, 44, 49)")
      #expect(colors["size"] as? String == "14px")
      #expect(colors["textOpacity"] as? String == "1")
      #expect(colors["node"] as? String == "rgb(42, 76, 93)")
      #expect(colors["edge"] as? String == "rgb(92, 74, 56)")
      #expect(colors["plate"] as? String == "rgb(250, 246, 237)")
      #expect(colors["bronze"] as? Bool == true)
    }
    stream.send("```mermaid\nwrong syntax\n```")
    #expect(try await waitUntil { await state(answer(in: host), selector: "figure[data-mermaid=error] pre") })
  }

  @Test func mermaidWorksOfflineAndUnclosedFenceKeepsSource() async throws {
    let raw = "```mermaid\nflowchart LR\n A[远航] --> B[领取奖励]"
    let pending = try WrittenMarkdown.parse(raw)
    #expect(pending.html.contains("data-mermaid=\"pending\""))
    #expect(try WrittenMarkdown.parse(raw + "\n```").html.contains("data-mermaid=\"ready\""))
    for diagram in [
      "%% title: 三项能力联动循环\nflowchart LR\n A[远航] --> B[领取奖励]",
      "sequenceDiagram\n Alice->>Bob: Reward",
      "stateDiagram-v2\n [*] --> Open",
      "classDiagram\n class Badge",
      "erDiagram\n BADGE ||--o{ REWARD : grants",
      "mindmap\n  root((奖励))\n    星砂",
    ] {
      let image = await BoardDiagramRenderer.shared.image(for: "```mermaid\n" + diagram + "\n```")
      #expect(image != nil, Comment(rawValue: diagram))
    }
    let flow = try #require(await BoardDiagramRenderer.shared.image(for: raw + "\n```"))
    let paper = try #require(flow.representations.compactMap { $0 as? NSPDFImageRep }.first)
    let pdf = try #require(PDFDocument(data: paper.pdfRepresentation))
    #expect(pdf.page(at: 0)?.string?.contains("远航") == true)
    #expect(pdf.page(at: 0)?.string?.contains("领取奖励") == true)
    #expect(await BoardDiagramRenderer.shared.image(for: "```mermaid\nthis is invalid\n```") == nil)
  }
}

extension LivingDesignBoardTests {
  private struct Camera: Codable {
    let x, y, zoom: Double
    var overview = false
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V11_SHOTS"] != nil))
  func nativeBoardWindowAndRetinaEvidence() async throws {
    let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_V11_SHOTS"]))
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let domain = "LivingAtlas.v11." + UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: domain))
    defer { preferences.removePersistentDomain(forName: domain) }
    preferences.set(255, forKey: CanvasHint.seenKey)
    let session = Session(defaults: preferences) { _ in nil }
    try session.open(directory, creating: true)
    session.profile = nil
    let store = try #require(session.store)
    let (_, first) = try firstBoard(store, at: CGPoint(x: 600, y: 0))
    let board = try store.atlasMap().entries.filter { $0.board?.boardID == first.boardID }
    let regions = try store.canvasRegions()
    let bounds = regions.reduce(CGRect.null) { $0.union($1.frame) }
    let app = NSApplication.shared
    let previousPolicy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(previousPolicy) }
    let window = NSWindow(contentRect: CGRect(x: 20, y: 50, width: 1340, height: 790),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.title = "Living Atlas"
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func settle(_ milliseconds: Int = 470) async throws {
      try await Task.sleep(for: .milliseconds(milliseconds))
      window.contentView?.layoutSubtreeIfNeeded()
    }
    func picture(_ name: String) async throws {
      let view = try #require(window.contentView)
      let config = SCStreamConfiguration()
      config.ignoreShadowsSingleWindow = true
      if #available(macOS 14.2, *) { config.includeChildWindows = true }
      config.width = Int(window.frame.width * window.backingScaleFactor)
      config.height = Int(window.frame.height * window.backingScaleFactor)
      let shareable = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
      let target = shareable?.windows.first { $0.windowID == CGWindowID(window.windowNumber) }
      let rep: NSBitmapImageRep
      if let target, let cg = try? await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config) {
        rep = NSBitmapImageRep(cgImage: cg)
      } else {
        rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
      }
      try #require(window.backingScaleFactor == 2)
      try #require(rep.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent(name + ".png"))
    }
    func mount(_ camera: Camera) async throws -> NSHostingView<some View> {
      window.contentView = nil
      try await Task.sleep(for: .milliseconds(100))
      try store.saveViewState(camera, key: "map.camera")
      let host = NSHostingView(rootView: MapOverview(s: session, store: store).defaultAppStorage(preferences))
      window.contentView = host
      window.makeKeyAndOrderFront(nil)
      app.activate(ignoringOtherApps: true)
      return host
    }
    func surface(in v: NSView) -> MapSurface? {
      (v as? MapSurface) ?? v.subviews.lazy.compactMap { surface(in: $0) }.first
    }
    func key(_ code: UInt16, _ character: String, _ window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
      try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
    }

    let scale = min(1250 / bounds.width, 690 / bounds.height)
    let canvas = try await mount(.init(x: (1340 - bounds.width * scale) / 2 - bounds.minX * scale,
      y: 61 - bounds.minY * scale, zoom: scale))
    try await settle(1800)
    try await picture("01-策划画板全貌")

    let rewards = try #require(regions.first { $0.title == "二级页奖励" })
    let zoom = min(1260 / rewards.frame.width, 660 / rewards.frame.height, 1)
    let pose = Camera(x: 35 - rewards.frame.minX * zoom, y: 62 - rewards.frame.minY * zoom, zoom: zoom)
    let detailHost = try await mount(pose)
    try await settle(850)
    try await picture("02-数值表、矿彩标签、图版与便签")

    let manual = try #require(board.first { $0.board?.sourceKey == "id/first-voyage" })
    try store.moveMapEntries([manual], dx: 12, dy: 3)
    let ui = try #require(surface(in: detailHost))
    let pasteboard = CanvasPasteboard.board
    let beforePaste = pasteboard.pasteboardItems?.compactMap { item -> NSPasteboardItem? in
      let copy = NSPasteboardItem()
      for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
      return copy.types.isEmpty ? nil : copy
    } ?? []
    defer { pasteboard.clearContents(); if !beforePaste.isEmpty { pasteboard.writeObjects(beforePaste) } }
    pasteboard.clearContents()
    pasteboard.setData(try Data(contentsOf: samples.appendingPathComponent("徽章二级页.png")), forType: .png)
    ui.pasteObjects?()
    try await settle()
    let pasted = try #require(try store.atlasMap().entries.first { $0.board?.presentation == .imageCard && $0.board?.boardID == nil })
    let note = try store.addBoardNote(at: CGPoint(x: rewards.frame.maxX + 70, y: rewards.frame.minY + 45))
    try store.editBoardCard(note, title: "美术联调", body: "图版保留手工截图。核对青铜档领取态。")
    let v2 = try importDoc(samples.appendingPathComponent("徽章与奖励体系-v2.md"), store: store,
      at: CGPoint(x: rewards.frame.maxX + 650, y: rewards.frame.minY))
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    try await settle()
    session.boardAssistantRequest = .init(name: "徽章与奖励体系-v2.md", sync: true)
    try await settle()
    try await picture("03-v1到v2同步预览")
    #expect(ui.escapeReturn?() == true)
    let preview = try store.planBoard(source: store.boardSource(id: v2.id), updating: first.boardID)
    let before = try store.atlasMap().entries
    _ = try store.applyBoard(preview, selected: defaults(preview), at: .zero)
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    try await settle()
    let result = try store.atlasMap().entries
    for id in [note.id, pasted.id, manual.id] {
      #expect(before.first { $0.id == id } == result.first { $0.id == id })
    }
    ui.replayLayout?(false)
    try await settle()
    #expect(try store.atlasMap().entries == before)
    ui.replayLayout?(true)
    try await settle()
    #expect(try store.atlasMap().entries == result)
    let comparison = rewards.frame.union(CanvasFootprint.reserved(pasted)).union(CanvasFootprint.reserved(note))
    let compareScale = min(1245 / comparison.width, 680 / comparison.height, 1)
    _ = try await mount(.init(x: 47 - comparison.minX * compareScale, y: 60 - comparison.minY * compareScale, zoom: compareScale))
    try await settle()
    try await picture("04-同步后手工贴图保留")
    let chart = CanvasFootprint.reserved(try #require(result.first { $0.board?.role == .diagram }))
    let chartZoom = 1.55
    _ = try await mount(.init(x: 700 - chart.midX * chartZoom, y: 364 - chart.midY * chartZoom, zoom: chartZoom))
    try await settle(850)
    try await picture("07-流程图墨色特写")
    let updated = try #require(result.first { $0.board?.sourceKey == "id/daily-stardust" })
    let meta = try #require(updated.board)
    let origin = try store.boardSource(id: v2.id, version: meta.versionID)
    let anchor = try #require(meta.anchor)
    window.contentView = NSHostingView(rootView: BoardSourceSheet(source: origin, anchor: anchor, store: store, close: {}))
    try await settle(950)
    try await picture("05-原文版本与位置")

    let work = try await mount(.init(x: 45 - manual.x, y: 100 - manual.y, zoom: 1))
    try await settle()
    let input = try #require(surface(in: work))
    input.box?(CGRect(x: 80, y: 112, width: 30, height: 20), false, true)
    try await settle()
    window.makeFirstResponder(input)
    input.keyDown(with: try key(48, "\t", window))
    try await settle()
    let child = try #require(try store.atlasMap().entries.first {
      $0.board?.parent == manual.id && $0.board?.sourceKey == nil
    })
    #expect(child.x > manual.x)
    if let sheet = window.attachedSheet { window.endSheet(sheet) }
    // Keep the rest of the native tests on the same application activation policy.
    _ = canvas
  }
}

extension LivingDesignBoardTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V11_MIXED_CORPUS"] != nil))
  func prepareMixedBoardPerformanceAtlas() throws {
    let env = ProcessInfo.processInfo.environment
    let input = URL(fileURLWithPath: try #require(env["ATLAS_V11_PERF_SOURCE"]))
    let destination = URL(fileURLWithPath: try #require(env["ATLAS_V11_MIXED_CORPUS"]))
    try FileManager.default.copyItem(at: input, to: destination)
    let store = try AtlasStore(directory: destination)
    let all = try store.atlasMap().entries
    try #require(all.count == 300)
    let sourceURL = samples.appendingPathComponent("徽章与奖励体系-v1.md")
    let text = try String(contentsOf: sourceURL, encoding: .utf8)
    let sample = try importDoc(sourceURL, store: store, at: CGPoint(x: 18500, y: 18000))
    let boilerplate = text.components(separatedBy: "## 二级页奖励").last ?? ""
    let blocks = boilerplate.components(separatedBy: "## 任务触发机制")[0]
    let added = (1...12).map { serial in
      "## 航线 \(serial)\n\n### 勋章资格\n- [核心机制] 完成远航：累计到达三座观测站。\n  - 留档：航线 ID 与领取记录进入手册。\n\n" +
        blocks.replacingOccurrences(of: #"<!--\s*atlas:[\w.-]+\s*-->"#, with: "", options: .regularExpression)
    }.joined(separator: "\n\n")
    let markdown = text + "\n\n" + added
    let draft = try store.saveWritingDraft(sample, body: markdown)
    let published = try store.publishWriting(draft, blocks: WrittenMarkdown.parse(markdown).blocks.map(\.content))
    let latest = try store.boardSource(id: published.id)
    let structure = try BoardDocumentParser.parse(latest)
    try #require(structure.nodes.count > 100 && structure.nodes.count < 175)
    let benchmarkDocuments = Set(try store.pdfs().prefix(1).map(\.id) +
      store.writings().filter { $0.kind == .markdown }.prefix(4).map(\.id))
    let removable = all.reversed().filter { !benchmarkDocuments.contains($0.target) || $0.page != nil }
    try store.removeMapEntries(Array(removable.prefix(structure.nodes.count + 1)))
    let change = try store.planBoard(source: latest, structure: structure)
    _ = try store.applyBoard(change, selected: defaults(change), at: CGPoint(x: -8750, y: -10000))
    #expect(try store.atlasMap().entries.count == 300)
    #expect(try store.boardCards().count == structure.nodes.count)
  }
}
