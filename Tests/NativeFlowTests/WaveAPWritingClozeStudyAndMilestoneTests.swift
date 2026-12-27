import AppKit
import Foundation
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAPWritingClozeStudyAndMilestoneTests {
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

  @Test func writingPreviewSupportsInteractiveStudyClozeInLiveWebView() async throws {
    let markdown = """
    # 非线性超文本 · 填空自测

    箱庭探索的核心机制是用 {{知识锁}} 替代数值钥匙，通过 {{探索稳态回路}} 实现长程认知迁移。

    在多视图架构中，所有透镜共享同一份 {{版本化空间卡片}} 真源。
    """
    let page = try WrittenMarkdown.parse(markdown)
    #expect(page.previewDocument.contains("mark class=\"atlas-cloze\""))
    #expect(page.previewDocument.contains("body.cloze-study mark.atlas-cloze:not(.revealed)"))

    var readyWeb: WKWebView?
    try await ui.withWindow(
      WritingPreview(
        clozeStudy: true,
        page: page,
        marks: [],
        focus: nil,
        onReady: { readyWeb = $0 },
        onSelect: { _ in }
      )
      .frame(width: 560, height: 340)
      .background(AtlasPalette.paper)
    ) { window in
      let deadline = Date().addingTimeInterval(6)
      while readyWeb == nil && Date() < deadline {
        try await Task.sleep(for: .milliseconds(50))
      }
      let web = try #require(readyWeb)
      try await Task.sleep(for: .milliseconds(200))

      let isStudyOn = try await web.evaluateJavaScript("document.body.classList.contains('cloze-study')") as? Bool
      #expect(isStudyOn == true)

      let clozeCount = try await web.evaluateJavaScript("document.querySelectorAll('mark.atlas-cloze').length") as? Int
      #expect(clozeCount == 3)

      // Click first cloze -> becomes revealed; second stays masked (transparent color)
      let firstRevealed = try await web.evaluateJavaScript("""
        (() => {
          const all = document.querySelectorAll('mark.atlas-cloze');
          all[0].click();
          return all[0].classList.contains('revealed');
        })()
      """) as? Bool
      #expect(firstRevealed == true)

      let diag = try await web.evaluateJavaScript("""
        (() => {
          const el = document.querySelectorAll('mark.atlas-cloze')[1];
          const cs = getComputedStyle(el);
          return JSON.stringify({
            tag: el.tagName,
            cls: el.className,
            bodyCls: document.body.className,
            color: cs.color,
            fill: cs.webkitTextFillColor,
            borderBottomStyle: cs.borderBottomStyle,
            bg: cs.backgroundColor,
            hasRule: document.documentElement.outerHTML.includes('cloze-study mark.atlas-cloze:not(.revealed)')
          });
        })()
      """) as? String
      #expect(diag?.contains("\"color\":\"rgba(0, 0, 0, 0)\"") == true, "diag: \(diag ?? "nil")")

      if let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AP_SHOTS"], !outPath.isEmpty {
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("writing-cloze-study.png"))
      }

      // Click again -> hides again
      let toggledBack = try await web.evaluateJavaScript("""
        (() => {
          const first = document.querySelector('mark.atlas-cloze');
          first.click();
          return first.classList.contains('revealed');
        })()
      """) as? Bool
      #expect(toggledBack == false)
    }

    // Also verify Dark Mode rendering cleanly with .preferredColorScheme(.dark)
    if let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AP_SHOTS"], !outPath.isEmpty {
      let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
      var darkWeb: WKWebView?
      try await ui.withWindow(
        WritingPreview(
          clozeStudy: true,
          page: page,
          marks: [],
          focus: nil,
          onReady: { darkWeb = $0 },
          onSelect: { _ in }
        )
        .frame(width: 560, height: 340)
        .background(AtlasPalette.paper)
        .preferredColorScheme(.dark)
      ) { window in
        window.appearance = NSAppearance(named: .darkAqua)
        let deadline = Date().addingTimeInterval(6)
        while darkWeb == nil && Date() < deadline {
          try await Task.sleep(for: .milliseconds(50))
        }
        let web = try #require(darkWeb)
        try await Task.sleep(for: .milliseconds(200))
        _ = try await web.evaluateJavaScript("document.querySelector('mark.atlas-cloze').click()")
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("dark-writing-cloze-study.png"))
      }
    }
  }
}
