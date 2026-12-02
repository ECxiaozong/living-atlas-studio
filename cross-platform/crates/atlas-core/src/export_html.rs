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
        let color = sections
            .get(card["parent_region_id"].text())
            .copied()
            .unwrap_or(COLORS[0]);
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
        write!(world,r#"<article class="{class}" id="{id}" tabindex="0" data-status="{status}" style="--mineral:{color};{geometry}"><div class="card-head"><h3>{title_html}</h3></div>"#).unwrap();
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
        if body != title {
            markdown(&mut world, body, &mut media, frame.w);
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
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>{title}</title><style>{STYLE}
.bar{{background-image:var(--bar-gradient),url(data:image/png;base64,{ridge});background-size:auto,auto 100%;background-position:right;background-repeat:no-repeat}}
</style></head><body>
<header class="bar"><button id="menu" aria-label="目录与批注" aria-expanded="true">☰</button><em>Living Atlas</em><strong>{title}</strong>
<div id="status-filters" role="group" aria-label="状态筛选">{filters}</div>
<button id="theme-toggle" type="button" aria-label="切换到暖夜深色" title="切换到暖夜深色" data-dark-label="切换到暖夜深色" data-light-label="切换到暖羊皮纸"><span class="theme-icon" aria-hidden="true"></span></button><button id="fit">全图</button></header>
<main><aside><div class="sidebar-head"><h2>目录</h2></div><input type="search" id="search" placeholder="搜索卡片" aria-label="搜索卡片">
<p id="status-count" role="status">{} 张卡片</p><nav>{nav}</nav><div id="results" aria-live="polite"></div>{drawer}</aside>
<div id="viewport"><div id="world" style="width:{width}px;height:{height}px">{world}</div><output></output></div></main>
<dialog><button id="close" aria-label="关闭">×</button><div id="reader"></div></dialog>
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

fn inline(mut text: &str, media: &mut Media<'_>, depth: usize) -> String {
    if depth >= 8 {
        return h(text);
    }
    let mut out = String::new();
    while let Some(at) = text.find(['\n', '\\', '!', '[', '`', '*', '_', '~']) {
        out.push_str(&h(&text[..at]));
        text = &text[at..];
        let first = text.as_bytes()[0];
        if first == b'\n' {
            out.push_str(if out.ends_with("  ") { "<br>" } else { "\n" });
            text = &text[1..];
            continue;
        }
        if first == b'\\' && text.as_bytes().get(1).is_some_and(u8::is_ascii_punctuation) {
            out.push_str(&h(&text[1..2]));
            text = &text[2..];
            continue;
        }
        if first == b'`' {
            let len = md::backtick_run(text);
            if let Some((code, rest)) = md::code_span(text, len) {
                write!(out, "<code>{}</code>", h(code)).unwrap();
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
            out.push_str(&jump_html(media.scene, target, label));
            text = rest;
            continue;
        }
        let image = text.starts_with("![");
        if (image || first == b'[')
            && let Some((label, tail)) = text[if image { 2 } else { 1 }..].split_once("](")
            && !label.contains(['[', ']', '\n'])
            && let Some((reference, rest)) = tail.split_once(')')
        {
            if image {
                let reference = reference.trim().trim_matches(['<', '>']);
                if let Some(key) = media.refs[reference].as_str().or_else(|| {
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
        if let Some(marker) = marker
            && let Some((inside, rest)) = text[marker.len()..].split_once(marker)
            && !inside.is_empty()
        {
            let tag = match marker {
                "**" | "__" => "strong",
                "~~" => "del",
                _ => "em",
            };
            let body = inline(inside, media, depth + 1);
            write!(out, "<{tag}>{body}</{tag}>").unwrap();
            text = rest;
        } else {
            out.push(char::from(first));
            text = &text[1..];
        }
    }
    out.push_str(&h(text));
    out
}

fn markdown(out: &mut String, body: &str, media: &mut Media<'_>, width: f64) {
    let lines: Vec<_> = body.lines().collect();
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
        if let Some((marker, _)) = md::fence(line) {
            let start = i + 1;
            i = start;
            while i < lines.len() && !md::closes(lines[i], marker) {
                i += 1;
            }
            write!(
                out,
                "<pre><code>{}</code></pre>",
                h(&lines[start..i].join("\n"))
            )
            .unwrap();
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
