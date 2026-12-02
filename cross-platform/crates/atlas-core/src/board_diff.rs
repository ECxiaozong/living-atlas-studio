//! Reconstruct board snapshots from the schema v1 journal without changing the workspace.
use crate::{
    Error, Result, board_markdown,
    json::Json,
    sha256,
    sqlite::Connection,
    store::{self, Store},
};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

const BATCH_COLUMNS: &str =
    "b.id,b.summary,b.status,b.created_at,b.applied_at,b.rollback_of_batch_id,
    (SELECT count(*) FROM change_operation WHERE batch_id=b.id) AS op_count";

/// Select a single applied batch or the net changes on a board since an applied batch.
pub enum DiffQuery<'a> {
    Batch(&'a str),
    Since {
        batch: &'a str,
        board: Option<&'a str>,
    },
}

impl<'a> DiffQuery<'a> {
    pub fn new(
        batch: Option<&'a str>,
        since: Option<&'a str>,
        board: Option<&'a str>,
    ) -> Result<Self> {
        match (batch, since, board) {
            (Some(id), None, None) if !id.trim().is_empty() => Ok(Self::Batch(id)),
            (None, Some(batch), board)
                if !batch.trim().is_empty() && board.is_none_or(|id| !id.trim().is_empty()) =>
            {
                Ok(Self::Since { batch, board })
            }
            _ => Err(Error::Invalid(
                "Specify either a batch or a since batch with an optional board ID".into(),
            )),
        }
    }
}

impl Store {
    pub fn list_batches(&self, limit: usize) -> Result<Vec<Json>> {
        self.connect()?.query(&format!("SELECT {BATCH_COLUMNS},
            b.status='applied' AND b.rollback_of_batch_id IS NULL
                AND EXISTS (SELECT 1 FROM change_operation WHERE batch_id=b.id)
                AND NOT EXISTS (SELECT 1 FROM change_operation WHERE batch_id=b.id
                    AND NOT ({rollback})) AS can_rollback
            FROM change_batch b WHERE b.applied_at IS NOT NULL AND b.status IN ('applied','rolled_back')
            ORDER BY julianday(b.applied_at) DESC,b.rowid DESC LIMIT ?", rollback=crate::board_history::ROLLBACK_OPERATION), &[limit.into()])?
            .into_iter().map(batch_metadata).collect()
    }

    pub fn board_diff(&self, query: DiffQuery<'_>) -> Result<Json> {
        match query {
            DiffQuery::Batch(id) => self.batch_diff(id),
            DiffQuery::Since { batch, board } => self.diff_since(batch, board),
        }
    }

    pub fn batch_diff(&self, id: &str) -> Result<Json> {
        self.connect()?
            .transaction(false, |db| revision_diff(db, id, false, None))
    }

    pub fn diff_since(&self, id: &str, board: Option<&str>) -> Result<Json> {
        self.connect()?
            .transaction(false, |db| revision_diff(db, id, true, board))
    }
}

fn batch_metadata(mut batch: Json) -> Result<Json> {
    let summary = batch["summary"]
        .text()
        .trim_start_matches("图谱整理 · ")
        .to_owned();
    let applied = batch["applied_at"].clone();
    batch.set("summary", summary)?;
    batch.set("appliedAt", applied)?;
    if let Some(flag) = batch["can_rollback"].i64() {
        batch.set("can_rollback", flag != 0)?;
    }
    Ok(batch)
}

const TABLES: [&str; 6] = [
    "placement",
    "content_node",
    "region",
    "topic",
    "workspace_settings",
    "semantic_relation",
];
type Rows = BTreeMap<String, Json>;

#[derive(Clone)]
struct State(BTreeMap<&'static str, Rows>);

struct Edit {
    table: &'static str,
    id: String,
    before: Option<Json>,
    after: Option<Json>,
}

impl State {
    fn read(db: &Connection) -> Result<Self> {
        let mut tables = BTreeMap::new();
        for table in TABLES {
            let sql = match table {
                "workspace_settings" => "SELECT key AS id,value_json FROM workspace_settings WHERE key GLOB 'region.title.*'
                    OR key GLOB 'edge.label.*' OR key GLOB 'view.map.relation-pair.*' OR key GLOB 'board.title.*'
                    OR key GLOB 'board.canvas.*'".into(),
                "content_node" | "semantic_relation" => {
                    let columns = if table == "content_node" { "id,title" } else { "id" };
                    format!("SELECT {columns},current_version_id,deleted_at FROM {table}")
                }
                _ => format!("SELECT * FROM {table}"),
            };
            let rows = db
                .query(&sql, &[])?
                .into_iter()
                .map(|row| (row["id"].text().to_owned(), row))
                .collect();
            tables.insert(table, rows);
        }
        Ok(Self(tables))
    }

    fn apply(&mut self, edit: &Edit, forward: bool) {
        let (previous, next) = if forward {
            (&edit.before, &edit.after)
        } else {
            (&edit.after, &edit.before)
        };
        let rows = self.0.get_mut(edit.table).expect("known journal table");
        match next {
            Some(value) if previous.is_none() => {
                rows.insert(edit.id.clone(), value.clone());
            }
            Some(value) => {
                let entry = rows
                    .entry(edit.id.clone())
                    .or_insert_with(|| Json::object([]));
                entry
                    .fields_mut()
                    .expect("row object")
                    .extend(value.fields().expect("patch object").clone());
            }
            None => {
                rows.remove(&edit.id);
            }
        }
    }

    fn setting(&self, key: &str) -> Json {
        self.0["workspace_settings"]
            .get(key)
            .and_then(|row| Json::parse(row["value_json"].text()).ok())
            .unwrap_or_default()
    }

    fn cards(&self, other_targets: &Rows) -> Rows {
        self.0["placement"]
            .iter()
            .filter_map(|(id, row)| {
                let kind = row["target_kind"].as_str()?;
                let canvas = row["view_id"].as_str().filter(|id| *id != "reading")?;
                let target = row[&format!("{kind}_id")].as_str()?;
                let node = match kind {
                    "content" => self.0["content_node"].get(target)?,
                    "turn" => self.0["content_node"]
                        .get(other_targets.get(target)?["question_node_id"].text())?,
                    "document" => other_targets.get(target)?,
                    _ => return None,
                };
                if node["deleted_at"] != Json::Null {
                    return None;
                }
                let reader = Json::parse(row["reader_state_json"].text()).unwrap_or_default();
                let tags: Vec<_> = reader["tags"]
                    .array()
                    .iter()
                    .filter(|tag| board_markdown::status(tag["name"].text()).is_some())
                    .cloned()
                    .collect();
                Some((
                    id.clone(),
                    Json::object([
                        ("id", id.as_str().into()),
                        ("canvasID", canvas.into()),
                        ("targetID", target.into()),
                        (
                            "title",
                            node["title"]
                                .as_str()
                                .filter(|title| !title.is_empty())
                                .unwrap_or("未命名卡片")
                                .into(),
                        ),
                        ("statusTags", tags.into()),
                        ("regionID", row["parent_region_id"].clone()),
                        ("location", location(row)),
                        ("kind", kind.into()),
                        ("boardID", reader["board_id"].clone()),
                        (
                            "version",
                            if kind == "content" {
                                node["current_version_id"].clone()
                            } else {
                                Json::Null
                            },
                        ),
                    ]),
                ))
            })
            .collect()
    }

    fn board_regions<'a>(&'a self, cards: &'a Rows, scope: &mut HashSet<&'a str>) {
        for card in cards.values() {
            let mut parent = card["regionID"].as_str();
            while let Some(id) = parent.filter(|id| scope.insert(*id)) {
                parent = self.0["region"]
                    .get(id)
                    .and_then(|row| row["parent_region_id"].as_str());
            }
        }
    }

    fn regions(&self, scope: Option<&HashSet<&str>>, canvas: Option<&str>) -> Rows {
        self.0["region"]
            .iter()
            .filter_map(|(id, row)| {
                let view = row["view_id"].as_str()?;
                if view == "reading"
                    || canvas.is_some_and(|canvas| canvas != view)
                    || scope.is_some_and(|ids| !ids.contains(id.as_str()))
                {
                    return None;
                }
                let setting = self.setting(&format!("region.title.{id}"));
                let title = setting
                    .as_str()
                    .or_else(|| {
                        self.0["topic"]
                            .get(row["topic_id"].text())
                            .and_then(|topic| topic["title"].as_str())
                    })
                    .unwrap_or("未命名分组");
                Some((
                    id.clone(),
                    Json::object([
                        ("id", id.as_str().into()),
                        ("canvasID", view.into()),
                        ("title", title.into()),
                    ]),
                ))
            })
            .collect()
    }
}

fn location(row: &Json) -> Json {
    Json::object([
        ("x", row["x"].f64().unwrap_or_default().into()),
        ("y", row["y"].f64().unwrap_or_default().into()),
    ])
}

fn retained_setting(id: &str) -> bool {
    [
        "region.title.",
        "edge.label.",
        "view.map.relation-pair.",
        "board.title.",
        "board.canvas.",
    ]
    .iter()
    .any(|prefix| id.starts_with(prefix))
}

fn decode_edit(row: &Json, live: &State, hints: &HashMap<String, String>) -> Result<Option<Edit>> {
    let kind = row["target_kind"].text();
    let id = row["target_id"].text();
    let operation = row["operation_type"].text();
    let decode = |key: &str| -> Result<Option<Json>> {
        let value = row[key]
            .as_str()
            .map(Json::parse)
            .transpose()?
            .filter(|value| *value != Json::Null);
        if value.as_ref().is_some_and(|value| value.fields().is_none()) {
            return Err(Error::Invalid("Invalid board journal snapshot".into()));
        }
        Ok(value)
    };
    let view = |placement: &str| {
        hints.get(placement).map(String::as_str).or_else(|| {
            live.0["placement"]
                .get(placement)
                .and_then(|row| row["view_id"].as_str())
        })
    };
    match operation {
        "canvas_region_edit" | "canvas_relation_edit" => {
            let Some(table) = TABLES.into_iter().find(|entry| *entry == kind) else {
                return Ok(None);
            };
            if table == "workspace_settings" && !retained_setting(id) {
                return Ok(None);
            }
            Ok(Some(Edit {
                table,
                id: id.into(),
                before: decode("before_json")?,
                after: decode("after_json")?,
            }))
        }
        "map_placement" if kind == "placement" => {
            let entry = |value: Json| {
                placement(
                    view(id).unwrap_or("atlas"),
                    value["kind"].text(),
                    &value["target"],
                    &value["topic"],
                    &value,
                    value["board"].encode().into(),
                )
            };
            Ok(Some(Edit {
                table: "placement",
                id: id.into(),
                before: decode("before_json")?.map(entry),
                after: decode("after_json")?.map(entry),
            }))
        }
        "move" if kind == "placement" => {
            if view(id) == Some("reading") {
                return Ok(None);
            }
            Ok(Some(Edit {
                table: "placement",
                id: id.into(),
                before: decode("before_json")?,
                after: decode("after_json")?,
            }))
        }
        "move" | "rewrite" | "addEntrance" | "removeEntrance" | "relate" | "undo_organization" => {
            let undo = operation == "undo_organization";
            let (source, change, batch) = if undo {
                (
                    "after_json",
                    "before_json",
                    row["rollback_of_batch_id"].text(),
                )
            } else {
                ("before_json", "after_json", row["batch_id"].text())
            };
            let (Some(object), Some(change)) = (decode(source)?, decode(change)?) else {
                return Ok(None);
            };
            let id = object["id"].text();
            let key = |part: &str| operation_id(batch, change["id"].text(), part);
            let target = &object["target"];
            let kind = object["kind"].text();
            let canvas = view(id)
                .or_else(|| {
                    live.0["region"]
                        .get(object["region"].text())
                        .and_then(|row| row["view_id"].as_str())
                })
                .unwrap_or("atlas");
            let (table, id, before, after) = match change["action"].text() {
                "move" if change["x"].f64().is_some() && change["y"].f64().is_some() => (
                    "placement",
                    id.into(),
                    Some(location(&object)),
                    Some(location(&change)),
                ),
                "removeEntrance" => (
                    "placement",
                    id.into(),
                    Some(placement(
                        canvas,
                        kind,
                        target,
                        &object["region"],
                        &object,
                        object["reader"].clone(),
                    )),
                    None,
                ),
                "rewrite" => (
                    "content_node",
                    target.text().into(),
                    Some(Json::object([(
                        "current_version_id",
                        object["version"].clone(),
                    )])),
                    Some(Json::object([(
                        "current_version_id",
                        key("version").into(),
                    )])),
                ),
                "addEntrance" => {
                    let pos = Json::object([
                        (
                            "x",
                            change["x"]
                                .f64()
                                .unwrap_or_else(|| object["x"].f64().unwrap_or_default() + 288.0)
                                .into(),
                        ),
                        (
                            "y",
                            change["y"]
                                .f64()
                                .unwrap_or_else(|| object["y"].f64().unwrap_or_default() + 144.0)
                                .into(),
                        ),
                    ]);
                    (
                        "placement",
                        key("placement"),
                        None,
                        Some(placement(
                            canvas,
                            kind,
                            target,
                            &change["region"],
                            &pos,
                            object["reader"].clone(),
                        )),
                    )
                }
                "relate" => (
                    "semantic_relation",
                    key("relation"),
                    None,
                    Some(Json::object([
                        ("current_version_id", key("relationVersion").into()),
                        ("deleted_at", Json::Null),
                    ])),
                ),
                _ => return Ok(None),
            };
            let (before, after) = if undo {
                (after, before)
            } else {
                (before, after)
            };
            Ok(Some(Edit {
                table,
                id,
                before,
                after,
            }))
        }
        _ => Ok(None),
    }
}

fn placement(
    canvas: &str,
    kind: &str,
    target: &Json,
    parent: &Json,
    at: &Json,
    reader: Json,
) -> Json {
    let mut values = BTreeMap::from([
        ("view_id".into(), canvas.into()),
        ("target_kind".into(), kind.into()),
        ("parent_region_id".into(), parent.clone()),
        ("x".into(), at["x"].clone()),
        ("y".into(), at["y"].clone()),
        ("reader_state_json".into(), reader),
    ]);
    values.insert(format!("{kind}_id"), target.clone());
    Json::Object(values)
}

fn operation_id(batch: &str, edit: &str, part: &str) -> String {
    let name: String = ["organization", batch, edit, part]
        .map(|field| format!("{}:{field}", field.len()))
        .concat();
    let digest = sha256::hex(name.as_bytes());
    let variant = (u8::from_str_radix(&digest[16..17], 16).expect("hex digit") & 3) | 8;
    format!(
        "{}-{}-8{}-{variant:x}{}-{}",
        &digest[..8],
        &digest[8..12],
        &digest[13..16],
        &digest[17..20],
        &digest[20..32]
    )
}

fn revision_diff(db: &Connection, id: &str, range: bool, board: Option<&str>) -> Result<Json> {
    let anchor = db
        .one(
            &format!(
                "SELECT {BATCH_COLUMNS} FROM change_batch b
        WHERE b.id=? AND b.applied_at IS NOT NULL AND b.status IN ('applied','rolled_back')"
            ),
            &[id.into()],
        )?
        .ok_or_else(|| Error::Missing("Applied history batch not found".into()))?;
    let journal = db.query("
        WITH anchor AS (SELECT rowid AS seq,julianday(applied_at) AS stamp FROM change_batch WHERE id=?1)
        SELECT o.*, b.rollback_of_batch_id
        FROM change_operation o JOIN change_batch b ON b.id=o.batch_id
        LEFT JOIN change_batch original ON original.id=b.rollback_of_batch_id CROSS JOIN anchor a
        WHERE (NOT ?2 AND b.id=?1) OR (
            b.status='applied' AND (julianday(b.applied_at),b.rowid)>(a.stamp,a.seq)
            AND (original.id IS NULL OR original.status<>'rolled_back'
                OR (NOT ?2 AND original.id=?1)
                OR (julianday(original.applied_at),original.rowid)<=(a.stamp,a.seq)))
        ORDER BY julianday(b.applied_at),b.rowid,o.ordinal", &[id.into(), i64::from(range).into()])?;
    let live = State::read(db)?;
    let mut hints = HashMap::new();
    for row in &journal {
        if row["target_kind"].text() != "placement" {
            continue;
        }
        for key in ["before_json", "after_json"] {
            if let Some(canvas) = row[key]
                .as_str()
                .and_then(|text| Json::parse(text).ok())
                .and_then(|value| value["view_id"].as_str().map(str::to_owned))
            {
                hints.insert(row["target_id"].text().to_owned(), canvas);
            }
        }
    }
    let mut selected = Vec::new();
    let mut later = Vec::new();
    for row in &journal {
        if let Some(edit) = decode_edit(row, &live, &hints)? {
            if range || row["batch_id"].text() == id {
                selected.push(edit);
            } else {
                later.push(edit);
            }
        }
    }
    let mut before = live.clone();
    for edit in selected.iter().chain(&later).rev() {
        before.apply(edit, false);
    }
    let mut after = before.clone();
    for edit in &selected {
        after.apply(edit, true);
    }
    let targets: Rows = db
        .query(
            "SELECT id,title,deleted_at,NULL AS question_node_id FROM document
        UNION ALL SELECT id,NULL,NULL,question_node_id FROM inquiry_turn",
            &[],
        )?
        .into_iter()
        .map(|row| (row["id"].text().to_owned(), row))
        .collect();
    let mut left = before.cards(&targets);
    let mut right = after.cards(&targets);
    let location = if let Some(board_id) = board {
        let hinted = after.setting(&format!("board.canvas.{board_id}"));
        let known = left
            .values()
            .chain(right.values())
            .filter(|card| card["boardID"].text() == board_id)
            .map(|card| card["canvasID"].text())
            .min();
        let found = known.or(hinted.as_str()).map(str::to_owned);
        if found.is_none()
            && before.setting(&format!("board.title.{board_id}")) == Json::Null
            && after.setting(&format!("board.title.{board_id}")) == Json::Null
        {
            return Err(Error::Missing("Board not found in history".into()));
        }
        found
    } else if range {
        Some(store::scene_canvas(db)?)
    } else {
        None
    };
    for cards in [&mut left, &mut right] {
        cards.retain(|_, card| {
            board.is_none_or(|id| id == card["boardID"].text())
                && location
                    .as_deref()
                    .is_none_or(|id| id == card["canvasID"].text())
        });
    }
    let (added, removed, modified) = cards_diff(db, &left, &right, &live.cards(&targets))?;
    let mut board_regions = HashSet::new();
    let scope = board.map(|_| {
        before.board_regions(&left, &mut board_regions);
        after.board_regions(&right, &mut board_regions);
        &board_regions
    });
    let old_regions = before.regions(scope, location.as_deref());
    let new_regions = after.regions(scope, location.as_deref());
    let (added_regions, removed_regions, renamed_regions) =
        regions_diff(&old_regions, &new_regions, &selected);
    let (added_edges, removed_edges) =
        edges_diff(db, &selected, (&before, &left), (&after, &right))?;
    let counts = Json::object([
        ("addedCards", added.len().into()),
        ("removedCards", removed.len().into()),
        ("modifiedCards", modified.len().into()),
        (
            "regionChanges",
            (added_regions.len() + removed_regions.len() + renamed_regions.len()).into(),
        ),
        (
            "edgeChanges",
            (added_edges.len() + removed_edges.len()).into(),
        ),
    ]);
    Ok(Json::object([
        ("batch", batch_metadata(anchor)?),
        ("canvasID", location.as_deref().into()),
        ("boardID", board.into()),
        ("isRange", range.into()),
        ("addedCards", added.into()),
        ("removedCards", removed.into()),
        ("modifiedCards", modified.into()),
        ("addedRegions", added_regions.into()),
        ("removedRegions", removed_regions.into()),
        ("renamedRegions", renamed_regions.into()),
        ("addedEdges", added_edges.into()),
        ("removedEdges", removed_edges.into()),
        ("summaryCounts", counts),
    ]))
}

/// Render the same journal diff returned by both batch and range queries.
pub fn format_board_diff_markdown(diff: &Json) -> String {
    fn line(text: &str) -> String {
        text.split_whitespace().collect::<Vec<_>>().join(" ")
    }
    fn title(item: &Json) -> &str {
        item["title"]
            .as_str()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or("Untitled")
    }
    fn tag_names(tags: &Json) -> String {
        let names: Vec<_> = tags.array().iter().map(|tag| tag["name"].text()).collect();
        if names.is_empty() {
            "No tags".into()
        } else {
            names.join(", ")
        }
    }
    fn point(location: &Json) -> String {
        format!("({}, {})", location["x"].encode(), location["y"].encode())
    }
    fn modified(item: &Json) -> String {
        let mut parts = vec![title(&item["card"]).to_owned()];
        for (key, label) in [
            ("title", "Title"),
            ("statusTags", "Status"),
            ("movement", "Position"),
            ("region", "Region"),
        ] {
            let change = &item[key];
            if change == &Json::Null {
                continue;
            }
            let value = |side: &str| match key {
                "statusTags" => tag_names(&change[side]),
                "movement" => point(&change[side]),
                "region" => change[side].as_str().unwrap_or("Ungrouped").to_owned(),
                _ => change[side].text().to_owned(),
            };
            parts.push(format!(
                "{label} · {} → {}",
                value("before"),
                value("after")
            ));
        }
        let body = &item["body"];
        if body != &Json::Null {
            parts.push(format!(
                "Body lines +{} / −{}",
                body["addedCount"].encode(),
                body["removedCount"].encode()
            ));
        }
        parts.join(" · ")
    }

    let summary = line(diff["batch"]["summary"].text());
    let heading = if summary.is_empty() {
        "Board changes"
    } else {
        &summary
    };
    let heading = if diff["isRange"].as_bool() == Some(true) {
        format!("# Changes since {heading}")
    } else {
        format!("# {heading}")
    };
    let counts = [
        ("addedCards", "Added cards"),
        ("modifiedCards", "Edited cards"),
        ("removedCards", "Removed cards"),
        ("regionChanges", "Region changes"),
        ("edgeChanges", "Connection changes"),
    ]
    .map(|(key, label)| format!("{label} {}", diff["summaryCounts"][key].i64().unwrap_or(0)));
    let mut blocks = vec![heading, counts.join(" · ")];
    for (key, label) in [
        ("addedCards", "Added cards"),
        ("modifiedCards", "Edited cards"),
        ("removedCards", "Removed cards"),
        ("addedRegions", "Added regions"),
        ("renamedRegions", "Renamed regions"),
        ("removedRegions", "Removed regions"),
        ("addedEdges", "Added connections"),
        ("removedEdges", "Removed connections"),
    ] {
        let rows = diff[key].array();
        if rows.is_empty() {
            continue;
        }
        blocks.push(format!("## {label}"));
        let bullets = rows
            .iter()
            .map(|row| {
                let text = match key {
                    "modifiedCards" => modified(row),
                    "renamedRegions" => format!(
                        "{} → {}",
                        row["title"]["before"].text(),
                        row["title"]["after"].text()
                    ),
                    "addedEdges" | "removedEdges" => {
                        ["fromTitle", "label", "toTitle", "explanation"]
                            .map(|key| row[key].text())
                            .into_iter()
                            .filter(|s| !s.trim().is_empty())
                            .collect::<Vec<_>>()
                            .join(" · ")
                    }
                    _ => title(row).to_owned(),
                };
                format!("- {}", line(&text))
            })
            .collect::<Vec<_>>();
        blocks.push(bullets.join("\n"));
    }
    if blocks.len() == 2 {
        blocks.push("No card, region, or connection changes.".into());
    }
    blocks.join("\n\n") + "\n"
}

fn visible_card(row: &Json, live: &Rows) -> Json {
    let can_locate = live.get(row["id"].text()).is_some_and(|entry| {
        ["canvasID", "targetID", "kind"]
            .iter()
            .all(|key| entry[*key] == row[*key])
    });
    let mut fields = row.fields().expect("card object").clone();
    for key in ["kind", "boardID", "version"] {
        fields.remove(key);
    }
    fields.insert("canLocate".into(), can_locate.into());
    Json::Object(fields)
}

fn values(before: &Json, after: &Json) -> Json {
    Json::object([("before", before.clone()), ("after", after.clone())])
}

fn cards_diff(
    db: &Connection,
    left: &Rows,
    right: &Rows,
    live: &Rows,
) -> Result<(Vec<Json>, Vec<Json>, Vec<Json>)> {
    let mut added = Vec::new();
    let mut removed = Vec::new();
    let mut modified = Vec::new();
    let mut bodies = HashMap::new();
    for id in left.keys().chain(right.keys()).collect::<BTreeSet<_>>() {
        match (left.get(id), right.get(id)) {
            (None, Some(card)) => added.push(visible_card(card, live)),
            (Some(card), None) => removed.push(visible_card(card, live)),
            (Some(old), Some(new)) if old != new => {
                let mut change = BTreeMap::new();
                for (key, output) in [("title", "title"), ("regionID", "region")] {
                    if old[key] != new[key] {
                        change.insert(output.into(), values(&old[key], &new[key]));
                    }
                }
                let tag_set = |tags: &Json| {
                    tags.array()
                        .iter()
                        .map(Json::encode)
                        .collect::<BTreeSet<_>>()
                };
                if tag_set(&old["statusTags"]) != tag_set(&new["statusTags"]) {
                    change.insert(
                        "statusTags".into(),
                        values(&old["statusTags"], &new["statusTags"]),
                    );
                }
                let (from, to) = (&old["location"], &new["location"]);
                if from != to {
                    change.insert(
                        "movement".into(),
                        Json::object([
                            ("before", from.clone()),
                            ("after", to.clone()),
                            (
                                "deltaX",
                                (to["x"].f64().unwrap_or_default()
                                    - from["x"].f64().unwrap_or_default())
                                .into(),
                            ),
                            (
                                "deltaY",
                                (to["y"].f64().unwrap_or_default()
                                    - from["y"].f64().unwrap_or_default())
                                .into(),
                            ),
                        ]),
                    );
                }
                if old["version"] != new["version"] {
                    let versions = [old["version"].text(), new["version"].text()];
                    for version in versions {
                        if let std::collections::hash_map::Entry::Vacant(entry) =
                            bodies.entry(version)
                        {
                            let row = db
                                .one(
                                    "SELECT body_markdown FROM content_version WHERE id=?",
                                    &[version.into()],
                                )?
                                .unwrap_or_default();
                            entry.insert(row["body_markdown"].text().to_owned());
                        }
                    }
                    let (before, after) = (&bodies[versions[0]], &bodies[versions[1]]);
                    if before != after {
                        let body = body_diff(before, after);
                        if body["addedCount"].i64() != Some(0)
                            || body["removedCount"].i64() != Some(0)
                        {
                            change.insert("body".into(), body);
                        }
                    }
                }
                if !change.is_empty() {
                    change.insert("card".into(), visible_card(new, live));
                    modified.push(Json::Object(change));
                }
            }
            _ => {}
        }
    }
    Ok((added, removed, modified))
}

fn regions_diff(left: &Rows, right: &Rows, selected: &[Edit]) -> (Vec<Json>, Vec<Json>, Vec<Json>) {
    let ids = selected
        .iter()
        .filter_map(|edit| match edit.table {
            "region" => Some(edit.id.as_str()),
            "workspace_settings" => edit.id.strip_prefix("region.title."),
            _ => None,
        })
        .collect::<HashSet<_>>();
    let mut added = Vec::new();
    let mut removed = Vec::new();
    let mut renamed = Vec::new();
    for id in left.keys().chain(right.keys()).collect::<BTreeSet<_>>() {
        match (left.get(id), right.get(id)) {
            (None, Some(region)) if ids.contains(id.as_str()) => added.push(region.clone()),
            (Some(region), None) if ids.contains(id.as_str()) => removed.push(region.clone()),
            (Some(old), Some(new)) if old["title"] != new["title"] => renamed.push(Json::object([
                ("id", new["id"].clone()),
                ("canvasID", new["canvasID"].clone()),
                ("title", values(&old["title"], &new["title"])),
            ])),
            _ => {}
        }
    }
    (added, removed, renamed)
}

fn edges_diff(
    db: &Connection,
    edits: &[Edit],
    before: (&State, &Rows),
    after: (&State, &Rows),
) -> Result<(Vec<Json>, Vec<Json>)> {
    let mut ids = BTreeSet::new();
    for edit in edits {
        if edit.table == "semantic_relation" {
            ids.insert(edit.id.clone());
        } else if edit.table == "workspace_settings" {
            if let Some(id) = edit.id.strip_prefix("edge.label.") {
                ids.insert(id.to_owned());
            } else if edit.id.starts_with("view.map.relation-pair.") {
                for row in [&edit.before, &edit.after].into_iter().flatten() {
                    if let Ok(pin) = Json::parse(row["value_json"].text())
                        && let Some(id) = pin["relation"].as_str()
                    {
                        ids.insert(id.to_owned());
                    }
                }
            }
        }
    }
    let mut added = Vec::new();
    let mut removed = Vec::new();
    for id in ids {
        let old = revision_edges(db, &id, before.0, before.1)?;
        let new = revision_edges(db, &id, after.0, after.1)?;
        let same = |lhs: &Json, rhs: &Json| {
            [
                "id",
                "canvasID",
                "toCanvasID",
                "from",
                "to",
                "label",
                "relationKind",
                "explanation",
                "directed",
            ]
            .iter()
            .all(|key| lhs[*key] == rhs[*key])
        };
        added.extend(
            new.iter()
                .filter(|edge| !old.iter().any(|other| same(edge, other)))
                .cloned(),
        );
        removed.extend(
            old.iter()
                .filter(|edge| !new.iter().any(|other| same(edge, other)))
                .cloned(),
        );
    }
    Ok((added, removed))
}

fn revision_edges(db: &Connection, id: &str, state: &State, cards: &Rows) -> Result<Vec<Json>> {
    let Some(version) = state.0["semantic_relation"]
        .get(id)
        .filter(|row| row["deleted_at"] == Json::Null)
        .and_then(|row| row["current_version_id"].as_str())
    else {
        return Ok(vec![]);
    };
    let Some(row) = db.one(
        &format!("{} WHERE rv.id=?", store::RELATION_VERSION_FIELDS),
        &[version.into()],
    )?
    else {
        return Ok(vec![]);
    };
    let mut pin = state.setting(&format!("view.map.relation-pair.{version}"));
    if pin == Json::Null {
        pin = state.setting(&format!("view.map.relation-pair.{id}"));
    }
    let name = state.setting(&format!("edge.label.{id}"));
    let label = name.as_str().unwrap_or(match row["kind"].text() {
        "compares" => "比较",
        "depends_on" => "依赖",
        "related_to" => "相关",
        "supports" => "支持",
        "critiques" => "质疑",
        "analogous_to" => "类比",
        "reinterprets" => "重新解释",
        _ => "关系",
    });
    let edge = |from: &Json, to: &Json| {
        Json::object([
            ("id", id.into()),
            ("canvasID", from["canvasID"].clone()),
            ("toCanvasID", to["canvasID"].clone()),
            ("from", from["id"].clone()),
            ("to", to["id"].clone()),
            ("fromTitle", from["title"].clone()),
            ("toTitle", to["title"].clone()),
            ("label", label.into()),
            ("relationKind", row["kind"].clone()),
            ("explanation", row["explanation"].clone()),
            ("directed", (row["direction"].text() == "directed").into()),
        ])
    };
    if let (Some(from), Some(to)) = (pin["lhs"].as_str(), pin["rhs"].as_str()) {
        return Ok(cards
            .get(from)
            .zip(cards.get(to))
            .map(|(from, to)| edge(from, to))
            .into_iter()
            .collect());
    }
    let canvases: BTreeSet<_> = cards
        .values()
        .filter(|card| card["targetID"] == row["lhs"])
        .map(|card| card["canvasID"].text())
        .collect();
    Ok(canvases
        .into_iter()
        .filter_map(|canvas| {
            let endpoint = |side: &str| {
                cards.values().find(|card| {
                    card["canvasID"].text() == canvas
                        && card["targetID"] == row[side]
                        && pin[side]
                            .as_str()
                            .is_none_or(|pinned| card["id"].text() == pinned)
                })
            };
            Some(edge(endpoint("lhs")?, endpoint("rhs")?))
        })
        .collect())
}

fn markdown_lines(text: &str) -> Vec<&str> {
    if text.is_empty() {
        return vec![];
    }
    let mut lines = Vec::new();
    let mut start = 0;
    let mut chars = text.char_indices().peekable();
    while let Some((at, c)) = chars.next() {
        if matches!(
            c,
            '\n' | '\r' | '\u{000b}' | '\u{000c}' | '\u{0085}' | '\u{2028}' | '\u{2029}'
        ) {
            lines.push(&text[start..at]);
            start = at + c.len_utf8();
            if c == '\r' && chars.next_if(|(_, c)| *c == '\n').is_some() {
                start += 1;
            }
        }
    }
    lines.push(&text[start..]);
    lines
}

fn body_diff(before: &str, after: &str) -> Json {
    let before = markdown_lines(before);
    let after = markdown_lines(after);
    let mut old_matches = vec![false; before.len()];
    let mut new_matches = vec![false; after.len()];
    match_lines(&before, &after, &mut old_matches, &mut new_matches);
    let mut lines = Vec::new();
    let mut counts = [0_usize; 2];
    for (side, (body, matched)) in [(&before, old_matches), (&after, new_matches)]
        .into_iter()
        .enumerate()
    {
        for (index, (line, matched)) in body.iter().zip(matched).enumerate() {
            if matched {
                continue;
            }
            counts[side] += 1;
            if counts[side] <= 12 {
                let mut chars = line.chars();
                let text = chars.by_ref().take(240).collect::<String>();
                lines.push((
                    index,
                    side,
                    Json::object([
                        ("number", (index + 1).into()),
                        ("text", text.into()),
                        ("truncated", chars.next().is_some().into()),
                        (
                            "kind",
                            if side == 0 {
                                "removed".into()
                            } else {
                                "added".into()
                            },
                        ),
                    ]),
                ));
            }
        }
    }
    lines.sort_by_key(|(index, side, _)| (*index, *side));
    Json::object([
        ("removedCount", counts[0].into()),
        ("addedCount", counts[1].into()),
        (
            "lines",
            lines
                .into_iter()
                .map(|(_, _, line)| line)
                .collect::<Vec<_>>()
                .into(),
        ),
    ])
}

// Hirschberg LCS keeps the exact line counts without a quadratic allocation.
// Trim shared boundaries first to keep common Markdown edits cheap.
fn match_lines(old: &[&str], new: &[&str], old_matches: &mut [bool], new_matches: &mut [bool]) {
    let prefix = old.iter().zip(new).take_while(|(a, b)| a == b).count();
    let suffix = old[prefix..]
        .iter()
        .rev()
        .zip(new[prefix..].iter().rev())
        .take_while(|(a, b)| a == b)
        .count();
    let (a_end, b_end) = (old.len() - suffix, new.len() - suffix);
    old_matches[..prefix].fill(true);
    new_matches[..prefix].fill(true);
    old_matches[a_end..].fill(true);
    new_matches[b_end..].fill(true);
    let (old, new) = (&old[prefix..a_end], &new[prefix..b_end]);
    let (a, b) = (
        &mut old_matches[prefix..a_end],
        &mut new_matches[prefix..b_end],
    );
    if old.is_empty() || new.is_empty() {
        return;
    }
    if let [one] = old {
        if let Some(index) = new.iter().position(|other| other == one) {
            a[0] = true;
            b[index] = true;
        }
        return;
    }
    let middle = old.len() / 2;
    let split = {
        let existing: HashSet<_> = old.iter().collect();
        if !new.iter().any(|line| existing.contains(line)) {
            return;
        }
        let left = lcs_row(old[..middle].iter(), new.iter());
        let right = lcs_row(old[middle..].iter().rev(), new.iter().rev());
        (0..=new.len())
            .max_by_key(|&i| left[i] + right[new.len() - i])
            .unwrap_or(0)
    };
    let (a0, a1) = a.split_at_mut(middle);
    let (b0, b1) = b.split_at_mut(split);
    match_lines(&old[..middle], &new[..split], a0, b0);
    match_lines(&old[middle..], &new[split..], a1, b1);
}

fn lcs_row<'a, 'b>(
    old: impl Iterator<Item = &'a &'a str>,
    new: impl ExactSizeIterator<Item = &'b &'b str> + Clone,
) -> Vec<usize> {
    let mut row = vec![0; new.len() + 1];
    for old_line in old {
        let mut diagonal = 0;
        for (index, new_line) in new.clone().enumerate() {
            let above = row[index + 1];
            row[index + 1] = if old_line == new_line {
                diagonal + 1
            } else {
                above.max(row[index])
            };
            diagonal = above;
        }
    }
    row
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_range_identifies_its_anchor_and_omits_empty_sections() {
        let diff =
            Json::parse(r#"{"batch":{"summary":"First\r\n  pass"},"isRange":true}"#).unwrap();
        assert_eq!(
            format_board_diff_markdown(&diff),
            "# Changes since First pass\n\nAdded cards 0 · Edited cards 0 · Removed cards 0 · Region changes 0 · Connection changes 0\n\nNo card, region, or connection changes.\n"
        );
    }

    #[test]
    fn markdown_lists_card_region_and_relation_changes_in_order() {
        let diff = Json::parse(r#"{
            "batch":{"summary":"Review\n  results"},
            "summaryCounts":{"addedCards":1,"modifiedCards":1,"removedCards":1,"regionChanges":3,"edgeChanges":2},
            "addedCards":[{"title":"New\r\n card"}],"removedCards":[{"title":"Draft"}],
            "modifiedCards":[{"card":{"title":"Proof"},"title":{"before":"Early\n proof","after":"Proof"},
                "statusTags":{"before":[],"after":[{"name":"风险"}]},
                "movement":{"before":{"x":0,"y":1},"after":{"x":3,"y":2}},
                "region":{"before":null,"after":"r1"},"body":{"addedCount":2,"removedCount":1}}],
            "addedRegions":[{"title":"Archive"}],"removedRegions":[{"title":"Scratch"}],
            "renamedRegions":[{"title":{"before":"Test","after":"Testing\n area"}}],
            "addedEdges":[{"fromTitle":"A","label":"supports","toTitle":"B","explanation":"First\n reading"}],
            "removedEdges":[{"fromTitle":"C","label":"compares","toTitle":"D"}]
        }"#).unwrap();
        assert_eq!(format_board_diff_markdown(&diff), "# Review results

Added cards 1 · Edited cards 1 · Removed cards 1 · Region changes 3 · Connection changes 2

## Added cards

- New card

## Edited cards

- Proof · Title · Early proof → Proof · Status · No tags → 风险 · Position · (0, 1) → (3, 2) · Region · Ungrouped → r1 · Body lines +2 / −1

## Removed cards

- Draft

## Added regions

- Archive

## Renamed regions

- Test → Testing area

## Removed regions

- Scratch

## Added connections

- A · supports · B · First reading

## Removed connections

- C · compares · D
");
    }
}
