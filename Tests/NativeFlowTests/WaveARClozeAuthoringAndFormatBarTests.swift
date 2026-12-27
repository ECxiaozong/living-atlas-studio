import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveARClozeAuthoringAndFormatBarTests {
  private let ui = WaveQNeighborhoodJournalGridUITests()

  private func captureRetina(_ window: NSWindow, to url: URL) throws {
    guard let view = window.contentView else { return }
    view.layoutSubtreeIfNeeded()
    let bounds = view.bounds
    let width = max(1, Int(bounds.width.rounded()))
    let height = max(1, Int(bounds.height.rounded()))
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: width * 2,
      pixelsHigh: height * 2,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else { return }
    rep.size = bounds.size
    view.cacheDisplay(in: bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: url, options: .atomic)
  }

  @Test func clozeSlashCommandAndToggleWrapRoundTrip() {
    #expect(MarkdownSlashCommand.cloze.template == "{{}}")
    #expect(MarkdownSlashCommand.cloze.cursorOffsetUTF16 == 2)
    #expect(MarkdownSlashMenu.matching("cloze").first == .cloze)
    #expect(MarkdownSlashMenu.matching("填空").contains(.cloze))
    #expect(MarkdownSlashMenu.matching("知识锁").contains(.cloze))

    let source = "核心原则：知识锁驱动探索。"
    let ns = source as NSString
    let termRange = ns.range(of: "知识锁")
    let wrapped = MarkdownFormatting.toggleWrap(.cloze, in: source, range: termRange)
    #expect(wrapped.replacement == "{{知识锁}}")
    let updated = ns.replacingCharacters(in: wrapped.range, with: wrapped.replacement)
    #expect(updated == "核心原则：{{知识锁}}驱动探索。")
    #expect((updated as NSString).substring(with: wrapped.selection) == "知识锁")

    // Toggling again on inner selection unwraps cleanly
    let unwrapped = MarkdownFormatting.toggleWrap(.cloze, in: updated, range: wrapped.selection)
    let restored = (updated as NSString).replacingCharacters(in: unwrapped.range, with: unwrapped.replacement)
    #expect(restored == source)
  }

  @Test func captureWaveARFormatBarWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AR_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]
    for mode in schemes {
      try await ui.withWindow(
        SelectionFormatBar(choose: { _ in }, ai: {})
          .padding(18)
          .background(AtlasPalette.paper)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)format-bar.png"))
      }
    }
  }
}
