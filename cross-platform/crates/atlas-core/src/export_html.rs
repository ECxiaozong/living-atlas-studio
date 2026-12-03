//! A self-contained, script-and-style-inline share document compatible with the native board vocabulary.
use crate::{
    Result, board_markdown as md,
    json::Json,
    store::{self, Store},
};
use std::{collections::HashMap, fmt::Write};

const STYLE: &str = include_str!("board_share/style.css");
const RIDGE: &[u8] = include_bytes!("board_share/top-mountains.png");
const SCRIPT: &str = include_str!("board_share/view.js");
const COLORS: [&str; 5] = ["#467491", "#407e74", "#a6743d", "#73608e", "#ae6456"];
const FILTERS: [(&str, &str); 6] = [
    ("all", "全部"),
    ("pending", "待定"),
    ("risk", "风险"),
    ("final", "已定稿"),
    ("core", "核心"),
    ("cut", "砍项"),
];

fn h(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#39;")
}

fn n(row: &Json, key: &str) -> f64 {
    row[key].f64().unwrap_or_default()
}

#[derive(Clone, Copy)]
struct Frame {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}
impl Frame {
    fn of(item: &Json, card: bool) -> Self {
        Self {
            x: n(item, "x"),
            y: n(item, "y"),
            w: n(item, if card { "display_width" } else { "width" }).max(1.0),
            h: n(item, if card { "display_height" } else { "height" }).max(1.0),
        }
    }
    fn style(self, ox: f64, oy: f64, height: &str) -> String {
        format!(
            "left:{}px;top:{}px;width:{}px;{height}:{}px",
            self.x + ox,
            self.y + oy,
            self.w,
            self.h
        )
    }
}

impl Store {
    pub fn export_html(&self, canvas: Option<&str>) -> Result<String> {
        let scene = self
            .connect()?
            .transaction(false, |db| store::scene(db, canvas))?;
        Ok(render(self, &scene))
    }
}

fn render(store: &Store, scene: &Json) -> String {
    let cards = scene["cards"].array();
    let regions = scene["regions"].array();
    let stickers = scene["sketch_annotations"].array();
    let marks = scene["marks"].array();
    let strokes: Vec<_> = scene["sketches"]
        .array()
        .iter()
        .filter(|s| s["kind"].text() == "freehand")
        .collect();
    let mut left = 0.0_f64;
    let mut top = 0.0_f64;
    let mut right = 0.0_f64;
    let mut bottom = 0.0_f64;
    if let Some(first) = cards
        .first()
        .or(regions.first())
        .or(stickers.first())
        .or_else(|| {
            strokes
                .iter()
                .find_map(|stroke| stroke["points"].array().first())
        })
    {
        left = n(first, "x");
        top = n(first, "y");
        right = left;
        bottom = top;
    }
    for frame in cards
        .iter()
        .map(|c| Frame::of(c, true))
        .chain(regions.iter().chain(stickers).map(|r| Frame::of(r, false)))
    {
        left = left.min(frame.x);
        top = top.min(frame.y);
        right = right.max(frame.x + frame.w);
        bottom = bottom.max(frame.y + frame.h);
    }
    for stroke in &strokes {
        let pad = n(stroke, "strokeWidth").max(1.0) * 2.0;
        for p in stroke["points"].array() {
            if let (Some(x), Some(y)) = (p["x"].f64(), p["y"].f64()) {
                left = left.min(x - pad);
                right = right.max(x + pad);
                top = top.min(y - pad);
                bottom = bottom.max(y + pad);
            }
        }
    }
    let (ox, oy) = (40.0 - left, 50.0 - top);
    let (width, height) = (
        (right - left + 80.0).max(640.0),
        (bottom - top + 100.0).max(400.0),
    );
    let mut targets = HashMap::new();
    let mut sections = HashMap::new();
    let mut nav = String::new();
    let mut world = String::new();
    for (i, region) in regions.iter().enumerate() {
        let id = h(&format!("atlas-region-{}", region["id"].text()));
        let color = COLORS[i % COLORS.len()];
        let title = h(region["title"].as_str().unwrap_or("分区"));
        targets.insert(region["id"].text(), id.clone());
        sections.insert(region["id"].text(), color);
        let frame = Frame::of(region, false).style(ox, oy, "height");
        write!(
            nav,
            r#"<button type="button" data-group="{id}"><span>{title}</span></button>"#
        )
        .unwrap();
        write!(world,r#"<section class="region" id="{id}" style="--mineral:{color};{frame}"><header>{title}</header></section>"#).unwrap();
    }
    let mut counts = [cards.len(), 0, 0, 0, 0, 0];
    let mut frames = HashMap::new();
    let mut images = HashMap::new();
    let mut parents = std::collections::HashSet::new();
    for card in cards {
        parents.insert(card["reader_state"]["board_parent"].text());
    }
    for card in cards {
        let id = h(&format!("atlas-card-{}", card["id"].text()));
        targets.insert(card["id"].text(), id.clone());
        let frame = Frame::of(card, true);
        frames.insert(card["id"].text(), frame);
        let geometry = frame.style(ox, oy, "min-height");
        let region = card["parent_region_id"].text();
        let color = sections.get(region).copied().unwrap_or(COLORS[0]);
        let region = h(region);
        let state = &card["reader_state"];
        let class = match state["role"].text() {
            "module" => "card-root",
            "note" => "card-note",
            "table" => "card-table",
            "image" => "card-image",
            _ if parents.contains(card["id"].text()) => "card-branch",
            _ => "card-leaf",
        };
        let tags = card["tags"].array();
        let mut status = String::new();
        for (i, (key, label)) in FILTERS.iter().enumerate().skip(1) {
            if tags
                .iter()
                .any(|tag| md::status(tag["name"].text()).is_some_and(|(name, _)| name == *label))
            {
                counts[i] += 1;
                if !status.is_empty() {
                    status.push(' ');
                }
                status.push_str(key);
            }
        }
        let title = card["title"]
            .as_str()
            .filter(|s| !s.is_empty())
            .unwrap_or("未命名卡片");
        let mut media = Media {
            store,
            scene,
            refs: &card["image_refs"],
            cache: &mut images,
        };
        let title_html = inline(title, &mut media, 0);
        write!(world,r#"<article class="{class}" id="{id}" tabindex="0" data-status="{status}" data-region="{region}" style="--mineral:{color};{geometry}"><div class="card-head"><h3>{title_html}</h3></div>"#).unwrap();
        if !tags.is_empty() {
            world.push_str("<div class=\"stamps-wrap\">");
            for tag in tags {
                pill(&mut world, tag["name"].text(), tag["color"].text());
            }
            world.push_str("</div>");
        }
        if let Some(asset) = state["image_asset"]
            .as_str()
            .or_else(|| card["original_asset_sha256"].as_str())
            && let Some(data) = media.asset(asset)
        {
            write!(world, r#"<img alt="{}" src="{data}">"#, h(title)).unwrap();
        }
        let body = card["display_markdown"].text();
        if !body.is_empty() {
            // The board preview already shows a one-line capture as its title.
            // Keep its rendered body available when the reader opens it.
            if body == title {
                world.push_str("<template>");
            }
            markdown(&mut world, body, &mut media, frame.w);
            if body == title {
                world.push_str("</template>");
            }
        }
        world.push_str("</article>");
    }
    // The SVG contains numeric coordinates only. Its stroke stays below the cards.
    world.push_str("<svg class=\"links\" aria-hidden=\"true\">");
    for edge in scene["edges"].array() {
        let (Some(a), Some(b)) = (
            frames.get(edge["from"].text()),
            frames.get(edge["to"].text()),
        ) else {
            continue;
        };
        let forward = a.x <= b.x;
        let ax = (if forward { a.x + a.w } else { a.x }) + ox;
        let bx = (if forward { b.x } else { b.x + b.w }) + ox;
        let (ay, by) = (a.y + a.h / 2.0 + oy, b.y + b.h / 2.0 + oy);
        let mid = (ax + bx) / 2.0;
        write!(
            world,
            r#"<path d="M{ax} {ay} C{mid} {ay} {mid} {by} {bx} {by}"/>"#
        )
        .unwrap();
    }
    world.push_str("</svg>");
    if !strokes.is_empty() {
        write!(world,r#"<svg class="freehand-layer" aria-hidden="true" width="{width}" height="{height}"><g transform="translate({ox} {oy})">"#).unwrap();
        for stroke in strokes {
            let ink = match stroke["ink"].text() {
                "red" => "var(--stroke-red)",
                "ocean" => "var(--link)",
                "brass" => "var(--accent)",
                _ => "var(--ink)",
            };
            let path = crate::freehand::path(
                stroke["points"].array(),
                stroke["strokeWidth"].f64().unwrap_or(2.4),
            );
            write!(world, r#"<path class="freehand" fill="{ink}" d="{path}"/>"#).unwrap();
        }
        world.push_str("</g></svg>");
    }
    let mut drawer = String::new();
    if !marks.is_empty() || !stickers.is_empty() {
        drawer.push_str("<details id=\"annotations\" open><summary>批注</summary>");
        if !marks.is_empty() {
            drawer.push_str("<section id=\"review-marks\"><h3>评审批注</h3>");
            if marks.iter().any(store::resolved) {
                drawer.push_str(
                    "<label><input type=\"checkbox\" id=\"show-resolved\"> 显示已解决</label>",
                );
            }
            drawer.push_str("<ul>");
            for mark in marks {
                let Some(target) = targets.get(mark["target_id"].text()) else {
                    continue;
                };
                let resolved = store::resolved(mark);
                let hidden = if resolved { " hidden" } else { "" };
                let kind = match mark["kind"].text() {
                    "risk" => "风险",
                    "todo" => "待办",
                    "approved" => "通过",
                    _ => "疑问",
                };
                let note = h(mark["note"].text());
                let title = h(mark["target_title"].text());
                let resolution = h(mark["resolution"].text());
                write!(drawer,r#"<li data-resolved="{resolved}" data-resolution="{resolution}"{hidden}><button type="button" data-target="{target}"><strong>{note}</strong><small>{kind} · {title}</small>"#).unwrap();
                if !resolution.is_empty() {
                    write!(drawer, "<small>{resolution}</small>").unwrap();
                }
                drawer.push_str("</button></li>");
            }
            drawer.push_str("</ul></section>");
        }
        if !stickers.is_empty() {
            drawer.push_str("<section id=\"sketch-stickers\"><h3>手绘文字贴纸</h3><ul>");
            for (i, note) in stickers.iter().enumerate() {
                let id = format!("sticker-{i}");
                let text = h(note["text"].text());
                let color = match note["ink"].text() {
                    "red" => "#a6463a",
                    "blue" => "#315777",
                    "green" => "#3b6e5c",
                    "purple" => "#6a5478",
                    _ => "#8b6328",
                };
                let frame = Frame::of(note, false);
                let font = (frame.h / (note["text"].text().lines().count().max(1) as f64 * 1.2))
                    .clamp(8.0, 200.0);
                let geometry = frame.style(ox, oy, "min-height");
                write!(world,r#"<div class="sticker" id="{id}" style="--sticker:{color};font-size:{font}px;{geometry}">{text}</div>"#).unwrap();
                let target = targets.get(note["target_card_id"].text()).unwrap_or(&id);
                let context = h(note["target_card_title"]
                    .as_str()
                    .unwrap_or(note["region_title"].text()));
                write!(drawer,r#"<li><button type="button" data-target="{target}"><strong>{text}</strong><small>{context}</small></button></li>"#).unwrap();
            }
            drawer.push_str("</ul></section>");
        }
        drawer.push_str("</details>");
    }
    let mut filters = String::new();
    for ((key, label), count) in FILTERS.into_iter().zip(counts) {
        write!(filters,r#"<button type="button" data-filter="{key}" data-match-label="{count} 张卡片" aria-pressed="{}">{label} <span>{count}</span></button>"#,key=="all").unwrap();
    }
    let title = h(scene["canvas"]["title"]
        .as_str()
        .unwrap_or(scene["workspace"]["title"].text()));
    let ridge = base64(RIDGE);
    format!(
        r#"<!doctype html>
<html lang="zh-Hans"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: https: http:; media-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>{title}</title><style>{STYLE}
.bar{{background-image:var(--bar-gradient),url(data:image/png;base64,{ridge});background-size:auto,auto 100%;background-position:right;background-repeat:no-repeat}}
</style></head><body>
<header class="bar"><button id="menu" aria-label="目录与批注" aria-expanded="true">☰</button><em>Living Atlas</em><strong>{title}</strong>
<div id="status-filters" role="group" aria-label="状态筛选">{filters}</div>
<button id="frame-matches" type="button" aria-keyshortcuts="F" hidden>居中匹配</button>
<div class="bar-tools"><button id="theme-toggle" type="button" aria-label="切换到暖夜深色" title="切换到暖夜深色" data-dark-label="切换到暖夜深色" data-light-label="切换到暖羊皮纸"><span class="theme-icon" aria-hidden="true"></span></button>
<button id="shortcuts-btn" type="button" aria-keyshortcuts="?" aria-label="快捷键 / Shortcuts" title="快捷键 / Shortcuts">?</button></div><button id="fit">全图</button></header>
<main><aside><div class="sidebar-head"><h2>目录</h2></div>
<input id="card-search" type="search" placeholder="搜索卡片 / Find cards" aria-label="搜索卡片 / Find cards" aria-controls="search-results" aria-keyshortcuts="/">
<div id="search-results" hidden><p id="search-count" role="status" data-one="1 张卡片 / 1 match" data-many="{{n}} 张卡片 / {{n}} matches" data-empty="没有匹配的卡片 / No matching cards"></p><div id="search-list"></div></div>
<p id="status-count" role="status">{} 张卡片</p><nav>{nav}</nav>{drawer}</aside>
<div id="viewport"><div id="world" style="width:{width}px;height:{height}px">{world}</div><output role="button" tabindex="0" title="切换 100% 与全图 / Toggle 100% and fit" aria-label="切换 100% 与全图 / Toggle 100% and fit"></output></div></main>
<dialog id="card-reader"><div class="reader-toolbar">
<button id="reader-font-dec" type="button" aria-label="减小字号 / Smaller text" title="减小字号 / Smaller text">A−</button>
<button id="reader-font-inc" type="button" aria-label="增大字号 / Larger text" title="增大字号 / Larger text">A+</button>
<button id="reader-locate" type="button" aria-keyshortcuts="G">定位到画板 / Locate on board</button>
<button id="close" type="button" aria-label="关闭 / Close">×</button></div>
<nav id="reader-toc" class="reader-toc" hidden aria-label="卡片目录 / Card contents"></nav>
<div id="reader"><div id="reader-header"></div>
<div id="reader-reading-meta" hidden></div>
<div id="reader-body"></div>
<button id="reader-top" type="button" hidden aria-keyshortcuts="T" aria-label="回到顶部 / Back to top" title="回到顶部 / Back to top">↑</button>
</div>
<footer id="reader-pager" hidden>
<button id="reader-prev" type="button" aria-keyshortcuts="[" disabled>← 上一张 / Prev</button>
<span id="reader-pos" aria-live="polite" aria-atomic="true"></span>
<button id="reader-next" type="button" aria-keyshortcuts="]" disabled>下一张 / Next →</button>
</footer></dialog>
<dialog id="shortcuts-help" aria-labelledby="shortcuts-title">
<header><h2 id="shortcuts-title">快捷键 / <span lang="en">Shortcuts</span></h2>
<button id="shortcuts-close" type="button" aria-label="关闭 / Close" aria-keyshortcuts="Escape" autofocus><span aria-hidden="true">×</span><kbd aria-hidden="true">Esc</kbd></button></header>
<dl>
<div><dt><kbd>/</kbd></dt><dd>搜索卡片 / <span lang="en">Find cards</span></dd></div>
<div><dt><kbd>F</kbd></dt><dd>居中匹配 / <span lang="en">Frame matches</span></dd></div>
<div><dt><kbd>R</kbd></dt><dd>清除筛选 / <span lang="en">Clear filters</span></dd></div>
<div><dt><kbd>0</kbd></dt><dd>全图 / <span lang="en">Fit board</span></dd></div>
<div><dt><kbd>1</kbd></dt><dd>实际大小 (100%) / <span lang="en">Actual size (100%)</span></dd></div>
<div><dt><kbd>+</kbd> / <kbd>-</kbd></dt><dd>放大 / 缩小 / <span lang="en">Zoom in / out</span></dd></div>
<div><dt><kbd>[</kbd> / <kbd>]</kbd></dt><dd>上一张 / 下一张 / <span lang="en">Previous / next card</span></dd></div>
<div><dt><kbd>G</kbd></dt><dd>在画板上定位 / <span lang="en">Locate on board</span></dd></div>
<div><dt><kbd>T</kbd></dt><dd>回到阅读顶部 / <span lang="en">Back to top</span></dd></div>
<div><dt><kbd>?</kbd></dt><dd>快捷键 / <span lang="en">Shortcuts</span></dd></div>
</dl></dialog>
<script>{SCRIPT}</script></body></html>"#,
        counts[0]
    )
}

fn pill(out: &mut String, name: &str, color: &str) {
    let color = match color {
        "terracotta" => "#A6463A",
        "sage" => "#3B6E5C",
        "ochre" => "#8B6328",
        "slate" => "#2B4F68",
        _ => "#6A5478",
    };
    write!(
        out,
        r#"<span class="stamp" style="--stamp:{color}">{}</span>"#,
        h(name)
    )
    .unwrap();
}

struct Media<'a> {
    store: &'a Store,
    scene: &'a Json,
    refs: &'a Json,
    cache: &'a mut HashMap<String, Option<String>>,
}

impl Media<'_> {
    fn asset(&mut self, key: &str) -> Option<&str> {
        self.cache
            .entry(key.to_owned())
            .or_insert_with(|| {
                let file = self.store.asset(key).ok()?;
                if !matches!(
                    file.mime.as_str(),
                    "image/png"
                        | "image/jpeg"
                        | "image/gif"
                        | "image/webp"
                        | "image/svg+xml"
                        | "image/avif"
                        | "image/bmp"
                        | "image/x-icon"
                ) {
                    return None;
                }
                Some(format!("data:{};base64,{}", file.mime, base64(&file.bytes)))
            })
            .as_deref()
    }
}

#[derive(Default)]
struct MediaBlock<'a> {
    kind: &'a str,
    src: &'a str,
    title: &'a str,
    poster: &'a str,
    caption: &'a str,
    duration: &'a str,
}

impl<'a> MediaBlock<'a> {
    fn parse(lines: &[&'a str]) -> Option<Self> {
        let mut block = Self::default();
        let mut sources = [""; 3];
        for line in lines {
            let Some((key, value)) = line.split_once(':') else {
                continue;
            };
            let value = value.trim();
            if value.is_empty() {
                continue;
            }
            match key.trim() {
                "kind" => block.kind = value,
                "src" => sources[0] = value,
                "file" => sources[1] = value,
                "url" => sources[2] = value,
                "title" => block.title = value,
                "poster" => block.poster = value,
                "caption" => block.caption = value,
                "duration" => block.duration = value,
                _ => {}
            }
        }
        let mut provided = sources.into_iter().filter(|s| !s.is_empty());
        block.src = provided.next()?;
        (matches!(block.kind, "video" | "audio" | "web" | "file") && provided.next().is_none())
            .then_some(block)
    }

    fn render(&self, out: &mut String, media: &mut Media<'_>) {
        let kind = self.kind;
        let remote = web_host(self.src)
            .filter(|_| kind != "file" || self.src.to_ascii_lowercase().starts_with("https://"));
        let key = media_key(self.src, media.refs);
        let desktop = !self.src.starts_with("//")
            && (self.src.starts_with('/')
                || self.src.starts_with("file:///")
                || self.src.starts_with("file://localhost/")
                || self.src.as_bytes().get(1..3) == Some(b":\\")
                || self.src.as_bytes().get(1..3) == Some(b":/")
                || store::safe_relative(self.src));
        if remote.is_none() && key.is_none() && !desktop {
            out.push_str(r#"<span class="media-card">媒体来源不可用</span>"#);
            return;
        }
        let path = self.src.split(['?', '#']).next().unwrap_or("");
        let leaf = path.rsplit(['/', '\\']).next().unwrap_or("");
        let title = if !self.title.is_empty() {
            self.title
        } else if kind == "web" {
            remote.unwrap_or(leaf)
        } else {
            leaf
        };
        write!(out, r#"<span class="media-card media-{kind}">"#).unwrap();
        if kind == "video" {
            let poster = media_key(self.poster, media.refs)
                .and_then(|key| media.asset(key))
                .or_else(|| web_host(self.poster).map(|_| self.poster));
            if let Some(url) = poster {
                write!(out, r#"<img loading="lazy" alt="" src="{}">"#, h(url)).unwrap();
            }
        }
        let badge = match kind {
            "web" => remote.unwrap_or("网页"),
            "video" => "▶",
            "audio" => "♫",
            _ => leaf
                .rfind('.')
                .map(|pos| &leaf[pos..])
                .filter(|ext| ext.len() <= 10)
                .unwrap_or("文件"),
        };
        write!(
            out,
            r#"<small class="media-badge">{}</small> <strong>{}</strong>"#,
            h(&if kind == "file" {
                badge.to_uppercase()
            } else {
                badge.to_owned()
            }),
            h(title)
        )
        .unwrap();
        if !self.duration.is_empty() {
            write!(out, " <small>{}</small>", h(self.duration)).unwrap();
        }
        if remote.is_some() {
            let action = if matches!(kind, "video" | "audio") {
                "播放"
            } else {
                "打开"
            };
            write!(
                out,
                r#" <a href="{}" target="_blank" rel="noreferrer noopener">{action} ↗</a>"#,
                h(self.src)
            )
            .unwrap();
        } else if let Some(file) = key.and_then(|key| media.store.asset(key).ok()) {
            let bytes = base64(&file.bytes);
            if matches!(kind, "video" | "audio") && file.mime.starts_with(&format!("{kind}/")) {
                write!(out,r#"<{kind} controls playsinline preload="none" src="data:{};base64,{bytes}"></{kind}>"#,h(&file.mime)).unwrap();
            } else {
                write!(out,r#" <a download="{}" href="data:application/octet-stream;base64,{bytes}">下载</a>"#,h(leaf)).unwrap();
            }
        } else {
            let label = if key.is_none() {
                "桌面本地文件"
            } else {
                "媒体来源不可用"
            };
            write!(out, " <small>{label}</small>").unwrap();
        }
        if !self.caption.is_empty() {
            write!(
                out,
                "<span class=\"media-caption\">{}</span>",
                h(self.caption)
            )
            .unwrap();
        }
        out.push_str("</span>");
    }
}

fn web_host(url: &str) -> Option<&str> {
    let (scheme, rest) = url.split_once("://")?;
    if !(scheme.eq_ignore_ascii_case("https") || scheme.eq_ignore_ascii_case("http"))
        || url.contains(['\\', '<', '>', '"'])
        || url.chars().any(|c| c.is_control() || c.is_whitespace())
    {
        return None;
    }
    let host = rest.split(['/', '?', '#']).next()?.rsplit('@').next()?;
    (!host.is_empty()).then_some(host)
}

fn media_key<'a>(src: &'a str, refs: &'a Json) -> Option<&'a str> {
    let key = if let Some(raw) = src
        .strip_prefix("atlas-asset:")
        .or_else(|| src.strip_prefix("atlas-image:"))
    {
        raw.trim_start_matches("//")
            .split('.')
            .next()
            .filter(|key| store::is_hash(key))?
    } else if src.starts_with("assets/") {
        src
    } else if src.contains(':') || src.starts_with("//") {
        return None;
    } else if let Some(alias) = refs[src].as_str() {
        alias
    } else if !src.contains('/') && (src.contains('.') || store::is_hash(src)) {
        src
    } else {
        return None;
    };
    store::safe_relative(key).then_some(key)
}

fn base64(bytes: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let a = chunk[0] as usize;
        let b = chunk.get(1).copied().unwrap_or(0) as usize;
        let c = chunk.get(2).copied().unwrap_or(0) as usize;
        for index in [
            Some(a >> 2),
            Some(((a & 3) << 4) | (b >> 4)),
            (chunk.len() > 1).then_some(((b & 15) << 2) | (c >> 6)),
            (chunk.len() > 2).then_some(c & 63),
        ] {
            out.push(index.map_or('=', |i| char::from(ALPHABET[i])));
        }
    }
    out
}

fn normalized(text: &str) -> String {
    text.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase()
}

fn jump_id(scene: &Json, target: &str) -> Option<String> {
    let target = target.trim();
    if target.is_empty() {
        return None;
    }
    let groups = [
        ("region", scene["regions"].array()),
        ("card", scene["cards"].array()),
    ];
    let anchor = |kind, item: &Json| format!("atlas-{kind}-{}", item["id"].text());
    for (kind, items) in groups {
        if let Some(item) = items.iter().find(|item| {
            item["id"].text() == target || kind == "card" && item["placement_id"].text() == target
        }) {
            return Some(anchor(kind, item));
        }
    }
    let key = normalized(target);
    for (kind, items) in groups {
        if let Some(item) = items
            .iter()
            .find(|item| normalized(item["title"].text()) == key)
        {
            return Some(anchor(kind, item));
        }
    }
    for (kind, items) in groups {
        let mut hits = items
            .iter()
            .filter(|item| normalized(item["title"].text()).contains(&key));
        if let Some(item) = hits.next()
            && hits.next().is_none()
        {
            return Some(anchor(kind, item));
        }
    }
    None
}

fn jump_html(scene: &Json, target: &str, label: &str) -> String {
    let label = h(if label.trim().is_empty() {
        target.trim()
    } else {
        label.trim()
    });
    if let Some(id) = jump_id(scene, target) {
        let mut fragment = String::new();
        for byte in id.bytes() {
            if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
                fragment.push(char::from(byte));
            } else {
                write!(fragment, "%{byte:02X}").unwrap();
            }
        }
        format!(r##"<a class="atlas-jump" href="#{fragment}">↗ {label}</a>"##)
    } else {
        label
    }
}

pub(crate) fn plain_title(text: &str) -> String {
    render_inline(text, None, 0)
}

fn inline(text: &str, media: &mut Media<'_>, depth: usize) -> String {
    render_inline(text, Some(media), depth)
}

fn render_inline(mut text: &str, mut media: Option<&mut Media<'_>>, depth: usize) -> String {
    let html = media.is_some();
    let literal = |s: &str| if html { h(s) } else { s.to_owned() };
    if depth >= 8 {
        return literal(text);
    }
    let mut out = String::new();
    while let Some(at) = text.find(['\n', '\\', '!', '[', '`', '*', '_', '~']) {
        out.push_str(&literal(&text[..at]));
        text = &text[at..];
        let first = text.as_bytes()[0];
        if first == b'\n' {
            out.push_str(if html && out.ends_with("  ") {
                "<br>"
            } else {
                "\n"
            });
            text = &text[1..];
            continue;
        }
        if first == b'\\' && text.as_bytes().get(1).is_some_and(u8::is_ascii_punctuation) {
            out.push_str(&literal(&text[1..2]));
            text = &text[2..];
            continue;
        }
        if first == b'`' {
            let len = md::backtick_run(text);
            if let Some((code, rest)) = md::code_span(text, len) {
                if html {
                    write!(out, "<code>{}</code>", h(code)).unwrap();
                } else {
                    out.push_str(code);
                }
                text = rest;
            } else {
                out.push_str(&text[..len]);
                text = &text[len..];
            }
            continue;
        }
        if let Some(wiki) = text.strip_prefix("[[")
            && let Some((inside, rest)) = wiki.split_once("]]")
            && !inside.contains(['[', ']', '\n'])
            && !inside.trim().is_empty()
        {
            let (target, label) = inside.split_once('|').unwrap_or((inside, inside));
            if let Some(media) = media.as_deref() {
                out.push_str(&jump_html(media.scene, target, label));
            } else {
                out.push_str(label.trim());
            }
            text = rest;
            continue;
        }
        let image = text.starts_with("![");
        if (image || first == b'[')
            && let Some((label, tail)) = text[if image { 2 } else { 1 }..].split_once("](")
            && !label.contains(['[', ']', '\n'])
            && let Some((reference, rest)) = tail.split_once(')')
        {
            let Some(media) = media.as_deref_mut() else {
                out.push_str(&render_inline(label, None, depth + 1));
                text = rest;
                continue;
            };
            if image {
                let reference = reference.trim().trim_matches(['<', '>']);
                let ext = reference
                    .rsplit('.')
                    .next()
                    .unwrap_or("")
                    .to_ascii_lowercase();
                let kind = match ext.as_str() {
                    "mp4" | "m4v" | "webm" | "mov" => Some("video"),
                    "mp3" | "wav" | "m4a" | "aac" | "ogg" | "flac" => Some("audio"),
                    _ => None,
                };
                if let Some(kind) = kind
                    && media_key(reference, media.refs).is_some()
                {
                    MediaBlock {
                        kind,
                        src: reference,
                        title: label,
                        ..Default::default()
                    }
                    .render(&mut out, media);
                } else if let Some(key) = media.refs[reference].as_str().or_else(|| {
                    reference
                        .strip_prefix("/api/assets/")
                        .or_else(|| reference.strip_prefix("assets/"))
                }) && let Some(data) = media.asset(key)
                {
                    write!(out, r#"<img alt="{}" src="{data}">"#, h(label)).unwrap();
                } else {
                    write!(out, r#"<span class="image-caption">{}</span>"#, h(label)).unwrap();
                }
            } else if let Some(target) = reference.strip_prefix("#atlas:") {
                out.push_str(&jump_html(media.scene, target, label));
            } else {
                out.push_str(&inline(label, media, depth + 1));
            }
            text = rest;
            continue;
        }
        let marker = ["**", "__", "~~", "*", "_"]
            .into_iter()
            .find(|m| text.starts_with(m));
        let ascii_word = |c: char| c.is_ascii_alphanumeric() || c == '_';
        if let Some(marker) = marker
            && let Some((inside, rest)) = text[marker.len()..].split_once(marker)
            && !inside.is_empty()
            && (html
                || !marker.starts_with('_')
                || (marker == "__" && !out.ends_with(ascii_word) && !rest.starts_with(ascii_word)))
        {
            let tag = match marker {
                "**" | "__" => "strong",
                "~~" => "del",
                _ => "em",
            };
            let body = render_inline(inside, media.as_deref_mut(), depth + 1);
            if html {
                write!(out, "<{tag}>{body}</{tag}>").unwrap();
            } else {
                out.push_str(&body);
            }
            text = rest;
        } else {
            out.push(char::from(first));
            text = &text[1..];
        }
    }
    out.push_str(&literal(text));
    out
}

fn markdown(out: &mut String, body: &str, media: &mut Media<'_>, width: f64) {
    // Match the Studio reader's final blank line when a fence is still open.
    let lines: Vec<_> = body
        .lines()
        .chain(body.ends_with('\n').then_some(""))
        .collect();
    blocks(out, &lines, media, width, 0);
}

fn blocks(out: &mut String, lines: &[&str], media: &mut Media<'_>, width: f64, depth: usize) {
    if depth >= 16 {
        out.push_str(&h(&lines.join("\n")));
        return;
    }
    let mut i = 0;
    while i < lines.len() {
        let line = lines[i];
        if line.trim().is_empty() {
            i += 1;
            continue;
        }
        if let Some((marker, language)) = md::fence(line) {
            let start = i + 1;
            i = start;
            while i < lines.len() && !md::closes(lines[i], marker) {
                i += 1;
            }
            if language == "atlas-media" && i < lines.len() {
                if let Some(block) = MediaBlock::parse(&lines[start..i]) {
                    block.render(out, media);
                } else {
                    out.push_str(r#"<span class="media-card">媒体来源不可用</span>"#);
                }
                i += 1;
                continue;
            }
            out.push_str("<pre><code");
            if let Some(label) = language.split_whitespace().next() {
                write!(out, r#" data-lang="{}""#, h(label)).unwrap();
            }
            write!(out, ">{}</code></pre>", h(&lines[start..i].join("\n"))).unwrap();
            i += 1;
        } else if i + 1 < lines.len() && line.contains('|') && md::table_separator(lines[i + 1]) {
            let start = i;
            i += 2;
            while i < lines.len()
                && lines[i].contains('|')
                && md::heading(lines[i]).is_none()
                && md::fence(lines[i]).is_none()
            {
                i += 1;
            }
            let rows = md::table_rows(&lines[start..i].join("\n"));
            let columns = md::table_weights(&rows, (width - 24.0).max(1.0));
            let sum = columns.iter().sum::<f64>();
            out.push_str("<div class=\"table-wrap\"><table><colgroup>");
            for width in columns {
                write!(out, r#"<col style="width:{:.3}%">"#, width * 100.0 / sum).unwrap();
            }
            out.push_str("</colgroup><thead>");
            for (row, cells) in rows.iter().enumerate() {
                if row == 1 {
                    out.push_str("<tbody>");
                }
                let tag = if row == 0 { "th" } else { "td" };
                out.push_str("<tr>");
                for cell in cells {
                    write!(out, "<{tag}>").unwrap();
                    if let Some((name, color)) =
                        md::status(cell.trim_matches(['[', ']', '【', '】']))
                            .filter(|_| !cell.starts_with("[["))
                    {
                        pill(out, name, color);
                    } else {
                        out.push_str(&inline(cell, media, 0));
                    }
                    write!(out, "</{tag}>").unwrap();
                }
                out.push_str("</tr>");
                if row == 0 {
                    out.push_str("</thead>");
                }
            }
            if rows.len() > 1 {
                out.push_str("</tbody>");
            }
            out.push_str("</table></div>");
        } else if let Some((level, label)) = md::heading(line) {
            let label = inline(label, media, 0);
            write!(out, "<h{level}>{label}</h{level}>").unwrap();
            i += 1;
        } else if let Some((indent, _)) = md::bullet(line) {
            let ordered = line.trim_start().starts_with(|c: char| c.is_ascii_digit());
            let tag = if ordered { "ol" } else { "ul" };
            write!(out, "<{tag}>").unwrap();
            while let Some((level, value)) = lines.get(i).and_then(|line| md::bullet(line)) {
                if level != indent
                    || lines[i]
                        .trim_start()
                        .starts_with(|c: char| c.is_ascii_digit())
                        != ordered
                {
                    break;
                }
                write!(out, "<li>{}", inline(value, media, 0)).unwrap();
                i += 1;
                let start = i;
                while i < lines.len()
                    && !lines[i].trim().is_empty()
                    && (lines[i].starts_with('\t')
                        || lines[i].len() - lines[i].trim_start_matches(' ').len() > indent)
                {
                    i += 1;
                }
                if i > start {
                    blocks(out, &lines[start..i], media, width, depth + 1);
                }
                out.push_str("</li>");
            }
            write!(out, "</{tag}>").unwrap();
        } else if line.trim_start().starts_with('>') {
            let mut quote = Vec::new();
            while let Some(row) = lines.get(i).and_then(|s| s.trim_start().strip_prefix('>')) {
                quote.push(row.strip_prefix(' ').unwrap_or(row));
                i += 1;
            }
            out.push_str("<blockquote>");
            blocks(out, &quote, media, width, depth + 1);
            out.push_str("</blockquote>");
        } else if matches!(line.trim(), "---" | "***" | "___") {
            out.push_str("<hr>");
            i += 1;
        } else {
            let start = i;
            i += 1;
            while let Some(next) = lines.get(i) {
                if next.trim().is_empty()
                    || md::heading(next).is_some()
                    || md::fence(next).is_some()
                    || md::bullet(next).is_some()
                    || next.trim_start().starts_with('>')
                    || matches!(next.trim(), "---" | "***" | "___")
                    || (next.contains('|')
                        && lines.get(i + 1).is_some_and(|row| md::table_separator(row)))
                {
                    break;
                }
                i += 1;
            }
            write!(
                out,
                "<p>{}</p>",
                inline(&lines[start..i].join("\n"), media, 0)
            )
            .unwrap();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fenced_code_escapes_language_and_text_without_adding_preview_controls() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Board").unwrap();
        let scene = Json::parse(
            r#"{"cards":[{"id":"code","title":"Code","display_markdown":"~~~a\"<& more info\n\n\t<tag> &  \n\n~~~\n\n~~~\nplain\n~~~\n\n~~~\nunfinished\n"}]}"#,
        )
        .unwrap();
        let html = render(&store, &scene);
        std::fs::remove_dir_all(root).unwrap();
        let (_, card) = html.split_once(r#"id="atlas-card-code""#).unwrap();
        let (preview, _) = card.split_once("</article>").unwrap();
        assert!(preview.contains(
            "<pre><code data-lang=\"a&quot;&lt;&amp;\">\n\t&lt;tag&gt; &amp;  \n</code></pre>"
        ));
        assert!(preview.contains("<pre><code>plain</code></pre>"));
        assert!(preview.contains("<pre><code>unfinished\n</code></pre>"));
        assert!(!preview.contains("code-block-wrap") && !preview.contains("code-copy-btn"));
    }

    #[test]
    fn reader_exports_one_hidden_reading_meta_between_header_and_body_and_hides_it_in_print() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Board").unwrap();
        let scene = Json::parse(
            r#"{"cards":[{"id":"one","title":"Observation","display_markdown":"Observation"}]}"#,
        )
        .unwrap();
        let html = render(&store, &scene);
        std::fs::remove_dir_all(root).unwrap();
        assert!(html.contains("<template><p>Observation</p></template>"));
        let dialog = html
            .split_once(r#"<dialog id="card-reader">"#)
            .unwrap()
            .1
            .split_once("</dialog>")
            .unwrap()
            .0;
        let meta = r#"<div id="reader-reading-meta" hidden></div>"#;
        assert_eq!(dialog.matches(meta).count(), 1);
        let (header, body) = dialog.split_once(meta).unwrap();
        assert!(header.contains(
            r#"<button id="reader-locate" type="button" aria-keyshortcuts="G">定位到画板 / Locate on board</button>"#
        ));
        assert!(header.contains(r#"id="reader-header""#));
        assert!(body.contains(r#"id="reader-body""#));
        let print = STYLE.split_once("@media print").unwrap().1;
        let rule = print
            .split_once("#reader-reading-meta")
            .unwrap()
            .1
            .split_once('}')
            .unwrap()
            .0;
        assert!(rule.contains("display:none"));
    }

    #[test]
    fn reader_exports_region_ids_and_a_hidden_bilingual_pager_inside_the_dialog() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Board").unwrap();
        let scene = Json::parse(
            r#"{"regions":[{"id":"a&b","title":"Field <notes>"}],"cards":[
                {"id":"one","parent_region_id":"a&b"},{"id":"two"}]}"#,
        )
        .unwrap();
        let html = render(&store, &scene);
        std::fs::remove_dir_all(root).unwrap();
        for (card, region) in [("one", "a&amp;b"), ("two", "")] {
            let (_, article) = html
                .split_once(&format!("id=\"atlas-card-{card}\""))
                .unwrap();
            assert!(
                article
                    .split_once('>')
                    .unwrap()
                    .0
                    .contains(&format!("data-region=\"{region}\""))
            );
        }
        assert!(html.contains(r#"id="atlas-region-a&amp;b""#));
        let dialog = html
            .split_once(r#"<dialog id="card-reader">"#)
            .unwrap()
            .1
            .split_once("</dialog>")
            .unwrap()
            .0;
        let (reader, pager) = dialog
            .split_once(r#"<footer id="reader-pager" hidden>"#)
            .unwrap();
        let (_, after_body) = reader
            .split_once(r#"<div id="reader-body"></div>"#)
            .unwrap();
        assert!(
            after_body
                .contains(r#"<button id="reader-top" type="button" hidden aria-keyshortcuts="T""#)
        );
        let (prev, rest) = pager.split_once(r#"<span id="reader-pos""#).unwrap();
        assert!(prev.contains(r#"id="reader-prev" type="button" aria-keyshortcuts="[" disabled>← 上一张 / Prev</button>"#));
        assert!(rest.contains(r#"id="reader-next" type="button" aria-keyshortcuts="]" disabled>下一张 / Next →</button>"#));
        assert!(rest.trim_end().ends_with("</footer>"));
        assert!(!html.contains(concat!("inner", "HTML")));
        let print = STYLE.split_once("@media print").unwrap().1;
        let dialog_rule = print
            .split_once(",dialog,")
            .unwrap()
            .1
            .split_once('}')
            .unwrap()
            .0;
        assert!(dialog_rule.contains("display:none"));
    }

    #[test]
    fn reader_exports_section_headings_and_a_screen_only_jump_bar_above_the_body() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Board").unwrap();
        let scene = Json::parse(
            r##"{"cards":[{"id":"short","title":"Short","display_markdown":"# One\n## Two"},
            {"id":"long","title":"Long","display_markdown":"# One\n## Two\n### <Three>"}]}"##,
        )
        .unwrap();
        let html = render(&store, &scene);
        std::fs::remove_dir_all(root).unwrap();
        for (id, count) in [("short", 2), ("long", 3)] {
            let body = html
                .split_once(&format!(r#"id="atlas-card-{id}""#))
                .unwrap()
                .1
                .split_once("</div>")
                .unwrap()
                .1
                .split_once("</article>")
                .unwrap()
                .0;
            assert_eq!(body.matches("</h").count(), count);
            assert!(body.contains("<h1>One</h1><h2>Two</h2>"));
        }
        assert!(html.contains("<h3>&lt;Three&gt;</h3>"));
        assert!(html.contains(
            r#"<nav id="reader-toc" class="reader-toc" hidden aria-label="卡片目录 / Card contents"></nav>
<div id="reader">"#
        ));
        let print = STYLE.split_once("@media print").unwrap().1;
        let rule = print
            .split_once("#reader-toc")
            .unwrap()
            .1
            .split_once('}')
            .unwrap()
            .0;
        assert!(rule.contains("display:none"));
    }

    #[test]
    fn quick_find_is_bilingual_hidden_until_used_and_omitted_from_print() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Board").unwrap();
        let html = store.export_html(None).unwrap();
        std::fs::remove_dir_all(root).unwrap();
        let aside = html
            .split_once("<aside>")
            .unwrap()
            .1
            .split_once("</aside>")
            .unwrap()
            .0;
        let (field, results) = aside
            .split_once(r#"<div id="search-results" hidden>"#)
            .unwrap();
        assert!(field.contains(r#"<input id="card-search" type="search""#));
        for attribute in ["aria-label", "placeholder"] {
            assert!(field.contains(&format!(r#"{attribute}="搜索卡片 / Find cards""#)));
        }
        assert!(results.contains("没有匹配的卡片 / No matching cards"));
        assert!(results.contains("{n} 张卡片 / {n} matches"));
        let print = STYLE.split_once("@media print").unwrap().1;
        for selector in ["#card-search", "#search-results"] {
            let rule = print
                .split_once(selector)
                .unwrap()
                .1
                .split_once('}')
                .unwrap()
                .0;
            assert!(rule.contains("display:none"));
        }
        assert!(!SCRIPT.contains(concat!("inner", "HTML")));
    }

    #[test]
    fn offline_media_embeds_workspace_bytes_and_only_emits_safe_actions() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Media").unwrap();
        store
            .connect()
            .unwrap()
            .batch("INSERT INTO canvas_view(id,title) VALUES ('board','Board')")
            .unwrap();
        std::fs::create_dir_all(root.join("assets")).unwrap();
        for name in ["clip.mp4", "poster.png", "sheet.pdf"] {
            std::fs::write(root.join("assets").join(name), b"sample").unwrap();
        }
        let blocks = [
            "kind: video\nfile: assets/clip.mp4\nposter: assets/poster.png\nduration: 12",
            "kind: audio\nsrc: https://example.org/clip.mp3",
            "kind: web\nurl: https://example.org/a?q=1&x=2\ntitle: <unsafe>\ncaption: <script>bad()</script>",
            "kind: file\nsrc: assets/sheet.pdf",
            "kind: file\nfile: /desktop/notes.md",
            "kind: web\nsrc: javascript:alert(1)",
            "kind: audio\nsrc: data:text/html,bad",
        ].map(|s| format!("~~~atlas-media\n{s}\n~~~")).join("\n\n");
        store
            .create_sticky_note("board", "Clips", &blocks, 0., 0.)
            .unwrap();
        let html = store.export_html(Some("board")).unwrap();
        let style = html
            .split_once("<style>")
            .unwrap()
            .1
            .split_once("</style>")
            .unwrap()
            .0;
        assert!(style.contains("@media print"));
        assert!(style.contains("@media (prefers-reduced-motion: reduce)"));
        for kind in ["video", "audio", "web", "file"] {
            assert!(html.contains(&format!("class=\"media-card media-{kind}\"")));
        }
        for value in [
            "data:video/mp4;base64,c2FtcGxl",
            "data:image/png;base64,c2FtcGxl",
            "data:application/octet-stream;base64,c2FtcGxl",
            ".PDF",
            "桌面本地文件",
            "&lt;unsafe&gt;",
            "&lt;script&gt;bad()&lt;/script&gt;",
            "https://example.org/a?q=1&amp;x=2",
            "rel=\"noreferrer noopener\"",
        ] {
            assert!(html.contains(value), "{value}");
        }
        for value in [
            "~~~atlas-media",
            "javascript:alert",
            "data:text/html,bad",
            "<script>bad()",
        ] {
            assert!(!html.contains(value), "{value}");
        }
        std::fs::remove_dir_all(root).unwrap();
    }
}
