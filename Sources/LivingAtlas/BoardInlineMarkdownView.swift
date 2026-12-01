import AtlasCore
import SwiftUI

/// Cached native inline Markdown renderer for canvas cards, tables, and offscreen snapshots.
/// Avoids CommonMark's CJK punctuation flanking bugs while maintaining O(1) cache hits during pan/zoom.
@MainActor enum BoardInlineAttributedCache {
  enum Tone: String {
    case body
    case rootBody
    case title
    case tableHeader
    case tableCell
  }

  private final class Box: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) { self.value = value }
  }

  private static let cache: NSCache<NSString, Box> = {
    let c = NSCache<NSString, Box>()
    c.countLimit = 2048
    return c
  }()

  static func clear() {
    cache.removeAllObjects()
  }

  static func attributed(
    _ text: String,
    size: CGFloat,
    baseWeight: Font.Weight = .regular,
    tone: Tone = .body,
    colorKey: String = "",
    readingStyle: AtlasReadingFontStyle = AtlasTypeface.readingStyle,
    baseColor: Color,
    boldColor: Color
  ) -> AttributedString {
    let key = "\(readingStyle.rawValue)|\(tone.rawValue)|\(colorKey)|\(Int(size * 10))|\(weightCode(baseWeight))|\(text)" as NSString
    if let cached = cache.object(forKey: key) {
      return cached.value
    }

    let runs = BoardInlineMarkdown.parse(text)
    var output = AttributedString()
    let boldWeight: Font.Weight = (baseWeight == .semibold || baseWeight == .bold) ? .bold : .semibold

    for run in runs {
      var piece = AttributedString(run.text)
      if run.code {
        piece.font = AtlasTypeface.code.font(max(10, size - 1))
        piece.foregroundColor = AtlasPalette.blueInk
        piece.backgroundColor = AtlasPalette.paperInset.opacity(0.92)
      } else {
        let weight: Font.Weight = run.bold ? boldWeight : baseWeight
        var font = fontFor(size: size, weight: weight, tone: tone, style: readingStyle)
        if run.italic { font = font.italic() }
        piece.font = font
        if run.link != nil {
          piece.foregroundColor = AtlasPalette.blueInk
          piece.underlineStyle = .single
        } else if run.strikethrough {
          piece.foregroundColor = baseColor.opacity(0.62)
          piece.strikethroughStyle = .single
        } else {
          piece.foregroundColor = run.bold ? boldColor : baseColor
        }
      }
      output.append(piece)
    }

    cache.setObject(Box(output), forKey: key)
    return output
  }

  private static func fontFor(
    size: CGFloat,
    weight: Font.Weight,
    tone: Tone,
    style: AtlasReadingFontStyle
  ) -> Font {
    if style == .wenkai {
      // Optical sizing: WenKai's x-height is slightly more delicate than PingFang SC,
      // so +0.5pt on prose keeps card body effortlessly legible while using true Regular/Medium weights.
      let opticalSize = (tone == .body || tone == .rootBody) ? size + 0.5 : size
      let wantsMedium = weight == .medium || weight == .semibold || weight == .bold || weight == .heavy
      return wantsMedium
        ? AtlasTypeface.readingMedium.font(opticalSize, weight: weight)
        : Font(AtlasTypeface.reading.native(opticalSize, weight: .regular))
    }
    return .system(size: size, weight: weight)
  }

  private static func weightCode(_ weight: Font.Weight) -> String {
    switch weight {
    case .bold: "b"
    case .semibold: "s"
    case .medium: "m"
    default: "r"
    }
  }
}

struct BoardInlineText: View {
  let markdown: String
  let size: CGFloat
  var weight: Font.Weight = .regular
  var tone: BoardInlineAttributedCache.Tone = .body
  var colorKey: String = ""
  var baseColor: Color = AtlasPalette.umber
  var boldColor: Color = AtlasPalette.ink

  @AppStorage(AtlasTypeface.readingStyleKey) private var styleRaw = AtlasReadingFontStyle.wenkai.rawValue

  private var readingStyle: AtlasReadingFontStyle {
    AtlasReadingFontStyle(rawValue: styleRaw) ?? .wenkai
  }

  var body: some View {
    Text(BoardInlineAttributedCache.attributed(
      markdown,
      size: size,
      baseWeight: weight,
      tone: tone,
      colorKey: colorKey,
      readingStyle: readingStyle,
      baseColor: baseColor,
      boldColor: boldColor
    ))
  }
}
