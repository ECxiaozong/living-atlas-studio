import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAQArchivalSegmentedCraftTests {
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

  @Test func zeroStockSegmentedPickersRemainInParchmentViews() throws {
    let sourcesRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // NativeFlowTests
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // LivingAtlasMac
      .appendingPathComponent("Sources/LivingAtlas", isDirectory: true)
    let files = try FileManager.default.contentsOfDirectory(
      at: sourcesRoot,
      includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "swift" }
    let allowedDarkCurtainFallback: Set<String> = ["PresenterTeleprompterPanel.swift"]
    var offenders: [String] = []
    for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      if allowedDarkCurtainFallback.contains(file.lastPathComponent) { continue }
      let content = try String(contentsOf: file, encoding: .utf8)
      if content.contains(".pickerStyle(.segmented)") {
        offenders.append(file.lastPathComponent)
      }
    }
    #expect(offenders.isEmpty, "Use AtlasSegmentedControl instead of stock .pickerStyle(.segmented): \(offenders.joined(separator: ", "))")
  }

  @Test func captureWaveAQSegmentedShowcaseWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AQ_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    struct SegmentedShowcase: View {
      @State private var appearance: AtlasAppearancePreference = .light
      @State private var mode = true
      @State private var style = AcademicCitationStyle.bibtex
      var body: some View {
        VStack(alignment: .leading, spacing: 16) {
          AtlasSegmentedControl(
            selection: $appearance,
            options: [
              .init(value: .light, title: "浅色", icon: "sun.max"),
              .init(value: .dark, title: "深色", icon: "moon.stars"),
              .init(value: .system, title: "跟随系统", icon: "circle.lefthalf.filled")
            ]
          )
          .frame(width: 340)
          AtlasSegmentedControl(
            selection: $mode,
            options: [
              .init(value: false, title: "表格", icon: "tablecells"),
              .init(value: true, title: "看板", icon: "rectangle.split.3x1")
            ],
            compact: true
          )
          .frame(width: 196)
          AtlasSegmentedControl(
            selection: $style,
            options: [
              .init(value: .apa, title: "APA"),
              .init(value: .mla, title: "MLA"),
              .init(value: .chicago, title: "Chicago"),
              .init(value: .bibtex, title: "BibTeX")
            ]
          )
          .frame(width: 380)
        }
        .padding(24)
        .background(AtlasPalette.paper)
      }
    }

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]
    for mode in schemes {
      try await ui.withWindow(
        SegmentedShowcase()
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)segmented-showcase.png"))
      }
    }
  }
}
