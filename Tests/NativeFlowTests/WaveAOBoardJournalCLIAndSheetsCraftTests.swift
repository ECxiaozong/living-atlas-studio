import AppKit
import AtlasIPC
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAOBoardJournalCLIAndSheetsCraftTests {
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

  @Test func headlessBoardJournalCLIAndMCPPreview() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()
    let cardCountBefore: Int
    do {
      let store = try AtlasStore(directory: f.project)
      let c1 = try store.quickCaptureCard(
        title: "箱庭知识锁机制",
        body: "用 {{认知突破}} 替代数值钥匙。",
        status: BoardTag("核心", .slate),
        at: .zero
      )
      _ = try store.lockCardForRecall(placementID: c1.id)
      cardCountBefore = try store.atlasMap().entries.count
    }

    // 1. Default JSON preview for a specific date (read-only: does not create a card!)
    let json = try f.call(["board", "journal", "--date", "2026-12-27"])
    #expect(json["date"] == .string("2026-12-27"))
    #expect(json["existing_card_id"] == .null)
    let dueCount = try #require(json["due_recall_count"]?.integer)
    #expect(dueCount >= 1)
    let md = try #require(json["markdown"]?.text)
    #expect(md.contains("# 2026-12-27"))
    #expect(md.contains("[[箱庭知识锁机制]]"))

    // 2. Verify strictly read-only (no new card written)
    do {
      let store = try AtlasStore(directory: f.project)
      #expect(try store.atlasMap().entries.count == cardCountBefore)
    }

    // 3. Raw --format markdown output
    let mdRaw = try f.run(["--project", f.project.path, "board", "journal", "--date", "2026-12-27", "--format", "markdown"])
    let mdText = String(decoding: mdRaw, as: UTF8.self)
    #expect(mdText.contains("# 2026-12-27"))
    #expect(mdText.contains("[[箱庭知识锁机制]]"))

    // 4. MCP tools/call board_journal
    let initReq = #"{"jsonrpc":"2.0","method":"initialize","id":1}"# + "\n"
    let journalReq = #"{"jsonrpc":"2.0","method":"tools/call","id":2,"params":{"name":"board_journal","arguments":{"project_dir":"# +
      String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self) + #","date":"2026-12-27"}}}"# + "\n"
    let raw = try f.run(["mcp"], input: initReq + journalReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n")
    #expect(lines.count == 2)
    let resp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    #expect(resp.fields?["result"]?.fields?["isError"] == .bool(false))
  }

  @Test func captureWaveAOOutlineSheetWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AO_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()
    let store = try AtlasStore(directory: f.project)
    let r1 = try store.createMapRegion(title: "核心机制 · 知识锁", frame: CGRect(x: 0, y: 0, width: 520, height: 340))
    _ = try store.quickCaptureCard(title: "箱庭知识锁机制", body: "认知突破替代数值钥匙。", status: BoardTag("核心", .slate), regionID: r1, at: CGPoint(x: 20, y: 40))
    _ = try store.quickCaptureCard(title: "探索稳态回路", body: "正负反馈维持探索平衡。", status: BoardTag("已定稿", .sage), regionID: r1, at: CGPoint(x: 280, y: 40))
    let outline = try store.boardOutline()

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      try await ui.withWindow(
        BoardOutlineSheet(
          outline: outline,
          boardTitle: "非线性探究主画板",
          jump: { _ in },
          tour: { _ in },
          close: {},
          loadCardBodies: { [:] }
        )
        .frame(width: 560, height: 420)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)outline-sheet.png"))
      }
    }
  }
}
