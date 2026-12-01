import AppKit
import SwiftUI
import Testing
import WebKit
@testable import LivingAtlas

@MainActor struct AtlasThemeTests {
  @Test func appearancePreferencePersistsAndAppliesToAppKit() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let application = NSApplication.shared
    let previous = application.appearance
    defer {
      application.appearance = previous
      defaults.removePersistentDomain(forName: suite)
    }
    let session = Session(defaults: defaults, application: application)
    #expect(session.appearancePreference == .light)
    #expect(application.appearance?.name == .aqua)
    let mappings: [(AtlasAppearancePreference, NSAppearance.Name?)] = [(.light, .aqua), (.dark, .darkAqua), (.system, nil)]
    for (preference, appearance) in mappings {
      session.appearancePreference = preference
      #expect(defaults.string(forKey: AtlasAppearancePreference.defaultsKey) == preference.rawValue)
      #expect(Session(defaults: defaults).appearancePreference == preference)
      #expect(application.appearance?.name == appearance)
      if let appearance {
        #expect(application.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance)
        #expect(AtlasTheme().widgetTheme["appearance"] == preference.rawValue)
      }
    }
    defaults.set("unknown", forKey: AtlasAppearancePreference.defaultsKey)
    #expect(Session(defaults: defaults).appearancePreference == .light)
  }

  @Test func widgetThemeUsesWarmObsidianAndRetainsClassicParchment() {
    let theme = AtlasTheme()
    let font = theme.widgetTheme(for: .light)["fontFamily"]
    #expect(font?.contains("PingFang SC") == true)
    #expect(theme.widgetTheme(for: .light) == [
      "appearance": "light", "canvasBg": "#F7F3E8", "surfaceBg": "#FAF6ED", "ink": "#252C31",
      "accent": "#2A4C5D", "brass": "#B5966A", "fontFamily": font ?? ""
    ])
    #expect(theme.widgetTheme(for: .dark) == [
      "appearance": "dark", "canvasBg": "#171B1F", "surfaceBg": "#20262C", "ink": "#ECE6DA",
      "accent": "#8BB8D4", "brass": "#D4B27D", "fontFamily": font ?? ""
    ])
  }

  @Test func nativePaletteKeepsLightColorsAndMeetsDarkContrast() {
    func expectColor(_ color: Color, _ value: UInt32, in environment: EnvironmentValues) {
      let actual = color.resolve(in: environment), expected = AtlasPalette.color(value).resolve(in: environment)
      #expect(abs(actual.linearRed - expected.linearRed) < 0.000001)
      #expect(abs(actual.linearGreen - expected.linearGreen) < 0.000001)
      #expect(abs(actual.linearBlue - expected.linearBlue) < 0.000001)
      #expect(actual.opacity == 1)
    }

    var light = EnvironmentValues()
    light.colorScheme = .light
    expectColor(AtlasPalette.cream, 0xF5EFE2, in: light)
    expectColor(AtlasPalette.paperHeader, 0xF1EADB, in: light)
    expectColor(AtlasPalette.barFill, 0xF9F5EB, in: light)

    var dark = EnvironmentValues()
    dark.colorScheme = .dark
    func luminance(_ color: Color) -> Double {
      let rgb = color.resolve(in: dark)
      return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
    }
    func contrast(_ foreground: Color, _ background: Color) -> Double {
      let a = luminance(foreground), b = luminance(background)
      return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
    expectColor(AtlasPalette.cream, 0x171B1F, in: dark)
    expectColor(AtlasPalette.paper, 0x20262C, in: dark)
    expectColor(AtlasPalette.ink, 0xECE6DA, in: dark)
    for ink in [AtlasPalette.ink, AtlasPalette.umber, AtlasPalette.sage, AtlasPalette.terracotta, AtlasPalette.ochre, AtlasPalette.plum] {
      for background in [AtlasPalette.paper, AtlasPalette.cream, AtlasPalette.paperHeader] {
        #expect(contrast(ink, background) >= 4.5)
      }
    }
    for style in AtlasPalette.regionStyles {
      #expect(contrast(style.stroke, AtlasPalette.paper) >= 4.5)
      #expect(contrast(style.badgeInk, style.badgeBg) >= 4.5)
      #expect(contrast(style.badgeInk, style.root) >= 4.5)
    }
  }

  @Test func openReaderUpdatesCodeAndTextThroughAnAppearanceChange() async throws {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let reader = WKWebView(frame: .zero, configuration: configuration)
    reader.appearance = NSAppearance(named: .aqua)
    reader.setValue(false, forKey: "drawsBackground")
    reader.loadHTMLString(AnswerMarkdown.document(theme: AtlasTheme()), baseURL: nil)
    let deadline = Date.now.addingTimeInterval(5)
    while reader.isLoading && Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    let light = try await reader.evaluateJavaScript("""
      const code = document.createElement('code');
      code.textContent = 'let page = 1';
      document.body.appendChild(code);
      document.getSelection().selectAllChildren(code);
      [getComputedStyle(document.body).color, getComputedStyle(code).backgroundColor];
      """) as? [String]
    #expect(light == ["rgb(37, 44, 49)", "rgb(240, 232, 218)"])
    reader.appearance = NSAppearance(named: .darkAqua)
    let updateDeadline = Date.now.addingTimeInterval(5)
    var night: [String]?
    repeat {
      night = try await reader.evaluateJavaScript("""
        [getComputedStyle(document.body).color, getComputedStyle(document.querySelector('code')).backgroundColor,
          document.getSelection().toString()];
        """) as? [String]
      if night?.first == "rgb(236, 230, 218)" { break }
      try await Task.sleep(for: .milliseconds(20))
    } while Date.now < updateDeadline
    #expect(night == ["rgb(236, 230, 218)", "rgb(40, 48, 56)", "let page = 1"])
  }

  @Test func readingThemeUsesTheSameInkInNativeAndWebKit() async throws {
    let theme = try AtlasTheme(data: Data(##"{"version":1,"colors":{"ink":"#303030","inset":"#eaeaea","line":"invalid"},"fonts":{"code":"Menlo-Regular"}}"##.utf8))
    let ink = try #require(theme.nativeColor(.ink)?.usingColorSpace(.sRGB))
    #expect(abs(ink.redComponent * 255 - 48) < 0.01)
    #expect(theme.nativeColor(.line) == nil)
    let reader = WKWebView()
    reader.appearance = NSAppearance(named: .aqua)
    reader.loadHTMLString(AnswerMarkdown.document(theme: theme), baseURL: nil)
    let deadline = Date.now.addingTimeInterval(5)
    while reader.isLoading && Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    let actual = try await reader.callAsyncJavaScript("""
      const code = document.createElement('code');
      document.body.appendChild(code);
      return [getComputedStyle(document.body).color, getComputedStyle(code).backgroundColor, getComputedStyle(code).fontFamily];
      """, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String]
    let values = try #require(actual)
    #expect(values[0] == "rgb(48, 48, 48)")
    #expect(values[1] == "rgb(234, 234, 234)")
    #expect(values[2].contains("Menlo-Regular"))
    #expect(AtlasTheme().css.isEmpty)
  }
}
