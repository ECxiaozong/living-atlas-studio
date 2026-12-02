import CoreText
import SwiftUI
import WebKit

enum AtlasReadingFontStyle: String, CaseIterable, Identifiable, Sendable {
  case wenkai
  case modern

  var id: Self { self }

  var title: String {
    switch self {
    case .wenkai: AtlasL10n.Center.fontWenkai
    case .modern: AtlasL10n.Center.fontModern
    }
  }
}

enum AtlasTypeface: String, CaseIterable {
  case reading = "LXGWWenKaiLite-Regular"
  case readingMedium = "LXGWWenKaiLite-Medium"
  case latinHand = "Excalifont-Regular"
  case code = "FiraCode-Regular"

  static let readingStyleKey = "appearance.readingFontStyle"
  static let wenkaiFamilyName = "LXGW WenKai Lite"
  static let excalifontFamilyName = "Excalifont"

  static func ensureRegistered() { _ = register }

  static func readingCSSStack(customFont: String?) -> String {
    let system = "-apple-system, BlinkMacSystemFont, 'PingFang SC', sans-serif"
    if let customFont { return "'\(customFont)', " + system }
    if readingStyle == .wenkai {
      return "'\(excalifontFamilyName)', '\(wenkaiFamilyName)', " + system
    }
    return system
  }

  static var readingStyle: AtlasReadingFontStyle {
    get {
      guard let raw = UserDefaults.standard.string(forKey: readingStyleKey),
        let style = AtlasReadingFontStyle(rawValue: raw)
      else { return .wenkai }
      return style
    }
    set {
      UserDefaults.standard.set(newValue.rawValue, forKey: readingStyleKey)
    }
  }

  fileprivate var url: URL? {
    Bundle.module.url(forResource: rawValue, withExtension: "ttf", subdirectory: "Fonts")
  }

  private static let register: Void = {
    for face in allCases {
      if let url = face.url { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }
  }()

  private static func isBoldish(_ weight: Font.Weight) -> Bool {
    switch weight {
    case .medium, .semibold, .bold, .heavy, .black:
      return true
    default:
      return false
    }
  }

  private static func isBoldish(_ weight: NSFont.Weight) -> Bool {
    weight.rawValue >= NSFont.Weight.medium.rawValue
  }

  /// Annotations keep their persisted metrics across reading themes.
  func sketchFont(_ size: CGFloat) -> NSFont {
    _ = Self.register
    if self == .reading || self == .readingMedium,
      let latin = NSFont(name: Self.latinHand.rawValue, size: size)
    {
      let fallback = NSFontDescriptor(name: rawValue, size: size)
      let cascaded = latin.fontDescriptor.addingAttributes([
        NSFontDescriptor.AttributeName(rawValue: kCTFontCascadeListAttribute as String): [fallback]
      ])
      if let font = NSFont(descriptor: cascaded, size: size) { return font }
    }
    return NSFont(name: rawValue, size: size) ?? .systemFont(ofSize: size)
  }

  func native(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
    _ = Self.register
    if let name = AtlasTheme.current.fontName(self), let font = NSFont(name: name, size: size) {
      return font
    }
    switch self {
    case .reading, .readingMedium:
      if Self.readingStyle == .wenkai {
        let wantsMedium = self == .readingMedium || Self.isBoldish(weight)
        let psName = wantsMedium ? Self.readingMedium.rawValue : Self.reading.rawValue
        if let font = NSFont(name: psName, size: size) { return font }
        if let fallback = NSFont(name: Self.reading.rawValue, size: size) { return fallback }
      }
      return .systemFont(ofSize: size, weight: weight)
    case .latinHand:
      if let font = NSFont(name: rawValue, size: size) { return font }
      return .systemFont(ofSize: size, weight: weight)
    case .code:
      if let font = NSFont(name: rawValue, size: size) { return font }
      return .monospacedSystemFont(ofSize: size, weight: weight)
    }
  }

  func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
    _ = Self.register
    if let name = AtlasTheme.current.fontName(self), let font = NSFont(name: name, size: size) {
      return Font(font)
    }
    switch self {
    case .reading, .readingMedium:
      if Self.readingStyle == .wenkai {
        if self == .readingMedium || Self.isBoldish(weight) {
          return .custom(Self.readingMedium.rawValue, fixedSize: size)
        }
        // Using the registered family name allows chained `.weight(.medium/.semibold/.bold)` modifiers
        // across existing call sites to resolve automatically to LXGWWenKaiLite-Medium.
        return .custom(Self.wenkaiFamilyName, fixedSize: size)
      }
      return .system(size: size, weight: weight)
    case .latinHand:
      return .custom(rawValue, fixedSize: size)
    case .code:
      return .custom(rawValue, fixedSize: size)
    }
  }
}

// WebKit renders in a separate process. Serve only the packaged font faces to readers.
final class AtlasFontScheme: NSObject, WKURLSchemeHandler {
  static let scheme = "atlas-font"

  static func install(in config: WKWebViewConfiguration) {
    config.setURLSchemeHandler(AtlasFontScheme(), forURLScheme: scheme)
  }

  func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
    guard let url = task.request.url, url.host == "bundle",
      let face = AtlasTypeface.allCases.first(where: { url.path == "/" + $0.rawValue + ".ttf" }),
      let file = face.url
    else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
    do {
      let data = try Data(contentsOf: file, options: .mappedIfSafe)
      let headers = ["Content-Type": "font/ttf", "Content-Length": String(data.count),
        "Access-Control-Allow-Origin": "*", "Cache-Control": "max-age=31536000, immutable"]
      guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)
      else { throw URLError(.badServerResponse) }
      task.didReceive(response)
      task.didReceive(data)
      task.didFinish()
    } catch { task.didFailWithError(error) }
  }

  func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
