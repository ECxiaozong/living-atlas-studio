import AppKit
import Testing
import WebKit
@testable import LivingAtlas

@MainActor struct AtlasThemeTests {
  @Test func readingThemeUsesTheSameInkInNativeAndWebKit() async throws {
    let theme = try AtlasTheme(data: Data(##"{"version":1,"colors":{"ink":"#303030","inset":"#eaeaea","line":"invalid"},"fonts":{"code":"Menlo-Regular"}}"##.utf8))
    let ink = try #require(theme.nativeColor(.ink)?.usingColorSpace(.sRGB))
    #expect(abs(ink.redComponent * 255 - 48) < 0.01)
    #expect(theme.nativeColor(.line) == nil)
    let reader = WKWebView()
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
