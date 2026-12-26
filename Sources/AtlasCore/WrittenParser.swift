import Foundation
import JavaScriptCore

private final class BlockText: NSObject, XMLParserDelegate {
  var value = ""
  var images = [String]()
  func parser(
    _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
    qualifiedName qName: String?, attributes: [String: String] = [:]
  ) {
    if elementName == "span", let ref = attributes["data-image-ref"] { images.append(ref) }
  }
  func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }
  func parser(_ parser: XMLParser, foundIgnorableWhitespace whitespaceString: String) {
    value += whitespaceString
  }
}

package final class WrittenParser {
  package struct Block {
    package let content: WrittenBlock
    package let html: String
  }
  private let parser: JSValue?
  package init(labels: String) {
    parser = Self.makeParser(labels)
  }
  private static func makeParser(_ labels: String) -> JSValue? {
    guard
      let url = Bundle.module.url(
        forResource: "libraries.js", withExtension: nil),
      let library = try? String(contentsOf: url, encoding: .utf8),
      let callouts = Bundle.module.url(forResource: "callouts.js", withExtension: nil),
      let extensionScript = try? String(contentsOf: callouts, encoding: .utf8),
      let context = JSContext()
    else { return nil }
    context.evaluateScript(labels)
    context.evaluateScript(library)
    context.evaluateScript(extensionScript)
    if let url = Bundle.module.url(forResource: "diagrams.js", withExtension: nil) {
      context.evaluateScript(try? String(contentsOf: url, encoding: .utf8))
    }
    return context.evaluateScript(
      """
      (function() {
        function makeParser(callouts) {
          const md = markdownit({html:false, xhtmlOut:true, breaks:true});
          const escape = md.utils.escapeHtml;
          md.renderer.rules.image = (tokens,i) => '<span class="illustration missing" data-missing-label="'+escape(atlasLabels.missing)+'" data-image-ref="'+
            escape(tokens[i].attrGet('src')||'')+'">'+
            escape('〔'+atlasLabels.image+' · '+(tokens[i].content || atlasLabels.untitledImage)+'〕')+'</span>';
          md.inline.ruler.before("text", "atlas_source_key", (state, silent) => {
            const match = /^<!--\\s*atlas:[\\w.-]+\\s*-->/.exec(state.src.slice(state.pos));
            if (!match) return false;
            state.pos += match[0].length;
            return true;
          });
          md.inline.ruler.before("emphasis", "atlas_cloze", (state, silent) => {
            const src = state.src, pos = state.pos;
            if (src.charCodeAt(pos) === 0x24 /* $ */) {
              if (src.charCodeAt(pos + 1) === 0x24) {
                const end = src.indexOf("$$", pos + 2);
                if (end > pos + 2) {
                  if (!silent) { const t = state.push("text", "", 0); t.content = src.slice(pos, end + 2); }
                  state.pos = end + 2;
                  return true;
                }
              } else if (pos + 1 < state.posMax && !/\\s/.test(src[pos + 1])) {
                let j = pos + 1;
                while (j < state.posMax && src[j] !== "\\n") {
                  if (src[j] === "\\\\") { j += 2; continue; }
                  if (src[j] === "$" && j > pos + 1 && !/\\s/.test(src[j - 1])) {
                    if (!silent) { const t = state.push("text", "", 0); t.content = src.slice(pos, j + 1); }
                    state.pos = j + 1;
                    return true;
                  }
                  j += 1;
                }
              }
              return false;
            }
            if (src.charCodeAt(pos) !== 0x7B || src.charCodeAt(pos + 1) !== 0x7B) return false;
            let end = pos + 2;
            while (end < state.posMax && src[end] !== "{" && src[end] !== "}" && src[end] !== "\\n" && src[end] !== "\\r") end += 1;
            if (end + 1 >= state.posMax || src[end] !== "}" || src[end + 1] !== "}") return false;
            const inner = src.slice(pos + 2, end);
            if (!inner.trim()) return false;
            if (!silent) {
              const open = state.push("atlas_cloze_open", "mark", 1);
              open.attrSet("class", "atlas-cloze");
              const t = state.push("text", "", 0);
              t.content = inner;
              state.push("atlas_cloze_close", "mark", -1);
            }
            state.pos = end + 2;
            return true;
          });
          const fence = md.renderer.rules.fence;
          md.renderer.rules.fence = (ts,i,opts,env,self) =>
            atlasMermaidFence(ts[i],env.lines,escape) ?? fence(ts,i,opts,env,self);
          if (callouts) installAtlasCallouts(md);
          return md;
        }
        const current = makeParser(true), legacy = makeParser(false);
        return function(source, callouts) {
          const md = callouts ? current : legacy;
          const lines=source.split('\\n'), env={lines}, ts=md.parse(source,env);
          let offsets=[0], at=0;
          for (let i=0;i<lines.length;i++) {
            at+=Array.from(lines[i]).length + (i<lines.length-1?1:0);
            offsets.push(at);
          }
          const out=[];
          let begin=0;
          for(let i=0;i<ts.length;i++) {
            if(ts[i].level!==0 || ts[i].nesting===1) continue;
            const first=ts[begin], span=first.map;
            if(!span) throw new Error('missing source range');
            out.push({kind:first.type.replace(/_open$/,''),start:offsets[span[0]],end:offsets[span[1]],
              html:md.renderer.render(ts.slice(begin,i+1),md.options,env).trimEnd()});
            begin=i+1;
          }
          return JSON.stringify(out);
        };
      })()
      """)
  }

  package func parse(_ source: String, callouts: Bool = true) throws -> [Block] {
    guard let parser, let result = parser.call(withArguments: [source, callouts])?.toString() else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.此Markdown版本无法打开)
    }
    struct Rendered: Decodable {
      let kind: String
      let start: Int
      let end: Int
      let html: String
    }
    let items = try JSONDecoder().decode([Rendered].self, from: Data(result.utf8))
    return try items.map { block in
        let collector = BlockText()
        let xml = XMLParser(data: Data("<section>\(block.html)</section>".utf8))
        xml.delegate = collector
        xml.shouldResolveExternalEntities = false
        guard xml.parse() else {
          throw xml.parserError ?? AtlasStoreError.invalid(CoreL10n.Errors.此Markdown版本无法打开)
        }
        return Block(
          content: WrittenBlock(
            kind: block.kind, start: block.start, end: block.end,
            text: collector.value, images: collector.images), html: block.html)
      }
  }
}
