import AppKit
import AtlasIPC
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveALBoardTableCLIAndTeleprompterTests {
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

  @Test func headlessBoardTableCLIAndMCPFormatsAndFilters() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()
    do {
      let store = try AtlasStore(directory: f.project)
      let regionID = try store.createMapRegion(title: "核心机制", frame: CGRect(x: 0, y: 0, width: 600, height: 420))
      let c1 = try store.quickCaptureCard(
        title: "箱庭知识锁",
        body: "核心公式：{{认知突破}} 替代数值钥匙。",
        status: BoardTag("已定稿", .sage),
        regionID: regionID,
        at: CGPoint(x: 40, y: 40)
      )
      let c2 = try store.quickCaptureCard(
        title: "探索稳态回路",
        body: "观察与行动构成负反馈调节。",
        status: BoardTag("风险", .terracotta),
        regionID: regionID,
        at: CGPoint(x: 320, y: 40)
      )
      _ = try store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
      _ = try store.lockCardForRecall(placementID: c1.id)
    }

    // 1. Default JSON output
    let json = try f.call(["board", "table", "--sort", "links", "--descending"])
    #expect(json["total_count"] == .number(2))
    let rows = try #require(try json["rows"]?.decoded([AgentValue].self))
    #expect(rows.count == 2)
    #expect(rows.allSatisfy { $0.fields?["link_count"] == .number(1) })
    #expect(rows.contains { $0.fields?["title"] == .string("箱庭知识锁") && $0.fields?["is_recall_due"] == .bool(true) })

    // 2. --due-only filter
    let dueOnly = try f.call(["board", "table", "--due-only"])
    #expect(dueOnly["total_count"] == .number(1))
    let dueRows = try #require(try dueOnly["rows"]?.decoded([AgentValue].self))
    #expect(dueRows.first?.fields?["title"] == .string("箱庭知识锁"))

    // 3. --status filter
    let riskOnly = try f.call(["board", "table", "--status", "风险"])
    #expect(riskOnly["total_count"] == .number(1))
    let riskRows = try #require(try riskOnly["rows"]?.decoded([AgentValue].self))
    #expect(riskRows.first?.fields?["title"] == .string("探索稳态回路"))

    // 4. --format markdown raw output
    let mdRaw = try f.run(["--project", f.project.path, "board", "table", "--format", "markdown"])
    let md = String(decoding: mdRaw, as: UTF8.self)
    #expect(md.contains("[[箱庭知识锁]]"))
    #expect(md.contains("[[探索稳态回路]]"))
    #expect(md.contains("| --- |"))

    // 5. --format csv raw output
    let csvRaw = try f.run(["--project", f.project.path, "board", "table", "--format", "csv", "--due-only"])
    let csv = String(decoding: csvRaw, as: UTF8.self)
    #expect(csv.contains("箱庭知识锁"))
    #expect(csv.contains("true"))
    #expect(!csv.contains("探索稳态回路"))

    // 6. MCP tools/call board_table
    let initReq = #"{"jsonrpc":"2.0","method":"initialize","id":1}"# + "\n"
    let tableReq = #"{"jsonrpc":"2.0","method":"tools/call","id":2,"params":{"name":"board_table","arguments":{"project_dir":"# +
      String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self) + #","format":"markdown"}}}"# + "\n"
    let raw = try f.run(["mcp"], input: initReq + tableReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n")
    #expect(lines.count == 2)
    let resp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    #expect(resp.fields?["result"]?.fields?["isError"] == .bool(false))
  }

  @Test func captureWaveALTeleprompterWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AL_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    let stop1 = BoardTourStop(
      title: "第 1 题 · 导数单调性与极值点偏移",
      speakerNote: """
      先让学生观察 $f(x) = \\ln x - ax$ 的定义域与渐近线趋势，不要急着求导。

      关键转折：当 $a > 0$ 时，唯一驻点为 $x_0 = \\frac{1}{a}$，左右单调性发生翻转。

      追问：若存在两点 $f(x_1) = f(x_2)$，对称轴是否仍在 $x_0$ 处？
      """,
      targetKind: .card(id: "q1")
    )
    let stop2 = BoardTourStop(title: "第 2 题 · 构造对称差函数", speakerNote: "令 g(x) = f(x) - f(2x0 - x)", targetKind: .card(id: "q2"))
    let stop3 = BoardTourStop(title: "第 3 题 · 课堂总结与变式", speakerNote: "回顾对数均值不等式", targetKind: .card(id: "q3"))
    let playback = BoardTourPlayback(route: .init(stops: [stop1, stop2, stop3]))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {})

    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    panel.setContentSize(.init(width: 460, height: 480))
    panel.controls.tools = true
    panel.display(playback, remote: remote)
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    try await helper.settle(panel, 500)
    try captureRetina(panel, to: outDir.appendingPathComponent("teleprompter-full.png"))

    panel.setCompact(true)
    try await helper.settle(panel, 300)
    try captureRetina(panel, to: outDir.appendingPathComponent("teleprompter-compact.png"))
  }
}
