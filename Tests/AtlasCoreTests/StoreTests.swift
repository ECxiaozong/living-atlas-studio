import AppKit
import CoreGraphics
import CoreText
import GRDB
import PDFKit
import Testing

@testable import AtlasCore

@Suite struct StoreTests {
  private let folder: URL
  private var project: URL { folder.appendingPathComponent("Atlas") }
  private let originalSentence = "进程结束后，ViewModel 中的对象也随之释放。"

  init() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  private func pdfFixture(name: String, pages: [[String]]) throws -> URL {
    let url = folder.appendingPathComponent(name)
    var rect = CGRect(x: 0, y: 0, width: 650, height: 800)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &rect, nil))
    let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 17, nil)
    for lines in pages {
      cg.beginPDFPage(nil)
      for (i, text) in lines.enumerated() {
        cg.textPosition = CGPoint(x: 35, y: 735 - i * 52)
        let attributed = NSAttributedString(
          string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        CTLineDraw(CTLineCreateWithAttributedString(attributed), cg)
      }
      cg.endPDFPage()
    }
    cg.closePDF()
    return url
  }

  @Test func pasteCanvasGroupPreservesPinsAndRollsBackInvalidMember() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: project)
    let old = try store.importPDF(at: pdfFixture(name: "旧版.pdf", pages: [["version 1"]]))
    _ = try store.importPDF(at: pdfFixture(name: "新版.pdf", pages: [["version 2"]]), updating: old.id)
    let question = try store.start(question: "为什么恢复？")
    _ = try store.finish(question.id, status: .cancelled)
    let entries = try store.atlasMap().entries
    let pdf = try #require(entries.first { $0.target == old.id })
    let turn = try #require(entries.first { $0.target == question.turnID })
    let anchor = CGPoint(x: -603.5, y: 249.25)
    let pdfRef = CanvasReference(entry: pdf, pin: old.versionID)
    #expect(throws: AtlasStoreError.self) {
      _ = try store.pasteCanvasReferences([pdfRef, CanvasReference(entry: turn, pin: old.versionID)], at: anchor)
    }
    #expect(try store.readViewState([String: String].self, key: "map.pdf-versions") == nil)
    #expect(try store.atlasMap().entries.count == entries.count)
    let ids = try store.pasteCanvasReferences([pdfRef, CanvasReference(entry: turn, pin: question.id)], at: anchor)
    let copied = try store.atlasMap().entries
    let first = try #require(copied.first { $0.id == ids.first })
    let last = try #require(copied.first { $0.id == ids.last })
    #expect(first.target == old.id && first.x == anchor.x && first.y == anchor.y)
    #expect(last.target == question.turnID && last.x-first.x == turn.x-pdf.x && last.y-first.y == turn.y-pdf.y)
    #expect(try store.readViewState([String: String].self, key: "map.pdf-versions")?[first.id] == old.versionID)
    #expect(try store.readViewState([String: String].self, key: "map.shown-runs")?[last.id] == question.id)
    try store.replayMapEdit(redo: false)
    #expect(try Set(store.atlasMap().entries.map(\.id)) == Set(entries.map(\.id)))
    try store.replayMapEdit(redo: true)
    try store.removeMapEntries([last])
    #expect(try store.run(question.id).question == question.question)
    #expect(try store.atlasMap().entries.contains { $0.id == turn.id })
  }

  @Test func organizationReadsOnlyFrozenPDFPagesAndKeepsThemAfterReopen() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    var store: AtlasStore? = try AtlasStore(directory: project)
    let old = try store!.importPDF(at: pdfFixture(name: "实验.pdf", pages: [["first version"], [], ["last page"]]))
    let entry = try #require(store!.atlasMap().entries.first { $0.target == old.id }?.id)
    let baseline = try store!.organizationScope(placements: [entry], allowed: [.move])
    let edit = OrganizationEdit(action: .move, target: entry, reason: "留出阅读位置", x: 100, y: 200)
    let manual = try store!.previewOrganization(baseline, edits: [edit], title: "排版")
    let legacyRef = try store!.organizationReference(plan: manual.id, placement: entry)
    let newer = try store!.importPDF(at: pdfFixture(name: "新版.pdf", pages: [["second version"]]), updating: old.id)
    #expect(throws: AtlasStoreError.self) { try OrganizationModelEnvelope.input(baseline) }
    let scope = try await store!.organizationScopeWithPDFText(baseline)
    let expected: [String?] = ["first version", nil, "last page"]
    #expect(scope.objects.first?.pdfTextByFilePage == expected)
    let sent = try OrganizationModelEnvelope.input(scope)
    #expect(sent.contains(old.versionID) && !sent.contains(newer.versionID) && !sent.contains("second version"))
    let plan = try store!.previewOrganization(scope, edits: [edit], title: "旧版材料", actor: "ai")
    store = nil
    let reopened = try AtlasStore(directory: project)
    #expect(try reopened.organizationPlans().first { $0.id == plan.id }?.scope.objects.first?.pdfTextByFilePage == expected)
    let textRef = try reopened.organizationReference(plan: plan.id, placement: entry)
    #expect(textRef != legacyRef)
    #expect(try reopened.wholePDFSourceInfo(legacyRef)?.versionID == old.versionID)
    #expect(try reopened.wholePDFSourceInfo(textRef)?.versionID == old.versionID)
    let pageReference = try reopened.capturePDFPage(versionID: old.versionID, page: 2)
    #expect(try reopened.wholePDFSourceInfo(pageReference) == nil)
    #expect(try reopened.pdfPageSourceTarget(pageReference)?.page == 2)
    let quote = try await reopened.database.read { try String.fetchOne($0, sql:
      "SELECT quote_snapshot FROM reference_snapshot WHERE id=? AND document_version_id=?", arguments: [textRef, old.versionID]) }
    #expect(quote == "first version\n\nlast page")
    try Data("changed".utf8).write(to: old.url)
    await #expect(throws: AtlasStoreError.self) { try await reopened.organizationScopeWithPDFText(baseline) }
    try FileManager.default.removeItem(at: old.url)
    await #expect(throws: AtlasStoreError.self) { try await reopened.organizationScopeWithPDFText(baseline) }
    let scan = try reopened.importPDF(at: pdfFixture(name: "无文字.pdf", pages: [[], []]))
    let scanEntry = try #require(reopened.atlasMap().entries.first { $0.target == scan.id }?.id)
    let scanScope = try reopened.organizationScope(placements: [scanEntry], allowed: [.move])
    await #expect(throws: AtlasStoreError.self) { try await reopened.organizationScopeWithPDFText(scanScope) }
    let current = try reopened.organizationScope(placements: [entry], allowed: [.move])
    #expect(try await reopened.organizationScopeWithPDFText(current).objects.first?.pdfTextByFilePage == ["second version"])
  }

  @Test func selectedPhysicalPagesKeepTheirVersionRangeAndIndependentSourceAnchors() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: project)
    let old = try store.importPDF(at: pdfFixture(name: "v1.pdf", pages: [["unselected private page"], [], ["selected passage"]]))
    let selected = try store.canvasPage(old, index: 2, at: .zero)
    let blank = try store.canvasPage(old, index: 1, at: CGPoint(x: 700, y: 0))
    try store.putCanvasEntries([selected, blank])
    let newer = try store.importPDF(at: pdfFixture(name: "v2.pdf", pages: [["unselected new version"]]), updating: old.id)
    let scope = try await store.organizationScopeWithPDFText(store.organizationScope(
      placements: [selected.id, blank.id], allowed: [.move], readOnlyPlacements: [blank.id]))
    let sent = try OrganizationModelEnvelope.input(scope)
    #expect(sent.contains("selected passage") && !sent.contains("unselected") && !sent.contains(newer.versionID))
    #expect(scope.objects.first { $0.id == blank.id }?.pdfTextByFilePage == [nil])
    let plan = try store.previewOrganization(scope, edits: [.init(action: .move, target: selected.id, reason: "留出页边", x: 15, y: 20)], title: "独立页")
    for entry in [selected, blank] {
      let ref = try store.organizationReference(plan: plan.id, placement: entry.id)
      let location = try #require(try store.pdfPageSourceTarget(ref))
      #expect(location.page == entry.page?.index && location.file.versionID == old.versionID)
    }
  }

  @Test func organizationRespectsPDFPasswordAndInputBudget() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = try pdfFixture(name: "需解锁的材料.pdf", pages: [["only after unlock"]])
    let protected = folder.appendingPathComponent("protected.pdf")
    let doc = try #require(PDFDocument(url: source))
    try #require(doc.write(to: protected, withOptions: [.userPasswordOption: "fixture-pass", .ownerPasswordOption: "fixture-owner"]))
    var writer: AtlasStore? = try AtlasStore(directory: project)
    let file = try writer!.importPDF(at: protected, password: "fixture-pass")
    let entry = try #require(writer!.atlasMap().entries.first { $0.target == file.id }?.id)
    let scope = try writer!.organizationScope(placements: [entry], allowed: [.move])
    writer = nil
    let reopened = try AtlasStore(directory: project)
    await #expect(throws: AtlasStoreError.self) { try await reopened.organizationScopeWithPDFText(scope) }
    _ = try reopened.readablePDF(file, password: "fixture-pass")
    #expect(try await reopened.organizationScopeWithPDFText(scope).objects.first?.pdfTextByFilePage == ["only after unlock"])
    let lines = Array(repeating: String(repeating: "word ", count: 10), count: 12)
    let big = try reopened.importPDF(at: pdfFixture(name: "长篇.pdf", pages: Array(repeating: lines, count: 65)))
    let longEntry = try #require(reopened.atlasMap().entries.first { $0.target == big.id }?.id)
    let longScope = try reopened.organizationScope(placements: [longEntry], allowed: [.move])
    do {
      _ = try await reopened.organizationScopeWithPDFText(longScope)
      Issue.record("超过输入预算的 PDF 必须在发送前提示")
    } catch { #expect(error.localizedDescription.contains("输入预算")) }
    #expect(try reopened.organizationPlans().isEmpty)
  }

  @Test func newCanvasMaterialsKeepTheirWorldPositionAndIndependentIdentityAfterReopen() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let origin = CGPoint(x: -8100, y: 6400)
    let noteAt = CGPoint(x: origin.x + 440, y: origin.y)
    let ideaAt = CGPoint(x: origin.x, y: origin.y + 360)
    let earlier: MapEntry, pdf: AtlasPDF, note: WritingItem, idea: WritingItem
    do {
      let store = try AtlasStore(directory: project)
      let turn = try store.start(question: "已经放在这里的问题")
      earlier = try #require(store.atlasMap().entries.first { $0.target == turn.turnID })
      _ = try store.createMapRegion(title: "实验区",
        frame: CGRect(origin: origin, size: CGSize(width: 1600, height: 1000)))
      let first = try pdfFixture(name: "原件.pdf", pages: [[originalSentence]])
      pdf = try store.importPDF(at: first, canvasOrigin: origin)
      note = try store.createWriting(.markdown, canvasOrigin: noteAt)
      idea = try store.createWriting(.idea, canvasOrigin: ideaAt)
      let second = try pdfFixture(name: "新版.pdf", pages: [["修订后的段落"]])
      let updated = try store.importPDF(at: second, updating: pdf.id, canvasOrigin: .zero)
      #expect(updated.id == pdf.id && updated.versionID != pdf.versionID)
    }
    let reopened = try AtlasStore(directory: project)
    let placements = try reopened.atlasMap().entries
    #expect(placements.count == 4 && placements.contains(earlier))
    for (id, point) in [(pdf.id, origin), (note.id, noteAt), (idea.id, ideaAt)] {
      let entry = try #require(placements.first { $0.target == id })
      #expect(entry.expanded && entry.x == point.x && entry.y == point.y)
      #expect(entry.regionID == nil)
      #expect(try reopened.topicIDsForPlacement(entry.id).isEmpty)
    }
    let removed = try #require(placements.first { $0.target == note.id })
    try reopened.removeMapEntries([removed])
    #expect(try reopened.atlasMap().entries.count == 3)
    #expect(try reopened.writing(id: note.id).id == note.id)
    #expect(throws: AtlasStoreError.self) {
      try reopened.createWriting(.idea, canvasOrigin: CGPoint(x: Double.nan, y: 0))
    }
    #expect(try reopened.writings().count == 2)
  }

  @Test func mixedRelationKeepsChosenEntrancesAndExactVersionsAfterBothDocumentsChange() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let oldPDF = try pdfFixture(name: "引用原件.pdf", pages: [[originalSentence, "无关段落", originalSentence]])
    let newPDF = try pdfFixture(name: "修订版.pdf", pages: [["新版替换文字"]])
    let reason = "用这两段材料核对状态恢复的边界。"
    let profile = try ProviderProfile(address: "http://127.0.0.1:19216", model: "relation-test")
    let selected = WritingSelection(block: 1, start: 0, end: 4, quote: "恢复条件")
    let ref: String, pdfVersion: String, mdVersion: String, mdID: String, turnID: String
    do {
      let store = try AtlasStore(directory: project)
      let pdf = try store.importPDF(at: oldPDF)
      pdfVersion = pdf.versionID
      let physical = try store.readablePDF(pdf)
      let anchor = try PDFAnchor.capture(try #require(physical.findString(originalSentence, withOptions: []).last),
                                         document: physical, versionID: pdfVersion)
      let title = "现场笔记", text = "恢复条件仅包括查询词。隐藏行保留在本机。"
      func publish(_ item: WritingItem, _ body: String) throws -> WritingItem {
        let saved = try store.saveWritingDraft(item, body: "# " + title + "\n\n" + body)
        let offset = title.unicodeScalars.count + 4
        return try store.publishWriting(saved, blocks: [
          WrittenBlock(kind: "heading", start: 0, end: offset - 2, text: title),
          WrittenBlock(kind: "paragraph", start: offset, end: offset + body.unicodeScalars.count, text: body)])
      }
      let md = try publish(store.createWriting(.markdown), text)
      mdID = md.id
      mdVersion = try #require(md.currentVersionID)
      let entries = try store.atlasMap().entries
      let p = try #require(entries.first { $0.target == pdf.id })
      let m = try #require(entries.first { $0.target == md.id })
      let region = try store.createMapRegion(title: "旧材料", frame: CGRect(x: 9000, y: 0, width: 650, height: 420))
      let copy = try store.copyMapEntrance(placementID: m.id, regionID: region)
      _ = try store.importPDF(at: newPDF, updating: pdf.id)
      _ = try publish(md, "现在加入了排序方式。")
      let left = MapRelationMaterial.pdf(pdf, selection: anchor)
      let right = MapRelationMaterial.markdown(documentID: md.id, versionID: mdVersion, selection: [selected])
      let saveID = UUID()
      for _ in 0..<2 {
        try store.relate(left, right, as: .supports, reason: reason, entrances: (p.id, copy), requestID: saveID)
      }
      #expect(throws: AtlasStoreError.self) {
        try store.relate(left, right, as: .supports, reason: "另一条说明", entrances: (p.id, copy), requestID: saveID)
      }
      #expect(try store.atlasMap().edges.filter { !$0.history }.count == 1)
      let edge = try #require(try store.atlasMap().edges.first { !$0.history })
      #expect(edge.directed && edge.fromEntrance?.id == p.id && edge.toEntrance?.id == copy)
      #expect(edge.fromVersion == pdfVersion && edge.toVersion == mdVersion)
      #expect(edge.evidence == [originalSentence, selected.quote])
      let relation = try store.canvasRelationSource(version: #require(edge.relationVersion))
      #expect(try store.relationEntrances(relation) == [relation.from.id: p.id, relation.to.id: copy])
      let draft = try store.beginCanvasQuestion(x: 100, y: 400, relationVersion: edge.relationVersion)
      ref = try #require(draft.referenceID)
      let run = try store.start(question: "怎么理解？", referenceID: ref, requestProfile: profile)
      turnID = run.id
      _ = try store.finish(run.id, status: .cancelled)
      let wire = String(decoding: try store.frozenBody(for: run.id), as: UTF8.self)
      #expect(wire.contains(originalSentence) && wire.contains(selected.quote) && !wire.contains("隐藏行") && !wire.contains("排序方式"))
      let answer = try store.start(question: "回答材料")
      try store.append("已冻结的回答", to: answer.id)
      let done = try store.finish(answer.id, status: .completed)
      try store.relate(.markdown(documentID: md.id, versionID: mdVersion, selection: []), .answer(done),
                       as: .compares, reason: "对照题名")
      let wholeEdge = try #require(try store.atlasMap().edges.first { $0.from == md.id && $0.to == done.turnID })
      let whole = try store.beginCanvasQuestion(x: 402, y: 400, relationVersion: wholeEdge.relationVersion)
      let titleRun = try store.start(question: "关联了什么？", referenceID: whole.referenceID, requestProfile: profile)
      let titleWire = String(decoding: try store.frozenBody(for: titleRun.id), as: UTF8.self)
      #expect(titleWire.contains(title) && titleWire.contains("仅引用题名与版本") && titleWire.contains(done.answer))
      #expect(!titleWire.contains(selected.quote) && !titleWire.contains("隐藏行"))
      _ = try store.finish(titleRun.id, status: .completed)
      func referenceCount() throws -> Int {
        try store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM reference_snapshot") ?? 0 }
      }
      let count = try referenceCount()
      #expect(throws: AtlasStoreError.self) { try store.relate(left, right, as: .supports, reason: reason, entrances: (copy, p.id)) }
      #expect(try referenceCount() == count)
      try store.removeMapEntries([try #require(try store.atlasMap().entries.first { $0.id == copy })])
      let after = try #require(try store.atlasMap().edges.first { $0.id == edge.id })
      #expect(after.toEntrance == nil && after.toVersion == mdVersion)
      #expect(try store.relationEntrances(relation) == [relation.from.id: p.id])
      try store.removeMapRelation(after)
    }
    let store = try AtlasStore(directory: project)
    let source = try #require(try store.canvasRelationSource(reference: ref))
    #expect(source.from.versionID == pdfVersion && source.to.versionID == mdVersion)
    #expect(try store.relationEntrances(source)[source.to.id] == nil)
    #expect(try store.canvasPDFAnchor(reference: source.from.id)?.segments.first?.start ?? 0 > 0)
    #expect(try store.resolveWritingSource(source.to.id, in: mdVersion) == [selected])
    #expect(try store.markdownVersion(mdVersion, documentID: mdID).ordinal == 1)
    let retry = try store.retry(turnID, requestProfile: profile)
    #expect(try store.frozenBody(for: retry.id) == store.frozenBody(for: turnID))
    #expect(retry.parentRunID == nil)
  }

  @Test func moveReceiptIsAtomicAndIdempotent() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: project)
    let turn = try store.start(question: "这块图版在哪里？").turnID
    let target = SheetObject.turn(turn)
    let rect = CGRect(x: 84, y: 64, width: 420, height: 580)
    func commit(_ frame: CGRect, request: String) throws {
      try store.saveSheet(
        "saved", pane: "explore", camera: .zero, target: target,
        from: CGPoint(x: 12, y: 10), frame: frame, requestID: request)
    }
    // Simulate a late failure, after the placement and operation have been written.
    try store.database.write { db in
      try db.execute(
        sql:
          "CREATE TRIGGER receipt_failure BEFORE INSERT ON command_receipt BEGIN SELECT RAISE(ABORT,'failure'); END"
      )
    }
    #expect(throws: (any Error).self) { try commit(rect, request: "move-1") }
    #expect(try store.sheetOrigin(target) == nil)
    try store.database.write { db in try db.execute(sql: "DROP TRIGGER receipt_failure") }
    try commit(rect, request: "move-1")
    try commit(rect, request: "move-1")
    #expect(throws: AtlasStoreError.self) {
      try commit(rect.offsetBy(dx: 1, dy: 0), request: "move-1")
    }
    #expect(try store.sheetOrigin(target) == rect.origin)
    let counts = try store.database.read { db in
      try ["command_receipt", "change_operation", "change_batch", "placement"].map {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM " + $0)
      }
    }
    #expect(counts == [1, 1, 1, 1])
  }

  @Test func testStopRetryAndLateOutputAfterReopening() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    var writer: AtlasStore? = try AtlasStore(directory: project)
    let run = try writer!.start(question: "怎样恢复搜索词？", provider: "local", model: "model")
    #expect((try writer!.append("保存查询键。", to: run.id)) == (true))
    let stopped = try writer!.finish(run.id, status: .cancelled)
    #expect((stopped.status) == (.cancelled))
    #expect((stopped.version) == (1))
    #expect(!(try writer!.append("迟到的数据", to: run.id)))
    #expect((try writer!.finish(run.id, status: .completed).status) == (.cancelled))
    let retry = try writer!.retry(run.id)
    #expect((try writer!.retry(run.id).id) == (retry.id))
    #expect((retry.retryOf) == (run.id))
    #expect((retry.turnID) == (run.turnID))
    #expect((retry.answer) == (""))
    #expect(try writer!.append("从键重新读取。", to: retry.id))
    let done = try writer!.finish(retry.id, status: .completed)
    #expect((done.version) == (2))
    let first = try writer!.start(question: "还没收到内容。")
    let empty = try writer!.finish(first.id, status: .cancelled)
    #expect((empty.versionID) == nil)
    let fault = try writer!.start(question: "连接中断。")
    #expect(try writer!.append("已有输出", to: fault.id))
    #expect(
      (try writer!.finish(fault.id, status: .failed, reason: "connection_reset").answer) == ("已有输出")
    )
    writer = nil
    let reader = try AtlasStore(directory: project)
    #expect((try reader.run(run.id).answer) == ("保存查询键。"))
    #expect((try reader.run(retry.id).versionID) == (done.versionID))
    #expect((try reader.run(fault.id).reason) == ("connection_reset"))
    #expect((try reader.runs().count) == (4))
  }

  @Test func testTextCoordinatesCountScalarsAndPreserveGraphemes() {
    defer { try? FileManager.default.removeItem(at: folder) }
    let line = "A😀e\u{301}中\r\n尾"
    #expect(PDFAnchor.utf16Range(line, start: 1, end: 4) == NSRange(location: 1, length: 4))
    #expect(PDFAnchor.utf16Range(line, start: 1, end: 3) == nil)
    #expect(PDFAnchor.utf16Range(line, start: 5, end: 6) == NSRange(location: 6, length: 2))
    #expect(PDFAnchor.utf16Range("👩‍💻", start: 0, end: 1) == nil)
    #expect(PDFAnchor.utf16Range(line, start: 0, end: 900) == nil)
  }

  @Test func testRunningCheckpointsRecoverOnceAndOtherOpenerCannotInterruptOwner() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    var store: AtlasStore? = try AtlasStore(directory: project)
    let workspaceID = store!.workspaceID
    let started = try store!.start(question: "请继续")
    let waiting = try store!.start(question: "等待第一段")
    #expect(throws: (any Error).self) { _ = try AtlasStore(directory: project) }
    #expect(try store!.append("进程退出前已到达的一段。", to: started.id))
    try store!.saveDraft("尚未提交\n第二行")
    store = nil
    var reopened: AtlasStore? = try AtlasStore(directory: project)
    #expect((reopened!.workspaceID) == (workspaceID))
    let old = try reopened!.run(started.id)
    #expect((old.status) == (.interrupted))
    #expect((old.answer) == ("进程退出前已到达的一段。"))
    #expect((old.version) == (1))
    #expect((try reopened!.run(waiting.id).status) == (.interrupted))
    #expect((try reopened!.run(waiting.id).versionID) == nil)
    #expect((try reopened!.loadDraft().text) == ("尚未提交\n第二行"))
    reopened = nil
    let again = try AtlasStore(directory: project)
    #expect((try again.run(started.id).versionID) == (old.versionID))
    #expect(!(try again.append("晚到", to: started.id)))
  }

  @Test func testPDFVersionOneExactSecondOccurrenceSurvivesReplacementAndReopen() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let original = try pdfFixture(
      name: "状态恢复笔记.pdf", pages: [[originalSentence, "页面上的第二次出现", originalSentence], ["尾页"]])
    let updated = try pdfFixture(name: "修订.pdf", pages: [["版本二的文字发生变化。"], ["尾页"]])
    var writer: AtlasStore? = try AtlasStore(directory: project)
    let v1 = try writer!.importPDF(at: original)
    #expect((try Data(contentsOf: original)) == (try Data(contentsOf: v1.url)))
    let doc = try #require(PDFDocument(url: v1.url))
    let found = doc.findString(originalSentence, withOptions: [])
    #expect((found.count) == (2))
    let sel = try #require(found.last)
    let anchor = try PDFAnchor.capture(sel, document: doc, versionID: v1.versionID)
    #expect((anchor.quote) == (originalSentence))
    #expect((anchor.segments.first?.pageIndex) == (0))
    #expect((try #require(anchor.segments.first?.start)) > (0))
    #expect(!(try #require(anchor.segments.first?.quads).isEmpty))
    try writer!.saveDraft("为什么会释放？", anchor: anchor)
    let run = try writer!.start(question: "为什么会释放？", anchor: anchor)
    #expect((try writer!.loadDraft()) == (AtlasDraft()))
    _ = try writer!.finish(run.id, status: .cancelled)
    try writer!.saveDraft("尚未提交的追问", anchor: anchor)
    let v2 = try writer!.importPDF(at: updated, updating: v1.id)
    #expect((v2.ordinal) == (2))
    #expect((v2.id) == (v1.id))
    #expect((try writer!.importPDF(at: updated, updating: v1.id).versionID) == (v2.versionID))
    #expect(throws: (any Error).self) {
      _ = try anchor.selection(in: try #require(PDFDocument(url: v2.url)))
    }
    try writer!.database.write { db in
      try db.execute(sql: "UPDATE document SET title=? WHERE id=?", arguments: ["后来修改的显示名", v1.id])
    }
    #expect(try writer!.pdfInfo(versionID: v1.versionID).title == "状态恢复笔记.pdf")
    try FileManager.default.removeItem(at: original)
    writer = nil
    let reopened = try AtlasStore(directory: project)
    #expect((try reopened.pdfs().map(\.versionID)) == ([v2.versionID]))
    #expect((try reopened.loadDraft().anchor) == (anchor))
    let saved = try #require(reopened.run(run.id).anchor)
    let bound = try reopened.pdf(versionID: saved.versionID)
    #expect((bound.ordinal) == (1))
    let historicDoc = try #require(PDFDocument(url: bound.url))
    let highlight = try saved.selection(in: historicDoc)
    #expect((highlight.string) == (originalSentence))
    let page = try #require(historicDoc.page(at: 0))
    let expected = try #require(historicDoc.findString(originalSentence, withOptions: []).last)
    #expect((highlight.range(at: 0, on: page)) == (expected.range(at: 0, on: page)))
  }

  @Test func testMultiPageSelectionAndMissingAssetNeverSwitchesSilently() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = try pdfFixture(name: "跨页.pdf", pages: [["alpha first"], ["beta second"]])
    let store = try AtlasStore(directory: project)
    let file = try store.importPDF(at: url)
    let root = try #require(PDFDocument(url: file.url))
    let selected = PDFSelection(document: root)
    for term in ["first", "beta"] {
      selected.add(try #require(root.findString(term, withOptions: []).first))
    }
    let anchor = try PDFAnchor.capture(selected, document: root, versionID: file.versionID)
    #expect((anchor.segments.map(\.pageIndex)) == ([0, 1]))
    #expect((try anchor.selection(in: root).string) == (selected.string))
    try FileManager.default.removeItem(at: file.url)
    #expect(try store.pdfInfo(versionID: file.versionID).ordinal == 1)
    #expect(throws: (any Error).self) { _ = try store.start(question: "为什么？", anchor: anchor) }
    #expect(try store.runs().isEmpty)
    let invalid = folder.appendingPathComponent("无法读取.pdf")
    try Data("这不是 PDF".utf8).write(to: invalid)
    #expect(throws: (any Error).self) { _ = try store.importPDF(at: invalid, updating: file.id) }
    #expect((try store.pdfs().first?.versionID) == (file.versionID))
  }

  @Test func testBranchFreezesPartialParentAndRetryKeepsItsVersion() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: project)
    let father = try store.start(question: "进程还活着吗？")
    #expect(throws: (any Error).self) { _ = try store.start(question: "追问", following: father.id) }
    _ = try store.append("进程可能被回收。", to: father.id)
    let child = try store.start(question: "怎样恢复？", following: father.id)
    #expect(child.parentAnswer == "进程可能被回收。")
    #expect(child.parentRunID == father.id)
    _ = try store.append("ViewModel 将被释放。", to: father.id)
    _ = try store.finish(father.id, status: .completed)
    _ = try store.finish(child.id, status: .cancelled)
    let retry = try store.retry(child.id)
    #expect(child.parentVersionID != nil)
    #expect(retry.parentVersionID == child.parentVersionID)
    #expect(retry.parentAnswer == "进程可能被回收。")
    #expect(try store.run(father.id).versionID != child.parentVersionID)
    #expect(try store.start(question: "独立问题").parentRunID == nil)
  }

  @Test func testSQLiteFullRollsBackAndPreviouslySavedDraftSurvives() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: project)
    try store.saveDraft("要保留的草稿")
    try store.database.writeWithoutTransaction { db in
      let pages = try #require(try Int.fetchOne(db, sql: "PRAGMA page_count"))
      try db.execute(sql: "PRAGMA max_page_count = \(pages)")
    }
    #expect(throws: (any Error).self) {
      _ = try store.start(question: String(repeating: "很长的问题", count: 90_000))
    }
    #expect((try store.runs().count) == (0))
    #expect((try store.loadDraft().text) == ("要保留的草稿"))
    try store.database.writeWithoutTransaction { db in
      try db.execute(sql: "PRAGMA max_page_count = 1048576")
    }
    let recovered = try store.start(question: "要保留的草稿")
    #expect((recovered.question) == ("要保留的草稿"))
    #expect((try store.loadDraft().text) == (""))
  }
}
