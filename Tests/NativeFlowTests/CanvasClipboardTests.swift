import AppKit
import AtlasCore
import SwiftUI
import Testing

@testable import LivingAtlas

@MainActor @Suite(.serialized) struct CanvasClipboardTests {
  private struct Camera: Codable {
    let x, y, zoom: Double
    let overview: Bool
  }

  private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let surface = view as? T { return surface }
    for child in view.subviews {
      if let surface = find(type, in: child) { return surface }
    }
    return nil
  }

  @Test func independentMarkdownUsesThePinnedVersionAndKeepsItsOwnEditHistory() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let copyID: String = try {
      let store = try AtlasStore(directory: root)
      let body = "# 状态恢复\n\n先保存查询条件。"
      let original = try store.publishWriting(store.createWriting(.markdown, canvasOrigin: .zero, initialText: body),
        blocks: WrittenMarkdown.parse(body).blocks.map(\.content))
      let v1 = try #require(original.currentVersionID)
      let entry = try #require(store.atlasMap().entries.first { $0.target == original.id })
      let v2Text = body + "\n\n新版补记。"
      let current = try store.publishWriting(store.saveWritingDraft(original, body: v2Text),
        blocks: WrittenMarkdown.parse(v2Text).blocks.map(\.content))
      let liveDraft = try store.saveWritingDraft(current, body: "尚未提交的修改")
      #expect(throws: AtlasStoreError.self) { try store.deriveMarkdown(placement: entry.id, at: .zero) }
      try store.saveViewState(CanvasWritingState(pinnedVersion: v1), key: CanvasWritingState.key(entry.id))
      let copy = try store.deriveMarkdown(placement: entry.id, at: CGPoint(x: 500, y: 40))
      #expect(copy.id != original.id && copy.currentVersionID != v1)
      #expect(try store.writingVersions(copy).map(\.body) == [body])
      let edit = "副本自己的理解。"
      _ = try store.publishWriting(store.saveWritingDraft(copy, body: edit), blocks: WrittenMarkdown.parse(edit).blocks.map(\.content))
      #expect(try store.writing(id: original.id) == liveDraft)
      return copy.id
    }()
    let reopened = try AtlasStore(directory: root)
    let copied = try #require(reopened.atlasMap().entries.first { $0.target == copyID })
    #expect(try reopened.markdownEntranceLabels()[copied.id] == "最新 · v2 · 独立副本 · 派生自 v1")
  }

  @Test func windowCopiesPinnedEditionAndPastesByProjectIdentity() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults) { _ in nil }
    let project = root.appendingPathComponent("来源")
    try session.open(project, creating: true)
    let store = try #require(session.store)
    let source = "进程结束后，ViewModel 中的对象也随之释放。"
    let newer = source + "\n\n版本二补记。"
    let v1 = try store.publishWriting(store.createWriting(.markdown, canvasOrigin: .init(x: 120, y: 120), initialText: source),
      blocks: WrittenMarkdown.parse(source).blocks.map(\.content))
    let pin = try #require(v1.currentVersionID)
    let v2 = try store.publishWriting(store.saveWritingDraft(v1, body: newer),
      blocks: WrittenMarkdown.parse(newer).blocks.map(\.content))
    let original = try #require(store.atlasMap().entries.first { $0.target == v1.id })
    try store.saveViewState(CanvasWritingState(pinnedVersion: pin), key: CanvasWritingState.key(original.id))
    try store.saveViewState(Camera(x: 100-original.x, y: 100-original.y, zoom: 1, overview: true), key: "map.camera")
    try session.refresh(store)

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let window = NSWindow(contentRect: .init(x: 20, y: 20, width: 960, height: 640),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func mount(_ project: AtlasStore, session: Session) async throws -> MapSurface {
      let host = NSHostingView(rootView: MapOverview(s: session, store: project, clipboard: board))
      window.contentView = host
      window.makeKeyAndOrderFront(nil)
      try await Task.sleep(for: .milliseconds(250))
      return try #require(find(MapSurface.self, in: host))
    }
    let map = try await mount(store, session: session)
    func mouse(_ type: NSEvent.EventType, x: Double, y: Double) throws {
      let location = map.convert(.init(x: x, y: y), to: nil)
      let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
      switch type {
      case .leftMouseDown:
        let host = try #require(window.contentView)
        let local = host.superview?.convert(location, from: nil) ?? location
        #expect(host.hitTest(local) === map)
        map.mouseDown(with: event)
      case .leftMouseDragged: map.mouseDragged(with: event)
      default: map.mouseUp(with: event)
      }
    }
    try mouse(.leftMouseDown, x: 70, y: 70)
    try mouse(.leftMouseDragged, x: 155, y: 155)
    try mouse(.leftMouseUp, x: 155, y: 155)
    try await Task.sleep(for: .milliseconds(130))
    #expect(window.firstResponder === map)
    let copy = #selector(MapSurface.copy(_:)), paste = #selector(MapSurface.paste(_:))
    #expect(window.firstResponder?.tryToPerform(copy, with: nil) == true)
    #expect(board.string(forType: .string) == source)
    let data = try #require(board.data(forType: CanvasPasteboard.type))
    let payload = try JSONDecoder().decode(CanvasPasteboard.self, from: data)
    #expect(payload.workspace == store.workspaceID && payload.references.map(\.pin) == [pin])
    #expect(window.firstResponder?.tryToPerform(paste, with: nil) == true)
    let sameTarget = try store.atlasMap().entries.filter { $0.target == v1.id }
    #expect(sameTarget.count == 2)
    let copied = try #require(sameTarget.first { $0.id != original.id })
    #expect(try store.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(copied.id))?.pinnedVersion == pin)
    #expect(try store.writing(id: v1.id).currentVersionID == v2.currentVersionID)
    try store.replayMapEdit(redo: false)
    #expect(try store.atlasMap().entries.filter { $0.target == v1.id }.map(\.id) == [original.id])
    try store.replayMapEdit(redo: true)
    let foreignSession = Session(defaults: defaults) { _ in nil }
    try foreignSession.open(root.appendingPathComponent("接收"), creating: true)
    let foreign = try #require(foreignSession.store)
    let destination = try await mount(foreign, session: foreignSession)
    #expect(window.makeFirstResponder(destination))
    #expect(window.firstResponder?.tryToPerform(paste, with: nil) == true)
    let document = try #require(foreign.atlasMap().entries.first { $0.kind == "document" })
    #expect(document.target != original.target)
    #expect(try foreign.writing(id: document.target).draft == source)
    try await Task.sleep(for: .milliseconds(300))
    let host = try #require(window.contentView)
    let editor = try #require(find(CanvasTextView.self, in: host))
    #expect(window.makeFirstResponder(editor))
    #expect(window.firstResponder === editor && editor.responds(to: copy) && editor.responds(to: paste))
    let range = (source as NSString).range(of: "进程结束后")
    editor.setSelectedRange(range)
    let textBoard = NSPasteboard.withUniqueName()
    defer { textBoard.releaseGlobally() }
    #expect(editor.writeSelection(to: textBoard, types: editor.writablePasteboardTypes))
    #expect(textBoard.string(forType: .string) == "进程结束后")
    editor.setSelectedRange(.init(location: (source as NSString).length, length: 0))
    #expect(editor.readSelection(from: textBoard))
    #expect(editor.string == source + "进程结束后")
    #expect(try foreign.atlasMap().entries.filter { $0.kind == "document" }.count == 1)
    #expect(try store.atlasMap().entries.contains { $0.id == copied.id && $0.target == original.target })
    #expect(try store.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(copied.id))?.pinnedVersion == pin)
  }
}
