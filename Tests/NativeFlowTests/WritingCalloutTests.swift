import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor
struct WritingCalloutTests {
  private let note = """
    > [!tip] 提示
    > 先保留 **输入草稿**。

    ```ad-question
    title: 来源 & 范围

    只保存草稿就够了吗？
    ```
    """
  private func findWeb(_ v: NSView) -> WKWebView? {
    (v as? WKWebView) ?? v.subviews.lazy.compactMap(findWeb).first
  }
  private func until(_ stage: String, _ check: () async throws -> Bool) async throws {
    let deadline = Date.now.addingTimeInterval(10)
    while Date.now < deadline {
      if try await check() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    throw AtlasStoreError.invalid("等待超时 · " + stage)
  }
  @Test func publishedCalloutSelectionReturnsToSameVersion() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    func selectAndRevise() async throws -> (String, String, [WritingSelection]) {
      let store = try AtlasStore(directory: folder)
      let page = try WrittenMarkdown.parse(note)
      let item = try store.publishWriting(store.saveWritingDraft(store.createWriting(.markdown), body: note),
                                         blocks: page.blocks.map(\.content))
      let version = try #require(store.writingVersions(item).first)
      #expect(version.supportsCallouts && version.body == note)
      let oldPage = try WrittenMarkdown.parse(note, callouts: false)
      #expect(oldPage.blocks[0].content.text.contains("[!tip]"))
      #expect(oldPage.blocks[1].content.text.contains("title:"))
      var selection = [WritingSelection]()
      var readyWeb: WKWebView?
      let host = NSHostingView(rootView: WritingPreview(page: page, marks: [], focus: nil,
        onReady: { readyWeb = $0 }, onSelect: { selection = $0 }))
      let window = makeWindow(host)
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      try await until("提示块 DOM 与选区创建") {
        guard let web = readyWeb else { return false }
        return try await web.callAsyncJavaScript("""
          const p=document.querySelector('.callout-question p');if(!p)return false;
          const r=new Range();r.selectNodeContents(p);getSelection().removeAllRanges();getSelection().addRange(r);return true;
          """, arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool == true
      }
      try await until("提示块选区传回原生") { selection.first?.quote == "只保存草稿就够了吗？" }
      if let output = ProcessInfo.processInfo.environment["ATLAS_CALLOUT_SNAPSHOT"], let web = findWeb(host) {
        _ = try await web.callAsyncJavaScript("getSelection().removeAllRanges()", arguments: [:], in: nil, contentWorld: .defaultClient)
        let image = try await web.takeSnapshot(configuration: nil)
        // WKWebView is transparent on the canvas. Include the reading paper when
        // exporting the component by itself so it also reads well in dark viewers.
        let plate = NSImage(size: image.size, flipped: false) { rect in
          NSColor(AtlasPalette.paper).setFill()
          rect.fill()
          image.draw(in: rect)
          return true
        }
        let tiff = try #require(plate.tiffRepresentation)
        let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: output))
      }
      let draft = try store.beginCanvasQuestion(x: 10, y: 20, markdown: (version.id, selection))
      let question = try store.editCanvasQuestion(draft, text: "哪些输入需要保留？")
      #expect(question.quote == selection[0].quote)
      let ref = try #require(question.referenceID)
      let revised = note.replacingOccurrences(of: "草稿就够", with: "查询条件就够")
      _ = try store.publishWriting(store.saveWritingDraft(item, body: revised), blocks: WrittenMarkdown.parse(revised).blocks.map(\.content))
      return (ref, version.id, selection)
    }
    let (ref, versionID, selection) = try await selectAndRevise()
    let opened = try AtlasStore(directory: folder)
    #expect(try opened.writingSourceTarget(ref)?.versionID == versionID)
    #expect(try opened.resolveWritingSource(ref, in: versionID) == selection)
    let entries = try opened.atlasMap().entries
    let origin = try #require(entries.first)
    let quote = selection[0].quote
    let source = try #require(try CanvasMarkdownSource.resolve(reference: ref, quote: quote, store: opened,
      from: origin, entries: entries, regions: opened.canvasRegions(), visits: []))
    #expect(source.version.ordinal == 1)
    let returned = NSHostingView(rootView: CanvasMarkdownSourceView(source: source, store: opened))
    let readerWindow = makeWindow(returned)
    defer { readerWindow.orderOut(nil); readerWindow.contentView = nil; readerWindow.close() }
    try await until("重新打开旧版后的原句高亮") {
      guard let web = findWeb(returned) else { return false }
      let marked = try await web.callAsyncJavaScript(
        "return [...(CSS.highlights.get('target') || [])].map(r=>r.toString()).join('')",
        arguments: [:], in: nil, contentWorld: .defaultClient)
      return marked as? String == quote
    }
    let examples = try WrittenMarkdown.parse("> 普通引用\n\n```ad-missing\n原代码\n```\n\n> [!warning] <em>标题</em>\n> 正文")
    #expect(examples.html.contains("<blockquote>") && examples.html.contains("<pre>"))
    #expect(examples.html.contains("&lt;em&gt;") && !examples.html.contains("<em>标题"))
  }
  @Test func legacyVersionKeepsExistingPlainTextOffsets() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: folder)
    let legacy = try WrittenMarkdown.parse(note, callouts: false)
    let old = try store.publishWriting(store.saveWritingDraft(store.createWriting(.markdown), body: note),
                                       blocks: legacy.blocks.map(\.content))
    let published = try #require(old.currentVersionID)
    let id = UUID().uuidString
    // Recreate a pre-callout version, including its original block texts and stored renderer.
    try store.database.write { db in
      try db.execute(sql: """
        INSERT INTO document_version(id,document_id,ordinal,markdown_text,plain_text,text_sha256,renderer_version,created_at)
        SELECT ?,document_id,2,markdown_text,plain_text,text_sha256,'atlas-markdown-it-1',created_at
        FROM document_version WHERE id=?
        """, arguments: [id,published])
      try db.execute(sql: """
        INSERT INTO document_block(id,document_version_id,lineage_block_id,ordinal,block_kind,source_range_json,plain_text,text_sha256)
        SELECT lower(hex(randomblob(16))),?,lineage_block_id,ordinal,block_kind,source_range_json,plain_text,text_sha256
        FROM document_block WHERE document_version_id=?
        """, arguments: [id,published])
    }
    let version = try store.markdownVersion(id, documentID: old.id)
    #expect(!version.supportsCallouts)
    let page = try WrittenMarkdown.parse(version.body, callouts: version.supportsCallouts)
    let text = page.blocks[1].content.text
    let quote = "只保存草稿就够了吗？"
    let found = try #require(text.range(of: quote))
    let start = text[..<found.lowerBound].unicodeScalars.count
    let selection = [WritingSelection(block: 1, start: start, end: start + quote.unicodeScalars.count, quote: quote)]
    let ref = try store.captureWritingSource(versionID: id, selection: selection)
    #expect(try store.resolveWritingSource(ref, in: id) == selection)
  }
  private func makeWindow(_ view: NSView) -> NSWindow {
    let window = NSWindow(contentRect: .init(x: 20,y: 20,width: 520,height: 340),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFront(nil)
    return window
  }
  @Test func answerCalloutMapsRepeatedSelectionToExactMarkdown() async throws {
    let raw = "```ad-note\ntitle: 输入草稿\n\n保留 **输入草稿**\n```"
    var range: NSRange?
    let host = NSHostingView(rootView: AnswerReader(text: raw, selectedSource: { _, value, _ in range = value }))
    let window = makeWindow(host)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await until("回答提示块与动作按钮") {
      guard let web = findWeb(host) else { return false }
      return try await web.callAsyncJavaScript("""
        const t=document.querySelector('.callout-note strong');if(!t)return false;
        const r=new Range();r.selectNodeContents(t);getSelection().removeAllRanges();getSelection().addRange(r);
        document.querySelector('#ask-fragment').click();return true;
        """, arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool == true
    }
    try await until("回答片段返回原生区间") {
      guard let web = findWeb(host) else { return false }
      _ = try await web.callAsyncJavaScript("document.querySelector('#ask-fragment').click()",arguments:[:],in:nil,contentWorld:.defaultClient)
      return range != nil
    }
    #expect(range == (raw as NSString).range(of: "输入草稿",options:.backwards))
  }
}
