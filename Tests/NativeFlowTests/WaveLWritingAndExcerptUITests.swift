import AppKit
import CoreText
import PDFKit
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveLWritingAndExcerptUITests {
  private typealias F = MarkdownFormatting
  private let harness = BoardOfficeTests()
  private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)

  init() { _ = NSApplication.shared }

  private func result(_ edit: F.Transform, _ text: String) -> String {
    (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
  }

  @Test func unicodeWrappingAndUnwrapping() {
    let word = "🧑🏽‍💻笔记"
    let text = "A " + word + "!"
    let range = NSRange(location: 2, length: word.utf16.count)
    for action in InlineFormat.allCases {
      let edit = F.toggleWrap(action, in: text, range: range)
      let wrapped = result(edit, text)
      let (left, right) = action.delimiters
      #expect(wrapped == "A " + left + word + right + "!")
      #expect((wrapped as NSString).substring(with: edit.selection) == (action == .link ? "url" : word))
      let undo = F.toggleWrap(action, in: wrapped, range: edit.selection)
      #expect(result(undo, wrapped) == text)
      #expect(undo.selection == range)
      let empty = F.toggleWrap(action, in: "", range: NSRange(location: 0, length: 0))
      #expect(empty.replacement == (action == .wikilink ? "[[" : left + right))
      #expect(empty.selection.location == left.utf16.count)
    }
    let link = "[title](https://atlas.example)"
    #expect(F.toggleWrap(.link, in: link, range: NSRange(location: 1, length: 5)).replacement == "title")
  }

  @Test func listsAndDate() throws {
    let text = "  内容\r\n\titem\nuntouched"
    let range = (text as NSString).range(of: "  内容\r\n\titem")
    let check = F.toggleChecklist(in: text, range: range)
    let checked = result(check, text)
    #expect(checked == "  - [ ] 内容\r\n\t- [ ] item\nuntouched")
    let tick = F.toggleChecklist(in: checked, range: check.selection)
    let done = result(tick, checked)
    #expect(done == "  - [x] 内容\r\n\t- [x] item\nuntouched")
    #expect(result(F.toggleChecklist(in: done, range: tick.selection), done) == checked)
    for (line, next) in [("- 中文", "\n- "), ("  * a", "\n  * "), ("+ b", "\n+ "),
      ("  - [x] done", "\n  - [ ] "), ("- [ ] todo", "\n- [ ] "), ("99. 🌲", "\n100. ")] {
      let edit = try #require(F.smartNewline(in: line, cursorUTF16: line.utf16.count))
      #expect(result(edit, line) == line + next)
    }
    #expect(F.smartNewline(in: "text", cursorUTF16: 4) == nil)
    #expect(F.smartNewline(in: "  - [ ]  ", cursorUTF16: 9)?.replacement == "  ")
    let indent = try #require(F.indentListLines(in: done, range: tick.selection, outdent: false))
    let nested = result(indent, done)
    #expect(nested == "    - [x] 内容\r\n  \t- [x] item\nuntouched")
    let back = try #require(F.indentListLines(in: nested, range: indent.selection, outdent: true))
    #expect(result(back, nested) == done)
    #expect(MarkdownSlashCommand.date.template(now: { Date(timeIntervalSince1970: 0) },
      timeZone: .gmt) == "1970-01-01")
  }

  private final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true } }

  private func withEditor(_ test: (BoardWikiLinkTextView, NSWindow) throws -> Void) throws {
    let bounds = CGRect(x: 0, y: 0, width: 560, height: 350)
    let window = KeyWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let editor = BoardWikiLinkTextView(frame: bounds)
    editor.isRichText = false
    editor.allowsUndo = true
    window.contentView = editor
    window.makeKeyAndOrderFront(nil)
    try #require(window.makeFirstResponder(editor))
    try test(editor, window)
  }

  private func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags, _ window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
  }

  @Test func liveFormattingUndoPalettePillAndIME() throws {
    try withEditor { editor, window in
      var visible: Bool { window.childWindows?.contains { $0.isVisible && !$0.canBecomeKey } == true }
      editor.string = "word"
      let undo = try #require(editor.undoManager)
      for (keyName, wanted) in [("b","**word**"), ("i","*word*"), ("e","`word`"), ("x","~~word~~"),
        ("t","- [ ] word"), ("k","[word](url)")] {
        editor.setSelectedRange(NSRange(location: 0, length: 4))
        let flags: NSEvent.ModifierFlags = ["t","x"].contains(keyName) ? [.command,.shift] : .command
        let event = try key(keyName, 0, flags, window)
        try #require(editor.performKeyEquivalent(with: event))
        #expect(editor.string == wanted)
        undo.undo()
        try #require(editor.string == "word")
      }
      editor.setSelectedRange(NSRange(location: 1, length: 0))
      #expect(!visible)
      let palette = try key("k", 40, .command, window)
      #expect(!editor.performKeyEquivalent(with: palette))
      editor.setSelectedRange(NSRange(location: 0, length: 4))
      #expect(visible && window.firstResponder === editor)
      NSApp.sendEvent(try key("\u{1b}", 53, [], window))
      #expect(!visible)
      editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: editor.selectedRange())
      #expect(editor.hasMarkedText() && !visible)
      let bold = try key("b", 11, .command, window)
      #expect(!editor.performKeyEquivalent(with: bold))
      editor.unmarkText()
    }
  }

  @Test func toolbarButtonPreservesFocus() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let window = KeyWindow(contentRect: CGRect(x: 50, y: 50, width: 540, height: 360),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let editor = BoardWikiLinkTextView(frame: window.contentView!.bounds)
    editor.isRichText = false
    editor.string = "word"
    window.contentView = editor
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(editor)
    editor.setSelectedRange(NSRange(location: 0, length: 4))
    try await harness.settle(window)
    let panel = try #require(window.childWindows?.first)
    let button = try #require(element("markdown.format.bold", in: panel))
    try #require(button.accessibilityPerformPress?() == true)
    try await harness.settle(window)
    #expect(editor.string == "**word**" && window.firstResponder === editor)
    window.makeFirstResponder(nil)
    #expect(window.childWindows?.isEmpty ?? true)
  }

  @Test func liveSlashAndListKeys() throws {
    try withEditor { editor, window in
      for command in [MarkdownSlashCommand.quote, .note, .toggle, .date] {
        editor.string = ""
        editor.insertText("/" + command.alias, replacementRange: NSRange(location: 0, length: 0))
        NSApp.sendEvent(try key("\r", 36, [], window))
        #expect(editor.string == command.template)
        if command == .toggle {
          #expect((editor.string as NSString).substring(with: editor.selectedRange()) == AtlasL10n.Slash.summary)
        }
      }
      editor.string = "1. one"
      editor.setSelectedRange(NSRange(location: 6, length: 0))
      editor.keyDown(with: try key("\r", 36, [], window))
      #expect(editor.string == "1. one\n2. ")
      editor.keyDown(with: try key("\t", 48, [], window))
      #expect(editor.string == "1. one\n  2. ")
      editor.keyDown(with: try key("\t", 48, .shift, window))
      #expect(editor.string == "1. one\n2. ")
    }
  }

  @Test func imagePasteDraftVersionIsolationAndUndo() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let item = try store.createWriting(.markdown)
    let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 3,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let data = try #require(image.representation(using: .png, properties: [:]))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setData(data, forType: .png)
    try withEditor { editor, _ in
      editor.onInsertImageData = { data, mime in
        #expect(mime == "image/png")
        return try? store.stageWritingImage(data, ownerID: item.id)
      }
      editor.paste(board)
      let hash = atlasHash(data)
      let ref = "atlas-asset://" + hash
      let body = editor.string
      try #require(body == "![](" + ref + ")\n")
      let draft = try store.saveWritingDraft(item, body: body)
      #expect(try store.readWritingImage(hash: hash, version: "draft:" + item.id).0 == data)
      #expect(throws: AtlasStoreError.self) { try store.readWritingImage(hash: hash, version: "draft:other") }
      let published = try store.publishWriting(draft, blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
      let version = try #require(published.currentVersionID)
      #expect(try store.writingImageLinks(version: version)[ref] == hash)
      #expect(try store.readWritingImage(hash: hash, version: version).0 == data)
      editor.undoManager?.undo()
      #expect(editor.string.isEmpty)
      board.setString("plain", forType: .string)
      #expect(!editor.insertImage(from: board, at: editor.selectedRange()))
      let file = root.appendingPathComponent("paste.png")
      try data.write(to: file)
      board.clearContents()
      board.writeObjects([file as NSURL])
      #expect(editor.insertImage(from: board, at: editor.selectedRange()))
      #expect(editor.string == body)
    }
    let version = try #require(store.writing(id: item.id).currentVersionID)
    let links = try store.writingImageLinks(version: version)
    let page = try WrittenMarkdown.parse("![](atlas-asset://" + atlasHash(data) + ")")
    var web: WKWebView?
    let preview = WritingPreview(imageStore: store, imageVersion: version, imageLinks: links,
      page: page, marks: [], focus: nil, onReady: { web = $0 }, onSelect: { _ in })
    let window = harness.nativeWindow(preview)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    for _ in 0..<160 where web == nil { try await Task.sleep(for: .milliseconds(50)) }
    let view = try #require(web)
    let loaded = try await view.callAsyncJavaScript("return document.querySelector('img')?.naturalWidth === 3",
      arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool
    #expect(loaded == true)
  }

  private struct Library: View {
    @ObservedObject var session: Session
    @ViewState var selection: PDFAnchor?
    var body: some View {
      if let store = session.store {
        if session.area == .library {
          ReadingPaper(s: session, store: store, selection: $selection)
        } else {
          MapOverview(s: session, store: store)
        }
      }
    }
  }

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var seen = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let match = find(child as AnyObject) { return match }
      }
      return nil
    }
    return find(window)
  }

  private func makePDF(_ store: AtlasStore, updating: String? = nil) throws -> AtlasPDF {
    let url = root.appendingPathComponent("Source.pdf")
    var box = CGRect(x: 0, y: 0, width: 480, height: 700)
    let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for line in ["First", updating == nil ? "Exact evidence" : "Completely revised"] {
      context.beginPDFPage(nil)
      context.textPosition = CGPoint(x: 50, y: 450)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line,
        attributes: [.font: NSFont.systemFont(ofSize: 18)])), context)
      context.endPDFPage()
    }
    context.closePDF()
    return try store.importPDF(at: url, updating: updating, deferPlacement: true)
  }

  @Test func canvasPageExcerptAndCommandZ() async throws {
    let domain = "WaveL." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
    defaults.set(true, forKey: CanvasHint.skipKey)
    let session = Session(defaults: defaults, atlasParent: root) { _ in nil }
    let store = try AtlasStore(directory: root)
    session.store = store
    let pdf = try makePDF(store)
    let page = try store.canvasPage(pdf, index: 1, at: CGPoint(x: 70, y: 40))
    try store.putCanvasEntries([page])
    var camera = MapCamera()
    camera.overview = false
    try store.saveViewState(camera, key: "map.camera")
    session.area = .overview
    session.docs = [pdf]
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let overview = MapOverview(s: session, store: store, selection: [page.id])
    let window = harness.nativeWindow(overview.defaultAppStorage(defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window, 650)
    let view = try #require(harness.native(CanvasPageSurface.Surface.self, in: window.contentView!))
    let hit = try #require(view.document?.findString("evidence", withOptions: []).first)
    view.setCurrentSelection(hit, animate: false)
    try await harness.settle(window)
    let button = try #require(element("pdf.excerpt.toCard", in: window))
    try #require(button.accessibilityPerformPress?() == true)
    try await harness.settle(window, 650)
    let link = try #require(store.listCardLinks().first)
    #expect(link.fromCardID == page.id && link.relation == .supports)
    #expect(element("card.pdf.citation." + link.toCardID, in: window) != nil)
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    #expect(window.makeFirstResponder(surface))
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try store.listCardLinks().isEmpty)
    #expect(try store.atlasMap().entries.map(\.id) == [page.id])
  }

  @Test func selectExcerptJumpAndHighlightFrozenPage() async throws {
    let domain = "WaveL." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
    defaults.set(true, forKey: CanvasHint.skipKey)
    let session = Session(defaults: defaults, atlasParent: root) { _ in nil }
    let store = try AtlasStore(directory: root)
    session.store = store
    let pdf = try makePDF(store)
    session.area = .library
    session.shownPDF = pdf
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let window = harness.nativeWindow(Library(session: session).defaultAppStorage(defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window, 600)
    let reader = try #require(harness.native(PDFView.self, in: window.contentView!))
    let hit = try #require(reader.document?.findString("evidence", withOptions: []).first)
    reader.go(to: hit)
    reader.setCurrentSelection(hit, animate: false)
    try await harness.settle(window)
    let button = try #require(element("pdf.excerpt.toCard", in: window))
    try #require(button.accessibilityPerformPress?() == true)
    try await harness.settle(window)
    let entry = try #require(store.atlasMap().entries.first { $0.board?.pdfExcerptSource != nil })
    #expect(entry.board?.pdfExcerptSource?.documentVersionID == pdf.versionID)
    let newer = try makePDF(store, updating: pdf.id)
    try #require(newer.versionID != pdf.versionID)
    let jump = try #require(element("pdf.excerpt.show", in: window))
    try #require(jump.accessibilityPerformPress?() == true)
    try await harness.settle(window, 850)
    let pill = try #require(element("card.pdf.citation." + entry.id, in: window))
    try #require(pill.accessibilityPerformPress?() == true)
    try await harness.settle(window, 700)
    let sheet = try #require(window.attachedSheet?.contentView)
    let pdfView = try #require(harness.native(PDFView.self, in: sheet))
    let highlighted = try #require(pdfView.highlightedSelections?.first)
    #expect(highlighted.string == "evidence")
    let page = try #require(highlighted.pages.first)
    #expect(pdfView.document?.index(for: page) == 1)
    let document = try #require(pdfView.document)
    let restored = try PDFAnchor.capture(highlighted, document: document, versionID: pdf.versionID)
    let reference = try #require(entry.board?.pdfExcerptSource?.referenceID)
    #expect(try store.canvasPDFAnchor(reference: reference) == restored)
  }
}
