import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveUUtilityCraftAndAudioPinUITests {
  private let harness = BoardOfficeTests()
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

  @Test func audioCardPinTimestampButtonInvokesCallback() async throws {
    var pinned: Double?
    let descriptor = BoardMediaDescriptor(kind: .audio, source: "lecture.m4a", durationSeconds: 320)
    try await ui.withWindow(
      BoardMediaCardFace(
        descriptor: descriptor,
        title: "控制论导论录音",
        preview: nil,
        selected: true,
        action: {},
        audioTrack: nil,
        onPinTimestamp: { pinned = $0 }
      )
      .frame(width: 340, height: 112)
    ) { window in
      try await ui.press("media.audio.pinTimestamp", in: window)
      #expect(pinned == 0)
    }
  }

  @Test func captureWaveUArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_U_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let c1 = try f.store.quickCaptureCard(title: "知识锁机制", body: "关联 [[正负反馈]] 与 [04:12]", status: BoardTag("已定稿", .sage), at: .zero)
    let c2 = try f.store.quickCaptureCard(title: "正负反馈", body: "稳态回路", status: BoardTag("核心", .slate), at: CGPoint(x: 320, y: 0))
    let c3 = try f.store.quickCaptureCard(title: "园林借景", body: "空间悬念", status: BoardTag("待定", .ochre), at: CGPoint(x: 160, y: 240))
    try f.store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
    try f.store.connectCards(fromCardID: c1.id, toCardID: c3.id, relation: .analogous_to)

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      // 1. Engraved Keyboard Shortcuts Sheet
      try await ui.withWindow(
        BoardShortcutsSheet()
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 704, height: 552))
        try await harness.settle(window, 350)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)shortcuts-sheet.png"))
      }

      // 2. Archival Share & Academic Citations Sheet
      try await ui.withWindow(
        BoardShareSheet(
          store: f.store,
          selectedRegions: [],
          initialFormat: "citations",
          viewport: CGRect(x: 0, y: 0, width: 1200, height: 800),
          zoom: 1
        )
        .environmentObject(f.session)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 566, height: 584))
        try await harness.settle(window, 450)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)share-citations.png"))
      }

      // 3. Crisp Halo Relations Mini-Graph
      try await ui.withWindow(
        ZStack {
          AtlasPalette.cream.ignoresSafeArea()
          CardRelationsPopover(
            card: c1,
            title: "知识锁机制",
            candidates: [.init(id: c2.id, title: "正负反馈", region: nil), .init(id: c3.id, title: "园林借景", region: nil)],
            load: { try f.store.cardGraphSummary(cardID: c1.id) },
            connect: { _, _ in }, remove: { _ in }, open: { _ in }, jump: { _, _ in }, close: {},
            onFocusNeighborhood: {}
          )
          .paperSheet(cornerRadius: 14, elevated: true)
        }
        .frame(width: 480, height: 640)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 480, height: 640))
        try await harness.settle(window, 350)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)relations-minigraph.png"))
      }
    }
  }
}
