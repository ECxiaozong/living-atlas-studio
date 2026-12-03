use crate::{
    Error, Result,
    board_history::{Journal, Table},
    json::Json,
    sqlite::Connection,
    store::{self, REVIEW_PREFIX, Store},
};
use std::collections::{BTreeMap, HashSet};

pub struct CardOptions<'a> {
    pub presentation: &'a str,
    pub region_id: Option<&'a str>,
    pub status: Option<&'a str>,
    pub tags: Vec<String>,
}

pub(crate) fn lifecycle(name: &str) -> bool {
    matches!(
        name,
        "待定" | "未定稿" | "待确认" | "已定稿" | "已确认" | "砍项"
    )
}

fn apply_tag(tags: &mut Vec<Json>, tag: Json) {
    let name = tag["name"].text();
    if lifecycle(name) {
        let slot = tags
            .iter()
            .position(|p| lifecycle(p["name"].text()))
            .unwrap_or(tags.len());
        tags.retain(|p| !lifecycle(p["name"].text()));
        tags.insert(slot, tag);
    } else if !tags.iter().any(|p| p["name"].text() == name) {
        tags.push(tag);
    }
}

pub(crate) fn normalize_tags(raw: &[Json]) -> Vec<Json> {
    let mut tags = Vec::new();
    for tag in raw {
        apply_tag(&mut tags, tag.clone());
    }
    tags
}

impl Store {
    pub fn list_card_links(&self, card_id: &str) -> Result<Json> {
        self.read_only()?.transaction(false, |db| {
            let placements = store::link_placements(db)?;
            let card = placements
                .iter()
                .find(|card| card["id"].as_str() == Some(card_id))
                .ok_or_else(|| Error::Missing("Card not found".into()))?;
            let mut links = Vec::new();
            for row in link_rows(db, None, false)? {
                if row["lhs"] != card["target"]
                    && row["rhs"] != card["target"]
                    && row["lhs_pin"] != card["id"]
                    && row["rhs_pin"] != card["id"]
                {
                    continue;
                }
                if let Some(link) = card_link(&row, &placements, card)
                    && (link["from"]["id"] == card["id"] || link["to"]["id"] == card["id"])
                {
                    links.push(link);
                }
            }
            Ok(links.into())
        })
    }

    pub fn connect_cards(
        &self,
        from_id: &str,
        to_id: &str,
        kind: &str,
        explanation: &str,
    ) -> Result<Json> {
        let direction = match kind {
            "compares" | "analogous_to" | "related_to" => "undirected",
            "supports" | "critiques" | "depends_on" | "reinterprets" => "directed",
            _ => return Err(Error::Invalid("Invalid semantic link type".into())),
        };
        let explanation = explanation.trim();
        if explanation.len() > 8192 || explanation.contains('\0') {
            return Err(Error::Invalid(
                "Link explanation must be at most 8192 UTF-8 bytes".into(),
            ));
        }
        if from_id == to_id {
            return Err(Error::Invalid("Choose two different cards".into()));
        }
        self.connect()?.transaction(true, |db| {
            let from = find_card(db, from_id)?;
            let to = find_card(db, to_id)?;
            if from["target"] == to["target"] {
                return Err(Error::Invalid("Choose cards with different material".into()));
            }
            if let Some(row) = link_rows(db, None, false)?.into_iter().find(|row| {
                same_link(row, &from["target"], &to["target"], kind, direction)
            }) {
                return Ok(link_receipt(&row["id"], false, None));
            }
            let id = uuid(db)?;
            let version = uuid(db)?;
            let now = stamp(db)?;
            let lhs = link_reference(db, &from, &now)?;
            let rhs = link_reference(db, &to, &now)?;
            // Keep the immutable version and endpoint metadata available to native undo/redo.
            db.query("INSERT INTO semantic_relation(id,current_version_id,created_at,deleted_at) VALUES (?,?,?,?)",
                &[id.as_str().into(), version.as_str().into(), now.as_str().into(), now.as_str().into()])?;
            db.query("INSERT INTO relation_version(id,relation_id,ordinal,from_reference_id,to_reference_id,
                relation_type,direction,epistemic_kind,explanation,actor_kind,created_at)
                VALUES (?,?,1,?,?,?,?,?,?,'user',?)",
                &[version.as_str().into(), id.as_str().into(), lhs.as_str().into(), rhs.as_str().into(),
                    kind.into(), direction.into(), (if kind == "related_to" { "exploratory" } else { "synthesis" }).into(),
                    explanation.into(), now.as_str().into()])?;
            db.query("INSERT INTO relation_evidence VALUES (?,?,'context'),(?,?,'context')",
                &[version.as_str().into(), lhs.into(), version.as_str().into(), rhs.into()])?;
            let pair = Json::object([("relation", id.as_str().into()), ("lhs", from_id.into()), ("rhs", to_id.into()), ("version", Json::Null)]);
            put_setting(db, &format!("view.map.relation-pair.{id}"), &pair.encode(), &now)?;
            let mut journal = Journal::default();
            journal.patch(db, Table::Relation, &id, Json::object([
                ("current_version_id", version.into()), ("deleted_at", Json::Null),
            ]))?;
            let batch = journal.record(db, from["view_id"].text(), "建立连线", None)?;
            Ok(link_receipt(&id.into(), true, batch))
        })
    }

    pub fn disconnect_card_link(&self, id: &str) -> Result<Json> {
        self.connect()?.transaction(true, |db| {
            let row = db.one("SELECT current_version_id,deleted_at FROM semantic_relation WHERE id=? AND current_version_id IS NOT NULL", &[id.into()])?
                .ok_or_else(|| Error::Missing("Semantic link not found".into()))?;
            if row["deleted_at"] != Json::Null {
                return Ok(link_receipt(&id.into(), false, None));
            }
            let placements = store::link_placements(db)?;
            let canvas = link_rows(db, Some(id), false)?.into_iter().next()
                .and_then(|row| {
                    let from = link_endpoint(&row, &placements, "lhs", None);
                    let to = link_endpoint(&row, &placements, "rhs", None);
                    from.or(to).map(|card| card["canvas_id"].text())
                })
                .map_or_else(|| store::scene_canvas(db), |canvas| Ok(canvas.to_owned()))?;
            let mut journal = Journal::default();
            journal.patch(db, Table::Relation, id, Json::object([("current_version_id", row["current_version_id"].clone()), ("deleted_at", stamp(db)?.into())]))?;
            let batch = journal.record(db, &canvas, "移除连线", None)?;
            Ok(link_receipt(&id.into(), true, batch))
        })
    }

    pub fn move_card(&self, placement_id: &str, x: f64, y: f64) -> Result<Json> {
        self.move_card_checked(placement_id, x, y, None)
    }

    pub fn move_card_checked(
        &self,
        id: &str,
        x: f64,
        y: f64,
        expected: Option<i64>,
    ) -> Result<Json> {
        check_coordinates(x, y)?;
        self.connect()?.transaction(true, |db| {
            let mut card = store::raw_cards(db, "id", id)?.into_iter().next()
                .ok_or_else(|| Error::Missing("Card not found".into()))?;
            let revision = card["layout_revision"].i64().unwrap_or_default();
            if card["x"].f64() != Some(x) || card["y"].f64() != Some(y) {
                if expected.is_some_and(|value| value != revision) {
                    return Err(Error::Conflict("Card changed since it was loaded".into()));
                }
                let mut before = Json::object([("x", card["x"].clone()), ("y", card["y"].clone())]);
                let mut after = Json::object([("x", x.into()), ("y", y.into())]);
                let raw = card["reader_state_json"].text();
                let original = Json::parse(raw)?;
                let mut state = original.clone();
                pin_layout(&mut state)?;
                if state != original {
                    before.set("reader_state_json", raw)?;
                    after.set("reader_state_json", state.encode())?;
                }
                let next = after["reader_state_json"].as_str().unwrap_or(raw).to_owned();
                db.query("UPDATE placement SET x=?,y=?,reader_state_json=?,layout_revision=layout_revision+1 WHERE id=?",
                    &[x.into(), y.into(), next.as_str().into(), id.into()])?;
                history(db, card["view_id"].text(), "移动卡片", &[Edit {
                    table: "placement", facet: "layout", id, revision, before: Some(before), after,
                }])?;
                card.set("x", x)?;
                card.set("y", y)?;
                card.set("layout_revision", revision + 1)?;
                card.set("reader_state_json", next)?;
            }
            store::card(db, card)
        })
    }

    pub fn update_card_content(
        &self,
        placement_id: &str,
        title: &str,
        body_markdown: &str,
        expected_revision: Option<i64>,
    ) -> Result<Json> {
        let title = title.trim();
        validate_card_content(title, body_markdown)?;
        self.connect()?.transaction(true, |db| {
            let card = find_card(db, placement_id)?;
            let id = card["content_id"]
                .as_str()
                .ok_or_else(|| Error::Invalid("Expected a content card".into()))?;
            check_revision(
                id,
                card["content_revision"].i64().unwrap_or_default(),
                expected_revision,
            )?;
            if card["draft"] != Json::Null {
                return Err(Error::Conflict("Content has an active draft".into()));
            }
            let mut version = card["version_id"].clone();
            if body_markdown != card["saved_markdown"].text() || version == Json::Null {
                let now = stamp(db)?;
                let state = Json::parse(card["reader_state_json"].text())?;
                let image = store::setting(db, &format!("board.image-version.{}", version.text()))?;
                let image = image.as_str().or_else(|| state["image_asset"].as_str());
                let mut plain = body_markdown.to_owned();
                if let Some(ocr) = card["ocr"].as_str() {
                    plain.push('\n');
                    plain.push_str(ocr);
                }
                version =
                    append_content_version(db, id, &version, body_markdown, &plain, &now, image)?
                        .into();
            }
            let mut journal = Journal::default();
            journal.patch(
                db,
                Table::Content,
                id,
                Json::object([
                    ("title", title.into()),
                    ("current_version_id", version),
                    ("deleted_at", Json::Null),
                ]),
            )?;
            let batch = journal.record(db, card["view_id"].text(), "编辑卡片", None)?;
            let mut result = store::card(db, find_card(db, placement_id)?)?;
            result.set("batch_id", batch)?;
            Ok(result)
        })
    }

    pub fn create_sticky_note(
        &self,
        canvas_id: &str,
        title: &str,
        body: &str,
        x: f64,
        y: f64,
    ) -> Result<Json> {
        self.create_card(canvas_id, title, body, (x, y), "sticky_note", None)
    }

    pub fn create_card(
        &self,
        canvas_id: &str,
        title: &str,
        body: &str,
        position: (f64, f64),
        presentation: &str,
        region_id: Option<&str>,
    ) -> Result<Json> {
        self.create_card_with_options(
            canvas_id,
            title,
            body,
            position,
            CardOptions {
                presentation,
                region_id,
                status: None,
                tags: Vec::new(),
            },
        )
    }

    pub fn create_card_with_options(
        &self,
        canvas_id: &str,
        title: &str,
        body: &str,
        (x, y): (f64, f64),
        CardOptions {
            presentation,
            region_id,
            status,
            tags: custom_tags,
        }: CardOptions<'_>,
    ) -> Result<Json> {
        let label = match presentation {
            "standard" => "添加卡片",
            "sticky_note" => "添加便签",
            _ => return Err(Error::Invalid("Invalid card presentation".into())),
        };
        check_coordinates(x, y)?;
        let title = title.trim();
        validate_card_content(title, body)?;
        let mut tags: Vec<Json> = status.map(status_tag).transpose()?.into_iter().collect();
        for raw in &custom_tags {
            let name = raw
                .trim_end()
                .trim_start_matches(|c: char| c == '#' || c.is_whitespace());
            if name.is_empty() || tags.iter().any(|tag| tag["name"].text() == name) {
                continue;
            }
            if name.contains('\0') || name.chars().count() > 40 || tags.len() == 12 {
                return Err(Error::Invalid(
                    "Use up to 12 tags of 1–40 characters".into(),
                ));
            }
            if lifecycle(name) && tags.iter().any(|tag| lifecycle(tag["name"].text())) {
                return Err(Error::Invalid("Choose one lifecycle status".into()));
            }
            let tag = if lifecycle(name) || name == "风险" {
                status_tag(name)?
            } else {
                Json::object([("name", name.into()), ("color", "slate".into())])
            };
            tags.push(tag);
        }
        self.connect()?.transaction(true, |db| {
            store::require_canvas(db, canvas_id)?;
            if let Some(region) = region_id
                && db.one("SELECT id FROM region WHERE view_id=? AND id=?", &[canvas_id.into(), region.into()])?.is_none()
            {
                return Err(Error::Invalid("Region does not belong to this board".into()));
            }
            let content = uuid(db)?.to_ascii_lowercase();
            let version = uuid(db)?.to_ascii_lowercase();
            let id = uuid(db)?.to_ascii_lowercase();
            let now = stamp(db)?;
            // Match the native board's seed and audit snapshots so undo hides the node
            // while retaining the immutable version for redo.
            db.query("INSERT INTO content_node(id,kind,created_at,deleted_at) VALUES (?,'idea',?,?)",
                &[content.as_str().into(), now.as_str().into(), now.as_str().into()])?;
            put_setting(db, &format!("map.seed.map.content.{content}"), "true", &now)?;
            db.query("INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at)
                VALUES (?,?,1,?,?,?,'user','user',?)",
                &[version.as_str().into(), content.as_str().into(), body.into(), body.into(), crate::sha256::hex(body.as_bytes()).into(), now.as_str().into()])?;
            db.query("UPDATE content_node SET title=?,current_version_id=?,deleted_at=NULL,content_revision=content_revision+1 WHERE id=?",
                &[title.into(), version.as_str().into(), content.as_str().into()])?;
            db.query("INSERT INTO index_outbox(entity_kind,entity_id,version_id,operation,created_at) VALUES ('content',?,?,'upsert',?)",
                &[content.as_str().into(), version.as_str().into(), now.as_str().into()])?;
            let reader = Json::object([
                ("presentation", presentation.into()), ("role", "note".into()),
                ("tags", tags.into()), ("pinned_by_user", true.into()),
            ]).encode();
            db.query("INSERT INTO placement(id,view_id,target_kind,content_id,parent_region_id,x,y,width,height,display_mode,reader_state_json)
                VALUES (?,?,'content',?,?,?,?,254,136,'overview',?)",
                &[id.as_str().into(), canvas_id.into(), content.as_str().into(), region_id.into(), x.into(), y.into(), reader.as_str().into()])?;
            history(db, canvas_id, label, &[
                Edit {
                    table: "content_node", facet: "content", id: &content, revision: 1,
                    before: Some(Json::object([("title", "".into()), ("current_version_id", Json::Null), ("deleted_at", now.into())])),
                    after: Json::object([("title", title.into()), ("current_version_id", version.into()), ("deleted_at", Json::Null)]),
                },
                Edit {
                    table: "placement", facet: "layout", id: &id, revision: 0, before: None,
                    after: Json::object([
                        ("id", id.as_str().into()), ("view_id", canvas_id.into()), ("target_kind", "content".into()),
                        ("content_id", content.as_str().into()), ("turn_id", Json::Null), ("document_id", Json::Null),
                        ("parent_region_id", region_id.into()), ("x", x.into()), ("y", y.into()),
                        ("width", 254.0.into()), ("height", 136.0.into()), ("display_mode", "overview".into()),
                        ("reader_state_json", reader.into()),
                    ]),
                },
            ])?;
            let card = store::raw_cards(db, "id", &id)?.into_iter().next()
                .ok_or_else(|| Error::Missing("Created card not found".into()))?;
            store::card(db, card)
        })
    }

    pub fn save_pupu_thread(&self, canvas: &str, record: &Json) -> Result<Json> {
        self.save_pupu_thread_checked(canvas, record, None)
    }

    pub fn save_pupu_thread_checked(
        &self,
        canvas: &str,
        record: &Json,
        expected: Option<f64>,
    ) -> Result<Json> {
        let summary = &record["summary"];
        let id = summary["id"].text();
        if !valid_pupu_record(record) {
            return Err(Error::Invalid("Invalid Pupu thread record".into()));
        }
        self.connect()?.transaction(true, |db| {
            store::require_canvas(db, canvas)?;
            let key = store::pupu_key(canvas);
            let mut index = read_pupu_index(db, &key)?;
            let current = index.iter().find(|entry| entry["id"] == summary["id"]);
            if expected.is_some_and(|value| {
                current.and_then(|entry| entry["updatedAt"].f64()) != Some(value)
            }) {
                return Err(Error::Conflict(
                    "Conversation changed since it was loaded".into(),
                ));
            }
            let now = stamp(db)?;
            put_setting(db, &format!("{key}.{id}"), &record.encode(), &now)?;
            index.retain(|entry| entry["id"] != summary["id"]);
            index.insert(0, summary.clone());
            for expired in index.drain(index.len().min(30)..) {
                db.query(
                    "DELETE FROM workspace_settings WHERE key=?",
                    &[format!("{key}.{}", expired["id"].text()).into()],
                )?;
            }
            let index = Json::Array(index);
            put_setting(db, &key, &index.encode(), &now)?;
            Ok(index)
        })
    }

    pub fn delete_pupu_thread(&self, canvas: &str, id: &str) -> Result<Json> {
        self.connect()?.transaction(true, |db| {
            store::require_canvas(db, canvas)?;
            let key = store::pupu_key(canvas);
            let mut index = read_pupu_index(db, &key)?;
            if index.iter().any(|entry| entry["id"].as_str() == Some(id)) && !id.is_empty() {
                index.retain(|entry| entry["id"].as_str() != Some(id));
                db.query(
                    "DELETE FROM workspace_settings WHERE key=?",
                    &[format!("{key}.{id}").into()],
                )?;
                put_setting(db, &key, &Json::Array(index.clone()).encode(), &stamp(db)?)?;
            }
            Ok(Json::Array(index))
        })
    }

    pub fn set_status(&self, id: &str, status: &str, expected: Option<i64>) -> Result<Json> {
        let tag = status_tag(status)?;
        self.connect()?.transaction(true, |db| {
            let card = find_card(db, id)?;
            let revision = card["layout_revision"].i64().unwrap_or(0);
            let raw = card["reader_state_json"].text();
            let mut state = Json::parse(raw)?;
            let changed = update_status(&mut state, &tag, false)?;
            let tags = state["tags"].array().to_vec();
            if !changed { return Ok(tag_result(id, tags, revision)); }
            check_revision(id, revision, expected)?;
            let next = state.encode();
            db.query("UPDATE placement SET reader_state_json=?,layout_revision=layout_revision+1 WHERE id=?", &[next.as_str().into(),id.into()])?;
            history(db, card["view_id"].text(), "编辑状态标签", &[Edit {
                table: "placement", facet: "layout", id, revision,
                before: Some(Json::object([("reader_state_json",raw.into())])),
                after: Json::object([("reader_state_json",next.into())]),
            }])?;
            Ok(tag_result(id, tags, revision + 1))
        })
    }

    pub fn batch_update_cards(&self, updates: &Json) -> Result<Json> {
        let Json::Array(updates) = updates else {
            return Err(Error::Invalid("Card updates must be an array".into()));
        };
        if updates.is_empty() {
            return Err(Error::Invalid("Select at least one card".into()));
        }
        self.connect()?.transaction(true, |db| {
            let mut journal = Journal::default();
            let mut canvas = None;
            let mut seen = HashSet::new();
            let mut cards = Vec::with_capacity(updates.len());
            for update in updates {
                let fields = update
                    .fields()
                    .ok_or_else(|| Error::Invalid("Expected a card update object".into()))?;
                let id = update["id"]
                    .as_str()
                    .filter(|id| !id.trim().is_empty() && !id.contains('\0'))
                    .ok_or_else(|| Error::Invalid("Card ID is required".into()))?;
                if !seen.insert(id) {
                    return Err(Error::Invalid(format!("Duplicate card {id}")));
                }
                let expected = fields
                    .get("layout_revision")
                    .map(|value| {
                        value
                            .i64()
                            .filter(|value| *value >= 0)
                            .ok_or_else(|| Error::Invalid("Invalid layout revision".into()))
                    })
                    .transpose()?;
                let mut card = find_card(db, id)?;
                let view = card["view_id"].text();
                if let Some(canvas) = &canvas {
                    if canvas != view {
                        return Err(Error::Invalid("Select cards on the same board".into()));
                    }
                } else {
                    canvas = Some(view.to_owned());
                }
                let revision = card["layout_revision"].i64().unwrap_or_default();
                check_revision(id, revision, expected)?;
                let mut patch = Json::object([]);
                for axis in ["x", "y"] {
                    if let Some(value) = fields.get(axis) {
                        let coordinate = value
                            .f64()
                            .filter(|value| value.abs() < 1e12)
                            .ok_or_else(|| Error::Invalid("Invalid card coordinates".into()))?;
                        if card[axis].f64() != Some(coordinate) {
                            patch.set(axis, coordinate)?;
                        }
                    }
                }
                let status = fields.get("status");
                let remove = fields.get("remove_status");
                if status.is_some() && remove.is_some() {
                    return Err(Error::Invalid("Choose one status change per card".into()));
                }
                if status.or(remove).is_none()
                    && !fields.contains_key("x")
                    && !fields.contains_key("y")
                {
                    return Err(Error::Invalid(
                        "A card update needs a status or coordinates".into(),
                    ));
                }
                let original = Json::parse(card["reader_state_json"].text())?;
                let mut state = original.clone();
                if let Some(name) = status.or(remove) {
                    update_status(&mut state, &status_tag(name.text())?, remove.is_some())?;
                }
                if !patch.fields_mut()?.is_empty() {
                    pin_layout(&mut state)?;
                }
                if state != original {
                    patch.set("reader_state_json", state.encode())?;
                }
                let fields = patch.fields_mut()?;
                if !fields.is_empty() {
                    for (key, value) in fields {
                        card.set(key, value.clone())?;
                    }
                    journal.patch(db, Table::Placement, id, patch)?;
                    card.set("layout_revision", revision + 1)?;
                }
                cards.push(store::card(db, card)?);
            }
            let batch = journal.record(
                db,
                canvas.as_deref().unwrap_or_default(),
                "批量编辑卡片",
                None,
            )?;
            Ok(Json::object([
                ("changed", batch.is_some().into()),
                ("batch_id", batch.into()),
                ("cards", cards.into()),
            ]))
        })
    }

    pub fn add_freehand_sketch(
        &self,
        canvas: Option<&str>,
        points: &[Json],
        ink: &str,
        stroke_width: f64,
    ) -> Result<Json> {
        if points.len() < 2
            || !matches!(ink, "ink" | "red" | "ocean" | "brass")
            || !stroke_width.is_finite()
            || stroke_width <= 0.0
        {
            return Err(Error::Invalid("Invalid freehand stroke".into()));
        }
        let points = points
            .iter()
            .map(|point| {
                let coordinate = |key: &str| {
                    point[key]
                        .f64()
                        .filter(|v| v.abs() < 1e12)
                        .ok_or_else(|| Error::Invalid("Invalid sketch coordinate".into()))
                };
                let mut sample = Json::object([
                    ("x", coordinate("x")?.into()),
                    ("y", coordinate("y")?.into()),
                ]);
                if let Some(p) = point.fields().and_then(|fields| fields.get("p")) {
                    let pressure = p
                        .f64()
                        .filter(|v| (0.0..=1.0).contains(v))
                        .ok_or_else(|| Error::Invalid("Invalid sketch pressure".into()))?;
                    sample.set("p", pressure)?;
                }
                Ok(sample)
            })
            .collect::<Result<Vec<_>>>()?;
        self.connect()?.transaction(true, |db| {
            let (canvas, mut sketches) = editable_sketches(db, canvas)?;
            let sketch = Json::object([
                ("id", uuid(db)?.into()),
                ("kind", "freehand".into()),
                ("points", points.into()),
                ("ink", ink.into()),
                ("strokeWidth", stroke_width.into()),
                ("filled", false.into()),
                ("fillStyle", "none".into()),
                ("revision", 1_i64.into()),
                ("seed", sketch_seed(db)?),
            ]);
            sketches.push(sketch.clone());
            save_sketches(db, &canvas, sketches, "添加手绘笔迹")?;
            Ok(sketch)
        })
    }

    pub fn add_sticker(&self, canvas: Option<&str>, text: &str, x: f64, y: f64) -> Result<Json> {
        let text = text.trim();
        if text.is_empty() || text.contains('\0') {
            return Err(Error::Invalid("Sticker text is required".into()));
        }
        if !(x.abs() < 1e12 && y.abs() < 1e12) {
            return Err(Error::Invalid("Invalid sticker coordinates".into()));
        }
        self.connect()?.transaction(true, |db| {
            let (canvas, mut sketches) = editable_sketches(db, canvas)?;
            let id = uuid(db)?;
            let sticker = Json::object([
                ("id", id.as_str().into()),
                ("kind", "text".into()),
                (
                    "points",
                    vec![Json::object([("x", x.into()), ("y", y.into())])].into(),
                ),
                ("ink", "ink".into()),
                ("strokeWidth", 2.4.into()),
                ("filled", false.into()),
                ("text", text.into()),
                ("fontSize", 17_i64.into()),
                ("seed", sketch_seed(db)?),
                ("revision", 1_i64.into()),
            ]);
            sketches.push(sticker.clone());
            save_sketches(db, &canvas, sketches, "添加文字贴纸")?;
            Ok(sticker)
        })
    }

    pub fn delete_sticker(&self, canvas: Option<&str>, id: &str) -> Result<Json> {
        self.remove_sketch(canvas, id, true)
    }

    pub fn delete_sketch(&self, canvas: Option<&str>, id: &str) -> Result<Json> {
        self.remove_sketch(canvas, id, false)
    }

    fn remove_sketch(&self, canvas: Option<&str>, id: &str, sticker_only: bool) -> Result<Json> {
        if id.trim().is_empty() || id.contains('\0') {
            return Err(Error::Invalid("Sketch ID is required".into()));
        }
        self.connect()?.transaction(true, |db| {
            let (canvas, mut sketches) = editable_sketches(db, canvas)?;
            let count = sketches.len();
            sketches.retain(|sketch| {
                sketch["id"].text() != id || (sticker_only && sketch["kind"].text() != "text")
            });
            let batch = if sketches.len() == count {
                None
            } else {
                save_sketches(
                    db,
                    &canvas,
                    sketches,
                    if sticker_only {
                        "删除文字贴纸"
                    } else {
                        "擦除手绘"
                    },
                )?
            };
            Ok(Json::object([
                ("id", id.into()),
                ("changed", batch.is_some().into()),
                ("batch_id", batch.into()),
            ]))
        })
    }

    pub fn add_mark(&self, target: &str, kind: &str, note: &str, anchor: &Json) -> Result<Json> {
        self.connect()?
            .transaction(true, |db| add_mark(db, target, kind, note, anchor))
    }

    pub fn resolve_mark(&self, id: &str, resolution: Option<&str>) -> Result<Json> {
        self.connect()?
            .transaction(true, |db| resolve_mark(db, id, resolution))
    }
}

pub(crate) fn append_content_version(
    db: &Connection,
    id: &str,
    previous: &Json,
    body: &str,
    plain: &str,
    now: &str,
    image: Option<&str>,
) -> Result<String> {
    let version = uuid(db)?;
    db.query("INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at,supersedes_version_id)
        VALUES(?,?,1+coalesce((SELECT max(ordinal) FROM content_version WHERE node_id=?),0),?,?,?,'user','user',?,?)",
        &[version.as_str().into(),id.into(),id.into(),body.into(),plain.into(),crate::sha256::hex(body.as_bytes()).into(),now.into(),previous.clone()])?;
    db.query(
        "INSERT INTO node_origin(content_version_id,reference_id,origin_role)
        SELECT ?,reference_id,origin_role FROM node_origin WHERE content_version_id=?",
        &[version.as_str().into(), previous.clone()],
    )?;
    if let Some(image) = image {
        put_setting(
            db,
            &format!("board.image-version.{version}"),
            &Json::from(image).encode(),
            now,
        )?;
    }
    Ok(version)
}

fn validate_card_content(title: &str, body: &str) -> Result<()> {
    if title.contains('\0')
        || body.contains('\0')
        || title.is_empty()
        || title.chars().count() > 240
        || body.len() > 1_048_576
    {
        return Err(Error::Invalid(
            "A note needs a title of 1–240 characters and a body of at most 1 MiB".into(),
        ));
    }
    Ok(())
}

fn find_card(db: &Connection, id: &str) -> Result<Json> {
    store::raw_cards(db, "id", id)?
        .into_iter()
        .next()
        .ok_or_else(|| Error::Missing("Card not found".into()))
}

fn check_revision(id: &str, revision: i64, expected: Option<i64>) -> Result<()> {
    if expected.is_some_and(|value| value != revision) {
        return Err(Error::Conflict(format!(
            "Card {id} changed since it was loaded"
        )));
    }
    Ok(())
}

fn status_tag(status: &str) -> Result<Json> {
    let color = match status {
        "待定" | "未定稿" | "待确认" => "ochre",
        "已定稿" | "已确认" => "sage",
        "风险" => "terracotta",
        "砍项" => "plum",
        _ => return Err(Error::Invalid("Invalid lifecycle or risk tag".into())),
    };
    Ok(Json::object([
        ("name", status.into()),
        ("color", color.into()),
    ]))
}

fn update_status(state: &mut Json, tag: &Json, remove: bool) -> Result<bool> {
    let original = state["tags"].array();
    let mut tags = normalize_tags(original);
    if remove {
        tags.retain(|item| item["name"] != tag["name"]);
    } else {
        apply_tag(&mut tags, tag.clone());
    }
    if tags == original {
        return Ok(false);
    }
    if tags.len() > 12 {
        return Err(Error::Invalid("A card can have at most 12 tags".into()));
    }
    state.set("tags", tags)?;
    if state["presentation"] == Json::Null {
        state.set("presentation", "standard")?;
    }
    state.set("pinned_by_user", true)?;
    state.fields_mut()?.remove("layout_pin_only");
    Ok(true)
}

fn pin_layout(state: &mut Json) -> Result<()> {
    if state["presentation"].as_str().is_some() && state["pinned_by_user"].as_bool() != Some(true) {
        state.set("pinned_by_user", true)?;
        state.set("layout_pin_only", true)?;
    }
    Ok(())
}

fn sketch_seed(db: &Connection) -> Result<Json> {
    db.one("SELECT 1 + (random() & 0x000FFFFFFFFFFFFF) AS seed", &[])?
        .map(|row| row["seed"].clone())
        .ok_or_else(|| Error::Invalid("Could not create a sketch seed".into()))
}

fn editable_sketches(db: &Connection, canvas: Option<&str>) -> Result<(String, Vec<Json>)> {
    let canvas = canvas.map_or_else(|| store::scene_canvas(db), |id| Ok(id.to_owned()))?;
    store::require_canvas(db, &canvas)?;
    let Json::Array(sketches) = store::sketches(db, &canvas)? else {
        return Err(Error::Invalid("Expected a sketch array".into()));
    };
    Ok((canvas, sketches))
}

fn save_sketches(
    db: &Connection,
    canvas: &str,
    sketches: Vec<Json>,
    summary: &str,
) -> Result<Option<String>> {
    let mut journal = Journal::default();
    journal.setting(
        db,
        &store::sketches_key(canvas),
        sketches.into(),
        &stamp(db)?,
    )?;
    journal.record(db, canvas, summary, None)
}

fn link_receipt(id: &Json, changed: bool, batch: Option<String>) -> Json {
    Json::object([
        ("id", id.clone()),
        ("changed", changed.into()),
        ("batch_id", batch.into()),
    ])
}

fn link_rows(db: &Connection, id: Option<&str>, include_deleted: bool) -> Result<Vec<Json>> {
    let versions = store::RELATION_VERSION_FIELDS;
    db.query(&format!(
        "SELECT DISTINCT r.id,v.kind,v.direction,v.explanation,
          coalesce(p1.content_id,p1.document_id,p1.turn_id,v.lhs) AS lhs,
          coalesce(p2.content_id,p2.document_id,p2.turn_id,v.rhs) AS rhs,
          coalesce(json_extract(vp.value_json,'$.lhs'),json_extract(rp.value_json,'$.lhs')) AS lhs_pin,
          coalesce(json_extract(vp.value_json,'$.rhs'),json_extract(rp.value_json,'$.rhs')) AS rhs_pin,
          json_extract(label.value_json,'$') AS label
        FROM semantic_relation r JOIN ({versions}) v ON v.id=r.current_version_id AND v.relation_id=r.id
        LEFT JOIN workspace_settings vp ON vp.key='view.map.relation-pair.'||v.id
        LEFT JOIN workspace_settings rp ON rp.key='view.map.relation-pair.'||r.id
        LEFT JOIN workspace_settings label ON label.key='edge.label.'||r.id
        LEFT JOIN placement p1 ON p1.id=coalesce(json_extract(vp.value_json,'$.lhs'),json_extract(rp.value_json,'$.lhs'))
        LEFT JOIN placement p2 ON p2.id=coalesce(json_extract(vp.value_json,'$.rhs'),json_extract(rp.value_json,'$.rhs'))
        WHERE (?1 IS NULL OR r.id=?1) AND (?2 OR r.deleted_at IS NULL) ORDER BY r.rowid"
    ), &[id.into(), i64::from(include_deleted).into()])
}

fn same_link(row: &Json, from: &Json, to: &Json, kind: &str, direction: &str) -> bool {
    row["kind"].as_str() == Some(kind)
        && row["direction"].as_str() == Some(direction)
        && ((&row["lhs"] == from && &row["rhs"] == to)
            || (direction == "undirected" && &row["lhs"] == to && &row["rhs"] == from))
}

fn link_endpoint<'a>(
    row: &Json,
    placements: &'a [Json],
    side: &str,
    near: Option<&Json>,
) -> Option<&'a Json> {
    let pin = if side == "lhs" { "lhs_pin" } else { "rhs_pin" };
    if let Some(id) = row[pin].as_str() {
        return placements
            .iter()
            .find(|card| card["id"].as_str() == Some(id));
    }
    placements
        .iter()
        .filter(|card| card["target"] == row[side])
        .min_by_key(|card| {
            near.map_or(0, |near| {
                if card["id"] == near["id"] {
                    0
                } else if card["canvas_id"] == near["canvas_id"] {
                    1
                } else {
                    2
                }
            })
        })
}

fn card_link(row: &Json, placements: &[Json], card: &Json) -> Option<Json> {
    let from = link_endpoint(row, placements, "lhs", Some(card))?;
    let to = link_endpoint(row, placements, "rhs", Some(card))?;
    if from["target"] == to["target"] {
        return None;
    }
    let endpoint = |entry: &Json| {
        Json::object(
            ["id", "canvas_id", "canvas_title", "title"].map(|key| (key, entry[key].clone())),
        )
    };
    Some(Json::object([
        ("id", row["id"].clone()),
        ("kind", row["kind"].clone()),
        ("direction", row["direction"].clone()),
        ("explanation", row["explanation"].clone()),
        ("label", row["label"].clone()),
        ("from", endpoint(from)),
        ("to", endpoint(to)),
    ]))
}

fn link_reference(db: &Connection, card: &Json, now: &str) -> Result<String> {
    let version = card["version_id"]
        .as_str()
        .ok_or_else(|| Error::Invalid("Save both cards before connecting them".into()))?;
    let reference = uuid(db)?;
    if card["target_kind"].text() == "document" {
        db.query("INSERT INTO reference_snapshot(id,source_kind,document_version_id,created_at) VALUES (?,'document',?,?)",
            &[reference.as_str().into(), version.into(), now.into()])?;
        db.query(
            "INSERT INTO source_anchor(id,reference_id,segment_order,selector_type,geometry_json)
            VALUES (?,?,0,'whole',json_object('origin','relation_document','title',?))",
            &[
                uuid(db)?.into(),
                reference.as_str().into(),
                card["title"].clone(),
            ],
        )?;
    } else {
        let quote = db.one("SELECT coalesce(nullif(plain_text,''),body_markdown) AS quote FROM content_version WHERE id=?", &[version.into()])?
            .map_or_else(|| card["title"].clone(), |row| {
                if row["quote"].text().is_empty() { card["title"].clone() } else { row["quote"].clone() }
            });
        db.query("INSERT INTO reference_snapshot(id,source_kind,content_version_id,quote_snapshot,created_at) VALUES (?,'content',?,?,?)",
            &[reference.as_str().into(), version.into(), quote, now.into()])?;
    }
    Ok(reference)
}

pub(crate) fn guard_link_restore(db: &Connection, id: &str) -> Result<()> {
    // While a link was removed, the same endpoints may have been connected again.
    for row in link_rows(db, Some(id), true)? {
        if row["lhs"] != Json::Null
            && row["rhs"] != Json::Null
            && link_rows(db, None, false)?.iter().any(|active| {
                active["id"] != row["id"]
                    && same_link(
                        active,
                        &row["lhs"],
                        &row["rhs"],
                        row["kind"].text(),
                        row["direction"].text(),
                    )
            })
        {
            return Err(Error::Conflict(
                "The cards already have this semantic link".into(),
            ));
        }
    }
    Ok(())
}

fn check_coordinates(x: f64, y: f64) -> Result<()> {
    if !(x.abs() < 1e12 && y.abs() < 1e12) {
        return Err(Error::Invalid("Invalid card coordinates".into()));
    }
    Ok(())
}

fn uuid_text(value: &Json) -> bool {
    let text = value.text().as_bytes();
    text.len() == 36
        && text.iter().enumerate().all(|(index, byte)| {
            if matches!(index, 8 | 13 | 18 | 23) {
                *byte == b'-'
            } else {
                byte.is_ascii_hexdigit() && !byte.is_ascii_lowercase()
            }
        })
}

fn valid_pupu_record(record: &Json) -> bool {
    let summary = &record["summary"];
    let messages = &record["messages"];
    let conversation = &record["conversation"];
    uuid_text(&summary["id"])
        && summary["title"].as_str().is_some()
        && summary["updatedAt"].f64().is_some()
        && matches!(messages, Json::Array(_))
        && summary["messageCount"].i64() == i64::try_from(messages.array().len()).ok()
        && messages.array().iter().all(|message| {
            uuid_text(&message["id"])
                && message["createdAt"].f64().is_some()
                && message["user"].as_bool().is_some()
                && message["text"].as_str().is_some()
                && ["modelTurn", "applied", "localExport", "preparing"]
                    .iter()
                    .all(|key| message[*key].as_bool().is_some())
                && message["appliedCount"].i64().is_some()
                && ["sources", "steps", "usage"]
                    .iter()
                    .all(|key| matches!(message[*key], Json::Array(_)))
        })
        && conversation["native"].as_bool().is_some()
        && matches!(conversation["history"], Json::Array(_))
        && conversation["history"].array().iter().all(|item| {
            item.fields().is_some_and(|fields| fields.len() == 1)
                && (item["user"]["_0"].as_str().is_some()
                    || (item["assistant"]["_0"].as_str().is_some()
                        && matches!(item["assistant"]["_1"], Json::Array(_))
                        && item["assistant"]["reasoning"].as_str().is_some())
                    || (item["result"]["_0"].fields().is_some()
                        && item["result"]["_1"].as_str().is_some()))
        })
}

fn read_pupu_index(db: &Connection, key: &str) -> Result<Vec<Json>> {
    match store::setting(db, key)? {
        Json::Null => Ok(Vec::new()),
        Json::Array(index) if index.iter().all(|entry| !entry["id"].text().is_empty()) => Ok(index),
        _ => Err(Error::Invalid("Invalid Pupu thread index".into())),
    }
}

fn tag_result(id: &str, tags: Vec<Json>, revision: i64) -> Json {
    Json::object([
        ("id", id.into()),
        ("tags", tags.into()),
        ("layout_revision", revision.into()),
    ])
}

pub(crate) fn add_mark(
    db: &Connection,
    id: &str,
    kind: &str,
    note: &str,
    anchor: &Json,
) -> Result<Json> {
    if !matches!(kind, "question" | "risk" | "todo" | "approved") {
        return Err(Error::Invalid("Invalid review kind".into()));
    }
    let note = clean_text(note)?;
    let target = store::review_target(db, id)?
        .ok_or_else(|| Error::Missing("Review target not found".into()))?;
    let mark_id = uuid(db)?;
    let now = stamp(db)?;
    let mut mark = Json::object([
        ("id", mark_id.as_str().into()),
        ("target_id", id.into()),
        ("target_title", target["target_title"].clone()),
        ("kind", kind.into()),
        ("note", note.into()),
        ("resolved", false.into()),
        ("created_at", now.into()),
    ]);
    if let Some(region) = target["region_title"].as_str() {
        mark.set("region_title", region)?;
    }
    if anchor != &Json::Null {
        mark.set("anchor", string_map(anchor, true)?)?;
    }
    write_mark(
        db,
        target["canvas_id"].text(),
        &mark_id,
        None,
        &mark,
        "记疑问",
    )?;
    Ok(mark)
}

pub(crate) fn resolve_mark(db: &Connection, id: &str, resolution: Option<&str>) -> Result<Json> {
    let key = format!("{REVIEW_PREFIX}{id}");
    let row = db
        .one(
            "SELECT * FROM workspace_settings WHERE key=?",
            &[key.into()],
        )?
        .ok_or_else(|| Error::Missing("Review mark not found".into()))?;
    let before = Json::parse(row["value_json"].text())?;
    let mut mark = before.clone();
    let target = store::review_target(db, mark["target_id"].text())?
        .ok_or_else(|| Error::Missing("Review target not found".into()))?;
    mark.set("resolved", true)?;
    if mark["resolved_at"] == Json::Null {
        mark.set("resolved_at", stamp(db)?)?;
    }
    if let Some(text) = resolution {
        if text.trim().is_empty() {
            mark.fields_mut()?.remove("resolution");
        } else {
            mark.set("resolution", clean_text(text)?)?;
        }
    }
    if mark != before {
        write_mark(
            db,
            target["canvas_id"].text(),
            id,
            Some(&row),
            &mark,
            "解决疑问",
        )?;
    }
    Ok(mark)
}

fn clean_text(s: &str) -> Result<&str> {
    let s = s.trim();
    if s.is_empty() || s.len() > 8192 {
        return Err(Error::Invalid(
            "Review text requires 1–8192 UTF-8 bytes".into(),
        ));
    }
    Ok(s)
}

pub(crate) fn string_map(value: &Json, numbers: bool) -> Result<Json> {
    let entries = value
        .fields()
        .ok_or_else(|| Error::Invalid("Expected key/value fields".into()))?;
    let mut normalized = BTreeMap::new();
    for (key, value) in entries {
        let text = match value {
            Json::String(s) => s,
            Json::Number(n) if numbers && value.f64().is_some() => n,
            _ => return Err(Error::Invalid("Expected string values".into())),
        };
        normalized.insert(key.clone(), text.as_str().into());
    }
    Ok(Json::Object(normalized))
}

fn write_mark(
    db: &Connection,
    canvas: &str,
    id: &str,
    old: Option<&Json>,
    mark: &Json,
    summary: &str,
) -> Result<()> {
    let key = format!("{REVIEW_PREFIX}{id}");
    let value = mark.encode();
    let now = stamp(db)?;
    put_setting(db, &key, &value, &now)?;
    let mut after = Json::object([("value_json", value.into()), ("updated_at", now.into())]);
    if old.is_none() {
        after.set("key", key.as_str())?;
    }
    history(
        db,
        canvas,
        summary,
        &[Edit {
            table: "workspace_settings",
            facet: "metadata",
            id: &key,
            revision: old.and_then(|r| r["revision"].i64()).unwrap_or(0),
            before: old.map(|r| {
                Json::object([
                    ("value_json", r["value_json"].clone()),
                    ("updated_at", r["updated_at"].clone()),
                ])
            }),
            after,
        }],
    )
}

pub(crate) fn put_setting(db: &Connection, key: &str, value: &str, time: &str) -> Result<()> {
    db.query("INSERT INTO workspace_settings(key,value_json,revision,updated_at) VALUES(?,?,1,?)
        ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json,revision=revision+1,updated_at=excluded.updated_at",
        &[key.into(),value.into(),time.into()])?;
    Ok(())
}

pub(crate) fn uuid(db: &Connection) -> Result<String> {
    // SQLite uses OS randomness for its PRNG. Match Foundation's uppercase UUID text.
    let row = db.one("SELECT upper(hex(randomblob(4))||'-'||hex(randomblob(2))||'-4'||substr(hex(randomblob(2)),2)
        ||'-'||substr('89AB',1+(random() & 3),1)||substr(hex(randomblob(2)),2)||'-'||hex(randomblob(6))) AS id", &[])?.unwrap_or_default();
    Ok(row["id"].text().to_owned())
}

pub(crate) fn stamp(db: &Connection) -> Result<String> {
    let row = db
        .one("SELECT strftime('%Y-%m-%dT%H:%M:%fZ','now') AS stamp", &[])?
        .unwrap_or_default();
    Ok(row["stamp"].text().to_owned())
}

pub(crate) struct Edit<'a> {
    pub table: &'static str,
    pub facet: &'static str,
    pub id: &'a str,
    pub revision: i64,
    pub before: Option<Json>,
    pub after: Json,
}

pub(crate) fn history(
    db: &Connection,
    canvas: &str,
    summary: &str,
    edits: &[Edit<'_>],
) -> Result<()> {
    if edits.is_empty() {
        return Ok(());
    }
    let batch = uuid(db)?;
    let now = stamp(db)?;
    let scope = Json::Array(
        edits
            .iter()
            .map(|e| Json::object([("id", e.id.into()), ("kind", e.table.into())]))
            .collect(),
    )
    .encode();
    let revisions = Json::Object(
        edits
            .iter()
            .rev()
            .map(|e| (e.id.to_owned(), e.revision.into()))
            .collect(),
    )
    .encode();
    db.query("INSERT INTO change_batch(id,status,actor_kind,read_scope_json,write_scope_json,base_revisions_json,
        policy_revision_at_plan,summary,created_at,applied_at)
        SELECT ?,'applied','user',?,?,?,policy_revision,?,?,? FROM workspace WHERE singleton=1",
        &[batch.as_str().into(),scope.as_str().into(),scope.into(),revisions.into(),summary.into(),now.as_str().into(),now.as_str().into()])?;
    for (ordinal, edit) in edits.iter().enumerate() {
        db.query("INSERT INTO change_operation(id,batch_id,ordinal,operation_type,target_kind,target_id,facet,
            expected_revision,before_json,after_json) VALUES(?,?,?,'canvas_region_edit',?,?,?,?,?,?)",
            &[uuid(db)?.into(),batch.as_str().into(),ordinal.into(),edit.table.into(),edit.id.into(),edit.facet.into(),
            edit.revision.into(),edit.before.as_ref().map(Json::encode).into(),edit.after.encode().into()])?;
    }
    let key = store::scoped(canvas, "map.history");
    let mut log = store::setting(db, &key)?;
    if log == Json::Null {
        log = Json::Object(BTreeMap::new());
    }
    let mut applied = log["applied"].array().to_vec();
    applied.push(batch.into());
    log.set("applied", applied)?;
    log.set("undone", Vec::new())?;
    put_setting(db, &key, &log.encode(), &now)
}

#[cfg(test)]
mod sketch_tests {
    use super::*;

    #[test]
    fn pressure_is_optional_and_schema_one_sketch_deletion_is_undoable() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Sketchbook").unwrap();
        store
            .connect()
            .unwrap()
            .batch("INSERT INTO canvas_view(id,title) VALUES ('atlas','Drawing'),('other','Other')")
            .unwrap();
        let samples = Json::parse(r#"[{"x":4,"y":6},{"x":9,"y":8,"p":0.75}]"#).unwrap();
        let sketch = store
            .add_freehand_sketch(Some("atlas"), samples.array(), "ocean", 2.4)
            .unwrap();
        let mut expected = Json::parse(r#"{"kind":"freehand","points":[],"ink":"ocean","strokeWidth":2.4,"filled":false,"fillStyle":"none","revision":1}"#).unwrap();
        assert_eq!(sketch["id"].text().len(), 36);
        assert!(sketch["seed"].i64().unwrap() > 0);
        expected.set("id", sketch["id"].clone()).unwrap();
        expected.set("seed", sketch["seed"].clone()).unwrap();
        expected.set("points", samples).unwrap();
        assert_eq!(sketch, expected);
        let store = Store::open(&root).unwrap();
        assert_eq!(store.info().unwrap()["schema_version"].i64(), Some(1));
        assert_eq!(
            store.scene(Some("atlas")).unwrap()["sketches"].array(),
            std::slice::from_ref(&expected)
        );
        let invalid = Json::parse(r#"[{"x":0,"y":1,"p":2}]"#).unwrap();
        assert!(
            store
                .add_freehand_sketch(Some("atlas"), invalid.array(), "ink", 2.0)
                .is_err()
        );
        let id = sketch["id"].text();
        assert_eq!(
            store.delete_sketch(Some("other"), id).unwrap()["changed"].as_bool(),
            Some(false)
        );
        assert_eq!(
            store.delete_sticker(Some("atlas"), id).unwrap()["changed"].as_bool(),
            Some(false)
        );
        let deleted = store.delete_sketch(Some("atlas"), id).unwrap();
        assert!(
            store.scene(Some("atlas")).unwrap()["sketches"]
                .array()
                .is_empty()
        );
        assert_eq!(
            store.delete_sketch(Some("atlas"), id).unwrap()["changed"].as_bool(),
            Some(false)
        );
        store.rollback_batch(deleted["batch_id"].text()).unwrap();
        assert_eq!(
            store.scene(Some("atlas")).unwrap()["sketches"].array(),
            &[expected]
        );
        std::fs::remove_dir_all(root).unwrap();
    }
}

#[cfg(test)]
mod content_tests {
    use super::*;

    #[test]
    fn capture_tags_and_placement_share_the_content_undo_batch() -> Result<()> {
        let root = std::env::temp_dir().join(Store::new_id()?);
        let store = Store::create(&root, "Notes")?;
        let db = store.connect()?;
        db.batch("INSERT INTO canvas_view(id,title) VALUES('board','Board')")?;
        let card = store.create_card_with_options(
            "board",
            "Observation",
            "",
            (24., 36.),
            CardOptions {
                presentation: "standard",
                region_id: None,
                status: Some("待定"),
                tags: [" # coast ", "", "#", " #山 ", "coast", "#待定"]
                    .map(str::to_owned)
                    .to_vec(),
            },
        )?;
        let names: Vec<_> = card["reader_state"]["tags"]
            .array()
            .iter()
            .map(|tag| tag["name"].text())
            .collect();
        assert_eq!(names, ["待定", "coast", "山"]);
        let batches = store.list_batches(10)?;
        assert_eq!(batches.len(), 1);
        store.rollback_batch(batches[0]["id"].text())?;
        assert!(
            db.one(
                "SELECT reader_state_json FROM placement WHERE id=?",
                &[card["id"].clone()]
            )?
            .is_none()
        );
        assert!(
            db.one(
                "SELECT id FROM content_node WHERE id=? AND deleted_at IS NULL",
                &[card["content_id"].clone()]
            )?
            .is_none()
        );
        std::fs::remove_dir_all(root)?;
        Ok(())
    }

    #[test]
    fn content_edit_checks_shared_revision_and_undo_restores_immutable_version() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Notes").unwrap();
        let db = store.connect().unwrap();
        db.batch("INSERT INTO canvas_view(id,title) VALUES('board','Board')")
            .unwrap();
        let original = store
            .create_sticky_note("board", "First", "Before", 0., 0.)
            .unwrap();
        let id = original["id"].text();
        let revision = original["content_revision"].i64().unwrap();
        db.query(
            "INSERT INTO placement(id,view_id,target_kind,content_id,x,y,width,height,display_mode)
            VALUES('alias','board','content',?,0,0,200,100,'overview')",
            &[original["content_id"].clone()],
        )
        .unwrap();
        let edited = store
            .update_card_content(id, "Second", "**After**", Some(revision))
            .unwrap();
        let reopened = Store::open(&root).unwrap();
        assert_eq!(reopened.info().unwrap()["schema_version"].i64(), Some(1));
        let check_cards = |title: &str, body: &str, version: &Json, expected: i64| {
            let scene = reopened.scene(Some("board")).unwrap();
            assert_eq!(scene["cards"].array().len(), 2);
            for card in scene["cards"].array() {
                assert_eq!(card["title"].text(), title);
                assert_eq!(card["display_markdown"].text(), body);
                assert_eq!(&card["version_id"], version);
                assert_eq!(card["content_revision"].i64(), Some(expected));
            }
        };
        check_cards("Second", "**After**", &edited["version_id"], revision + 1);
        assert!(matches!(
            reopened.update_card_content("alias", "Stale", "Lost", Some(revision)),
            Err(Error::Conflict(_))
        ));
        let noop = reopened
            .update_card_content("alias", "Second", "**After**", Some(revision + 1))
            .unwrap();
        assert_eq!(noop["batch_id"], Json::Null);
        let version = db
            .one(
                "SELECT * FROM content_version WHERE id=?",
                &[edited["version_id"].clone()],
            )
            .unwrap()
            .unwrap();
        assert_eq!(version["supersedes_version_id"], original["version_id"]);
        assert_eq!(
            version["body_sha256"].text(),
            crate::sha256::hex(b"**After**")
        );
        reopened.rollback_batch(edited["batch_id"].text()).unwrap();
        check_cards("First", "Before", &original["version_id"], revision + 2);
        let cleared = reopened
            .update_card_content(id, "First", "", Some(revision + 2))
            .unwrap();
        assert_eq!(cleared["markdown"].text(), "");
        db.query("INSERT INTO reference_snapshot(id,source_kind,content_version_id,created_at) VALUES('ref','content',?,'now')",
            &[cleared["version_id"].clone()]).unwrap();
        let renamed = reopened
            .update_card_content(id, "Renamed", "", cleared["content_revision"].i64())
            .unwrap();
        assert_eq!(renamed["version_id"], cleared["version_id"]);
        reopened.rollback_batch(renamed["batch_id"].text()).unwrap();
        check_cards("First", "", &cleared["version_id"], revision + 5);
        assert!(
            db.query("PRAGMA foreign_key_check", &[])
                .unwrap()
                .is_empty()
        );
        std::fs::remove_dir_all(root).unwrap();
    }
}
