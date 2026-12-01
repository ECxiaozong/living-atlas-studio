import AppKit
import AtlasCore
import SwiftUI
import Testing
@testable import LivingAtlas

@MainActor
struct WritingInputProfile {
  @Test func caretFollowsConfirmedInputAndYieldsToComposition() async throws {
    for field in [AtlasTypingTextView(frame: .init(x: 0,y: 0,width: 400,height: 140)),
                  CanvasTextView(frame: .init(x: 0,y: 0,width: 400,height: 140)),
                  QuestionText(frame: .init(x: 0,y: 0,width: 400,height: 140))] as [AtlasTypingTextView] {
      try await verifyCaret(field)
    }
  }

  private func verifyCaret(_ field: AtlasTypingTextView) async throws {
    let normalColor = NSColor.systemBlue
    field.insertionPointColor = normalColor
    let window = NSWindow(contentRect: field.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = field
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    window.makeFirstResponder(field)
    let unset = NSRange(location: NSNotFound, length: 0)
    field.string = "笔记"
    field.setSelectedRange(NSRange(location: 2, length: 0))
    field.insertText("一", replacementRange: unset)
    #expect(field.string == "笔记一")
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      #expect(field.isCaretGliding)
      try await Task.sleep(for: .milliseconds(220))
      #expect(!field.isCaretGliding)
      let drawn = try #require(field.layer?.sublayers?.first { $0.name == "AtlasInsertionPoint" })
      let native = field.firstRect(forCharacterRange: field.selectedRange(), actualRange: nil)
      let expected = field.convertToLayer(field.convert(window.convertFromScreen(native), from: nil))
      #expect(abs(drawn.frame.minX - expected.minX) < 2 && abs(drawn.frame.midY - expected.midY) < 2)
    }
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      let layer = try #require(field.layer?.sublayers?.first { $0.name == "AtlasInsertionPoint" })
      field.smoothTyping = true
      field.doCommand(by: #selector(NSResponder.moveLeft(_:)))
      field.doCommand(by: #selector(NSResponder.deleteForward(_:)))
      field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
      field.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
      field.insertText("一", replacementRange: unset)
      #expect(field.string == "笔记一")
      #expect(field.layer?.sublayers?.first { $0.name == "AtlasInsertionPoint" } === layer)
      #expect(layer.opacity == 1 && abs(layer.bounds.width - 2.1) < 0.01)
      field.setSelectedRange(NSRange(location: 0, length: 2))
      #expect(field.layer?.sublayers?.contains { $0.name == "AtlasInsertionPoint" } != true)
      field.setSelectedRange(NSRange(location: 3, length: 0))
    }
    field.setMarkedText("er", selectedRange: .init(location: 2,length: 0), replacementRange: unset)
    #expect(!field.isCaretGliding && field.hasMarkedText() && field.insertionPointColor == normalColor)
    field.insertText("二",replacementRange: unset)
    #expect(!field.isCaretGliding && field.string == "笔记一二")
    field.smoothTyping = false
    field.insertText("三",replacementRange: unset)
    #expect(!field.isCaretGliding && field.insertionPointColor == normalColor)
    field.smoothTyping = true
    field.insertText("四",replacementRange: unset)
    try await Task.sleep(for: .milliseconds(220))
    #expect(!field.isCaretGliding)

    field.allowsUndo = true
    field.string = "左边🗺️右边"
    let middle = ("左边🗺️" as NSString).length
    field.setSelectedRange(NSRange(location: middle, length: 0))
    field.setMarkedText("hui", selectedRange: .init(location: 3, length: 0), replacementRange: unset)
    #expect(field.hasMarkedText() && !field.isCaretGliding)
    field.insertText("恢复", replacementRange: unset)
    #expect(field.string == "左边🗺️恢复右边" && !field.hasMarkedText())
    #expect(field.selectedRange().location == middle + 2)
    field.breakUndoCoalescing()
    let undo = try #require(field.undoManager)
    try #require(undo.canUndo)
    undo.undo()
    #expect(field.string == "左边🗺️右边")
  }
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_WRITING_TIMINGS"] != nil))
  func measureConfirmedInputInCanvasNote() async throws {
    let output = try #require(ProcessInfo.processInfo.environment["ATLAS_WRITING_TIMINGS"])
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    var records: [[String: Any]] = []
    for (lines, smooth) in [(8,false),(8,true),(1800,false),(1800,true)] {
      let initial = String(repeating: "进程重建后，先恢复用户输入，再按需重新查询。\n", count: lines)
      let item = try store.saveWritingDraft(store.createWriting(.markdown), body: initial)
      let entry = try #require(store.atlasMap().entries.first { $0.target == item.id })
      try store.saveViewState(CanvasWritingState(editing: true), key: CanvasWritingState.key(entry.id))
      let suite = UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      defaults.set(smooth, forKey: "writing.smoothCaret")
      let host = NSHostingView(rootView: CanvasWritingObject(store: store, itemID: item.id, placementID: entry.id).defaultAppStorage(defaults))
      let window = NSWindow(contentRect: .init(x: 30,y: 30,width: 660,height: 440),
                            styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = host
      window.orderBack(nil)
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      func editor(_ view: NSView) -> CanvasTextView? {
        if let field = view as? CanvasTextView { return field }
        return view.subviews.lazy.compactMap(editor).first
      }
      for _ in 0..<100 where editor(host)?.string != initial { try await Task.sleep(for: .milliseconds(30)) }
      let field = try #require(editor(host))
      window.makeFirstResponder(field)
      field.setSelectedRange(NSRange(location: initial.utf16.count, length: 0))
      var times = [Double](), input = [Double]()
      for index in 0..<35 {
        let start = ProcessInfo.processInfo.systemUptime
        field.insertText("字", replacementRange: NSRange(location: NSNotFound, length: 0))
        let inserted = ProcessInfo.processInfo.systemUptime
        window.displayIfNeeded()
        if index >= 5 { input.append((inserted-start)*1000); times.append((ProcessInfo.processInfo.systemUptime-start)*1000) }
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(try store.writing(id: item.id).draft == initial + String(repeating: "字", count: 35))
      records.append(["initialCharacters": initial.count, "smooth":smooth, "milliseconds": times, "insert":input])
    }
    try JSONSerialization.data(withJSONObject: records).write(to: URL(fileURLWithPath: output))
  }
}
