import AppKit
import AtlasCore
import SwiftUI
import Testing
@testable import LivingAtlas

@Suite(.serialized) @MainActor struct GlobalInboxUITests {
  @Test func controllerSavesFiltersDeletesAndRestores() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let controller = makeController(root)
    let idea = try controller.save(body: "Frame the horizon #Field")
    let photo = try controller.save(body: "", images: [.init(data: sampleImage().data, ocr: "Coastal survey")])
    #expect(controller.notes.count == 2)
    #expect(controller.tagCounts.first?.tag == "Field" && controller.tagCounts.first?.count == 1)
    #expect(controller.filtered(query: "COASTAL survey", imagesOnly: true).map(\.id) == [photo.id])
    #expect(controller.filtered(query: "horizon", tag: "field").map(\.id) == [idea.id])
    controller.togglePin(idea)
    #expect(controller.filtered(pinnedOnly: true).map(\.id) == [idea.id])
    #expect(controller.notes.first?.id == idea.id)
    #expect(controller.edit(idea, title: nil, body: "Watch the tide #Field"))
    #expect(controller.filtered(query: "tide").first?.id == idea.id)
    controller.delete(photo)
    #expect(controller.lastDeleted?.id == photo.id)
    #expect(controller.filtered(imagesOnly: true).isEmpty)
    controller.undoDelete()
    #expect(controller.lastDeleted == nil)
    #expect(controller.filtered(imagesOnly: true).map(\.id) == [photo.id])
    #expect(controller.lastError == nil)
  }

  @Test func controllerReloadsOnExternalStoreChanges() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let controller = makeController(root)
    let external = try GlobalInboxStore(directory: root).add(body: "Paper reference")
    let deadline = ContinuousClock.now + .seconds(2)
    while controller.notes.isEmpty, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(controller.notes == [external])
  }

  @Test func inboxIsAvailableWithoutAnOpenWorkspace() async throws {
    let root = temporaryRoot()
    let domain = "LivingAtlas.inbox.test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer {
      defaults.removePersistentDomain(forName: domain)
      try? FileManager.default.removeItem(at: root)
    }
    let session = Session(defaults: defaults, inbox: makeController(root)) { _ in nil }
    session.area = .inbox
    let (window, host) = makeWindow(Workspace().environmentObject(session), width: 920, height: 660)
    defer { window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(180))
    host.layoutSubtreeIfNeeded()
    #expect(session.store == nil)
    #expect(session.area == .inbox)
    let field = try #require(editor(in: host))
    #expect(window.firstResponder === field)
  }

  @Test func commandReturnSavesFromTheNativeEditor() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let controller = makeController(root)
    let (window, host) = makeWindow(GlobalInboxComposer(controller: controller, autofocus: true,
      draft: "Sketch the landing #layout"), width: 560, height: 250)
    defer { window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(150))
    host.layoutSubtreeIfNeeded()
    let field = try #require(editor(in: host))
    let submit = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    #expect(field.performKeyEquivalent(with: submit))
    let note = try #require(controller.notes.first)
    #expect(note.title == nil && note.body == "Sketch the landing #layout" && note.tags == ["layout"])
  }

  @Test func clipboardDecodesPngAndTiffAndLeavesPlainTextToTheEditor() throws {
    let text = NSPasteboardItem()
    text.setString("Ordinary text", forType: .string)
    #expect(GlobalInboxController.clipboardBitmap(reading: text.data(forType:)) == nil)

    let sample = try sampleImage()
    let image = NSPasteboardItem()
    image.setData(sample.data, forType: .png)
    #expect(GlobalInboxController.clipboardBitmap(reading: image.data(forType:))?.0 == sample.data)

    let tiff = NSPasteboardItem()
    let data: Data? = sample.image.tiffRepresentation
    tiff.setData(try #require(data), forType: .tiff)
    let png = try #require(GlobalInboxController.clipboardBitmap(reading: tiff.data(forType:))?.0)
    #expect(png.starts(with: [0x89, 0x50, 0x4e, 0x47]))
  }

  @Test func indexesBackgroundRecognitionResults() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let image = try sampleImage().data
    let controller = GlobalInboxController(store: GlobalInboxStore(directory: root)) { url in
      let stored = try Data(contentsOf: url)
      guard stored == image else { throw CocoaError(.fileReadCorruptFile) }
      return "COASTAL SURVEY\nNORTH TRAIL"
    }
    let note = try controller.save(body: "Crossing hours", images: [.init(data: image)])
    let deadline = ContinuousClock.now + .seconds(3)
    while controller.filtered(query: "survey north").isEmpty, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(30))
    }
    #expect(controller.filtered(query: "survey north").map(\.id) == [note.id])
    #expect(try controller.store.list(query: "survey").map(\.id) == [note.id])
  }

  @Test func detectsUnitTestHostBeforeRegisteringTheGlobalShortcut() {
    #expect(GlobalInboxHotKey.isTestProcess)
  }

  @Test func inboxAndShortcutLabelsAreLocalized() {
    #expect(AtlasL10n.Inbox.title(language: "en") == "Inbox")
    #expect(AtlasL10n.Inbox.title(language: "zh-Hans") == "随手记")
    #expect(AtlasL10n.Inbox.globalShortcut(language: "en") == "Global Quick Inbox shortcut (⌥⇧N)")
    #expect(AtlasL10n.Inbox.globalShortcut(language: "zh-Hans") == "全局随手记快捷键 (⌥⇧N)")
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_RENDER_PREVIEWS"] == "1"))
  func renderLightAndDarkPreviews() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let output = URL(fileURLWithPath: "/tmp/mac-w29-inbox-previews", isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let controller = makeController(root.appendingPathComponent("Inbox"))
    let board = try AtlasStore(directory: root.appendingPathComponent("Atlas"), title: "Coastal Notebook")
    let picture = try sampleImage()
    let archived = try controller.save(body: "Keep the trail markers with the route notes. #Field")
    #expect(controller.send(archived, into: board, at: .zero))
    let imageNote = try controller.save(body: "Save the last crossing time from the sign. #Field #Routes",
      images: [.init(data: picture.data, ocr: "COASTAL SURVEY\nNorth trail / crossing closes at 17:40")])
    controller.togglePin(imageNote)
    try controller.save(body: "Try a smaller key for the map symbols. #Layout")

    for appearance in [AtlasAppearance.light, .dark] {
      let main = GlobalInboxView(controller: controller, board: board,
        draft: "Sketch a margin for field observations. #Layout", draftImages: [picture])
      try await render(main, width: 890, height: 1040, appearance: appearance,
        at: output.appendingPathComponent("inbox-view-\(appearance.rawValue).png"))
      let popover = GlobalInboxPopoverView(controller: controller,
        draft: "Trail notes for Friday #Field", draftImages: [picture],
        openInbox: Button(AtlasL10n.Inbox.openInbox) {})
      try await render(popover, width: 380, height: 420, appearance: appearance,
        at: output.appendingPathComponent("inbox-popover-\(appearance.rawValue).png"))
    }
  }

  private func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("atlas-inbox-" + UUID().uuidString, isDirectory: true)
  }

  private func makeController(_ url: URL) -> GlobalInboxController {
    GlobalInboxController(store: GlobalInboxStore(directory: url), recognizeImage: nil)
  }

  private func editor(in view: NSView) -> NSTextView? {
    (view as? NSTextView) ?? view.subviews.lazy.compactMap { editor(in: $0) }.first
  }

  private func makeWindow<Content: View>(_ content: Content, width: CGFloat, height: CGFloat) -> (NSWindow, NSHostingView<Content>) {
    let host = NSHostingView(rootView: content)
    host.sizingOptions = []
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    return (window, host)
  }

  private func render<Content: View>(_ view: Content, width: CGFloat, height: CGFloat, appearance: AtlasAppearance,
                                    at url: URL) async throws {
    let content = view.frame(width: width, height: height, alignment: .top)
      .background(AtlasPalette.cream).environment(\.colorScheme, appearance.colorScheme)
    let (window, host) = makeWindow(content, width: width, height: height)
    window.appearance = appearance.appKitAppearance
    defer { window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(240))
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    #expect(bitmap.pixelsWide >= Int(width) && bitmap.pixelsHigh >= Int(height))
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: url, options: .atomic)
  }

  private func sampleImage() throws -> GlobalInboxDraftImage {
    let image = NSImage(size: NSSize(width: 600, height: 360), flipped: true) { rect in
      NSColor(srgbRed: 0.91, green: 0.89, blue: 0.80, alpha: 1).setFill()
      rect.fill()
      NSColor(srgbRed: 0.23, green: 0.33, blue: 0.29, alpha: 1).setFill()
      NSRect(x: 32, y: 33, width: 536, height: 9).fill()
      let heading: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 48, weight: .semibold),
        .foregroundColor: NSColor.black]
      ("COASTAL SURVEY" as NSString).draw(at: CGPoint(x: 30, y: 71), withAttributes: heading)
      let text: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 27, weight: .medium),
        .foregroundColor: NSColor.black]
      ("NORTH TRAIL" as NSString).draw(at: CGPoint(x: 34, y: 180), withAttributes: text)
      ("Crossing closes at 17:40" as NSString).draw(at: CGPoint(x: 34, y: 225), withAttributes: text)
      return true
    }
    let tiff = try #require(image.tiffRepresentation)
    let (bytes, bitmap) = try #require(GlobalInboxController.pngImage(tiff))
    return GlobalInboxDraftImage(data: bytes, image: bitmap)
  }
}
