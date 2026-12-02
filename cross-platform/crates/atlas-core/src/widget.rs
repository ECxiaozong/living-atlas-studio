use crate::{
    Error, Result,
    json::Json,
    mutations::{self, Edit},
    sha256,
    sqlite::Connection,
    store::{self, Store},
};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::Write,
    ops::Range,
    path::{Path, PathBuf},
};

pub const PROTOCOL: &str = "atlas-widget-v1";
const RESERVED: [&str; 5] = ["plugin", "action", "title", "file", "dev_url"];

struct Block {
    range: Range<usize>,
    closing: usize,
    newline: &'static str,
    fields: BTreeMap<String, (String, Range<usize>, bool)>,
}

impl Block {
    fn descriptor(&self) -> Option<Json> {
        let field = |key: &str| {
            self.fields
                .get(key)
                .map(|(v, _, _)| v.as_str())
                .filter(|v| !v.is_empty())
        };
        let plugin = field("plugin")?;
        let params = self
            .fields
            .iter()
            .filter(|(k, _)| !RESERVED.contains(&k.as_str()))
            .map(|(k, (v, _, _))| (k.clone(), v.as_str().into()))
            .collect();
        Some(Json::object([
            ("plugin_id", plugin.into()),
            ("action", field("action").into()),
            ("title", field("title").into()),
            ("file", field("file").into()),
            (
                "dev_url",
                field("dev_url").filter(|url| loopback_url(url)).into(),
            ),
            ("params", Json::Object(params)),
        ]))
    }
}

fn loopback_url(url: &str) -> bool {
    let Some((scheme, rest)) = url.split_once("://") else {
        return false;
    };
    if !scheme.eq_ignore_ascii_case("http") || url.chars().any(|c| c.is_whitespace() || c == '\\') {
        return false;
    }
    let authority = rest
        .split(['/', '?', '#'])
        .next()
        .unwrap_or_default()
        .to_ascii_lowercase();
    ["localhost", "127.0.0.1", "[::1]"].iter().any(|host| {
        authority == *host
            || authority
                .strip_prefix(host)
                .and_then(|tail| tail.strip_prefix(':'))
                .and_then(|port| port.parse::<u16>().ok())
                .is_some_and(|port| port > 0)
    })
}

fn fence(line: &str) -> Option<(u8, usize, &str)> {
    let content = line.trim_start_matches(' ');
    if line.len() - content.len() > 3 {
        return None;
    }
    let marker = *content.as_bytes().first()?;
    if !matches!(marker, b'`' | b'~') {
        return None;
    }
    let count = content.bytes().take_while(|b| *b == marker).count();
    (count >= 3).then(|| (marker, count, content[count..].trim()))
}

fn valid_key(key: &str) -> bool {
    !key.is_empty()
        && key == key.trim()
        && !key.starts_with('#')
        && !key.contains([':', '\r', '\n'])
        && fence(key).is_none()
}

fn blocks(markdown: &str) -> Vec<Block> {
    let mut active = None;
    let mut fields = BTreeMap::new();
    let mut result = Vec::new();
    let mut start = 0;
    for raw in markdown.split_inclusive('\n') {
        let line = raw.trim_end_matches(['\n', '\r']);
        let stop = start + raw.len();
        if let Some((marker, count, widget, opening, newline)) = active {
            if fence(line).is_some_and(|(m, n, info)| m == marker && n >= count && info.is_empty())
            {
                if widget {
                    result.push(Block {
                        range: opening..stop,
                        closing: start,
                        newline,
                        fields: std::mem::take(&mut fields),
                    });
                }
                active = None;
            } else if widget && let Some((key, raw_value)) = line.split_once(':') {
                let name = key.trim();
                let value = raw_value.trim_matches([' ', '\t']);
                if valid_key(name) {
                    let leading = raw_value.len() - raw_value.trim_start_matches([' ', '\t']).len();
                    let index = start + key.len() + 1 + leading;
                    fields.insert(
                        name.into(),
                        (value.to_owned(), index..index + value.len(), leading == 0),
                    );
                }
            }
        } else if let Some((marker, count, info)) = fence(line)
            && (marker != b'`' || !info.contains('`'))
        {
            active = Some((
                marker,
                count,
                info == "atlas-widget",
                start,
                if raw.ends_with("\r\n") { "\r\n" } else { "\n" },
            ));
        }
        start = stop;
    }
    result
}

pub fn extract(markdown: &str) -> (Json, String) {
    if !markdown.contains("atlas-widget") {
        return (Json::Null, markdown.into());
    }
    let blocks = blocks(markdown);
    if blocks.is_empty() {
        return (Json::Null, markdown.into());
    }
    let descriptor = blocks
        .iter()
        .find_map(Block::descriptor)
        .unwrap_or_default();
    let mut display = markdown.to_owned();
    for block in blocks.into_iter().rev() {
        display.replace_range(block.range, "");
    }
    (descriptor, display.trim_matches(['\n', '\r']).into())
}

fn update(markdown: &str, params: &Json) -> Result<String> {
    let Some(block) = blocks(markdown)
        .into_iter()
        .find(|b| b.descriptor().is_some())
    else {
        return Ok(markdown.into());
    };
    let mut edits = Vec::new();
    let mut additions = String::new();
    for (key, value) in mutations::string_map(params, false)?.fields().unwrap() {
        let value = value.text();
        if !valid_key(key) || RESERVED.contains(&key.as_str()) || value.contains(['\r', '\n']) {
            continue;
        }
        if let Some((old, range, needs_space)) = block.fields.get(key) {
            if old != value {
                let space = if old.is_empty() && *needs_space {
                    " "
                } else {
                    ""
                };
                edits.push((range.clone(), format!("{space}{value}")));
            }
        } else {
            additions.push_str(&format!("{key}: {value}{}", block.newline));
        }
    }
    edits.push((block.closing..block.closing, additions));
    edits.sort_by_key(|(range, _)| range.start);
    let mut source = markdown.to_owned();
    for (range, text) in edits.into_iter().rev() {
        source.replace_range(range, &text);
    }
    Ok(source)
}

pub use crate::plugins::Plugins;

impl Plugins {
    pub fn message(&self, store: &Store, id: &str, input: &Json) -> Result<Json> {
        let plugin = self.load(id)?;
        let data = &input["message"];
        if data["protocol"].text() != PROTOCOL {
            return Err(Error::Invalid("Unsupported widget protocol".into()));
        }
        let card_id = input["cardId"].text();
        let presentation = input["presentation"].text();
        if !matches!(presentation, "inline" | "sheet" | "workspace") {
            return Err(Error::Invalid("Invalid presentation".into()));
        }
        let spec = &plugin.manifest["widget"];
        let workspace = presentation == "workspace";
        if workspace && spec["sidebar"]["supported"].as_bool() != Some(true) {
            return Err(Error::Invalid(
                "Plugin has no workspace presentation".into(),
            ));
        }
        if presentation == "inline" && spec["inline"]["supported"].as_bool() != Some(true) {
            return Err(Error::Invalid("Plugin has no inline presentation".into()));
        }
        let operation = data["type"].text();
        let write = matches!(operation, "save" | "createMark" | "resolveMark");
        let db = store.connect()?;
        // A replacement of the bound file is compensated if the DB transaction fails.
        let mut replacement = None;
        let result = db.transaction(write, |db| {
            let selected = if card_id.is_empty() && workspace {
                None
            } else {
                let link = link(db, card_id)?;
                if link.descriptor["plugin_id"].text() != id {
                    return Err(Error::Conflict("Plugin binding changed".into()));
                }
                Some(link)
            };
            let file = selected
                .as_ref()
                .and_then(|link| link.descriptor["file"].as_str())
                .filter(|_| spec["allowFileBridge"].as_bool() == Some(true))
                .map(|name| bound_file(store, name))
                .transpose()?;
            let bound = selected
                .as_ref()
                .and_then(|link| link.descriptor["file"].as_str());
            let bindings = if let Some(current) = &selected {
                (bound.is_some() || workspace)
                    .then(|| links(db, store, id, current, workspace, file.as_deref()))
                    .transpose()?
                    .unwrap_or_default()
            } else {
                Vec::new()
            };
            let affected = |mark: &Json| {
                let matches = |link: &Link| {
                    mark["target_id"] == link.card["id"]
                        || mark["target_id"] == link.card["parent_region_id"]
                };
                selected.as_ref().is_some_and(matches)
                    || (workspace && bindings.iter().any(matches))
            };
            let version = selected
                .as_ref()
                .map(|link| binding_key(&link.descriptor))
                .unwrap_or_default();
            if operation != "ready" && input["binding"].as_str().is_some_and(|v| v != version) {
                return Err(Error::Conflict(
                    "Plugin binding changed. Reopen the plugin.".into(),
                ));
            }
            let target = || {
                selected.as_ref().ok_or_else(|| {
                    Error::Invalid("Open the plugin from a card to make changes".into())
                })
            };
            match operation {
                "ready" => {
                    let mut params = selected
                        .as_ref()
                        .map(|link| link.descriptor["params"].clone())
                        .unwrap_or_else(empty);
                    if params["mode"] == Json::Null {
                        if workspace {
                            params.set(
                                "mode",
                                spec["sidebar"]["defaultMode"].as_str().unwrap_or("edit"),
                            )?;
                        }
                        if presentation == "inline" {
                            params.set("mode", "play")?;
                        }
                    }
                    let marks = store::stored_marks(db)?
                        .into_iter()
                        .filter(affected)
                        .map(|m| mark_payload(&m))
                        .collect::<Vec<_>>();
                    let mut payload = envelope(
                        "init",
                        [
                            ("pluginId", id.into()),
                            ("cardId", card_id.into()),
                            ("presentation", presentation.into()),
                            ("theme", "light".into()),
                            ("hostTheme", host_theme()),
                            ("params", params),
                            ("marks", marks.into()),
                            ("_atlasBinding", version.into()),
                        ],
                    );
                    if let Some(file) = &file {
                        let mut data =
                            Json::object([("path", file.to_string_lossy().as_ref().into())]);
                        if let Some(bytes) = read_optional(file)? {
                            let text = String::from_utf8(bytes).map_err(|_| {
                                Error::Invalid("Bound file must contain UTF-8".into())
                            })?;
                            data.set("content", text)?;
                        }
                        payload.set("file", data)?;
                    }
                    Ok(payload)
                }
                "save" => {
                    let current = target()?;
                    let (pending, edits) = save(db, store, current, &bindings, data, workspace)?;
                    for (canvas, edits) in edits {
                        mutations::history(db, &canvas, "保存插件", &edits)?;
                    }
                    if data["content"] != Json::Null
                        && let Some(file) = file
                    {
                        let bytes = match &data["content"] {
                            Json::String(s) => s.as_bytes().to_vec(),
                            json @ (Json::Array(_) | Json::Object(_)) => json.encode().into_bytes(),
                            _ => return Err(Error::Invalid("Invalid widget file content".into())),
                        };
                        let previous = read_optional(&file)?;
                        replace_file(&file, &bytes, &mutations::uuid(db)?)?;
                        replacement = Some((file, previous, bytes));
                    }
                    Ok(envelope(
                        "saved",
                        [("ok", true.into()), ("thumbnails", pending.into())],
                    ))
                }
                "createMark" => {
                    let current = target()?;
                    let anchor = nonempty_map(&data["anchor"])?;
                    let placement = if workspace {
                        matched(&bindings, &anchor, true).unwrap_or(current)
                    } else {
                        current
                    };
                    let mark = mutations::add_mark(
                        db,
                        placement.card["id"].text(),
                        data["kind"].text(),
                        data["text"].text(),
                        &anchor,
                    )?;
                    Ok(envelope(
                        "markCreated",
                        [("ok", true.into()), ("mark", mark_payload(&mark))],
                    ))
                }
                "resolveMark" => {
                    target()?;
                    let mark_id = data["markId"].text();
                    if !store::stored_marks(db)?
                        .iter()
                        .any(|m| m["id"].text() == mark_id && affected(m))
                    {
                        return Err(Error::Missing("Review mark is outside this binding".into()));
                    }
                    mutations::resolve_mark(db, mark_id, data["resolution"].as_str())?;
                    Ok(envelope(
                        "markResolved",
                        [("ok", true.into()), ("markId", mark_id.into())],
                    ))
                }
                "focusTarget" | "roomChanged" => {
                    let lookup = if operation == "roomChanged" {
                        Json::object([("room", data["room"].clone())])
                    } else {
                        nonempty_map(&data["match"])?
                    };
                    let found = (workspace
                        .then(|| matched(&bindings, &lookup, true))
                        .flatten())
                    .or_else(|| matched(&bindings, &lookup, false));
                    Ok(envelope(
                        "focusTarget",
                        [
                            ("match", lookup),
                            ("cardId", found.map(|link| link.card["id"].text()).into()),
                            (
                                "canvasId",
                                found.map(|link| link.card["view_id"].text()).into(),
                            ),
                        ],
                    ))
                }
                "notify" => Ok(envelope(
                    "notify",
                    [(
                        "message",
                        data["message"]
                            .text()
                            .trim()
                            .chars()
                            .take(160)
                            .collect::<String>()
                            .into(),
                    )],
                )),
                _ => Err(Error::Invalid("Unknown widget message".into())),
            }
        });
        if result.is_err()
            && let Some((file, previous, new)) = replacement
            && read_optional(&file)?.as_ref() == Some(&new)
        {
            if let Some(previous) = previous {
                replace_file(&file, &previous, &mutations::uuid(&db)?)?;
            } else {
                fs::remove_file(file)?;
            }
        }
        result
    }
}

fn empty() -> Json {
    Json::Object(BTreeMap::new())
}

fn envelope<const N: usize>(kind: &str, fields: [(&str, Json); N]) -> Json {
    let mut message = Json::object(fields);
    message.set("type", kind).unwrap();
    message.set("protocol", PROTOCOL).unwrap();
    message
}

fn host_theme() -> Json {
    Json::object([
        ("appearance", "light".into()),
        ("canvasBg", "#F7F3E8".into()),
        ("surfaceBg", "#FAF6ED".into()),
        ("ink", "#252C31".into()),
        ("accent", "#2A4C5D".into()),
        ("brass", "#B5966A".into()),
        ("fontFamily", "system-ui, sans-serif".into()),
    ])
}

fn mark_payload(mark: &Json) -> Json {
    let mut payload = Json::object([
        ("id", mark["id"].clone()),
        ("text", mark["note"].clone()),
        ("kind", mark["kind"].clone()),
        ("resolved", mark["resolved"].clone()),
    ]);
    if mark["anchor"] != Json::Null {
        payload.set("anchor", mark["anchor"].clone()).unwrap();
    }
    payload
}

fn nonempty_map(raw: &Json) -> Result<Json> {
    let value = mutations::string_map(raw, true)?;
    if value.fields().unwrap().is_empty() {
        return Err(Error::Invalid("Expected a nonempty target".into()));
    }
    Ok(value)
}

fn binding_key(descriptor: &Json) -> String {
    sha256::hex(
        Json::object([
            ("plugin_id", descriptor["plugin_id"].clone()),
            ("file", descriptor["file"].clone()),
            ("dev_url", descriptor["dev_url"].clone()),
        ])
        .encode()
        .as_bytes(),
    )
}

struct Link {
    card: Json,
    descriptor: Json,
}

fn link(db: &Connection, id: &str) -> Result<Link> {
    let card = store::raw_cards(db, "id", id)?
        .into_iter()
        .next()
        .ok_or_else(|| Error::Missing("Plugin card not found".into()))?;
    let (descriptor, _) = extract(card["saved_markdown"].text());
    if descriptor == Json::Null || card["content_id"] == Json::Null {
        return Err(Error::Missing("Widget binding not found".into()));
    }
    Ok(Link { card, descriptor })
}

fn links(
    db: &Connection,
    store: &Store,
    id: &str,
    current: &Link,
    workbench: bool,
    file: Option<&Path>,
) -> Result<Vec<Link>> {
    let Some(file) = file else {
        return Ok(Vec::new());
    };
    let selected = current.card["view_id"].text();
    let mut canvases = vec![selected.to_owned()];
    if workbench {
        canvases.extend(
            store::canvases(db)?
                .iter()
                .map(|r| r["id"].text())
                .filter(|id| *id != selected)
                .map(str::to_owned),
        );
    }
    let mut result = Vec::new();
    for canvas in canvases {
        for card in store::raw_cards(db, "view_id", &canvas)? {
            if card["content_id"] == Json::Null {
                continue;
            }
            let (descriptor, _) = extract(card["saved_markdown"].text());
            if descriptor["plugin_id"].text() != id {
                continue;
            }
            let resolved = descriptor["file"]
                .as_str()
                .and_then(|name| bound_file(store, name).ok());
            if resolved.as_deref() == Some(file) {
                result.push(Link { card, descriptor });
            }
        }
    }
    Ok(result)
}

fn matched<'a>(links: &'a [Link], filter: &Json, room: bool) -> Option<&'a Link> {
    let filters: Vec<_> = filter
        .fields()?
        .iter()
        .filter(|(key, value)| {
            !room || (matches!(key.as_str(), "room" | "key") && !value.text().is_empty())
        })
        .collect();
    if filters.is_empty() {
        return None;
    }
    links.iter().find(|link| {
        filters
            .iter()
            .all(|(key, v)| link.descriptor["params"][key.as_str()] == **v)
    })
}

pub(crate) fn bound_file(store: &Store, raw: &str) -> Result<PathBuf> {
    let path = Path::new(raw);
    let filename = if path.is_absolute() {
        path.to_owned()
    } else if store::safe_relative(raw) {
        store.root().join(path)
    } else {
        return Err(Error::Invalid("Invalid bound file path".into()));
    };
    let invalid =
        || Error::Invalid("Widget files must be regular project files inside the workspace".into());
    let basename = filename.file_name().ok_or_else(invalid)?;
    let parent = filename.parent().ok_or_else(invalid)?.canonicalize()?;
    let file = match filename.canonicalize() {
        Ok(path) if path.is_file() => path,
        Ok(_) => return Err(invalid()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound && !filename.is_symlink() => {
            parent.join(basename)
        }
        Err(e) => return Err(e.into()),
    };
    let relative = file.strip_prefix(store.root()).map_err(|_| invalid())?;
    let first = relative
        .components()
        .next()
        .ok_or_else(invalid)?
        .as_os_str()
        .to_string_lossy()
        .to_ascii_lowercase();
    if matches!(
        first.as_str(),
        "assets" | "plugins" | "manifest.json" | "tmp"
    ) || first.starts_with("workspace.sqlite")
    {
        return Err(invalid());
    }
    Ok(file)
}

fn read_optional(path: &Path) -> Result<Option<Vec<u8>>> {
    match fs::metadata(path) {
        Ok(meta) if meta.is_file() && meta.len() <= 64 * 1024 * 1024 => Ok(Some(fs::read(path)?)),
        Ok(_) => Err(Error::Invalid(
            "Bound file must be a regular file of at most 64 MiB".into(),
        )),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.into()),
    }
}

fn replace_file(path: &Path, bytes: &[u8], id: &str) -> Result<()> {
    let tmp = path.with_file_name(format!(".atlas-{id}.tmp"));
    let result = (|| {
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&tmp)?;
        if let Ok(previous) = fs::metadata(path) {
            file.set_permissions(previous.permissions())?;
        }
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&tmp, path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(tmp);
    }
    result
}

type Changes<'a> = BTreeMap<String, Vec<Edit<'a>>>;

fn save<'a>(
    db: &Connection,
    store: &Store,
    current: &'a Link,
    links: &'a [Link],
    data: &Json,
    workspace: bool,
) -> Result<(usize, Changes<'a>)> {
    let thumbnail = image(&data["thumbnailDataUrl"])?;
    let mut urls = BTreeMap::new();
    for field in ["thumbnailsByRoom", "thumbnailsByKey"] {
        if data[field] != Json::Null {
            urls.extend(
                mutations::string_map(&data[field], false)?
                    .fields()
                    .unwrap()
                    .clone(),
            );
        }
    }
    let mut previews = BTreeMap::new();
    for (key, value) in &urls {
        previews.insert(key.as_str(), image(value)?);
    }
    let mut changes = BTreeMap::<String, Vec<_>>::new();
    let mut seen = BTreeSet::new();
    let mut edits = BTreeMap::new();
    let mut count = 0;
    let now = mutations::stamp(db)?;
    // Visit the current binding first so a shared content node gets one source version.
    for link in std::iter::once(current).chain(links.iter()) {
        let id = link.card["id"].text();
        if !seen.insert(id) {
            continue;
        }
        let params = &link.descriptor["params"];
        let keys = ["room", "key", "view"].map(|k| params[k].text());
        let keyed = keys
            .into_iter()
            .chain(["__world__", "world"].into_iter().filter(|_| {
                keys[0].is_empty() && keys[1].is_empty() && matches!(keys[2], "" | "world")
            }))
            .find_map(|key| {
                (!key.is_empty())
                    .then(|| previews.get(key).and_then(Option::as_ref))
                    .flatten()
            });
        let preview = if id == current.card["id"].text() {
            thumbnail.as_ref().or(keyed)
        } else {
            keyed.or_else(|| {
                (workspace && urls.is_empty())
                    .then_some(thumbnail.as_ref())
                    .flatten()
            })
        };
        let raw = link.card["reader_state_json"].text();
        let mut state = Json::parse(raw)?;
        let mut body = link.card["saved_markdown"].text().to_owned();
        if id == current.card["id"].text() && data["params"] != Json::Null {
            body = update(&body, &data["params"])?;
        }
        if body.len() > 1_048_576 {
            return Err(Error::Invalid("Widget Markdown exceeds 1 MiB".into()));
        }
        let mut image_changed = false;
        if let Some(preview) = preview {
            let hash = register_image(db, store, preview, &now)?;
            image_changed = state["image_asset"].text() != hash;
            state.set("image_asset", hash)?;
            state.set("aspect", preview.aspect)?;
            count += 1;
        }
        if !image_changed && body == link.card["saved_markdown"].text() {
            continue;
        }
        let canvas = link.card["view_id"].text();
        let node = link.card["content_id"].text();
        if !edits.contains_key(node) {
            let edit = version_content(db, link, &body, &state, &now, image_changed)?;
            edits.insert(node, ());
            changes.entry(canvas.into()).or_default().push(edit);
        }
        state.set("pinned_by_user", true)?;
        state.fields_mut()?.remove("layout_pin_only");
        let next = state.encode();
        let mut before = Json::object([("reader_state_json", raw.into())]);
        let mut after = Json::object([("reader_state_json", next.as_str().into())]);
        let extra = if image_changed
            && Json::parse(raw)?["image_asset"] == Json::Null
            && state["presentation"].text() != "image_card"
        {
            before.set("height", link.card["height"].clone())?;
            let height = link.card["height"].f64().unwrap_or(0.0) + 112.0;
            after.set("height", height)?;
            112_i64
        } else {
            0
        };
        db.query("UPDATE placement SET reader_state_json=?,height=height+?,layout_revision=layout_revision+1 WHERE id=?",
            &[next.into(),extra.into(),id.into()])?;
        changes.entry(canvas.into()).or_default().push(Edit {
            table: "placement",
            facet: "layout",
            id,
            revision: link.card["layout_revision"].i64().unwrap_or(0),
            before: Some(before),
            after,
        });
    }
    Ok((count, changes))
}

fn version_content<'a>(
    db: &Connection,
    link: &'a Link,
    body: &str,
    state: &Json,
    now: &str,
    image_changed: bool,
) -> Result<Edit<'a>> {
    let id = link.card["content_id"].text();
    let prior = db.one("SELECT n.title,n.current_version_id,n.deleted_at,n.content_revision,v.plain_text FROM content_node n
        LEFT JOIN content_version v ON v.id=n.current_version_id WHERE n.id=?", &[id.into()])?
        .ok_or_else(||Error::Missing("Content not found".into()))?;
    let previous = &prior["current_version_id"];
    let version = mutations::uuid(db)?;
    let old_body = link.card["saved_markdown"].text();
    let suffix = if image_changed {
        ""
    } else {
        prior["plain_text"]
            .text()
            .strip_prefix(old_body)
            .unwrap_or("")
    };
    let plain = format!("{body}{suffix}");
    db.query("INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at,supersedes_version_id)
        VALUES(?,?,1+coalesce((SELECT max(ordinal) FROM content_version WHERE node_id=?),0),?,?,?,'user','user',?,?)",
        &[version.as_str().into(),id.into(),id.into(),body.into(),plain.into(),sha256::hex(body.as_bytes()).into(),now.into(),previous.clone()])?;
    db.query(
        "INSERT INTO node_origin(content_version_id,reference_id,origin_role)
        SELECT ?,reference_id,origin_role FROM node_origin WHERE content_version_id=?",
        &[version.as_str().into(), previous.clone()],
    )?;
    if let Some(image) = state["image_asset"].as_str() {
        mutations::put_setting(
            db,
            &format!("board.image-version.{version}"),
            &Json::from(image).encode(),
            now,
        )?;
    }
    db.query("UPDATE content_node SET current_version_id=?,content_revision=content_revision+1 WHERE id=?", &[version.as_str().into(),id.into()])?;
    db.query("INSERT INTO index_outbox(entity_kind,entity_id,version_id,operation,created_at) VALUES('content',?,?,'upsert',?)",
        &[id.into(),version.as_str().into(),now.into()])?;
    let fields = |version| {
        Json::object([
            ("current_version_id", version),
            ("title", prior["title"].clone()),
            ("deleted_at", prior["deleted_at"].clone()),
        ])
    };
    Ok(Edit {
        table: "content_node",
        facet: "content",
        id,
        revision: prior["content_revision"].i64().unwrap_or(0),
        before: Some(fields(previous.clone())),
        after: fields(version.into()),
    })
}

struct Image {
    bytes: Vec<u8>,
    mime: &'static str,
    aspect: f64,
}

fn image(raw: &Json) -> Result<Option<Image>> {
    if raw == &Json::Null || raw.as_str().is_some_and(|s| s.trim().is_empty()) {
        return Ok(None);
    }
    let invalid = || Error::Invalid("Expected a PNG or JPEG thumbnail".into());
    let (kind, data) = raw.text().trim().split_once(',').ok_or_else(invalid)?;
    let bytes = decode_base64(data)?;
    let (mime, dimensions) = match kind.to_ascii_lowercase().as_str() {
        "data:image/png;base64" => ("image/png", png_size(&bytes)),
        "data:image/jpeg;base64" => ("image/jpeg", jpeg_size(&bytes)),
        _ => return Err(invalid()),
    };
    let (w, h) = dimensions
        .filter(|(w, h)| *w > 0 && *h > 0)
        .ok_or_else(invalid)?;
    Ok(Some(Image {
        bytes,
        mime,
        aspect: f64::from(w) / f64::from(h),
    }))
}

fn png_size(bytes: &[u8]) -> Option<(u32, u32)> {
    if !bytes.starts_with(b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR")
        || !bytes.ends_with(b"IEND\xae\x42\x60\x82")
    {
        return None;
    }
    Some((
        u32::from_be_bytes(bytes.get(16..20)?.try_into().ok()?),
        u32::from_be_bytes(bytes.get(20..24)?.try_into().ok()?),
    ))
}

fn jpeg_size(bytes: &[u8]) -> Option<(u32, u32)> {
    if !bytes.starts_with(&[255, 216]) || !bytes.ends_with(&[255, 217]) {
        return None;
    }
    let mut start = 2;
    while *bytes.get(start)? == 255 {
        start += 1;
        while *bytes.get(start)? == 255 {
            start += 1;
        }
        if *bytes.get(start)? == 218 {
            break;
        }
        let length = u16::from_be_bytes(bytes.get(start + 1..start + 3)?.try_into().ok()?) as usize;
        if matches!(bytes[start],0xc0..=0xc3|0xc5..=0xc7|0xc9..=0xcb|0xcd..=0xcf) && length >= 7 {
            let h = u16::from_be_bytes(bytes.get(start + 4..start + 6)?.try_into().ok()?);
            let w = u16::from_be_bytes(bytes.get(start + 6..start + 8)?.try_into().ok()?);
            return Some((w.into(), h.into()));
        }
        if length < 2 {
            break;
        }
        start += length + 1;
    }
    None
}

pub fn decode_base64(data: &str) -> Result<Vec<u8>> {
    let invalid = || Error::Invalid("Invalid base64".into());
    if data.len() > 134_000_000 || !data.len().is_multiple_of(4) {
        return Err(invalid());
    }
    let decode = |b| match b {
        b'A'..=b'Z' => Ok(b - b'A'),
        b'a'..=b'z' => Ok(b - b'a' + 26),
        b'0'..=b'9' => Ok(b - b'0' + 52),
        b'+' => Ok(62),
        b'/' => Ok(63),
        _ => Err(invalid()),
    };
    let mut out = Vec::with_capacity(data.len() / 4 * 3);
    for (index, chunk) in data.as_bytes().chunks_exact(4).enumerate() {
        let a = decode(chunk[0])?;
        let b = decode(chunk[1])?;
        out.push(a << 2 | b >> 4);
        let last = index + 1 == data.len() / 4;
        if chunk[2] == b'=' {
            if !last || chunk[3] != b'=' || b & 15 != 0 {
                return Err(invalid());
            }
            break;
        }
        let c = decode(chunk[2])?;
        out.push(b << 4 | c >> 2);
        if chunk[3] == b'=' {
            if !last || c & 3 != 0 {
                return Err(invalid());
            }
            break;
        }
        out.push(c << 6 | decode(chunk[3])?);
    }
    Ok(out)
}

fn register_image(db: &Connection, store: &Store, image: &Image, now: &str) -> Result<String> {
    let hash = sha256::hex(&image.bytes);
    let relative = format!("assets/{}/{hash}", &hash[..2]);
    let path = store.root().join(&relative);
    let parent = path.parent().unwrap();
    fs::create_dir_all(parent)?;
    if !parent.canonicalize()?.starts_with(store.root()) || path.is_symlink() {
        return Err(Error::Invalid("Invalid thumbnail path".into()));
    }
    if !path.exists() {
        replace_file(&path, &image.bytes, &mutations::uuid(db)?)?;
    }
    if sha256::hex(&fs::read(path)?) != hash {
        return Err(Error::Conflict("Existing thumbnail failed checksum".into()));
    }
    db.query("INSERT OR IGNORE INTO asset(sha256,byte_count,media_type,relative_path,created_at) VALUES (?,?,?,?,?)",
        &[hash.as_str().into(),image.bytes.len().into(),image.mime.into(),relative.into(),now.into()])?;
    Ok(hash)
}
