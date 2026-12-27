import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAESTEMAndInkCraftTests {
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

  @Test func captureWaveAEArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AE_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let started = Date().addingTimeInterval(-2310)
    let lesson = ClassroomLessonSession(startedAt: started)
    let summary = EndOfClassSummary(
      lesson: lesson,
      ownership: BlackboardProblemOwnership(entries: [], cards: [:]),
      marks: [
        CanvasSketchElement(kind: .freehand, points: [.init(.zero), .init(x: 40, y: 20)], sessionID: lesson.id),
        CanvasSketchElement(kind: .freehand, points: [.init(.zero), .init(x: 60, y: 30)], sessionID: lesson.id),
        CanvasSketchElement(kind: .freehand, points: [.init(.zero), .init(x: 80, y: 10)], sessionID: lesson.id),
      ],
      stop: nil,
      now: Date()
    )
    let suite = "WaveAE-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite) ?? .standard
    defer { defaults.removePersistentDomain(forName: suite) }
    let journal = StudentJournal(defaults: defaults, workspace: f.store.workspaceID, canvas: f.store.canvasID)

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      // 1. BlackboardFunctionPlotSheet
      try await ui.withWindow(
        BlackboardFunctionPlotSheet(insert: { _ in })
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)function-plot.png"))
      }

      // 2. EndOfClassSheet
      try await ui.withWindow(
        EndOfClassSheet(
          summary: summary,
          store: f.store,
          journal: journal,
          exported: {},
          finish: {},
          onResumeClass: {}
        )
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)end-of-class.png"))
      }

      // 3. BlackboardWelcomeCard
      try await ui.withWindow(
        BlackboardWelcomeCard(importProblems: { _ in false }, perform: { _ in })
          .padding(24)
          .background(AtlasPalette.cream)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)blackboard-welcome.png"))
      }
    }
  }
}
