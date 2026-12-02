use crate::{
    Error, Result,
    json::Json,
    mutations::{put_setting, stamp, uuid},
    sqlite::Connection,
    store::{self, Store},
};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Table {
    Canvas,
    Content,
    Membership,
    Placement,
    Region,
    Relation,
    Setting,
    Topic,
}

impl Table {
    const ALL: [Self; 8] = [
        Self::Canvas,
        Self::Content,
        Self::Membership,
        Self::Placement,
        Self::Region,
        Self::Relation,
        Self::Setting,
        Self::Topic,
    ];
    fn name(self) -> &'static str {
        match self {
            Self::Canvas => "canvas_view",
            Self::Content => "content_node",
            Self::Membership => "topic_membership",
            Self::Relation => "semantic_relation",
            Self::Placement => "placement",
            Self::Region => "region",
            Self::Setting => "workspace_settings",
            Self::Topic => "topic",
        }
    }
    fn columns(self) -> &'static [&'static str] {
        match self {
            Self::Canvas => &["id", "title"],
            Self::Content => &["title", "current_version_id", "deleted_at"],
            Self::Membership => &[
                "id",
                "topic_id",
                "target_kind",
                "turn_id",
                "content_id",
                "document_id",
            ],
            Self::Relation => &["current_version_id", "deleted_at"],
            Self::Placement => &[
                "id",
                "view_id",
                "target_kind",
                "turn_id",
                "content_id",
                "document_id",
                "parent_region_id",
                "x",
                "y",
                "width",
                "height",
                "display_mode",
                "reader_state_json",
            ],
            Self::Region => &[
                "id",
                "view_id",
                "topic_id",
                "parent_region_id",
                "x",
                "y",
                "width",
                "height",
                "collapsed",
            ],
            Self::Setting => &["key", "value_json", "updated_at"],
            Self::Topic => &["id", "title", "description", "created_at", "deleted_at"],
        }
    }
    fn revision(self) -> &'static str {
        match self {
            Self::Canvas => "state_revision",
            Self::Content => "content_revision",
            Self::Placement => "layout_revision",
            _ => "revision",
        }
    }
    fn id(self) -> &'static str {
        if self == Self::Setting { "key" } else { "id" }
    }
    fn facet(self) -> &'static str {
        match self {
            Self::Content => "content",
            Self::Membership => "membership",
            Self::Relation => "relation",
            Self::Canvas | Self::Placement | Self::Region => "layout",
            _ => "metadata",
        }
    }

    fn image(self, db: &Connection, id: &str, columns: &[&str]) -> Result<(Option<Json>, i64)> {
        let sql = format!(
            "SELECT {},{} FROM {} WHERE {}=?",
            columns.join(","),
            self.revision(),
            self.name(),
            self.id()
        );
        if let Some(mut row) = db.one(&sql, &[id.into()])? {
            let revision = row
                .fields_mut()?
                .remove(self.revision())
                .and_then(|r| r.i64())
                .unwrap_or(0);
            Ok((Some(row), revision))
        } else {
            Ok((None, 0))
        }
    }
}

struct Change {
    table: Table,
    id: String,
    revision: i64,
    before: Option<Json>,
    after: Option<Json>,
}

fn same(a: &Json, b: &Json) -> bool {
    a == b || a.f64().zip(b.f64()).is_some_and(|(a, b)| a == b)
}

#[derive(Default)]
pub(crate) struct Journal(Vec<Change>);

impl Journal {
    pub fn upsert(&mut self, db: &Connection, table: Table, id: &str, insert: Json) -> Result<()> {
        if table.image(db, id, &[table.id()])?.0.is_some() {
            let mut fields = insert;
            fields.fields_mut()?.remove(table.id());
            self.patch(db, table, id, fields)
        } else {
            self.change(db, table, id, None, Some(insert))
        }
    }

    pub fn patch(&mut self, db: &Connection, table: Table, id: &str, after: Json) -> Result<()> {
        let columns: Vec<_> = fields(table, &after)?.keys().map(String::as_str).collect();
        let (before, _) = table.image(db, id, &columns)?;
        if before.is_none() {
            return Err(Error::Conflict(format!("Missing {} {id}", table.name())));
        }
        self.change(db, table, id, before, Some(after))
    }

    pub fn remove(&mut self, db: &Connection, table: Table, id: &str) -> Result<()> {
        let (before, _) = table.image(db, id, table.columns())?;
        if before.is_some() {
            self.change(db, table, id, before, None)?;
        }
        Ok(())
    }

    pub fn setting(&mut self, db: &Connection, key: &str, value: Json, now: &str) -> Result<()> {
        if store::setting(db, key)? == value {
            return Ok(());
        }
        if db
            .one(
                "SELECT key FROM workspace_settings WHERE key=?",
                &[key.into()],
            )?
            .is_some()
        {
            // Native patches keep the original updated_at in their comparison.
            self.patch(
                db,
                Table::Setting,
                key,
                Json::object([("value_json", value.encode().into())]),
            )
        } else {
            self.upsert(
                db,
                Table::Setting,
                key,
                Json::object([
                    ("key", key.into()),
                    ("value_json", value.encode().into()),
                    ("updated_at", now.into()),
                ]),
            )
        }
    }

    fn change(
        &mut self,
        db: &Connection,
        table: Table,
        id: &str,
        before: Option<Json>,
        after: Option<Json>,
    ) -> Result<()> {
        let payload = before.as_ref().or(after.as_ref()).ok_or_else(invalid)?;
        let names: Vec<_> = fields(table, payload)?.keys().map(String::as_str).collect();
        let (actual, revision) = table.image(db, id, &names)?;
        let matches = |a: &Json, b: &Json| names.iter().all(|key| same(&a[*key], &b[*key]));
        if !match (&actual, &before) {
            (Some(a), Some(b)) => matches(a, b),
            (None, None) => true,
            _ => false,
        } {
            return Err(Error::Conflict(format!(
                "{} {id} changed after the batch",
                table.name()
            )));
        }
        if let Some(after) = &after {
            let next = fields(table, after)?;
            let args: Vec<_> = next.values().cloned().collect();
            if let Some(before) = &before {
                if next.keys().map(String::as_str).ne(names.iter().copied())
                    || names.contains(&table.id())
                {
                    return Err(invalid());
                }
                if matches(before, after) {
                    return Ok(());
                }
                let columns = names
                    .iter()
                    .map(|n| format!("{n}=?"))
                    .collect::<Vec<_>>()
                    .join(",");
                let mut args = args;
                args.push(id.into());
                db.query(
                    &format!(
                        "UPDATE {} SET {columns},{}={}+1 WHERE {}=?",
                        table.name(),
                        table.revision(),
                        table.revision(),
                        table.id()
                    ),
                    &args,
                )?;
            } else {
                if after[table.id()].as_str() != Some(id)
                    || matches!(table, Table::Content | Table::Relation)
                {
                    return Err(invalid());
                }
                let placeholders = vec!["?"; args.len()].join(",");
                db.query(
                    &format!(
                        "INSERT INTO {} ({},{}) VALUES ({placeholders},1)",
                        table.name(),
                        names.join(","),
                        table.revision()
                    ),
                    &args,
                )?;
            }
        } else {
            if fields(table, payload)?.len() != table.columns().len()
                || matches!(table, Table::Content | Table::Relation)
            {
                return Err(invalid());
            }
            db.query(
                &format!("DELETE FROM {} WHERE {}=?", table.name(), table.id()),
                &[id.into()],
            )?;
        }
        if table == Table::Content {
            let row = db
                .one(
                    "SELECT current_version_id,deleted_at FROM content_node WHERE id=?",
                    &[id.into()],
                )?
                .ok_or_else(invalid)?;
            let operation =
                if row["deleted_at"] != Json::Null || row["current_version_id"] == Json::Null {
                    "delete"
                } else {
                    "upsert"
                };
            db.query("INSERT INTO index_outbox(entity_kind,entity_id,version_id,operation,created_at) VALUES ('content',?,?,?,?)",
                &[id.into(), row["current_version_id"].clone(), operation.into(), stamp(db)?.into()])?;
        }
        self.0.push(Change {
            table,
            id: id.to_owned(),
            revision,
            before,
            after,
        });
        Ok(())
    }

    pub fn record(
        self,
        db: &Connection,
        canvas: &str,
        summary: &str,
        rollback: Option<&str>,
    ) -> Result<Option<String>> {
        if self.0.is_empty() {
            return Ok(None);
        }
        let batch = uuid(db)?;
        let now = stamp(db)?;
        let scope = Json::Array(
            self.0
                .iter()
                .map(|e| {
                    Json::object([
                        ("id", e.id.as_str().into()),
                        ("kind", e.table.name().into()),
                    ])
                })
                .collect(),
        )
        .encode();
        let revisions = Json::Object(
            self.0
                .iter()
                .rev()
                .map(|e| (e.id.clone(), e.revision.into()))
                .collect(),
        )
        .encode();
        db.query("INSERT INTO change_batch(id,status,actor_kind,read_scope_json,write_scope_json,base_revisions_json,
            policy_revision_at_plan,summary,created_at,applied_at,rollback_of_batch_id)
            SELECT ?,'applied','cli',?,?,?,policy_revision,?,?,?,? FROM workspace WHERE singleton=1",
            &[batch.as_str().into(),scope.as_str().into(),scope.into(),revisions.into(),
                summary.into(),now.as_str().into(),now.as_str().into(),rollback.into()])?;
        for (ordinal, edit) in self.0.iter().enumerate() {
            let operation = if edit.table == Table::Relation {
                "canvas_relation_edit"
            } else {
                "canvas_region_edit"
            };
            db.query("INSERT INTO change_operation(id,batch_id,ordinal,operation_type,target_kind,target_id,facet,
                expected_revision,before_json,after_json) VALUES(?,?,?,?,?,?,?,?,?,?)",
                &[uuid(db)?.into(),batch.as_str().into(),ordinal.into(),operation.into(),edit.table.name().into(),edit.id.as_str().into(),
                    edit.table.facet().into(),edit.revision.into(),edit.before.as_ref().map(Json::encode).into(),
                    edit.after.as_ref().map(Json::encode).into()])?;
        }
        if rollback.is_none() {
            let key = store::scoped(canvas, "map.history");
            let mut history = store::setting(db, &key)?;
            if history == Json::Null {
                history = Json::object([]);
            }
            let mut applied = history["applied"].array().to_vec();
            applied.push(batch.as_str().into());
            history.set("applied", applied)?;
            history.set("undone", Vec::new())?;
            put_setting(db, &key, &history.encode(), &now)?;
        }
        Ok(Some(batch))
    }
}

pub(crate) const ROLLBACK_OPERATION: &str = "
    (operation_type='canvas_region_edit' AND target_kind IN
        ('canvas_view','content_node','topic_membership','placement','region','workspace_settings','topic'))
    OR (operation_type='canvas_relation_edit' AND target_kind='semantic_relation')";

fn invalid() -> Error {
    Error::Invalid("Unsupported board change operation".into())
}

fn fields(table: Table, value: &Json) -> Result<&std::collections::BTreeMap<String, Json>> {
    value
        .fields()
        .filter(|fields| {
            !fields.is_empty() && fields.keys().all(|k| table.columns().contains(&k.as_str()))
        })
        .ok_or_else(invalid)
}

impl Store {
    pub fn rollback_batch(&self, id: &str) -> Result<Json> {
        self.connect()?.transaction(true, |db| {
            let row = db.one("SELECT status,rollback_of_batch_id FROM change_batch WHERE id=?", &[id.into()])?
                .ok_or_else(|| Error::Missing("Batch not found".into()))?;
            if row["status"].text() != "applied" || row["rollback_of_batch_id"] != Json::Null {
                return Err(Error::Conflict("Only an applied canvas batch can be rolled back".into()));
            }
            let operations = db.query(&format!("SELECT *,({ROLLBACK_OPERATION}) AS supported FROM change_operation WHERE batch_id=? ORDER BY ordinal DESC"), &[id.into()])?;
            let mut journal = Journal::default();
            for op in operations {
                if op["supported"].i64() != Some(1) { return Err(Error::Conflict("This batch uses a journal operation that Studio cannot roll back".into())); }
                let table = Table::ALL.into_iter().find(|t| t.name() == op["target_kind"].text()).ok_or_else(invalid)?;
                let target = op["target_id"].text();
                let decode = |field: &str| op[field].as_str().map(Json::parse).transpose();
                let previous = decode("after_json")?;
                let next = decode("before_json")?;
                // The active canvas is a view preference. Keep a newer navigation choice.
                if table == Table::Setting && target == "view.activeCanvas"
                    && let Some(expected) = previous.as_ref().and_then(|row| row["value_json"].as_str())
                    && store::setting(db, target)? != Json::parse(expected)?
                {
                    continue;
                }
                if next.is_none() {
                    guard_removal(db, table, target)?;
                }
                if table == Table::Content && next.as_ref().is_some_and(|n| n.fields().is_some_and(|f| f.contains_key("current_version_id"))) {
                    let version = previous.as_ref().and_then(|p| p["current_version_id"].as_str()).unwrap_or("");
                    let hiding = next.as_ref().is_some_and(|p| p["deleted_at"] != Json::Null);
                    let moving_version = next.as_ref().and_then(|row| row["current_version_id"].as_str()) != Some(version);
                    if db.one("SELECT 1 FROM draft WHERE content_id=? UNION ALL
                        SELECT 1 FROM reference_snapshot WHERE content_version_id=? AND ? UNION ALL
                        SELECT 1 FROM placement WHERE content_id=? AND ? LIMIT 1",
                        &[target.into(), version.into(), i64::from(moving_version || hiding).into(), target.into(), i64::from(hiding).into()])?.is_some() {
                        return Err(Error::Conflict(format!("Content {target} has newer dependencies")));
                    }
                }
                if table == Table::Relation && next.as_ref().is_some_and(|row| {
                    row.fields().is_some_and(|fields| fields.get("deleted_at") == Some(&Json::Null))
                }) {
                    crate::mutations::guard_link_restore(db, target)?;
                }
                let restoring = previous.is_none() && next.is_some();
                journal.change(db, table, target, previous, next)?;
                if restoring {
                    let revision = op["expected_revision"].i64().unwrap_or(0);
                    let sql = format!("UPDATE {} SET {}=max({},?+1) WHERE {}=?",
                        table.name(),table.revision(),table.revision(),table.id());
                    db.query(&sql,&[revision.into(),target.into()])?;
                }
            }
            let batch = journal.record(db, "", "回滚画板变更", Some(id))?.ok_or_else(invalid)?;
            db.query("UPDATE change_batch SET status='rolled_back' WHERE id=?", &[id.into()])?;
            for row in db.query("SELECT key,value_json FROM workspace_settings WHERE key='map.history' OR key GLOB 'canvas.*.map.history'", &[])? {
                let mut history = Json::parse(row["value_json"].text())?;
                let mut changed = false;
                for field in ["applied", "undone"] {
                    let mut stack = history[field].array().to_vec();
                    let len = stack.len();
                    stack.retain(|value| value.as_str() != Some(id));
                    if stack.len() != len { changed = true; history.set(field, stack)?; }
                }
                if changed { put_setting(db, row["key"].text(), &history.encode(), &stamp(db)?)?; }
            }
            let active = store::setting(db, "view.activeCanvas")?;
            if let Some(active_id) = active.as_str()
                && db.one("SELECT 1 FROM canvas_view WHERE id=?", &[active_id.into()])?.is_none()
            {
                let fallback = store::scene_canvas(db)?;
                let active = if fallback.is_empty() { Json::Null } else { Json::from(fallback) };
                put_setting(db, "view.activeCanvas", &active.encode(), &stamp(db)?)?;
            }
            Ok(Json::object([("batch_id", batch.into()), ("rollback_of_batch_id", id.into()), ("status", "rolled_back".into())]))
        })
    }
}

fn guard_removal(db: &Connection, table: Table, id: &str) -> Result<()> {
    let sql = match table {
        Table::Placement => "SELECT 1 FROM workspace_settings WHERE key GLOB 'view.board.review.*'
            AND json_extract(value_json,'$.target_id')=?1
            UNION ALL SELECT 1 FROM placement WHERE json_extract(reader_state_json,'$.board_parent')=?1
            UNION ALL SELECT 1 FROM semantic_relation r JOIN workspace_settings s
                ON s.key IN ('view.map.relation-pair.'||r.id,'view.map.relation-pair.'||r.current_version_id)
                WHERE r.deleted_at IS NULL AND r.current_version_id IS NOT NULL
                AND ?1 IN (json_extract(s.value_json,'$.lhs'),json_extract(s.value_json,'$.rhs')) LIMIT 1",
        Table::Region => "SELECT 1 FROM workspace_settings WHERE key GLOB 'view.board.review.*'
            AND json_extract(value_json,'$.target_id')=?1
            UNION ALL SELECT 1 FROM placement WHERE parent_region_id=?1
            UNION ALL SELECT 1 FROM region WHERE parent_region_id=?1 LIMIT 1",
        Table::Canvas => "SELECT 1 FROM workspace_settings WHERE key GLOB 'canvas.question.*'
            AND json_extract(value_json,'$.canvasID')=?1
            UNION ALL SELECT 1 FROM placement WHERE view_id=?1
            UNION ALL SELECT 1 FROM region WHERE view_id=?1 LIMIT 1",
        _ => return Ok(()),
    };
    if db.one(sql, &[id.into()])?.is_some() {
        return Err(Error::Conflict(format!("{id} has newer dependencies")));
    }
    Ok(())
}
