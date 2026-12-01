// The parser can use this helper without loading Mermaid or a DOM.
function atlasMermaidFence(token, lines, escape) {
  if (token.info.trim().toLowerCase() !== "mermaid") return null;
  const last = lines[token.map[1] - 1]?.trim() ?? "";
  const closed = token.map[1] - token.map[0] > 1 &&
    last.length >= token.markup.length && [...last].every(c => c === token.markup[0]);
  return '<figure class="diagram" data-mermaid="' + (closed ? "ready" : "pending") +
    '"><pre><code>' + escape(token.content) + '</code></pre></figure>\n';
}

if (typeof window !== "undefined" && typeof document !== "undefined") {
  (() => {
    let serial = 0;
    let configured = false;
    window.atlasMermaidSVG = async function(source) {
      if (!window.mermaid) return null;
      if (!configured) {
        window.mermaid.initialize({
          startOnLoad: false, securityLevel: "strict", suppressErrorRendering: true,
          htmlLabels: false, theme: "base", maxTextSize: 36000, maxEdges: 350,
          flowchart: { nodeSpacing: 28, rankSpacing: 34, diagramPadding: 9, padding: 11, minNodeWidth: 66, curve: "linear" },
          themeVariables: {
            background: "transparent", primaryColor: "#EDF3F5", primaryBorderColor: "#2A4C5D",
            primaryTextColor: "#252C31", textColor: "#252C31", nodeTextColor: "#252C31",
            lineColor: "#5C4A38", defaultLinkColor: "#5C4A38", edgeLabelBackground: "#FAF6ED",
            secondaryColor: "#F5EFE1", tertiaryColor: "#FBF2D6", fontSize: "14px",
            fontFamily: '"PingFang SC", "Hiragino Sans GB", "Georgia", serif'
          }
        });
        configured = true;
      }
      // Diagram text may contain user-supplied directives or frontmatter.
      // The reader owns rendering policy and the theme.
      source = source.replace(/^\s*---[ \t]*\n[\s\S]*?\n---[ \t]*(?:\n|$)/, "")
                     .replace(/%%\{[\s\S]*?\}%%/g, "");
      if (source.length > 36000) return null;
      const host = document.createElement("div");
      host.style.cssText = "position:absolute;left:-100000px;top:0;pointer-events:none";
      document.body.append(host);
      try {
        const valid = await mermaid.parse(source, {suppressErrors: true});
        if (!valid) return null;
        const result = await mermaid.render("atlas-diagram-" + ++serial, source, host);
        host.innerHTML = result.svg;
        const svg = host.querySelector("svg");
        if (!svg) return null;
        const style = (element, values) => {
          for (const [property, value] of Object.entries(values)) {
            element.setAttribute(property, value);
            element.style.setProperty(property, value, "important");
          }
        };
        const paint = (selector, values) => {
          for (const element of svg.querySelectorAll(selector)) style(element, values);
        };
        // Use the same explicit ink for the browser and the canvas export.
        paint("g.node, g.label, g.edgeLabel, g.labelBkg", { opacity: "1" });
        paint("text, tspan", { fill: "#252C31", "fill-opacity": "1", stroke: "none", opacity: "1" });
        paint("g.node > rect, g.node > circle, g.node > ellipse, g.node > polygon, g.node > path",
          { stroke: "#2A4C5D", "stroke-width": "1.5px", "stroke-opacity": "1", "fill-opacity": "1" });
        if (svg.getAttribute("aria-roledescription")?.startsWith("flowchart")) {
          paint("g.node > rect, g.node > circle, g.node > ellipse, g.node > path",
            { fill: "#EDF3F5" });
          paint("g.node text, g.node tspan, .edgeLabel text, .edgeLabel tspan", { "font-size": "14px" });
          paint("g.cluster > rect", { fill: "#F5EFE1", stroke: "#2A4C5D", "stroke-width": "1.5px" });
          // Mermaid's flowchart rhombus is an unclassified polygon with opposed axes.
          for (const shape of svg.querySelectorAll("g.node > polygon")) {
            if (shape.points.numberOfItems !== 4) continue;
            const [a, b, c, d] = Array.from({ length: 4 }, (_, i) => shape.points.getItem(i));
            if ((a.x === c.x && b.y === d.y) || (a.y === c.y && b.x === d.x)) {
              style(shape, { fill: "#FBF2D6", stroke: "#8A6A38" });
            }
          }
          paint(".flowchart-link", { fill: "none", stroke: "#5C4A38", "stroke-width": "1.5px", "stroke-opacity": "1", opacity: "1" });
          paint("marker path", { fill: "#5C4A38", stroke: "#5C4A38", "stroke-opacity": "1", "fill-opacity": "1" });
          paint(".edgeLabel rect, .edgeLabel .labelBkg", { fill: "#FAF6ED", "fill-opacity": "1", opacity: "1", stroke: "none" });
        }
        return new XMLSerializer().serializeToString(svg);
      } catch {
        return null;
      } finally {
        host.remove();
      }
    };

    // The offscreen document is dedicated to one export at a time. Keep the SVG
    // in WebKit through PDF recording so font metrics and styled edges survive.
    window.atlasPrepareDiagramExport = async function(source) {
      const markup = await window.atlasMermaidSVG(source);
      if (!markup) return null;
      document.body.innerHTML = markup;
      document.body.style.cssText = "margin:0;padding:0;background:transparent";
      const svg = document.body.firstElementChild;
      const {width, height} = svg.viewBox.baseVal;
      if (!(width > 0 && height > 0)) return null;
      const scale = Math.min(1, 1600 / Math.max(width, height));
      const w = Math.ceil(width * scale), h = Math.ceil(height * scale);
      svg.style.cssText = "display:block;position:absolute;left:0;top:0;max-width:none";
      svg.setAttribute("width", w);
      svg.setAttribute("height", h);
      await document.fonts.ready;
      svg.getBoundingClientRect();
      return [w, h];
    };

    window.atlasRenderDiagrams = function(root, after) {
      if (!window.mermaid) return;
      const renders = [];
      for (const el of root.querySelectorAll('.diagram[data-mermaid="ready"]')) {
        el.dataset.mermaid = "loading";
        const code = el.querySelector("pre");
        renders.push(window.atlasMermaidSVG(code.textContent).then(svg => {
          if (!el.isConnected) return;
          if (!svg) {
            el.dataset.mermaid = "error";
            const hint = document.createElement("small");
            hint.textContent = atlasLabels.syntaxError;
            el.prepend(hint);
          } else {
            const image = document.createElement("div");
            image.className = "diagram-image";
            image.innerHTML = svg;
            const toggle = document.createElement("button");
            toggle.type = "button";
            const show = source => {
              code.hidden = !source;
              image.hidden = source;
              toggle.textContent = source ? atlasLabels.render : atlasLabels.source;
            };
            toggle.addEventListener("click", () => { show(code.hidden); after?.(); });
            el.prepend(toggle, image);
            el.dataset.mermaid = "rendered";
            show(false);
          }
          after?.();
        }));
      }
      return Promise.all(renders);
    };
  })();
}
