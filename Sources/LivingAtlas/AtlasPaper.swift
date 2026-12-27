import AppKit
import SwiftUI

enum AtlasPalette {
  static func color(_ rgb: UInt32) -> Color {
    Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }

  static func adaptive(_ light: UInt32, _ dark: UInt32, role: AtlasTheme.Role? = nil) -> Color {
    Color(nsColor: AtlasTheme.adaptiveColor(light: role.flatMap(AtlasTheme.current.nativeColor) ?? AtlasTheme.srgb(light), dark: dark))
  }

  static func adaptive(red: CGFloat, green: CGFloat, blue: CGFloat, dark: UInt32) -> Color {
    Color(nsColor: AtlasTheme.adaptiveColor(light: NSColor(srgbRed: red, green: green, blue: blue, alpha: 1), dark: dark))
  }

  static let ink = adaptive(0x252C31, WarmObsidian.ink, role: .ink)
  static let blueInk = adaptive(0x2A4C5D, WarmObsidian.blueInk, role: .accent)
  static let blueInkHover = adaptive(0x203E4E, 0xA4C8DD)
  static let umber = adaptive(0x776149, WarmObsidian.umber, role: .secondaryInk)
  static let line = adaptive(0xBEA88B, WarmObsidian.line, role: .line)
  static let gold = adaptive(0xC59E5F, WarmObsidian.gold)
  static let brass = adaptive(0xC59B5F, WarmObsidian.gold)
  static let linkGold = adaptive(0xA67C37, WarmObsidian.gold)

  static let titlePaper = adaptive(0xF4EFE6, WarmObsidian.paperHeader)
  static let navy = color(0x1B2735)
  static let rail = color(0x1F2B38)
  static let railActive = color(0xB8925A)
  static let railActiveText = color(0xF1DBB0)
  static let railLine = adaptive(0xDED6C8, WarmObsidian.line)
  static let railInk = adaptive(0x6E685E, WarmObsidian.umber)
  static let cardLine = adaptive(0xD9D0C0, WarmObsidian.line)
  static let shadowInk = color(0x1C2430)

  static let cream = adaptive(0xF5EFE2, WarmObsidian.cream)
  static let paper = adaptive(0xFFFDF8, WarmObsidian.paper, role: .paper)
  static let paperHeader = adaptive(0xF1EADB, WarmObsidian.paperHeader)
  static let paperInset = adaptive(0xF5EFE1, WarmObsidian.paperHeader, role: .inset)
  static let barFill = adaptive(0xF9F5EB, WarmObsidian.barFill)
  static let paperSheen = adaptive(0xFFFFFF, 0x36414B)
  static let historicalPaper = adaptive(red: 0.969, green: 0.945, blue: 0.898, dark: 0x2D2C2B)
  static let earlierLeaf = adaptive(red: 0.945, green: 0.914, blue: 0.855, dark: 0x292623)
  static let previousLeaf = adaptive(red: 0.965, green: 0.937, blue: 0.882, dark: 0x332E29)

  // Semantic badge inks
  static let stickyPaper = adaptive(0xFEF5D8, 0x332E25)
  static let stickyLine = adaptive(0xDEC486, 0x79664A)
  static let terracotta = adaptive(red: 0.694, green: 0.357, blue: 0.255, dark: WarmObsidian.terracotta)
  static let sage = adaptive(red: 0.306, green: 0.431, blue: 0.365, dark: WarmObsidian.sage)
  static let ochre = adaptive(red: 0.49, green: 0.36, blue: 0.18, dark: WarmObsidian.ochre)
  static let plum = adaptive(red: 0.41, green: 0.33, blue: 0.47, dark: WarmObsidian.plum)

  struct RegionStyle {
    // Stroke, territory fill, badge ink, badge paper, root paper.
    typealias Colors = (UInt32, UInt32, UInt32, UInt32, UInt32)
    let fill: Color
    let stroke: Color
    let badgeBg: Color
    let badgeInk: Color
    let root: Color

    init(light: Colors, dark: Colors) {
      self.stroke = adaptive(light.0, dark.0)
      self.fill = adaptive(light.1, dark.1)
      self.badgeInk = adaptive(light.2, dark.2)
      self.badgeBg = adaptive(light.3, dark.3)
      self.root = adaptive(light.4, dark.4)
    }
  }

  static let regionStyles = [
    RegionStyle(light: (0x467491, 0x5E98BA, 0x264D66, 0xECF3F6, 0xDCEAF1),
                dark: (0x8BB8D4, 0x4A718B, 0xBCD6E6, 0x293A47, 0x2D4353)),
    RegionStyle(light: (0x407E74, 0x56A195, 0x22564E, 0xEAF3F0, 0xD9EAE4),
                dark: (0x91C4B7, 0x487D72, 0xB5DCD0, 0x263B36, 0x2B453E)),
    RegionStyle(light: (0xA6743D, 0xCC9552, 0x734B1D, 0xF9F0E0, 0xF1E2C8),
                dark: (0xDAB581, 0x8B673D, 0xEAD0A7, 0x3A3328, 0x453929)),
    RegionStyle(light: (0x73608E, 0x927CB3, 0x4A3A63, 0xF2EEF6, 0xE6DFEE),
                dark: (0xC6ADD9, 0x745D86, 0xD8C4E7, 0x372F40, 0x41354E)),
    RegionStyle(light: (0xAE6456, 0xCF7D6D, 0x7A3A2E, 0xF9EEE9, 0xF2DFD7),
                dark: (0xE4A08D, 0x8A554A, 0xECC0B2, 0x3E302D, 0x4C3632)),
  ]

  static func regionStyle(for key: String) -> RegionStyle {
    regionStyles[regionIndex(for: key)]
  }

  static func regionIndex(for key: String) -> Int {
    var hash: UInt64 = 14695981039346656037
    for byte in key.utf8 {
      hash ^= UInt64(byte)
      hash &*= 1099511628211
    }
    return Int(hash % UInt64(regionStyles.count))
  }
}

enum AtlasArt {
  private static func load(_ name: String, _ ext: String) -> Image {
    let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Art")
    return Image(nsImage: url.flatMap(NSImage.init(contentsOf:)) ?? NSImage())
  }

  private static func loadHiDPI(_ base: String, size: NSSize) -> Image {
    let image = NSImage(size: size)
    for suffix in ["", "@2x"] {
      if let url = Bundle.module.url(
        forResource: base + suffix, withExtension: "png", subdirectory: "Art"),
        let bytes = try? Data(contentsOf: url), let rep = NSBitmapImageRep(data: bytes)
      {
        rep.size = size
        image.addRepresentation(rep)
      }
    }
    return Image(nsImage: image)
  }

  static let pupu: Image = loadHiDPI("pupu-56", size: NSSize(width: 56, height: 54))
  static let pupuIdle: Image = loadHiDPI("pupu-idle", size: NSSize(width: 64, height: 64))
  static let pupuQuestion: Image = loadHiDPI("pupu-question", size: NSSize(width: 64, height: 64))
  static let pupuWaiting: Image = loadHiDPI("pupu-waiting", size: NSSize(width: 64, height: 64))
  static let pupuExplore: Image = loadHiDPI("pupu-explore", size: NSSize(width: 64, height: 64))

  static let compass = load("compass-star", "svg")
  static let paper = load("paper", "webp")
  static let atlas = load("atlas", "webp")
  static let mountains: Image = {
    if let url = Bundle.module.url(forResource: "mountains-hd", withExtension: "png", subdirectory: "Art"),
      let img = NSImage(contentsOf: url)
    {
      return Image(nsImage: img)
    }
    return load("mountains", "webp")
  }()
  static let topMountains = load("top-mountains", "png")
  static let minimalRidge = load("minimal-ridge", "png")
  static let regionContour = load("region-contour", "png")
  static let worldCape = load("world-cape", "png")
  static let coastLeft = load("coast-left", "png")
  static let coastRight = load("coast-right", "png")
  static let motifPeaks = load("motif-peaks", "png")
  static let motifPines = load("motif-pines", "png")
  static let motifObservatory = load("motif-observatory", "png")
  static let motifArmillary = load("motif-armillary", "png")

  static func regionMotif(for key: String) -> Image {
    var hash: UInt64 = 14695981039346656037
    for byte in key.utf8 {
      hash ^= UInt64(byte)
      hash &*= 1099511628211
    }
    let motifs = [motifPeaks, motifPines, motifObservatory, motifArmillary]
    return motifs[Int(hash % UInt64(motifs.count))]
  }
}

/// Deterministic, softly undulating cartographic boundary that transforms rigid rectangles
/// into gentle archival map territories without clipping interior reading cards.
struct OrganicRegionShape: Shape {
  let seed: String
  var inset: CGFloat = 0

  private static func hashValue(_ seed: String, index: Int) -> Double {
    var h: UInt64 = 14695981039346656037 ^ UInt64(bitPattern: Int64(index &* 2654435761))
    for byte in seed.utf8 {
      h ^= UInt64(byte)
      h &*= 1099511628211
    }
    return Double(h % 10000) / 10000.0 * 2.0 - 1.0 // -1.0 ... 1.0
  }

  func path(in rect: CGRect) -> Path {
    let r = rect.insetBy(dx: inset, dy: inset)
    guard r.width > 36, r.height > 36 else {
      return Path(roundedRect: r, cornerRadius: max(4, min(14, min(r.width, r.height) * 0.25)))
    }
    let ampX = min(7.5, r.width * 0.032)
    let ampY = min(7.5, r.height * 0.032)
    let hSegs = max(2, min(6, Int(r.width / 130)))
    let vSegs = max(2, min(8, Int(r.height / 130)))
    let corner = min(18, min(r.width, r.height) * 0.16)

    var pts: [CGPoint] = []
    var idx = 0
    // Top edge (left -> right)
    for i in 0 ... hSegs {
      let t = CGFloat(i) / CGFloat(hSegs)
      let x = r.minX + corner + (r.width - corner * 2) * t
      let edgeFactor: CGFloat = (i == 0 || i == hSegs) ? 0.25 : 1.0
      let dy = CGFloat(Self.hashValue(seed, index: idx)) * ampY * edgeFactor
      pts.append(CGPoint(x: x, y: r.minY + dy))
      idx += 1
    }
    // Right edge (top -> bottom)
    for i in 0 ... vSegs {
      let t = CGFloat(i) / CGFloat(vSegs)
      let y = r.minY + corner + (r.height - corner * 2) * t
      let edgeFactor: CGFloat = (i == 0 || i == vSegs) ? 0.25 : 1.0
      let dx = CGFloat(Self.hashValue(seed, index: idx)) * ampX * edgeFactor
      pts.append(CGPoint(x: r.maxX + dx, y: y))
      idx += 1
    }
    // Bottom edge (right -> left)
    for i in 0 ... hSegs {
      let t = CGFloat(i) / CGFloat(hSegs)
      let x = r.maxX - corner - (r.width - corner * 2) * t
      let edgeFactor: CGFloat = (i == 0 || i == hSegs) ? 0.25 : 1.0
      let dy = CGFloat(Self.hashValue(seed, index: idx)) * ampY * edgeFactor
      pts.append(CGPoint(x: x, y: r.maxY + dy))
      idx += 1
    }
    // Left edge (bottom -> top)
    for i in 0 ... vSegs {
      let t = CGFloat(i) / CGFloat(vSegs)
      let y = r.maxY - corner - (r.height - corner * 2) * t
      let edgeFactor: CGFloat = (i == 0 || i == vSegs) ? 0.25 : 1.0
      let dx = CGFloat(Self.hashValue(seed, index: idx)) * ampX * edgeFactor
      pts.append(CGPoint(x: r.minX + dx, y: y))
      idx += 1
    }

    guard pts.count >= 4 else { return Path(roundedRect: r, cornerRadius: 14) }
    var path = Path()
    let n = pts.count
    let mid0 = CGPoint(x: (pts[n - 1].x + pts[0].x) / 2, y: (pts[n - 1].y + pts[0].y) / 2)
    path.move(to: mid0)
    for i in 0 ..< n {
      let curr = pts[i]
      let next = pts[(i + 1) % n]
      let mid = CGPoint(x: (curr.x + next.x) / 2, y: (curr.y + next.y) / 2)
      path.addQuadCurve(to: mid, control: curr)
    }
    path.closeSubpath()
    return path
  }
}

/// Classical engraved folio cartouche for empty/welcome atlas views.
struct AtlasFolioCartouche: View {
  var subtitle = AtlasL10n.Navigation.问起于惑

  var body: some View {
    HStack(spacing: 10) {
      Rectangle()
        .fill(LinearGradient(colors: [.clear, AtlasPalette.line.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
        .frame(width: 34, height: 0.75)
      HStack(spacing: 7) {
        AtlasArt.compass.resizable().scaledToFit().frame(width: 13, height: 13).opacity(0.85)
        Text("Living Atlas")
          .font(.custom("Georgia-Italic", size: 13.5))
          .foregroundStyle(AtlasPalette.umber.opacity(0.9))
        Text("·")
          .foregroundStyle(AtlasPalette.gold)
        Text(subtitle)
          .font(AtlasTypeface.reading.font(12))
          .tracking(1.1)
          .foregroundStyle(AtlasPalette.umber.opacity(0.78))
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 6)
      .background(AtlasPalette.barFill.opacity(0.76), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.75)
      }
      Rectangle()
        .fill(LinearGradient(colors: [AtlasPalette.line.opacity(0.65), .clear], startPoint: .leading, endPoint: .trailing))
        .frame(width: 34, height: 0.75)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

enum MapGroundBackdropStyle: String {
  case contoursOnly = "a"
  case minimalRidge = "b"

  static var current: Self {
    if let raw = ProcessInfo.processInfo.environment["LIVING_ATLAS_BACKDROP_STYLE"]?.lowercased(),
       let style = Self(rawValue: raw) {
      return style
    }
    return .minimalRidge
  }
}

struct MapGround: View {
  var prominentTerrain = false
  var style: MapGroundBackdropStyle = .current
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      ZStack(alignment: .bottomTrailing) {
        // Warm luminous gallery parchment base with gentle diagonal daylight shift
        LinearGradient(
          stops: [
            .init(color: AtlasPalette.adaptive(0xFAF7F0, 0x16191D), location: 0.0),
            .init(color: AtlasPalette.cream, location: 0.55),
            .init(color: AtlasPalette.adaptive(0xEFE8DA, 0x1B1F24), location: 1.0),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )

        // Subtle sunlit center halo so glass cards float cleanly above the ground
        RadialGradient(
          colors: [
            Color.white.opacity(scheme == .dark ? 0.035 : 0.42),
            .clear,
          ],
          center: UnitPoint(x: 0.48, y: 0.44),
          startRadius: 20,
          endRadius: max(size.width, size.height) * 0.62
        )

        // Minimalist cartographic dot matrix + whisper-fine abstract topographic contours
        Canvas { context, bounds in
          let dotStep: CGFloat = 28
          let dotColor = AtlasPalette.umber.opacity(scheme == .dark ? 0.10 : 0.115)
          var dots = Path()
          var y: CGFloat = dotStep
          while y < bounds.height {
            var x: CGFloat = dotStep
            while x < bounds.width {
              dots.addEllipse(in: CGRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3))
              x += dotStep
            }
            y += dotStep
          }
          context.fill(dots, with: .color(dotColor))

          // Three restrained abstract topographic contour clusters (editorial atlas metaphor without vintage clutter)
          func drawContourCluster(center: CGPoint, baseRX: CGFloat, baseRY: CGFloat, rings: Int, phase: Double, tint: Color) {
            for ring in 0..<rings {
              let scale = 1.0 + CGFloat(ring) * 0.34
              let rx = baseRX * scale
              let ry = baseRY * scale
              let samples = 48
              var path = Path()
              for i in 0...samples {
                let t = Double(i) / Double(samples) * .pi * 2
                let wave = 1.0
                  + 0.09 * sin(t * 2.0 + phase + Double(ring) * 0.45)
                  + 0.05 * cos(t * 3.0 - phase * 0.7)
                let pt = CGPoint(
                  x: center.x + CGFloat(cos(t) * wave) * rx,
                  y: center.y + CGFloat(sin(t) * wave) * ry
                )
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
              }
              path.closeSubpath()
              let alpha = max(0.025, (prominentTerrain ? 0.095 : 0.062) - Double(ring) * 0.011)
              context.stroke(path, with: .color(tint.opacity(alpha)), lineWidth: ring == 0 ? 0.85 : 0.65)
            }
          }

          let contourInk = scheme == .dark ? Color.white : AtlasPalette.blueInk
          drawContourCluster(
            center: CGPoint(x: bounds.width * 0.14, y: bounds.height * 0.24),
            baseRX: 110, baseRY: 74, rings: 5, phase: 0.6, tint: contourInk
          )
          drawContourCluster(
            center: CGPoint(x: bounds.width * 0.84, y: bounds.height * 0.76),
            baseRX: 150, baseRY: 96, rings: 6, phase: 2.1, tint: contourInk
          )
          drawContourCluster(
            center: CGPoint(x: bounds.width * 0.78, y: bounds.height * 0.18),
            baseRX: 86, baseRY: 56, rings: 4, phase: 4.0, tint: AtlasPalette.umber
          )
        }

        // Style B: Contemporary ultra-minimalist distant mountain ridge wash in lower-right negative space
        if style == .minimalRidge {
          AtlasArt.minimalRidge
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: min(prominentTerrain ? 980 : 760, size.width * (prominentTerrain ? 0.78 : 0.58)))
            .blendMode(scheme == .dark ? .softLight : .multiply)
            .opacity(scheme == .dark ? (prominentTerrain ? 0.22 : 0.12) : (prominentTerrain ? 0.80 : 0.44))
            .mask {
              LinearGradient(
                stops: [
                  .init(color: .clear, location: 0.0),
                  .init(color: .black, location: 0.36),
                  .init(color: .black, location: 1.0),
                ],
                startPoint: .leading,
                endPoint: .trailing
              )
              .mask {
                LinearGradient(
                  stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.34),
                    .init(color: .black, location: 1.0),
                  ],
                  startPoint: .top,
                  endPoint: .bottom
                )
              }
            }
            .offset(x: 12, y: 12)
        }
      }
      .frame(width: size.width, height: size.height)
      .clipped()
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

extension View {
  func atlasPaperShadow(lifted: Bool = false) -> some View {
    shadow(color: AtlasPalette.color(0x18202A).opacity(lifted ? 0.14 : 0.10), radius: 2, y: 1)
      .shadow(color: AtlasPalette.color(0x2A2218).opacity(lifted ? 0.13 : 0.08),
        radius: lifted ? 20 : 18, y: lifted ? 9 : 7)
  }
}

struct PaperSurface: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  var cornerRadius: CGFloat = 12
  var elevated: Bool = false
  var lifted: Bool = false
  var historical: Bool = false

  func body(content: Content) -> some View {
    let outline = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let basePaper = historical ? AtlasPalette.historicalPaper : AtlasPalette.paper
    content
      .background {
        ZStack {
          basePaper
          // Tactile rag-paper fiber grain — warm book-leaf feel while keeping typography crisp
          AtlasArt.paper
            .resizable(resizingMode: .tile)
            .opacity(colorScheme == .dark ? 0.035 : (historical ? 0.16 : (elevated ? 0.10 : 0.13)))
          LinearGradient(
            colors: [AtlasPalette.paperSheen.opacity(elevated ? 0.42 : 0.26), .clear,
              AtlasPalette.line.opacity(historical ? 0.11 : 0.07)],
            startPoint: .top,
            endPoint: .bottom
          )
        }
      }
      .clipShape(outline)
      .overlay {
        ZStack {
          outline.strokeBorder(
            historical
              ? AtlasPalette.umber.opacity(0.64)
              : AtlasPalette.adaptive(red: 0.655, green: 0.560, blue: 0.445, dark: WarmObsidian.line)
                .opacity(elevated ? 0.78 : 0.68),
            lineWidth: elevated ? 1.05 : 0.95
          )
          outline.inset(by: 1).strokeBorder(AtlasPalette.paperSheen.opacity(elevated ? 0.62 : 0.45), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
      }
      // PH-03 Palimpsest strata: a historical/pinned folio subtly reveals an earlier leaf beneath
      .background {
        if historical {
          ZStack {
            outline
              .fill(AtlasPalette.earlierLeaf)
              .overlay { outline.strokeBorder(AtlasPalette.umber.opacity(0.34), lineWidth: 0.8) }
              .offset(x: 4, y: 4)
            outline
              .fill(AtlasPalette.previousLeaf)
              .overlay { outline.strokeBorder(AtlasPalette.umber.opacity(0.38), lineWidth: 0.8) }
              .offset(x: 2, y: 2)
          }
          .allowsHitTesting(false)
        }
      }
      .atlasPaperShadow(lifted: lifted)
  }
}

struct PaperButton: ButtonStyle {
  var primary = false
  var compact = false
  func makeBody(configuration: Configuration) -> some View {
    BodyView(configuration: configuration, primary: primary, compact: compact)
  }
  private struct BodyView: View {
    let configuration: Configuration
    let primary: Bool
    let compact: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    var body: some View {
      let quietPrimary = primary && !enabled
      let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
      let bg: Color = {
        if primary {
          if configuration.isPressed { return AtlasPalette.blueInkHover }
          return hovering ? AtlasPalette.blueInkHover : AtlasPalette.blueInk
        } else {
          if configuration.isPressed { return AtlasPalette.paperHeader }
          return hovering ? AtlasPalette.paperHeader.opacity(0.85) : AtlasPalette.paper
        }
      }()
      configuration.label
        .font(.system(size: compact ? 12 : 13, weight: primary ? .medium : .regular))
        .lineLimit(1)
        .padding(.horizontal, compact ? 10 : 13)
        .frame(minHeight: compact ? 26 : 30)
        .foregroundStyle(quietPrimary ? Color.white.opacity(0.75)
          : primary ? AtlasPalette.adaptive(red: 0.988, green: 0.976, blue: 0.949, dark: WarmObsidian.cream) : AtlasPalette.ink)
        .background {
          if quietPrimary {
            shape.fill(AtlasPalette.blueInk.opacity(0.32))
          } else {
            shape.fill(bg)
          }
        }
        .overlay {
          shape.strokeBorder(
              primary
                ? Color.white.opacity(0.16)
                : AtlasPalette.line.opacity(hovering ? 0.85 : 0.62),
              lineWidth: 0.85
            )
        }
        .shadow(
          color: primary
            ? AtlasPalette.blueInk.opacity(enabled ? (hovering ? 0.30 : 0.22) : 0)
            : Color.brown.opacity(hovering ? 0.10 : 0.05),
          radius: primary ? (hovering ? 5 : 3) : (hovering ? 3 : 1),
          y: hovering ? 2 : 1
        )
        .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.955 : 1)
        .offset(y: hovering && !configuration.isPressed && enabled && !reduceMotion ? -0.5 : 0)
        .opacity(!enabled && !quietPrimary ? 0.45 : (configuration.isPressed ? 0.92 : 1))
        .onHover { hovering = $0 }
        .animation(AtlasMotion.tactile(reduceMotion), value: hovering)
        .animation(AtlasMotion.tactile(reduceMotion), value: configuration.isPressed)
    }
  }
}

private struct ObsidianControlGlass<S: Shape>: View {
  let shape: S
  let pressed: Bool
  let hovering: Bool

  var body: some View {
    // Keep the sheen at the edge so secondary ink stays legible over the skyline.
    shape.fill(.black.opacity(0.96))
      .overlay(shape.fill(AtlasPalette.paperHeader.opacity(pressed ? 0.60 : hovering ? 0.84 : 0.76)))
      .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.14), .clear],
        startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.18))))
  }
}

struct TopBarPillButtonStyle: ButtonStyle {
  var active = false
  var dark = false
  func makeBody(configuration: Configuration) -> some View {
    BodyView(configuration: configuration, active: active, dark: dark)
  }
  private struct BodyView: View {
    let configuration: Configuration
    let active: Bool
    let dark: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    var body: some View {
      let obsidian = !dark && colorScheme == .dark
      let fg: Color = dark
        ? (active ? AtlasPalette.color(0xFFE9BF) : Color(red: 0.955, green: 0.935, blue: 0.895))
        : (active ? AtlasPalette.blueInk : AtlasPalette.ink)
      let tintFill: Color = dark
        ? (active
            ? AtlasPalette.gold.opacity(configuration.isPressed ? 0.28 : 0.20)
            : Color.white.opacity(configuration.isPressed ? 0.18 : (hovering ? 0.14 : 0.08)))
        : (active
            ? AtlasPalette.paper.opacity(0.86)
            : AtlasPalette.paper.opacity(configuration.isPressed ? 0.88 : (hovering ? 0.78 : 0.62)))
      let rimTop = dark ? Color.white.opacity(hovering || active ? 0.46 : 0.28) : Color.white.opacity(hovering || active ? 0.95 : 0.82)
      let rimBottom = dark
        ? (active ? AtlasPalette.gold.opacity(0.45) : Color.white.opacity(0.08))
        : (active ? AtlasPalette.blueInk.opacity(0.32) : AtlasPalette.line.opacity(hovering ? 0.62 : 0.36))
      let pill = configuration.label
        .font(.system(size: 12.5, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .foregroundStyle(fg)
        .background {
          if obsidian {
            ObsidianControlGlass(shape: Capsule(style: .circular), pressed: configuration.isPressed, hovering: hovering)
          } else {
            ZStack {
              if !dark {
                Capsule(style: .circular).fill(.ultraThinMaterial)
              }
              Capsule(style: .circular).fill(tintFill)
              Capsule(style: .circular).fill(
                LinearGradient(
                  colors: [Color.white.opacity(dark ? 0.22 : 0.62), Color.white.opacity(0.02), .clear],
                  startPoint: .top,
                  endPoint: .bottom
                )
              )
            }
          }
        }
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .circular)
            .strokeBorder(
              LinearGradient(colors: obsidian ? [.white.opacity(0.24), .white.opacity(0.10)] : [rimTop, rimBottom], startPoint: .top, endPoint: .bottom),
              lineWidth: 0.9
            )
        }
        .shadow(color: Color.black.opacity(dark ? (hovering ? 0.24 : 0.14) : (hovering ? 0.10 : 0.05)), radius: hovering ? 6 : 3.5, y: hovering ? 2.5 : 1.5)
      pill
        .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.955 : 1)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .animation(AtlasMotion.tactile(reduceMotion), value: hovering)
        .animation(AtlasMotion.tactile(reduceMotion), value: configuration.isPressed)
    }
  }
}

struct AtlasBookButtonStyle: ButtonStyle {
  var brass = false

  func makeBody(configuration: Configuration) -> some View {
    Face(configuration: configuration, brass: brass)
  }

  private struct Face: View {
    let configuration: Configuration
    let brass: Bool
    @ViewState private var hovering = false

    var body: some View {
      let active = hovering || configuration.isPressed
      configuration.label
        .font(.system(size: brass ? 13 : 11.5, weight: .semibold))
        .foregroundStyle(brass ? AtlasPalette.color(0xFFFDF7) : AtlasPalette.blueInk)
        .padding(.horizontal, brass ? 13 : 9)
        .frame(height: brass ? 29 : 23)
        .background {
          RoundedRectangle(cornerRadius: brass ? 14.5 : 11.5, style: .circular).fill(LinearGradient(colors: brass
            ? [AtlasPalette.color(active ? 0x97713D : 0x80613B), AtlasPalette.color(0x5A422B)]
            : [AtlasPalette.paper, active ? AtlasPalette.adaptive(0xDCE8E8, WarmObsidian.selection) : AtlasPalette.paperHeader],
            startPoint: .top, endPoint: .bottom))
        }
        .overlay {
          RoundedRectangle(cornerRadius: brass ? 14.5 : 11.5, style: .circular).strokeBorder((brass ? AtlasPalette.color(0xF0CB84) : AtlasPalette.line)
            .opacity(brass || active ? 0.85 : 0.45), lineWidth: 0.8)
        }
        .onHover { hovering = $0 }
    }
  }
}

/// Subtle ghost/chip button for floating canvas toolbars & card headers/footers.
struct AtlasChipButtonStyle: ButtonStyle {
  var emphasized = false
  var horizontalPadding: CGFloat = 8
  func makeBody(configuration: Configuration) -> some View {
    BodyView(configuration: configuration, emphasized: emphasized, horizontalPadding: horizontalPadding)
  }
  private struct BodyView: View {
    let configuration: Configuration
    let emphasized: Bool
    let horizontalPadding: CGFloat
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    var body: some View {
      configuration.label
        .font(.system(size: 12, weight: emphasized ? .medium : .regular))
        .lineLimit(1)
        .padding(.horizontal, horizontalPadding)
        .frame(minHeight: 24)
        .foregroundStyle(
          emphasized
            ? AtlasPalette.blueInk
            : (hovering ? AtlasPalette.ink : AtlasPalette.ink.opacity(0.84))
        )
        .background(
          configuration.isPressed
            ? AtlasPalette.line.opacity(0.28)
            : (hovering ? AtlasPalette.line.opacity(0.17) : (emphasized ? AtlasPalette.blueInk.opacity(0.09) : .clear)),
          in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.95 : 1)
        .opacity(enabled ? 1 : 0.42)
        .onHover { hovering = $0 }
        .animation(AtlasMotion.tactile(reduceMotion), value: hovering)
        .animation(AtlasMotion.tactile(reduceMotion), value: configuration.isPressed)
    }
  }
}

/// Custom ButtonStyle for `.menuStyle(.button)` — renders full SwiftUI labels with crisp right-aligned chevrons
/// and completely eliminates macOS Aqua blue popup pills and NSPopUpButton foreground-stripping bugs.
struct AtlasMenuButtonStyle: ButtonStyle {
  var dark: Bool = false
  var compact: Bool = true
  var capsule: Bool = false
  var borderColor: Color? = nil

  func makeBody(configuration: Configuration) -> some View {
    BodyView(
      configuration: configuration,
      dark: dark,
      compact: compact,
      capsule: capsule,
      borderColor: borderColor
    )
  }

  private struct BodyView: View {
    let configuration: Configuration
    let dark: Bool
    let compact: Bool
    let capsule: Bool
    let borderColor: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    var body: some View {
      let obsidian = !dark && colorScheme == .dark
      let radius: CGFloat = capsule ? 14.5 : 7.5
      let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
      let darkTint = Color.white.opacity(configuration.isPressed ? 0.20 : (hovering ? 0.16 : 0.10))
      let lightTint = configuration.isPressed
        ? AtlasPalette.paperHeader
        : (hovering ? AtlasPalette.paperHeader.opacity(0.84) : AtlasPalette.paper.opacity(0.72))
      HStack(spacing: 5) {
        configuration.label
        Image(systemName: "chevron.down")
          .font(.system(size: 8.5, weight: .semibold))
          .foregroundStyle(dark ? Color.white.opacity(0.76) : AtlasPalette.umber.opacity(obsidian ? 1 : 0.8))
      }
      .font(.system(size: compact ? 12 : 12.5, weight: .medium))
      .lineLimit(1)
      .padding(.horizontal, compact ? 9 : 12)
      .frame(height: compact ? 24 : 29)
      .foregroundStyle(dark ? Color(red: 0.972, green: 0.952, blue: 0.914) : AtlasPalette.ink)
      .background {
        if obsidian {
          ObsidianControlGlass(shape: shape, pressed: configuration.isPressed, hovering: hovering)
        } else {
          ZStack {
            if capsule && !dark {
              shape.fill(.ultraThinMaterial)
            }
            shape.fill(dark ? darkTint : lightTint)
            if capsule {
              shape.fill(
                LinearGradient(
                  colors: [
                    Color.white.opacity(dark ? 0.24 : 0.62),
                    Color.white.opacity(dark ? 0.04 : 0.10),
                    Color.black.opacity(dark ? 0.08 : 0.0),
                  ],
                  startPoint: .top,
                  endPoint: .bottom
                )
              )
            }
          }
        }
      }
      .overlay {
        if let borderColor {
          shape.strokeBorder(borderColor, lineWidth: 0.85)
        } else if obsidian {
          shape.strokeBorder(Color.white.opacity(0.24), lineWidth: 0.85)
        } else if capsule {
          shape.strokeBorder(
            LinearGradient(
              colors: [
                Color.white.opacity(dark ? (hovering ? 0.56 : 0.42) : 0.96),
                Color.white.opacity(dark ? 0.14 : 0.25),
                dark ? Color.black.opacity(0.22) : AtlasPalette.line.opacity(hovering ? 0.68 : 0.38),
              ],
              startPoint: .top,
              endPoint: .bottom
            ),
            lineWidth: 0.95
          )
        } else {
          shape.strokeBorder(
            dark
              ? Color.white.opacity(hovering ? 0.28 : 0.16)
              : AtlasPalette.line.opacity(hovering ? 0.82 : 0.55),
            lineWidth: 0.85
          )
        }
      }
      .shadow(color: Color.black.opacity(dark ? (capsule ? 0.24 : 0) : (capsule ? 0.09 : 0.03)), radius: capsule ? 7 : 1, y: capsule ? 2.5 : 0.5)
      .scaleEffect(configuration.isPressed && enabled && !reduceMotion ? 0.96 : 1)
      .opacity(enabled ? 1 : 0.45)
      .onHover { hovering = $0 }
      .animation(AtlasMotion.tactile(reduceMotion), value: hovering)
      .animation(AtlasMotion.tactile(reduceMotion), value: configuration.isPressed)
    }
  }
}

/// Clean plain-text preview helper for collapsed/overview cards (removes raw Markdown syntax).
func cleanMarkdownPreview(_ raw: String) -> String {
  raw
    .replacingOccurrences(of: "**", with: "")
    .replacingOccurrences(of: "__", with: "")
    .replacingOccurrences(of: "`", with: "")
    .replacingOccurrences(of: "### ", with: "")
    .replacingOccurrences(of: "## ", with: "")
    .replacingOccurrences(of: "# ", with: "")
}

/// Warm archival pill label retained for any standalone icon+title menu label content.
struct AtlasMenuPillLabel: View {
  let title: String
  var icon: String? = nil
  var compact: Bool = true
  var dark: Bool = false

  var body: some View {
    HStack(spacing: 5) {
      if let icon {
        Image(systemName: icon)
          .font(.system(size: compact ? 11 : 12, weight: .medium))
          .foregroundStyle(dark ? AtlasPalette.gold : AtlasPalette.umber)
      }
      Text(title)
        .lineLimit(1)
        .truncationMode(.middle)
    }
  }
}

/// A small warm lens used by floating controls.
struct AtlasGlassCapsule: View {
  var opacity = 0.82

  var body: some View {
    RoundedRectangle(cornerRadius: 100, style: .circular).fill(AtlasPalette.barFill.opacity(opacity))
      .overlay {
        RoundedRectangle(cornerRadius: 100, style: .circular).strokeBorder(LinearGradient(
          colors: [AtlasPalette.paperSheen.opacity(0.98), AtlasPalette.railLine.opacity(0.8)],
          startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
      }
      .shadow(color: AtlasPalette.shadowInk.opacity(0.10), radius: 3, y: 1)
      .allowsHitTesting(false)
  }
}

private struct AtlasHUDMaterial: ViewModifier {
  let cornerRadius: CGFloat
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let tint = scheme == .dark
      ? Color(red: 0.12, green: 0.14, blue: 0.17)
      : Color(red: 0.995, green: 0.988, blue: 0.972)
    content.background {
      shape.fill(.ultraThinMaterial)
        .overlay { shape.fill(tint.opacity(scheme == .dark ? 0.56 : 0.62)) }
        .overlay {
          shape.fill(
            LinearGradient(
              colors: [Color.white.opacity(scheme == .dark ? 0.16 : 0.68), Color.white.opacity(0.03), .clear],
              startPoint: .top,
              endPoint: .bottom
            )
          )
        }
        .overlay {
          shape.strokeBorder(
            LinearGradient(
              colors: [
                Color.white.opacity(scheme == .dark ? 0.36 : 0.98),
                Color.white.opacity(scheme == .dark ? 0.08 : 0.26),
                Color.black.opacity(scheme == .dark ? 0.28 : 0.10),
              ],
              startPoint: .top,
              endPoint: .bottom
            ),
            lineWidth: 0.9
          )
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.09), radius: 14, y: 6)
        .allowsHitTesting(false)
    }
  }
}

struct AtlasGlassCard: ViewModifier {
  var cornerRadius: CGFloat = 22
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let tint = scheme == .dark
      ? Color(red: 0.14, green: 0.16, blue: 0.20)
      : Color(red: 1.0, green: 0.995, blue: 0.985)
    content
      .background {
        ZStack {
          shape.fill(.ultraThinMaterial)
          shape.fill(tint.opacity(scheme == .dark ? 0.72 : 0.72))
          shape.fill(
            LinearGradient(
              colors: [
                Color.white.opacity(scheme == .dark ? 0.16 : 0.74),
                Color.white.opacity(scheme == .dark ? 0.02 : 0.16),
                AtlasPalette.line.opacity(0.06),
              ],
              startPoint: .top,
              endPoint: .bottom
            )
          )
        }
      }
      .clipShape(shape)
      .overlay {
        ZStack {
          shape.strokeBorder(
            LinearGradient(
              colors: [
                Color.white.opacity(scheme == .dark ? 0.36 : 0.98),
                Color.white.opacity(scheme == .dark ? 0.12 : 0.42),
                AtlasPalette.line.opacity(scheme == .dark ? 0.30 : 0.38),
              ],
              startPoint: .top,
              endPoint: .bottom
            ),
            lineWidth: 1.05
          )
          shape.inset(by: 1).strokeBorder(
            LinearGradient(
              colors: [Color.white.opacity(scheme == .dark ? 0.12 : 0.72), .clear],
              startPoint: .top,
              endPoint: .center
            ),
            lineWidth: 0.75
          )
        }
        .allowsHitTesting(false)
      }
      .shadow(color: AtlasPalette.shadowInk.opacity(scheme == .dark ? 0.36 : 0.07), radius: 3, y: 1.5)
      .shadow(color: AtlasPalette.shadowInk.opacity(scheme == .dark ? 0.44 : 0.11), radius: 34, y: 16)
  }
}

/// Editorial document/card kind stamp.
struct AtlasKindBadge: View {
  enum Kind {
    case question, followup, pdf, markdown, idea, material
  }
  let kind: Kind

  var body: some View {
    HStack(spacing: 4) {
      switch kind {
      case .pdf:
        Text("PDF")
          .font(.system(size: 9.5, weight: .bold, design: .serif))
          .foregroundStyle(AtlasPalette.adaptive(0xFFFFFF, WarmObsidian.cream))
          .padding(.horizontal, 5.5)
          .padding(.vertical, 2)
          .background(AtlasPalette.terracotta, in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
      case .markdown:
        Text("MD")
          .font(.system(size: 9.5, weight: .bold, design: .monospaced))
          .foregroundStyle(AtlasPalette.blueInk)
          .padding(.horizontal, 5)
          .padding(.vertical, 1.5)
          .background(AtlasPalette.blueInk.opacity(0.10), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
              .strokeBorder(AtlasPalette.blueInk.opacity(0.32), lineWidth: 0.7)
          }
      case .question:
        HStack(spacing: 3.5) {
          AtlasArt.compass
            .resizable()
            .scaledToFit()
            .frame(width: 11, height: 11)
          Text(AtlasL10n.Navigation.问题)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(AtlasPalette.umber)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AtlasPalette.gold.opacity(0.15), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      case .followup:
        HStack(spacing: 3.5) {
          Image(systemName: "sparkle")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(AtlasPalette.blueInk)
          Text(AtlasL10n.Navigation.追问)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(AtlasPalette.blueInk)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AtlasPalette.blueInk.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      case .idea:
        Text(AtlasL10n.Navigation.灵感)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(AtlasPalette.sage)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(AtlasPalette.sage.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      case .material:
        Text(AtlasL10n.Navigation.资料)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(AtlasPalette.umber)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(AtlasPalette.line.opacity(0.18), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      }
    }
  }
}

/// Compact badge showing a shared text living across multiple inquiries (PH-02).
struct AtlasSharedFolioBadge: View {
  let count: Int
  var body: some View {
    HStack(spacing: 3) {
      Image(systemName: "rectangle.on.rectangle")
        .font(.system(size: 9, weight: .medium))
      Text(AtlasL10n.Navigation.共读(String(count)))
        .font(.system(size: 10.5, weight: .medium))
    }
    .foregroundStyle(AtlasPalette.blueInk)
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(AtlasPalette.blueInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AtlasPalette.blueInk.opacity(0.22), lineWidth: 0.65) }
  }
}

/// Editorial recessed quote callout for source excerpts.
struct AtlasQuoteCallout: View {
  let text: String
  var clickable: Bool = false
  var lineLimit: Int? = 2

  var body: some View {
    HStack(spacing: 6) {
      Text(text)
        .font(.system(size: 12.5, design: .serif))
        .foregroundStyle(AtlasPalette.umber)
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, alignment: .leading)
      if clickable {
        Image(systemName: "arrow.uturn.backward")
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(AtlasPalette.umber.opacity(0.7))
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    .overlay(alignment: .leading) {
      RoundedRectangle(cornerRadius: 1.5)
        .fill(AtlasPalette.gold)
        .frame(width: 2.5)
        .padding(.vertical, 4)
        .padding(.leading, 3)
    }
  }
}

/// Integrates the macOS traffic lights seamlessly into the deep indigo top bar.
struct AtlasWindowChrome: NSViewRepresentable {
  final class ChromeHook: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.styleMask.insert(.fullSizeContentView)
      window.isMovableByWindowBackground = false
      window.backgroundColor = NSColor(red: 0.106, green: 0.153, blue: 0.208, alpha: 1)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
  func makeNSView(context: Context) -> ChromeHook { ChromeHook() }
  func updateNSView(_ nsView: ChromeHook, context: Context) {}
}

/// Lets users drag the window or double-click to maximize/restore from empty space in the integrated top bar.
struct AtlasTitlebarDragArea: NSViewRepresentable {
  final class DragView: NSView {
    private static let restoredFrames = NSMapTable<NSWindow, NSValue>.weakToStrongObjects()
    private var downPoint: NSPoint?
    private var windowOrigin = NSPoint.zero
    private var didStartDrag = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
      guard let window, !window.styleMask.contains(.fullScreen) else { return }
      if event.clickCount == 2 {
        downPoint = nil
        didStartDrag = false
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize":
          window.performMiniaturize(nil)
        case "None":
          break
        default:
          toggleMaximize(window)
        }
      } else {
        downPoint = window.convertPoint(toScreen: event.locationInWindow)
        windowOrigin = window.frame.origin
        didStartDrag = false
      }
    }

    override func mouseDragged(with event: NSEvent) {
      guard let window, !window.styleMask.contains(.fullScreen), let downPoint else { return }
      let point = window.convertPoint(toScreen: event.locationInWindow)
      let dx = point.x - downPoint.x, dy = point.y - downPoint.y
      guard didStartDrag || hypot(dx, dy) > 2.5 else { return }
      if !didStartDrag {
        didStartDrag = true
        Self.restoredFrames.removeObject(forKey: window)
      }
      window.setFrameOrigin(NSPoint(x: windowOrigin.x + dx, y: windowOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
      downPoint = nil
      didStartDrag = false
    }

    private func toggleMaximize(_ window: NSWindow) {
      guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else {
        window.performZoom(nil)
        return
      }
      let current = window.frame
      let alreadyMaximized = abs(current.width - visible.width) < 6 && abs(current.height - visible.height) < 6
      if alreadyMaximized, let saved = Self.restoredFrames.object(forKey: window)?.rectValue {
        Self.restoredFrames.removeObject(forKey: window)
        let width = min(saved.width, visible.width), height = min(saved.height, visible.height)
        let restored = CGRect(x: visible.minX + min(max(0, saved.minX), visible.width-width),
          y: visible.minY + min(max(0, saved.minY), visible.height-height), width: width, height: height)
        window.setFrame(restored, display: true, animate: true)
      } else if alreadyMaximized {
        let fallback = NSRect(
          x: visible.midX - min(1280, visible.width * 0.82) / 2,
          y: visible.midY - min(840, visible.height * 0.82) / 2,
          width: min(1280, visible.width * 0.82),
          height: min(840, visible.height * 0.82)
        )
        window.setFrame(fallback, display: true, animate: true)
      } else {
        Self.restoredFrames.setObject(NSValue(rect: current.offsetBy(dx: -visible.minX, dy: -visible.minY)), forKey: window)
        window.setFrame(visible, display: true, animate: true)
      }
    }
  }
  func makeNSView(context: Context) -> DragView { DragView() }
  func updateNSView(_ nsView: DragView, context: Context) {}
}

extension View {
  func paperSheet(cornerRadius: CGFloat = 12, elevated: Bool = false, lifted: Bool = false, historical: Bool = false) -> some View {
    modifier(PaperSurface(cornerRadius: cornerRadius, elevated: elevated, lifted: lifted, historical: historical))
  }
  func atlasHUDMaterial(cornerRadius: CGFloat) -> some View {
    modifier(AtlasHUDMaterial(cornerRadius: cornerRadius))
  }
  func atlasGlassCard(cornerRadius: CGFloat = 22) -> some View {
    modifier(AtlasGlassCard(cornerRadius: cornerRadius))
  }
  func atlasFloatingBar() -> some View {
    padding(.horizontal, 6).padding(.vertical, 4).atlasHUDMaterial(cornerRadius: 18)
  }
}

/// Dignified antique-brass compass medallion for utility panels (Search, Settings, History, Archive).
struct AtlasCompassEmblem: View {
  var size: CGFloat = 34
  var icon: String? = nil

  var body: some View {
    ZStack {
      Circle()
        .fill(
          RadialGradient(
            colors: [AtlasPalette.paperHeader, AtlasPalette.paperInset],
            center: .center,
            startRadius: 2,
            endRadius: size * 0.52
          )
        )
      Circle()
        .strokeBorder(AtlasPalette.gold.opacity(0.68), lineWidth: 1.0)
      Circle()
        .inset(by: 3)
        .strokeBorder(AtlasPalette.line.opacity(0.38), lineWidth: 0.6)
      if let icon {
        Image(systemName: icon)
          .font(.system(size: size * 0.42, weight: .medium))
          .foregroundStyle(AtlasPalette.blueInk)
      } else {
        AtlasArt.compass
          .resizable()
          .scaledToFit()
          .frame(width: size * 0.56, height: size * 0.56)
      }
    }
    .frame(width: size, height: size)
    .shadow(color: Color(red: 0.22, green: 0.17, blue: 0.11).opacity(0.08), radius: 3, y: 1.5)
    .accessibilityHidden(true)
  }
}

struct PaperRule: View {
  var opacity: Double = 0.32
  var thickness: CGFloat = 0.75

  var body: some View {
    Rectangle().fill(AtlasPalette.line.opacity(opacity)).frame(height: thickness)
  }
}

struct AtlasSheetHeader<Trailing: View>: View {
  let title: String
  var subtitle: String?
  var icon: String?
  @ViewBuilder var trailing: Trailing

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 11) {
        AtlasCompassEmblem(size: 32, icon: icon)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 20, weight: .medium, design: .serif))
            .foregroundStyle(AtlasPalette.ink)
            .accessibilityAddTraits(.isHeader)
          if let subtitle {
            Text(subtitle).font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        Spacer(minLength: 8)
        trailing
      }
      PaperRule()
    }
  }
}

extension AtlasSheetHeader where Trailing == EmptyView {
  init(_ title: String, subtitle: String? = nil, icon: String? = nil) {
    self.init(title: title, subtitle: subtitle, icon: icon) { EmptyView() }
  }
}

struct AtlasInputWell: ViewModifier {
  var focused = false
  var border: (color: Color, width: CGFloat) = (AtlasPalette.line, 0.85)

  func body(content: Content) -> some View {
    let well = RoundedRectangle(cornerRadius: 8)
    content
      .foregroundStyle(AtlasPalette.ink)
      .tint(AtlasPalette.blueInk)
      .background(AtlasPalette.paperInset.opacity(0.84), in: well)
      .overlay {
        well.strokeBorder(focused ? AtlasPalette.blueInk.opacity(0.7) : border.color,
          lineWidth: focused ? 1.25 : border.width)
          .allowsHitTesting(false)
      }
  }
}

struct AtlasTextField: View {
  var fieldHeight: CGFloat = 32
  private let field: TextField<Text>
  private let label: String
  private let clear: (() -> Void)?
  private let icon: String?
  private let focus: FocusState<Bool>.Binding?
  @FocusState private var focused: Bool

  init(_ prompt: String, text: Binding<String>, icon: String? = nil, clearable: Bool = false,
       fieldHeight: CGFloat = 32, focus: FocusState<Bool>.Binding? = nil, accessibilityLabel: String? = nil) {
    self.fieldHeight = fieldHeight
    field = TextField(prompt, text: text,
      prompt: Text(prompt).foregroundStyle(AtlasPalette.umber.opacity(0.8)))
    label = accessibilityLabel ?? prompt
    self.icon = icon
    self.focus = focus
    clear = clearable && !text.wrappedValue.isEmpty ? { text.wrappedValue = "" } : nil
  }

  init<Format: ParseableFormatStyle>(_ label: String, value: Binding<Format.FormatInput>, format: Format)
  where Format.FormatOutput == String {
    field = TextField(label, value: value, format: format)
    self.label = label
    icon = nil
    clear = nil
    focus = nil
  }

  var body: some View {
    let activeFocus = focus ?? $focused
    HStack(spacing: 6) {
      if let icon {
        Image(systemName: icon).font(.system(size: 11, weight: .medium))
          .foregroundStyle(AtlasPalette.umber).accessibilityHidden(true)
      }
      field.textFieldStyle(.plain).focused(activeFocus).accessibilityLabel(label)
      if let clear {
        Button {
          clear()
          activeFocus.wrappedValue = true
        } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 10))
        }
        .buttonStyle(AtlasIconButtonStyle(size: 19))
        .accessibilityLabel(AtlasL10n.Navigation.清空)
      }
    }
    .padding(.horizontal, 9)
    .frame(minHeight: fieldHeight)
    .modifier(AtlasInputWell(focused: activeFocus.wrappedValue))
  }
}

struct AtlasTextArea: View {
  @Binding var text: String
  var placeholder: String? = nil
  var label: String? = nil
  @FocusState private var focused: Bool

  var body: some View {
    TextEditor(text: $text)
      .font(.system(size: 14))
      .scrollContentBackground(.hidden)
      .focused($focused)
      .padding(.horizontal, 6)
      .padding(.vertical, 7)
      .overlay(alignment: .topLeading) {
        if text.isEmpty, let placeholder {
          Text(placeholder).font(.system(size: 14)).foregroundStyle(AtlasPalette.umber.opacity(0.8))
            .padding(.horizontal, 11).padding(.vertical, 8)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .modifier(AtlasInputWell(focused: focused))
      .accessibilityLabel(label ?? placeholder ?? AtlasL10n.Navigation.正文)
  }
}

struct AtlasSectionCard<Content: View>: View {
  var title: String? = nil
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      if let title {
        Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AtlasPalette.umber)
          .accessibilityAddTraits(.isHeader)
      }
      content
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    .overlay {
      RoundedRectangle(cornerRadius: 10).strokeBorder(AtlasPalette.line.opacity(0.62), lineWidth: 0.75)
        .allowsHitTesting(false)
    }
  }
}

struct AtlasStamp: View {
  let title: String
  var ink: Color = AtlasPalette.umber

  var body: some View {
    Text(title).font(.system(size: 11, weight: .medium))
      .foregroundStyle(ink)
      .padding(.horizontal, 7).padding(.vertical, 3)
      .background(ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ink.opacity(0.25), lineWidth: 0.65) }
  }
}

struct AtlasOptionStyle<S: InsettableShape>: ButtonStyle {
  let shape: S
  let selected: Bool
  @ViewState private var hovering = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(selected ? AtlasPalette.blueInk.opacity(0.11)
        : hovering || configuration.isPressed ? AtlasPalette.paperHeader : AtlasPalette.paper, in: shape)
      .overlay {
        shape.strokeBorder(selected ? AtlasPalette.blueInk.opacity(0.85) : AtlasPalette.line.opacity(hovering ? 0.85 : 0.52),
          lineWidth: selected ? 1.1 : 0.75)
          .allowsHitTesting(false)
      }
      .contentShape(shape)
      .opacity(enabled ? 1 : 0.55)
      .onHover { hovering = $0 }
  }
}

struct AtlasPillOption: View {
  let title: String
  var icon: String? = nil
  var ink = AtlasPalette.umber
  var selected = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
        Text(title).font(.system(size: 12, weight: .medium))
        if selected { Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)) }
      }
      .foregroundStyle(selected ? AtlasPalette.blueInk : ink)
      .padding(.horizontal, 10)
      .frame(minHeight: 26)
    }
    .buttonStyle(AtlasOptionStyle(shape: RoundedRectangle(cornerRadius: 8, style: .continuous), selected: selected))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct AtlasSegmentedOption<Value: Hashable>: Identifiable {
  let value: Value
  let title: String
  var icon: String? = nil
  var accessibilityID: String? = nil
  var id: Value { value }
}

struct AtlasSegmentedControl<Value: Hashable>: View {
  @Binding var selection: Value
  let options: [AtlasSegmentedOption<Value>]
  var compact: Bool = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var thumbNamespace

  var body: some View {
    let outerRadius: CGFloat = compact ? 8 : 9.5
    let innerRadius: CGFloat = compact ? 6 : 7.5
    HStack(spacing: 2) {
      ForEach(options) { option in
        let active = selection == option.value
        Button {
          withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
            selection = option.value
          }
        } label: {
          HStack(spacing: 5) {
            if let icon = option.icon {
              Image(systemName: icon)
                .font(.system(size: compact ? 10.5 : 11.5, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? AtlasPalette.blueInk : AtlasPalette.umber)
                .accessibilityHidden(true)
            }
            Text(option.title)
              .font(.system(size: compact ? 11.5 : 12.5, weight: active ? .semibold : .medium))
              .foregroundStyle(active ? AtlasPalette.ink : AtlasPalette.umber)
              .lineLimit(1)
          }
          .padding(.horizontal, compact ? 9 : 11)
          .padding(.vertical, compact ? 4.5 : 5.5)
          .frame(maxWidth: .infinity)
          .background {
            if active {
              RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                .fill(AtlasPalette.paper)
                .overlay {
                  RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                    .strokeBorder(AtlasPalette.gold.opacity(0.56), lineWidth: 0.85)
                }
                .shadow(color: AtlasPalette.shadowInk.opacity(0.08), radius: 2.5, y: 1)
                .matchedGeometryEffect(id: "atlas.seg.thumb", in: thumbNamespace)
            }
          }
          .contentShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(option.accessibilityID ?? "")
      }
    }
    .padding(3)
    .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: outerRadius, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
        .strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
  }
}

struct AtlasChoiceCard<Badge: View>: View {
  let title: String
  let subtitle: String?
  let selected: Bool
  let action: () -> Void
  @ViewBuilder var badge: Badge

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        badge
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(AtlasPalette.ink)
          if let subtitle {
            Text(subtitle).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 15))
          .foregroundStyle(selected ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.65))
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 10).padding(.vertical, 8)
    }
    .buttonStyle(AtlasOptionStyle(shape: RoundedRectangle(cornerRadius: 8), selected: selected))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

extension AtlasChoiceCard where Badge == EmptyView {
  init(_ title: String, subtitle: String? = nil, selected: Bool, action: @escaping () -> Void) {
    self.init(title: title, subtitle: subtitle, selected: selected, action: action) { EmptyView() }
  }
}

struct AtlasIconButtonStyle: ButtonStyle {
  var size: CGFloat = 25
  var destructive = false
  @ViewState private var hovering = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    let active = enabled && (hovering || configuration.isPressed)
    let ink = destructive && active ? AtlasPalette.terracotta : AtlasPalette.umber
    configuration.label
      .font(.system(size: 10, weight: .semibold))
      .foregroundStyle(ink)
      .frame(width: size, height: size)
      .background(ink.opacity(active ? 0.16 : 0.06), in: Circle())
      .contentShape(Circle())
      .opacity(enabled ? 1 : 0.35)
      .onHover { hovering = $0 }
  }
}

struct AtlasCheckmark: View {
  let checked: Bool

  var body: some View {
    let box = RoundedRectangle(cornerRadius: 4.5)
    box.fill(checked ? AtlasPalette.blueInk : AtlasPalette.paper)
      .overlay { box.strokeBorder(checked ? AtlasPalette.blueInk : AtlasPalette.umber, lineWidth: 0.85) }
      .overlay {
        if checked {
          Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
            .foregroundStyle(AtlasPalette.paper)
        }
      }
      .frame(width: 16, height: 16)
      .accessibilityHidden(true)
  }
}

struct AtlasCheckRow: ToggleStyle {
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 9) {
        AtlasCheckmark(checked: configuration.isOn).alignmentGuide(.firstTextBaseline) { $0.height - 3 }
        configuration.label
        Spacer(minLength: 0)
      }
      .foregroundStyle(AtlasPalette.ink)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .opacity(enabled ? 1 : 0.55)
    .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
    }
  }
}

struct AtlasSwitchStyle: ToggleStyle {
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack(spacing: 10) {
        configuration.label
        Spacer(minLength: 0)
        RoundedRectangle(cornerRadius: 8.5, style: .circular)
          .fill(configuration.isOn ? AtlasPalette.blueInk : AtlasPalette.paperHeader)
          .overlay { RoundedRectangle(cornerRadius: 8.5, style: .circular).strokeBorder(AtlasPalette.umber.opacity(0.55), lineWidth: 0.75) }
          .overlay(alignment: configuration.isOn ? .trailing : .leading) {
            Circle().fill(AtlasPalette.paper)
              .shadow(color: AtlasPalette.umber.opacity(0.3), radius: 1, y: 1)
              .frame(width: 13, height: 13).padding(2)
          }
          .frame(width: 31, height: 17)
      }
      .foregroundStyle(AtlasPalette.ink)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .opacity(enabled ? 1 : 0.55)
    .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
    }
  }
}

struct AtlasDisclosureCard<Content: View>: View {
  let title: String
  var icon: String? = nil
  var isExpanded: Binding<Bool>? = nil
  @ViewBuilder var content: Content
  @ViewState private var expanded = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let state = isExpanded ?? $expanded
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(AtlasMotion.tactile(reduceMotion)) { state.wrappedValue.toggle() }
      } label: {
        HStack(spacing: 7) {
          Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            .rotationEffect(.degrees(state.wrappedValue ? 90 : 0))
          if let icon { Image(systemName: icon) }
          Text(title).font(.system(size: 12, weight: .medium))
          Spacer(minLength: 0)
        }
        .foregroundStyle(AtlasPalette.umber)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(AtlasPalette.paperHeader)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(state.wrappedValue ? AtlasL10n.Navigation.已展开 : AtlasL10n.Navigation.已收起)
      if state.wrappedValue {
        PaperRule()
        VStack(alignment: .leading, spacing: 7) { content }
          .frame(maxWidth: .infinity, alignment: .leading).padding(11)
      }
    }
    .background(AtlasPalette.paperInset.opacity(0.65))
    .clipShape(.rect(cornerRadius: 8))
    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AtlasPalette.line.opacity(0.65), lineWidth: 0.75)
      .allowsHitTesting(false) }
  }
}

struct AtlasFlowLayout: Layout {
  var spacing: CGFloat = 6

  private func frames(in width: CGFloat, for subviews: Subviews) -> [CGRect] {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    return subviews.map { view in
      let ideal = view.sizeThatFits(.unspecified)
      let size = ideal.width <= width ? ideal : view.sizeThatFits(.init(width: width, height: nil))
      if x > 0, x + size.width > width {
        x = 0
        y += rowHeight + spacing
        rowHeight = 0
      }
      let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
      x += size.width + spacing
      rowHeight = max(rowHeight, size.height)
      return frame
    }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let frames = frames(in: proposal.width ?? .infinity, for: subviews)
    return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (view, frame) in zip(subviews, frames(in: proposal.width ?? bounds.width, for: subviews)) {
      view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        anchor: .topLeading, proposal: ProposedViewSize(frame.size))
    }
  }
}
