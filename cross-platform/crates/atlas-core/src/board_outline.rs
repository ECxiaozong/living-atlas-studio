//! A placement-based outline of one canvas, read in a single SQLite snapshot.
use crate::{
    Result,
    export_html::plain_title,
    json::Json,
    mutations::{lifecycle, normalize_tags},
    store::{self, Store},
};
use std::{cmp::Ordering, collections::HashMap};

pub fn board_outline(store: &Store, canvas_id: Option<&str>, query: Option<&str>) -> Result<Json> {
    board_outline_filtered(store, canvas_id, query, false)
}

pub fn board_outline_filtered(
    store: &Store,
    canvas_id: Option<&str>,
    query: Option<&str>,
    only_open_reviews: bool,
) -> Result<Json> {
    Ok(read_board_outline(store, canvas_id, query, only_open_reviews)?.summary)
}

pub struct BoardOutline {
    board_title: String,
    query: String,
    only_open_reviews: bool,
    summary: Json,
}

pub fn read_board_outline(
    store: &Store,
    canvas_id: Option<&str>,
    query: Option<&str>,
    only_open_reviews: bool,
) -> Result<BoardOutline> {
    store.read_only()?.transaction(false, |db| {
        let canvas = match canvas_id {
            Some(id) => id.to_owned(),
            None => store::scene_canvas(db)?,
        };
        let board = db.one(
            "SELECT title FROM canvas_view WHERE id=? AND id<>'reading'",
            &[canvas.as_str().into()],
        )?;
        if canvas_id.is_some() && board.is_none() {
            return Err(crate::Error::Missing("Board not found".into()));
        }
        let mut regions = store::regions(db, &canvas)?;
        let mut cards = store::placement_summaries(db, &canvas)?;
        regions.sort_by(reading_order);
        cards.sort_by(reading_order);

        let mut open = HashMap::new();
        for mark in store::stored_marks(db)? {
            if !store::resolved(&mark) {
                *open
                    .entry(mark["target_id"].text().to_owned())
                    .or_insert(0usize) += 1;
            }
        }

        let mut groups: HashMap<&str, Vec<Json>> = regions
            .iter()
            .map(|r| (r["id"].text(), Vec::new()))
            .collect();
        let mut loose = Vec::new();
        for card in cards {
            if let Some(group) = card["parent_region_id"]
                .as_str()
                .and_then(|id| groups.get_mut(id))
            {
                group.push(card);
            } else {
                loose.push(card);
            }
        }
        let mut loose_id = String::from("outline.loose");
        while groups.contains_key(loose_id.as_str()) {
            loose_id.push('.');
        }

        let term = fold(query.unwrap_or_default().trim());
        let mut sections = Vec::new();
        let (mut region_count, mut card_count, mut open_review_count) = (0usize, 0usize, 0usize);
        let region_groups = regions.iter().map(|region| {
            let id = region["id"].text();
            (
                id,
                Some(id),
                region["title"].as_str().unwrap_or("Untitled"),
                groups.remove(id).unwrap(),
            )
        });
        let loose_group =
            (!loose.is_empty()).then_some((loose_id.as_str(), None, "Loose Cards", loose));
        for (id, region, title, members) in region_groups.chain(loose_group) {
            let whole_section = term.is_empty()
                || fold(title).contains(&term)
                || (region.is_none() && "未分组卡片".contains(&term));
            let mut rows = Vec::new();
            let mut reviews = region.and_then(|id| open.get(id)).copied().unwrap_or(0);
            for card in members {
                let count = open.get(card["id"].text()).copied().unwrap_or(0);
                if only_open_reviews && count == 0 {
                    continue;
                }
                if let Some(row) = card_row(&card, count, if whole_section { "" } else { &term }) {
                    reviews += count;
                    rows.push(row);
                }
            }
            if !rows.is_empty() || (whole_section && (!only_open_reviews || reviews > 0)) {
                region_count += usize::from(region.is_some());
                card_count += rows.len();
                open_review_count += reviews;
                sections.push(Json::object([
                    ("id", id.into()),
                    ("region_id", region.into()),
                    ("title", title.into()),
                    ("open_review_count", reviews.into()),
                    ("cards", rows.into()),
                ]));
            }
        }
        let summary = Json::object([
            ("region_count", region_count.into()),
            ("card_count", card_count.into()),
            ("open_review_count", open_review_count.into()),
            ("sections", sections.into()),
        ]);
        Ok(BoardOutline {
            board_title: board.unwrap_or_default()["title"].text().to_owned(),
            query: query.unwrap_or_default().to_owned(),
            only_open_reviews,
            summary,
        })
    })
}

pub fn format_board_outline_markdown(outline: &BoardOutline) -> String {
    fn line(value: &str) -> String {
        value.split_whitespace().collect::<Vec<_>>().join(" ")
    }
    fn title(value: &str) -> String {
        let text = line(value);
        if text.is_empty() {
            "Untitled".into()
        } else {
            text
        }
    }
    fn count(n: i64, label: &str) -> String {
        format!("{n} {label}{}", if n == 1 { "" } else { "s" })
    }

    let summary = &outline.summary;
    let mut caption = vec![
        count(summary["region_count"].i64().unwrap_or(0), "region"),
        count(summary["card_count"].i64().unwrap_or(0), "card"),
        count(
            summary["open_review_count"].i64().unwrap_or(0),
            "open review",
        ),
    ];
    let query = line(&outline.query);
    if !query.is_empty() {
        caption.push(format!("Filter “{query}”"));
    }
    if outline.only_open_reviews {
        caption.push("Open reviews only".into());
    }
    let mut blocks = vec![
        format!("# {}", title(&outline.board_title)),
        caption.join(" · "),
    ];
    for section in summary["sections"].array() {
        let mut heading = format!("## {}", title(section["title"].text()));
        let reviews = section["open_review_count"].i64().unwrap_or(0);
        if reviews > 0 {
            heading.push_str(&format!(" · {}", count(reviews, "open review")));
        }
        blocks.push(heading);
        let mut bullets = Vec::new();
        for card in section["cards"].array() {
            // Status is derived from the stored tags and already appears in this list.
            let tags: Vec<_> = card["tags"]
                .array()
                .iter()
                .map(|tag| line(tag.text()))
                .filter(|tag| !tag.is_empty())
                .collect();
            let mut parts = vec![
                title(card["title"].text()),
                if tags.is_empty() {
                    "No status".into()
                } else {
                    tags.join(", ")
                },
            ];
            let reviews = card["open_review_count"].i64().unwrap_or(0);
            if reviews > 0 {
                parts.push(count(reviews, "open review"));
            }
            bullets.push(format!("- {}", parts.join(" · ")));
        }
        if !bullets.is_empty() {
            blocks.push(bullets.join("\n"));
        }
    }
    blocks.join("\n\n") + "\n"
}

fn card_row(card: &Json, reviews: usize, term: &str) -> Option<Json> {
    let tags = normalize_tags(card["reader_state"]["tags"].array());
    let names: Vec<&str> = tags.iter().filter_map(|tag| tag["name"].as_str()).collect();
    let stored_title = card["title"].as_str().unwrap_or("Untitled");
    let state = &card["reader_state"];
    let title = if state["presentation"].as_str().is_some() {
        plain_title(stored_title)
    } else if let Some(page) = state["pdf_page"]["index"]
        .i64()
        .and_then(|n| n.checked_add(1))
    {
        let label = state["pdf_page"]["label"].text();
        if label.is_empty() || label == page.to_string() {
            format!("{stored_title} · Page {page}")
        } else {
            format!("{stored_title} · Sheet {page} · Page {label}")
        }
    } else {
        stored_title.to_owned()
    };
    if !term.is_empty()
        && !fold(&title).contains(term)
        && !names.iter().any(|name| {
            fold(name).contains(term) || english_tag(name).is_some_and(|label| label.contains(term))
        })
    {
        return None;
    }
    let status = if names.contains(&"风险") {
        Some("风险")
    } else {
        names
            .iter()
            .copied()
            .find(|name| lifecycle(name))
            .or_else(|| names.contains(&"核心").then_some("核心"))
    };
    Some(Json::object([
        ("id", card["id"].clone()),
        ("title", title.into()),
        ("status", status.into()),
        ("open_review_count", reviews.into()),
        (
            "tags",
            names.into_iter().map(Json::from).collect::<Vec<_>>().into(),
        ),
    ]))
}

fn reading_order(a: &Json, b: &Json) -> Ordering {
    for axis in ["y", "x"] {
        let order = a[axis]
            .f64()
            .partial_cmp(&b[axis].f64())
            .unwrap_or(Ordering::Equal);
        if order != Ordering::Equal {
            return order;
        }
    }
    a["id"].text().cmp(b["id"].text())
}

// Unicode Halfwidth and Fullwidth Forms. Limit compatibility mappings to width
// variants so unrelated characters such as circled digits retain their identity.
fn fold_width(ch: char) -> char {
    let (start, replacements) = match ch {
        '　' => return ' ',
        '！'..='～' => return char::from_u32(ch as u32 - 0xfee0).unwrap(),
        '｟'..='｠' => ('｟', "⦅⦆"),
        '｡'..='ﾟ' => (
            '｡',
            "。「」、・ヲァィゥェォャュョッーアイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワン゙゚",
        ),
        'ﾠ'..='ﾾ' => ('ﾠ', "ᅠᄀᄁᆪᄂᆬᆭᄃᄄᄅᆰᆱᆲᆳᆴᆵᄚᄆᄇᄈᄡᄉᄊᄋᄌᄍᄎᄏᄐᄑᄒ"),
        'ￂ'..='ￇ' => ('ￂ', "ᅡᅢᅣᅤᅥᅦ"),
        'ￊ'..='ￏ' => ('ￊ', "ᅧᅨᅩᅪᅫᅬ"),
        'ￒ'..='ￗ' => ('ￒ', "ᅭᅮᅯᅰᅱᅲ"),
        'ￚ'..='ￜ' => ('ￚ', "ᅳᅴᅵ"),
        '￠'..='￦' => ('￠', "¢£¬¯¦¥₩"),
        '￨'..='￮' => ('￨', "│←↑→↓■○"),
        _ => return ch,
    };
    replacements
        .chars()
        .nth((ch as u32 - start as u32) as usize)
        .unwrap()
}

fn fold(value: &str) -> String {
    let mut folded = String::with_capacity(value.len());
    for ch in value.chars().map(fold_width) {
        // A halfwidth voiced kana occupies two code points, e.g. ｶﾞ and ガ.
        let bases = match ch {
            '\u{3099}' => {
                "ウカキクケコサシスセソタチツテトハヒフヘホワヰヱヲヽうかきくけこさしすせそたちつてとはひふへほゝ"
            }
            '\u{309a}' => "ハヒフヘホはひふへほ",
            _ => "",
        };
        if !bases.is_empty()
            && let Some(base) = folded.chars().next_back()
            && let Some(index) = bases.chars().position(|c| c == base)
        {
            let voiced = if ch == '\u{3099}' {
                "ヴガギグゲゴザジズゼゾダヂヅデドバビブベボヷヸヹヺヾゔがぎぐげござじずぜぞだぢづでどばびぶべぼゞ"
            } else {
                "パピプペポぱぴぷぺぽ"
            };
            folded.pop();
            folded.push(voiced.chars().nth(index).unwrap());
        } else {
            folded.extend(ch.to_lowercase());
        }
    }
    folded
}

// BoardTag.displayName also participates in macOS outline searches.
fn english_tag(name: &str) -> Option<&'static str> {
    Some(match name {
        "核心机制" => "core mechanic",
        "待定" => "pending",
        "未定稿" => "draft",
        "待确认" => "needs confirmation",
        "已定稿" => "finalized",
        "风险" => "risk",
        "核心" => "core",
        "砍项" => "cut",
        "去重" => "deduplicate",
        "边界" => "boundary",
        "知识锁" => "knowledge gate",
        "联动" => "interaction",
        "进阶" => "advanced",
        "已确认" => "confirmed",
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn markdown_keeps_headings_and_card_metadata_on_single_lines() {
        let outline = BoardOutline {
            board_title: " \n ".into(),
            query: "  rock\n samples  ".into(),
            only_open_reviews: true,
            summary: Json::parse(r#"{
                "region_count": 1, "card_count": 1, "open_review_count": 3,
                "sections": [
                    {"title":"North\r\n ridge","open_review_count":1,"cards":[]},
                    {"title":"Loose Cards","open_review_count":2,"cards":[
                        {"title":"Core\n sample","tags":["风险","Field\n notes"],"open_review_count":2}
                    ]}
                ]
            }"#).unwrap(),
        };
        assert_eq!(
            format_board_outline_markdown(&outline),
            concat!(
                "# Untitled\n\n1 region · 1 card · 3 open reviews · Filter “rock samples” · Open reviews only\n\n",
                "## North ridge · 1 open review\n\n## Loose Cards · 2 open reviews\n\n",
                "- Core sample · 风险, Field notes · 2 open reviews\n"
            )
        );
    }
}
