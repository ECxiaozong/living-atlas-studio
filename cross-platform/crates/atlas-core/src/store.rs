use crate::{
    Error, Result, board_markdown::single_line, json::Json, sha256, sqlite::Connection, widget,
};
use std::{
    collections::{HashMap, HashSet},
    fmt::Write,
    fs,
    path::{Component, Path, PathBuf},
};

pub const REVIEW_PREFIX: &str = "view.board.review.";
const VISIBLE: &str = "p.view_id<>'reading' AND n.deleted_at IS NULL AND d.deleted_at IS NULL AND q.deleted_at IS NULL";
const PLACEMENT_JOINS: &str = "
    FROM placement p
    LEFT JOIN content_node n ON n.id=p.content_id
    LEFT JOIN document d ON d.id=p.document_id
    LEFT JOIN inquiry_turn it ON it.id=p.turn_id
    LEFT JOIN content_node q ON q.id=it.question_node_id
";
const CARD_TITLE: &str = "coalesce(nullif(n.title,''),nullif(d.title,''),nullif(q.title,''),substr(qv.plain_text,1,160))";
const CARD_FIELDS: &str = "
      n.content_revision,
      coalesce(CASE WHEN json_type(p.reader_state_json,'$.presentation') IS NULL
          THEN coalesce(cd.saved_at,dd.saved_at,gd.saved_at) END,
          v.created_at,dv.created_at,av.created_at,it.created_at,n.created_at,d.created_at) AS updated_at,
      coalesce(n.current_version_id,dv.id,a.current_version_id) AS version_id,
      coalesce(v.body_markdown,dv.markdown_text,dv.plain_text,av.body_markdown,qv.body_markdown,'') AS saved_markdown,
      coalesce(cd.body_text,dd.body_text,gd.body_text) AS draft,
      dv.original_asset_sha256,d.kind AS document_kind,dv.source_url,qv.body_markdown AS question,
      coalesce(v.body_markdown,dv.markdown_text,av.body_markdown,qv.body_markdown,'') AS review_body,
      json_extract(ocr.value_json,'$') AS ocr
";
const CARD_VERSIONS: &str = "
    LEFT JOIN content_version v ON v.id=n.current_version_id
    LEFT JOIN content_version qv ON qv.id=it.question_version_id
    LEFT JOIN content_node a ON a.id=it.answer_node_id
    LEFT JOIN content_version av ON av.id=a.current_version_id
    LEFT JOIN document_version dv ON dv.id=coalesce(json_extract(p.reader_state_json,'$.pdf_page.version'),d.current_version_id) AND dv.document_id=d.id
";
const CARD_JOINS: &str = "
    LEFT JOIN draft cd ON cd.content_id=p.content_id
    LEFT JOIN draft dd ON dd.document_id=p.document_id
    LEFT JOIN draft gd ON gd.generation_run_id=(SELECT id FROM generation_run WHERE turn_id=it.id ORDER BY rowid DESC LIMIT 1)
    LEFT JOIN workspace_settings image ON image.key='board.image-version.'||v.id
    LEFT JOIN workspace_settings ocr ON ocr.key='board.ocr.'||json_extract(image.value_json,'$')
";

#[derive(Clone, Debug)]
pub struct Store {
    root: PathBuf,
}

pub struct File {
    pub bytes: Vec<u8>,
    pub mime: String,
}

impl Store {
    pub fn create(root: impl AsRef<Path>, title: &str) -> Result<Self> {
        let root = root.as_ref();
        let title = title.trim();
        if title.is_empty() {
            return Err(Error::Invalid("Enter a workspace title".into()));
        }
        fs::create_dir_all(root.join("assets"))?;
        let path = root.join("workspace.sqlite");
        fs::File::create_new(&path)?;
        let result = (|| {
            let db = Connection::open(&path, false)?;
            db.batch(include_str!("schema.sql"))?;
            let now = crate::mutations::stamp(&db)?;
            db.query(
                "INSERT INTO workspace(id,singleton,title,created_at,updated_at) VALUES(?,1,?,?,?)",
                &[
                    Self::new_id()?.into(),
                    title.into(),
                    now.as_str().into(),
                    now.into(),
                ],
            )?;
            Self::open(root)
        })();
        if result.is_err() {
            let _ = fs::remove_file(path);
        }
        result
    }

    pub fn new_id() -> Result<String> {
        let db = Connection::open(Path::new(":memory:"), true)?;
        let row = db
            .one("SELECT lower(hex(randomblob(16))) AS bits", &[])?
            .unwrap();
        let bits = row["bits"].text();
        let variant =
            b"89ab"[(u8::from_str_radix(&bits[16..17], 16).unwrap() & 3) as usize] as char;
        Ok(format!(
            "{}-{}-4{}-{variant}{}-{}",
            &bits[..8],
            &bits[8..12],
            &bits[13..16],
            &bits[17..20],
            &bits[20..]
        ))
    }

    pub fn workspace_meta(&self) -> Result<(String, String)> {
        let row = workspace(&self.read_only()?)?;
        Ok((row["id"].text().to_owned(), row["title"].text().to_owned()))
    }

    pub fn scrubbed_snapshot(&self, path: &Path) -> Result<()> {
        let filename = path
            .to_str()
            .ok_or_else(|| Error::Invalid("Invalid snapshot path".into()))?;
        self.read_only()?
            .query("VACUUM INTO ?", &[filename.into()])?;
        Self::scrub_settings(&Connection::open(path, false)?)
    }

    pub fn scrub_settings(db: &Connection) -> Result<()> {
        db.batch("DELETE FROM workspace_settings WHERE lower(key) GLOB 'credential.*'
            OR lower(key) GLOB 'secret.*' OR lower(key) GLOB 'cli.auth.*'
            OR lower(key) GLOB 'automation.permission.*' OR lower(key) GLOB 'device.authorization.*';
            VACUUM")
    }

    pub fn open(root: impl AsRef<Path>) -> Result<Self> {
        let root = root.as_ref().canonicalize()?;
        let store = Self { root };
        let db = store.read_only()?;
        let version = db.one("SELECT schema_version FROM schema_meta WHERE singleton=1 AND application_id='living-atlas'", &[])?;
        if version.as_ref().and_then(|v| v["schema_version"].i64()) != Some(1) {
            return Err(Error::Invalid(
                "Expected Living Atlas schema version 1".into(),
            ));
        }
        if db
            .one("SELECT id FROM workspace WHERE singleton=1", &[])?
            .is_none()
        {
            return Err(Error::Invalid("Workspace metadata is missing".into()));
        }
        Ok(store)
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub(crate) fn connect(&self) -> Result<Connection> {
        Connection::open(&self.root.join("workspace.sqlite"), false)
    }

    pub(crate) fn read_only(&self) -> Result<Connection> {
        Connection::open_read_only(&self.root.join("workspace.sqlite"))
    }

    pub fn board_index(&self) -> Result<Vec<Json>> {
        board_index(&self.read_only()?)
    }

    /// The macOS recovery path compares the complete schema before admitting a snapshot.
    pub fn verify_schema_v1(db: &Connection) -> Result<()> {
        let expected = Connection::open(Path::new(":memory:"), true)?;
        expected.batch(include_str!("schema.sql"))?;
        let definitions = "SELECT type,name,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'
            AND sql IS NOT NULL ORDER BY type,name";
        if db.query(definitions, &[])? != expected.query(definitions, &[])? {
            return Err(Error::Invalid(
                "Unsupported workspace schema definitions".into(),
            ));
        }
        Ok(())
    }

    pub fn canvases(&self) -> Result<Vec<Json>> {
        canvases(&self.connect()?)
    }

    pub fn scene(&self, canvas: Option<&str>) -> Result<Json> {
        self.connect()?.transaction(false, |db| scene(db, canvas))
    }

    pub fn info(&self) -> Result<Json> {
        self.read_only()?.transaction(false, |db| {
            let tabs = canvases(db)?;
            let board_index = board_index(db)?;
            let marks = enriched_marks(db)?;
            let mut stickers = HashSet::new();
            for tab in &tabs {
                for note in sketches(db, tab["id"].text())?.array() {
                    if note["kind"].text() == "text" && !note["text"].text().trim().is_empty() {
                        stickers.insert(note["id"].text().to_owned());
                    }
                }
            }
            Ok(Json::object([
                ("schema_version", 1_i64.into()),
                ("workspace", workspace(db)?),
                ("boards", tabs.len().into()),
                ("canvases", tabs.clone().into()),
                ("board_index", board_index.into()),
                ("regions", sum(&tabs, "region_count").into()),
                ("cards", sum(&tabs, "card_count").into()),
                (
                    "unresolved_marks",
                    marks.iter().filter(|m| !resolved(m)).count().into(),
                ),
                ("sketch_annotations", stickers.len().into()),
            ]))
        })
    }

    pub fn list_board_tags(&self, canvas_id: Option<&str>) -> Result<Json> {
        self.read_only()?.transaction(false, |db| {
            let (canvas, title) = report_canvas(db, canvas_id)?;
            let cards = db.query(
                &format!(
                    "SELECT p.id, json_extract(p.reader_state_json,'$.tags') AS tags
                    {PLACEMENT_JOINS} WHERE p.view_id=? AND {VISIBLE}
                    AND json_type(p.reader_state_json,'$.tags')='array' ORDER BY p.id"
                ),
                &[canvas.as_str().into()],
            )?;
            crate::tags::board_tags(&canvas, &title, &cards)
        })
    }

    pub fn marks(&self, canvas: Option<&str>, unresolved: bool) -> Result<Json> {
        self.board_marks(canvas, None, unresolved)
    }

    pub fn board_marks(
        &self,
        canvas: Option<&str>,
        board: Option<&str>,
        unresolved: bool,
    ) -> Result<Json> {
        self.connect()?.transaction(false, |db| {
            let mut scope = None;
            let mut board_canvas = String::new();
            if let Some(board) = board {
                let placements = db.query(
                    "SELECT id,view_id,parent_region_id FROM placement
                    WHERE view_id<>'reading' AND json_extract(reader_state_json,'$.board_id')=?
                    ORDER BY view_id,id",
                    &[board.into()],
                )?;
                let saved = setting(db, &format!("board.canvas.{board}"))?;
                if placements.is_empty()
                    && saved == Json::Null
                    && setting(db, &format!("board.title.{board}"))? == Json::Null
                {
                    return Err(Error::Missing("Board not found".into()));
                }
                board_canvas = canvas
                    .or(saved.as_str())
                    .or_else(|| placements.first().map(|row| row["view_id"].text()))
                    .ok_or_else(|| Error::Missing("Board not found".into()))?
                    .to_owned();
                if saved.as_str().is_some_and(|id| id != board_canvas)
                    || (!placements.is_empty()
                        && !placements
                            .iter()
                            .any(|row| row["view_id"].text() == board_canvas))
                {
                    return Err(Error::Missing("Board not found on this canvas".into()));
                }
                let mut targets = HashSet::new();
                let regions: HashMap<_, _> = regions(db, &board_canvas)?
                    .into_iter()
                    .map(|row| (row["id"].text().to_owned(), row["parent_region_id"].clone()))
                    .collect();
                for row in placements
                    .iter()
                    .filter(|row| row["view_id"].text() == board_canvas)
                {
                    targets.insert(row["id"].text().to_owned());
                    let mut parent = row["parent_region_id"].as_str();
                    while let Some(id) = parent.filter(|id| targets.insert((*id).to_owned())) {
                        parent = regions.get(id).and_then(Json::as_str);
                    }
                }
                scope = Some(targets);
            }
            let canvas = board.map(|_| board_canvas.as_str()).or(canvas);
            let includes = |target: &str| scope.as_ref().is_none_or(|ids| ids.contains(target));
            let marks: Vec<_> = enriched_marks(db)?
                .into_iter()
                .filter(|m| {
                    (!unresolved || !resolved(m))
                        && canvas.is_none_or(|id| m["canvas_id"].text() == id)
                        && includes(m["target_id"].text())
                })
                .collect();
            let selected = canvas.or_else(|| marks.first().map(|m| m["canvas_id"].text()));
            let scene = if canvases(db)?.is_empty() {
                Json::Null
            } else {
                scene(db, selected)?
            };
            let annotations = scene["sketch_annotations"]
                .array()
                .iter()
                .filter(|note| {
                    includes(note["target_card_id"].text()) || includes(note["region_id"].text())
                })
                .cloned()
                .collect::<Vec<_>>();
            Ok(Json::object([
                ("total", marks.len().into()),
                ("marks", marks.into()),
                ("next_offset", Json::Null),
                ("sketch_annotations", annotations.into()),
            ]))
        })
    }

    pub fn thread(&self, canvas: &str, id: &str) -> Result<Json> {
        self.connect()?.transaction(false, |db| {
            require_canvas(db, canvas)?;
            let key = pupu_key(canvas);
            let index = setting(db, &key)?;
            if !index
                .array()
                .iter()
                .any(|summary| summary["id"].text() == id)
            {
                return Err(Error::Missing("Thread not found".into()));
            }
            let result = setting(db, &format!("{key}.{id}"))?;
            if result == Json::Null {
                return Err(Error::Missing("Thread not found".into()));
            }
            Ok(result)
        })
    }

    pub fn asset(&self, key: &str) -> Result<File> {
        self.read_asset(&self.read_only()?, key)
    }

    pub(crate) fn read_asset(&self, db: &Connection, key: &str) -> Result<File> {
        if !safe_relative(key) {
            return Err(Error::Invalid("Invalid asset path".into()));
        }
        let name = key.strip_prefix("assets/").unwrap_or(key);
        let leaf = name.rsplit('/').next().unwrap_or_default();
        let hash = leaf.split('.').next().filter(|s| is_hash(s));
        let relative = format!("assets/{name}");
        if let Some(row) = db.one(
            "SELECT * FROM asset WHERE relative_path=? OR sha256=? ORDER BY relative_path=? DESC LIMIT 1",
            &[relative.as_str().into(), hash.into(), relative.as_str().into()],
        )? {
            if row["status"].text() != "ready" { return Err(Error::Missing("Asset is missing".into())); }
            let asset_path = row["relative_path"].text();
            if !asset_path.starts_with("assets/") { return Err(Error::Invalid("Invalid database asset path".into())); }
            let path = self.asset_path(asset_path)?;
            let bytes = fs::read(path)?;
            if hash.is_some_and(|expected| expected != row["sha256"].text())
                || sha256::hex(&bytes) != row["sha256"].text()
                || row["byte_count"].i64() != Some(bytes.len() as i64) {
                return Err(Error::Invalid("Asset checksum mismatch".into()));
            }
            let mime = row["media_type"].text().split(';').next().unwrap_or("").trim().to_ascii_lowercase();
            return Ok(File { bytes, mime: safe_asset_mime(&mime).into() });
        }
        // Historical flat attachments may be referenced by filename without a catalog row.
        let path = self.asset_path(&relative)?;
        let mime = safe_asset_mime(mime_for(&path)).into();
        let bytes = fs::read(path)?;
        if hash.is_some_and(|expected| sha256::hex(&bytes) != expected) {
            return Err(Error::Invalid("Asset checksum mismatch".into()));
        }
        Ok(File { bytes, mime })
    }

    fn asset_path(&self, relative: &str) -> Result<PathBuf> {
        let root = self.root.join("assets").canonicalize()?;
        if !root.starts_with(&self.root) {
            return Err(Error::Invalid("Asset directory escapes workspace".into()));
        }
        confined_file(&root, relative.trim_start_matches("assets/"))
    }
}

pub(crate) fn board_index(db: &Connection) -> Result<Vec<Json>> {
    db.query("
                WITH destinations(board_id,canvas_id) AS (
                    SELECT json_extract(reader_state_json,'$.board_id'),view_id
                    FROM placement WHERE view_id<>'reading' AND json_type(reader_state_json,'$.board_id')='text'
                    UNION
                    SELECT substr(key,length('board.canvas.')+1),json_extract(value_json,'$')
                    FROM workspace_settings WHERE key GLOB 'board.canvas.*'
                )
                SELECT d.board_id,d.canvas_id,coalesce(json_extract(s.value_json,'$'),c.title) AS title
                FROM destinations d JOIN canvas_view c ON c.id=d.canvas_id
                LEFT JOIN workspace_settings s ON s.key='board.title.'||d.board_id
                WHERE d.board_id<>'' ORDER BY d.canvas_id,d.board_id", &[])
}

pub(crate) fn workspace(db: &Connection) -> Result<Json> {
    db.one(
        "SELECT id,title,policy_revision FROM workspace WHERE singleton=1",
        &[],
    )?
    .ok_or_else(|| Error::Missing("Workspace metadata is missing".into()))
}

fn sum(tabs: &[Json], field: &str) -> i64 {
    tabs.iter().filter_map(|tab| tab[field].i64()).sum()
}

pub(crate) fn canvases(db: &Connection) -> Result<Vec<Json>> {
    db.query(
        &format!(
            "SELECT c.*, c.rowid AS sequence,
        (SELECT count(*) {PLACEMENT_JOINS} WHERE p.view_id=c.id AND {VISIBLE}) AS card_count,
        (SELECT count(*) FROM region r WHERE r.view_id=c.id) AS region_count
        FROM canvas_view c WHERE c.id<>'reading' ORDER BY c.id='atlas' DESC,c.rowid"
        ),
        &[],
    )
}

pub(crate) fn setting(db: &Connection, key: &str) -> Result<Json> {
    db.one(
        "SELECT value_json FROM workspace_settings WHERE key=?",
        &[key.into()],
    )?
    .map_or(Ok(Json::Null), |row| Json::parse(row["value_json"].text()))
}

pub(crate) fn pupu_key(canvas: &str) -> String {
    format!("view.pupu.threads.v1.{canvas}")
}

pub(crate) fn scoped(canvas: &str, key: &str) -> String {
    if canvas == "atlas" {
        key.into()
    } else {
        format!("canvas.{canvas}.{key}")
    }
}

pub(crate) fn report_canvas(db: &Connection, canvas_id: Option<&str>) -> Result<(String, String)> {
    let canvas = match canvas_id {
        Some(id) => id.to_owned(),
        None => scene_canvas(db)?,
    };
    let board = db.one(
        "SELECT title FROM canvas_view WHERE id=? AND id<>'reading'",
        &[canvas.as_str().into()],
    )?;
    if canvas_id.is_some() && board.is_none() {
        return Err(crate::Error::Missing("Board not found".into()));
    }
    Ok((canvas, board.unwrap_or_default()["title"].text().to_owned()))
}

pub(crate) fn require_canvas(db: &Connection, canvas: &str) -> Result<()> {
    if db
        .one(
            "SELECT id FROM canvas_view WHERE id=? AND id<>'reading'",
            &[canvas.into()],
        )?
        .is_none()
    {
        return Err(Error::Missing("Board not found".into()));
    }
    Ok(())
}

pub(crate) fn regions(db: &Connection, canvas: &str) -> Result<Vec<Json>> {
    db.query("SELECT r.*,coalesce(json_extract(s.value_json,'$'),t.title) AS title,t.description
        FROM region r LEFT JOIN topic t ON t.id=r.topic_id
        LEFT JOIN workspace_settings s ON s.key='region.title.'||r.id WHERE r.view_id=? ORDER BY r.rowid", &[canvas.into()])
}

pub(crate) fn link_placements(db: &Connection) -> Result<Vec<Json>> {
    db.query(
        &format!(
            "SELECT p.id,p.view_id AS canvas_id,c.title AS canvas_title,
          coalesce(p.content_id,p.document_id,p.turn_id) AS target,
          {CARD_TITLE} AS title
        {PLACEMENT_JOINS} JOIN canvas_view c ON c.id=p.view_id
        LEFT JOIN content_version qv ON qv.id=it.question_version_id
        WHERE {VISIBLE} ORDER BY p.rowid"
        ),
        &[],
    )
}

// Metadata for placement-based navigation and export, without card bodies or assets.
pub(crate) fn placement_summaries(db: &Connection, canvas: &str) -> Result<Vec<Json>> {
    let mut rows = db.query(
        &format!(
            "SELECT p.id,p.x,p.y,p.parent_region_id,p.reader_state_json,
        coalesce(p.content_id,p.document_id,p.turn_id) AS target,{CARD_TITLE} AS title
        {PLACEMENT_JOINS} LEFT JOIN content_version qv ON qv.id=it.question_version_id
        WHERE p.view_id=? AND {VISIBLE} ORDER BY p.rowid"
        ),
        &[canvas.into()],
    )?;
    for row in &mut rows {
        row.set(
            "reader_state",
            Json::parse(row["reader_state_json"].text())?,
        )?;
    }
    Ok(rows)
}

pub(crate) fn search_placements(db: &Connection, canvas: &str) -> Result<Vec<Json>> {
    db.query(
        &format!(
            "SELECT p.id,p.parent_region_id,p.reader_state_json,{CARD_TITLE} AS title,
            coalesce(nullif(v.plain_text,''),v.body_markdown,nullif(dv.plain_text,''),dv.markdown_text,
                CASE WHEN a.deleted_at IS NULL THEN coalesce(nullif(av.plain_text,''),av.body_markdown) END) AS body,
            coalesce(nullif(qv.plain_text,''),qv.body_markdown) AS question
            {PLACEMENT_JOINS} {CARD_VERSIONS}
            WHERE p.view_id=? AND {VISIBLE} ORDER BY p.rowid"
        ),
        &[canvas.into()],
    )
}

pub(crate) fn raw_cards(db: &Connection, column: &str, value: &str) -> Result<Vec<Json>> {
    // Callers choose identifiers from the two fixed queries below.
    let predicate = match column {
        "id" => "p.id=?",
        "view_id" => "p.view_id=?",
        _ => return Err(Error::Invalid("Invalid placement query".into())),
    };
    db.query(
        &format!(
            "SELECT p.*,coalesce(p.content_id,p.document_id,p.turn_id) AS target,
        {CARD_TITLE} AS title,{CARD_FIELDS} {PLACEMENT_JOINS} {CARD_VERSIONS} {CARD_JOINS}
        WHERE {predicate} AND {VISIBLE} ORDER BY p.rowid"
        ),
        &[value.into()],
    )
}

pub(crate) fn card(db: &Connection, mut row: Json) -> Result<Json> {
    let state = Json::parse(row["reader_state_json"].text())?;
    let saved = row["saved_markdown"].text();
    let body = if state["presentation"].as_str().is_some() || state["pdf_page"] != Json::Null {
        saved
    } else {
        row["draft"].as_str().unwrap_or(saved)
    };
    let (descriptor, display) = widget::extract(body);
    let body = body.to_owned();
    let tags = crate::mutations::normalize_tags(state["tags"].array());
    let width = row["width"].f64().unwrap_or(248.0);
    let height = row["height"].f64().unwrap_or(116.0);
    let (width, height) = if state["pdf_page"] != Json::Null {
        (
            state["pdf_page"]["width"].f64().unwrap_or(width),
            state["pdf_page"]["height"]
                .f64()
                .map(|h| h + 36.0)
                .unwrap_or(height),
        )
    } else if state["presentation"].as_str().is_some() {
        (width, height)
    } else if row["display_mode"].text() == "reading" {
        (
            if width == 248.0 {
                400.0
            } else {
                width.max(320.0)
            },
            if height == 116.0 {
                if row["target_kind"].text() == "turn" {
                    368.0
                } else {
                    340.0
                }
            } else {
                height.max(220.0)
            },
        )
    } else {
        (286.0, 116.0)
    };
    row.set("markdown", body)?;
    row.set("display_markdown", display)?;
    row.set("tags", tags)?;
    row.set("display_width", width)?;
    row.set("display_height", height)?;
    row.set("widget", descriptor)?;
    let source = state["source_version_id"].as_str().or_else(|| {
        (row["target_kind"].text() == "document")
            .then(|| row["version_id"].as_str())
            .flatten()
    });
    let images = source
        .map(|version| image_refs(db, version))
        .transpose()?
        .unwrap_or_default();
    row.set("image_refs", images)?;
    row.set("reader_state", state)?;
    row.fields_mut()?.remove("reader_state_json");
    row.fields_mut()?.remove("review_body");
    Ok(row)
}

fn image_refs(db: &Connection, version: &str) -> Result<Json> {
    let rows = db.query("SELECT original_reference,asset_sha256 FROM document_asset WHERE document_version_id=? AND role='image'", &[version.into()])?;
    let allowed: HashSet<_> = rows.iter().map(|r| r["asset_sha256"].text()).collect();
    let mut refs: std::collections::BTreeMap<_, _> = rows
        .iter()
        .filter(|r| r["original_reference"] != Json::Null)
        .map(|r| {
            (
                r["original_reference"].text().to_owned(),
                r["asset_sha256"].clone(),
            )
        })
        .collect();
    if let Some(row) = db.one("SELECT json_extract(source_metadata_json,'$.image_aliases') AS aliases FROM document_version WHERE id=?", &[version.into()])?
        && let Some(raw) = row["aliases"].as_str() {
        let aliases = Json::parse(raw)?;
        for (name,hash) in aliases.fields().into_iter().flatten() {
            if allowed.contains(hash.text()) { refs.insert(name.clone(),hash.clone()); }
        }
    }
    Ok(Json::Object(refs))
}

pub(crate) fn scene_canvas(db: &Connection) -> Result<String> {
    let tabs = canvases(db)?;
    let active = setting(db, "view.activeCanvas")?;
    Ok(tabs
        .iter()
        .find(|tab| tab["id"] == active)
        .or_else(|| tabs.first())
        .map_or("", |tab| tab["id"].text())
        .to_owned())
}

pub(crate) fn scene(db: &Connection, selected: Option<&str>) -> Result<Json> {
    let tabs = canvases(db)?;
    let active = setting(db, "view.activeCanvas")?;
    let tab = match selected {
        Some(id) => tabs.iter().find(|t| t["id"].text() == id),
        None => tabs
            .iter()
            .find(|t| t["id"] == active)
            .or_else(|| tabs.first()),
    };
    let Some(tab) = tab else {
        if selected.is_some() {
            return Err(Error::Missing("Board not found".into()));
        }
        return Ok(Json::object([
            ("workspace", workspace(db)?),
            ("canvases", tabs.into()),
            ("canvas", Json::Null),
        ]));
    };
    let id = tab["id"].text();
    let cards = raw_cards(db, "view_id", id)?
        .into_iter()
        .map(|row| card(db, row))
        .collect::<Result<Vec<_>>>()?;
    let regions = regions(db, id)?;
    let sketches = sketches(db, id)?;
    let annotations = crate::export::sketch_annotations(sketches.array(), &cards, &regions);
    let marks: Vec<_> = enriched_marks(db)?
        .into_iter()
        .filter(|m| m["canvas_id"].text() == id)
        .collect();
    let edges = edges(db, &cards)?;
    let threads = setting(db, &pupu_key(id))?;
    let route_key = format!("board.tour.v1.{id}");
    let mut tour = setting(db, &format!("view.{route_key}"))?;
    if tour == Json::Null {
        tour = setting(db, &route_key)?;
    }
    let camera = setting(db, &format!("view.{}", scoped(id, "map.camera")))?;
    let mut tab = tab.clone();
    tab.set("camera", camera)?;
    Ok(Json::object([
        ("workspace", workspace(db)?),
        ("canvas", tab),
        ("canvases", tabs.into()),
        ("cards", cards.into()),
        ("regions", regions.into()),
        ("edges", edges.into()),
        ("marks", marks.into()),
        ("sketches", sketches),
        ("sketch_annotations", annotations.into()),
        ("pupu_threads", threads),
        ("tour", tour),
    ]))
}

pub(crate) fn sketches_key(id: &str) -> String {
    format!("canvas.{id}.sketches.v1")
}

pub(crate) fn sketches(db: &Connection, id: &str) -> Result<Json> {
    let key = sketches_key(id);
    let row = db.one("SELECT value_json FROM workspace_settings WHERE key IN (?,'canvas.sketches.v1') ORDER BY key=? DESC LIMIT 1", &[key.as_str().into(), key.as_str().into()])?;
    row.map_or(Ok(Json::Array(Vec::new())), |row| {
        Json::parse(row["value_json"].text())
    })
}

pub(crate) fn resolved(mark: &Json) -> bool {
    mark["resolved"].as_bool() == Some(true)
}

pub fn format_workspace_info_markdown(info: &Json) -> String {
    let title = single_line(info["workspace"]["title"].text());
    let title = if title.is_empty() {
        "Workspace"
    } else {
        &title
    };
    let mut out = format!(
        "# {title}\n\nCanvases: {} · Cards: {} · Regions: {} · Open reviews: {} · Sketch annotations: {}\n\n## Canvases\n",
        info["boards"].i64().unwrap_or(0),
        info["cards"].i64().unwrap_or(0),
        info["regions"].i64().unwrap_or(0),
        info["unresolved_marks"].i64().unwrap_or(0),
        info["sketch_annotations"].i64().unwrap_or(0),
    );
    let canvases = info["canvases"].array();
    if !canvases.is_empty() {
        out.push('\n');
    }
    for canvas in canvases {
        let title = single_line(canvas["title"].text());
        let label = if title.is_empty() {
            single_line(canvas["id"].text())
        } else {
            title
        };
        writeln!(
            out,
            "- {label} · Cards: {} · Regions: {}",
            canvas["card_count"].i64().unwrap_or(0),
            canvas["region_count"].i64().unwrap_or(0),
        )
        .unwrap();
    }
    out
}

pub fn format_review_marks_markdown(report: &Json) -> String {
    let marks = report["marks"].array();
    let open = marks.iter().filter(|mark| !resolved(mark)).count();
    let mut out = format!("# Review Marks\n\n{open} open / {} total\n", marks.len());
    if !marks.is_empty() {
        out.push('\n');
    }
    for mark in marks {
        let is_resolved = resolved(mark);
        let checked = if is_resolved { "x" } else { " " };
        let description = ["note", "target_title", "kind"]
            .into_iter()
            .map(|key| single_line(mark[key].text()))
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join(" · ");
        write!(out, "- [{checked}] {description}").unwrap();
        let resolution = single_line(mark["resolution"].text());
        if is_resolved && !resolution.is_empty() {
            write!(out, " — {resolution}").unwrap();
        }
        out.push('\n');
    }
    let sketches = report["sketch_annotations"].array();
    if !sketches.is_empty() {
        out.push_str("\n## Sketch annotations\n\n");
        for sketch in sketches {
            let target = ["target_card_title", "region_title"]
                .into_iter()
                .map(|key| single_line(sketch[key].text()))
                .find(|s| !s.is_empty());
            write!(out, "- {}", single_line(sketch["text"].text())).unwrap();
            if let Some(target) = target {
                write!(out, " · {target}").unwrap();
            }
            out.push('\n');
        }
    }
    out
}

pub(crate) fn review_target(db: &Connection, id: &str) -> Result<Option<Json>> {
    let row = raw_cards(db, "id", id)?.into_iter().next();
    let (view, title, region, excerpt, board) = if let Some(card) = row {
        let state = Json::parse(card["reader_state_json"].text())?;
        let region = card["parent_region_id"].clone();
        (
            card["view_id"].clone(),
            card["title"].clone(),
            region,
            card["review_body"].clone(),
            state["board_id"].clone(),
        )
    } else {
        let Some(group) = db.one("SELECT r.view_id,coalesce(json_extract(s.value_json,'$'),t.title) AS title,t.description
            FROM region r LEFT JOIN topic t ON t.id=r.topic_id LEFT JOIN workspace_settings s ON s.key='region.title.'||r.id
            WHERE r.id=? AND r.view_id<>'reading'", &[id.into()])? else { return Ok(None); };
        (
            group["view_id"].clone(),
            group["title"].as_str().unwrap_or("分组").into(),
            id.into(),
            group["description"].clone(),
            Json::Null,
        )
    };
    let region_title = db.one("SELECT coalesce(json_extract(s.value_json,'$'),t.title) AS title
        FROM region r LEFT JOIN topic t ON t.id=r.topic_id LEFT JOIN workspace_settings s ON s.key='region.title.'||r.id WHERE r.id=?", std::slice::from_ref(&region))?
        .map_or(Json::Null, |r| r["title"].clone());
    let board = if board != Json::Null {
        board
    } else {
        db.one("WITH RECURSIVE ancestors(id,depth) AS (
            SELECT ?,0 UNION ALL SELECT r.parent_region_id,a.depth+1 FROM region r
            JOIN ancestors a ON a.id=r.id WHERE r.parent_region_id IS NOT NULL AND a.depth<64
        ) SELECT json_extract(p.reader_state_json,'$.board_id') AS board FROM ancestors a
          JOIN placement p ON p.parent_region_id=a.id WHERE json_extract(p.reader_state_json,'$.role')='module'
          ORDER BY a.depth,p.id LIMIT 1", &[region])?.map_or(Json::Null, |r| r["board"].clone())
    };
    let canvas = db
        .one(
            "SELECT title FROM canvas_view WHERE id=?",
            std::slice::from_ref(&view),
        )?
        .unwrap_or_default();
    Ok(Some(Json::object([
        ("canvas_id", view),
        ("canvas_title", canvas["title"].clone()),
        ("target_title", title.as_str().unwrap_or("材料").into()),
        ("region_title", region_title),
        ("board_id", board),
        (
            "target_excerpt",
            excerpt.text().chars().take(1200).collect::<String>().into(),
        ),
    ])))
}

pub(crate) fn stored_marks(db: &Connection) -> Result<Vec<Json>> {
    db.query(
        "SELECT value_json FROM workspace_settings WHERE key GLOB 'view.board.review.*'
        ORDER BY json_extract(value_json,'$.created_at'),key",
        &[],
    )?
    .into_iter()
    .map(|r| Json::parse(r["value_json"].text()))
    .collect()
}

pub(crate) fn enriched_marks(db: &Connection) -> Result<Vec<Json>> {
    let mut marks = Vec::new();
    let mut targets = HashMap::new();
    for mut mark in stored_marks(db)? {
        let id = mark["target_id"].text();
        let target = if let Some(target) = targets.get(id) {
            target
        } else {
            let target = review_target(db, id)?;
            targets.entry(id.to_owned()).or_insert(target)
        };
        if let Some(target) = target {
            if mark["resolution"] == Json::Null {
                mark.set("resolution", Json::Null)?;
            }
            mark.fields_mut()?.extend(
                target
                    .fields()
                    .into_iter()
                    .flatten()
                    .map(|(k, v)| (k.clone(), v.clone())),
            );
            marks.push(mark);
        }
    }
    Ok(marks)
}

const RELATION_FIELDS: &str = "v.kind,v.direction,v.explanation,v.lhs,v.rhs,v.from_version,v.to_version,v.from_quote,v.to_quote";

pub(crate) const RELATION_VERSION_FIELDS: &str = "
    SELECT rv.id,rv.relation_id,rv.relation_type AS kind,rv.direction,rv.explanation,
      coalesce(l.turn_id,x.node_id,dx.document_id) AS lhs,coalesce(h.turn_id,y.node_id,dy.document_id) AS rhs,
      coalesce(x.id,dx.id) AS from_version,coalesce(y.id,dy.id) AS to_version,
      a.quote_snapshot AS from_quote,b.quote_snapshot AS to_quote
    FROM relation_version rv
    JOIN reference_snapshot a ON a.id=rv.from_reference_id JOIN reference_snapshot b ON b.id=rv.to_reference_id
    LEFT JOIN content_version x ON x.id=a.content_version_id LEFT JOIN document_version dx ON dx.id=a.document_version_id
    LEFT JOIN content_version y ON y.id=b.content_version_id LEFT JOIN document_version dy ON dy.id=b.document_version_id
    LEFT JOIN generation_run l ON l.answer_version_id=x.id LEFT JOIN generation_run h ON h.answer_version_id=y.id";

pub(crate) fn edges(db: &Connection, cards: &[Json]) -> Result<Vec<Json>> {
    let by_id: HashSet<_> = cards.iter().map(|c| c["id"].text()).collect();
    let mut by_target = HashMap::new();
    for card in cards {
        by_target
            .entry(card["target"].text())
            .or_insert(card["id"].text());
    }
    let pins: HashMap<_, _> = db
        .query(
            "SELECT value_json FROM workspace_settings WHERE key GLOB 'view.map.relation-pair.*'",
            &[],
        )?
        .iter()
        .map(|row| Json::parse(row["value_json"].text()))
        .collect::<Result<Vec<_>>>()?
        .into_iter()
        .map(|v| {
            (
                v["version"]
                    .as_str()
                    .unwrap_or(v["relation"].text())
                    .to_owned(),
                v,
            )
        })
        .collect();
    let mut edges = Vec::new();
    let rows = db.query(&format!("SELECT r.id,v.id AS relation_version,{RELATION_FIELDS},
          style.value_json AS style,json_extract(label.value_json,'$') AS label
        FROM semantic_relation r JOIN ({RELATION_VERSION_FIELDS}) v ON v.relation_id=r.id AND v.id=r.current_version_id
        LEFT JOIN workspace_settings style ON style.key='edge.style.'||r.id
        LEFT JOIN workspace_settings label ON label.key='edge.label.'||r.id WHERE r.deleted_at IS NULL ORDER BY r.rowid"), &[])?;
    for mut row in rows {
        let pin = pins
            .get(row["relation_version"].text())
            .or_else(|| pins.get(row["id"].text()));
        let endpoint = |side: &str| {
            pin.map(|p| p[side].text())
                .filter(|p| by_id.contains(p))
                .or_else(|| by_target.get(row[side].text()).copied())
        };
        if let (Some(from), Some(to)) = (endpoint("lhs"), endpoint("rhs")) {
            let (from, to) = (from.to_owned(), to.to_owned());
            let style = row["style"]
                .as_str()
                .map(Json::parse)
                .transpose()?
                .unwrap_or_default();
            row.set("from", from)?;
            row.set("to", to)?;
            row.set("style", style)?;
            edges.push(row);
        }
    }
    for card in cards {
        let parent = card["reader_state"]["board_parent"].text();
        if by_id.contains(parent) {
            edges.push(edge(
                &format!("parent.{}", card["id"].text()),
                "parent",
                parent,
                card["id"].text(),
            ));
        }
    }
    for row in db.query("SELECT json_extract(value_json,'$.parent') AS lhs,json_extract(value_json,'$.child') AS rhs
        FROM workspace_settings WHERE key GLOB 'manual.question.source.*'", &[])? {
        if by_id.contains(row["lhs"].text()) && by_id.contains(row["rhs"].text()) {
            edges.push(edge(&format!("manual.history.{}", row["rhs"].text()), "history", row["lhs"].text(), row["rhs"].text()));
        }
    }
    for row in db.query("
        SELECT i.turn_id,i.ordinal,i.role,coalesce(g.turn_id,d.document_id,v.node_id) AS source,
          json_extract(w.value_json,'$') AS origin,coalesce(s.content_version_id,s.document_version_id) AS version,
          a.page_index
        FROM inquiry_reference i JOIN reference_snapshot s ON s.id=i.reference_id
        LEFT JOIN source_anchor a ON a.reference_id=s.id AND a.segment_order=0
        LEFT JOIN generation_run g ON g.id=json_extract(a.geometry_json,'$.parentRunID')
        LEFT JOIN document_version d ON d.id=s.document_version_id LEFT JOIN content_version v ON v.id=s.content_version_id
        LEFT JOIN workspace_settings w ON w.key='view.map.source.'||i.turn_id AND i.role='actual_trigger'
        WHERE i.role IN ('actual_trigger','explicit_reference')", &[])? {
        if let Some(to) = by_target.get(row["turn_id"].text()) {
            let candidates = cards.iter().filter(|c| c["target"] == row["source"]);
            let from = candidates.clone().find(|c| c["id"] == row["origin"])
                .or_else(|| candidates.clone().find(|c| c["reader_state"]["pdf_page"]["version"] == row["version"]
                    && c["reader_state"]["pdf_page"]["index"] == row["page_index"] && row["page_index"] != Json::Null))
                .or_else(|| candidates.clone().find(|c| c["reader_state"]["pdf_page"] == Json::Null));
            if let Some(from) = from {
                let kind = if row["role"].text() == "explicit_reference" { "citation" } else { "history" };
                let id = format!("{kind}.{to}.{}", row["ordinal"].i64().unwrap_or(0));
                edges.push(edge(&id, kind, from["id"].text(), to));
            }
        }
    }
    Ok(edges)
}

fn edge(id: &str, kind: &str, from: &str, to: &str) -> Json {
    Json::object([
        ("id", id.into()),
        ("kind", kind.into()),
        ("from", from.into()),
        ("to", to.into()),
        ("direction", "directed".into()),
    ])
}

pub(crate) fn is_hash(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|b| b.is_ascii_digit() || matches!(b, b'a'..=b'f'))
}

pub fn safe_relative(path: &str) -> bool {
    !path.is_empty()
        && !path.starts_with(['/', '~'])
        && !path.contains(['\\', ':', '\0'])
        && Path::new(path)
            .components()
            .all(|c| matches!(c, Component::Normal(_)))
        && path
            .split('/')
            .all(|p| !p.is_empty() && !matches!(p, "." | "..") && !p.ends_with([' ', '.']))
}

pub fn confined_file(root: &Path, relative: &str) -> Result<PathBuf> {
    if !safe_relative(relative) {
        return Err(Error::Invalid("Invalid relative path".into()));
    }
    let path = root.join(relative).canonicalize()?;
    if !path.starts_with(root) || !path.is_file() {
        return Err(Error::Missing(
            "File is outside its root or is not a regular file".into(),
        ));
    }
    Ok(path)
}

pub fn mime_for(path: &Path) -> &'static str {
    match path
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase()
        .as_str()
    {
        "html" | "htm" => "text/html; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "js" | "mjs" => "application/javascript; charset=utf-8",
        "json" => "application/json; charset=utf-8",
        "svg" => "image/svg+xml",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "avif" => "image/avif",
        "heic" => "image/heic",
        "ico" => "image/x-icon",
        "pdf" => "application/pdf",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "ttf" => "font/ttf",
        "wasm" => "application/wasm",
        "mp3" => "audio/mpeg",
        "wav" => "audio/wav",
        "ogg" => "audio/ogg",
        "m4a" => "audio/mp4",
        "aac" => "audio/aac",
        "flac" => "audio/flac",
        "webm" => "video/webm",
        "mov" => "video/quicktime",
        "mp4" | "m4v" => "video/mp4",
        _ => "application/octet-stream",
    }
}

fn safe_asset_mime(raw: &str) -> &str {
    match raw {
        "image/jpg" => "image/jpeg",
        "image/svg+xml" | "image/png" | "image/jpeg" | "image/gif" | "image/webp"
        | "image/avif" | "image/heic" | "image/tiff" | "image/bmp" | "image/x-icon"
        | "application/pdf" | "audio/mpeg" | "audio/wav" | "audio/x-wav" | "audio/ogg"
        | "audio/mp4" | "audio/aac" | "audio/flac" | "video/mp4" | "video/webm"
        | "video/quicktime" => raw,
        _ => "application/octet-stream",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn workspace_markdown_keeps_titles_on_one_line_and_handles_an_empty_workspace() {
        let info = Json::parse(
            r#"{
            "workspace":{"title":"Field\r\n notes"}, "boards":2, "cards":3, "regions":1,
            "unresolved_marks":4, "sketch_annotations":5, "canvases":[
                {"title":"Z\n first", "card_count":1, "region_count":1},
                {"title":"  ", "id":"alpha", "card_count":2, "region_count":0}]
        }"#,
        )
        .unwrap();
        assert_eq!(
            format_workspace_info_markdown(&info),
            "# Field notes\n\nCanvases: 2 · Cards: 3 · Regions: 1 · Open reviews: 4 · Sketch annotations: 5\n\n## Canvases\n\n- Z first · Cards: 1 · Regions: 1\n- alpha · Cards: 2 · Regions: 0\n"
        );
        assert_eq!(
            format_workspace_info_markdown(&Json::object([])),
            "# Workspace\n\nCanvases: 0 · Cards: 0 · Regions: 0 · Open reviews: 0 · Sketch annotations: 0\n\n## Canvases\n"
        );
    }

    #[test]
    fn markdown_counts_marks_and_includes_resolutions_and_sketch_targets() {
        let marks = Json::parse(r#"{
            "marks": [
                {"note":"Check\n timing", "target_title":"First\tcard", "kind":"todo", "resolved":false, "resolution":"obsolete"},
                {"note":"Proof", "target_title":"Draft", "kind":"risk", "resolved":true, "resolution":"All\r\nclear"}
            ],
            "sketch_annotations": [
                {"text":"Read\nagain", "target_card_title":"Draft", "region_title":"Group"},
                {"text":"Discuss", "region_title":"Next\nsteps"},
                {"text":"Loose note"}
            ]
        }"#).unwrap();
        assert_eq!(
            format_review_marks_markdown(&marks),
            "# Review Marks\n\n1 open / 2 total\n\n- [ ] Check timing · First card · todo\n- [x] Proof · Draft · risk — All clear\n\n## Sketch annotations\n\n- Read again · Draft\n- Discuss · Next steps\n- Loose note\n"
        );
        let empty = Json::parse(r#"{"marks":[], "sketch_annotations":[]}"#).unwrap();
        assert_eq!(
            format_review_marks_markdown(&empty),
            "# Review Marks\n\n0 open / 0 total\n"
        );
    }

    #[test]
    fn a_new_schema_one_workspace_reopens_and_accepts_a_template() {
        let root = std::env::temp_dir().join(Store::new_id().unwrap());
        let store = Store::create(&root, "Field notes").unwrap();
        assert!(root.join("assets").is_dir());
        let (id, title) = store.workspace_meta().unwrap();
        assert_eq!(title, "Field notes");
        assert_eq!(id.len(), 36);
        assert_eq!(&id[14..15], "4");
        assert!(matches!(id.as_bytes()[19], b'8' | b'9' | b'a' | b'b'));
        assert_eq!(id, id.to_lowercase());
        let db = store.read_only().unwrap();
        let row = db
            .one(
                "SELECT schema_version, workspace.created_at AS stamp FROM schema_meta,workspace",
                &[],
            )
            .unwrap()
            .unwrap();
        assert_eq!(row["schema_version"].i64(), Some(1));
        assert!(row["stamp"].text().ends_with('Z'));
        store
            .create_board_from_template("Review", "meeting-review", "en", true)
            .unwrap();
        assert!(Store::create(&root, "Other").is_err());
        assert_eq!(Store::open(&root).unwrap().canvases().unwrap().len(), 1);
        fs::remove_dir_all(root).unwrap();
    }
}
