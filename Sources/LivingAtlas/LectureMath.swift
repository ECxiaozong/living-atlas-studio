import AtlasCore
import SwiftUI
import WebKit

/// Uses the same offline, untrusted Markdown and KaTeX → MathML pipeline as an answer.
struct LectureMath: NSViewRepresentable {
  let markdown: String
  let size: CGFloat
  var ink: String? = nil
  var darkCurtain = false
  var checked: [String: Bool] = [:]
  var toggle: ((String, Bool) -> Void)? = nil
  var stepIDs: [Int] = []
  var page = ""
  var offsets: Offsets?
  var isSolution = false
  var sections: [LectureSection] = []
  var scrollTarget: (id: String, nonce: UUID)?
  var onSectionScroll: ((String) -> Void)?
  var placeDiagram: ((LectureInlineDiagram, Int) -> Bool)?

  // Scrolling should not invalidate the SwiftUI hierarchy or replay a jump after remounting.
  final class Offsets {
    var values: [String: Double] = [:]
    var lastJump: UUID?
  }

  private static func normalizeInlineDisplayMath(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4
      && !trimmed.dropFirst(2).dropLast(2).contains("$$") {
      return text
    }
    var result = ""
    var rest = text[...]
    while let open = rest.range(of: "$$") {
      result += rest[..<open.lowerBound]
      let afterOpen = rest[open.upperBound...]
      if let close = afterOpen.range(of: "$$") {
        let inner = afterOpen[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
        result += "$\\displaystyle " + inner + "$"
        rest = afterOpen[close.upperBound...]
      } else {
        result += rest[open.lowerBound...]
        return result
      }
    }
    result += rest
    return result
  }

  private static func step(_ item: Substring) -> Bool? {
    guard let match = item.firstMatch(of: #/^(?:[-*+]|[0-9]+[.)])\s+\[([ xX])\]\s/#) else { return nil }
    return match.1 != " "
  }

  static func steps(_ source: String) -> [Bool] {
    var fenced = false
    return source.components(separatedBy: .newlines).compactMap { line in
      let item = line.drop(while: { $0.isWhitespace || $0 == ">" })
      if item.hasPrefix("```") || item.hasPrefix("~~~") { fenced.toggle(); return nil }
      return fenced ? nil : step(item)
    }
  }

  struct Page {
    let text: String
    let ids: [Int]
  }

  /// Display only. Checkbox numbers always refer to the original, unsplit tour note.
  struct Pages {
    let lesson: Page
    let solution: Page?
    let sections: [LectureSection]

    init(_ source: String) {
      var lines = [[String](), [String]()], ids = [[Int](), [Int]()]
      var side = 0, index = 0
      var fence: String?
      for line in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
        let item = line.drop(while: { $0.isWhitespace || $0 == ">" })
        if let marker = fence {
          if item.hasPrefix(marker) { fence = nil }
        } else if item.hasPrefix("```") || item.hasPrefix("~~~") {
          fence = String(item.prefix(3))
        } else {
          if let heading = LectureMath.heading(line) {
            let newSide = LectureMath.solutionHeadings.contains(heading) ? 1 : 0
            if newSide != side { lines[newSide].append("") }
            side = newSide
          }
          if LectureMath.step(item) != nil {
            ids[side].append(index)
            index += 1
          }
        }
        lines[side].append(line)
      }
      let text = lines.map { $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
      if text.contains("") {
        lesson = Page(text: source, ids: [])
        solution = nil
        sections = []
      } else {
        sections = LectureNavigationEngine.sections(in: text[1])
        lesson = Page(text: text[0], ids: ids[0])
        solution = Page(text: text[1], ids: ids[1])
      }
    }
  }

  private static let solutionHeadings = ["答案解析", "详细解析", "解析", "Solution"]

  private static func heading(_ line: String) -> String? {
    let item = line.trimmingCharacters(in: .whitespaces)
    guard item.hasPrefix("【") || item.hasPrefix("**") || item.hasPrefix("#") else { return nil }
    let name = item.drop(while: { $0 == "#" || $0 == "*" || $0.isWhitespace })
    let labels = solutionHeadings + ["Teach", "讲授", "讲稿", "标准得数", "解题思路", "板书设计", "破题提问", "讲课话术", "易错坑点"]
    return labels.first { name.hasPrefix("【\($0)】") || name == $0 || name == $0 + "**" }
  }

  static func lessonText(_ source: String) -> String {
    guard source.contains("<!--") || source.contains("{#") else { return source }
    var fenced = false
    return source.components(separatedBy: "\n").map { line in
      let item = line.drop(while: { $0 == ">" || $0.isWhitespace })
      if item.hasPrefix("```") || item.hasPrefix("~~~") { fenced.toggle() }
      guard !fenced, item.hasPrefix("#") || step(item) != nil else { return line }
      return LectureNavigationEngine.anchor(in: line).text
    }.joined(separator: "\n")
  }

  // Promote standalone labels before Markdown merges adjacent lines into a paragraph.
  static func solutionText(_ source: String, sections: [LectureSection], markSections: Bool = false) -> String {
    var lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    for section in sections where lines.indices.contains(section.lineIndex) {
      let line = LectureNavigationEngine.anchor(in: lines[section.lineIndex]).text.trimmingCharacters(in: .whitespaces)
      let item = line.drop(while: { $0 == ">" || $0.isWhitespace })
      let title = item.replacing(#/^#{2,3}\s+/#, with: "").replacing(#/\s+#+$/#, with: "")
      let marker = section.kind == .primary ? "## " : "### "
      // A temporary prefix distinguishes navigable headings from Markdown setext headings.
      let prefix = markSections ? "\u{2063}\(section.id) " : ""
      lines[section.lineIndex] = String(line[..<item.startIndex]) + marker + prefix + title
    }
    var fence: String?
    for i in lines.indices {
      let item = lines[i].drop(while: { $0.isWhitespace || $0 == ">" })
      if let marker = fence {
        if item.hasPrefix(marker) { fence = nil }
        continue
      }
      if item.hasPrefix("```") || item.hasPrefix("~~~") {
        fence = String(item.prefix(while: { $0 == item.first }))
        continue
      }
      if let match = item.firstMatch(of: #/^(?:[-*+]|\d+[.)])\s+(\[[ xX]\]\s+)/#) {
        lines[i].removeSubrange(match.1.startIndex..<match.1.endIndex)
      }
    }
    return lines.joined(separator: "\n")
  }

  static func extractDiagrams(_ markdown: String) -> (markdown: String, diagrams: [LectureInlineDiagram.ParsedBlock]) {
    LectureInlineDiagram.extract(from: markdown, invalidNotice: AtlasL10n.Lecture.diagramInvalid)
  }

  static func teachingCards(_ source: String) -> String {
    let normalized = source.components(separatedBy: "\n").map(normalizeInlineDisplayMath).joined(separator: "\n")
    let headings = [("【破题提问】", "question"), ("【标准得数】", "tip"), ("【易错坑点】", "warning")]
    var output: [String] = []
    var activeBox = false
    for line in normalized.components(separatedBy: "\n") {
      if let (label, kind) = headings.first(where: { line.trimmingCharacters(in: .whitespaces).hasPrefix($0.0) }) {
        if activeBox { output.append("") }
        activeBox = true
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let rest = trimmed.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
        output.append("> [!\(kind)] \(label)")
        if !rest.isEmpty { output.append("> " + rest) }
      } else if activeBox, heading(line) != nil || line.hasPrefix("##") {
        activeBox = false
        output.append("")
        output.append(line)
      } else if activeBox {
        output.append(line.isEmpty ? ">" : "> " + line)
      } else {
        output.append(line)
      }
    }
    return output.joined(separator: "\n")
  }

  static func keyValue(_ note: String) -> String? {
    let lines = note.components(separatedBy: "\n")
    for (idx, line) in lines.enumerated() {
      for label in ["【标准得数】", "> [!tip]"] where line.trimmingCharacters(in: .whitespaces).hasPrefix(label) {
        let value = line.trimmingCharacters(in: .whitespaces).dropFirst(label.count).trimmingCharacters(in: .whitespaces)
        if !value.isEmpty { return value }
        if idx + 1 < lines.count {
          let next = lines[idx + 1].trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "- [ ] ", with: "").replacingOccurrences(of: "- [x] ", with: "")
          if !next.isEmpty { return next }
        }
      }
    }
    return nil
  }

  @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    var content: LectureMath
    // Scroll positions and action closures can change without changing the DOM.
    private struct Document: Equatable {
      let markdown: String
      let size: CGFloat
      let ink: String?
      let darkCurtain: Bool
      let interactive: Bool
      let isSolution: Bool
      let canPlace: Bool
      let stepIDs: [Int]
      let page: String
    }
    private var rendered: (document: Document, checked: [String: Bool])?
    var ready = false
    init(_ value: LectureMath) { content = value }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      rendered = nil
      ready = true
      render(webView)
    }
    private var revision = UUID().uuidString
    private var diagrams: [LectureInlineDiagram.ParsedBlock] = []
    private var lastJump: UUID?
    private var escapeMonitor: Any?

    func stopMonitoringZoom() {
      if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
      escapeMonitor = nil
    }

    // Drawing retains keyboard focus while the nonactivating panel is open.
    private func monitorZoom(in web: WKWebView) {
      stopMonitoringZoom()
      escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak web, weak drawingWindow = NSApp.keyWindow] event in
        guard event.keyCode == 53, let web, web.window?.isVisible == true,
          event.window === drawingWindow || event.window === web.window else { return event }
        web.callAsyncJavaScript("window.closeLectureZoom?.()", arguments: [:], in: nil, in: .defaultClient) { _ in }
        return nil
      }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
      var accepted = false
      defer { replyHandler(accepted, nil) }
      guard message.frameInfo.isMainFrame, let values = message.body as? [String: Any],
        values["revision"] as? String == revision else { return }
      if let y = values["offset"] as? Double, y.isFinite {
        content.offsets?.values[content.page] = max(0, y)
        if content.isSolution, let id = values["section"] as? String {
          content.onSectionScroll?(id)
        }
      } else if let open = values["zoom"] as? Bool, let web = message.webView {
        if open { monitorZoom(in: web) } else { stopMonitoringZoom() }
      } else if values["type"] as? String == "placeDiagram", let index = values["index"] as? Int,
        let step = values["step"] as? Int, diagrams.indices.contains(index) {
        let diagram = diagrams[index].diagram
        guard (0..<max(1, diagram.steps?.count ?? 0)).contains(step) else { return }
        accepted = content.placeDiagram?(diagram, step) == true
      } else if !content.isSolution, let id = values["id"] as? String, let value = values["checked"] as? Bool {
        content.toggle?(id, value)
      }
    }
    enum Update { case document, checks }

    func takeUpdate() -> Update? {
      guard ready else { return nil }
      let document = Document(markdown: content.markdown, size: content.size, ink: content.ink,
        darkCurtain: content.darkCurtain, interactive: !content.isSolution && content.toggle != nil,
        isSolution: content.isSolution, canPlace: content.placeDiagram != nil, stepIDs: content.stepIDs, page: content.page)
      if rendered?.document == document {
        guard rendered?.checked != content.checked else { return nil }
        rendered?.checked = content.checked
        return .checks
      }
      rendered = (document, content.checked)
      return .document
    }

    func render(_ web: WKWebView) {
      let update = takeUpdate()
      guard ready else { return }
      let request = content.scrollTarget
      let jump = request.flatMap { $0.nonce == (content.offsets?.lastJump ?? lastJump) ? nil : $0.id }
      if jump != nil {
        lastJump = request?.nonce
        content.offsets?.lastJump = lastJump
      }
      guard update != nil || jump != nil else { return }
      if update != .document, let jump {
        web.callAsyncJavaScript("window.lectureJump(id, true)", arguments: ["id": jump], in: nil, in: .defaultClient) { _ in }
      }
      if update == .checks {
        web.callAsyncJavaScript("""
          document.querySelectorAll('#answer input[type=checkbox]').forEach((input, i) => {
            input.checked = saved[input.dataset.step ?? String(i)] ?? input.defaultChecked;
          });
          """, arguments: ["saved": content.checked], in: nil, in: .defaultClient) { _ in }
        return
      }
      guard update == .document else { return }
      stopMonitoringZoom()
      revision = UUID().uuidString
      let sections = content.isSolution && content.sections.isEmpty
        ? LectureNavigationEngine.sections(in: content.markdown) : content.sections
      let markdown = content.isSolution
        ? LectureMath.solutionText(content.markdown, sections: sections, markSections: true)
        : LectureMath.lessonText(content.markdown)
      let parsed = LectureMath.extractDiagrams(markdown)
      diagrams = parsed.diagrams
      let source = content.darkCurtain && !content.page.isEmpty ? LectureMath.teachingCards(parsed.markdown) : parsed.markdown
      let cards: [[String: Any]] = diagrams.map { block in
        let diagram = block.diagram
        let labels = diagram.steps?.map(\.label) ?? []
        let size = LectureInlineDiagram.previewSize
        let svgs = (0..<max(1, labels.count)).map {
          diagram.renderSVG(step: $0, dark: content.darkCurtain, width: size.width, height: size.height)
        }
        return ["marker": block.marker, "title": diagram.title ?? "", "caption": diagram.caption ?? "",
                "labels": labels, "svgs": svgs]
      }
      web.callAsyncJavaScript(#"""
        document.body.style.fontSize = size + 'px';
        if(!document.getElementById('lecture-math-fit')) {
          const fit = document.createElement('style');
          fit.id = 'lecture-math-fit';
          fit.textContent = `
            p, li, blockquote { overflow-wrap: anywhere; }
            .math-inline math { max-width: 100%; overflow-x: auto; }
            .math-block math { width: max-content; }
            /* WebKit centers MathML cells despite KaTeX's columnalign on aligned tables. */
            mtable[columnalign^="right left"] > mtr > mtd:nth-child(odd) { text-align: right; }
            mtable[columnalign^="right left"] > mtr > mtd:nth-child(even) { text-align: left; }
          `;
          document.head.appendChild(fit);
        }
        let stealth = document.getElementById('lecture-stealth-curtain');
        if (dark) {
          if (!stealth) {
            stealth = document.createElement('style');
            stealth.id = 'lecture-stealth-curtain';
            stealth.textContent = `
              :root, html, body { background: transparent !important; color: #EDF1F5 !important; --atlas-ink: #EDF1F5 !important; }
              body { margin: 0 !important; padding: 2px 5px !important; }
              #answer { background: transparent !important; }
              #answer math { color: #fff !important; }
              #answer, #answer li, #answer .callout p { color: #EDF1F5 !important; }
              #answer p { color: #EDF1F5; line-height: 1.72; margin: 0.55em 0; }
              #answer h2 { font-size: 1.35em !important; font-weight: 700; margin: 1.35em 0 0.55em !important;
                padding-top: 0.25em; color: #FFFFFF !important; border-bottom: 1px solid rgba(255,255,255,0.10); padding-bottom: 0.2em; }
              #answer h3 { font-size: 1.18em !important; font-weight: 650; margin: 1.05em 0 0.45em !important; color: #F1F5F9 !important; }
              #answer [data-section-id] { scroll-margin-top: 6px; }
              #answer .table-wrap { cursor: zoom-in; background: transparent; border-color: rgba(255,255,255,.14); }
              #answer table { width: 100% !important; max-width: 100% !important; table-layout: auto !important;
                border-collapse: collapse !important; margin: 12px 0 !important; font-size: 0.92em !important; }
              #answer th, #answer td { min-width: 0 !important; padding: 5px 6px !important; text-align: center;
                border-bottom: 1px solid rgba(255,255,255,0.14) !important; vertical-align: middle; }
              #answer th { background: rgba(255,255,255,.07); color: white; }
              #answer th:nth-child(3), #answer td:nth-child(3) { min-width: 0 !important; }
              #answer th:first-child, #answer td:first-child { text-align: left; white-space: nowrap; }
              #answer table math { max-width: none; overflow: visible; }
              #answer .math-inline { padding: 0 0.12em; }
              #answer .lecture-math-end { display: inline-flex; align-items: baseline; max-width: 100%;
                vertical-align: baseline; white-space: nowrap; }
              #answer .lecture-math-end > .math-inline { min-width: 0; }
              #answer .math-block { margin: 0.85em 0; cursor: zoom-in; border-radius: 8px; padding: .18em 0; }
              #answer .math-block:has(+ .math-block), #answer .math-block + .math-block { margin: 0.45em 0; }
              #answer .math-block.boxed { background: rgba(52,211,153,.1); padding: .6em 0; margin: .85em 0; }
              #answer .math-scrollable { overflow-x: auto; box-shadow: inset -10px 0 10px -10px #6ee7b7aa; }
              #answer .math-lines mtd { text-align: left; }
              #answer .math-block:hover, #answer .table-wrap:hover, .lecture-plot:hover { box-shadow: inset 0 0 0 1px rgba(110,231,183,.45); }
              .lecture-diagram { margin: .85em 0; padding: 10px; border: 1px solid #ffffff26; border-radius: 12px;
                background: rgba(9,18,29,.48); color: #F1F5F9; }
              .lecture-plot { width: 100%; cursor: zoom-in; border-radius: 8px; }
              .lecture-plot svg { display: block; width: 100%; height: auto; }
              .lecture-diagram small { color: #cbd5e1; display: block; }
              .lecture-actions { display: flex; flex-wrap: wrap; align-items: center; gap: 5px; margin-top: 6px; }
              .lecture-actions button, #lecture-zoom-overlay button { background: #ffffff14; border: 1px solid #ffffff29;
                border-radius: 8px; color: #fff; padding: 4px 8px; font: 12px system-ui; cursor: pointer; }
              .lecture-actions button:hover, .lecture-actions button[aria-pressed=true] { background: #34d39938; }
              .lecture-actions .lecture-place { margin-left: auto; color: #86efcc; }
              #lecture-zoom-overlay { position: fixed; inset: 10px; z-index: 9999; overflow: auto; overscroll-behavior: contain;
                display: flex; flex-direction: column; background: rgba(5,12,20,.62); border-radius: 14px; }
              .lecture-zoom-card { margin: auto 6px; padding: 12px; border-radius: 12px; border: 1px solid #ffffff30;
                background: rgba(16,25,38,.94); -webkit-backdrop-filter: blur(14px); color: #fff; }
              #lecture-zoom-overlay button { display: block; margin-left: auto; font-size: 18px; }
              .lecture-context { font-size: .85em; opacity: .66; max-height: 5.2em; overflow: hidden; pointer-events: none; }
              .lecture-focus { font-size: 1.45em; margin: .65em 0; max-height: 62vh; overflow: auto; }
              .lecture-focus .table-wrap { background: transparent; border-color: #ffffff30; overflow: visible; }
              .lecture-focus table { width: max-content; min-width: 100%; font-size: .88em; }
              .lecture-focus th, .lecture-focus td { min-width: 0; text-align: center; color: white; border-color: #ffffff30; }
              .lecture-focus th { background: #ffffff12; }
              .lecture-focus table math { max-width: none; overflow: visible; }
              .lecture-focus .lecture-plot { width: 145%; cursor: default; }
              #answer strong, #answer b { color: #FFFFFF !important; }
              #answer code { background: rgba(255,255,255,0.10) !important; color: #F1F5F9 !important; border-radius: 4px; padding: 1px 5px; }
              blockquote, .callout {
                background: rgba(255,255,255,0.06);
                border: 1px solid rgba(255,255,255,0.12);
                border-radius: 10px;
                padding: 10px 12px;
                margin: 10px 0;
                color: #EDF1F5;
              }
              .callout-tip { --accent: #5EEAD4; }
              .callout-question { --accent: #E6C27A; }
              .callout-warning { --accent: #F59E8B; }
              .callout-title {
                display: inline-block; color: var(--accent); font-size: .86em; font-weight: 600;
                padding: 2px 7px; border-radius: 6px; line-height: 1.5;
                background: color-mix(in srgb, currentColor 10%, transparent);
              }
              #answer .callout > p:last-child { margin-bottom: 0; }
              #answer input[type=checkbox] {
                -webkit-appearance: none; appearance: none; box-sizing: border-box;
                width: 16px; height: 16px; margin: 0; vertical-align: middle;
                border: 1.5px solid rgba(255,255,255,0.38); border-radius: 50%;
                background: transparent; cursor: pointer;
              }
              #answer input[type=checkbox]:checked { border-color: #5EEAD4; background: #5EEAD4; }
              .lecture-tick {
                width: 16px; height: 16px; margin: 0 .48em 0 -16px; vertical-align: middle;
                pointer-events: none; visibility: hidden;
              }
              input:checked + .lecture-tick { visibility: visible; }
              #answer li:has(> input:checked), #answer li > p:has(> input:checked) { color: #BDC7CF !important; }
              ::-webkit-scrollbar { width: 5px; height: 5px; }
              ::-webkit-scrollbar-thumb { background: rgba(255,255,255,0.18); border-radius: 4px; }
              ::-webkit-scrollbar-track { background: transparent; }
            `;
            document.head.appendChild(stealth);
          }
        } else if (stealth) {
          stealth.remove();
        }
        if(ink) {
          document.body.style.setProperty('--atlas-ink', ink);
          document.body.style.margin = '0';
          document.documentElement.style.scrollbarGutter = 'auto';
        }
        window.renderLecture({source, page, offset, revision, ink, dark, saved, interactive, stepIDs,
          sectionIDs, jump, cards, canPlace, labels});
        """#, arguments: ["page": content.page, "offset": content.offsets?.values[content.page] ?? 0,
          "stepIDs": content.stepIDs, "size": content.size, "ink": content.ink ?? "", "dark": content.darkCurtain,
          "saved": content.checked, "interactive": !content.isSolution && content.toggle != nil, "source": source,
          "revision": revision, "sectionIDs": sections.map(\.id), "jump": jump ?? "",
          "cards": cards, "canPlace": content.placeDiagram != nil,
          "labels": ["place": AtlasL10n.Lecture.placeDiagram, "placed": AtlasL10n.LectureAI.placed,
            "noSpace": AtlasL10n.LectureAI.noSpace, "zoom": AtlasL10n.Lecture.zoom, "close": AtlasL10n.Lecture.closeZoom]
        ], in: nil, in: .defaultClient) { _ in }
    }
  }

  private static let reader = #"""
    (() => {
      const root = document.getElementById('answer');
      const offsets = new Map();
      let page, revision, overlay, savedScrollY;
      // The answer renderer defers DOM changes during selection. Defer our decorations with them.
      let selecting = false, pending;
      root.addEventListener('pointerdown', () => { selecting = true; });
      function release() {
        selecting = false;
        if (pending) {
          const options = pending;
          pending = null;
          window.renderLecture(options);
        }
      }
      for (const type of ['pointerup', 'pointercancel', 'blur']) window.addEventListener(type, release);
      const post = body => window.webkit.messageHandlers.progress.postMessage({...body, revision});
      window.addEventListener('scroll', () => {
        if (!page || overlay) return;
        let section;
        for (const h of root.querySelectorAll('[data-section-id]')) {
          if (h.getBoundingClientRect().top > 12 && section) break;
          section = h.dataset.sectionId;
        }
        post({offset: window.scrollY, section: section ?? null});
      }, {passive: true});

      function element(tag, className, text) {
        const node = document.createElement(tag);
        node.className = className;
        if (text) node.textContent = text;
        return node;
      }

      window.closeLectureZoom = () => {
        if (!overlay) return;
        overlay.remove();
        overlay = null;
        document.documentElement.style.overflowY = '';
        window.scrollTo(0, savedScrollY);
        post({zoom: false});
      };
      document.addEventListener('keydown', event => {
        if (overlay && event.key === 'Escape') {
          event.preventDefault();
          window.closeLectureZoom();
        }
      });
      document.addEventListener('click', event => {
        if (overlay && !event.target.closest('.lecture-zoom-card')) {
          event.preventDefault();
          event.stopPropagation();
          window.closeLectureZoom();
        }
      }, true);

      function zoomable(node, labels) {
        node.setAttribute('role', 'button');
        node.setAttribute('aria-label', labels.zoom);
        node.tabIndex = 0;
        node.onkeydown = event => {
          if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); node.click(); }
        };
        node.onclick = () => {
          if (overlay || !getSelection().isCollapsed) return;
          savedScrollY = window.scrollY;
          overlay = element('div', '');
          overlay.id = 'lecture-zoom-overlay';
          overlay.setAttribute('role', 'dialog');
          overlay.setAttribute('aria-label', labels.zoom);
          const card = element('div', 'lecture-zoom-card');
          const close = element('button', '', '×');
          close.setAttribute('aria-label', labels.close);
          close.onclick = window.closeLectureZoom;
          card.append(close);
          const context = sibling => {
            if (!sibling || sibling.matches('.lecture-diagram, .code-block')) return;
            const copy = sibling.cloneNode(true);
            copy.classList.add('lecture-context');
            copy.inert = true;
            card.append(copy);
          };
          context(node.previousElementSibling);
          const focus = element('div', 'lecture-focus');
          const clone = node.cloneNode(true);
          if (node.matches('.table-wrap')) clone.querySelector('table').style.zoom = '1';
          if (node.matches('.math-block')) {
            const math = clone.querySelector('math');
            const original = originalRows.get(node.querySelector('math'));
            if (original) math.querySelector('.math-lines').replaceWith(original.cloneNode(true));
            if (math) math.style.fontSize = '';
            clone.classList.remove('math-scrollable');
          }
          clone.removeAttribute('role');
          clone.removeAttribute('tabindex');
          focus.append(clone);
          card.append(focus);
          context(node.nextElementSibling);
          overlay.append(card);
          document.documentElement.style.overflowY = 'hidden';
          document.body.append(overlay);
          if (node.matches('.lecture-plot')) focus.scrollLeft = (focus.scrollWidth - focus.clientWidth) / 2;
          post({zoom: true});
        };
      }

      window.lectureJump = (id, smooth) => {
        const heading = Array.from(root.querySelectorAll('[data-section-id]')).find(h => h.dataset.sectionId === id);
        if (!heading) return;
        window.closeLectureZoom();
        heading.scrollIntoView({block:'start', behavior: smooth && !matchMedia('(prefers-reduced-motion: reduce)').matches ? 'smooth' : 'auto'});
        heading.animate([{backgroundColor:'rgba(52,211,153,.32)'}, {backgroundColor:'transparent'}], 1200);
      };

      function installCards(cards, labels, canPlace, dark) {
        const markers = new Map(cards.map((card, index) => [card.marker, index]));
        for (const block of root.querySelectorAll('p, .lecture-diagram')) {
          const index = markers.get(block.dataset.marker ?? block.textContent.trim());
          if (index === undefined) {
            if (block.dataset.marker) block.replaceWith(element('p', '', block.dataset.marker));
            continue;
          }
          const data = cards[index];
          const card = element('section', 'lecture-diagram');
          card.dataset.marker = data.marker;
          if (data.title) card.append(element('strong', '', data.title));
          const plot = element('div', 'lecture-plot');
          card.append(plot);
          if (dark) zoomable(plot, labels);
          if (data.caption) card.append(element('small', '', data.caption));
          const actions = element('div', 'lecture-actions');
          let step;
          function show(i) {
            step = i;
            card.dataset.step = String(i);
            // Only the validated, locally generated SVG is parsed. All other strings use textContent.
            const svg = new DOMParser().parseFromString(data.svgs[i], 'image/svg+xml').documentElement;
            plot.replaceChildren(document.importNode(svg, true));
            actions.querySelectorAll('.lecture-step').forEach((button, j) => button.setAttribute('aria-pressed', String(i === j)));
          }
          if (data.labels.length > 1) data.labels.forEach((label, i) => {
            const button = element('button', 'lecture-step', (i + 1) + ' ' + label);
            button.onclick = () => show(i);
            actions.append(button);
          });
          if (canPlace) {
            const button = element('button', 'lecture-place', labels.place);
            button.onclick = async () => {
              button.disabled = true;
              const placed = await post({type:'placeDiagram', index, step});
              button.textContent = placed ? labels.placed : labels.noSpace;
              setTimeout(() => { button.textContent = labels.place; button.disabled = false; }, placed ? 1200 : 3000);
            };
            actions.append(button);
          }
          if (actions.childElementCount) card.append(actions);
          show(Math.min(Number(block.dataset.step ?? 0), data.svgs.length - 1));
          block.replaceWith(card);
        }
      }

      // Unchanged Markdown blocks can retain their DOM nodes across a hot reload.
      function installChecks(stepIDs, saved, dark) {
        let index = 0;
        for (const item of root.querySelectorAll('li')) {
          const first = (item.querySelector(':scope > p') || item).firstChild;
          let check = first?.matches?.('input[data-step]') ? first : null;
          if (!check) {
            if (!first || first.nodeType !== 3 || !/^\[[ xX]\]\s/.test(first.data)) continue;
            check = document.createElement('input');
            check.type = 'checkbox';
            check.defaultChecked = first.data[1] !== ' ';
            if (!dark) check.style.cssText = 'width:.9em;height:.9em;font:inherit;cursor:pointer;margin-right:.48em;accent-color:#247A4B';
            first.data = first.data.slice(4);
            first.before(check);
            item.style.listStyle = 'none';
          }
          // An inline SVG keeps the offline document's default-src 'none' policy intact.
          if (dark && !check.nextElementSibling?.matches('.lecture-tick')) {
            const ns = 'http://www.w3.org/2000/svg';
            const tick = document.createElementNS(ns, 'svg');
            tick.setAttribute('class', 'lecture-tick');
            tick.setAttribute('viewBox', '0 0 16 16');
            tick.setAttribute('aria-hidden', 'true');
            const path = document.createElementNS(ns, 'path');
            path.setAttribute('d', 'M4 8l2.6 2.6L12 5.2');
            path.setAttribute('fill', 'none');
            path.setAttribute('stroke', '#13202B');
            path.setAttribute('stroke-width', '1.8');
            path.setAttribute('stroke-linecap', 'round');
            path.setAttribute('stroke-linejoin', 'round');
            tick.append(path);
            check.after(tick);
          }
          const id = String(stepIDs[index] ?? index);
          index++;
          check.dataset.step = id;
          check.checked = saved[id] ?? check.defaultChecked;
          check.onchange = () => post({id, checked:check.checked});
        }
      }

      // WebKit can break between an atomic MathML box and its closing punctuation.
      // Move only the punctuation with the formula, leaving following prose free to wrap.
      function attachMathPunctuation() {
        for (const math of root.querySelectorAll('.math-inline')) {
          if (math.closest('.lecture-math-end, .math-block, pre, code')) continue;
          const next = math.nextSibling;
          const match = next?.nodeValue?.match(/^[，。！？、；：）】》」』”’％…,.!?;:]+/u);
          if (!match || next.nodeType !== Node.TEXT_NODE) continue;
          const pair = element('span', 'lecture-math-end');
          math.before(pair);
          pair.append(math, match[0]);
          next.deleteData(0, match[0].length);
        }
      }

      // Native MathML has a minimum intrinsic width. Shrink only tables that still overflow.
      function fitTables() {
        for (const table of root.querySelectorAll('.table-wrap table')) {
          const wrap = table.parentElement;
          const available = wrap.clientWidth;
          if (!available) continue;
          table.style.zoom = '';
          const width = Math.max(table.scrollWidth, table.getBoundingClientRect().width);
          if (width > available) table.style.zoom = String((available - 1) / width);
        }
      }
      // Keep the original KaTeX row intact for enlargement and wider windows.
      const originalRows = new WeakMap();
      const operators = new Set(['=', '≤', '≥', '<', '>', '≠', '≈', '⟺', '⇒', '+', '−', '-']);
      function breakMathRow(math, available) {
        const row = math.querySelector('semantics')?.firstElementChild ?? math.firstElementChild;
        if (row?.localName !== 'mrow' || row.querySelector('mtable')) return false;
        const parts = Array.from(row.children);
        const boundaries = [0];
        let depth = 0;
        for (let i = 0; i < parts.length; i++) {
          const part = parts[i];
          if (part.localName !== 'mo') continue;
          const op = part.textContent.trim();
          if (['(', '[', '{', '⟨'].includes(op)) depth++;
          else if ([')', ']', '}', '⟩'].includes(op)) depth--;
          else if (!depth && i && i + 1 < parts.length && operators.has(op) &&
                   !operators.has(parts[i - 1].textContent.trim())) boundaries.push(i);
          if (depth < 0) return false;
        }
        if (depth || boundaries.length === 1) return false;
        boundaries.push(parts.length);
        // Measure complete terms while they are still in their original layout.
        const boxes = parts.map(p => p.getBoundingClientRect());
        const make = name => document.createElementNS(math.namespaceURI, name);
        const table = make('mtable');
        table.setAttribute('class', 'math-lines');
        table.setAttribute('columnalign', 'left');
        table.setAttribute('displaystyle', 'true');
        for (let i = 0; i < boundaries.length - 1;) {
          const start = boundaries[i++];
          while (i + 1 < boundaries.length &&
                 boxes[boundaries[i + 1] - 1].right - boxes[start].left <= available - 10) i++;
          const tr = make('mtr'), td = make('mtd'), line = make('mrow');
          for (let j = start; j < boundaries[i]; j++) line.append(parts[j].cloneNode(true));
          td.append(line);
          tr.append(td);
          table.append(tr);
        }
        if (table.children.length < 2) return false;
        row.replaceWith(table);
        originalRows.set(math, row);
        return true;
      }

      function fitMathBlocks() {
        for (const block of root.querySelectorAll('.math-block')) {
          const math = block.querySelector('math');
          if (!math) continue;
          const original = originalRows.get(math);
          if (original) {
            math.querySelector('.math-lines').replaceWith(original);
            originalRows.delete(math);
          }
          block.classList.remove('math-scrollable');
          math.style.fontSize = '';
          const available = block.clientWidth;
          const width = () => Math.max(math.scrollWidth, math.getBoundingClientRect().width);
          const natural = width();
          if (!available || natural <= available) continue;
          // Unlike CSS zoom, local font sizing also changes WebKit's scrollWidth.
          const fit = () => {
            let measured = width();
            if (measured <= available) return true;
            if (available / measured < .8) return false;
            const base = parseFloat(getComputedStyle(math).fontSize);
            let scale = 1;
            for (let i = 0; i < 3 && measured > available && scale > .8; i++) {
              scale = Math.max(.8, scale * (available - 2) / measured);
              math.style.fontSize = base * scale + 'px';
              measured = width();
            }
            return measured <= available;
          };
          if (fit()) continue;
          math.style.fontSize = '';
          if (breakMathRow(math, available) && fit()) continue;
          block.classList.add('math-scrollable');
        }
      }

      function fitContent() {
        fitTables();
        fitMathBlocks();
      }

      window.renderLecture = options => {
        if (selecting) { pending = options; return; }
        const {source, offset, ink, dark, saved, interactive, stepIDs, sectionIDs, jump, cards, canPlace, labels} = options;
        window.closeLectureZoom();
        const y = window.scrollY;
        if (page) offsets.set(page, y);
        page = options.page;
        revision = options.revision;
        window.renderAnswer(source, false, !!ink);
        if (interactive) installChecks(stepIDs, saved, dark);
        // Unchanged Markdown blocks may already have their prefix removed on a hot reload.
        for (const heading of root.querySelectorAll('h2,h3')) {
          const node = heading.firstChild;
          const marker = node?.nodeValue?.match(/^\u2063(sec-\d+) /);
          if (!marker || !sectionIDs.includes(marker[1])) continue;
          heading.dataset.sectionId = marker[1];
          node.deleteData(0, marker[0].length);
        }
        if (cards.length || root.querySelector('.lecture-diagram')) installCards(cards, labels, canPlace, dark);
        if (dark) {
          attachMathPunctuation();
          root.querySelectorAll('.math-block').forEach(node => {
            node.classList.toggle('boxed', !!node.querySelector('annotation')?.textContent.includes('\\boxed'));
            zoomable(node, labels);
          });
          root.querySelectorAll('.table-wrap').forEach(node => zoomable(node, labels));
          fitContent();
          window.onresize = fitContent;
          document.fonts.ready.then(fitContent);
        }
        if (page) window.scrollTo(0, offsets.get(page) ?? offset);
        if (jump) window.lectureJump(jump, false);
      };
    })();
    """#

  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.userContentController.addUserScript(WKUserScript(source: AnswerMarkdown.install,
      injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
    config.userContentController.addUserScript(WKUserScript(source: Self.reader,
      injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
    config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .defaultClient, name: "progress")
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = context.coordinator
    web.setValue(false, forKey: "drawsBackground")
    web.loadHTMLString(AnswerMarkdown.document, baseURL: nil)
    return web
  }
  static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
    coordinator.stopMonitoringZoom()
    web.configuration.userContentController.removeScriptMessageHandler(forName: "progress", contentWorld: .defaultClient)
  }

  func updateNSView(_ web: WKWebView, context: Context) {
    var next = self
    if let ink, BlackboardPaper.isCharcoal(ink), context.environment.colorScheme == .dark { next.ink = BlackboardSettings.paper }
    context.coordinator.content = next
    context.coordinator.render(web)
  }
}

/// Independent arithmetic check for the two transcribed expressions. Accept
/// only small integer polynomials in x. Never execute model output.
struct LecturePolynomial {
  typealias Terms = [Int]
  private var text: ArraySlice<Character>
  private enum Unsupported: Error { case expression }

  static func verify(_ reply: String) -> Bool? {
    guard let read = reply.range(of: "读到"), let result = reply.range(of: "结果"),
      read.upperBound < result.lowerBound else { return nil }
    func formula(_ part: Substring) -> Terms? {
      let parts = part.split(separator: "$", omittingEmptySubsequences: false)
      guard parts.count >= 3 else { return nil }
      let raw = parts[1].replacingOccurrences(of: "\\left", with: "")
        .replacingOccurrences(of: "\\right", with: "").replacingOccurrences(of: "\\cdot", with: "*")
        .replacingOccurrences(of: "\\times", with: "*").replacingOccurrences(of: "−", with: "-")
        .replacingOccurrences(of: "²", with: "^2")
      guard raw.count <= 160 else { return nil }
      var parser = Self(text: Array(raw.filter { !$0.isWhitespace })[...])
      guard let value = try? parser.sum(), parser.text.isEmpty else { return nil }
      return value
    }
    guard let a = formula(reply[read.upperBound..<result.lowerBound]),
      let b = formula(reply[result.upperBound...]) else { return nil }
    return a == b
  }

  private mutating func take(_ c: Character) -> Bool {
    guard text.first == c else { return false }
    text.removeFirst()
    return true
  }

  private mutating func number() throws -> Int {
    let digits = text.prefix { $0.isASCII && $0.isNumber }
    guard let n = Int(String(digits)), n <= 100_000_000 else { throw Unsupported.expression }
    text = text.dropFirst(digits.count)
    return n
  }

  private mutating func sum() throws -> Terms {
    var total = [0]
    repeat {
      let negative = take("-")
      var product = [negative ? -1 : 1]
      repeat {
        let factor: Terms
        if take("(") {
          factor = try sum()
          guard take(")") else { throw Unsupported.expression }
        } else if take("x") {
          factor = [0,1]
        } else {
          factor = [try number()]
        }
        var exponent = 1
        if take("^") {
          let braced = take("{")
          exponent = try number()
          guard (1...12).contains(exponent), !braced || take("}") else { throw Unsupported.expression }
        }
        for _ in 0..<exponent {
          guard product.count + factor.count <= 14 else { throw Unsupported.expression }
          var next = Terms(repeating: 0, count: product.count + factor.count - 1)
          for i in product.indices {
            for j in factor.indices {
              next[i+j] += product[i] * factor[j]
              guard abs(next[i+j]) <= 100_000_000 else { throw Unsupported.expression }
            }
          }
          product = next
        }
      } while take("*") || text.first == "x" || text.first == "("
      while total.count < product.count { total.append(0) }
      for i in product.indices {
        total[i] += product[i]
        guard abs(total[i]) <= 100_000_000 else { throw Unsupported.expression }
      }
    } while take("+") || text.first == "-"
    while total.count > 1 && total.last == 0 { total.removeLast() }
    return total
  }
}
