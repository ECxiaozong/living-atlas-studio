use crate::{
    Result,
    json::Json,
    store::{self, Store},
};
use std::{collections::HashSet, fmt::Write};

#[derive(Clone, Copy)]
pub(crate) struct Rect {
    pub(crate) x: f64,
    pub(crate) y: f64,
    pub(crate) w: f64,
    h: f64,
}

fn n(row: &Json, field: &str) -> f64 {
    row[field].f64().unwrap_or_default()
}

impl Rect {
    pub(crate) fn of(row: &Json, width: &str, height: &str) -> Self {
        Self {
            x: n(row, "x"),
            y: n(row, "y"),
            w: n(row, width),
            h: n(row, height),
        }
    }
    pub(crate) fn intersects(self, other: Self) -> bool {
        self.x < other.x + other.w
            && other.x < self.x + self.w
            && self.y < other.y + other.h
            && other.y < self.y + self.h
    }
    fn center(self) -> (f64, f64) {
        (self.x + self.w / 2.0, self.y + self.h / 2.0)
    }
}

pub(crate) fn sketch_annotations(sketches: &[Json], cards: &[Json], regions: &[Json]) -> Vec<Json> {
    let mut mapped = Vec::new();
    for sketch in sketches {
        let text = sketch["text"].text().trim();
        let Some(point) = sketch["points"].array().first() else {
            continue;
        };
        if sketch["kind"].text() != "text" || text.is_empty() {
            continue;
        }
        let font = sketch["fontSize"].f64().unwrap_or(17.0).max(1.0);
        let raw = sketch["text"].text();
        let width = raw
            .split('\n')
            .map(|line| {
                line.chars()
                    .map(|c| if c.is_ascii() { 0.58 } else { 1.0 })
                    .sum::<f64>()
            })
            .fold(0.0, f64::max);
        let bounds = Rect {
            x: n(point, "x"),
            y: n(point, "y"),
            w: (width * font).ceil(),
            h: (font * 1.2).ceil() * raw.split('\n').count() as f64,
        };
        let (cx, cy) = bounds.center();
        let nearest = cards
            .iter()
            .map(|card| {
                let frame = Rect::of(card, "display_width", "display_height");
                let overlap = frame.intersects(bounds);
                let (x, y) = if overlap {
                    frame.center()
                } else {
                    (
                        cx.clamp(frame.x, frame.x + frame.w),
                        cy.clamp(frame.y, frame.y + frame.h),
                    )
                };
                (card, overlap, (cx - x).hypot(cy - y))
            })
            .filter(|(_, overlap, distance)| *overlap || *distance <= 480.0)
            .min_by(|a, b| b.1.cmp(&a.1).then_with(|| a.2.total_cmp(&b.2)));
        let region = nearest
            .and_then(|(card, _, _)| regions.iter().find(|r| r["id"] == card["parent_region_id"]))
            .or_else(|| {
                regions
                    .iter()
                    .find(|r| Rect::of(r, "width", "height").intersects(bounds))
            });
        let relation = match nearest {
            Some((_, true, _)) => "overlap",
            Some(_) => "nearby",
            None => "free",
        };
        mapped.push(Json::object([
            ("id", sketch["id"].clone()),
            ("text", text.into()),
            ("ink", sketch["ink"].clone()),
            ("x", bounds.x.round().into()),
            ("y", bounds.y.round().into()),
            ("width", bounds.w.round().into()),
            ("height", bounds.h.round().into()),
            (
                "target_card_id",
                nearest.map(|(card, _, _)| card["id"].text()).into(),
            ),
            (
                "target_card_title",
                nearest
                    .map(|(card, _, _)| card["title"].as_str().unwrap_or("未命名内容"))
                    .into(),
            ),
            ("region_title", region.map(|r| r["title"].clone()).into()),
            ("region_id", region.map(|r| r["id"].clone()).into()),
            ("relation", relation.into()),
        ]));
    }
    mapped.sort_by(|a, b| {
        n(a, "y")
            .total_cmp(&n(b, "y"))
            .then_with(|| n(a, "x").total_cmp(&n(b, "x")))
            .then_with(|| a["id"].text().cmp(b["id"].text()))
    });
    mapped
}

impl Store {
    pub fn export_markdown(&self, action_items_only: bool) -> Result<String> {
        self.export_markdown_scoped(None, action_items_only)
    }

    pub fn export_markdown_scoped(
        &self,
        canvas: Option<&str>,
        action_items_only: bool,
    ) -> Result<String> {
        self.read_only()?.transaction(false, |db| {
            let workspace = store::workspace(db)?;
            let tabs = store::canvases(db)?;
            if let Some(id) = canvas
                && !tabs.iter().any(|tab| tab["id"].text() == id) {
                // Named boards can share a canvas. Export only this board's placements.
                let board = store::board_index(db)?.into_iter().find(|row| row["board_id"].text() == id)
                    .ok_or_else(|| crate::Error::Missing("Board not found".into()))?;
                if action_items_only {
                    return Err(crate::Error::Missing("Select a canvas for the action brief".into()));
                }
                let scene = store::scene(db, Some(board["canvas_id"].text()))?;
                let mut out = format!("# {}\n\n", heading(board["title"].text()));
                for card in scene["cards"].array().iter().filter(|c| c["reader_state"]["board_id"].text() == id) {
                    emit_card(&mut out, card);
                }
                return Ok(out);
            }
            let mut out = if action_items_only {
                format!("# 会议行动清单 · {}\n\n", heading(workspace["title"].text()))
            } else {
                format!("# {}\n\n", heading(workspace["title"].text()))
            };
            let mut has_actions = false;
            for tab in tabs.into_iter().filter(|tab| canvas.is_none_or(|id| tab["id"].text() == id)) {
                let scene = store::scene(db,Some(tab["id"].text()))?;
                if action_items_only {
                    has_actions |= emit_action_canvas(&mut out, &scene, &tab);
                    continue;
                }
                writeln!(out,"## {}\n",heading(tab["title"].text())).unwrap();
                metadata(&mut out,"canvas",&scene["canvas"]);
                let cards = scene["cards"].array();
                if cards.iter().any(cut) {
                    out.push_str("### 已砍项（请勿实现）\n\n[砍项] 是已排除的范围。以下对应正文仅供追溯，请勿纳入实现。\n\n");
                    for card in cards.iter().filter(|c| cut(c)) {
                        writeln!(out,"- [砍项] {}（{}）",heading(card["title"].text()),heading(card["id"].text())).unwrap();
                    }
                    out.push('\n');
                }
                let regions = scene["regions"].array();
                for region in regions {
                    writeln!(out,"### {}\n",heading(region["title"].as_str().unwrap_or("未命名分组"))).unwrap();
                    metadata(&mut out,"region",region);
                    for card in cards.iter().filter(|c| c["parent_region_id"] == region["id"]) {
                        emit_card(&mut out,card);
                    }
                }
                let ungrouped: Vec<_> = cards.iter().filter(|c| !regions.iter().any(|r| c["parent_region_id"] == r["id"])).collect();
                if !ungrouped.is_empty() { out.push_str("### 未分组\n\n"); }
                for card in ungrouped { emit_card(&mut out,card); }
                if !scene["edges"].array().is_empty() {
                    out.push_str("### 连线\n\n");
                    for edge in scene["edges"].array() { metadata(&mut out,"edge",edge); }
                }
                if !scene["marks"].array().is_empty() {
                    out.push_str("### 评审批注\n\n");
                    for mark in scene["marks"].array() { emit_mark(&mut out,mark); }
                }
                if !scene["sketches"].array().is_empty() {
                    out.push_str("### 手绘与贴纸\n\n");
                    for note in scene["sketch_annotations"].array() {
                        writeln!(out,"- ({}, {}) · `{}` · {}\n\n{}",n(note,"x"),n(note,"y"),note["relation"].text(),
                            heading(note["target_card_title"].as_str().or_else(||note["region_title"].as_str()).unwrap_or("画布")),note["text"].text()).unwrap();
                        metadata(&mut out,"sketch_annotation",note);
                    }
                    for sketch in scene["sketches"].array() { metadata(&mut out,"sketch",sketch); }
                }
            }
            if action_items_only {
                if !has_actions {
                    out.push_str("没有待定项、风险、砍项、未解决批注或手绘贴纸。\n");
                }
                return Ok(out);
            }
            if canvas.is_some() {
                return Ok(out);
            }
            let mut heading_written = false;
            for mark in store::stored_marks(db)? {
                if store::review_target(db,mark["target_id"].text())?.is_none() {
                    if !heading_written {
                        out.push_str("## 已移除对象的批注\n\n");
                        heading_written = true;
                    }
                    emit_mark(&mut out,&mark);
                }
            }
            Ok(out)
        })
    }
}

fn emit_action_canvas(out: &mut String, scene: &Json, tab: &Json) -> bool {
    let marks: Vec<_> = scene["marks"]
        .array()
        .iter()
        .filter(|mark| !store::resolved(mark))
        .collect();
    let stickers = scene["sketch_annotations"].array();
    let targets: HashSet<_> = marks
        .iter()
        .filter_map(|mark| mark["target_id"].as_str())
        .chain(
            stickers
                .iter()
                .filter_map(|note| note["target_card_id"].as_str()),
        )
        .collect();
    let cards: Vec<_> = scene["cards"]
        .array()
        .iter()
        .filter(|card| {
            targets.contains(card["id"].text())
                || card["tags"].array().iter().any(|tag| {
                    matches!(
                        tag["name"].text(),
                        "待定" | "未定稿" | "待确认" | "风险" | "砍项"
                    )
                })
        })
        .collect();
    if cards.is_empty() && marks.is_empty() && stickers.is_empty() {
        return false;
    }
    writeln!(out, "## {}\n", heading(tab["title"].text())).unwrap();
    let regions = scene["regions"].array();
    let mut groups = targets;
    groups.extend(
        cards
            .iter()
            .filter_map(|card| card["parent_region_id"].as_str()),
    );
    groups.extend(
        stickers
            .iter()
            .filter_map(|note| note["region_id"].as_str()),
    );
    // Keep enclosing groups for nested cards and stickers.
    loop {
        let before = groups.len();
        let parents: Vec<_> = regions
            .iter()
            .filter(|r| groups.contains(r["id"].text()))
            .filter_map(|r| r["parent_region_id"].as_str())
            .collect();
        groups.extend(parents);
        if groups.len() == before {
            break;
        }
    }
    for region in regions.iter().filter(|r| groups.contains(r["id"].text())) {
        writeln!(
            out,
            "### {}\n",
            heading(region["title"].as_str().unwrap_or("未命名分组"))
        )
        .unwrap();
        metadata(out, "region", region);
        for card in cards
            .iter()
            .filter(|card| card["parent_region_id"] == region["id"])
        {
            emit_card(out, card);
        }
    }
    let mut ungrouped = cards
        .into_iter()
        .filter(|c| !regions.iter().any(|r| c["parent_region_id"] == r["id"]))
        .peekable();
    if ungrouped.peek().is_some() {
        out.push_str("### 未分组\n\n");
    }
    for card in ungrouped {
        emit_card(out, card);
    }
    if !marks.is_empty() {
        out.push_str("### 未解决批注\n\n");
        for mark in marks {
            emit_mark(out, mark);
        }
    }
    if !stickers.is_empty() {
        out.push_str("### 手绘贴纸\n\n");
        for note in stickers {
            writeln!(
                out,
                "- {} · ({}, {}) · {}",
                note["text"].text().replace('\n', "\n  "),
                n(note, "x"),
                n(note, "y"),
                heading(
                    note["target_card_title"]
                        .as_str()
                        .or_else(|| note["region_title"].as_str())
                        .unwrap_or("画布")
                )
            )
            .unwrap();
        }
        out.push('\n');
    }
    true
}

fn heading(text: &str) -> String {
    text.lines()
        .collect::<Vec<_>>()
        .join(" ")
        .replace('\\', "\\\\")
        .replace('#', "\\#")
}

fn cut(card: &Json) -> bool {
    card["tags"]
        .array()
        .iter()
        .any(|tag| tag["name"].text() == "砍项")
}

fn emit_card(out: &mut String, card: &Json) {
    writeln!(
        out,
        "#### {}\n",
        heading(card["title"].as_str().unwrap_or("未命名内容"))
    )
    .unwrap();
    let mut fields = card.clone();
    fields.fields_mut().unwrap().retain(|k, _| {
        !matches!(
            k.as_str(),
            "saved_markdown" | "markdown" | "display_markdown" | "draft" | "question" | "ocr"
        )
    });
    metadata(out, "card", &fields);
    let tags: Vec<_> = card["tags"]
        .array()
        .iter()
        .map(|tag| format!("[{}]", heading(tag["name"].text())))
        .collect();
    if !tags.is_empty() {
        writeln!(out, "{}\n", tags.join(" ")).unwrap();
    }
    if cut(card) {
        out.push_str("> [砍项] 请勿实现。\n\n");
    }
    if let Some(question) = card["question"].as_str() {
        writeln!(out, "##### 问题\n\n{question}\n").unwrap();
    }
    let body = card["saved_markdown"].text();
    writeln!(out, "{body}\n").unwrap();
    if let Some(draft) = card["draft"].as_str().filter(|draft| *draft != body) {
        writeln!(out, "##### 草稿\n\n{draft}\n").unwrap();
    }
    if let Some(ocr) = card["ocr"].as_str().filter(|ocr| !ocr.is_empty()) {
        writeln!(out, "##### 识别文字\n\n{ocr}\n").unwrap();
    }
}

fn emit_mark(out: &mut String, mark: &Json) {
    let state = if store::resolved(mark) {
        "已解决"
    } else {
        "未解决"
    };
    writeln!(
        out,
        "#### {} · {}\n\n{}\n",
        heading(mark["target_title"].text()),
        state,
        mark["note"].text()
    )
    .unwrap();
    if let Some(text) = mark["resolution"].as_str() {
        writeln!(out, "**结论**\n\n{text}\n").unwrap();
    }
    metadata(out, "mark", mark);
}

fn metadata(out: &mut String, kind: &str, value: &Json) {
    let json = value
        .encode()
        .replace('<', "\\u003c")
        .replace('>', "\\u003e")
        .replace("--", "\\u002d\\u002d");
    writeln!(out, "<!-- atlas:{kind} {json} -->\n").unwrap();
}
