import AppKit
import AtlasCore
import SwiftUI

struct LecturePinAnchor: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = nextValue() ?? value
  }
}

struct LectureCircleOverlay: View {
  @ObservedObject var ai: LectureAI
  let stop: BoardTourStop
  let pin: Anchor<CGRect>?
  let render: (BoardTourStop, [CGPoint], CGRect?) throws -> [Data]

  var body: some View {
    if ai.circling {
      GeometryReader { proxy in
        let frame = pin.map { proxy[$0] }
        CircleSurface { points in
          ai.finishCircle(at: stop) { try render(stop, points, frame) }
        }
        .frame(width: proxy.size.width, height: proxy.size.height)
        .overlay(alignment: .top) {
          Text(ai.failure ?? AtlasL10n.LectureAI.circleGuide)
            .font(.callout.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(.black.opacity(0.76), in: Capsule(style: .circular)).padding(.top, 10)
            .allowsHitTesting(false)
        }
      }
    }
  }

  private struct CircleSurface: NSViewRepresentable {
    let finish: ([CGPoint]) -> Void
    func makeNSView(context: Context) -> LectureCircleView { LectureCircleView() }
    func updateNSView(_ view: LectureCircleView, context: Context) { view.finish = finish }
  }
}

// This view lives only during the one-shot gesture. The normal ink editor
// never receives the down event, so the lasso cannot modify undo or selection.
final class LectureCircleView: NSView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var isFlipped: Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  var finish: (([CGPoint]) -> Void)?
  private var points = [CGPoint]()
  override func mouseDown(with event: NSEvent) {
    points = [convert(event.locationInWindow, from: nil)]
    needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    guard let last = points.last, hypot(point.x - last.x, point.y - last.y) >= 1 else { return }
    points.append(point)
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    guard !points.isEmpty else { return }
    mouseDragged(with: event)
    let path = points
    points = []
    needsDisplay = true
    finish?(path)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let first = points.first else { return }
    let path = NSBezierPath()
    path.move(to: first)
    for p in points.dropFirst() { path.line(to: p) }
    path.lineJoinStyle = .round
    path.lineWidth = 2.5
    NSColor.systemRed.setStroke()
    path.stroke()
    NSColor.systemRed.withAlphaComponent(0.09).setFill()
    path.fill()
  }
  override func scrollWheel(with event: NSEvent) {}
  override func magnify(with event: NSEvent) {}
}

extension MapOverview {
  func circleImages(for stop: BoardTourStop, points: [CGPoint], pin: CGRect?) throws -> [Data] {
    guard stop == playback.current, boardTour?.covered != true,
          case .card(let id) = stop.targetKind, let entry = entries.first(where: { $0.id == id }),
          blackboard.enabled || entry.board?.presentation == .blackboardImage,
          let hash = entry.board?.imageAsset, let frame = tourBounds(for: stop.targetKind) else {
      throw AtlasStoreError.invalid(AtlasL10n.LectureAI.circleUnavailable)
    }
    let next = pinnedItems.map(\.frame.minY).filter { $0 > frame.minY }.min()
    let region = try LectureCircle(points, frame: frame, camera: gestureCamera.target ?? camera,
      pin: pin, bottom: stop.fixedZoom == 1 ? next : nil)
    let marks = region.pinned ? [] : sketches.filter { region.box.intersects($0.bounds) }
      + scratch.filter { region.box.intersects($0.bounds) }
    return try region.render(store.readBoardImage(hash: hash), marks: marks)
  }
}

struct LectureCircle {
  let frame: CGRect
  let path: Path
  let box: CGRect
  let pinned: Bool

  init(_ points: [CGPoint], frame: CGRect, camera: MapCamera, pin: CGRect?, bottom: CGFloat?) throws {
    let invalid = AtlasStoreError.invalid(AtlasL10n.LectureAI.circleAgain)
    guard let first = points.first, let last = points.last, points.count >= 4, !frame.isEmpty else { throw invalid }
    let screen = Path { $0.addLines(points) }.boundingRect
    let area = zip(points, points.dropFirst() + [first]).reduce(0.0) { sum, pair in
      sum + pair.0.x * pair.1.y - pair.0.y * pair.1.x
    }
    guard screen.width >= 10, screen.height >= 10, abs(area) > 0.22 * screen.width * screen.height,
          hypot(first.x - last.x, first.y - last.y) <= max(22, 0.45 * max(screen.width,screen.height))
    else { throw invalid }
    self.frame = frame
    let center = CGPoint(x: screen.midX, y: screen.midY)
    let world: [CGPoint]
    if let pin, pin.contains(center) {
      pinned = true
      world = points.map {
        CGPoint(x: frame.minX + ($0.x - pin.minX) * frame.width / pin.width,
                y: frame.minY + ($0.y - pin.minY) * frame.height / pin.height)
      }
    } else {
      pinned = false
      world = points.map { CGPoint(x: ($0.x - camera.x) / camera.zoom, y: ($0.y - camera.y) / camera.zoom) }
    }
    path = Path { $0.addLines(world); $0.closeSubpath() }
    box = path.boundingRect
    guard box.midY >= frame.minY, box.maxY <= (bottom ?? .greatestFiniteMagnitude),
          max(box.width, box.height) <= 5000 else { throw invalid }
  }

  @MainActor func render(_ problem: BoardImage, marks: [CanvasSketchElement]) throws -> [Data] {
    guard box.intersects(frame) || !marks.isEmpty else { throw AtlasStoreError.invalid(AtlasL10n.LectureAI.circleAgain) }
    guard marks.count <= 800 else { throw AtlasStoreError.invalid(AtlasL10n.LectureAI.narrow) }
    let source = try LectureBoardInput.problemImage(problem, limit: 4096)
    let picture = Image(decorative: source, scale: 1)
    // Both views use the source asset, never screen pixels. Only the detail
    // can include ink and the path clips even strokes that cross the boundary.
    func png(_ rect: CGRect, detail: Bool) throws -> Data {
      let scale = min(detail ? 4 : 2, 1800 / max(rect.width, rect.height))
      let content = Canvas { context, _ in
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        if detail { context.clip(to: path) }
        context.draw(picture, in: frame)
        if detail {
          for var mark in marks {
            mark.strokeHex = "#161616"
            CanvasSketchPathCache.draw(mark, in: &context, cached: false)
          }
        } else if box.intersects(frame) {
          context.stroke(path, with: .color(.red), lineWidth: 3 / scale)
        }
      }.frame(width: ceil(rect.width * scale), height: ceil(rect.height * scale))
        .background(Color.white).environment(\.colorScheme, .light)
      guard let image = ImageRenderer(content: content).cgImage else {
        throw AtlasStoreError.invalid(AtlasL10n.LectureAI.narrow)
      }
      return try LectureBoardInput.encode(image)
    }
    return try [png(frame, detail: false), png(box.insetBy(dx: -5, dy: -5), detail: true)]
  }
}
