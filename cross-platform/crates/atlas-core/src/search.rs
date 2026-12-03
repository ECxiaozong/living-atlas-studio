//! Workspace-local lexical search over the current schema-v1 board content.
use crate::{
    Error, Result,
    board_markdown::single_line,
    json::Json,
    store::{self, Store},
};
use std::{collections::HashMap, fmt::Write, ops::Range};

pub const DEFAULT_LIMIT: usize = 50;
pub const MAX_LIMIT: usize = 500;

pub fn format_search_results_markdown(query: &str, results: &[Json]) -> String {
    let mut out = format!("# Search: {}\n\n", single_line(query));
    if results.is_empty() {
        out.push_str("No matches.\n");
        return out;
    }
    let count = results.len();
    let noun = if count == 1 { "match" } else { "matches" };
    writeln!(out, "{count} {noun}\n").unwrap();
    for result in results {
        let title = single_line(result["title"].text());
        let canvas = single_line(result["canvas_title"].text());
        let snippet = single_line(result["snippet"].text());
        let title = if title.is_empty() { "Untitled" } else { &title };
        let canvas = if canvas.is_empty() {
            "Untitled"
        } else {
            &canvas
        };
        writeln!(out, "- {title} · {canvas} — {snippet}").unwrap();
    }
    out
}

pub fn parse_limit(value: Option<&str>) -> Result<usize> {
    value
        .map(|text| {
            text.parse()
                .ok()
                .filter(|&limit| limit <= MAX_LIMIT)
                .ok_or_else(|| {
                    Error::Invalid(format!("Search limit must be between 0 and {MAX_LIMIT}"))
                })
        })
        .transpose()
        .map(|limit| limit.unwrap_or(DEFAULT_LIMIT))
}

impl Store {
    pub fn search_workspace(&self, query: &str, limit: usize) -> Result<Json> {
        self.search(query, limit, false)
    }

    /// Card-only search also includes the card's tags and region.
    pub fn search_cards(&self, query: &str, limit: usize) -> Result<Json> {
        self.search(query, limit, true)
    }

    fn search(&self, query: &str, limit: usize, cards_only: bool) -> Result<Json> {
        if query.chars().count() > 256 || query.contains('\0') || limit > MAX_LIMIT {
            return Err(Error::Invalid("Invalid search query or limit".into()));
        }
        let query = Query::new(query);
        if query.0.is_empty() || limit == 0 {
            return Ok(Vec::new().into());
        }
        self.read_only()?.transaction(false, |db| {
            let mut results = Vec::new();
            let marks = if cards_only {
                Vec::new()
            } else {
                store::enriched_marks(db)?
            };
            for canvas in store::canvases(db)? {
                let id = canvas["id"].text();
                let regions = store::regions(db, id)?;
                let mut region_counts = HashMap::new();
                for card in store::search_placements(db, id)? {
                    let state = Json::parse(card["reader_state_json"].text())?;
                    let region = regions.iter().find(|r| r["id"] == card["parent_region_id"]);
                    if let Some(region) = region.filter(|_| !cards_only) {
                        *region_counts.entry(region["id"].text()).or_insert(0_usize) += 1;
                    }
                    let hit = Hit {
                        kind: "card",
                        id: &card["id"],
                        title: &card["title"],
                        canvas: &canvas,
                        count: None,
                    };
                    let mut fields = vec![
                        (400, card["title"].text()),
                        (200, card["body"].text()),
                        (200, card["question"].text()),
                    ];
                    fields.extend(
                        state["tags"]
                            .array()
                            .iter()
                            .map(|tag| (300, tag["name"].text())),
                    );
                    fields.extend(region.map(|r| (280, r["title"].text())));
                    hit.push(&query, &fields, &mut results);
                }
                if cards_only {
                    continue;
                }
                for region in &regions {
                    Hit {
                        kind: "region",
                        id: &region["id"],
                        title: &region["title"],
                        canvas: &canvas,
                        count: Some(region_counts.get(region["id"].text()).copied().unwrap_or(0)),
                    }
                    .push(
                        &query,
                        &[(300, region["title"].text())],
                        &mut results,
                    );
                }
                for mark in marks
                    .iter()
                    .filter(|m| m["canvas_id"] == canvas["id"] && !store::resolved(m))
                {
                    Hit {
                        kind: "review_mark",
                        id: &mark["target_id"],
                        title: &mark["target_title"],
                        canvas: &canvas,
                        count: None,
                    }
                    .push_with_item(
                        &query,
                        &[(100, mark["note"].text())],
                        Some(&mark["id"]),
                        &mut results,
                    );
                }
                for sketch in store::sketches(db, id)?.array() {
                    if sketch["kind"].text() != "text" || sketch["points"].array().is_empty() {
                        continue;
                    }
                    let title: String = sketch["text"]
                        .text()
                        .split_whitespace()
                        .collect::<Vec<_>>()
                        .join(" ")
                        .chars()
                        .take(60)
                        .collect();
                    Hit {
                        kind: "sticker",
                        id: &sketch["id"],
                        title: &title.into(),
                        canvas: &canvas,
                        count: None,
                    }
                    .push(
                        &query,
                        &[(100, sketch["text"].text())],
                        &mut results,
                    );
                }
            }
            // Stable ties keep canvas and placement order.
            results.sort_by_cached_key(|hit| std::cmp::Reverse(hit["score"].i64()));
            results.truncate(limit);
            Ok(results.into())
        })
    }
}

struct Hit<'a> {
    kind: &'static str,
    id: &'a Json,
    title: &'a Json,
    canvas: &'a Json,
    count: Option<usize>,
}

impl Hit<'_> {
    fn push(&self, query: &Query, fields: &[(usize, &str)], results: &mut Vec<Json>) {
        self.push_with_item(query, fields, None, results);
    }

    fn push_with_item(
        &self,
        query: &Query,
        fields: &[(usize, &str)],
        item: Option<&Json>,
        results: &mut Vec<Json>,
    ) {
        let mut matched = vec![false; query.0.len()];
        let mut best = None;
        for &(weight, text) in fields {
            if text.is_empty() {
                continue;
            }
            let mut ranges = Vec::new();
            let mut count = 0;
            for (index, range) in query.matches(text).into_iter().enumerate() {
                if let Some(range) = range {
                    matched[index] = true;
                    ranges.push(range);
                    count += 1;
                }
            }
            let score = weight + count.min(98) + usize::from(text.eq_ignore_ascii_case(query.1));
            if count > 0
                && best
                    .as_ref()
                    .is_none_or(|(previous, _, _)| score > *previous)
            {
                best = Some((score, text, ranges));
            }
        }
        if !matched.into_iter().all(|yes| yes) {
            return;
        }
        if let Some((score, text, ranges)) = best {
            let (snippet, highlights) = snippet(text, ranges);
            let mut result = Json::object([
                ("kind", self.kind.into()),
                ("canvas_id", self.canvas["id"].clone()),
                ("canvas_title", self.canvas["title"].clone()),
                ("target_id", self.id.clone()),
                ("title", self.title.text().into()),
                ("snippet", snippet.into()),
                ("highlights", highlights.into()),
                ("score", score.into()),
            ]);
            if let Json::Object(fields) = &mut result {
                if let Some(item) = item {
                    fields.insert("item_id".into(), item.clone());
                }
                if let Some(count) = self.count {
                    fields.insert("count".into(), count.into());
                }
            }
            results.push(result);
        }
    }
}

struct Query<'a>(Vec<(bool, String)>, &'a str);

impl<'a> Query<'a> {
    fn new(input: &'a str) -> Self {
        let mut terms = Vec::new();
        for (han, _, token) in tokens(input) {
            let term = (han, token.to_lowercase());
            if !terms.contains(&term) {
                terms.push(term);
            }
        }
        Self(terms, input.trim())
    }

    fn matches(&self, text: &str) -> Vec<Option<Range<usize>>> {
        let mut matches = vec![None; self.0.len()];
        for (han, start, token) in tokens(text) {
            let folded = (!han && !token.is_ascii()).then(|| token.to_lowercase());
            for (index, (term_han, term)) in self.0.iter().enumerate() {
                if han != *term_han || matches[index].is_some() {
                    continue;
                }
                if han {
                    matches[index] = token
                        .find(term)
                        .map(|pos| start + pos..start + pos + term.len());
                } else if folded
                    .as_deref()
                    .map_or_else(|| token.eq_ignore_ascii_case(term), |folded| folded == term)
                {
                    matches[index] = Some(start..start + token.len());
                }
            }
            if matches.iter().all(Option::is_some) {
                break;
            }
        }
        matches
    }
}

fn tokens(text: &str) -> impl Iterator<Item = (bool, usize, &str)> {
    fn class(c: char) -> Option<bool> {
        match c {
            '\u{3400}'..='\u{4dbf}'
            | '\u{4e00}'..='\u{9fff}'
            | '\u{f900}'..='\u{faff}'
            | '\u{20000}'..='\u{323af}'
            | '〇' => Some(true),
            c if c.is_alphanumeric() => Some(false),
            _ => None,
        }
    }
    let mut chars = text.char_indices().peekable();
    std::iter::from_fn(move || {
        while let Some((start, c)) = chars.next() {
            let Some(kind) = class(c) else { continue };
            while chars.peek().is_some_and(|&(_, c)| class(c) == Some(kind)) {
                chars.next();
            }
            let end = chars.peek().map_or(text.len(), |&(offset, _)| offset);
            return Some((kind, start, &text[start..end]));
        }
        None
    })
}

// Highlights are half-open Unicode code-point ranges into the plain-text snippet.
fn snippet(text: &str, mut ranges: Vec<Range<usize>>) -> (String, Vec<Json>) {
    const WIDTH: usize = 120;
    ranges.sort_by_key(|r| r.start);
    let first = ranges[0].start;
    let start = text[..first]
        .char_indices()
        .rev()
        .nth(32)
        .map_or(0, |(i, _)| i);
    let end = text[start..]
        .char_indices()
        .nth(WIDTH)
        .map_or(text.len(), |(i, _)| start + i);
    let prefix = usize::from(start > 0);
    let mut highlights = Vec::new();
    let mut last = start;
    for range in ranges.into_iter().take_while(|r| r.start < end) {
        let begin = range.start.max(last);
        let finish = range.end.min(end);
        if finish > begin {
            highlights.push(Json::Array(vec![
                (prefix + text[start..begin].chars().count()).into(),
                (prefix + text[start..finish].chars().count()).into(),
            ]));
            last = finish;
        }
    }
    let mut snippet = if start > 0 {
        String::from("…")
    } else {
        String::new()
    };
    snippet.extend(
        text[start..end]
            .chars()
            .map(|c| if c.is_whitespace() { ' ' } else { c }),
    );
    if end < text.len() {
        snippet.push('…');
    }
    (snippet, highlights)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn markdown_preserves_result_order_and_flattens_multiline_fields() {
        let hits = Json::parse(
            r#"[
            {"title":"Field\nnotes", "canvas_title":"Board\tA", "snippet":" One\r\n\n  两 "},
            {"title":"Second", "canvas_title":"Board B", "snippet":"Three"}
        ]"#,
        )
        .unwrap();
        assert_eq!(
            format_search_results_markdown(" Field\nnotes ", hits.array()),
            "# Search: Field notes\n\n2 matches\n\n- Field notes · Board A — One 两\n- Second · Board B — Three\n"
        );
        assert_eq!(
            format_search_results_markdown("absent", &[]),
            "# Search: absent\n\nNo matches.\n"
        );
    }
}
