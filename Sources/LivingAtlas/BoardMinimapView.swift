import AtlasCore
import SwiftUI

/// Aspect-fits a stable board extent. The moving viewport never changes the mapping.
public struct BoardMinimapProjection: Equatable {
  public let worldBounds: CGRect
  public let minimapBounds: CGRect
  private let scale: CGFloat
  private static let emptyBounds = CGRect(x: -480, y: -310, width: 960, height: 620)

  public init(entryRects: [CGRect], regionRects: [CGRect], canvasSize: CGSize, padding: CGFloat = 9) {
    var bounds = CGRect.null
    for rects in [entryRects, regionRects] {
      for rect in rects where Self.isBoardRect(rect) { bounds = bounds.union(rect) }
    }
    if bounds.isNull { bounds = Self.emptyBounds }
    let width = max(1, bounds.width), height = max(1, bounds.height)
    worldBounds = CGRect(x: bounds.midX - width * 0.55, y: bounds.midY - height * 0.55,
      width: width * 1.1, height: height * 1.1)
    let size = CGSize(width: Self.panelLength(canvasSize.width), height: Self.panelLength(canvasSize.height))
    let inset = padding.isFinite ? max(0, padding) : 0
    scale = min(max(1, size.width - inset * 2) / worldBounds.width,
      max(1, size.height - inset * 2) / worldBounds.height)
    let drawn = CGSize(width: worldBounds.width * scale, height: worldBounds.height * scale)
    minimapBounds = CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
      width: drawn.width, height: drawn.height)
  }

  public func miniPoint(for world: CGPoint) -> CGPoint {
    CGPoint(x: minimapBounds.midX + (world.x - worldBounds.midX) * scale,
      y: minimapBounds.midY + (world.y - worldBounds.midY) * scale)
  }

  public func worldPoint(for mini: CGPoint) -> CGPoint {
    CGPoint(x: worldBounds.midX + (mini.x - minimapBounds.midX) / scale,
      y: worldBounds.midY + (mini.y - minimapBounds.midY) / scale)
  }

  public func miniRect(for world: CGRect) -> CGRect {
    guard !world.isNull else { return .null }
    return CGRect(origin: miniPoint(for: CGPoint(x: world.minX, y: world.minY)),
      size: CGSize(width: world.width * scale, height: world.height * scale))
  }

  public func worldRect(for mini: CGRect) -> CGRect {
    guard !mini.isNull else { return .null }
    return CGRect(origin: worldPoint(for: CGPoint(x: mini.minX, y: mini.minY)),
      size: CGSize(width: mini.width / scale, height: mini.height / scale))
  }

  public func navigationPoint(at mini: CGPoint) -> CGPoint {
    let x = mini.x.isFinite ? min(minimapBounds.maxX, max(minimapBounds.minX, mini.x)) : minimapBounds.midX
    let y = mini.y.isFinite ? min(minimapBounds.maxY, max(minimapBounds.minY, mini.y)) : minimapBounds.midY
    return worldPoint(for: CGPoint(x: x, y: y))
  }

  public func cameraOrigin(at mini: CGPoint, viewportSize: CGSize, zoom: Double) -> CGPoint? {
    Self.cameraOrigin(centering: navigationPoint(at: mini), viewportSize: viewportSize, zoom: zoom)
  }

  public static func cameraOrigin(centering point: CGPoint, viewportSize: CGSize, zoom: Double) -> CGPoint? {
    guard zoom.isFinite, zoom > 0, viewportSize.width > 0, viewportSize.height > 0 else { return nil }
    let origin = CGPoint(x: viewportSize.width / 2 - point.x * zoom,
      y: viewportSize.height / 2 - point.y * zoom)
    return origin.x.isFinite && origin.y.isFinite ? origin : nil
  }

  public static func viewportWorldRect(origin: CGPoint, viewportSize: CGSize, zoom: Double) -> CGRect {
    guard zoom.isFinite, zoom > 0, viewportSize.width > 0, viewportSize.height > 0 else { return .null }
    let rect = CGRect(x: -origin.x / zoom, y: -origin.y / zoom,
      width: viewportSize.width / zoom, height: viewportSize.height / zoom)
    return isBoardRect(rect) ? rect : .null
  }

  fileprivate static func isBoardRect(_ rect: CGRect) -> Bool {
    // Leave room for a union and padding even at either end of the floating-point range.
    let limit = CGFloat.greatestFiniteMagnitude / 16
    return !rect.isEmpty && [rect.minX, rect.minY, rect.maxX, rect.maxY].allSatisfy { abs($0) <= limit }
  }

  private static func panelLength(_ length: CGFloat) -> CGFloat {
    length.isFinite ? min(CGFloat.greatestFiniteMagnitude / 16, max(1, length)) : 1
  }
}

struct BoardMinimapView: View {
  struct Card {
    let frame: CGRect
    let selected: Bool
    let status: BoardTag?
  }

  struct Region {
    let frame: CGRect
    let color: AtlasPalette.RegionStyle
  }

  var cards: [Card]
  var regions: [Region]
  var camera: MapCamera
  var flight: CanvasGestureCamera
  var viewportSize: CGSize
  var navigate: (CGPoint, Bool) -> Void

  static let size = CGSize(width: 204, height: 136)
  static let shortcut: KeyEquivalent = "m"
  static let modifiers: EventModifiers = [.shift, .command]
  static let shortcutLabel = "⇧⌘M"

  var body: some View {
    let projection = BoardMinimapProjection(entryRects: cards.map(\.frame), regionRects: regions.map(\.frame),
      canvasSize: Self.size)
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    Canvas { context, size in
      // Subtle cartographic coordinate crosshairs
      var crosshairs = Path()
      crosshairs.move(to: CGPoint(x: size.width / 2, y: 6))
      crosshairs.addLine(to: CGPoint(x: size.width / 2, y: size.height - 6))
      crosshairs.move(to: CGPoint(x: 6, y: size.height / 2))
      crosshairs.addLine(to: CGPoint(x: size.width - 6, y: size.height / 2))
      context.stroke(crosshairs, with: .color(AtlasPalette.line.opacity(0.20)), lineWidth: 0.5)

      for region in regions where BoardMinimapProjection.isBoardRect(region.frame) {
        let outline = Path(roundedRect: projection.miniRect(for: region.frame), cornerRadius: 2)
        context.fill(outline, with: .color(region.color.fill.opacity(0.14)))
        context.stroke(outline, with: .color(region.color.stroke.opacity(0.58)), lineWidth: 0.8)
      }
      for selected in [false, true] {
        for card in cards where card.selected == selected && BoardMinimapProjection.isBoardRect(card.frame) {
          let rect = projection.miniRect(for: card.frame)
          let width = max(3.5, rect.width), height = max(3.5, rect.height)
          let miniature = Path(roundedRect: CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2,
            width: width, height: height), cornerRadius: 1.2)
          context.fill(miniature, with: .color(selected ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.45)))
          if selected { context.stroke(miniature, with: .color(AtlasPalette.linkGold), lineWidth: 1.2) }
          if let status = card.status {
            let dot = Path(ellipseIn: CGRect(x: rect.midX + width / 2 - 4, y: rect.midY - 1.5, width: 3, height: 3))
            context.fill(dot, with: .color(status.color.ink))
            context.stroke(dot, with: .color(AtlasPalette.paper), lineWidth: 0.6)
          }
        }
      }
    }
    .overlay { MinimapViewport(projection: projection, camera: camera, flight: flight, viewportSize: viewportSize) }
    .overlay(alignment: .bottomTrailing) {
      Text("✦")
        .font(.system(size: 8.5))
        .foregroundStyle(AtlasPalette.gold.opacity(0.45))
        .padding(.trailing, 6)
        .padding(.bottom, 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    .frame(width: Self.size.width, height: Self.size.height)
    .background(AtlasPalette.paper, in: shape)
    .clipShape(shape)
    .overlay { shape.strokeBorder(AtlasPalette.line.opacity(0.65), lineWidth: 1).allowsHitTesting(false) }
    .overlay { shape.inset(by: 1.5).strokeBorder(AtlasPalette.gold.opacity(0.22), lineWidth: 0.65).allowsHitTesting(false) }
    .shadow(color: AtlasPalette.shadowInk.opacity(0.14), radius: 8, x: 0, y: 3)
    .contentShape(shape)
    .gesture(DragGesture(minimumDistance: 3)
      .onChanged { navigate(projection.navigationPoint(at: $0.location), false) }
      .onEnded { navigate(projection.navigationPoint(at: $0.location), false) }
      .exclusively(before: SpatialTapGesture().onEnded { navigate(projection.navigationPoint(at: $0.location), true) }))
    .accessibilityLabel(AtlasL10n.BoardMinimap.title)
    .accessibilityIdentifier("board.minimap")
  }
}

private struct MinimapViewport: View {
  let projection: BoardMinimapProjection
  let camera: MapCamera
  let flight: CanvasGestureCamera
  let viewportSize: CGSize

  var body: some View {
    let pose = flight.target ?? camera
    let world = BoardMinimapProjection.viewportWorldRect(origin: CGPoint(x: pose.x, y: pose.y),
      viewportSize: viewportSize, zoom: pose.zoom)
    let window = projection.miniRect(for: world)
    return Canvas { context, size in
      let area = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3)
      guard !window.isNull, window.intersects(area) else { return }
      let visible = window.intersection(area)
      let rect = CGRect(x: visible.midX - max(4, visible.width) / 2, y: visible.midY - max(4, visible.height) / 2,
        width: max(4, visible.width), height: max(4, visible.height))
      let path = Path(roundedRect: rect, cornerRadius: 2)
      context.fill(path, with: .color(AtlasPalette.blueInk.opacity(0.09)))
      context.stroke(path, with: .color(AtlasPalette.paper), lineWidth: 2.7)
      context.stroke(path, with: .color(AtlasPalette.linkGold), lineWidth: 1.4)
    }
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}
