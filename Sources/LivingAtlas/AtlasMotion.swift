import AppKit
import QuartzCore
import SwiftUI

/// Centralized, restrained motion tokens and accessibility-first helpers for Living Atlas.
/// Interaction motion respects the system Reduce Motion setting.
enum AtlasMotion {
  static func micro(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.13)
  }

  /// Crisp tactile spring detent for button presses, hover lifts, and chips.
  static func tactile(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72)
  }

  /// Smooth physical desk pickup/settle spring for card elevation and expand/collapse.
  static func lift(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)
  }

  static func surface(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)
  }

  static func layout(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)
  }

  static func companion(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .easeInOut(duration: 0.22)
  }

  static func echo(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.42)
  }

  static func surfaceTransition(_ reduceMotion: Bool, offsetY: CGFloat = 6) -> AnyTransition {
    if reduceMotion { return .opacity }
    return .opacity
      .combined(with: .scale(scale: 0.965, anchor: .center))
      .combined(with: .offset(y: offsetY))
  }

  static func cameraEase(_ progress: Double) -> Double {
    let progress = min(1, max(0, progress))
    if progress == 0 || progress == 1 { return progress }
    // Solve x(t), then read y(t) for cubic-bezier(0.22, 1, 0.36, 1).
    var low = 0.0, high = 1.0
    for _ in 0..<20 {
      let t = (low + high) / 2, u = 1 - t
      let x = 3 * u * u * t * 0.22 + 3 * u * t * t * 0.36 + t * t * t
      if x < progress { low = t } else { high = t }
    }
    return 1 - pow(1 - (low + high) / 2, 3)
  }

  static func detailOpacity(at zoom: Double) -> Double {
    let t = min(1, max(0, (zoom - 0.42) / (0.68 - 0.42)))
    return t * t * (3 - 2 * t)
  }
}

/// Snapshot of camera coordinates used by interruptible glides.
struct CameraPose: Equatable {
  var x: Double
  var y: Double
  var zoom: Double

  static func composerWidth(in pane: CGSize) -> CGFloat { min(392, max(260, pane.width - 24)) }

  /// The question editor has a fixed screen size even when its world anchor is zoomed.
  /// Keep the current framing whenever possible and otherwise pan only the missing distance.
  func revealingComposer(at anchor: CGPoint, in pane: CGSize, height: CGFloat, zoom nextZoom: Double) -> CameraPose {
    revealing(at: anchor, size: CGSize(width: Self.composerWidth(in: pane), height: height),
      within: CGRect(x: 12, y: 12, width: max(0, pane.width - 24), height: max(0, pane.height - 64)), zoom: nextZoom)
  }

  func revealing(at anchor: CGPoint, size: CGSize, within safe: CGRect, zoom nextZoom: Double) -> CameraPose {
    let right = max(safe.minX, safe.maxX - size.width)
    let bottom = max(safe.minY, safe.maxY - size.height)
    let screenX = min(right, max(safe.minX, x + anchor.x * zoom))
    let screenY = min(bottom, max(safe.minY, y + anchor.y * zoom))
    return CameraPose(x: screenX - anchor.x * nextZoom, y: screenY - anchor.y * nextZoom, zoom: nextZoom)
  }
}

extension CameraPose {
  func worldCenter(in size: CGSize) -> CGPoint {
    CGPoint(x: (size.width / 2 - x) / zoom, y: (size.height / 2 - y) / zoom)
  }

  func worldRect(in size: CGSize) -> CGRect {
    CGRect(x: -x / zoom, y: -y / zoom, width: size.width / zoom, height: size.height / zoom)
  }

  static func looking(at center: CGPoint, zoom: Double, in size: CGSize) -> CameraPose {
    CameraPose(x: size.width / 2 - center.x * zoom, y: size.height / 2 - center.y * zoom, zoom: zoom)
  }
}

struct CameraFlight {
  let from, to: CameraPose
  let viewport: CGSize
  var apex: Double? = nil

  var distance: Double {
    let a = from.worldCenter(in: viewport), b = to.worldCenter(in: viewport)
    return hypot((a.x - b.x) / max(1, viewport.width), (a.y - b.y) / max(1, viewport.height)) * from.zoom
  }

  var duration: TimeInterval {
    min(0.64, max(0.26, 0.26 + 0.13 * distance + 0.075 * abs(log(to.zoom / from.zoom))))
  }

  func pose(at progress: Double) -> CameraPose {
    if progress <= 0 { return from }
    if progress >= 1 { return to }
    let eased: Double
    if apex == nil {
      eased = AtlasMotion.cameraEase(progress)
    } else {
      // Quintic smootherstep: zero velocity and zero acceleration at departure & arrival.
      eased = progress * progress * progress * (progress * (progress * 6 - 15) + 10)
    }
    let a = from.worldCenter(in: viewport), b = to.worldCenter(in: viewport)
    let center = CGPoint(x: a.x + (b.x - a.x) * eased, y: a.y + (b.y - a.y) * eased)
    let logZoom: Double
    if let apex {
      // Smooth bell-shaped zoom pull-back synchronized with the quintic travel curve.
      let shoulder = 1 - 2 * eased
      let edge = eased < 0.5 ? from.zoom : to.zoom
      logZoom = log(apex) + (log(edge) - log(apex)) * shoulder * shoulder
    } else {
      logZoom = log(from.zoom) + log(to.zoom / from.zoom) * eased
    }
    return .looking(at: center, zoom: exp(logZoom), in: viewport)
  }

  var coverage: CGRect {
    (0...16).reduce(.null) { $0.union(pose(at: Double($1) / 16).worldRect(in: viewport)) }
  }
}

/// The link belongs to the canvas window, so its clock follows the active display.
@MainActor final class CanvasCameraGlide {
  private final class Target: NSObject {
    weak var owner: CanvasCameraGlide?
    @objc @MainActor func frame(_ link: CADisplayLink) { owner?.tick(link) }
  }

  private let target = Target()
  private var link: CADisplayLink?
  private var flight: CameraFlight?
  private var startTime: TimeInterval = 0
  private var pausedAt: TimeInterval?
  private var duration: TimeInterval = 0
  private var onStep: ((CameraPose, Double) -> Void)?
  private var onFinish: (() -> Void)?
  var presentation: CameraPose?
  var isRunning: Bool { link != nil }

  func glide(_ flight: CameraFlight, in view: NSView?, duration: TimeInterval? = nil,
             reduceMotion: Bool, step: @escaping (CameraPose, Double) -> Void, finish: (() -> Void)? = nil) {
    cancel()
    let duration = duration ?? flight.duration
    guard !reduceMotion, duration > 0, flight.from != flight.to, let view, view.window?.screen != nil else {
      step(flight.to, 1)
      finish?()
      return
    }
    self.flight = flight
    self.duration = duration
    startTime = CACurrentMediaTime()
    presentation = flight.from
    onStep = step
    onFinish = finish
    target.owner = self
    let link = view.displayLink(target: target, selector: #selector(Target.frame(_:)))
    let limit = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
    link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, limit), maximum: limit, preferred: limit)
    self.link = link
    link.add(to: .main, forMode: .common)
  }

  /// Hold the current display frame while diagnostics read the content layer.
  func holdPresentation(_ hold: Bool) {
    guard let link else { return }
    if hold, pausedAt == nil {
      pausedAt = CACurrentMediaTime()
      link.isPaused = true
    } else if !hold, let pausedAt {
      startTime += CACurrentMediaTime() - pausedAt
      self.pausedAt = nil
      link.isPaused = false
    }
  }

  @discardableResult func cancel() -> CameraPose? {
    let stopped = presentation
    link?.invalidate()
    link = nil
    flight = nil
    pausedAt = nil
    onStep = nil
    onFinish = nil
    presentation = nil
    return stopped
  }

  private func tick(_ sender: CADisplayLink) {
    guard let flight else { return }
    let progress = min(1, max(0, (sender.targetTimestamp - startTime) / duration))
    let pose = flight.pose(at: progress)
    presentation = pose
    if progress == 1 {
      let step = onStep, finish = onFinish
      cancel()
      step?(pose, progress)
      finish?()
    } else {
      onStep?(pose, progress)
    }
  }
}

/// Delicate 2x3 archival dot-matrix grip for moving canvas cards and PDF pages.
/// Quiet at rest; brightens cleanly into Prussian slate when hovered or selected.
struct AtlasGripIcon: View {
  let prominent: Bool
  var scale: CGFloat = 1
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let dot = max(1.8, 2.2 * scale)
    let spacing = max(1.7, 2.2 * scale)
    VStack(spacing: spacing) {
      ForEach(0..<3, id: \.self) { _ in
        HStack(spacing: spacing) {
          Circle().frame(width: dot, height: dot)
          Circle().frame(width: dot, height: dot)
        }
      }
    }
    .foregroundStyle(prominent ? AtlasPalette.blueInk.opacity(0.88) : AtlasPalette.umber.opacity(0.36))
    .padding(.horizontal, 1.5)
    .padding(.vertical, 1)
    .animation(AtlasMotion.micro(reduceMotion), value: prominent)
    .accessibilityHidden(true)
  }
}

/// Calm, low-amplitude opacity breath for active streaming indicators (never bounces or loops under Reduce Motion).
struct AtlasWorkingBreath: ViewModifier {
  var active: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var dimmed = false

  func body(content: Content) -> some View {
    content
      .opacity(active && !reduceMotion && dimmed ? 0.42 : 1.0)
      .onAppear { startIfNeeded() }
      .onChange(of: active) { _, _ in startIfNeeded() }
      .onChange(of: reduceMotion) { _, _ in startIfNeeded() }
  }

  private func startIfNeeded() {
    guard active && !reduceMotion else {
      dimmed = false
      return
    }
    dimmed = false
    withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
      dimmed = true
    }
  }
}

/// Single-shot warm brass-gold arrival halo shown briefly when returning to a source or locating a card.
/// Emits no overlay view when inactive so embedded AppKit views (WKWebView / PDFView) keep direct hit-testing.
struct AtlasArrivalHalo: ViewModifier {
  let active: Bool
  var cornerRadius: CGFloat = 12
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content.overlay {
      if active {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .strokeBorder(AtlasPalette.gold.opacity(0.88), lineWidth: 1.5)
          .shadow(color: AtlasPalette.gold.opacity(0.36), radius: 10)
          .transition(.opacity)
      }
    }
    .animation(AtlasMotion.echo(reduceMotion), value: active)
  }
}

extension View {
  func atlasWorkingBreath(active: Bool) -> some View {
    modifier(AtlasWorkingBreath(active: active))
  }

  func atlasArrivalHalo(active: Bool, cornerRadius: CGFloat = 12) -> some View {
    modifier(AtlasArrivalHalo(active: active, cornerRadius: cornerRadius))
  }
}

/// Window-fixed cartographic compass button for the canvas navigation bar (Principle 6).
/// When the user pans away from all canvas content, a delicate brass pointer turns toward the
/// content centroid; clicking glides smoothly back to fit the map (`⌘0`).
struct AtlasHomingCompass: View {
  /// Angle in radians pointing from viewport center to off-screen content centroid, or nil if content is in view.
  let offscreenAngle: Double?
  let action: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var hovering = false

  var body: some View {
    Button(action: action) {
      ZStack {
        Circle()
          .fill(offscreenAngle != nil ? AtlasPalette.gold.opacity(hovering ? 0.24 : 0.16) : (hovering ? AtlasPalette.line.opacity(0.16) : .clear))
          .frame(width: 24, height: 24)
        Circle()
          .strokeBorder(
            offscreenAngle != nil ? AtlasPalette.gold.opacity(0.75) : AtlasPalette.line.opacity(hovering ? 0.65 : 0.32),
            lineWidth: offscreenAngle != nil ? 1.0 : 0.75
          )
          .frame(width: 24, height: 24)
        AtlasArt.compass
          .resizable()
          .scaledToFit()
          .frame(width: 13, height: 13)
          .opacity(offscreenAngle != nil ? 0.96 : 0.78)
        if let angle = offscreenAngle {
          Image(systemName: "arrowtriangle.up.fill")
            .font(.system(size: 5.5))
            .foregroundStyle(AtlasPalette.blueInk)
            .offset(y: -11)
            .rotationEffect(.radians(angle + .pi / 2))
            .animation(AtlasMotion.micro(reduceMotion), value: angle)
        }
      }
      .frame(width: 24, height: 24)
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .animation(AtlasMotion.micro(reduceMotion), value: hovering)
    .animation(AtlasMotion.micro(reduceMotion), value: offscreenAngle != nil)
    .accessibilityLabel(offscreenAngle != nil ? AtlasL10n.Canvas.回到图谱内容方向 : AtlasL10n.Canvas.适合全图)
    .help(offscreenAngle != nil ? AtlasL10n.Canvas.图谱内容在指针方向 : AtlasL10n.Canvas.适合全图0)
  }
}
