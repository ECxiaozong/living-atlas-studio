import AtlasCore
import SwiftUI

private struct BoardInlineLinkHandlerKey: EnvironmentKey {
  static let defaultValue: ((URL) -> Void)? = nil
}

extension EnvironmentValues {
  var boardInlineLinkHandler: ((URL) -> Void)? {
    get { self[BoardInlineLinkHandlerKey.self] }
    set { self[BoardInlineLinkHandlerKey.self] = newValue }
  }
}

enum BoardInlineLink {
  enum Destination: Equatable {
    case external(URL)
    case theater(BoardMediaDescriptor)
    case atlasJump(String)
    case mediaTimestamp(Double)
    case unavailable
  }

  private static let scheme = "atlas-open"

  static func encoded(_ raw: String) -> URL? {
    guard !raw.isEmpty, !raw.contains("\0"), !raw.contains(where: \.isNewline), !raw.hasPrefix("//") else { return nil }
    if let url = externalURL(raw) { return url }
    if let match = raw.prefixMatch(of: #/^[a-zA-Z][a-zA-Z0-9+.-]*:/#),
       match.0.lowercased() != "file:" { return nil }
    var components = URLComponents()
    components.scheme = scheme
    if let seconds = BoardInlineMarkdown.mediaTimestamp(from: raw) {
      components.host = "time"
      components.queryItems = [.init(name: "seconds", value: String(Int(seconds.rounded(.down))))]
    } else if let target = BoardInlineMarkdown.atlasTarget(from: raw) {
      components.host = "jump"
      components.queryItems = [.init(name: "target", value: target)]
    } else {
      components.host = "local"
      components.queryItems = [.init(name: "path", value: raw)]
    }
    return components.url
  }

  static func timestamp(in url: URL) -> Double? {
    guard let raw = argument(in: url, host: "time", name: "seconds"),
          let seconds = Double(raw), seconds.isFinite, seconds >= 0 else { return nil }
    return seconds
  }

  static func localPath(in url: URL) -> String? {
    argument(in: url, host: "local", name: "path")
  }

  static func jumpTarget(in url: URL) -> String? {
    guard let target = argument(in: url, host: "jump", name: "target"),
      !target.contains("\0"), !target.contains(where: \.isNewline) else { return nil }
    return BoardInlineMarkdown.atlasTarget(from: "#atlas:" + target)
  }

  private static func argument(in url: URL, host: String, name: String) -> String? {
    guard url.scheme == scheme, url.host == host, url.path.isEmpty,
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
      items.count == 1, items.first?.name == name else { return nil }
    return items.first?.value
  }

  static func destination(for url: URL, workspaceRoot: URL) -> Destination {
    if let seconds = timestamp(in: url) { return .mediaTimestamp(seconds) }
    if let target = jumpTarget(in: url) { return .atlasJump(target) }
    if let remote = externalURL(url.absoluteString) { return .external(remote) }
    guard let path = localPath(in: url),
      let local = availableMediaURL(for: .init(kind: .file, source: path), workspaceRoot: workspaceRoot)
    else { return .unavailable }
    if !local.hasDirectoryPath, let kind = BoardMediaDescriptor.kind(forExtension: local.pathExtension), kind != .audio {
      let media = BoardMediaDescriptor(kind: kind, source: path)
      return resolveMediaURL(for: media, workspaceRoot: workspaceRoot) == nil ? .unavailable : .theater(media)
    }
    return .external(local)
  }

  private static func externalURL(_ raw: String) -> URL? {
    if let url = BoardBookmark.address(raw) { return url }
    guard !raw.contains(where: \.isWhitespace), let url = URL(string: raw),
      url.scheme?.lowercased() == "mailto", !raw.dropFirst("mailto:".count).isEmpty
    else { return nil }
    return url
  }
}

/// Cached native inline Markdown renderer for canvas cards, tables, and offscreen snapshots.
/// Avoids CommonMark's CJK punctuation flanking bugs while maintaining O(1) cache hits during pan/zoom.
@MainActor enum BoardInlineAttributedCache {
  enum Tone: Hashable {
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

  private struct Identity: Hashable {
    let text, colorKey: String
    let size: CGFloat
    let weight: Font.Weight
    let tone: Tone
    let readingStyle: AtlasReadingFontStyle
    let baseColor, boldColor: Color
  }

  private final class CacheKey: NSObject {
    let identity: Identity
    init(_ identity: Identity) { self.identity = identity }
    override var hash: Int { identity.hashValue }
    override func isEqual(_ object: Any?) -> Bool { (object as? CacheKey)?.identity == identity }
  }

  private static let cache: NSCache<CacheKey, Box> = {
    let c = NSCache<CacheKey, Box>()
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
    let key = CacheKey(.init(text: text, colorKey: colorKey, size: size, weight: baseWeight, tone: tone,
      readingStyle: readingStyle, baseColor: baseColor, boldColor: boldColor))
    if let cached = cache.object(forKey: key) {
      return cached.value
    }

    let runs = BoardInlineMarkdown.parse(text)
    var output = AttributedString()
    let boldWeight: Font.Weight = (baseWeight == .semibold || baseWeight == .bold) ? .bold : .semibold

    for run in runs {
      let link = run.link.flatMap(BoardInlineLink.encoded)
      let isJump = run.link.flatMap(BoardInlineMarkdown.atlasTarget(from:)) != nil
      let isTime = run.link.flatMap(BoardInlineMarkdown.mediaTimestamp(from:)) != nil
      if isTime {
        var piece = AttributedString(run.text)
        piece.font = AtlasTypeface.code.font(max(10.5, size - 1.5))
        piece.foregroundColor = AtlasPalette.blueInk
        piece.backgroundColor = AtlasPalette.gold.opacity(0.22)
        if let link { piece.link = link }
        output.append(piece)
      } else if run.code {
        var piece = AttributedString(run.text)
        piece.font = AtlasTypeface.code.font(max(10, size - 1))
        piece.foregroundColor = AtlasPalette.blueInk
        piece.backgroundColor = isJump ? AtlasPalette.blueInk.opacity(0.10) : AtlasPalette.paperInset.opacity(0.92)
        if let link { piece.link = link; piece.underlineStyle = .single }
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
            if run.cloze {
              piece.backgroundColor = AtlasPalette.gold.opacity(0.24)
            } else if isJump {
              piece.backgroundColor = AtlasPalette.blueInk.opacity(0.10)
            }
            piece.underlineStyle = .single
            piece.link = link
          } else if run.strikethrough {
            piece.foregroundColor = baseColor.opacity(0.62)
            piece.strikethroughStyle = .single
            if run.cloze { piece.backgroundColor = AtlasPalette.gold.opacity(0.20) }
          } else if run.cloze {
            piece.foregroundColor = run.bold ? boldColor : AtlasPalette.ink
            piece.backgroundColor = AtlasPalette.gold.opacity(0.24)
            piece.underlineStyle = Text.LineStyle(pattern: .dot, color: AtlasPalette.linkGold)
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
  @Environment(\.boardInlineLinkHandler) private var linkHandler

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
    .environment(\.openURL, OpenURLAction { url in
      guard let linkHandler else { return .discarded }
      linkHandler(url)
      return .handled
    })
  }
}
