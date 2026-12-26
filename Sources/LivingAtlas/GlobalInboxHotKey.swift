import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor final class GlobalInboxHotKey: ObservableObject {
  static let preferenceKey = "inbox.globalHotkeyEnabled"
  static let label = "⌥⇧N"
  private static let signature: OSType = 0x4C41494E // LAIN
  private static let identifier: UInt32 = 29

  static var isTestProcess: Bool {
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
      || Bundle.main.bundleURL.pathExtension == "xctest"
      || Bundle.main.executableURL?.lastPathComponent == "swiftpm-testing-helper"
      || CommandLine.arguments.first?.contains(".xctest/") == true
  }

  @Published private(set) var unavailable = false
  private let handler: () -> Void
  private var registration: EventHotKeyRef?
  private var eventHandler: EventHandlerRef?

  init(handler: @escaping () -> Void) { self.handler = handler }

  func setEnabled(_ enabled: Bool) {
    guard enabled else {
      unregister()
      unavailable = false
      return
    }
    guard registration == nil, !Self.isTestProcess,
      !CommandLine.arguments.contains("--verify-localizations") else { return }

    var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    // InstallApplicationEventHandler is a C macro, so call its underlying function.
    let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
      guard let event, let context else { return OSStatus(eventNotHandledErr) }
      var id = EventHotKeyID()
      let size = MemoryLayout<EventHotKeyID>.size
      let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, size, nil, &id)
      guard result == noErr, id.signature == GlobalInboxHotKey.signature, id.id == GlobalInboxHotKey.identifier else { return OSStatus(eventNotHandledErr) }
      MainActor.assumeIsolated { Unmanaged<GlobalInboxHotKey>.fromOpaque(context).takeUnretainedValue().handler() }
      return noErr
    }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    guard result == noErr else { unavailable = true; return }

    let id = EventHotKeyID(signature: Self.signature, id: Self.identifier)
    let registered = RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(optionKey | shiftKey), id,
      GetApplicationEventTarget(), 0, &registration)
    unavailable = registered != noErr
    if unavailable { unregister() }
  }

  private func unregister() {
    if let registration { UnregisterEventHotKey(registration) }
    if let eventHandler { RemoveEventHandler(eventHandler) }
    registration = nil
    eventHandler = nil
  }

  deinit {
    if let registration { UnregisterEventHotKey(registration) }
    if let eventHandler { RemoveEventHandler(eventHandler) }
  }
}

@MainActor final class GlobalInboxFloatingPanel: NSPanel, NSWindowDelegate {
  private var outsideClick: Any?
  private var localClick: Any?
  private var keyMonitor: Any?
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  init(controller: GlobalInboxController, session: Session) {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200),
      styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
    title = AtlasL10n.Inbox.floating
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isOpaque = false
    backgroundColor = .clear
    isFloatingPanel = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    delegate = self

    let content = GlobalInboxFloatingContent(controller: controller, close: { [weak self] in self?.dismiss() }) { [weak self] in
      NSSound(named: "Pop")?.play()
      self?.dismiss()
    }
    let hosting = NSHostingView(rootView: content.boardInlineAI(session: session))
    hosting.sizingOptions = [.minSize, .intrinsicContentSize]
    contentView = hosting
  }

  func toggle(appearance: AtlasAppearancePreference) {
    if isVisible { dismiss(); return }
    self.appearance = appearance.colorScheme.flatMap { AtlasAppearance($0).appKitAppearance }
    let cursor = NSEvent.mouseLocation
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main {
      let safe = screen.visibleFrame
      let size = contentView?.fittingSize ?? frame.size
      setContentSize(size)
      setFrameTopLeftPoint(NSPoint(x: safe.midX - frame.width / 2, y: safe.maxY - safe.height * 0.24))
    }
    makeKeyAndOrderFront(nil)
    if let host = contentView, let editor = Self.textView(in: host) { makeFirstResponder(editor) }
    installMonitors()
  }

  private static func textView(in view: NSView) -> NSTextView? {
    (view as? NSTextView) ?? view.subviews.lazy.compactMap { textView(in: $0) }.first
  }

  private func installMonitors() {
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    outsideClick = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
      MainActor.assumeIsolated { self?.dismissOutsideClick() }
    }
    localClick = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
      if let self, event.window !== self, event.window?.parent !== self { self.dismissOutsideClick() }
      return event
    }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, event.window === self, event.keyCode == UInt16(kVK_Escape),
        (self.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
      self.dismiss()
      return nil
    }
  }

  private func dismissOutsideClick() {
    if !GlobalInboxImageInput.choosingFiles { dismiss() }
  }

  func windowDidResignKey(_ notification: Notification) {
    if childWindows?.contains(where: { $0 is InlineAIEditPanel }) != true { dismissOutsideClick() }
  }

  private func dismiss() {
    for monitor in [outsideClick, localClick, keyMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
    outsideClick = nil
    localClick = nil
    keyMonitor = nil
    orderOut(nil)
  }
}

private struct GlobalInboxFloatingContent: View {
  @ObservedObject var controller: GlobalInboxController
  let close: () -> Void
  let saved: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(AtlasL10n.Inbox.title).font(AtlasTypeface.reading.font(22).weight(.medium))
        InboxPill(title: GlobalInboxHotKey.label)
        Spacer()
        Button(action: close) { Image(systemName: "xmark").frame(width: 22, height: 22) }
          .buttonStyle(.plain)
          .help(AtlasL10n.Board.关闭)
          .accessibilityLabel(AtlasL10n.Board.关闭)
      }
      GlobalInboxComposer(controller: controller, compact: true, autofocus: true, onSaved: saved)
    }
    .padding(14)
    .frame(width: 440)
    .fixedSize(horizontal: true, vertical: true)
    .background(AtlasPalette.cream, in: RoundedRectangle(cornerRadius: 12))
    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AtlasPalette.line, lineWidth: 0.75).allowsHitTesting(false) }
    .foregroundStyle(AtlasPalette.ink)
    .onAppear { controller.reload() }
  }
}
