import AppKit
import AtlasCore
import Foundation
import Testing
@testable import LivingAtlas

@MainActor struct AtlasMotionTests {
  @Test func motionTokensRespectReduceMotionPreference() {
    #expect(AtlasMotion.micro(false) != nil)
    #expect(AtlasMotion.surface(false) != nil)
    #expect(AtlasMotion.layout(false) != nil)
    #expect(AtlasMotion.companion(false) != nil)
    #expect(AtlasMotion.echo(false) != nil)

    #expect(AtlasMotion.micro(true) == nil)
    #expect(AtlasMotion.surface(true) == nil)
    #expect(AtlasMotion.layout(true) == nil)
    #expect(AtlasMotion.companion(true) == nil)
    #expect(AtlasMotion.echo(true) == nil)
  }

  @Test func branchComposerPreservesReadingScaleAndOnlyPansMissingDistance() {
    let pane = CGSize(width: 1000, height: 700)
    let camera = CameraPose(x: 48, y: 32, zoom: 0.75)
    func frame(_ anchor: CGPoint, zoom: Double = 0.75) -> CameraPose {
      camera.revealingComposer(at: anchor, in: pane, height: 246, zoom: zoom)
    }
    #expect(frame(CGPoint(x: 600, y: 200)) == camera)
    // The 392 pt composer would overlap the right margin by 52 pt.
    #expect(frame(CGPoint(x: 800, y: 200)) == CameraPose(x: -4, y: 32, zoom: 0.75))
    let left = frame(CGPoint(x: -200, y: 700))
    #expect(left.x - 200 * left.zoom == 12)
    #expect(left.y + 700 * left.zoom == 402)
    let anchor = CGPoint(x: 400, y: 300)
    let reading = frame(anchor, zoom: 0.85)
    #expect(reading.x + anchor.x * reading.zoom == camera.x + anchor.x * camera.zoom)
    #expect(reading.y + anchor.y * reading.zoom == camera.y + anchor.y * camera.zoom)
  }

  @Test func cameraGlideSnapsImmediatelyUnderReduceMotion() {
    let glide = CanvasCameraGlide()
    let start = CameraPose(x: 0, y: 0, zoom: 0.8)
    let end = CameraPose(x: 420, y: -180, zoom: 1.0)
    var steps: [CameraPose] = []
    var finished = false
    glide.glide(.init(from: start, to: end, viewport: CGSize(width: 1000, height: 700)), in: nil,
      reduceMotion: true, step: { pose, _ in steps.append(pose) }, finish: { finished = true })
    #expect(!glide.isRunning)
    #expect(steps == [end])
    #expect(finished)
  }

  @Test func cameraInterpolatesWorldCenterAndLogZoomAndCrossfadesLOD() {
    let start = CameraPose(x: 10, y: 20, zoom: 0.5)
    let end = CameraPose(x: 210, y: -80, zoom: 1.0)
    let size = CGSize(width: 1000, height: 700)
    let flight = CameraFlight(from: start, to: end, viewport: size)
    let mid = flight.pose(at: 0.5)
    let eased = AtlasMotion.cameraEase(0.5)
    let a = start.worldCenter(in: size), b = end.worldCenter(in: size)
    #expect(abs(mid.worldCenter(in: size).x - (a.x + (b.x - a.x) * eased)) < 0.001)
    #expect(abs(mid.worldCenter(in: size).y - (a.y + (b.y - a.y) * eased)) < 0.001)
    #expect(abs(log(mid.zoom) - (log(start.zoom) + log(end.zoom / start.zoom) * eased)) < 0.001)
    #expect(flight.pose(at: 1) == end)
    #expect((0.26...0.64).contains(flight.duration))
    let flyover = CameraFlight(from: start, to: end, viewport: size, apex: 0.38)
    #expect(abs(flyover.pose(at: 0.5).zoom - 0.38) < 0.001)
    #expect(flyover.pose(at: 0.25).zoom > flyover.pose(at: 0.5).zoom)
    #expect(flyover.pose(at: 0.75).zoom > flyover.pose(at: 0.5).zoom)
    #expect(AtlasMotion.detailOpacity(at: 0.42) == 0)
    #expect(abs(AtlasMotion.detailOpacity(at: 0.55) - 0.5) < 0.001)
    #expect(AtlasMotion.detailOpacity(at: 0.68) == 1)
  }

  @Test func displayLinkCancellationReturnsTheLastPresentedFrame() async throws {
    let window = NSWindow(contentRect: CGRect(x: 20, y: 60, width: 320, height: 240),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.orderFront(nil)
    defer { window.close() }
    let view = try #require(window.contentView)
    let glide = CanvasCameraGlide()
    let start = CameraPose(x: 0, y: 0, zoom: 1), end = CameraPose(x: -2200, y: 80, zoom: 0.7)
    var steps = [CameraPose]()
    var completed = false
    glide.glide(.init(from: start, to: end, viewport: view.bounds.size), in: view,
      duration: 0.64, reduceMotion: false, step: { pose, _ in steps.append(pose) }, finish: { completed = true })
    try await Task.sleep(for: .milliseconds(145))
    let last = try #require(steps.last)
    #expect(glide.isRunning)
    #expect(last != start && last != end)
    #expect(glide.cancel() == last)
    let count = steps.count
    try await Task.sleep(for: .milliseconds(80))
    #expect(steps.count == count && !completed && !glide.isRunning)
  }

  @Test func canvasSurfaceRoutesDeleteAndEscapeOnlyWhenFocused() throws {
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 320, height: 240),
      styleMask: [.borderless], backing: .buffered, defer: true
    )
    let surface = MapSurface(frame: CGRect(origin: .zero, size: window.frame.size))
    window.contentView = surface
    var removed = 0
    var escaped = 0
    surface.removeSelected = { removed += 1; return true }
    surface.escapeReturn = { escaped += 1; return true }

    func key(_ code: UInt16) throws -> NSEvent {
      try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: code
      ))
    }

    // Without firstResponder, Delete and Esc must not fire canvas handlers.
    surface.keyDown(with: try key(51))
    surface.keyDown(with: try key(53))
    #expect(removed == 0 && escaped == 0)

    // With canvas as firstResponder, Delete removes canvas entrance and Esc returns cleanly.
    #expect(window.makeFirstResponder(surface))
    surface.keyDown(with: try key(51))
    surface.keyDown(with: try key(117))
    surface.keyDown(with: try key(53))
    #expect(removed == 2 && escaped == 1)
  }

  @Test func canvasOrganizationPreviewComputesOffsetsAndBeforeAfterToggle() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-diff-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = try AtlasStore(directory: root)
    let a = try store.publishWriting(
      store.createWriting(.markdown, canvasOrigin: CGPoint(x: 40, y: 60), initialText: "# 方案 A\n\n第一条路径"),
      blocks: WrittenMarkdown.parse("# 方案 A\n\n第一条路径").blocks.map(\.content)
    )
    let b = try store.publishWriting(
      store.createWriting(.markdown, canvasOrigin: CGPoint(x: 420, y: 60), initialText: "# 方案 B\n\n第二条路径"),
      blocks: WrittenMarkdown.parse("# 方案 B\n\n第二条路径").blocks.map(\.content)
    )
    let entries = try store.atlasMap().entries
    let entryA = try #require(entries.first { $0.target == a.id })
    let entryB = try #require(entries.first { $0.target == b.id })

    let scope = try store.organizationScope(
      placements: [entryA.id, entryB.id],
      allowed: [.move, .relate]
    )
    let moveEdit = OrganizationEdit(
      id: "edit.move",
      action: .move,
      target: entryB.id,
      reason: "拉近对比位置，方便并排阅读。",
      x: 460,
      y: 180
    )
    let relateEdit = OrganizationEdit(
      id: "edit.relate",
      action: .relate,
      target: entryA.id,
      reason: "两条恢复策略形成对照。",
      peer: entryB.id,
      relation: MapRelation.compares.rawValue
    )
    let plan = try store.previewOrganization(scope, edits: [moveEdit, relateEdit], title: "并排对照整理")

    var preview = CanvasOrganizationPreview(
      plan: plan,
      selectedEditIDs: [moveEdit.id, relateEdit.id],
      showingAfter: true
    )
    #expect(preview.counts.moves == 1 && preview.counts.relations == 1)
    #expect(preview.counts.summaryText == "移动 1 · 关系 1")

    let movedOffset = preview.offset(for: entryB, zoom: 0.5)
    #expect(abs(movedOffset.width - (460 - entryB.x) * 0.5) < 0.01)
    #expect(abs(movedOffset.height - (180 - entryB.y) * 0.5) < 0.01)

    // Toggling to "整理前" returns zero offset without discarding edit selection.
    preview.showingAfter = false
    #expect(preview.offset(for: entryB, zoom: 0.5) == .zero)
    #expect(preview.selectedEditIDs.count == 2)
  }

  @Test func directConnectGeometrySnapsTargetsAndClampsPopover() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-connect-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = try AtlasStore(directory: root)
    _ = try store.createWriting(.markdown, canvasOrigin: CGPoint(x: 40, y: 80), initialText: "# 卡片一")
    _ = try store.createWriting(.markdown, canvasOrigin: CGPoint(x: 460, y: 120), initialText: "# 卡片二")
    let entries = try store.atlasMap().entries
    #expect(entries.count == 2)
    let source = entries[0], target = entries[1]

    let frames: [String: CGRect] = [
      source.id: CGRect(x: 40, y: 80, width: 240, height: 112),
      target.id: CGRect(x: 460, y: 120, width: 240, height: 112),
    ]
    let frameOf: (MapEntry) -> CGRect = { frames[$0.id] ?? .zero }

    // Magnetic snap excludes source itself, snaps within 14pt outside target edge, and misses far away.
    #expect(CanvasDirectConnectGeometry.magneticTarget(at: CGPoint(x: 100, y: 120), excluding: source.id, entries: entries, frameForEntry: frameOf) == nil)
    #expect(CanvasDirectConnectGeometry.magneticTarget(at: CGPoint(x: 452, y: 150), excluding: source.id, entries: entries, frameForEntry: frameOf)?.id == target.id)
    #expect(CanvasDirectConnectGeometry.magneticTarget(at: CGPoint(x: 360, y: 150), excluding: source.id, entries: entries, frameForEntry: frameOf) == nil)

    // Popover center clamps cleanly inside pane margins even if cards are near the corner.
    let clamped = CanvasDirectConnectGeometry.clampedPopoverCenter(
      between: CGRect(x: 0, y: 0, width: 100, height: 80),
      and: CGRect(x: 20, y: 10, width: 100, height: 80),
      popoverSize: CGSize(width: 318, height: 204),
      in: CGSize(width: 900, height: 600)
    )
    #expect(clamped.x >= 18 + 159)
    #expect(clamped.y >= 54 + 102)
  }

  @Test func miniMapProjectionRoundTripsCoordinatesAndComputesCameraOrigin() {
    let entries = [
      CGRect(x: 100, y: 80, width: 248, height: 116),
      CGRect(x: 1100, y: 740, width: 248, height: 116),
    ]
    let regions = [CGRect(x: 60, y: 40, width: 520, height: 340)]
    let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
    let projection = CanvasMiniMapProjection(
      entryRects: entries,
      regionRects: regions,
      viewportWorldRect: viewport,
      canvasSize: CGSize(width: 200, height: 126)
    )

    let sample = CGPoint(x: 780, y: 520)
    let mini = projection.miniPoint(for: sample)
    let roundTripped = projection.worldPoint(for: mini)
    #expect(abs(roundTripped.x - sample.x) < 0.01)
    #expect(abs(roundTripped.y - sample.y) < 0.01)

    // Camera origin puts worldPoint exactly at viewport center.
    let origin = CanvasMiniMapProjection.cameraOrigin(
      centering: CGPoint(x: 500, y: 300),
      viewportSize: CGSize(width: 1000, height: 700),
      zoom: 0.8
    )
    #expect(abs(origin.x + 500 * 0.8 - 500) < 0.01)
    #expect(abs(origin.y + 300 * 0.8 - 350) < 0.01)
  }

  @Test func styledSourcePreservesExactUTF16OffsetsAndCharacters() {
    let raw = """
      材料原文：
      > 进程结束后，ViewModel 中的对象也随之释放。

      延伸解释：应放到 `SavedStateHandle` 或 `DataStore`/`Room` 中，而 **搜索结果列表** 应在恢复后重新查询。
      """
    let styled = SourceText.styledSource(raw)
    #expect(styled.string == raw)
    #expect(styled.length == (raw as NSString).length)
  }
}
