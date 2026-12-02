import AppKit
import AtlasCore
import SwiftUI

struct CanvasRegionEdges: OptionSet {
  let rawValue: Int
  static let left = Self(rawValue: 1)
  static let top = Self(rawValue: 2)
  static let right = Self(rawValue: 4)
  static let bottom = Self(rawValue: 8)

  func resize(_ frame: CGRect, by delta: CGSize) -> CGRect {
    let left = contains(.left) ? min(frame.maxX - 96, frame.minX + delta.width) : frame.minX
    let right = contains(.right) ? max(frame.minX + 96, frame.maxX + delta.width) : frame.maxX
    let top = contains(.top) ? min(frame.maxY - 64, frame.minY + delta.height) : frame.minY
    let bottom = contains(.bottom) ? max(frame.minY + 64, frame.maxY + delta.height) : frame.maxY
    return CGRect(x: left, y: top, width: right - left, height: bottom - top)
  }
}

/// Draw the paper perimeter independently of its four input strips. The interior remains available
/// to cards, text, selection, panning and the blank-canvas action.
struct CanvasRegionChrome: View {
  let region: CanvasRegion
  let size: CGSize
  let selected, accepting, canAccept: Bool
  let externalEdges: Int
  var interactive = true
  var designBoard = false
  var zoom: CGFloat = 1
  var presentationZoom: (() -> CGFloat)?
  let select: () -> Void
  let track: (CGSize) -> Void
  let finish: (CGSize) -> Void
  let toggle, edit: () -> Void
  var tidy: (() -> Void)? = nil
  var tour: (() -> Void)? = nil
  var askAI: (() -> Void)? = nil
  var review: (() -> Void)? = nil
  var ungroup: (() -> Void)? = nil
  var resize: ((CanvasRegionEdges, CGSize, Bool) -> Void)? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @ViewState private var titleHovered = false

  var mineral: AtlasPalette.RegionStyle? = nil
  private var style: AtlasPalette.RegionStyle { mineral ?? AtlasPalette.regionStyle(for: region.topicID ?? region.id) }
  private var ink: Color { style.stroke }

  // Reserve distinct inks for a topic's closest neighbours. Regions of the same topic
  // share an ink. The store returns creation order, so appending a group preserves the earlier assignments.
  static func mineralIndices(for regions: [CanvasRegion]) -> [String: Int] {
    var assigned: [String: Int] = [:]
    var result: [String: Int] = [:]
    var anchors: [(CGPoint, Int)] = []
    let count = AtlasPalette.regionStyles.count
    for region in regions {
      let key = region.topicID ?? region.id
      let center = CGPoint(x: region.frame.midX, y: region.frame.midY)
      let index: Int
      if let existing = assigned[key] {
        index = existing
      } else {
        let preferred = AtlasPalette.regionIndex(for: key)
        var distances = Array(repeating: CGFloat.infinity, count: count)
        for (point, ink) in anchors {
          distances[ink] = min(distances[ink], hypot(point.x - center.x, point.y - center.y))
        }
        let farthest = distances.max() ?? .infinity
        index = (0..<count).map { (preferred + $0) % count }.first { distances[$0] == farthest } ?? preferred
        assigned[key] = index
      }
      anchors.append((center, index))
      result[region.id] = index
    }
    return result
  }

  nonisolated static func displaySize(_ region: CanvasRegion, zoom: Double) -> CGSize {
    if region.collapsed {
      return CGSize(width: max(124, min(240, region.frame.width * zoom)), height: 34)
    }
    return CGSize(
      width: max(1, region.frame.width * zoom), height: max(1, region.frame.height * zoom))
  }
  static func overviewTitleOpacity(at zoom: CGFloat) -> Double {
    let t = min(1, max(0, (0.58 - zoom) / 0.16))
    return t * t * (3 - 2 * t)
  }
  static func dropRect(in frame: CGRect) -> CGRect {
    guard frame.width >= 120 else { return .null }
    return CGRect(x: frame.maxX - 96, y: frame.minY + 2, width: 90, height: min(28, frame.height))
  }
  var body: some View {
    let seed = region.topicID ?? region.id
    let collapsedShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let bounds = CGRect(origin: .zero, size: size)
    let organic = OrganicRegionShape(seed: seed).path(in: bounds)
    let organicOuter = OrganicRegionShape(seed: seed, inset: -4).path(in: bounds)
    ZStack(alignment: .topLeading) {
      ZStack(alignment: .bottomTrailing) {
        if region.collapsed {
          collapsedShape.fill(style.fill.opacity(0.11))
          collapsedShape.stroke(ink.opacity(selected ? 0.80 : 0.44), lineWidth: selected ? 1.55 : 1.0)
        } else {
          organic.fill(AtlasPalette.cream.opacity(0.42))
          RegionWash.image(for: style.fill, colorScheme: colorScheme)
            .resizable().frame(width: size.width, height: size.height).clipShape(organic)
          if size.width > 120, size.height > 90 {
            AtlasArt.regionContour
              .resizable()
              .scaledToFill()
              .frame(width: size.width, height: size.height)
              .opacity(0.13)
              .blendMode(.multiply)
              .clipShape(organic)
          }
          let scale = designBoard ? min(1, max(0.5, zoom)) : 1
          if size.width > 180 * scale, size.height > 150 * scale {
            AtlasArt.regionMotif(for: seed)
              .resizable()
              .interpolation(.high)
              .scaledToFit()
              .frame(width: 66 * scale, height: 56 * scale)
              .blendMode(.multiply)
              .opacity(0.46)
              .padding(.trailing, 14 * scale)
              .padding(.bottom, 12 * scale)
          }
          organicOuter.stroke(ink.opacity(selected || accepting ? 0.34 : 0.20), lineWidth: 0.75)
          organic.stroke(ink.opacity(selected || accepting ? 0.88 : 0.58),
            style: StrokeStyle(lineWidth: selected || accepting ? 1.65 : (designBoard ? 1.2 : 1.05),
              lineCap: .round, dash: designBoard || selected ? [] : [5.5, 3.8]))
            .shadow(color: ink.opacity(selected || accepting ? 0.24 : 0), radius: 3.5)
        }
      }
      .frame(width: size.width, height: size.height)
      .allowsHitTesting(false)

      if interactive {
        RegionInput(chrome: self, titleHover: { titleHovered = $0 }).frame(width: size.width, height: size.height)
      }

      let showTour = tour != nil && (selected || titleHovered) && !canAccept && size.width >= 84
      HStack(spacing: 4) {
        titleLabel
        if showTour, let tour {
          Button(action: tour) {
            Image(systemName: "play.fill").font(.system(size: 9, weight: .semibold))
              .foregroundStyle(AtlasPalette.blueInk).frame(width: 20, height: 20)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help(AtlasL10n.Tour.startHere)
          .accessibilityLabel(AtlasL10n.Tour.startHere)
          .accessibilityIdentifier("canvas.region.tour")
        }
      }
      .foregroundStyle(style.badgeInk)
      .padding(.horizontal, 9)
      .padding(.vertical, 3.5)
      .background {
        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
          .fill(style.badgeBg.opacity(0.95))
          .allowsHitTesting(false)
      }
      .overlay {
        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
          .strokeBorder(ink.opacity(selected ? 0.65 : 0.36), lineWidth: 0.85)
          .allowsHitTesting(false)
      }
      .shadow(color: Color.brown.opacity(0.07), radius: 2, y: 1)
      .frame(maxWidth: max(1, size.width - (canAccept ? 104 : 12)), alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
      .offset(x: region.collapsed ? 6 : 11, y: region.collapsed ? 4 : min(8, max(0, BoardLayoutEngine.header * zoom - 28)))
      .modifier(RegionTitleFade(collapsed: region.collapsed || showTour, zoom: presentationZoom ?? { zoom }))
      .allowsHitTesting(showTour)

      if canAccept && size.width >= 120 {
        Text(accepting ? AtlasL10n.Groups.松开加入 : AtlasL10n.Groups.归入分组)
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(accepting ? AtlasPalette.adaptive(0xFFFFFF, WarmObsidian.cream) : ink)
          .frame(width: 90, height: min(26, size.height))
          .background(
            accepting ? AtlasPalette.blueInk : AtlasPalette.paper,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .strokeBorder(ink.opacity(0.7), lineWidth: 0.9)
          }
          .offset(x: size.width - 96, y: 4)
          .allowsHitTesting(false)
      }
    }
    .frame(width: size.width, height: size.height, alignment: .topLeading)
    .onChange(of: tour != nil) { _, available in
      if !available { titleHovered = false }
    }
    .animation(AtlasMotion.micro(reduceMotion), value: accepting)
    .animation(AtlasMotion.micro(reduceMotion), value: selected)
  }

  private var titleLabel: some View {
    HStack(spacing: 5) {
      Image(systemName: region.collapsed ? "chevron.right" : "chevron.down")
        .font(.system(size: 10, weight: .semibold))
        .frame(width: 14, height: 18)
      Image(systemName: "mountain.2")
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(ink)
        .accessibilityHidden(true)
      Text(region.title)
        .font(AtlasTypeface.reading.font(13).weight(.bold))
        .lineLimit(1)
      if region.collapsed && externalEdges > 0 {
        Text(AtlasL10n.Groups.lineCount(externalEdges))
          .font(.system(size: 10.5))
          .foregroundStyle(AtlasPalette.umber)
          .fixedSize()
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// The wash has no detail at paper resolution. Reuse a small, normalized gradient
/// instead of shading a multi-megapixel group on the main thread at every new zoom.
@MainActor private enum RegionWash {
  private static var images = [Color.Resolved: Image]()

  static func image(for color: Color, colorScheme: ColorScheme) -> Image {
    var environment = EnvironmentValues()
    environment.colorScheme = colorScheme
    let resolved = color.resolve(in: environment)
    if let saved = images[resolved] { return saved }
    let color = Color(resolved)
    let wash = EllipticalGradient(stops: [
      .init(color: color.opacity(0.045), location: 0),
      .init(color: color.opacity(0.068), location: 0.52),
      .init(color: color.opacity(0.140), location: 1),
    ], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.68)
    let renderer = ImageRenderer(content: Rectangle().fill(wash).frame(width: 128, height: 128))
    guard let bitmap = renderer.cgImage else { return Image(nsImage: NSImage()) }
    let image = Image(decorative: bitmap, scale: 1)
    images[resolved] = image
    return image
  }
}

/// Observe the live zoom on the label without rebuilding the watercolor terrain on each camera tick.
private struct RegionTitleFade: ViewModifier {
  let collapsed: Bool
  let zoom: () -> CGFloat

  func body(content: Content) -> some View {
    content.opacity(collapsed ? 1 : 1 - CanvasRegionChrome.overviewTitleOpacity(at: zoom()))
  }
}

/// Native hit testing lets the interior fall through even when several region frames overlap.
final class RegionHitSurface: NSView {
  var chrome: CanvasRegionChrome?
  var titleHover: ((Bool) -> Void)?
  private var titleTracking: NSTrackingArea?
  private var origin = CGPoint.zero
  private var moving = false
  private var disclosure = false
  private var resizing: CanvasRegionEdges = []
  private var clickCount = 0
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  private var titleWidth: CGFloat {
    guard let chrome else { return 0 }
    let text = (chrome.region.title as NSString).size(withAttributes: [
      .font: NSFont.boldSystemFont(ofSize: 12)
    ]).width
    return min(
      bounds.width, 67 + text + (chrome.region.collapsed && chrome.externalEdges > 0 ? 65 : 0))
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let titleTracking { removeTrackingArea(titleTracking) }
    titleTracking = nil
    guard chrome?.tour != nil else { return }
    let rect = CGRect(x: 0, y: 0, width: min(bounds.width, titleWidth + 24), height: min(bounds.height, 34))
    let tracking = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
    addTrackingArea(tracking)
    titleTracking = tracking
  }
  override func mouseEntered(with event: NSEvent) { titleHover?(true) }
  override func mouseExited(with event: NSEvent) { titleHover?(false) }
  override func hitTest(_ point: NSPoint) -> NSView? {
    if let event = NSApp.currentEvent,
      event.type == .scrollWheel || event.type == .magnify || event.modifierFlags.contains(.option)
    {
      return nil
    }
    let local = convert(point, from: superview)
    guard !isHidden, bounds.contains(local) else { return nil }
    return local.y < 34 && local.x < titleWidth || !bounds.insetBy(dx: 6, dy: 6).contains(local)
      ? self : nil
  }
  override func mouseDown(with event: NSEvent) {
    origin = event.locationInWindow
    moving = false
    let p = convert(origin, from: nil)
    disclosure = p.x >= 4 && p.x < 32 && p.y >= 2 && p.y < 34
    clickCount = event.clickCount
    resizing = []
    if chrome?.region.collapsed == false, !(p.y < 34 && p.x < titleWidth) {
      if p.x < 7 { resizing.insert(.left) }
      else if p.x > bounds.width - 7 { resizing.insert(.right) }
      if p.y < 7 { resizing.insert(.top) }
      else if p.y > bounds.height - 7 { resizing.insert(.bottom) }
    }
  }
  override func mouseDragged(with event: NSEvent) {
    let p = event.locationInWindow
    let d = CGSize(width: p.x - origin.x, height: origin.y - p.y)
    if !moving && hypot(d.width, d.height) < 3 { return }
    moving = true
    if resizing.isEmpty { chrome?.track(d) }
    else { chrome?.resize?(resizing, d, false) }
  }
  override func mouseUp(with event: NSEvent) {
    if moving {
      let delta = CGSize(width: event.locationInWindow.x - origin.x, height: origin.y - event.locationInWindow.y)
      if resizing.isEmpty { chrome?.finish(delta) }
      else { chrome?.resize?(resizing, delta, true) }
    } else if clickCount == 2 && !disclosure && resizing.isEmpty {
      chrome?.edit()
    } else if disclosure {
      chrome?.toggle()
    } else {
      chrome?.select()
    }
    moving = false
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = NSMenu()
    var commands = [
      (AtlasL10n.Groups.选择分组, #selector(selectRegion)), (AtlasL10n.Groups.重命名分组, #selector(editRegion)),
      (chrome?.region.collapsed == true ? AtlasL10n.Groups.展开分组 : AtlasL10n.Groups.折叠分组, #selector(toggleRegion)),
    ]
    if chrome?.tour != nil { commands.append((AtlasL10n.Tour.startHere, #selector(startTour))) }
    if chrome?.askAI != nil { commands.append((AtlasL10n.Collaborator.ask, #selector(askAI))) }
    if chrome?.review != nil { commands.append((AtlasL10n.Groups.记疑问M, #selector(reviewRegion))) }
    if chrome?.tidy != nil { commands.append((AtlasL10n.Groups.整理排版, #selector(tidyRegion))) }
    if chrome?.ungroup != nil { commands.append((AtlasL10n.Boards.ungroup, #selector(ungroupRegion))) }
    for (title, action) in commands {
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      item.target = self
    }
    return menu
  }
  @objc private func ungroupRegion() { chrome?.ungroup?() }
  @objc private func selectRegion() { chrome?.select() }
  @objc private func editRegion() { chrome?.edit() }
  @objc private func toggleRegion() { chrome?.toggle() }
  @objc private func askAI() { chrome?.askAI?() }
  @objc private func reviewRegion() { chrome?.review?() }
  @objc private func tidyRegion() { chrome?.tidy?() }
  @objc private func startTour() { chrome?.tour?() }
  override func accessibilityPerformPress() -> Bool {
    guard let chrome else { return false }
    chrome.toggle()
    return true
  }
}
private struct RegionInput: NSViewRepresentable {
  let chrome: CanvasRegionChrome
  let titleHover: (Bool) -> Void
  func makeNSView(context: Context) -> RegionHitSurface {
    let v = RegionHitSurface()
    configure(v)
    return v
  }
  func updateNSView(_ v: RegionHitSurface, context: Context) { configure(v) }
  private func configure(_ v: RegionHitSurface) {
    let refreshTracking = v.chrome?.region.title != chrome.region.title
      || v.chrome?.region.collapsed != chrome.region.collapsed
      || v.chrome?.externalEdges != chrome.externalEdges
      || (v.chrome?.tour == nil) != (chrome.tour == nil)
    v.chrome = chrome
    v.titleHover = titleHover
    if refreshTracking { v.updateTrackingAreas() }
    v.setAccessibilityElement(true)
    v.setAccessibilityRole(.button)
    v.setAccessibilityLabel((chrome.region.collapsed ? AtlasL10n.Groups.展开分组2 : AtlasL10n.Groups.折叠分组2) + chrome.region.title)
  }
}
