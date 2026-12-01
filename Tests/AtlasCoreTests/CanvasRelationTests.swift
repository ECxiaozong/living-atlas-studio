import Foundation
import PDFKit
import Testing

@testable import AtlasCore

struct CanvasRelationTests {
  @Test func relationAndLayoutShareHistoryWithoutDeletingEvidence() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let firstVersion: String, editedVersion: String
    do {
      let store = try AtlasStore(directory: root)
      func answer(_ question: String) throws -> AtlasRun {
        let run = try store.start(question: question)
        try store.append("核对" + question, to: run.id)
        return try store.finish(run.id, status: .completed)
      }
      let a = try answer("进程结束"), b = try answer("配置变化")
      let placement = try #require(store.atlasMap().entries.first { $0.target == a.turnID })
      try store.relate(a, b, as: .compares, reason: "比较两种重建场景")
      let edge = try #require(store.atlasMap().edges.first)
      firstVersion = try #require(edge.relationVersion)
      try store.moveMapEntries([placement], dx: 60, dy: 25)
      try store.reviseMapRelation(edge, kind: .related_to, explanation: "共享恢复条件")
      let edited = try #require(store.atlasMap().edges.first)
      editedVersion = try #require(edited.relationVersion)
      try store.removeMapRelation(edited)
      #expect(try store.atlasMap().edges.isEmpty)
    }
    let store = try AtlasStore(directory: root)
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().edges.first?.relationVersion == editedVersion)
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().edges.first?.relationVersion == firstVersion)
    let moved = try store.atlasMap().entries
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().entries != moved)
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().edges.isEmpty)
    // The historical versions survive hiding the relation, including the edited head.
    #expect(try store.canvasRelationSource(version: editedVersion).explanation == "共享恢复条件")
    for _ in 0..<4 { try store.replayMapEdit(redo: true) }
    #expect(try store.atlasMap().entries == moved)
    #expect(try store.atlasMap().edges.isEmpty)
    try store.replayMapEdit(redo: false)
    try store.replayMapEdit(redo: false)
    let restored = try #require(store.atlasMap().edges.first)
    try store.reviseMapRelation(restored, kind: .compares, explanation: "重新理解")
    let newest = try #require(store.atlasMap().edges.first?.relationVersion)
    #expect(try store.canvasRelationSource(version: newest).ordinal == 3)
    try store.replayMapEdit(redo: true)
    #expect(try store.atlasMap().edges.first?.relationVersion == newest)
  }

  @Test func historicalPDFAndMarkdownPassagesReopenAtBothSelectedQuotes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("验证/R3同画布写作")
    struct IDs: Decodable { let pdf, markdown, historicalVersion, historyPlacement, historicalQuote: String }
    let ids = try JSONDecoder().decode(IDs.self, from: Data(contentsOf: fixture.appendingPathComponent("样本定位.json")))
    try FileManager.default.copyItem(at: fixture.appendingPathComponent("样本 Atlas"), to: root)
    let passage = WritingSelection(block: 2, start: 0, end: ids.historicalQuote.unicodeScalars.count, quote: ids.historicalQuote)
    let relation: String = try {
      let store = try AtlasStore(directory: root)
      let pdf = try #require(store.pdfVersions(documentID: ids.pdf).first { $0.ordinal == 1 })
      let document = try store.readablePDF(store.pdf(versionID: pdf.versionID))
      let match = try #require(document.findString(ids.historicalQuote, withOptions: []).first)
      let anchor = try PDFAnchor.capture(match, document: document, versionID: pdf.versionID)
      try store.relate(.pdf(pdf, selection: anchor),
        .markdown(documentID: ids.markdown, versionID: ids.historicalVersion, selection: [passage]),
        as: .related_to, reason: "", entrances: ("map.document." + pdf.id, ids.historyPlacement))
      return try #require(store.atlasMap().edges.first { $0.from == pdf.id && $0.to == ids.markdown }?.relationVersion)
    }()
    let reopened = try AtlasStore(directory: root)
    let source = try reopened.canvasRelationSource(version: relation)
    #expect(!source.directed && source.actorKind == "user" && source.epistemicKind == "exploratory")
    #expect(source.explanation.isEmpty && source.from.selector == "pdf_rects" && source.to.selector == "text")
    #expect(source.from.ordinal == 1 && source.to.ordinal == 1 && source.to.versionID == ids.historicalVersion)
    let anchor = try #require(try reopened.canvasPDFAnchor(reference: source.from.id))
    let doc = try reopened.readablePDF(reopened.pdf(versionID: anchor.versionID))
    #expect(try anchor.selection(in: doc).string == ids.historicalQuote)
    #expect(try reopened.resolveWritingSource(source.to.id, in: source.to.versionID) == [passage])
    #expect(try reopened.relationEntrances(source) == [source.from.id: "map.document." + ids.pdf, source.to.id: ids.historyPlacement])
  }

  @Test func questionKeepsRelationshipAndEndpointVersionsThroughRevisionRemovalRetryAndReopen()
    throws
  {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let reason = "区分屏幕旋转和进程结束时的状态恢复。"
    let leftText = "同一作用域内，旋转后仍能读取 ViewModel。"
    let rightText = "进程结束后，ViewModel 中的对象也随之释放。"
    let profile = try ProviderProfile(address: "http://127.0.0.1:19216", model: "relation-replay")
    let originalRun: String
    let ref: String
    let version: String
    let leftVersion: String
    let rightVersion: String
    let wire: Data
    do {
      let store = try AtlasStore(directory: root)
      func finished(_ question: String, _ answer: String) throws -> AtlasRun {
        let r = try store.start(question: question)
        _ = try store.append(answer, to: r.id)
        return try store.finish(r.id, status: .completed)
      }
      let left = try finished("旋转后呢？", leftText)
      let right = try finished("进程结束后呢？", rightText)
      let unrelated = try finished("另一个问题", "不在这条关系的引用范围内。")
      try store.relate(left, right, as: .compares, reason: reason)
      let edge = try #require(store.atlasMap().edges.first)
      version = try #require(edge.relationVersion)
      leftVersion = try #require(left.versionID)
      rightVersion = try #require(right.versionID)
      let draft = try store.editCanvasQuestion(
        store.beginCanvasQuestion(x: 600, y: 400, relationVersion: version),
        text: "为什么这两个场景可以比较？")
      #expect(draft.topicID == nil && draft.sourcePlacementID == nil)
      ref = try #require(draft.referenceID)
      #expect(try store.canvasRelationSource(reference: ref)?.from.versionID == leftVersion)
      try store.setContextSettings(.init(includePath: false, inputBudget: 1))
      #expect(throws: (any Error).self) {
        try store.start(
          question: draft.text, referenceID: ref, requestProfile: profile, canvas: draft)
      }
      #expect(try store.runs().count == 3 && store.canvasDrafts() == [draft])
      try store.setContextSettings(.init(includePath: false, inputBudget: 16000))
      let run = try store.start(
        question: draft.text, referenceID: ref, requestProfile: profile, canvas: draft)
      originalRun = run.id
      #expect(run.parentRunID == nil && run.anchor == nil && run.sourceReferenceID == ref)
      #expect(
        try store.start(
          question: draft.text, referenceID: ref, requestProfile: profile, canvas: draft
        ).id == run.id)
      wire = try store.frozenBody(for: run.id)
      let manifest = try #require(try store.materialManifest(run.id))
      let json = try #require(
        JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? [String: Any])
      let materials = try #require(json["materials"] as? [[String: Any]])
      let versions = materials.compactMap {
        ($0["source"] as? [String: Any])?["version_id"] as? String
      }
      #expect(versions == [version, leftVersion, rightVersion])
      #expect(
        materials.compactMap { $0["selection_kind"] as? String } == [
          "origin", "explicit", "explicit",
        ])
      let request = String(decoding: wire, as: UTF8.self)
      for text in [reason, leftText, rightText] { #expect(request.contains(text)) }
      #expect(!request.contains(unrelated.answer))
      _ = try store.finish(run.id, status: .cancelled)
      let updatedLeft = try store.retry(left.id)
      _ = try store.append("新版回答已经改变。", to: updatedLeft.id)
      let published = try store.finish(updatedLeft.id, status: .completed)
      #expect(published.versionID != leftVersion)
      try store.reviseMapRelation(edge, kind: .related_to, explanation: "")
      let revised = try #require(store.atlasMap().edges.first { $0.id == edge.id })
      #expect(!revised.directed && revised.relationVersion != version)
      #expect(throws: (any Error).self) { try store.removeMapRelation(edge) }
      let next = try store.beginCanvasQuestion(
        x: 26, y: 32, relationVersion: revised.relationVersion)
      let newerRef = try #require(next.referenceID)
      let newer = try #require(try store.canvasRelationSource(reference: newerRef))
      #expect(
        newer.ordinal == 2 && newer.from.versionID == leftVersion && newer.kind == .related_to)
      #expect(newer.explanation.isEmpty && newer.actorKind == "user" && newer.epistemicKind == "exploratory")
      try store.removeMapRelation(revised)
      let map = try store.atlasMap()
      #expect(map.edges.isEmpty && map.entries.contains { $0.target == run.turnID })
    }
    let reopened = try AtlasStore(directory: root)
    let old = try #require(try reopened.canvasRelationSource(reference: ref))
    #expect(old.id == version && old.ordinal == 1 && old.kind == .compares && !old.directed)
    #expect(old.from.title == "旋转后呢？" && old.to.title == "进程结束后呢？")
    #expect(old.explanation == reason && old.from.quote == leftText && old.to.quote == rightText)
    #expect(old.from.versionID == leftVersion && old.to.versionID == rightVersion)
    let retry = try reopened.retry(originalRun, requestProfile: profile)
    #expect(retry.sourceReferenceID == ref && retry.parentRunID == nil)
    #expect(try reopened.frozenBody(for: retry.id) == wire)
    #expect(try reopened.atlasMap().edges.isEmpty)
  }
}
