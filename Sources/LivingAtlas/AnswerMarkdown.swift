import WebKit

/// A fixed, offline document. Model output only enters the isolated renderer as a string.
enum AnswerMarkdown {
  static var document: String { document(theme: .current, wrapCodeBlocks: false) }
  static func document(theme: AtlasTheme = .current, wrapCodeBlocks: Bool = false) -> String {
    let readingFallback = AtlasTypeface.readingStyle == .wenkai
      ? "AtlasWenKai,-apple-system,BlinkMacSystemFont,\"PingFang SC\",Georgia,serif"
      : "-apple-system,BlinkMacSystemFont,\"PingFang SC\",sans-serif"
    let headingFallback = AtlasTypeface.readingStyle == .wenkai
      ? "AtlasWenKai,-apple-system,BlinkMacSystemFont,\"Songti SC\",Georgia,serif"
      : "-apple-system,BlinkMacSystemFont,\"PingFang SC\",sans-serif"
    return """
    <!doctype html><html lang="\(AtlasL10n.language)"\(wrapCodeBlocks ? " class=\"wrap-code\"" : "")><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; font-src atlas-font:; base-uri 'none'; form-action 'none';">
    <style>
      @font-face{font-family:AtlasExcalifont;src:url("atlas-font://bundle/Excalifont-Regular.ttf") format("truetype");font-weight:100 900;font-display:swap}
      @font-face{font-family:AtlasWenKai;src:url("atlas-font://bundle/LXGWWenKaiLite-Regular.ttf") format("truetype");font-weight:400;font-display:swap}
      @font-face{font-family:AtlasWenKai;src:url("atlas-font://bundle/LXGWWenKaiLite-Medium.ttf") format("truetype");font-weight:500 900;font-display:swap}
      @font-face{font-family:AtlasFira;src:url("atlas-font://bundle/FiraCode-Regular.ttf") format("truetype");font-display:swap}
      :root{color-scheme:light;scrollbar-gutter:stable}
      \(theme.css)
      ::selection{background:var(--atlas-selection,rgba(241,210,125,0.52));color:var(--atlas-ink,#252c31)}
      body{margin:4px 6px 14px 2px;color:var(--atlas-ink,#252c31);font:15px/1.68 var(--atlas-reading,\(readingFallback));-webkit-font-smoothing:antialiased}
      article{overflow-wrap:anywhere}p,ul,ol,pre,h1,h2,h3,h4,h5,h6{margin:0 0 .75em}
      a{color:var(--atlas-accent,#2a4c5d)}
      a.atlas-jump{padding:.03em .28em;border-radius:.38em;background:color-mix(in srgb,currentColor 10%,transparent);box-decoration-break:clone;-webkit-box-decoration-break:clone}
      mark.atlas-cloze{color:var(--atlas-ink,#1e262c);-webkit-text-fill-color:var(--atlas-ink,#1e262c);background:rgba(197,158,95,0.22);border-bottom:1.5px dotted rgba(160,118,52,0.85);padding:.02em .26em;border-radius:4px;box-decoration-break:clone;-webkit-box-decoration-break:clone}
      body.cloze-study mark.atlas-cloze{cursor:pointer}
      body.cloze-study mark.atlas-cloze:not(.revealed){color:transparent !important;-webkit-text-fill-color:transparent !important;background:rgba(197,158,95,0.34);border-bottom:1.5px solid rgba(160,118,52,0.88);user-select:none;-webkit-user-select:none}
      body.cloze-study mark.atlas-cloze:not(.revealed):hover{background:rgba(197,158,95,0.46)}
      span.atlas-time{display:inline-flex;align-items:center;font:.86em/1.25 var(--atlas-code,AtlasFira),ui-monospace,Menlo,monospace;font-variant-numeric:tabular-nums;color:var(--atlas-accent,#2a4c5d);background:color-mix(in srgb,var(--atlas-accent,#2a4c5d) 10%,transparent);border:1px solid color-mix(in srgb,var(--atlas-accent,#2a4c5d) 26%,transparent);padding:.04em .34em;border-radius:5px}
      ul,ol{padding-inline-start:1.65em}li+li{margin-top:.35em}
      li::marker{color:var(--atlas-secondaryInk,#8c6f4b)}strong{font-weight:620;color:var(--atlas-ink,#1d2429)}
      h1,h2,h3,h4,h5,h6{font-family:var(--atlas-reading,\(headingFallback));font-weight:600;line-height:1.45;color:var(--atlas-ink,#1e262c);margin-top:.9em}
      h1:first-child,h2:first-child,h3:first-child{margin-top:0}
      h1{font-size:1.22em}h2{font-size:1.12em}h3,h4,h5,h6{font-size:1.04em}
      code{font:.88em/1.55 var(--atlas-code,AtlasFira),ui-monospace,Menlo,monospace;white-space:pre-wrap;background:var(--atlas-inset,#f0e8da);color:var(--atlas-ink,#2a424f);padding:.06em .32em;border-radius:4px}
      blockquote{margin:.4em 0 .85em;padding:.45em .85em;border-left:2.5px solid var(--atlas-accent,#c59e5f);background:var(--atlas-inset,#f6f0e4);border-radius:0 6px 6px 0;color:var(--atlas-ink,#524637)}
      .callout{--accent:#486573;margin:.5em 0 .85em;padding:.5em .85em;border-inline-start:2px solid var(--accent);background:rgba(100,116,118,.055)}
      .callout-tip{--accent:#48675b}.callout-warning{--accent:#8a5b2c}.callout-question{--accent:#705776}
      .callout-title{font-weight:600;color:var(--accent);margin-bottom:.22em}
      .callout-title[data-label]::before{content:attr(data-label)}
      .callout>:last-child{margin-bottom:0}
      .table-wrap{overflow-x:auto;margin-bottom:.9em;border:1px solid var(--atlas-line,#dfd3c0);border-radius:7px;background:var(--atlas-paper,#faf6ed)}table{width:100%;border-collapse:collapse;font-size:.91em}
      th,td{padding:.48em .65em;text-align:left;vertical-align:top;border-bottom:1px solid var(--atlas-line,#e6dccb);min-width:5em}
      tr:last-child td{border-bottom:none}
      th:nth-child(3),td:nth-child(3){min-width:13em}
      th{color:var(--atlas-ink,#4e4030);font-weight:600;background:var(--atlas-inset,#f2eadb);border-bottom:1px solid var(--atlas-line,#d4c4ab)}
      .diagram{margin:.55em 0 .85em}.diagram-image{overflow:auto;text-align:center}
      .diagram-image svg{max-width:100%;height:auto}
      .diagram button,.diagram small{font:12px -apple-system,sans-serif;color:#2a4c5d;background:#f5efe1;border:1px solid #d4c4ab;border-radius:4px;padding:3px 7px;margin-bottom:5px}
      .diagram [hidden]{display:none}
      .table-wrap,pre,.math-block{overscroll-behavior-x:contain}
      .language{color:var(--atlas-secondaryInk,#776149);font:.74em/1.4 var(--atlas-code,AtlasFira),ui-monospace,Menlo,monospace;text-transform:uppercase;letter-spacing:.05em;display:inline-block;padding:.22em .65em;border-radius:999px;background:var(--atlas-inset,#f0e8da);margin-bottom:4px}
      pre{overflow-x:auto;padding:.65em .8em;border:1px solid var(--atlas-line,#e2d6c3);border-inline-start:2.5px solid var(--atlas-accent,#b5966a);background:var(--atlas-inset,#f6f0e4);border-radius:6px}
      pre code{white-space:pre;background:transparent;color:var(--atlas-ink,#23313a);padding:0}
      .code-block{position:relative;margin:0 0 .75em}
      .code-block pre{margin:0}
      .code-block:not(:has(> .language)) > pre{padding-block-start:33px}
      .code-block .language{max-inline-size:calc(100% - 6.5rem);overflow:hidden;text-overflow:ellipsis;white-space:nowrap;vertical-align:top;margin-bottom:6px}
      .code-block:has(> .language) > .code-copy{top:0;right:0}
      .code-copy,.language{user-select:none;-webkit-user-select:none}
      .code-copy{position:absolute;top:7px;right:7px;z-index:1;box-sizing:border-box;
        min-inline-size:4.8em;inline-size:6em;padding:3px 8px;border-radius:6px;white-space:nowrap;
        background:color-mix(in srgb,var(--atlas-paper,#faf6ed) 94%,transparent);border:1px solid var(--atlas-line,#d8cab3);
        color:var(--atlas-secondaryInk,#776149);font:500 11.5px/1.35 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;
        cursor:pointer;opacity:0;pointer-events:none;transition:opacity .13s ease,color .13s ease,border-color .13s ease}
      .code-copy-text::before{content:attr(data-label)}
      .code-block:hover .code-copy,.code-block:focus-within .code-copy,.code-copy.copied,.code-copy:focus-visible{opacity:1;pointer-events:auto}
      .code-copy:hover{color:var(--atlas-accent,#2a4c5d)}
      .code-copy:focus-visible{outline:1px solid var(--atlas-accent,#2a4c5d);outline-offset:2px}
      .code-copy.copied{color:var(--atlas-copy-sage,#4e6e5d);
        border-color:color-mix(in srgb,var(--atlas-copy-sage,#4e6e5d) 55%,var(--atlas-line,#d8cab3))}
      html.wrap-code pre{overflow-x:hidden;white-space:pre-wrap;overflow-wrap:anywhere;word-break:break-word}
      html.wrap-code pre code{white-space:pre-wrap;overflow-wrap:anywhere;word-break:break-word}
      .math-block{overflow-x:auto;margin:.55em 0 .85em;text-align:center}
      math{font-family:math;font-size:1.06em} .math-block math{margin-inline:auto}
      .math-source{font-family:var(--atlas-code,AtlasFira),ui-monospace,Menlo,monospace;white-space:pre-wrap}
      code,.math-source{font-variant-ligatures:common-ligatures contextual;font-feature-settings:"calt" 1,"liga" 1}
      #ask-fragment{position:absolute;z-index:2;font:500 12.5px var(--atlas-reading,AtlasWenKai),-apple-system,sans-serif;color:#fcf9f2;background:var(--atlas-accent,#2a4c5d);border:1px solid rgba(255,255,255,0.18);border-radius:7px;padding:5px 11px;box-shadow:0 3px 10px rgba(30,24,16,0.22);cursor:pointer;transition:background-color .14s ease,transform .12s ease}
      #ask-fragment:hover{background:var(--atlas-accent,#203e4e)}
      #ask-fragment:active{transform:scale(0.98)}
      #latest{position:sticky;bottom:4px;float:right;margin:3px 4px;padding:4px 11px;
        font:500 12px var(--atlas-reading,AtlasWenKai),-apple-system,sans-serif;color:var(--atlas-accent,#2a4c5d);background:#fcf9f2;border:1px solid var(--atlas-line,#bfa88b);border-radius:999px;box-shadow:0 2px 6px rgba(30,24,16,0.12);cursor:pointer;transition:background-color .14s ease,border-color .14s ease}
      #latest:hover{background:#f3ecde;border-color:#9e8667}
      @media (prefers-color-scheme:dark){
        :root{
          color-scheme:dark;
          --atlas-ink:\(WarmObsidian.hex(WarmObsidian.ink));
          --atlas-secondaryInk:\(WarmObsidian.hex(WarmObsidian.umber));
          --atlas-accent:\(WarmObsidian.hex(WarmObsidian.blueInk));
          --atlas-line:\(WarmObsidian.hex(WarmObsidian.line));
          --atlas-paper:\(WarmObsidian.hex(WarmObsidian.paper));
          --atlas-inset:\(WarmObsidian.hex(WarmObsidian.paperHeader));
          --atlas-selection:\(WarmObsidian.hex(WarmObsidian.selection));
          --atlas-on-accent:\(WarmObsidian.hex(WarmObsidian.cream));
          --atlas-brass:\(WarmObsidian.hex(WarmObsidian.gold));
          --atlas-copy-sage:\(WarmObsidian.hex(WarmObsidian.sage));
        }
        a{color:var(--atlas-accent)}
        mark.atlas-cloze{color:var(--atlas-ink);-webkit-text-fill-color:var(--atlas-ink);background:color-mix(in srgb,var(--atlas-brass) 24%,transparent);border-bottom-color:var(--atlas-brass)}
        body.cloze-study mark.atlas-cloze:not(.revealed){color:transparent !important;-webkit-text-fill-color:transparent !important;background:color-mix(in srgb,var(--atlas-brass) 34%,var(--atlas-paper));border-bottom-color:var(--atlas-brass)}
        body.cloze-study mark.atlas-cloze:not(.revealed):hover{background:color-mix(in srgb,var(--atlas-brass) 46%,var(--atlas-paper))}
        span.atlas-time{color:var(--atlas-accent);background:color-mix(in srgb,var(--atlas-accent) 14%,transparent);border-color:color-mix(in srgb,var(--atlas-accent) 32%,transparent)}
        blockquote,pre{border-inline-start-color:var(--atlas-brass)}
        .callout{--accent:var(--atlas-accent);background:var(--atlas-inset)}
        .callout-tip{--accent:\(WarmObsidian.hex(WarmObsidian.sage))}
        .callout-warning{--accent:\(WarmObsidian.hex(WarmObsidian.ochre))}
        .callout-question{--accent:\(WarmObsidian.hex(WarmObsidian.plum))}
        .diagram button,.diagram small,#latest{color:var(--atlas-accent);background:var(--atlas-inset);border-color:var(--atlas-line)}
        #latest:hover{background:var(--atlas-paper);border-color:var(--atlas-accent)}
        #ask-fragment{color:var(--atlas-on-accent)}
      }
      @media (prefers-reduced-motion:reduce){#ask-fragment,#latest,.code-copy{transition:none}}
    </style><article id="answer"></article><button id="latest" type="button" hidden></button></html>
    """
  }
  static let labelScript: String = {
    let labels = [
      "note": AtlasL10n.Library.笔记,
      "tip": AtlasL10n.Library.提示,
      "warning": AtlasL10n.Library.注意,
      "question": AtlasL10n.Library.问题,
      "syntaxError": AtlasL10n.Library.图表语法有误,
      "render": AtlasL10n.Library.渲染图表,
      "source": AtlasL10n.Library.查看源码,
      "ask": AtlasL10n.Library.就选句追问,
      "attach": AtlasL10n.Library.把回答选句加入本题,
      "latest": AtlasL10n.Library.新内容,
      "missing": AtlasL10n.Library.图片未载入,
      "image": AtlasL10n.Library.图,
      "untitledImage": AtlasL10n.Library.未命名图片,
      "copyCode": AtlasL10n.Board.复制代码,
      "copiedCode": AtlasL10n.Board.已复制,
    ]
    let data = try! JSONEncoder().encode(labels)
    return "var atlasLabels = " + String(decoding: data, as: UTF8.self) + ";"
  }()

  static let install: String = {
    // The native view falls back to plain text if a packaged resource is unavailable.
    return labelScript + "\n" + ["libraries.js", "callouts.js", "diagrams.js", "wheel-bounds.js", "reader.js"].compactMap { name -> String? in
      guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "AnswerRendering")
      else { return nil }
      return try? String(contentsOf: url, encoding: .utf8)
    }.joined(separator: "\n;\n")
  }()
  static let wheelBoundsScript = resource("wheel-bounds.js")
  static let diagramScript = labelScript + "\n" + resource("diagrams.js")
  static let mermaidScript = resource("mermaid.min.js")
  private static func resource(_ name: String) -> String {
    guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "AnswerRendering") else { return "" }
    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
  }

  static func hasMermaid(_ markdown: String) -> Bool {
    markdown.localizedCaseInsensitiveContains("```mermaid") || markdown.localizedCaseInsensitiveContains("~~~mermaid") ||
      markdown.range(of: #"(?im)^\s{0,3}(?:`{3,}|~{3,})[ \t]+mermaid\b"#, options: .regularExpression) != nil
  }
}
