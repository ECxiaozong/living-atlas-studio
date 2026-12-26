import AppKit
import SwiftUI

/// The front window owns the command. Text and sheets keep their native undo domain.
@MainActor enum CanvasHistoryRoute {
  static func isEditingText(in window: NSWindow?) -> Bool {
    guard let responder = window?.firstResponder else { return false }
    if let text = responder as? NSTextView, text.isEditable { return true }
    if responder is NSTextField { return true }
    if (responder as? NSTextInputClient)?.hasMarkedText() == true { return true }
    return false
  }

  /// A menu or non-activating panel can temporarily own key focus. Use the document that owns the edit.
  static var commandWindow: NSWindow? {
    if let modal = NSApp.modalWindow { return modal }
    if let key = NSApp.keyWindow {
      if !(key is PresenterTeleprompterPanel) || isEditingText(in: key) { return key }
    }
    return NSApp.mainWindow ??
      NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain }
  }

  static func canvas(in window: NSWindow?, forHistory: Bool = false) -> MapSurface? {
    guard let window, window.attachedSheet == nil, !window.isSheet, let root = window.contentView else { return nil }
    guard !isEditingText(in: window) else { return nil }
    func find(_ view: NSView) -> MapSurface? {
      guard !view.isHidden else { return nil }
      if let surface = view as? MapSurface, surface.participatesInCanvasCommands,
         forHistory ? surface.allowsHistoryUndo : !surface.canvasOverlayOpen {
        return surface
      }
      for child in view.subviews {
        if let surface = find(child) { return surface }
      }
      return nil
    }
    return find(root)
  }

  static func perform(redo: Bool, in window: NSWindow?) {
    if let surface = canvas(in: window, forHistory: true), let replay = surface.replayLayout {
      replay(redo)
      return
    }
    guard let responder = (window?.attachedSheet ?? window)?.firstResponder,
          (responder as? NSTextInputClient)?.hasMarkedText() != true else { return }
    if let text = responder as? NSTextView, text.isEditable {
      text.breakUndoCoalescing()
      replay(redo: redo, with: text.undoManager)
      return
    }
    let selector = NSSelectorFromString(redo ? "redo:" : "undo:")
    if !responder.tryToPerform(selector, with: nil) {
      replay(redo: redo, with: responder.undoManager)
    }
  }
  private static func replay(redo: Bool, with manager: UndoManager?) {
    guard let manager else { return }
    if redo {
      if manager.canRedo { manager.redo() }
    } else if manager.canUndo {
      manager.undo()
    }
  }
}

struct DuplicateCanvasButton: View {
  var body: some View {
    Button(AtlasL10n.Craft.duplicate) {
      _ = CanvasHistoryRoute.canvas(in: CanvasHistoryRoute.commandWindow)?.duplicateObjects?()
    }
  }
}

struct CanvasHistoryCommands: Commands {
  var body: some Commands {
    CommandGroup(after: .pasteboard) {
      DuplicateCanvasButton().keyboardShortcut("d")
    }
    CommandGroup(replacing: .undoRedo) {
      Button(AtlasL10n.Feedback.撤销) { CanvasHistoryRoute.perform(redo: false, in: CanvasHistoryRoute.commandWindow) }
        .keyboardShortcut("z")
      Button(AtlasL10n.Canvas.重做) { CanvasHistoryRoute.perform(redo: true, in: CanvasHistoryRoute.commandWindow) }
        .keyboardShortcut("z", modifiers: [.command, .shift])
    }
  }
}
