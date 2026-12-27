import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import AtlasIPC
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveBCBoardSummaryCLIAndOutlineLockTests {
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

  private func waitForElement(_ id: String, in window: NSWindow, attempts: Int = 50) async throws -> AnyObject {
    for _ in 0..<attempts {
      if let found = ui.element(id, in: window) { return found }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw NSError(domain: "WaveBC", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing element \(id)"])
  }

  @Test func headlessBoardSummaryCLIAndMCPDeliverUnifiedDashboardMetrics() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()

    do {
      let store = try AtlasStore(directory: f.project)
      let c1 = try store.quickCaptureCard(
        title: "知识锁机制",
        body: "箱庭探索用 {{认知突破}} 替代数值钥匙。",
        status: BoardTag("核心", .sage),
        at: CGPoint(x: 0, y: 0)
      )
      let c2 = try store.quickCaptureCard(
        title: "未锁填空卡",
        body: "利用 {{结构同构}} 连接远距知识域。",
        status: BoardTag("核心", .sage),
        at: CGPoint(x: 300, y: 0)
      )
      try store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
      _ = try store.lockCardForRecall(placementID: c1.id)
    }

    func runJSON(_ args: [String]) throws -> [String: AgentValue] {
      let data = try f.run(args)
      let value = try JSONDecoder().decode(AgentValue.self, from: data)
      return try #require(value.fields)
    }

    // 1. CLI JSON mode
    let payload = try runJSON(["board", "summary", "--project", f.project.path])
    let result = try #require(payload["result"]?.fields)
    #expect(result["card_count"] == .number(2))
    #expect(result["link_count"] == .number(1))
    #expect(result["cloze_card_count"] == .number(2))
    #expect(result["unlocked_cloze_count"] == .number(1))
    #expect(result["board_locked_count"] == .number(1))
    #expect(result["board_due_count"] == .number(1))
    #expect(result["recall"]?.fields?["total"] == .number(1))
    #expect(result["recall"]?.fields?["due_now"] == .number(1))

    // 2. CLI Markdown mode
    let mdPayload = try runJSON(["board", "summary", "--format", "markdown", "--project", f.project.path])
    let md = try #require(mdPayload["result"]?.text)
    #expect(md.contains("**Cards**: 2"))
    #expect(md.contains("**Cloze Cards**: 2 (1 unlocked)"))
    #expect(md.contains("**Atlas Knowledge Locks**: 1 total"))

    // 3. MCP tools/list exposes board_summary and tools/call executes it cleanly
    let encodedPath = String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self)
    let listReq = #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}"# + "\n"
    let callReq = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"board_summary","arguments":{"project_dir":"# + encodedPath + #"}}}"# + "\n"
    let raw = try f.run(["mcp"], input: listReq + callReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n").map(String.init)
    #expect(lines.count == 2)

    let listResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[0].utf8))
    let tools = try #require(try listResp.fields?["result"]?.fields?["tools"]?.decoded([AgentValue].self))
    #expect(tools.contains { $0.fields?["name"] == .string("board_summary") })

    let callResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    #expect(callResp.fields?["result"]?.fields?["isError"] == .bool(false))
    #expect(lines[1].contains("unlocked_cloze_count"))
  }

  @Test func boardOutlineLockedBadgeAndFilterToggleAndRetinaRender() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let region = try f.store.createMapRegion(title: "认知探索核心区", frame: CGRect(x: -40, y: -40, width: 680, height: 320))
    let c1 = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "用 {{认知突破}} 替代数值钥匙。",
      status: BoardTag("核心", .sage),
      regionID: region,
      at: CGPoint(x: 0, y: 0)
    )
    _ = try f.store.quickCaptureCard(
      title: "普通背景资料",
      body: "用于对照验证大纲知识锁筛选的未锁定卡片。",
      status: BoardTag("已定稿", .slate),
      regionID: region,
      at: CGPoint(x: 320, y: 0)
    )
    _ = try f.store.lockCardForRecall(placementID: c1.id)

    let scene = try f.store.boardSnapshotScene(fullText: true)
    let outline = BoardOutline(regions: scene.groups, entries: scene.map.entries, reviewMarks: []) { entry in
      scene.cards[entry.target]?.title ?? ""
    }
    let lockedOnly = outline.filtered(by: "", onlyWithOpenReviews: false, onlyCardIDs: [c1.id])
    #expect(lockedOnly.totalCardCount == 1)
    #expect(lockedOnly.sections.first?.cards.first?.id == c1.id)

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_BC_SHOTS"].flatMap {
      $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
    }

    let sheet = BoardOutlineSheet(
      outline: outline,
      boardTitle: "认知探究板",
      lockedCardIDs: [c1.id],
      jump: { _ in },
      tour: { _ in },
      close: {},
      loadCardBodies: { [:] }
    )
    .frame(width: 500, height: 420)

    try await ui.withWindow(sheet) { window in
      _ = try await waitForElement("outline.filter.locked", in: window)
      _ = try await waitForElement("outline.card.locked." + c1.id, in: window)

      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("outline-lock-light.png"))
      }

      try await ui.press("outline.filter.locked", in: window)
      try await Task.sleep(for: .milliseconds(160))
      _ = try await waitForElement("outline.card.locked." + c1.id, in: window)
    }

    if let outDir {
      try await ui.withWindow(sheet.preferredColorScheme(.dark)) { window in
        window.appearance = NSAppearance(named: .darkAqua)
        _ = try await waitForElement("outline.filter.locked", in: window)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("outline-lock-dark.png"))
      }
    }
  }
}
