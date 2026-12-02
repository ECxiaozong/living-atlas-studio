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
      if run.code {
        var piece = AttributedString(run.text)
        piece.font = AtlasTypeface.code.font(max(10, size - 1))
        piece.foregroundColor = AtlasPalette.blueInk
        piece.backgroundColor = AtlasPalette.paperInset.opacity(0.92)
        output.append(piece)
      } else {
        let weight: Font.Weight = run.bold ? boldWeight : baseWeight
        let segments = readingStyle == .wenkai ? splitScriptSegments(run.text) : [(run.text, false)]
        for (segment, isLatin) in segments {
          var piece = AttributedString(segment)
          var font = fontFor(size: size, weight: weight, tone: tone, style: readingStyle, isLatin: isLatin)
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
          output.append(piece)
        }
      }
    }

    cache.setObject(Box(output), forKey: key)
    return output
  }

  /// Splits text into Latin/numeric spans (rendered in Excalifont) and CJK/general spans (rendered in LXGW WenKai).
  private static func splitScriptSegments(_ text: String) -> [(String, Bool)] {
    guard !text.isEmpty else { return [] }
    func isStrongLatin(_ ch: Character) -> Bool {
      ch.unicodeScalars.allSatisfy { s in
        (s.value >= 0x0041 && s.value <= 0x005A) || (s.value >= 0x0061 && s.value <= 0x007A)
          || (s.value >= 0x0030 && s.value <= 0x0039) || (s.value >= 0x00C0 && s.value <= 0x024F)
      }
    }
    func isLatinConnector(_ ch: Character) -> Bool {
      ch.unicodeScalars.count == 1 && " .-_/+:'@#&".contains(ch)
    }

    let chars = Array(text)
    var result: [(String, Bool)] = []
    var buffer = ""
    var currentLatin: Bool? = nil
    for (idx, ch) in chars.enumerated() {
      let useLatin: Bool
      if isStrongLatin(ch) {
        useLatin = true
      } else if isLatinConnector(ch) {
        let nextLatin = (idx + 1 < chars.count) && isStrongLatin(chars[idx + 1])
        useLatin = (currentLatin == true) || nextLatin
      } else {
        useLatin = false
      }
      if let prev = currentLatin, prev != useLatin {
        result.append((buffer, prev))
        buffer = ""
      }
      currentLatin = useLatin
      buffer.append(ch)
    }
    if let last = currentLatin, !buffer.isEmpty {
      result.append((buffer, last))
    }
    return result
  }

  private static func fontFor(
    size: CGFloat,
    weight: Font.Weight,
    tone: Tone,
    style: AtlasReadingFontStyle,
    isLatin: Bool = false
  ) -> Font {
    if style == .wenkai {
      AtlasTypeface.ensureRegistered()
      // Optical sizing: WenKai's x-height is slightly more delicate than PingFang SC,
      // so +0.5pt on prose keeps card body effortlessly legible.
      // IMPORTANT: SwiftUI AttributedString silently drops Font(NSFont) on macOS;
      // always use Font.custom(postScriptName, fixedSize:) so registered bundled fonts render faithfully.
      let opticalSize = (tone == .body || tone == .rootBody) ? size + 0.5 : size
      if isLatin {
        return .custom(AtlasTypeface.latinHand.rawValue, fixedSize: opticalSize * 1.02)
      }
      let wantsMedium = weight == .medium || weight == .semibold || weight == .bold || weight == .heavy
      let psName = wantsMedium ? AtlasTypeface.readingMedium.rawValue : AtlasTypeface.reading.rawValue
      return .custom(psName, fixedSize: opticalSize)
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
