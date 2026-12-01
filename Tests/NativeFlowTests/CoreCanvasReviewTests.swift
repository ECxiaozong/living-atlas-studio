@testable import AtlasCore
import Foundation
import Testing
@testable import LivingAtlas

/// Rebuild the review workspaces through the same publication and frozen-reference commands as the app.
@MainActor struct CoreCanvasReviewTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_CORE_CANVAS_SAMPLES"] != nil))
  func buildReadingSamples() throws {
    let env = ProcessInfo.processInfo.environment
    let output = URL(fileURLWithPath: try #require(env["ATLAS_CORE_CANVAS_SAMPLES"]))
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let notes = project.deletingLastPathComponent().appendingPathComponent("首版设计原型/资料/样本")
    let raw = try String(contentsOf: notes.appendingPathComponent("状态恢复笔记.md"), encoding: .utf8)
    let recorded = try #require(JSONSerialization.jsonObject(with: Data(contentsOf:
      project.appendingPathComponent("验证/Codex画布追问/运行.json"))) as? [String:Any])
    let question = try #require(recorded["question"] as? String)
    let runs = try #require(recorded["runs"] as? [[String:Any]])
    let answer = try #require(runs.last?["answer"] as? String)
    let quote = try #require(recorded["quote"] as? String)
    let scenarios = [
      ("旋转屏幕会释放哪个对象？","分别记录 Activity 与进程标识，再观察搜索框里的值。"),
      ("恢复搜索词后，需要恢复整个列表吗？","保存查询键。回到页面时，用它重新读取结果。"),
      ("保存的值从哪里读回来？","核对 SavedStateHandle 中的键、宿主恢复时机与界面取值顺序。"),
      ("怎样区别进程重建与强行停止？","保留任务栈的后台回收、主动强停和移除最近任务应分开记录。")
    ]
    let experiments = [
      ("未提交的输入","键入 café ☕，在提交前旋转屏幕。恢复文字后检查是否意外发起搜索。"),
      ("已提交的查询","提交关键词并等待首屏。进程重建后，以相同查询键重新读取数据。"),
      ("列表与滚动","跳到第二屏后退到后台。分别记录列表内容与首个可见项的位置。"),
      ("权限改变","记录详情 ID，在权限变化后重开。核对是否再次检查访问条件。"),
      ("旋转与回收","同一个词做两次实验，分别记进程号、搜索词、查询次数和页面位置。"),
      ("保存的边界","只记录足以重建界面的小值，大型查询结果留在数据源。"),
      ("组合文字","用中文输入法输入未确认的候选。分别记录提交前与确认后的界面文字。"),
      ("空值与空查询","先清空搜索框，再重建页面。区分未输入、空条件与已有查询。"),
      ("双入口对照","从两个地域打开同一份笔记，分别记录选句与读到的位置。")
    ]
    struct Camera: Codable { var x = 12.0, y = 50.0, zoom = 0.92, overview = false }
    for count in [1,5,25,100,300] {
      let url = output.appendingPathComponent("阅读现场-" + String(count))
      try #require(!FileManager.default.fileExists(atPath: url.path))
      let store = try AtlasStore(directory: url)
      func write(_ body: String, kind: WritingKind, at point: CGPoint) throws -> WritingItem {
        let item = try store.createWriting(kind, canvasOrigin: point, initialText: body)
        return try store.publishWriting(item, blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
      }
      let source = try write(raw, kind: .markdown, at: CGPoint(x: 20, y: 20))
      if count > 1 {
        let page = try WrittenMarkdown.parse(raw)
        let block = try #require(page.blocks.firstIndex { $0.content.text == quote })
        let selection = WritingSelection(block: block, start: 0, end: quote.unicodeScalars.count, quote: quote)
        let draft = try store.editCanvasQuestion(store.beginCanvasQuestion(x: 476, y: 20,
          sourcePlacementID: "map.document." + source.id, markdown: (try #require(source.currentVersionID), [selection])), text: question)
        let parent = try store.start(question: question, referenceID: draft.referenceID, canvas: draft)
        try store.append(answer, to: parent.id)
        _ = try store.finish(parent.id, status: .completed)
        _ = try store.importPDF(at: notes.appendingPathComponent("进程恢复实验手册.pdf"), canvasOrigin: CGPoint(x: 20,y: 460))
        let range = try #require(answer.range(of: quote))
        let start = answer[..<range.lowerBound].unicodeScalars.count
        let excerpt = try AnswerExcerpt(runID: parent.id, body: answer, start: start, end: start + quote.unicodeScalars.count)
        for (q,a) in scenarios.prefix(count == 5 ? 2 : 4) {
          let before = try store.atlasMap().entries
          let d = try store.editCanvasQuestion(store.beginCanvasQuestion(x: 976,y: 20,
            sourcePlacementID: "map.turn." + parent.turnID, excerpt: excerpt), text: q)
          let run = try store.start(question:q, referenceID:d.referenceID, canvas:d)
          try store.append(a,to:run.id)
          _ = try store.finish(run.id,status:.completed)
          let after = try store.atlasMap().entries
          #expect(before.allSatisfy { after.contains($0) })
          let added = try #require(after.first { $0.target == run.turnID })
          #expect(!before.contains { CanvasFootprint.reserved($0).intersects(CanvasFootprint.reserved(added)) })
        }
        if count >= 25 {
          for (i, test) in experiments.enumerated() {
            let pos = CGPoint(x: 1660 + i % 3 * 500, y: i / 3 * 880)
            _ = try write("# " + test.0 + "\n\n" + test.1, kind: .markdown, at: pos)
            _ = try write(test.0 + "的观察记录\n\n" + test.1, kind: .idea, at: CGPoint(x:pos.x, y:pos.y+420))
          }
          let columns = ["输入与查询", "返回与位置", "重建实验"]
          let experimental = try store.atlasMap().entries.filter { $0.x >= 1660 && $0.kind != "turn" }
          for (column, name) in columns.enumerated() {
            let x = 1660 + Double(column * 500)
            let group = try store.createMapRegion(title: name,
              frame: CGRect(x: x - 12, y: -62, width: 476, height: 2700))
            for entry in experimental where abs(entry.x - x) < 1 {
              try store.joinMapRegion(placementID: entry.id, regionID: group, x: entry.x, y: entry.y)
            }
          }
          let base = try store.atlasMap().entries
          for i in base.count..<count {
            let original = base[(i-base.count)%base.count]
            _ = try store.pasteCanvasReferences([CanvasReference(entry:original,pin:nil)],
              at:CGPoint(x:3500+(i%12)*520,y:(i/12)*480))
          }
        }
      }
      try store.saveViewState(Camera(), key:"map.camera")
      #expect(try store.atlasMap().entries.count == count)
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_SCALE_FUNCTIONAL_INPUT"] != nil))
  func mixedScaleTransactions() throws {
    let env = ProcessInfo.processInfo.environment
    let input = URL(fileURLWithPath: try #require(env["ATLAS_SCALE_FUNCTIONAL_INPUT"]))
    let output = URL(fileURLWithPath: try #require(env["ATLAS_SCALE_FUNCTIONAL_OUTPUT"]))
    let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: work) }
    var receipts = [[String: Any]]()
    for count in [25, 100, 300] {
      let name = "阅读现场-" + String(count)
      let project = work.appendingPathComponent(name)
      try FileManager.default.copyItem(at: input.appendingPathComponent(name), to: project)
      let dbHash = atlasHash(try Data(contentsOf: project.appendingPathComponent("workspace.sqlite")))
      let draft = "规模复核 " + String(count) + " · 未提交的问句"
      let check: (entries: [MapEntry], reference: String, version: String, quote: String, plan: String)
      var timings = [Double]()
      do {
        let store = try AtlasStore(directory: project)
        let entries = try store.atlasMap().entries
        try #require(entries.count == count && Set(entries.map(\.target)).count == count)
        let target = try #require(entries.first { $0.kind == "turn" })
        let peer = try #require(entries.first { $0.id != target.id })
        let index = try AtlasSearchIndex(store: store, cacheDirectory: work.appendingPathComponent("index-" + name))
        let query = "getStateFlow"
        let first = try #require(try index.matches(query, scope: .init(), limit: 20).first)
        for _ in 0..<20 {
          let start = ProcessInfo.processInfo.systemUptime
          let hits = try index.matches(query, scope: .init(), limit: 20)
          timings.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
          #expect(hits.first?.id == first.id)
        }
        let source = try store.searchReference(first, scope: .init())
        try store.saveDraft(draft, referenceID: source)
        func preview() throws -> String {
          let scope = try store.organizationScope(placements: [target.id, peer.id], allowed: [.move], readOnlyPlacements: [peer.id])
          let edit = OrganizationEdit(action: .move, target: target.id, reason: "并列比较",
            x: target.x + 42, y: target.y + 16)
          return try store.previewOrganization(scope, edits: [edit], title: "规模复核").id
        }
        let plan = try preview()
        #expect(try store.atlasMap().entries == entries)
        _ = try store.applyOrganization(plan)
        let moved = try #require(store.atlasMap().entries.first { $0.id == target.id })
        #expect(moved.x == target.x + 42 && moved.y == target.y + 16)
        _ = try store.undoOrganization(plan)
        #expect(try store.atlasMap().entries == entries)
        let next = try preview()
        _ = try store.applyOrganization(next)
        let current = try #require(store.atlasMap().entries.first { $0.id == target.id })
        try store.moveMapEntries([current], dx: 9, dy: 7)
        #expect(throws: AtlasStoreError.self) { try store.undoOrganization(next) }
        let after = try store.atlasMap().entries
        #expect(after.filter { $0.id != target.id } == entries.filter { $0.id != target.id })
        let manual = try #require(after.first { $0.id == target.id })
        #expect(manual.x == current.x + 9 && manual.y == current.y + 7)
        check = (after, source, first.versionID, first.text, next)
      }
      let reopened = try AtlasStore(directory: project)
      #expect(try reopened.atlasMap().entries == check.entries)
      let recovered = try reopened.loadDraft()
      #expect(recovered.text == draft && recovered.referenceID == check.reference)
      let located = try #require(try reopened.searchSource(referenceID: check.reference))
      #expect(located.hit.versionID == check.version && located.hit.text == check.quote)
      #expect(throws: AtlasStoreError.self) { try reopened.undoOrganization(check.plan) }
      receipts.append(["objects": count, "schema_fixture_sha256": dbHash, "warm_search_top20_ms": timings,
        "frozen_reference": check.reference, "version": check.version, "source_sha256": located.hit.sourceSHA,
        "placements_after_reopen": check.entries.count])
      try JSONSerialization.data(withJSONObject: receipts, options: [.sortedKeys, .prettyPrinted])
        .write(to: output, options: .atomic)
    }
  }
}
