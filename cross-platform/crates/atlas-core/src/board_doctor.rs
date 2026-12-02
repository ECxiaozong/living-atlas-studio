//! Board review and geometry from a single read-only SQLite snapshot.
use crate::{
    Error, Result,
    export::Rect,
    json::Json,
    plugins::Plugins,
    sqlite::Connection,
    store::{self, Store},
    widget,
};
use std::collections::{BTreeMap, HashMap, HashSet};

const STATUSES: [&str; 5] = ["核心", "已定稿", "待定", "风险", "砍项"];

pub struct DoctorReport {
    title: String,
    pub summary: Json,
}

impl Store {
    pub fn board_doctor(
        &self,
        canvas: Option<&str>,
        board: Option<&str>,
        plugins: &Plugins,
    ) -> Result<Json> {
        Ok(self.read_board_doctor(canvas, board, plugins)?.summary)
    }

    pub fn read_board_doctor(
        &self,
        canvas: Option<&str>,
        board: Option<&str>,
        plugins: &Plugins,
    ) -> Result<DoctorReport> {
        self.read_only()?.transaction(false, |db| {
            // A canvas ID and a Markdown board ID can both be used as a board selector.
            let selected_explicitly = canvas.is_some() || board.is_some();
            let (canvas, board) = match board {
                Some(id)
                    if db
                        .one(
                            "SELECT id FROM canvas_view WHERE id=? AND id<>'reading'",
                            &[id.into()],
                        )?
                        .is_some() =>
                {
                    if canvas.is_some_and(|canvas| canvas != id) {
                        return Err(Error::Missing("Board not found on this canvas".into()));
                    }
                    (id.to_owned(), None)
                }
                Some(id) => (board_canvas(db, canvas, id)?, board),
                None => (
                    canvas
                        .map(str::to_owned)
                        .map_or_else(|| store::scene_canvas(db), Ok)?,
                    None,
                ),
            };
            let view = db.one(
                "SELECT coalesce(json_extract(s.value_json,'$'), c.title) AS title
                 FROM canvas_view c LEFT JOIN workspace_settings s ON s.key='board.title.'||?
                 WHERE c.id=? AND c.id<>'reading'",
                &[board.into(), canvas.as_str().into()],
            )?;
            if view.is_none() && (!canvas.is_empty() || selected_explicitly) {
                return Err(Error::Missing("Board not found".into()));
            }
            Ok(DoctorReport {
                title: view.unwrap_or_default()["title"].text().to_owned(),
                summary: diagnose(db, self, plugins, &canvas, board)?,
            })
        })
    }
}

pub fn format_board_doctor_markdown(report: &DoctorReport) -> String {
    fn line(text: &str) -> String {
        text.split_whitespace().collect::<Vec<_>>().join(" ")
    }
    fn titled(text: &str) -> &str {
        if text.trim().is_empty() {
            "Untitled"
        } else {
            text
        }
    }
    fn bullet(fields: &[&str]) -> String {
        let parts: Vec<_> = fields
            .iter()
            .map(|field| line(field))
            .filter(|s| !s.is_empty())
            .collect();
        format!("- {}", parts.join(" · "))
    }
    fn section(heading: &str, bullets: Vec<String>, empty: &str) -> String {
        let body = if bullets.is_empty() {
            empty.to_owned()
        } else {
            bullets.join("\n")
        };
        format!("## {heading}\n\n{body}")
    }

    let summary = &report.summary;
    let count = |key: &str| summary["status_counts"][key].i64().unwrap_or(0);
    let decisions = summary["pending_and_risk_cards"]
        .array()
        .iter()
        .map(|card| {
            bullet(&[
                titled(card["title"].text()),
                card["region_title"].text(),
                if card["status"].text() == "风险" {
                    "Risk"
                } else {
                    "Pending"
                },
            ])
        })
        .collect();
    let marks = summary["unresolved_marks"].array().iter().map(|mark| {
        let kind = match mark["kind"].text() {
            "question" => "Needs review",
            "todo" => "Needs changes",
            "approved" => "Approved",
            "risk" => "Risk",
            other => other,
        };
        bullet(&[mark["note"].text(), mark["target_title"].text(), kind])
    });
    let sketches = summary["sketch_annotations"].array().iter().map(|note| {
        let card = note["target_card_title"].text();
        bullet(&[
            note["text"].text(),
            if card.trim().is_empty() {
                note["region_title"].text()
            } else {
                card
            },
        ])
    });
    let findings = summary["findings"]
        .array()
        .iter()
        .map(|issue| {
            let kind = match issue["kind"].text() {
                "overlapping_cards" => "Overlapping cards",
                "empty_region" => "Empty region",
                "ungrouped_card" => "Ungrouped card",
                "missing_widget_plugin" => "Bound plugin unavailable",
                "missing_widget_file" => "Bound file missing",
                "orphaned_mark" => "Review target deleted",
                other => other,
            };
            let detail = ["detail", "file", "plugin_id", "note", "related_card_title"]
                .iter()
                .map(|key| issue[*key].text())
                .find(|s| !s.trim().is_empty())
                .unwrap_or("");
            bullet(&[issue["title"].text(), kind, detail])
        })
        .collect();

    [
        format!("# {}", line(titled(&report.title))),
        format!(
            "Cards ({}) · Final {} · Pending {} · Risk {} · Cut {}",
            count("total"),
            count("已定稿"),
            count("待定"),
            count("风险"),
            count("砍项")
        ),
        section("Decisions", decisions, "No cards need a decision."),
        section(
            "Open Reviews",
            marks.chain(sketches).collect(),
            "No open reviews or sketch stickers.",
        ),
        section("Health", findings, "Board structure is healthy"),
    ]
    .join("\n\n")
        + "\n"
}

fn board_canvas(db: &Connection, canvas: Option<&str>, board: &str) -> Result<String> {
    let saved = store::setting(db, &format!("board.canvas.{board}"))?;
    let views = db.query(
        "SELECT DISTINCT view_id FROM placement WHERE view_id<>'reading'
        AND json_extract(reader_state_json,'$.board_id')=?",
        &[board.into()],
    )?;
    canvas
        .or(saved.as_str())
        .or_else(|| (views.len() == 1).then(|| views[0]["view_id"].text()))
        .filter(|id| saved.as_str().is_none_or(|saved| saved == *id))
        .filter(|id| {
            views.iter().any(|view| view["view_id"].text() == *id) || saved.as_str() == Some(*id)
        })
        .map(str::to_owned)
        .ok_or_else(|| Error::Missing("Board not found".into()))
}

fn diagnose(
    db: &Connection,
    store: &Store,
    plugins: &Plugins,
    canvas: &str,
    board: Option<&str>,
) -> Result<Json> {
    let all_cards = store::raw_cards(db, "view_id", canvas)?;
    let regions = store::regions(db, canvas)?;
    let regions_by_id: HashMap<_, _> = regions.iter().map(|r| (r["id"].text(), r)).collect();
    let mut occupied_on_canvas = HashSet::new();
    for row in &all_cards {
        add_ancestors(
            row["parent_region_id"].text(),
            &regions_by_id,
            &mut occupied_on_canvas,
        );
    }
    let shared = match board {
        Some(id) => db.one(
            "SELECT 1 FROM placement WHERE view_id=? AND json_extract(reader_state_json,'$.board_id')<>?
             UNION ALL SELECT 1 FROM workspace_settings WHERE key GLOB 'board.canvas.*'
                AND key<>? AND json_extract(value_json,'$')=? LIMIT 1",
            &[canvas.into(), id.into(), format!("board.canvas.{id}").into(), canvas.into()],
        )?.is_some(),
        None => false,
    };
    let cards = all_cards
        .into_iter()
        .map(|row| store::card(db, row))
        .collect::<Result<Vec<_>>>()?;
    let cards: Vec<_> = cards
        .into_iter()
        .filter(|card| board.is_none_or(|id| card["reader_state"]["board_id"].text() == id))
        .collect();
    let mut occupied = HashSet::new();
    let mut counts = BTreeMap::from([("total", cards.len()), ("无状态", 0)]);
    counts.extend(STATUSES.map(|status| (status, 0)));
    let mut pending = Vec::new();
    let mut findings = Vec::new();
    let mut installed = HashMap::new();
    for card in &cards {
        let id = card["id"].text();
        let region = regions_by_id.get(card["parent_region_id"].text());
        add_ancestors(
            card["parent_region_id"].text(),
            &regions_by_id,
            &mut occupied,
        );
        if region.is_none() {
            findings.push(finding("ungrouped_card", card, "card"));
        }

        let statuses: HashSet<_> = card["tags"]
            .array()
            .iter()
            .filter_map(|tag| match tag["name"].text() {
                "未定稿" | "待确认" => Some("待定"),
                "已确认" => Some("已定稿"),
                name if STATUSES.contains(&name) => Some(name),
                _ => None,
            })
            .collect();
        if statuses.is_empty() {
            *counts.get_mut("无状态").unwrap() += 1;
        }
        for status in &statuses {
            *counts.get_mut(status).unwrap() += 1;
        }
        let decision = if statuses.contains("待定") {
            Some("待定")
        } else if statuses.contains("风险")
            && !statuses.contains("已定稿")
            && !statuses.contains("砍项")
        {
            Some("风险")
        } else {
            None
        };
        if let Some(status) = decision {
            pending.push(Json::object([
                ("id", id.into()),
                ("title", card["title"].clone()),
                (
                    "region_title",
                    region.map_or(Json::Null, |r| r["title"].clone()),
                ),
                ("tags", card["tags"].clone()),
                ("status", status.into()),
                ("layout_revision", card["layout_revision"].clone()),
            ]));
        }

        let descriptor = &card["widget"];
        if let Some(plugin) = descriptor["plugin_id"].as_str() {
            if !*installed
                .entry(plugin)
                .or_insert_with(|| plugins.load(plugin).is_ok())
            {
                let mut issue = finding("missing_widget_plugin", card, "card");
                issue.set("plugin_id", plugin)?;
                findings.push(issue);
            }
            if let Some(file) = descriptor["file"].as_str()
                && !widget::bound_file(store, file).is_ok_and(|path| path.is_file())
            {
                let mut issue = finding("missing_widget_file", card, "card");
                issue.set("plugin_id", plugin)?;
                issue.set("file", file)?;
                findings.push(issue);
            }
        }
    }
    for region in &regions {
        if !occupied_on_canvas.contains(region["id"].text())
            && (!shared || within_regions(region, &regions_by_id, &occupied))
        {
            findings.push(finding("empty_region", region, "region"));
        }
    }
    overlaps(&cards, &mut findings)?;

    let targets: HashSet<_> = cards.iter().map(|card| card["id"].text()).collect();
    let mut marks = Vec::new();
    for mut mark in store::stored_marks(db)?
        .into_iter()
        .filter(|mark| !store::resolved(mark))
    {
        let id = mark["target_id"].text();
        if let Some(target) = store::review_target(db, id)? {
            if target["canvas_id"].text() != canvas
                || (board.is_some() && !targets.contains(id) && !occupied.contains(id))
            {
                continue;
            }
            mark.fields_mut()?.extend(target.fields().unwrap().clone());
            marks.push(mark);
        } else if !id.is_empty() && orphan_in_scope(db, &mark, canvas, board, shared)? {
            findings.push(Json::object([
                ("kind", "orphaned_mark".into()),
                ("mark_id", mark["id"].clone()),
                ("target_id", id.into()),
                ("title", mark["target_title"].clone()),
                ("note", mark["note"].clone()),
            ]));
        }
    }
    let sketches = store::sketches(db, canvas)?;
    let annotations = crate::export::sketch_annotations(sketches.array(), &cards, &regions)
        .into_iter()
        .filter(|note| {
            board.is_none()
                || targets.contains(note["target_card_id"].text())
                || occupied.contains(note["region_id"].text())
        })
        .collect::<Vec<_>>();
    Ok(Json::object([
        ("canvas_id", (!canvas.is_empty()).then_some(canvas).into()),
        ("board_id", board.into()),
        (
            "status_counts",
            Json::Object(
                counts
                    .into_iter()
                    .map(|(k, v)| (k.into(), v.into()))
                    .collect(),
            ),
        ),
        ("pending_and_risk_cards", pending.into()),
        ("unresolved_marks", marks.into()),
        ("sketch_annotations", annotations.into()),
        ("findings", findings.into()),
    ]))
}

fn add_ancestors<'a>(
    parent: &str,
    regions: &HashMap<&str, &'a Json>,
    occupied: &mut HashSet<&'a str>,
) {
    let mut ancestor = regions.get(parent);
    while let Some(region) = ancestor.filter(|r| occupied.insert(r["id"].text())) {
        ancestor = regions.get(region["parent_region_id"].text());
    }
}

fn within_regions(region: &Json, regions: &HashMap<&str, &Json>, scoped: &HashSet<&str>) -> bool {
    let mut chain = HashSet::new();
    add_ancestors(region["parent_region_id"].text(), regions, &mut chain);
    !scoped.is_disjoint(&chain)
}

fn orphan_in_scope(
    db: &Connection,
    mark: &Json,
    canvas: &str,
    board: Option<&str>,
    shared: bool,
) -> Result<bool> {
    let placement = db.one(
        "SELECT view_id, json_extract(reader_state_json,'$.board_id') AS board_id FROM placement WHERE id=?",
        &[mark["target_id"].clone()],
    )?.unwrap_or_default();
    let history = if placement == Json::Null && mark["canvas_id"] == Json::Null {
        db.one(
            "SELECT coalesce(json_extract(o.before_json,'$.view_id'),json_extract(o.after_json,'$.view_id')) AS view_id,
                coalesce(json_extract(o.before_json,'$.reader_state_json.board_id'),
                    json_extract(json_extract(o.before_json,'$.reader_state_json'),'$.board_id'),
                    json_extract(o.after_json,'$.reader_state_json.board_id'),
                    json_extract(json_extract(o.after_json,'$.reader_state_json'),'$.board_id')) AS board_id
             FROM change_operation o JOIN change_batch b ON b.id=o.batch_id
             WHERE o.target_kind='placement' AND o.target_id=?
             AND (json_type(o.before_json,'$.view_id')='text' OR json_type(o.after_json,'$.view_id')='text')
             ORDER BY coalesce(b.applied_at,b.created_at) DESC,o.rowid DESC LIMIT 1",
            &[mark["target_id"].clone()],
        )?.unwrap_or_default()
    } else {
        Json::Null
    };
    let known_canvas = placement["view_id"]
        .as_str()
        .or(mark["canvas_id"].as_str())
        .or(history["view_id"].as_str());
    let known_board = placement["board_id"]
        .as_str()
        .or(mark["board_id"].as_str())
        .or(history["board_id"].as_str());
    if board.is_some_and(|id| known_board.map_or(shared, |known| known != id)) {
        return Ok(false);
    }
    // Older marks did not persist a canvas ID. Use the active canvas only when
    // no placement or stored scope survives so the same orphan is not repeated on every tab.
    Ok(match (known_canvas, known_board) {
        (Some(id), _) => id == canvas,
        (None, Some(id)) => store::setting(db, &format!("board.canvas.{id}"))?.text() == canvas,
        (None, None) => store::scene_canvas(db)? == canvas,
    })
}

fn finding(kind: &str, item: &Json, target_kind: &str) -> Json {
    Json::object([
        ("kind", kind.into()),
        ("target_kind", target_kind.into()),
        ("target_id", item["id"].clone()),
        ("title", item["title"].clone()),
    ])
}

fn overlaps(cards: &[Json], findings: &mut Vec<Json>) -> Result<()> {
    let mut frames: Vec<_> = cards
        .iter()
        .map(|card| (Rect::of(card, "display_width", "display_height"), card))
        .collect();
    frames.sort_by(|(a, _), (b, _)| a.x.total_cmp(&b.x).then_with(|| a.y.total_cmp(&b.y)));
    for (index, &(frame, card)) in frames.iter().enumerate() {
        for &(next, other) in &frames[index + 1..] {
            if next.x >= frame.x + frame.w {
                break;
            }
            if frame.intersects(next) {
                let mut issue = finding("overlapping_cards", card, "card");
                issue.set("related_card_id", other["id"].clone())?;
                issue.set("related_card_title", other["title"].clone())?;
                findings.push(issue);
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn markdown_explains_empty_sections() {
        let report = DoctorReport {
            title: "  ".into(),
            summary: Json::object([]),
        };
        assert_eq!(
            format_board_doctor_markdown(&report),
            concat!(
                "# Untitled\n\nCards (0) · Final 0 · Pending 0 · Risk 0 · Cut 0\n\n",
                "## Decisions\n\nNo cards need a decision.\n\n",
                "## Open Reviews\n\nNo open reviews or sketch stickers.\n\n",
                "## Health\n\nBoard structure is healthy\n",
            )
        );
    }

    #[test]
    fn markdown_preserves_report_order_and_flattens_every_bullet() {
        let report = DoctorReport {
            title: " Team\r\n review ".into(),
            summary: Json::parse(r#"{
                "status_counts":{"total":5,"已定稿":2,"待定":1,"风险":1,"砍项":1},
                "pending_and_risk_cards":[{"title":"First\n card","region_title":"Group A","status":"待定"},{"status":"风险"}],
                "unresolved_marks":[{"note":"Check\r\n timing","target_title":"First card","kind":"todo"}],
                "sketch_annotations":[{"text":"Try\t again","region_title":"Group A"},{"text":"Sketch","target_card_title":"First card","region_title":"Group A"}],
                "findings":[{"title":"Source","kind":"missing_widget_file","file":"map.pdf","plugin_id":"reader"},{"kind":"overlapping_cards","related_card_title":"Other\n card"}]
            }"#).unwrap(),
        };
        assert_eq!(
            format_board_doctor_markdown(&report),
            concat!(
                "# Team review\n\nCards (5) · Final 2 · Pending 1 · Risk 1 · Cut 1\n\n",
                "## Decisions\n\n- First card · Group A · Pending\n- Untitled · Risk\n\n",
                "## Open Reviews\n\n- Check timing · First card · Needs changes\n",
                "- Try again · Group A\n- Sketch · First card\n\n",
                "## Health\n\n- Source · Bound file missing · map.pdf\n- Overlapping cards · Other card\n",
            )
        );
    }
}
