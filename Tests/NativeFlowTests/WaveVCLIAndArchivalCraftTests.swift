import AppKit
import AtlasIPC
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveVCLIAndArchivalCraftTests {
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

  @Test func headlessBoardBridgesAndRecallCLIAndMCP() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()
    let lockedID: String
    do {
      let store = try AtlasStore(directory: f.project)

      // Populate two clusters + a cross-cluster bridge candidate + a Knowledge Lock cloze card
      let c1 = try store.quickCaptureCard(
        title: "箱庭知识锁机制",
        body: "核心原则：{{知识锁}} 用认知突破替代数值钥匙，形成探索稳态回路。",
        status: BoardTag("已定稿", .sage),
        at: CGPoint(x: 0, y: 0)
      )
      let c2 = try store.quickCaptureCard(
        title: "探索稳态回路",
        body: "观察与行动构成负反馈调节。",
        status: BoardTag("核心", .slate),
        at: CGPoint(x: 320, y: 0)
      )
      let c3 = try store.quickCaptureCard(
        title: "园林借景与认知突破",
        body: "通过空间框景和知识锁制造柳暗花明的探索稳态回路。",
        status: BoardTag("待定", .ochre),
        at: CGPoint(x: 780, y: 200)
      )
      try store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
      lockedID = try store.lockCardForRecall(placementID: c1.id, now: Date().addingTimeInterval(-3600)).id
      _ = c3
    }

    // 1. Headless CLI: atlas board bridges --limit 10
    let bridgeResult = try f.call(["board", "bridges", "--limit", "10"])
    #expect(bridgeResult["node_count"] == .number(3))
    #expect(bridgeResult["edge_count"] == .number(1))
    #expect(bridgeResult["orphan_count"] == .number(1))
    let bridges = try #require(try bridgeResult["bridges"]?.decoded([AgentValue].self))
    #expect(!bridges.isEmpty)

    // 2. Headless CLI: atlas board recall --due-only
    let recallResult = try f.call(["board", "recall", "--due-only"])
    let stats = try #require(recallResult["stats"]?.fields)
    #expect(stats["total"] == .number(1))
    #expect(stats["due_now"] == .number(1))
    let cards = try #require(try recallResult["cards"]?.decoded([AgentValue].self))
    #expect(cards.count == 1)
    let firstCard = try #require(cards.first?.fields)
    #expect(firstCard["id"] == .string(lockedID))
    #expect(firstCard["is_cloze"] == .bool(true))
    #expect(firstCard["is_due"] == .bool(true))

    // 3. MCP initialize & tools/call for board_bridges + board_recall
    let initReq = #"{"jsonrpc":"2.0","method":"initialize","id":1}"# + "\n"
    let bridgesReq = #"{"jsonrpc":"2.0","method":"tools/call","id":2,"params":{"name":"board_bridges","arguments":{"project_dir":"# +
      String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self) + #","limit":5}}}"# + "\n"
    let recallReq = #"{"jsonrpc":"2.0","method":"tools/call","id":3,"params":{"name":"board_recall","arguments":{"project_dir":"# +
      String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self) + #","due_only":true}}}"# + "\n"
    let raw = try f.run(["mcp"], input: initReq + bridgesReq + recallReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n")
    #expect(lines.count == 3)
    let initResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[0].utf8))
    #expect(initResp.fields?["result"]?.fields?["serverInfo"]?.fields?["version"] == .string("0.59.0"))
    let bridgesResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    #expect(bridgesResp.fields?["result"]?.fields?["isError"] == .bool(false))
    let recallResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[2].utf8))
    #expect(recallResp.fields?["result"]?.fields?["isError"] == .bool(false))
  }

  @Test func captureWaveVArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_V_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let c1 = try f.store.quickCaptureCard(title: "箱庭知识锁机制", body: "核心原则：用认知突破替代数值钥匙", status: BoardTag("待定", .ochre), at: .zero)
    let c2 = try f.store.quickCaptureCard(title: "非线性叙事风险", body: "需要验证关键路径可达性，避免死锁。", status: BoardTag("风险", .terracotta), at: CGPoint(x: 320, y: 0))
    let c3 = try f.store.quickCaptureCard(title: "三层图谱架构", body: "原文引用、空间画布与关系拓扑解耦。", status: BoardTag("已定稿", .sage), at: CGPoint(x: 160, y: 220))
    try f.store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .critiques)
    try f.store.connectCards(fromCardID: c1.id, toCardID: c3.id, relation: .supports)
    _ = try f.store.addBoardReviewMark(targetID: c2.id, kind: .question, note: "确认第二幕是否存在软锁路径")

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      // 1. Board Review Hub
      try await ui.withWindow(
        BoardReviewHub(
          store: f.store,
          revision: UUID(),
          close: {},
          spotlight: { _ in },
          locate: { _, _ in },
          openMark: { _ in },
          openSticker: { _ in },
          finalize: { _ in },
          resolve: { _ in }
        )
        .frame(width: 428, height: 560)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)review-hub.png"))
      }

      // 2. Board Revision History
      try await ui.withWindow(
        BoardRevisionHistory(store: f.store, locate: { _ in })
          .padding(18)
          .frame(width: 560, height: 380, alignment: .topLeading)
          .background(AtlasPalette.paper)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)revision-history.png"))
      }

      // 3. Atlas Search Panel
      let session = Session()
      try await ui.withWindow(
        AtlasSearchPanel(
          store: f.store,
          profile: nil,
          onOpen: { _ in },
          onAsk: { _ in },
          initialQuery: "知识锁"
        )
        .environmentObject(session)
        .frame(width: 820, height: 540)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(550))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)atlas-search.png"))
      }
    }
  }
}
