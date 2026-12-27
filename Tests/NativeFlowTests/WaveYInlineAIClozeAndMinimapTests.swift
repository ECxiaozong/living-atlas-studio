import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveYInlineAIClozeAndMinimapTests {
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

  @Test func inlineAIMakeClozeAndKeyPointsPromptsAreBilingualAndSafe() throws {
    let profile = try ProviderProfile(address: "http://127.0.0.1:11434/v1", model: "qwen2.5")
    #expect(InlineAIAction.allCases.count == 8)

    let zhCloze = try InlineAIPromptBuilder.prepare(
      profile: profile,
      selectedText: "知识锁用认知突破替代数值钥匙。",
      surroundingContext: "箱庭设计",
      action: .makeCloze,
      customInstruction: nil,
      isChinese: true
    )
    #expect(InlineAIAction.makeCloze.title(isChinese: true) == "生成填空")
    #expect(zhCloze.question.contains("生成填空"))
    #expect(zhCloze.systemPrompt.contains("{{概念}}"))

    let enCloze = try InlineAIPromptBuilder.prepare(
      profile: profile,
      selectedText: "Knowledge locks replace numeric keys with insight.",
      surroundingContext: "Metroidvania",
      action: .makeCloze,
      customInstruction: nil,
      isChinese: false
    )
    #expect(InlineAIAction.makeCloze.title(isChinese: false) == "Make Cloze")
    #expect(enCloze.question.contains("Make Cloze"))
    #expect(enCloze.systemPrompt.contains("{{term}}"))

    #expect(InlineAIAction.keyPoints.title(isChinese: true) == "提炼要点")
    #expect(InlineAIAction.keyPoints.title(isChinese: false) == "Key Points")
  }

  @Test func captureWaveYArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_Y_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    let regions: [BoardMinimapView.Region] = [
      .init(frame: CGRect(x: 0, y: 0, width: 420, height: 280), color: AtlasPalette.regionStyle(for: "r1")),
      .init(frame: CGRect(x: 480, y: 40, width: 380, height: 260), color: AtlasPalette.regionStyle(for: "r2")),
    ]
    let cards: [BoardMinimapView.Card] = [
      .init(frame: CGRect(x: 24, y: 48, width: 170, height: 96), selected: true, status: BoardTag("已定稿", .sage)),
      .init(frame: CGRect(x: 220, y: 64, width: 170, height: 110), selected: false, status: BoardTag("核心", .slate)),
      .init(frame: CGRect(x: 510, y: 80, width: 160, height: 96), selected: false, status: BoardTag("风险", .terracotta)),
      .init(frame: CGRect(x: 690, y: 120, width: 140, height: 90), selected: false, status: BoardTag("待定", .ochre)),
    ]

    for mode in schemes {
      // 1. Cartographic Compass Minimap
      try await ui.withWindow(
        BoardMinimapView(
          cards: cards,
          regions: regions,
          camera: MapCamera(x: 80, y: 40, zoom: 0.9),
          flight: CanvasGestureCamera(),
          viewportSize: CGSize(width: 960, height: 640),
          navigate: { _, _ in }
        )
        .padding(16)
        .background(AtlasPalette.cream)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)minimap.png"))
      }

      // 2. Inline AI Atelier Panel (mounted on a real editor with local Ollama)
      let profile = try ProviderProfile(address: "http://127.0.0.1:11434/v1", model: "qwen2.5:14b")
      let editor = BoardWikiLinkTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 340))
      editor.string = "知识锁用认知突破替代数值钥匙，形成探索与反馈的稳态回路。"
      editor.inlineAIProvider = { (profile, nil, nil) }
      let hostWindow = NSWindow(
        contentRect: NSRect(x: 200, y: 200, width: 540, height: 380),
        styleMask: [.titled, .closable],
        backing: .buffered,
        defer: false
      )
      hostWindow.isReleasedWhenClosed = false
      hostWindow.appearance = NSAppearance(named: mode.appearance)
      hostWindow.contentView = editor
      hostWindow.makeKeyAndOrderFront(nil)
      let panel = InlineAIEditPanel(editor: editor, target: NSRange(location: 0, length: 14))
      panel.present(in: hostWindow)
      panel.appearance = NSAppearance(named: mode.appearance)
      try await Task.sleep(for: .milliseconds(300))
      try captureRetina(panel, to: outDir.appendingPathComponent("\(mode.prefix)inline-ai.png"))
      panel.dismiss(restore: false)
      hostWindow.orderOut(nil)
      hostWindow.close()
    }
  }
}
