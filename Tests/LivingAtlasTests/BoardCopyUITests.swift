import AppKit
import JavaScriptCore
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@Suite(.serialized) @MainActor struct BoardCopyUITests {
  @Test func readerIncludesLocalizedCopyControlsAndAdaptiveStyles() {
    let document = AnswerMarkdown.document()
    #expect(document.contains(".code-block"))
    #expect(document.contains(".code-copy:focus-visible"))
    #expect(document.contains(".code-copy,.language{user-select:none;-webkit-user-select:none}"))
    #expect(document.contains("prefers-color-scheme:dark"))
    #expect(document.contains("--atlas-copy-sage:\(WarmObsidian.hex(WarmObsidian.sage))"))
    #expect(document.contains("prefers-reduced-motion:reduce){#ask-fragment,#latest,.code-copy{transition:none}"))
    #expect(AnswerMarkdown.install.contains("class=\"code-block\""))
    #expect(AnswerMarkdown.install.contains("class=\"code-copy\""))
    #expect(AnswerMarkdown.install.contains("atlasCopyCode"))
    #expect(AnswerMarkdown.labelScript.contains("\"copyCode\""))
    #expect(AnswerMarkdown.labelScript.contains("\"copiedCode\""))
  }

  @Test func readerRendersFencesAndCopiesExactCodeWithoutStartingSelection() throws {
    let js = try #require(JSContext())
    js.evaluateScript(#"""
      const handlers = {}, posted = [], activity = [], timers = new Map();
      let nextTimer = 0;
      const root = {
        children: [], append(html) { this.children.push(html); },
        addEventListener(name, callback) { handlers[name] = callback; }
      };
      const latest = {addEventListener() {}};
      const document = {
        compatMode: 'CSS1Compat',
        getElementById(id) { return id === 'answer' ? root : latest; },
        createElement(tag) {
          if (tag !== 'template') return {};
          return {content: {}, set innerHTML(html) { this.content.firstElementChild = html; }};
        },
        addEventListener() {}
      };
      const window = {addEventListener() {}, scrollTo() {}, webkit: {messageHandlers: {
        atlasCopyCode: {postMessage(value) { posted.push(value); }},
        atlasActivity: {postMessage(value) { activity.push(value); }}
      }}};
      function setTimeout(action, delay) { timers.set(++nextTimer, {action, delay}); return nextTimer; }
      function clearTimeout(id) { timers.delete(id); }
      function getSelection() { return {isCollapsed: true}; }
      """#)
    js.evaluateScript(AnswerMarkdown.install)
    try #require(js.exception == nil)

    let rendered = js.evaluateScript(#"""
      window.renderAnswer("```bash title=checklist\n  printf '<Ready & waiting>'  \n\n```\n\n~~~mermaid\ngraph TD\n~~~");
      root.children;
      """#)?.toArray() as? [String]
    let html = try #require(rendered)
    #expect(html.count == 2)
    #expect(html.first?.contains("<div class=\"language\">bash</div>") == true)
    #expect(html.first?.contains("<pre><code>  printf '&lt;Ready &amp; waiting&gt;'  \n\n</code></pre>") == true)
    #expect(html.first?.contains("class=\"code-copy-text\" data-label=") == true)
    #expect(html.first?.contains("\"></span></button></section>") == true)
    #expect(html.last?.contains("data-mermaid=\"ready\"") == true)
    #expect(html.last?.contains("code-copy") == false)

    let copied = js.evaluateScript(#"""
      const label = {dataset: {label: atlasLabels.copyCode}};
      const button = {
        closest() { return this; },
        parentElement: {querySelector() { return {textContent: "  printf '<Ready & waiting>'  \n\n"}; }},
        querySelector() { return label; },
        classList: new Set()
      };
      button.classList.remove = button.classList.delete;
      const event = {target: button};
      handlers.pointerdown(event);
      handlers.click(event);
      handlers.click(event);
      const timer = [...timers.values()][0];
      const feedback = button.classList.has('copied') && label.dataset.label === atlasLabels.copiedCode;
      const restarted = timers.size === 1 && timer.delay === 1500 && !timers.has(1);
      timer.action();
      feedback && restarted && !button.classList.has('copied') && label.dataset.label === atlasLabels.copyCode;
      """#)
    #expect(js.exception == nil)
    #expect(copied?.toBool() == true)
    #expect(js.evaluateScript("posted;")?.toArray() as? [String] == Array(repeating: "  printf '<Ready & waiting>'  \n", count: 2))
    #expect(js.evaluateScript("activity.length;")?.toInt32() == 0)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_RENDER_PREVIEWS"] == "1"))
  func renderLightAndDarkPreviews() async throws {
    let directory = URL(fileURLWithPath: "/tmp/mac-w28-copy-previews", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for scheme in [ColorScheme.light, .dark] {
      let variant = scheme == .light ? "light" : "dark"
      let view = HStack(alignment: .top, spacing: 24) {
        previewCard(title: "Onboarding prompt", markdown: "`Draft a five-step checklist`",
          badge: AtlasL10n.language == "zh-Hans" ? BoardTag("联动", .sage) : BoardTag("Ready", .sage))
        previewCard(title: "Check the setup", markdown: "```bash\nprintf '%s\\n' 'Ready'\n  echo 'Setup checked'\n```")
      }
      .padding(24).frame(width: 712, height: 216, alignment: .topLeading)
      .background(AtlasPalette.paperInset).environment(\.colorScheme, scheme)
      let host = NSHostingView(rootView: view)
      let window = makeWindow(host, width: 712, height: 216)
      window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
      defer { window.contentView = nil; window.close() }
      try await Task.sleep(for: .milliseconds(250))
      host.layoutSubtreeIfNeeded()
      let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      #expect(bitmap.pixelsWide >= 712 && bitmap.pixelsHigh >= 216)
      try png.write(to: directory.appendingPathComponent("copy-cards-\(variant).png"), options: .atomic)
    }
  }

  private func previewCard(title: String, markdown: String, badge: BoardTag? = nil) -> some View {
    var meta = BoardPlacement(presentation: .compactNode)
    meta.role = .outline
    if let badge { meta.tags = [badge] }
    return BoardPaperCard(card: .init(title: title, body: markdown, ocr: nil), meta: meta,
      mineral: AtlasPalette.regionStyle(for: "onboarding"), level: .leaf, lifted: true, selected: false,
      image: nil, diagram: nil, outlineAction: nil, openSource: nil, foldedCount: 0, toggleFold: nil)
      .frame(width: 320, height: badge == nil ? 148 : 92)
  }

  private func makeWindow(_ host: NSView, width: CGFloat, height: CGFloat) -> NSWindow {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    return window
  }
}
