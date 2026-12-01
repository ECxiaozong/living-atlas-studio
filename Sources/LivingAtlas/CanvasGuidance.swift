import AppKit
import SwiftUI

enum CanvasHint: Int, CaseIterable {
  case move = 1, gestures = 2, quotation = 4, theme = 8, firstAnswer = 16

  var title: String {
    switch self {
    case .move: AtlasL10n.Canvas.移动卡片
    case .gestures: AtlasL10n.Canvas.框选与平移
    case .quotation: AtlasL10n.Canvas.追问这句
    case .firstAnswer: AtlasL10n.Canvas.从这段回答继续追问
    case .theme: AtlasL10n.Canvas.同属一个分组
    }
  }
  var detail: String {
    switch self {
    case .move: AtlasL10n.Canvas.拖动标题栏即可移动卡片
    case .gestures: AtlasL10n.Canvas.拖动空白处可框选
    case .quotation: AtlasL10n.Canvas.选好原句后点追问
    case .firstAnswer: AtlasL10n.Canvas.选中想弄懂的一句
    case .theme: AtlasL10n.Canvas.分组用来归类卡片
    }
  }
  var symbol: String {
    switch self {
    case .move: "arrow.up.and.down.and.arrow.left.and.right"
    case .gestures: "hand.draw"
    case .quotation: "text.quote"
    case .firstAnswer: "arrow.triangle.branch"
    case .theme: "map"
    }
  }
  static let seenKey = "canvas.firstUse.seen"
  static let skipKey = "canvas.firstUse.skipped"
}

struct CanvasHintNote: View {
  let hint: CanvasHint
  let dismiss: () -> Void
  let skip: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var hoverSkip = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        AtlasArt.compass
          .resizable()
          .scaledToFit()
          .frame(width: 12, height: 12)
          .opacity(0.85)
          .accessibilityHidden(true)
        Text(hint.title)
          .font(AtlasTypeface.reading.font(15).weight(.medium))
          .foregroundStyle(AtlasPalette.ink)
        Spacer()
        Button(AtlasL10n.Canvas.知道了, action: dismiss)
          .buttonStyle(AtlasChipButtonStyle(emphasized: true))
      }
      Text(hint.detail)
        .font(.system(size: 12.5))
        .lineSpacing(2.5)
        .foregroundStyle(AtlasPalette.ink.opacity(0.84))
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button(action: skip) {
          Text(AtlasL10n.Canvas.跳过首用提示)
            .font(.system(size: 11.5))
            .foregroundStyle(hoverSkip ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.82))
            .underline(hoverSkip, color: AtlasPalette.blueInk.opacity(0.6))
        }
        .buttonStyle(.plain)
        .onHover { hoverSkip = $0 }
        .animation(AtlasMotion.micro(reduceMotion), value: hoverSkip)
        Spacer()
      }
      .padding(.top, 1)
    }
    .padding(.leading, 18)
    .padding(.trailing, 13)
    .padding(.vertical, 11)
    .frame(width: 284)
    .overlay(alignment: .leading) {
      RoundedRectangle(cornerRadius: 1.5)
        .fill(AtlasPalette.gold.opacity(0.88))
        .frame(width: 2.5)
        .padding(.vertical, 11)
        .padding(.leading, 8)
        .allowsHitTesting(false)
    }
    .paperSheet(cornerRadius: 11, elevated: true)
  }
}

struct CanvasGuide: View {
  @Environment(\.dismiss) private var dismiss

  private let shortcuts: [(keys: String, label: String)] = [
    ("⌘K", AtlasL10n.Canvas.搜索或执行命令2),
    ("⇧⌘F", AtlasL10n.Canvas.全文检索),
    ("⌘G", AtlasL10n.Canvas.新建分组),
    ("⌘0", AtlasL10n.Canvas.适合全图),
    ("⌘Z / ⇧⌘Z", AtlasL10n.Canvas.撤销与重做画布操作),
    ("⌘+ / ⌘-", AtlasL10n.Canvas.放大与缩小画布),
    (AtlasL10n.Canvas.方向键, AtlasL10n.Canvas.微调选中卡片位置),
    ("⌫", AtlasL10n.Canvas.移出画布),
    ("⌘↵", AtlasL10n.Canvas.提交当前问题),
    ("⌘[", AtlasL10n.Canvas.返回上一处),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        AtlasArt.compass
          .resizable()
          .scaledToFit()
          .frame(width: 22, height: 22)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(AtlasL10n.Canvas.画布操作帮助)
            .font(AtlasTypeface.reading.font(21).weight(.medium))
            .foregroundStyle(AtlasPalette.ink)
          Text(AtlasL10n.Canvas.从一个问题开始)
            .font(.system(size: 12.5))
            .foregroundStyle(AtlasPalette.umber)
        }
      }
      PaperRule()
      VStack(alignment: .leading, spacing: 8) {
        ForEach(CanvasHint.allCases, id: \.rawValue) { hint in
          HStack(alignment: .top, spacing: 11) {
            Image(systemName: hint.symbol)
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(AtlasPalette.blueInk)
              .frame(width: 26, height: 26)
              .background(AtlasPalette.blueInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .strokeBorder(AtlasPalette.blueInk.opacity(0.18), lineWidth: 0.7)
              }
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(hint.title)
                .font(AtlasTypeface.reading.font(14.5).weight(.medium))
                .foregroundStyle(AtlasPalette.ink)
              Text(hint.detail)
                .font(.system(size: 12.5))
                .lineSpacing(2)
                .foregroundStyle(AtlasPalette.ink.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .padding(.horizontal, 11)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(AtlasPalette.paperInset.opacity(0.62), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.38), lineWidth: 0.75)
          }
        }
      }
      VStack(alignment: .leading, spacing: 7) {
        Text(AtlasL10n.Canvas.常用快捷键)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(AtlasPalette.umber)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 6) {
          ForEach(shortcuts, id: \.keys) { item in
            HStack(spacing: 6) {
              Text(item.keys)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(AtlasPalette.blueInk)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2)
                .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.7)
                }
              Text(item.label)
                .font(.system(size: 11.5))
                .foregroundStyle(AtlasPalette.ink.opacity(0.82))
                .lineLimit(1)
              Spacer(minLength: 0)
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(AtlasPalette.paperInset.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.32), lineWidth: 0.7)
        }
      }
      HStack {
        Spacer()
        Button(AtlasL10n.Canvas.关闭帮助) { dismiss() }
          .buttonStyle(PaperButton(primary: true))
          .keyboardShortcut(.defaultAction)
      }
      .padding(.top, 2)
    }
    .padding(24)
    .frame(width: 472)
    .background(AtlasPalette.paper)
  }
}

enum CompanionPose: String, CaseIterable {
  case calm = "平静", exploring = "探索", working = "工作", discovery = "发现"
  var label: String {
    switch self {
    case .calm: AtlasL10n.Canvas.平静
    case .exploring: AtlasL10n.Canvas.探索
    case .working: AtlasL10n.Canvas.工作
    case .discovery: AtlasL10n.Canvas.发现
    }
  }
  var art: Image {
    switch self {
    case .calm: AtlasArt.pupuIdle
    case .exploring: AtlasArt.pupuQuestion
    case .working: AtlasArt.pupuWaiting
    case .discovery: AtlasArt.pupuExplore
    }
  }
}

@MainActor
private enum StarryPortalArt {
  private static var skyCache: [String: NSImage] = [:]
  private static var tickCache: [Int: NSImage] = [:]

  static func portalImage(size: CGFloat, discovery: Bool) -> NSImage {
    let key = "\(Int(round(size)))_\(discovery ? 1 : 0)"
    if let cached = skyCache[key] { return cached }
    let img = renderBitmap(size: size) { ctx, s in
      let inset = max(2.2, s * 0.048)
      let bezelWidth = max(2.4, s * 0.068)
      let center = CGPoint(x: s / 2, y: s / 2)
      let skyInset = inset + bezelWidth * 0.55
      let skyRect = CGRect(x: skyInset, y: skyInset, width: s - skyInset * 2, height: s - skyInset * 2)
      let radius = skyRect.width / 2
      let cs = CGColorSpaceCreateDeviceRGB()

      // 1. Clipped luminous royal-sapphire starry sky + Milky Way + constellations
      ctx.saveGState()
      ctx.addEllipse(in: skyRect)
      ctx.clip()

      let skyColors = [
        (discovery
          ? CGColor(red: 0.245, green: 0.485, blue: 0.745, alpha: 1)
          : CGColor(red: 0.195, green: 0.405, blue: 0.665, alpha: 1)),
        CGColor(red: 0.115, green: 0.245, blue: 0.445, alpha: 1),
        CGColor(red: 0.068, green: 0.145, blue: 0.285, alpha: 1),
      ] as CFArray
      if let radial = CGGradient(colorsSpace: cs, colors: skyColors, locations: [0.0, 0.52, 1.0]) {
        let glowCenter = CGPoint(x: center.x - radius * 0.16, y: center.y + radius * 0.18)
        ctx.drawRadialGradient(
          radial,
          startCenter: glowCenter, startRadius: radius * 0.06,
          endCenter: center, endRadius: radius * 1.15,
          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
      }

      // Diagonal Milky Way nebula sheen
      let milkyColors = [
        CGColor(red: 0.48, green: 0.74, blue: 0.96, alpha: 0),
        CGColor(red: 0.48, green: 0.74, blue: 0.96, alpha: 0.28),
        CGColor(red: 0.96, green: 0.87, blue: 0.64, alpha: discovery ? 0.28 : 0.16),
        CGColor(red: 0.42, green: 0.68, blue: 0.94, alpha: 0.22),
        CGColor(red: 0.42, green: 0.68, blue: 0.94, alpha: 0),
      ] as CFArray
      if let milky = CGGradient(colorsSpace: cs, colors: milkyColors, locations: [0.08, 0.44, 0.54, 0.66, 0.92]) {
        ctx.drawLinearGradient(
          milky,
          start: CGPoint(x: skyRect.minX, y: skyRect.minY),
          end: CGPoint(x: skyRect.maxX, y: skyRect.maxY),
          options: []
        )
      }

      // Constellation linework
      func skyPoint(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
        CGPoint(x: skyRect.minX + skyRect.width * nx, y: skyRect.minY + skyRect.height * ny)
      }
      let chains = [
        [skyPoint(0.16, 0.58), skyPoint(0.24, 0.46), skyPoint(0.32, 0.64), skyPoint(0.21, 0.74)],
        [skyPoint(0.42, 0.82), skyPoint(0.56, 0.78), skyPoint(0.69, 0.84), skyPoint(0.79, 0.73)],
        [skyPoint(0.24, 0.22), skyPoint(0.38, 0.17), skyPoint(0.51, 0.24)],
      ]
      ctx.setStrokeColor(CGColor(red: 0.88, green: 0.94, blue: 1.0, alpha: 0.38))
      ctx.setLineWidth(max(0.5, s * 0.0085))
      ctx.setLineCap(.round)
      ctx.setLineJoin(.round)
      for chain in chains {
        guard let first = chain.first else { continue }
        ctx.move(to: first)
        for pt in chain.dropFirst() { ctx.addLine(to: pt) }
      }
      ctx.strokePath()

      // Multi-scale twinkling pinprick stars + 4-point glints
      let stars: [(CGFloat, CGFloat, CGFloat, CGFloat, Bool)] = [
        (0.16, 0.58, 1.3, 0.95, true),  (0.24, 0.46, 1.0, 0.85, false),
        (0.32, 0.64, 1.1, 0.88, false), (0.21, 0.74, 1.4, 0.95, true),
        (0.42, 0.82, 1.2, 0.92, false), (0.56, 0.78, 1.5, 0.98, true),
        (0.69, 0.84, 1.0, 0.82, false), (0.79, 0.73, 1.2, 0.90, false),
        (0.24, 0.22, 1.3, 0.92, true),  (0.38, 0.17, 1.0, 0.84, false),
        (0.51, 0.24, 1.1, 0.86, false), (0.76, 0.24, 1.3, 0.94, true),
        (0.84, 0.42, 1.0, 0.82, false), (0.82, 0.57, 1.1, 0.86, false),
        (0.14, 0.36, 0.9, 0.78, false), (0.64, 0.16, 0.9, 0.80, false),
        (0.34, 0.86, 0.8, 0.72, false), (0.62, 0.90, 0.85, 0.76, false),
        (0.46, 0.12, 0.8, 0.74, false), (0.19, 0.66, 0.75, 0.70, false),
      ]
      let scaleUnit = s / 68.0
      for (nx, ny, r, op, goldTint) in stars {
        let p = skyPoint(nx, ny)
        let sr = max(0.65, r * scaleUnit)
        let col = goldTint
          ? CGColor(red: 1.0, green: 0.94, blue: 0.74, alpha: op)
          : CGColor(red: 0.92, green: 0.97, blue: 1.0, alpha: op)
        ctx.setFillColor(col)
        ctx.fillEllipse(in: CGRect(x: p.x - sr, y: p.y - sr, width: sr * 2, height: sr * 2))
        if goldTint && s >= 50 {
          let arm = sr * 2.4
          ctx.setStrokeColor(col.copy(alpha: op * 0.62) ?? col)
          ctx.setLineWidth(0.55)
          ctx.move(to: CGPoint(x: p.x - arm, y: p.y))
          ctx.addLine(to: CGPoint(x: p.x + arm, y: p.y))
          ctx.move(to: CGPoint(x: p.x, y: p.y - arm))
          ctx.addLine(to: CGPoint(x: p.x, y: p.y + arm))
          ctx.strokePath()
        }
      }

      // Recessed optical-lens inner rim shadow
      ctx.setStrokeColor(CGColor(red: 0.04, green: 0.08, blue: 0.16, alpha: 0.55))
      ctx.setLineWidth(max(2.0, s * 0.048))
      ctx.strokeEllipse(in: skyRect)
      ctx.restoreGState()

      // 2. Brushed antique-brass outer azimuth bezel
      let bezelRect = CGRect(x: inset + bezelWidth / 2, y: inset + bezelWidth / 2,
                             width: s - (inset + bezelWidth / 2) * 2, height: s - (inset + bezelWidth / 2) * 2)
      ctx.saveGState()
      ctx.setLineWidth(bezelWidth)
      ctx.addEllipse(in: bezelRect)
      ctx.replacePathWithStrokedPath()
      ctx.clip()
      let brassColors = [
        CGColor(red: 0.925, green: 0.822, blue: 0.595, alpha: 1),
        CGColor(red: 0.755, green: 0.618, blue: 0.375, alpha: 1),
        CGColor(red: 0.545, green: 0.425, blue: 0.245, alpha: 1),
        CGColor(red: 0.845, green: 0.720, blue: 0.475, alpha: 1),
      ] as CFArray
      if let brass = CGGradient(colorsSpace: cs, colors: brassColors, locations: [0.0, 0.36, 0.70, 1.0]) {
        ctx.drawLinearGradient(
          brass,
          start: CGPoint(x: bezelRect.minX, y: bezelRect.minY),
          end: CGPoint(x: bezelRect.maxX, y: bezelRect.maxY),
          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
      }
      ctx.restoreGState()

      ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.75))
      ctx.setLineWidth(1.1)
      ctx.addArc(center: center, radius: s/2 - inset - 1, startAngle: .pi, endAngle: 1.8 * .pi, clockwise: false)
      ctx.strokePath()
      ctx.setStrokeColor(CGColor(red: 0.27, green: 0.18, blue: 0.08, alpha: 0.8))
      ctx.addArc(center: center, radius: s/2 - inset - bezelWidth + 1, startAngle: 0, endAngle: .pi, clockwise: false)
      ctx.strokePath()

      // Crisp engraved outer & inner brass hairlines
      ctx.setStrokeColor(CGColor(red: 0.48, green: 0.37, blue: 0.21, alpha: 0.68))
      ctx.setLineWidth(0.75)
      ctx.strokeEllipse(in: CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2))
      ctx.setStrokeColor(CGColor(red: 0.98, green: 0.92, blue: 0.76, alpha: 0.60))
      ctx.setLineWidth(0.65)
      let innerRim = inset + bezelWidth
      ctx.strokeEllipse(in: CGRect(x: innerRim, y: innerRim, width: s - innerRim * 2, height: s - innerRim * 2))

      // 3. Delicate 4-point brass star glimmer perched cleanly on the upper-right rim (within bounds)
      if s >= 48 {
        let cx = round(s * 0.87)
        let cy = round(s * 0.13)
        let ro = max(3.5, round(s * 0.068))
        let ri = ro * 0.28
        ctx.beginPath()
        for i in 0 ..< 8 {
          let ang = Double(i) * .pi / 4
          let rad = i.isMultiple(of: 2) ? ro : ri
          let pt = CGPoint(x: cx + cos(ang) * rad, y: cy + sin(ang) * rad)
          if i == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
        }
        ctx.closePath()
        ctx.setFillColor(CGColor(red: 0.96, green: 0.84, blue: 0.52, alpha: 1))
        ctx.setStrokeColor(CGColor(red: 0.58, green: 0.43, blue: 0.20, alpha: 0.85))
        ctx.setLineWidth(0.65)
        ctx.drawPath(using: .fillStroke)
      }
    }
    skyCache[key] = img
    return img
  }

  static func ticksImage(size: CGFloat) -> NSImage {
    let key = Int(round(size))
    if let cached = tickCache[key] { return cached }
    let img = renderBitmap(size: size) { ctx, s in
      let inset = max(2.2, s * 0.048)
      let bezelWidth = max(2.4, s * 0.068)
      let center = CGPoint(x: s / 2, y: s / 2)
      let rOuter = s / 2 - inset - bezelWidth * 0.18
      let rInnerMinor = s / 2 - inset - bezelWidth * 0.72
      let rInnerMajor = s / 2 - inset - bezelWidth * 0.88
      for isMajor in [false, true] {
        ctx.beginPath()
        for i in 0 ..< 36 where (i % 3 == 0) == isMajor {
          let angle = Double(i) * (.pi * 2 / 36)
          let cosA = cos(angle), sinA = sin(angle)
          let rIn = isMajor ? rInnerMajor : rInnerMinor
          ctx.move(to: CGPoint(x: center.x + cosA * rIn, y: center.y + sinA * rIn))
          ctx.addLine(to: CGPoint(x: center.x + cosA * rOuter, y: center.y + sinA * rOuter))
        }
        ctx.setStrokeColor(
          isMajor
            ? CGColor(red: 0.32, green: 0.23, blue: 0.11, alpha: 0.70)
            : CGColor(red: 0.36, green: 0.27, blue: 0.14, alpha: 0.42)
        )
        ctx.setLineWidth(isMajor ? 0.85 : 0.55)
        ctx.strokePath()
      }
    }
    tickCache[key] = img
    return img
  }

  private static func renderBitmap(size: CGFloat, draw: (CGContext, CGFloat) -> Void) -> NSImage {
    let scale: CGFloat = 2.0
    let px = max(1, Int(ceil(size * scale)))
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
      return NSImage(size: NSSize(width: size, height: size))
    }
    // Flip into top-left SwiftUI coordinate system
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: scale, y: -scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    draw(ctx, size)
    guard let cg = ctx.makeImage() else { return NSImage(size: NSSize(width: size, height: size)) }
    return NSImage(cgImage: cg, size: NSSize(width: size, height: size))
  }
}

enum CompanionHeroStyle: String {
  case portal = "A1-Pro", orbit = "B"

  static var launchStyle: Self {
    ProcessInfo.processInfo.environment["ATLAS_PUPU_STYLE"].flatMap(Self.init(rawValue:)) ?? .orbit
  }

  var size: CGFloat { self == .portal ? 112 : 96 }
}

/// Two engraved orbital paths, with short graduations measured normal to each ellipse.
private struct CompanionOrbits: View {
  let size: CGFloat
  var body: some View {
    Canvas { context, bounds in
      context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
      for (tilt, height) in [(-35.0, 0.59), (-46.0, 0.66)] {
        var ring = context
        ring.rotate(by: .degrees(tilt))
        let a = size * 0.73, b = size * height / 2
        let ink = Color(red: 0.72, green: 0.56, blue: 0.32)
        ring.stroke(Path(ellipseIn: CGRect(x: -a, y: -b, width: 2*a, height: 2*b)),
          with: .color(ink.opacity(tilt == -35 ? 0.88 : 0.54)), lineWidth: 0.85)
        for degree in [24.0, 86, 164, 246, 312] {
          let t = degree * .pi / 180
          var tick = Path()
          tick.move(to: CGPoint(x: a*cos(t), y: b*sin(t)))
          tick.addLine(to: CGPoint(x: (a+2)*cos(t), y: (b+3)*sin(t)))
          ring.stroke(tick, with: .color(ink), lineWidth: 1)
        }
      }
    }
    .frame(width: size * 1.52, height: size * 1.52)
  }
}

struct TaskCompanion: View {
  let pose: CompanionPose
  var size: CGFloat = 56
  var hero: CompanionHeroStyle? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var alive = false
  @ViewState private var orbit = false

  var body: some View {
    let isDiscovery = pose == .discovery
    let framedPortal = hero == .portal

    ZStack {
      if framedPortal {
        Image(nsImage: StarryPortalArt.portalImage(size: size, discovery: isDiscovery))
          .resizable()
          .interpolation(.high)
          .frame(width: size, height: size)
          .allowsHitTesting(false)

        Image(nsImage: StarryPortalArt.ticksImage(size: size))
          .resizable()
          .interpolation(.high)
          .frame(width: size, height: size)
          .rotationEffect(.degrees(orbit ? 360 : 0))
          .allowsHitTesting(false)

        let artSize = size * 0.94
        pose.art
          .resizable()
          .interpolation(.high)
          .scaledToFit()
          .frame(width: artSize, height: artSize)
          .shadow(color: .black.opacity(0.26), radius: 2, y: 2)
          .offset(x: size * 0.21, y: -size * (alive ? 0.22 : 0.20))
          .id(pose)
          .transition(.opacity)
          .animation(AtlasMotion.companion(reduceMotion), value: pose)
      } else {
        if hero == .orbit {
          CompanionOrbits(size: size)
            .rotationEffect(.degrees(orbit ? 360 : 0))
        }
        pose.art
          .resizable()
          .interpolation(.high)
          .scaledToFit()
          .frame(width: size, height: size)
          .offset(y: alive ? -max(0.6, size * 0.035) : 0)
          .id(pose)
          .transition(.opacity)
          .animation(AtlasMotion.companion(reduceMotion), value: pose)
      }
    }
    .frame(width: size, height: size)
    .task(id: pose) {
      guard !reduceMotion else { return }
      try? await Task.sleep(for: .milliseconds(450))
      guard !Task.isCancelled else { return }
      startLifeIfNeeded()
    }
    .onChange(of: reduceMotion) { _, reduced in
      if reduced {
        alive = false
        orbit = false
      } else {
        startLifeIfNeeded()
      }
    }
    .accessibilityLabel(AtlasL10n.Canvas.噗噗(pose.label))
  }

  private func startLifeIfNeeded() {
    guard !reduceMotion else { return }
    withAnimation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true)) {
      alive = true
    }
    if pose == .working {
      orbit = false
      withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) {
        orbit = true
      }
    } else {
      orbit = false
    }
  }
}
