import AppKit
import SwiftUI

enum AtlasAppearancePreference: String, CaseIterable {
  case light, dark, system

  static let defaultsKey = "appearancePreference"

  init(defaults: UserDefaults) {
    self = defaults.string(forKey: Self.defaultsKey).flatMap(Self.init(rawValue:)) ?? .light
  }

  var title: String {
    switch self {
    case .light: AtlasL10n.Center.appearanceLight
    case .dark: AtlasL10n.Center.appearanceDark
    case .system: AtlasL10n.Center.appearanceSystem
    }
  }

  var colorScheme: ColorScheme? {
    switch self {
    case .light: .light
    case .dark: .dark
    case .system: nil
    }
  }

  @MainActor func apply(to application: NSApplication) {
    application.appearance = colorScheme.flatMap { AtlasAppearance($0).appKitAppearance }
  }
}

enum AtlasAppearance: String {
  case light, dark

  init(_ scheme: ColorScheme) { self = scheme == .dark ? .dark : .light }

  init(_ appearance: NSAppearance?) {
    self = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
  }

  var colorScheme: ColorScheme { self == .dark ? .dark : .light }
  var appKitAppearance: NSAppearance? { NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
}

enum WarmObsidian {
  static let cream: UInt32 = 0x171B1F
  static let paper: UInt32 = 0x20262C
  static let paperHeader: UInt32 = 0x283038
  static let barFill: UInt32 = 0x1B2026
  static let ink: UInt32 = 0xECE6DA
  static let umber: UInt32 = 0xA69E92
  static let blueInk: UInt32 = 0x8BB8D4
  static let gold: UInt32 = 0xD4B27D
  static let line: UInt32 = 0x3A434D
  static let terracotta: UInt32 = 0xE4A08D
  static let sage: UInt32 = 0xA1C6AE
  static let ochre: UInt32 = 0xDAB581
  static let plum: UInt32 = 0xC6ADD9
  static let selection: UInt32 = 0x3A5363

  static func hex(_ rgb: UInt32) -> String { String(format: "#%06X", rgb) }
}

/// Version 1 themes supply values only. Unspecified roles inherit the built-in atlas.
struct AtlasTheme {
  static let current: AtlasTheme = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    let file = base?.appendingPathComponent("Living Atlas/theme.json")
    guard let file, let data = try? Data(contentsOf: file), let theme = try? AtlasTheme(data: data) else {
      return AtlasTheme()
    }
    return theme
  }()

  enum Role: String, CaseIterable {
    case ink, secondaryInk, accent, line, paper, inset, selection
  }
  private var colors: [Role: String] = [:]
  private var fonts: [String: String] = [:]

  init() {}
  init(data: Data) throws {
    struct File: Decodable {
      let version: Int
      let colors: [String: String]?
      let fonts: [String: String]?
    }
    let file = try JSONDecoder().decode(File.self, from: data)
    guard file.version == 1 else { throw CocoaError(.fileReadUnsupportedScheme) }
    for role in Role.allCases {
      if let hex = file.colors?[role.rawValue],
        hex.range(of: #"\A#[0-9a-fA-F]{6}\z"#, options: .regularExpression) != nil {
        colors[role] = hex
      }
    }
    for name in ["reading", "code"] {
      if let value = file.fonts?[name],
        value.range(of: #"\A[A-Za-z0-9 _.-]{1,100}\z"#, options: .regularExpression) != nil,
        NSFont(name: value, size: 14) != nil { fonts[name] = value }
    }
  }

  func nativeColor(_ role: Role) -> NSColor? {
    guard let hex = colors[role], let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    return Self.srgb(rgb)
  }

  static func srgb(_ rgb: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }

  static func adaptiveColor(light: NSColor, dark: UInt32) -> NSColor {
    let night = srgb(dark)
    return NSColor(name: nil) { AtlasAppearance($0) == .dark ? night : light }
  }

  static let editorInk = adaptiveColor(light: current.nativeColor(.ink)
    ?? NSColor(calibratedRed: 0.145, green: 0.173, blue: 0.192, alpha: 1), dark: WarmObsidian.ink)
  static let editorCaret = adaptiveColor(light: NSColor(calibratedRed: 0.145, green: 0.329, blue: 0.431, alpha: 1),
    dark: WarmObsidian.blueInk)
  static let editorSelection = current.nativeColor(.selection).map { adaptiveColor(light: $0, dark: WarmObsidian.selection) }

  func fontName(_ face: AtlasTypeface) -> String? { fonts[face == .code ? "code" : "reading"] }

  @MainActor var widgetTheme: [String: String] { widgetTheme(for: AtlasAppearance(NSApp?.effectiveAppearance)) }

  func widgetTheme(for appearance: AtlasAppearance) -> [String: String] {
    let fontFamily = AtlasTypeface.readingCSSStack(customFont: fontName(.reading))
    if appearance == .dark {
      return [
        "appearance": appearance.rawValue,
        "canvasBg": WarmObsidian.hex(WarmObsidian.cream),
        "surfaceBg": WarmObsidian.hex(WarmObsidian.paper),
        "ink": WarmObsidian.hex(WarmObsidian.ink),
        "accent": WarmObsidian.hex(WarmObsidian.blueInk),
        "brass": WarmObsidian.hex(WarmObsidian.gold),
        "fontFamily": fontFamily
      ]
    }
    return [
      "appearance": appearance.rawValue,
      "canvasBg": colors[.inset] ?? "#F7F3E8",
      "surfaceBg": colors[.paper] ?? "#FAF6ED",
      "ink": colors[.ink] ?? "#252C31",
      "accent": colors[.accent] ?? "#2A4C5D",
      "brass": "#B5966A",
      "fontFamily": fontFamily
    ]
  }

  var css: String {
    var values = Role.allCases.compactMap { role in colors[role].map { "--atlas-\(role.rawValue):\($0)" } }
    for name in ["reading", "code"] {
      if let font = fonts[name] { values.append("--atlas-\(name):'\(font)'") }
    }
    return values.isEmpty ? "" : ":root{" + values.joined(separator: ";") + "}"
  }
}
