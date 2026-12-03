import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct BoardReviewHubTests {
  private func makeStore() throws -> AtlasStore {
    try AtlasStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
  }

  @Test func spotlightPillsCountMatchingPlacementsOnThisBoard() throws {
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let other = try store.canvas(store.createCanvasView(title: "Archive").id)
    let elsewhere = try other.addBoardNote(at: .zero, body: "Outside this board")
    try other.replaceBoardStatusTag(placementIDs: [elsewhere.id], status: "风险")
    let otherMark = try other.addBoardReviewMark(targetID: elsewhere.id, note: "Archived")
    try other.resolveBoardReviewMark(otherMark)

    let empty = try BoardDoctor.reviewSnapshot(store)
    #expect(empty.statusPills.isEmpty && empty.marks.isEmpty && empty.readingStats.summary().isEmpty)
    let pending = try store.addBoardNote(at: .zero, body: "Map 山")
    let final = try store.addBoardNote(at: CGPoint(x: 400, y: 0), body: "Coast")
    let cut = try store.addBoardNote(at: CGPoint(x: 800, y: 0), body: "Islands")
    try store.replaceBoardStatusTag(placementIDs: [pending.id], status: "待确认")
    try store.replaceBoardStatusTag(placementIDs: [pending.id, final.id], status: "风险")
    try store.replaceBoardStatusTag(placementIDs: [final.id], status: "已确认")
    try store.replaceBoardStatusTag(placementIDs: [cut.id], status: "砍项")
    _ = try store.createMapRegion(title: "Survey", frame: CGRect(x: 0, y: 0, width: 1200, height: 400),
                                  placementIDs: [pending.id, final.id, cut.id])
    let snapshot = try BoardDoctor.reviewSnapshot(store)
    #expect(snapshot.report.statusCounts.total == 3 && snapshot.regionCount == 1)
    #expect(snapshot.readingStats.totalUnits == 4 && snapshot.readingStats.estimatedMinutes == 1)
    #expect(snapshot.statusPills.map(\.count) == [1, 2, 1, 1])
    let entries = try store.canvasDatabase.read(AtlasStore.mapEntries)
    let expected: [BoardSpotlightFilter.Preset: Set<String>] = [
      .pending: [pending.id], .risk: [pending.id, final.id], .finalized: [final.id], .cut: [cut.id],
    ]
    for pill in snapshot.statusPills {
      let matches = BoardSpotlightFilter(preset: pill.preset).matchingIDs(in: entries, marks: [],
        title: { _ in "" }, body: { _ in "" })
      #expect(Set(matches) == expected[pill.preset] && matches.count == pill.count)
    }
  }

  @Test func reviewsFollowMarkTransitionsWithoutChangingCopySummary() throws {
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let card = try store.addBoardNote(at: .zero, body: "Survey")
    func check(open: Set<String>, resolved: Set<String>) throws {
      let snapshot = try BoardDoctor.reviewSnapshot(store)
      let mixed = !open.isEmpty && !resolved.isEmpty
      #expect(snapshot.showsReviewFilter == mixed)
      #expect(snapshot.count(for: .pending) == open.count)
      #expect(snapshot.count(for: .resolved) == resolved.count)
      for selection in ReviewFilter.allCases {
        let effective: ReviewFilter = mixed ? selection : .all
        #expect(snapshot.effectiveFilter(selection) == effective)
        let ids = Set(snapshot.visibleMarks(for: selection).map(\.id))
        #expect(ids == (effective == .all ? open.union(resolved) : effective == .resolved ? resolved : open))
      }
      let summary = BoardReviewSummaryMarkdown.render(snapshot.report)
      #expect(summary == BoardReviewSummaryMarkdown.render(try BoardDoctor.inspect(store)))
      for mark in snapshot.marks { #expect(summary.contains(mark.note) == !mark.resolved) }
    }

    try check(open: [], resolved: [])
    let first = try store.addBoardReviewMark(targetID: card.id, note: "Check coastal bearings")
    try check(open: [first.id], resolved: [])
    try store.resolveBoardReviewMark(first)
    try check(open: [], resolved: [first.id])
    let second = try store.addBoardReviewMark(targetID: card.id, note: "Confirm chart datum")
    try check(open: [second.id], resolved: [first.id])
    try store.resolveBoardReviewMark(second)
    try check(open: [], resolved: [first.id, second.id])
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_REVIEW_HUB_PREVIEWS"] == "1"))
  func renderLightAndDarkPreviews() async throws {
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let region = try store.createMapRegion(title: "Estuary survey", frame: CGRect(x: 0, y: 0, width: 1200, height: 480))
    let station = try store.quickCaptureCard(title: "North station", body: "Read the staff gauge at low tide and record the offset from the survey marker.",
      status: .init("待定", .ochre), regionID: region, at: .zero)
    let channel = try store.quickCaptureCard(title: "Tidal channel", body: "The sandbar shifted after the last storm. Compare the depth soundings with the spring chart.",
      status: .init("风险", .terracotta), regionID: region, at: .zero)
    let log = try store.quickCaptureCard(title: "Survey log", body: "The field log lists each sampling time and the coordinates of the station.",
      status: .init("已定稿", .sage), regionID: region, at: .zero)
    try store.addBoardReviewMark(targetID: station.id, note: "Verify the gauge height at low tide.")
    try store.addBoardReviewMark(targetID: channel.id, kind: .risk, note: "Check the channel depth after the storm.")
    let mark = try store.addBoardReviewMark(targetID: log.id, note: "Match the sampling dates to the field log.")
    try store.resolveBoardReviewMark(mark)
    let snapshot = try BoardDoctor.reviewSnapshot(store)
    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build")
    for scheme in [ColorScheme.light, .dark] {
      let name = scheme == .light ? "light" : "dark"
      let view = BoardReviewHub(store: store, revision: UUID(), close: {}, spotlight: { _ in },
        locate: { _, _ in }, openMark: { _ in }, openSticker: { _ in }, finalize: { _ in }, resolve: { _ in },
        tab: .reviews, snapshot: snapshot)
        .frame(width: 428, height: 460).environment(\.colorScheme, scheme)
      let host = NSHostingView(rootView: view)
      let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 428, height: 460),
        styleMask: [.borderless], backing: .buffered, defer: false)
      window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
      window.isReleasedWhenClosed = false
      window.contentView = host
      defer { window.contentView = nil; window.close() }
      window.orderFront(nil)
      try await Task.sleep(for: .milliseconds(250))
      host.layoutSubtreeIfNeeded()
      let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: directory.appendingPathComponent("w22-review-\(name).png"), options: .atomic)
    }
  }
}
