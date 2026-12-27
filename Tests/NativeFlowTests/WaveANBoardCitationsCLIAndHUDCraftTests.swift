import AppKit
import AtlasIPC
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveANBoardCitationsCLIAndHUDCraftTests {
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

  @Test func headlessBoardCitationsCLIAndMCPFormats() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()
    do {
      let store = try AtlasStore(directory: f.project)
      let page = try ExternalResearch.pasted("Spatial Hypertext Field Guide", url: URL(string: "https://example.org/hypertext")!)
      let ref = try store.freezeWeb(page, quote: page.text, save: true)
      let web = try #require(try store.frozenWeb(reference: ref))
      try store.placeLibraryItem(id: web.id, kind: "document")
      _ = try store.quickCaptureCard(
        title: "非线性超文本空间设计笔记",
        body: "三类边解耦模型与冻结上下文清单。",
        at: CGPoint(x: 300, y: 40)
      )
    }

    // 1. Default JSON output
    let json = try f.call(["board", "citations"])
    #expect(json["scope"] == .string("board"))
    let count = try #require(json["count"]?.integer)
    #expect(count == 2)
    let sources = try #require(try json["sources"]?.decoded([AgentValue].self))
    #expect(sources.contains { $0.fields?["kind"] == .string("web") && $0.fields?["url"] == .string("https://example.org/hypertext") })
    #expect(sources.contains { $0.fields?["title"] == .string("非线性超文本空间设计笔记") && $0.fields?["kind"] == .string("note") })

    // 2. BibTeX raw output
    let bibRaw = try f.run(["--project", f.project.path, "board", "citations", "--format", "bibtex"])
    let bib = String(decoding: bibRaw, as: UTF8.self)
    #expect(bib.contains("@online{"))
    #expect(bib.contains("https://example.org/hypertext"))
    #expect(bib.contains("非线性超文本空间设计笔记"))

    // 3. APA raw output
    let apaRaw = try f.run(["--project", f.project.path, "board", "citations", "--format", "apa", "--workspace-all"])
    let apa = String(decoding: apaRaw, as: UTF8.self)
    #expect(apa.contains("非线性超文本空间设计笔记"))

    // 4. MCP tools/call board_citations
    let initReq = #"{"jsonrpc":"2.0","method":"initialize","id":1}"# + "\n"
    let citeReq = #"{"jsonrpc":"2.0","method":"tools/call","id":2,"params":{"name":"board_citations","arguments":{"project_dir":"# +
      String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self) + #","format":"bibtex"}}}"# + "\n"
    let raw = try f.run(["mcp"], input: initReq + citeReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n")
    #expect(lines.count == 2)
    let resp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    #expect(resp.fields?["result"]?.fields?["isError"] == .bool(false))
  }

  @Test func captureWaveANHUDAndShortcutsWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AN_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    let stop1 = BoardTourStop(
      title: "三类边解耦与版本化回源",
      speakerNote: "核心要点：严格分离追问来源、主题归属与语义关系，让每一次引用均可跨版本精确回溯。",
      targetKind: .card(id: "s1")
    )
    let stop2 = BoardTourStop(title: "涌现式透镜与主动回忆", speakerNote: "表格、知识锁与图谱共享同一份画板真源。", targetKind: .card(id: "s2"))
    let stop3 = BoardTourStop(title: "60 Hz 渲染与本地检索", speakerNote: "300 卡片平移 p95 16.73 ms。", targetKind: .card(id: "s3"))
    var playback = BoardTourPlayback(route: .init(stops: [stop1, stop2, stop3]))
    playback.notesShown = true

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      try await ui.withWindow(
        VStack {
          Spacer()
          BoardPresentationHUD(
            tour: playback,
            blackboardMode: false,
            taughtStops: { [] },
            targetAvailable: true,
            selectionAvailable: true,
            appendFrame: {},
            error: nil,
            step: { _ in },
            select: { _ in },
            showNotes: { _ in },
            appendViewport: {},
            appendSelection: {},
            change: { _ in true },
            reset: {},
            toggleFullScreen: {},
            close: {}
          )
        }
        .frame(width: 640, height: 210)
        .background(AtlasPalette.paper)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)presentation-hud.png"))
      }

      try await ui.withWindow(
        BoardShortcutsSheet()
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)shortcuts-sheet.png"))
      }
    }
  }
}
