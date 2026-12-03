//! Read-only inventory of the public tags attached to card placements.
use crate::{
    Result,
    board_markdown::{single_line, status},
    json::Json,
};
use std::{
    cmp::Reverse,
    collections::{BTreeMap, HashMap, HashSet},
    fmt::Write,
};

const STATUSES: [&str; 4] = ["pending", "final", "risk", "cut"];
const CARD_ID_LIMIT: usize = 50;

fn status_key(name: &str) -> Option<&'static str> {
    match status(name).map(|(label, _)| label) {
        Some("待定") => Some("pending"),
        Some("已定稿") => Some("final"),
        Some("风险") => Some("risk"),
        Some("砍项") => Some("cut"),
        _ => STATUSES
            .into_iter()
            .find(|key| name.eq_ignore_ascii_case(key)),
    }
}

// The query supplies one row per visible placement in ascending ID order.
pub(crate) fn board_tags(canvas: &str, title: &str, cards: &[Json]) -> Result<Json> {
    let mut statuses = BTreeMap::new();
    let mut custom = HashMap::<String, (usize, Vec<Json>)>::new();
    let mut tagged = 0usize;
    for card in cards {
        let tags = Json::parse(card["tags"].text())?;
        let mut seen = HashSet::new();
        for tag in tags.array() {
            let name = tag["name"].text().trim();
            if name.is_empty()
                || tag["internal"].as_bool() == Some(true)
                || name.starts_with("__")
                || name
                    .split_once(':')
                    .is_some_and(|(prefix, _)| prefix.eq_ignore_ascii_case("internal"))
            {
                continue;
            }
            let status = status_key(name);
            if !seen.insert(status.unwrap_or(name)) {
                continue;
            }
            if let Some(key) = status {
                *statuses.entry(key).or_insert(0usize) += 1;
            } else {
                let (count, ids) = custom.entry(name.to_owned()).or_default();
                *count += 1;
                if ids.len() < CARD_ID_LIMIT {
                    ids.push(card["id"].clone());
                }
            }
        }
        tagged += usize::from(!seen.is_empty());
    }
    let mut custom: Vec<_> = custom.into_iter().collect();
    custom.sort_by_cached_key(|(name, (count, _))| {
        (Reverse(*count), name.to_lowercase(), name.clone())
    });
    let custom: Vec<_> = custom
        .into_iter()
        .map(|(name, (count, ids))| {
            Json::object([
                ("name", name.into()),
                ("card_count", count.into()),
                ("card_ids", ids.into()),
            ])
        })
        .collect();
    Ok(Json::object([
        ("canvas_id", canvas.into()),
        ("board_title", title.into()),
        ("total_tagged_cards", tagged.into()),
        ("unique_custom_tags", custom.len().into()),
        (
            "status_counts",
            Json::Object(
                statuses
                    .into_iter()
                    .map(|(k, v)| (k.to_owned(), v.into()))
                    .collect(),
            ),
        ),
        ("custom_tags", custom.into()),
    ]))
}

pub fn format_board_tags_markdown(report: &Json) -> String {
    let title = single_line(report["board_title"].text());
    let title = if title.is_empty() { "Untitled" } else { &title };
    let custom = report["custom_tags"].array();
    let tagged = report["total_tagged_cards"].i64().unwrap_or(0);
    let mut out = format!(
        "# Board Tags — {title}\n\nTagged cards: {tagged} · Unique custom tags: {}\n",
        custom.len()
    );
    let counts = &report["status_counts"];
    if counts.fields().is_some_and(|counts| !counts.is_empty()) {
        out.push_str("\n## Statuses\n\n");
        for key in STATUSES {
            if let Some(n) = counts[key].i64() {
                writeln!(out, "- {key}: {n}").unwrap();
            }
        }
    }
    if !custom.is_empty() {
        out.push_str("\n## Custom Tags\n\n");
        for tag in custom {
            writeln!(
                out,
                "- #{} ({})",
                single_line(tag["name"].text()),
                tag["card_count"].i64().unwrap_or(0)
            )
            .unwrap();
        }
    }
    if tagged == 0 {
        out.push_str("\nNo tags on this board.\n");
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aliases_share_counts_and_custom_tags_keep_full_counts_with_bounded_ids() {
        let mut cards = Vec::new();
        for i in 0..CARD_ID_LIMIT + 2 {
            cards.push(Json::object([
                ("id", format!("c-{i:03}").into()),
                ("tags", r#"[{"name":"todo"},{"name":"未定稿"},{"name":" PENDING "},{"name":"已确认"},{"name":"Final"},{"name":"风险"},{"name":"Risk"},{"name":"已砍项"},{"name":"CUT"},{"name":"Field"},{"name":"Field"},{"name":"internal:layout"},{"name":"__meta"},{"name":"Hidden","internal":true}]"#.into()),
            ]));
        }
        let report = board_tags("atlas", "Board", &cards).unwrap();
        assert_eq!(report["total_tagged_cards"], cards.len().into());
        for key in STATUSES {
            assert_eq!(report["status_counts"][key], cards.len().into());
        }
        let [tag] = report["custom_tags"].array() else {
            panic!("{report:?}")
        };
        assert_eq!(tag["name"].text(), "Field");
        assert_eq!(tag["card_count"], cards.len().into());
        let ids: Vec<_> = cards[..CARD_ID_LIMIT]
            .iter()
            .map(|c| c["id"].clone())
            .collect();
        assert_eq!(tag["card_ids"].array(), ids);
    }

    #[test]
    fn markdown_flattens_labels_and_omits_empty_sections() {
        let report = |tags: &str| {
            board_tags(
                "atlas",
                " Field\r\n notes ",
                &[Json::object([("id", "a".into()), ("tags", tags.into())])],
            )
            .unwrap()
        };
        for (tags, summary, body) in [
            (
                r#"[{"name":"INTERNAL:layout"},{"name":"  "}]"#,
                "0 · Unique custom tags: 0",
                "No tags on this board.\n",
            ),
            (
                r#"[{"name":"待确认"}]"#,
                "1 · Unique custom tags: 0",
                "## Statuses\n\n- pending: 1\n",
            ),
            (
                r#"[{"name":"Line\n break"}]"#,
                "1 · Unique custom tags: 1",
                "## Custom Tags\n\n- #Line break (1)\n",
            ),
        ] {
            assert_eq!(
                format_board_tags_markdown(&report(tags)),
                format!("# Board Tags — Field notes\n\nTagged cards: {summary}\n\n{body}")
            );
        }
    }
}
