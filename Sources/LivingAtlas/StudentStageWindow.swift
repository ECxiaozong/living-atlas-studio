import AppKit
import AtlasCore
import SwiftUI

// A presentation pose never carries MapCamera's saved selection or reading history.
struct StudentStageCamera: Equatable {
  let x, y, zoom: CGFloat

  init(_ pose: MapCamera) {
    x = pose.x.isFinite ? pose.x : 0
    y = pose.y.isFinite ? pose.y : 0
    zoom = pose.zoom.isFinite && pose.zoom > 0 ? pose.zoom : 1
  }

  var pose: MapCamera { MapCamera(x: x, y: y, zoom: zoom, overview: false) }

  static func mirror(pose: MapCamera, teacherSize: CGSize, studentSize: CGSize) -> MapCamera {
    let base = Self(pose)
    guard [teacherSize.width, teacherSize.height, studentSize.width, studentSize.height]
      .allSatisfy({ $0.isFinite && $0 > 0 }) else { return base.pose }
    let fit = min(studentSize.width / teacherSize.width, studentSize.height / teacherSize.height)
    // Algebraically center the teacher's world point without dividing by the source zoom.
    let x = studentSize.width / 2 + (base.x - teacherSize.width / 2) * fit
    let y = studentSize.height / 2 + (base.y - teacherSize.height / 2) * fit
    let zoom = base.zoom * fit
    guard x.isFinite, y.isFinite, zoom.isFinite, zoom > 0 else { return base.pose }
    return MapCamera(x: x, y: y, zoom: zoom, overview: false)
  }
}

/// Only display values cross this boundary. In particular, neither the tour nor
/// a PinnedProblem can be retained here because both contain private notes.
struct StudentStageSnapshot: Equatable {
  struct Item: Identifiable, Equatable {
    enum Content: Equatable {
      case region(String)
      case image(String)
      case text(String, size: CGFloat, ink: String)
      case card(title: String, markdown: String)
    }
    let id: String
    let bounds: CGRect
    let content: Content
  }

  struct Question: Equatable {
    let title: String
    let material: PinnedMaterial
    let bounds: CGRect
  }

  let canvasID: String
  let teacherSize: CGSize
  var camera: StudentStageCamera
  var blackboard = BlackboardSettings()
  var items: [Item] = []
  var sketches: [CanvasSketchElement] = []
  var scratch: [CanvasSketchElement] = []
  var lecturing = false
  var spotlight = false
  var targetBounds: CGRect?
  private(set) var covered = false
  private(set) var veil = false
  private(set) var curtainSummary: String?
  var pinQuestion = false
  var pinTop: CGFloat = 44
  var questions: [Question] = []

  mutating func setCurtain(covered: Bool, summary: String?) {
    self.covered = covered
    let hasAnswer = summary?.isEmpty == false
    veil = covered && !hasAnswer
    curtainSummary = !covered && hasAnswer ? summary : nil
  }

  func pinned(at teacherPose: MapCamera) -> Question? {
    guard blackboard.enabled, pinQuestion, !veil else { return nil }
    return questions.filter { teacherPose.y + $0.bounds.minY * teacherPose.zoom < pinTop }
      .max { $0.bounds.minY < $1.bounds.minY }
  }
}

extension StudentStageSnapshot.Question {
  init(title: String, hash: String, bounds: CGRect) {
    self.init(title: title, material: .image(hash), bounds: bounds)
  }
}

@MainActor struct StudentStageFrame {
  struct Live {
    let flight: CanvasGestureCamera
    let controller: CanvasSketchController
    let countdown: BlackboardCountdown
  }

  struct Ink {
    let stroke: CanvasSketchElement?
    let laser: [CanvasSketchController.LaserSample]
    let clock: TimeInterval

    @MainActor init(_ controller: CanvasSketchController) {
      stroke = controller.activeStroke
      laser = controller.laserTrail
      clock = controller.laserClock
    }
  }

  var snapshot: StudentStageSnapshot
  let store: AtlasStore
  let images: BoardImageCache
  var live: Live?
  var frozenInk: Ink?
  var frozenTime: (total: Int, remaining: Int)?

  var pose: MapCamera { live?.flight.target ?? snapshot.camera.pose }

  mutating func freeze() {
    guard let live else { return }
    snapshot.camera = StudentStageCamera(pose)
    frozenInk = Ink(live.controller)
    frozenTime = (live.countdown.total, live.countdown.remaining)
    self.live = nil
  }
}

@MainActor final class StudentStageNSWindow: NSWindow {
  override var canBecomeMain: Bool { false }
  override var canBecomeKey: Bool { false }

  // AppKit otherwise constrains a titled window to its title bar alone
  // while no display is available (including a headless capture session).
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    guard screen != nil || !NSScreen.screens.isEmpty else { return frameRect }
    return super.constrainFrameRect(frameRect, to: screen)
  }

  func place(near reference: NSWindow?) {
    let current = reference?.screen ?? NSScreen.main
    let secondary = NSScreen.screens.first { $0 != current }
    guard let visible = (secondary ?? current)?.visibleFrame else { center(); return }
    var rect = frame
    rect.size.width = min(rect.width, visible.width)
    rect.size.height = min(rect.height, visible.height)
    rect.origin = CGPoint(x: visible.midX - rect.width / 2, y: visible.midY - rect.height / 2)
    if secondary == nil, let reference {
      rect.origin.x = min(max(visible.minX, reference.frame.minX + 32), visible.maxX - rect.width)
      rect.origin.y = min(max(visible.minY, reference.frame.maxY - 32 - rect.height), visible.maxY - rect.height)
    }
    setFrame(rect, display: false)
  }
}

@MainActor final class StudentStageHost: NSObject, ObservableObject, NSWindowDelegate {
  @Published private(set) var isOpen = false
  @Published private(set) var isFrozen = false
  private(set) var window: StudentStageNSWindow?
  private(set) var frame: StudentStageFrame? {
    didSet { (window?.contentView as? NSHostingView<StudentStageView>)?.rootView = StudentStageView(frame: frame) }
  }
  var snapshot: StudentStageSnapshot? { frame?.snapshot }

  func open(near reference: NSWindow?) {
    if window == nil {
      let stage = StudentStageNSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 720),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
      stage.isReleasedWhenClosed = false
      stage.isRestorable = false
      stage.tabbingMode = .disallowed
      stage.sharingType = .readOnly
      stage.collectionBehavior = [.fullScreenPrimary]
      stage.title = AtlasL10n.Classroom.stageTitle
      let view = NSHostingView(rootView: StudentStageView(frame: nil))
      view.sizingOptions = []
      stage.contentView = view
      stage.delegate = self
      stage.place(near: reference)
      window = stage
      isOpen = true
    }
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    window?.orderFront(nil)
    reference?.makeKey()
  }

  func sync(_ snapshot: StudentStageSnapshot, gestureCamera: CanvasGestureCamera,
            sketchController: CanvasSketchController, countdown: BlackboardCountdown,
            boardImages: BoardImageCache, store: AtlasStore) {
    guard isOpen, !isFrozen else { return }
    frame = StudentStageFrame(snapshot: snapshot, store: store, images: boardImages,
      live: .init(flight: gestureCamera, controller: sketchController, countdown: countdown))
  }

  func setFrozen(_ value: Bool) {
    guard isOpen, value != isFrozen else { return }
    if value { frame?.freeze() }
    // On resume the currently mounted board publishes a fresh frame, even
    // if it was mounted while frozen and its contents have not changed.
    isFrozen = value
  }

  func close() { window?.close() }

  func windowWillClose(_ notification: Notification) {
    guard let stage = notification.object as? NSWindow, stage === window else { return }
    stage.delegate = nil
    stage.contentView = nil
    window = nil
    frame = nil
    isOpen = false
    isFrozen = false
  }
}

struct StudentStageView: View {
  let frame: StudentStageFrame?

  var body: some View {
    GeometryReader { proxy in
      if let frame {
        StudentStageBoard(frame: frame, size: proxy.size)
      } else {
        AtlasPalette.paper
      }
    }
    .clipped()
    .allowsHitTesting(false)
    .transaction { $0.animation = nil }
  }
}

private struct StudentStageBoard: View {
  let frame: StudentStageFrame
  let size: CGSize
  @ViewState private var selection = CanvasSketchSelection()
  @ViewState private var permanent = InkStripIndex()
  @ViewState private var temporary = InkStripIndex()

  private var snapshot: StudentStageSnapshot { frame.snapshot }

  var body: some View {
    let teacher = frame.pose
    let camera = StudentStageCamera.mirror(pose: teacher, teacherSize: snapshot.teacherSize, studentSize: size)
    let world = CGRect(x: -teacher.x / teacher.zoom, y: -teacher.y / teacher.zoom,
      width: snapshot.teacherSize.width / teacher.zoom, height: snapshot.teacherSize.height / teacher.zoom)
    let transform = CGAffineTransform(translationX: camera.x, y: camera.y).scaledBy(x: camera.zoom, y: camera.zoom)
    let viewport = world.applying(transform)
    let target = snapshot.targetBounds?.applying(transform)
    ZStack(alignment: .topLeading) {
      if snapshot.blackboard.enabled { BlackboardPaper(flight: nil, camera: camera) }
      else { AtlasPalette.paper }

      // Extra space from aspect fitting must not reveal adjacent exercises.
      ZStack(alignment: .topLeading) {
        ForEach(snapshot.items.filter { $0.bounds.intersects(world) }) { item in
          let rect = item.bounds.applying(transform)
          material(item.content)
            .frame(width: item.bounds.width, height: item.bounds.height, alignment: .topLeading)
            .clipped()
            .scaleEffect(camera.zoom, anchor: .topLeading)
            .offset(x: rect.minX, y: rect.minY)
        }
        ink(permanent.visible(snapshot.sketches, in: world), camera, world)
        if snapshot.lecturing {
          ink(temporary.visible(snapshot.scratch, in: world), camera, world)
        }
        if let live = frame.live {
          StudentStageLiveInkOverlay(controller: live.controller, camera: camera)
        } else if let ink = frame.frozenInk {
          StudentStageInk(ink: ink, camera: camera)
        }
        if let target, snapshot.veil {
          AtlasPalette.paper.frame(width: target.width, height: target.height)
            .offset(x: target.minX, y: target.minY)
        }
      }
      .frame(width: size.width, height: size.height, alignment: .topLeading)
      .mask { Path(viewport) }

      if let target {
        if snapshot.spotlight {
          let cutout = target.insetBy(dx: -16, dy: -16)
          let rim = RoundedRectangle(cornerRadius: 18, style: .continuous)
          Path { path in
            path.addRect(CGRect(origin: .zero, size: size))
            path.addPath(rim.path(in: cutout))
          }.fill(AtlasPalette.ink.opacity(0.30), style: FillStyle(eoFill: true))
          rim.strokeBorder(AtlasPalette.paper.opacity(0.65), lineWidth: 1.5)
            .frame(width: cutout.width, height: cutout.height)
            .position(x: cutout.midX, y: cutout.midY)
        }
        if let summary = snapshot.curtainSummary {
          let card = LectureCurtain.cardFrame(for: target, in: size)
          LectureCurtain.answer(summary, in: card).offset(x: card.minX, y: card.minY)
        }
      }
      if let question = snapshot.pinned(at: teacher), size.width > 280, size.height > 240 {
        pinned(question).padding(16)
      }
    }
    .frame(width: size.width, height: size.height, alignment: .topLeading)
    .overlay(alignment: .bottomLeading) {
      if let live = frame.live {
        StudentStageCountdown(countdown: live.countdown)
      } else if let time = frame.frozenTime {
        StudentStageCountdownBadge(total: time.total, remaining: time.remaining)
      }
    }
  }

  @ViewBuilder private func material(_ content: StudentStageSnapshot.Item.Content) -> some View {
    switch content {
    case .region(let title):
      RoundedRectangle(cornerRadius: 16).strokeBorder(AtlasPalette.line, lineWidth: 2)
        .overlay(alignment: .topLeading) {
          Text(title).font(.headline).foregroundStyle(AtlasPalette.umber).lineLimit(1).padding(12)
        }
    case .image(let hash):
      BoardImageCard(hash: hash, store: frame.store, cache: frame.images, native: true) { image in
        Group { if let image { PaperMeltImage(image: image) } else { Color.clear } }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    case .text(let text, let size, let ink):
      BlackboardTextMaterial(text: text, size: size, hex: ink)
    case .card(let title, let markdown):
      VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.headline).lineLimit(2)
        Text((try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
          ?? AttributedString(markdown)).font(.body)
      }
      .foregroundStyle(AtlasPalette.ink).padding(12)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .paperSheet(cornerRadius: 12)
    }
  }

  @ViewBuilder private func ink(_ marks: [CanvasSketchElement], _ camera: MapCamera, _ world: CGRect) -> some View {
    if !marks.isEmpty {
      CanvasSketchStaticLayer(selection: selection, sketches: marks, erasePreview: false,
        cameraOrigin: CGPoint(x: camera.x, y: camera.y), cameraZoom: camera.zoom,
        worldCoverage: world, verticalPadding: 0).equatable()
    }
  }

  private func pinned(_ question: StudentStageSnapshot.Question) -> some View {
    let width = min(660, size.width * 0.48)
    let height = min(size.height * 0.32, width * question.bounds.height / max(1, question.bounds.width))
    return VStack(alignment: .leading, spacing: 5) {
      Text(question.title).font(.callout.weight(.medium)).lineLimit(1).foregroundStyle(AtlasPalette.ink)
      question.material.view(width: width, height: height, originalWidth: question.bounds.width,
        store: frame.store, cache: frame.images)
    }.padding(10).paperSheet(cornerRadius: 12, elevated: true)
  }
}

private struct StudentStageCountdown: View {
  @ObservedObject var countdown: BlackboardCountdown
  var body: some View {
    StudentStageCountdownBadge(total: countdown.total, remaining: countdown.remaining)
  }
}

private struct StudentStageCountdownBadge: View {
  let total, remaining: Int
  var body: some View {
    if total > 0 {
      HStack(spacing: 7) { BlackboardClockFace(total: total, remaining: remaining) }
        .fixedSize().atlasFloatingBar().padding(16)
    }
  }
}

// Restrict per-sample invalidation to this overlay. Never mount the input
// surface or pass the teacher's selection, hover or eraser previews to Canvas.
struct StudentStageLiveInkOverlay: View {
  @ObservedObject var controller: CanvasSketchController
  let camera: MapCamera

  var body: some View {
    StudentStageInk(ink: .init(controller), camera: camera)
  }
}

private struct StudentStageInk: View {
  let ink: StudentStageFrame.Ink
  let camera: MapCamera

  var body: some View {
    if ink.stroke != nil || ink.laser.count >= 2 {
      Canvas { context, _ in
        if let stroke = ink.stroke {
          var world = context
          world.translateBy(x: camera.x, y: camera.y)
          world.scaleBy(x: camera.zoom, y: camera.zoom)
          CanvasSketchPathCache.draw(stroke, in: &world, cached: false)
        }
        drawLaser(in: &context)
      }
    }
  }

  // Match the teacher's tapered ribbon, including breaks after a pointer jump.
  private func drawLaser(in context: inout GraphicsContext) {
    typealias Point = (pt: CGPoint, life: Double)
    var runs = [[Point]]()
    var run = [Point]()
    for sample in ink.laser {
      let life = 1 - max(0, ink.clock - sample.timestamp) / CanvasSketchController.laserLifetime
      let p = CGPoint(x: camera.x + sample.point.x * camera.zoom, y: camera.y + sample.point.y * camera.zoom)
      if life <= 0.015 || run.last.map({ hypot(p.x - $0.pt.x, p.y - $0.pt.y) > 220 }) == true {
        if run.count >= 2 { runs.append(run) }
        run = []
      }
      if life > 0.015 { run.append((p, life)) }
    }
    if run.count >= 2 { runs.append(run) }
    for run in runs {
      let peak = run.last?.life ?? 0
      context.fill(Self.taperedRibbon(run, maxRadius: 7.5), with: .color(Color(red: 0.92, green: 0.18, blue: 0.14).opacity(0.24 * peak)))
      context.fill(Self.taperedRibbon(run, maxRadius: 2.6), with: .color(Color(red: 0.96, green: 0.23, blue: 0.18).opacity(0.90 * peak)))
      context.fill(Self.taperedRibbon(run, maxRadius: 1), with: .color(.white.opacity(0.62 * peak)))
    }
    if let (p, life) = runs.last?.last, life > 0.05 {
      func dot(_ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
      }
      context.fill(dot(10), with: .color(Color(red: 0.94, green: 0.18, blue: 0.14).opacity(0.30 * life)))
      context.fill(dot(4.2), with: .color(Color(red: 0.98, green: 0.28, blue: 0.20).opacity(0.96 * life)))
      context.fill(dot(1.8), with: .color(.white.opacity(0.82 * life)))
    }
  }

  private static func taperedRibbon(_ run: [(pt: CGPoint, life: Double)], maxRadius: CGFloat) -> Path {
    let count = run.count
    guard count >= 2 else { return Path() }
    var left: [CGPoint] = []
    var right: [CGPoint] = []
    left.reserveCapacity(count)
    right.reserveCapacity(count)
    for i in 0..<count {
      let prev = run[max(0, i - 1)].pt
      let curr = run[i].pt
      let next = run[min(count - 1, i + 1)].pt
      var tx = next.x - prev.x, ty = next.y - prev.y
      let len = hypot(tx, ty)
      if len > 0.0001 { tx /= len; ty /= len } else { tx = 1; ty = 0 }
      let nx = -ty, ny = tx
      let progress = CGFloat(i) / CGFloat(max(1, count - 1))
      let r = max(0.35, maxRadius * CGFloat(run[i].life) * (0.22 + 0.78 * progress))
      left.append(CGPoint(x: curr.x + nx * r, y: curr.y + ny * r))
      right.append(CGPoint(x: curr.x - nx * r, y: curr.y - ny * r))
    }
    let outline = left + right.reversed()
    var path = Path()
    guard let first = outline.first, let last = outline.last else { return path }
    path.move(to: CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5))
    for i in 0..<outline.count {
      let p0 = outline[i]
      let p1 = outline[(i + 1) % outline.count]
      path.addQuadCurve(to: CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5), control: p0)
    }
    path.closeSubpath()
    return path
  }
}
