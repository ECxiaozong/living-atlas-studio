import AppKit
import AtlasCore
import PDFKit
import Testing

@testable import LivingAtlas

@MainActor
struct NativeFlowTests {
  @Test func missingDeepSeekCredentialKeepsQuestionInComposer() throws {
    let id = UUID().uuidString
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(id)
    let defaults = try #require(UserDefaults(suiteName: id))
    defer {
      defaults.removePersistentDomain(forName: id)
      try? FileManager.default.removeItem(at: dir)
    }
    let ui = Session(defaults: defaults) { _ in nil }
    try ui.open(dir, creating: true)
    try ui.saveProfile(
      ProviderProfile(address: "https://api.deepseek.com", model: "deepseek-flash"))
    ui.saveDraft("刚才选中的原句有什么含义？", anchor: nil)
    ui.send()
    #expect(ui.settings && ui.runs.isEmpty && ui.active.isEmpty)
    #expect(try ui.store?.loadDraft().text == ui.draft && !ui.draft.isEmpty)
  }

  @Test func compositionConfirmationDoesNotSubmit() throws {
    let field = QuestionText(frame: NSRect(x: 0, y: 0, width: 450, height: 90))
    var sends = 0
    field.submit = { sends += 1 }
    field.setMarkedText(
      "zhuang", selectedRange: NSRange(location: 6, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(field.hasMarkedText())
    let confirm = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
        keyCode: 36))
    field.keyDown(with: confirm)
    #expect(sends == 0)
    field.insertText(
      "状态 恢复", replacementRange: NSRange(location: 0, length: (field.string as NSString).length))
    #expect(field.string == "状态 恢复")
    let submit = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
        context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
        keyCode: 36))
    field.keyDown(with: submit)
    #expect(sends == 1)
  }

  // The two invocations run in independent processes against an explicitly selected, new review project.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_REVIEW_PROJECT"] != nil))
  func liveRoundTrip() async throws {
    let env = ProcessInfo.processInfo.environment
    let dir = URL(fileURLWithPath: try #require(env["ATLAS_REVIEW_PROJECT"]))
    let suite = "LivingAtlas.review." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let ui = Session(defaults: defaults) { p in
      guard p.endpoint.host == "api.deepseek.com" else { throw ServiceError.address }
      return env["DEEPSEEK_API_KEY"]
    }
    let sentence = "进程结束后，ViewModel 中的对象也随之释放。"
    if env["ATLAS_REOPEN"] == "1" {
      try ui.open(dir)
      let latest = try #require(ui.docs.first)
      #expect(latest.ordinal == 2)
      let run = try #require(
        ui.runs.first(where: { $0.anchor?.quote == sentence && $0.status == .completed }))
      ui.selected = run.id
      let anchor = try #require(run.anchor)
      ui.follow(anchor)
      let file = try #require(ui.shownPDF)
      let doc = try #require(PDFDocument(url: file.url))
      let view = PDFView()
      view.document = doc
      let hit = try anchor.selection(in: doc)
      view.setCurrentSelection(hit, animate: false)
      view.go(to: hit)
      #expect(file.ordinal == 1)
      #expect(latest.id == file.id && latest.versionID != file.versionID)
      #expect(view.currentSelection?.string == sentence)
      #expect(ui.runs.contains(where: { $0.status == .cancelled && !$0.answer.isEmpty }))
      print(
        "REOPEN latest=\(latest.ordinal) version=\(file.ordinal) page=\(anchor.segments[0].pageIndex+1) selected=\(hit.string ?? "") runs=\(ui.runs.count) answer=\(run.answer)"
      )
      ui.area = .graph
      return
    }
    #expect(!FileManager.default.fileExists(atPath: dir.path))
    guard !FileManager.default.fileExists(atPath: dir.path) else { return }
    try ui.open(dir, creating: true)
    ui.saveDraft("请用中文写三句话介绍应用如何恢复搜索词。", anchor: nil)
    ui.send()
    #expect(ui.settings && !ui.draft.isEmpty)
    let profile = try ProviderProfile(address: "https://api.deepseek.com", model: "deepseek-flash")
    try await profile.stream(question: "请只回答：连接成功。", quote: nil, key: env["DEEPSEEK_API_KEY"]) {
      _ in
    }
    try ui.saveProfile(profile)
    ui.settings = false
    ui.send()
    let first = try #require(ui.current)
    ui.stop(first)
    #expect(ui.current?.status == .cancelled && ui.current?.answer.isEmpty == true)
    ui.send(retry: first)
    let streaming = try #require(ui.current)
    await until { !(ui.current?.answer.isEmpty ?? true) || ui.active.isEmpty }
    #expect(ui.current?.status == .streaming)
    ui.stop(streaming)
    let partial = try #require(ui.current)
    #expect(!partial.answer.isEmpty && partial.status == .cancelled)
    ui.send(retry: partial)
    ui.send(retry: partial)
    await until { ui.active.isEmpty }
    #expect(ui.current?.status == .completed)
    #expect(ui.versions.count == 3)
    #expect(try ui.store?.run(partial.id).answer == partial.answer)
    print(
      "STOP/RETRY versions=\(ui.versions.count) retained=\(partial.answer) complete=\(ui.current?.answer ?? "")"
    )
    let pdf = try #require(env["ATLAS_REVIEW_PDF"])
    let store = try #require(ui.store)
    let file = try store.importPDF(at: URL(fileURLWithPath: pdf))
    let doc = try #require(PDFDocument(url: file.url))
    let view = PDFView()
    view.document = doc
    let hit = try #require(doc.findString(sentence, withOptions: []).first)
    view.setCurrentSelection(hit, animate: false)
    let anchor = try PDFAnchor.capture(
      try #require(view.currentSelection), document: doc, versionID: file.versionID)
    ui.fresh()
    ui.saveDraft("根据这句原文，进程结束后对象会怎样？只回答一句。", anchor: anchor)
    ui.send()
    await until { ui.active.isEmpty }
    let quoted = try #require(ui.current)
    #expect(quoted.status == .completed && !quoted.answer.isEmpty && quoted.anchor == anchor)
    // The revised document moves the original first page to the end.
    let revision = try #require(PDFDocument(url: file.url))
    #expect(revision.pageCount >= 2)
    let firstPage = try #require(revision.page(at: 0))
    revision.removePage(at: 0)
    revision.insert(firstPage, at: revision.pageCount)
    let revisedURL = dir.deletingLastPathComponent().appendingPathComponent("进程恢复手册-调序版.pdf")
    #expect(revision.write(to: revisedURL))
    defer { try? FileManager.default.removeItem(at: revisedURL) }
    let latest = try store.importPDF(at: revisedURL, updating: file.id)
    #expect(latest.ordinal == 2)
    ui.shownPDF = latest
    ui.follow(anchor)
    #expect(ui.shownPDF?.versionID == file.versionID)
    print("PDF/ANSWER question=\(quoted.question) answer=\(quoted.answer) quote=\(anchor.quote)")
  }

  private func until(_ condition: () -> Bool) async {
    let end = Date().addingTimeInterval(150)
    while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 12_000_000) }
    #expect(condition())
  }
}
