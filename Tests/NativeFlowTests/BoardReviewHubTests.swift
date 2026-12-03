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
      #expect(snapshot.showsCopyOpenReviews == !open.isEmpty)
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

  @Test func openReviewsMarkdownUsesReviewOrderAndLocalizedHeading() {
    func mark(_ id: String, target: String, note: String, resolved: Bool = false) -> BoardReviewMark {
      BoardReviewMark(id: id, targetID: id, targetTitle: target, regionTitle: nil, kind: .question,
        note: note, resolution: nil, resolved: resolved, createdAt: "", resolvedAt: nil)
    }
    let first = mark("2", target: "North\r\n station", note: "  Check bearings.\r\n\n  Confirm datum.\u{2028}- Follow up. ")
    let resolved = mark("1", target: "Beacon", note: "Verified", resolved: true)
    let last = mark("0", target: " \n\t", note: "Review the [survey] notes.")
    let punctuation = mark("3", target: "Pier [A]", note: "Compare <datum> with the log.")
    let items = """
      - [ ] [North station] Check bearings. Confirm datum. - Follow up.
      - [ ] Review the \\[survey\\] notes.
      - [ ] [Pier \\[A\\]] Compare \\<datum\\> with the log.
      """ + "\n"
    let marks = [first, resolved, last, punctuation]
    #expect(BoardReviewHub.openReviewsMarkdown(boardTitle: "Harbor\n Survey", marks: marks, language: "en") ==
      "# Harbor Survey — Open Reviews (3)\n\n" + items)
    #expect(BoardReviewHub.openReviewsMarkdown(boardTitle: "港湾测绘", marks: marks, language: "zh-Hans") ==
      "# 港湾测绘 — 待解决批注（3）\n\n" + items)
    #expect(BoardReviewHub.openReviewsMarkdown(boardTitle: "Survey", marks: [], language: "en").isEmpty)
    #expect(BoardReviewHub.openReviewsMarkdown(boardTitle: "Survey", marks: [resolved], language: "zh-Hans").isEmpty)
  }

  @Test func copyActionAppearsOnlyWithOpenReviewsAndWritesTheirChecklist() throws {
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    try store.renameCanvasView(id: store.canvasID, title: "Harbor")
    let card = try store.quickCaptureCard(title: "Tide gauge", body: "Survey", status: nil, at: .zero)
    var copied: [String] = []
    let copy: (String) -> Bool = { copied.append($0); return true }

    let empty = try BoardDoctor.reviewSnapshot(store)
    #expect(!empty.showsCopyOpenReviews)
    #expect(!empty.copyOpenReviews(language: "en", using: copy))
    #expect(copied.isEmpty)

    let done = try store.addBoardReviewMark(targetID: card.id, note: "Match field log")
    try store.resolveBoardReviewMark(done)
    let open = try store.addBoardReviewMark(targetID: card.id, note: "Verify gauge height")
    let mixed = try BoardDoctor.reviewSnapshot(store)
    #expect(mixed.showsCopyOpenReviews)
    #expect(mixed.copyOpenReviews(language: "en", using: copy))
    #expect(copied == ["# Harbor — Open Reviews (1)\n\n- [ ] [Tide gauge] Verify gauge height\n"])
    #expect(!mixed.copyOpenReviews(language: "en", using: { _ in false }))

    try store.resolveBoardReviewMark(open)
    let resolved = try BoardDoctor.reviewSnapshot(store)
    #expect(!resolved.showsCopyOpenReviews)
    #expect(!resolved.copyOpenReviews(language: "en", using: copy))
    #expect(copied.count == 1)
  }

  @Test func healthChecklistUsesHealthTabOrderDetailsAndLocalizedCategories() throws {
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let region = try store.createMapRegion(title: "Survey", frame: CGRect(x: 0, y: 0, width: 800, height: 480))
    let card = try store.quickCaptureCard(title: "Pending decision", body: "Survey", status: .init("待定", .ochre),
      regionID: region, at: .zero)
    try store.addBoardReviewMark(targetID: card.id, note: "Open review note")
    try store.appendCanvasSketch(.init(id: "sticker", kind: .text, points: [.init(x: 80, y: 100)],
                                      ink: .red, text: "Sketch note"))
    let healthy = try BoardDoctor.reviewSnapshot(store)
    #expect(healthy.report.pendingAndRiskCards.count == 1)
    #expect(healthy.report.unresolvedMarks.count == 1)
    #expect(healthy.report.sketchAnnotations.count == 1)
    #expect(healthy.report.findings.isEmpty)
    #expect(!healthy.showsCopyHealthChecklist)
    #expect(BoardReviewHub.healthChecklistMarkdown(boardTitle: "Survey", report: healthy.report, language: "en").isEmpty)

    let findings = try JSONDecoder().decode([BoardHealthFinding].self, from: Data(#"""
      [
        {"kind":"ungroupedCard","title":"  Pier [A]\r\n\n  <map>& tide\u2028 - follow-up "},
        {"kind":"missingWidgetPlugin","title":"Editor","pluginID":"survey_plugin"},
        {"kind":"missingWidgetFile","title":"Editor","pluginID":"survey_plugin","file":"draft\\index.json"},
        {"kind":"missingMediaFile","title":"Field recording","file":"tide.wav"},
        {"kind":"overlappingCards","title":"North *bank*","otherCard":{"id":"2","title":"South _bank_","tags":[]}},
        {"kind":"emptyRegion","title":"West #1"},
        {"kind":"orphanedMark","title":"Removed [reference](old)"},
        {"kind":"ungroupedStickyNote","title":"Gauge note"}
      ]
      """#.utf8))
    let report = BoardHealthReport(canvasID: store.canvasID, title: healthy.report.title, boardID: nil,
      statusCounts: healthy.report.statusCounts, pendingAndRiskCards: healthy.report.pendingAndRiskCards,
      unresolvedMarks: healthy.report.unresolvedMarks, sketchAnnotations: healthy.report.sketchAnnotations, findings: findings)

    let english = ##"""
      # Harbor \[survey\] — Health Findings (8)

      - [ ] [Ungrouped card] Pier \[A\] \<map\>\& tide - follow-up
      - [ ] [Plugin missing] Editor · survey\_plugin
      - [ ] [Bound file missing] Editor · draft\\index.json
      - [ ] [Media file missing] Field recording · tide.wav
      - [ ] [Overlapping cards] North \*bank\* · South \_bank\_
      - [ ] [Empty region] West \#1
      - [ ] [Review target removed] Removed \[reference\]\(old\)
      - [ ] [Ungrouped sticky note] Gauge note
      """## + "\n"
    let chinese = ##"""
      # 港湾测绘 — 画板体检（8）

      - [ ] [游离卡片] Pier \[A\] \<map\>\& tide - follow-up
      - [ ] [插件未安装] Editor · survey\_plugin
      - [ ] [绑定文件缺失] Editor · draft\\index.json
      - [ ] [媒体文件缺失] Field recording · tide.wav
      - [ ] [卡片重叠] North \*bank\* · South \_bank\_
      - [ ] [空大区] West \#1
      - [ ] [批注目标已移除] Removed \[reference\]\(old\)
      - [ ] [游离便签] Gauge note
      """## + "\n"
    #expect(BoardReviewHub.healthChecklistMarkdown(boardTitle: "Harbor\n [survey]", report: report, language: "en") == english)
    #expect(BoardReviewHub.healthChecklistMarkdown(boardTitle: "港湾测绘", report: report, language: "zh-Hans") == chinese)
  }

  @Test func healthCopyIsVisibleAndWritesOnlyWhileTheBoardHasFindings() throws {
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    try store.renameCanvasView(id: store.canvasID, title: "Harbor")
    var copied: [String] = []
    let copy: (String) -> Bool = { copied.append($0); return true }
    let empty = try BoardDoctor.reviewSnapshot(store)
    #expect(!empty.showsCopyHealthChecklist)
    #expect(!empty.copyHealthChecklist(language: "en", using: copy))
    #expect(copied.isEmpty)

    let region = try store.createMapRegion(title: "West bank", frame: CGRect(x: 0, y: 0, width: 800, height: 480))
    let withFinding = try BoardDoctor.reviewSnapshot(store)
    #expect(withFinding.showsCopyHealthChecklist)
    #expect(withFinding.copyHealthChecklist(language: "en", using: copy))
    #expect(copied == ["# Harbor — Health Findings (1)\n\n- [ ] [Empty region] West bank\n"])
    #expect(!withFinding.copyHealthChecklist(language: "en", using: { _ in false }))

    _ = try store.quickCaptureCard(title: "Tide gauge", body: "Survey", status: nil, regionID: region, at: .zero)
    let fixed = try BoardDoctor.reviewSnapshot(store)
    #expect(!fixed.showsCopyHealthChecklist)
    #expect(!fixed.copyHealthChecklist(language: "en", using: copy))
    #expect(copied.count == 1)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_RENDER_PREVIEWS"] == "1"))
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
    _ = try store.createMapRegion(title: "Outer shoals", frame: CGRect(x: 1400, y: 0, width: 420, height: 480))
    let snapshot = try BoardDoctor.reviewSnapshot(store)
    try #require(snapshot.showsCopyHealthChecklist)
    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (tab, prefix) in [(BoardReviewHub.Tab.reviews, "w25-review"), (.health, "w27-health")] {
      for scheme in [ColorScheme.light, .dark] {
        let name = scheme == .light ? "light" : "dark"
        let view = BoardReviewHub(store: store, revision: UUID(), close: {}, spotlight: { _ in },
          locate: { _, _ in }, openMark: { _ in }, openSticker: { _ in }, finalize: { _ in }, resolve: { _ in },
          tab: tab, snapshot: snapshot)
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
        try png.write(to: directory.appendingPathComponent("\(prefix)-\(name).png"), options: .atomic)
      }
    }
  }
}
