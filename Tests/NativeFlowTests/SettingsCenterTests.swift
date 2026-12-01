import AppKit
import SwiftUI
import Vision
import Testing
import AtlasIPC
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct SettingsCenterTests {
  @Test func pluginsSectionIsBetweenModelsAndAgent() {
    #expect(SettingsSection.allCases == [.models, .plugins, .agent, .backup, .general])
    #expect(SettingsSection.plugins.title == AtlasL10n.Center.plugins)
    #expect(SettingsSection.plugins.icon == "puzzlepiece.extension")
  }

  @Test func sectionsFillWindowAndAdvancedPermissionsScrollToEnd() async throws {
    let id = UUID().uuidString
    let root = URL(fileURLWithPath: "/private/tmp/atlas-" + id.prefix(6))
    let defaults = try #require(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id); try? FileManager.default.removeItem(at: root) }
    defaults.set(root.appendingPathComponent("恢复点").path, forKey: RecoveryPolicy.rootKey)
    let service = AtlasAgentService(paths: AgentPaths(directory: root.appendingPathComponent("ipc")), preferences: defaults)
    let session = Session(defaults: defaults, agentAccess: service)
    try session.open(root.appendingPathComponent("远航手册"), creating: true)
    defer { service.attach(store: nil) }
    let store = try #require(session.store)
    #expect(service.permissions(for: store) == .full)
    _ = try store.saveRecoveryPoint(at: RecoveryPolicy.root(store, defaults: defaults), force: true)
    let host = NSHostingView(rootView: SettingsCenterView().environmentObject(session)
      .defaultAppStorage(defaults).preferredColorScheme(.light))
    let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 820, height: 580),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.center()
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }

    func layout() async throws {
      try await Task.sleep(for: .milliseconds(220))
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
    }
    func scrolls(_ view: NSView) -> [NSScrollView] {
      (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls)
    }
    // Read the composited window pixels, including SwiftUI controls that AppKit doesn't expose in a test host.
    func visibleLabels(containing text: String) throws -> [CGRect] {
      let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      let input = root.appendingPathComponent("window.png")
      try #require(bitmap.representation(using: .png, properties: [:])).write(to: input)
      let worker = Process(), output = Pipe()
      worker.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
      worker.arguments = [try #require(Bundle.module.url(forResource: "ReadWindowLabels", withExtension: "swift")).path,
                          input.path, text]
      worker.standardOutput = output
      try worker.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      worker.waitUntilExit()
      try #require(worker.terminationStatus == 0)
      return try JSONDecoder().decode([CGRect].self, from: data).map {
        VNImageRectForNormalizedRect($0, Int(host.bounds.width), Int(host.bounds.height))
      }
    }
    func press(_ text: String) throws {
      let frame = try #require(visibleLabels(containing: text).first)
      for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: kind, location: CGPoint(x: frame.midX, y: frame.midY),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        window.sendEvent(event)
      }
    }
    let names = ["01-设置中心-模型与ChatGPT登录", "02-设置中心-插件", "03-设置中心-外部Agent与CLI",
      "04-设置中心-图谱与备份", "05-设置中心-通用与操控"]
    for (section, name) in zip(SettingsSection.allCases, names) {
      session.openSettings(section)
      try await layout()
      let scroll = try #require(scrolls(host).first)
      #expect(scrolls(host).count == 1 && scrolls(scroll.documentView!).isEmpty)
      #expect(scroll.frame.height >= host.bounds.height - 80)
      #expect(try visibleLabels(containing: AtlasL10n.Center.done).count == 1)
      if let path = ProcessInfo.processInfo.environment["ATLAS_V20_SHOTS"] {
        let directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try #require(window.backingScaleFactor == 2 && bitmap.pixelsWide == 1640 && bitmap.pixelsHigh == 1160)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
      }
    }
    window.setContentSize(NSSize(width: 760, height: 540))
    session.openSettings(.agent)
    try await layout()
    func scrollToBottom() async throws -> NSScrollView {
      let scroll = try #require(scrolls(host).first)
      let document = try #require(scroll.documentView)
      #expect(scrolls(document).isEmpty)
      let bottom = NSPoint(x: 0, y: max(0, document.bounds.maxY - scroll.contentSize.height))
      scroll.contentView.scroll(to: bottom)
      scroll.reflectScrolledClipView(scroll.contentView)
      try await layout()
      return scroll
    }
    _ = try await scrollToBottom()
    let advancedLabel = AtlasL10n.Center.advanced.split(separator: "·").last?.trimmingCharacters(in: .whitespaces)
    try press(try #require(advancedLabel))
    try await layout()
    _ = try await scrollToBottom()
    try press(AtlasL10n.Center.override)
    try await layout()
    #expect(service.hasOverride(for: store))
    let scroll = try await scrollToBottom()
    let document = try #require(scroll.documentView)
    #expect(document.bounds.height > scroll.contentSize.height)
    #expect(try visibleLabels(containing: AtlasL10n.Center.apply).count == 1)
  }
}
