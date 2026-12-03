import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct BoardDiffInspectorTests {
  private func sample(_ kinds: Set<BoardDiffFilter>) -> BoardRevisionDiff {
    let added = kinds.contains(.added), edited = kinds.contains(.edited), removed = kinds.contains(.removed)
    func card(_ title: String) -> BoardRevisionDiff.Card {
      .init(id: title, canvasID: "atlas", targetID: title, title: title, statusTags: [], regionID: nil,
        location: .init(x: 0, y: 0), canLocate: false)
    }
    func edge(_ station: String) -> BoardRevisionDiff.Edge {
      .init(id: station, canvasID: "atlas", from: station, to: "gauge", fromTitle: station, toTitle: "Tide gauge",
        label: "Reference", relationKind: "reference", explanation: "", directed: true)
    }
    return .init(batch: .init(id: "survey", summary: "Survey revision", status: "applied", appliedAt: ""),
      canvasID: "atlas", boardID: nil, isRange: false,
      addedCards: added ? [card("North station")] : [], removedCards: removed ? [card("Old mooring")] : [],
      modifiedCards: edited ? [.init(card: card("Tide gauge"), title: nil, statusTags: nil,
        body: .init(before: "Read at high tide.", after: "Record both high and low tide."), movement: nil, region: nil)] : [],
      addedRegions: added ? [.init(id: "east", canvasID: "atlas", title: "Eastern shore")] : [],
      removedRegions: removed ? [.init(id: "bank", canvasID: "atlas", title: "Former bank")] : [],
      renamedRegions: edited ? [.init(id: "reach", canvasID: "atlas", title: .init(before: "Reach", after: "Upper reach"))] : [],
      addedEdges: added ? [edge("North station")] : [], removedEdges: removed ? [edge("Old mooring")] : [],
      summaryCounts: .init(addedCards: added ? 1 : 0, modifiedCards: edited ? 1 : 0, removedCards: removed ? 1 : 0,
        regionChanges: kinds.count, edgeChanges: [added, removed].filter { $0 }.count))
  }

  @Test func filterVisibilityAndCounts() {
    for kinds: Set<BoardDiffFilter> in [[], [.added], [.edited], [.removed], [.added, .edited],
      [.added, .removed], [.edited, .removed], [.added, .edited, .removed]] {
      let diff = sample(kinds)
      let choices = BoardDiffFilter.choices(for: diff)
      let ordered = BoardDiffFilter.allCases.filter { kinds.contains($0) }
      #expect(choices == (kinds.count >= 2 ? [.all] + ordered : []))
      #expect(BoardDiffFilter.added.count(in: diff) == (kinds.contains(.added) ? 3 : 0))
      #expect(BoardDiffFilter.edited.count(in: diff) == (kinds.contains(.edited) ? 2 : 0))
      #expect(BoardDiffFilter.removed.count(in: diff) == (kinds.contains(.removed) ? 3 : 0))
      #expect(BoardDiffFilter.all.count(in: diff) == ordered.reduce(0) { $0 + $1.count(in: diff) })
    }
  }

  @Test func selectionFiltersAllObjectTypesAndPreservesFullMarkdown() {
    let diff = sample([.added, .edited, .removed])
    let complete = BoardDiffMarkdown.render(diff)
    for kind in BoardDiffFilter.allCases {
      let rows = BoardDiffSections(diff, filter: kind)
      let added = kind == .all || kind == .added
      let edited = kind == .all || kind == .edited
      let removed = kind == .all || kind == .removed
      #expect(rows.addedCards == (added ? diff.addedCards : []))
      #expect(rows.addedRegions == (added ? diff.addedRegions : []))
      #expect(rows.addedEdges == (added ? diff.addedEdges : []))
      #expect(rows.modifiedCards == (edited ? diff.modifiedCards : []))
      #expect(rows.renamedRegions == (edited ? diff.renamedRegions : []))
      #expect(rows.removedCards == (removed ? diff.removedCards : []))
      #expect(rows.removedRegions == (removed ? diff.removedRegions : []))
      #expect(rows.removedEdges == (removed ? diff.removedEdges : []))
      #expect(BoardDiffMarkdown.render(diff) == complete)
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_DIFF_PREVIEWS"] == "1"))
  func renderLightAndDarkPreviews() throws {
    let diff = sample([.added, .edited, .removed])
    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build")
    for scheme in [ColorScheme.light, .dark] {
      let view = BoardDiffInspector(diff: diff, locate: { _ in })
        .frame(width: 428).padding(12).background(AtlasPalette.paperHeader)
        .environment(\.colorScheme, scheme)
      let renderer = ImageRenderer(content: view)
      renderer.scale = 2
      let raster = try #require(renderer.cgImage)
      let png = try #require(NSBitmapImageRep(cgImage: raster).representation(using: .png, properties: [:]))
      let name = scheme == .light ? "light" : "dark"
      try png.write(to: directory.appendingPathComponent("w23-diff-\(name).png"), options: .atomic)
    }
  }
}
