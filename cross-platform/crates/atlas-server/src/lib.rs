mod lan_share;

pub use lan_share::{LanShare, desktop_lan_ip};

use atlas_core::{
    Error, Result,
    board_diff::DiffQuery,
    json::Json,
    mutations::CardOptions,
    store::{File, Store},
    templates::list_board_templates,
    widget::Plugins,
};
use std::{
    collections::BTreeMap,
    io::{self, BufRead, BufReader, Read, Write},
    net::{IpAddr, SocketAddr, TcpListener, TcpStream},
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
        mpsc::{self, Receiver, Sender},
    },
    thread,
    time::Duration,
};

const MAX_BODY: usize = 144 * 1024 * 1024;
const MAX_HEADERS: usize = 16384;
pub const APP_CSP: &str = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; font-src 'self'; media-src 'self' https: http:; img-src 'self' blob: data: https: http:; frame-src 'self' blob:; connect-src 'self' https: http://localhost:* http://127.0.0.1:*; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
pub const PLUGIN_CSP: &str = "sandbox allow-scripts; default-src 'none'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' blob:; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; font-src 'self' data:; media-src 'self' blob: data:; connect-src 'self'; worker-src 'self' blob:; object-src 'none'; form-action 'none'";

#[derive(Clone)]
pub struct App {
    pub store: Store,
    pub plugins: Plugins,
}

impl App {
    pub fn new(store: Store, plugins: Plugins) -> Self {
        Self { store, plugins }
    }

    pub fn api(&self, method: &str, path: &str, body: &Json) -> Result<Reply> {
        let (route, query) = split_query(path)?;
        if method == "GET" {
            let canvas = query.get("canvas").map(String::as_str);
            let output = match route {
                "/api/board" => self.store.scene(canvas)?,
                "/api/search" => {
                    let terms = query
                        .get("q")
                        .map(String::as_str)
                        .ok_or_else(|| Error::Invalid("Search query is required".into()))?;
                    let limit =
                        atlas_core::search::parse_limit(query.get("limit").map(String::as_str))?;
                    match query.get("kind").map(String::as_str) {
                        None => self.store.search_workspace(terms, limit)?,
                        Some("card") => self.store.search_cards(terms, limit)?,
                        _ => return Err(Error::Invalid("Unsupported search kind".into())),
                    }
                }
                "/api/links" => self.store.list_card_links(
                    query
                        .get("card_id")
                        .map(String::as_str)
                        .filter(|id| !id.is_empty())
                        .ok_or_else(|| Error::Invalid("Card ID is required".into()))?,
                )?,
                "/api/doctor" => self.store.board_doctor(
                    canvas,
                    query.get("board").map(String::as_str),
                    &self.plugins,
                )?,
                "/api/templates" => list_board_templates(),
                "/api/batches" => {
                    let limit = query
                        .get("limit")
                        .map(|v| v.parse::<usize>())
                        .transpose()
                        .map_err(|_| Error::Invalid("Invalid history limit".into()))?
                        .unwrap_or(50);
                    if limit > 500 {
                        return Err(Error::Invalid(
                            "History limit must be between 0 and 500".into(),
                        ));
                    }
                    Json::object([("batches", self.store.list_batches(limit)?.into())])
                }
                "/api/diff" => {
                    let get = |key| query.get(key).map(String::as_str);
                    self.store.board_diff(DiffQuery::new(
                        get("batch"),
                        get("since"),
                        get("board"),
                    )?)?
                }
                "/api/marks" => self.store.marks(
                    canvas,
                    query
                        .get("unresolved")
                        .is_some_and(|v| v == "1" || v == "true"),
                )?,
                "/api/plugins" => self.plugins.list()?,
                "/api/thread" => self.store.thread(
                    canvas.unwrap_or_default(),
                    query.get("id").map(String::as_str).unwrap_or_default(),
                )?,
                "/api/cards/obsidian" => {
                    let id = query.get("id").map(String::as_str).unwrap_or_default();
                    let note = atlas_core::export_single_card_obsidian(&self.store, id)?;
                    return Ok(Reply::new(
                        "text/markdown; charset=utf-8",
                        note.into_bytes(),
                    ));
                }
                "/api/export/obsidian" => {
                    let mut reply = Reply::new(
                        "application/zip",
                        atlas_core::export_obsidian::export_obsidian_vault_zip(&self.store)?,
                    );
                    reply.headers.push((
                        "Content-Disposition",
                        r#"attachment; filename="living-atlas-obsidian-vault.zip""#,
                    ));
                    return Ok(reply);
                }
                "/api/export" => {
                    let format = query
                        .get("format")
                        .map(String::as_str)
                        .unwrap_or("markdown");
                    let action_items_only = query
                        .get("action_items_only")
                        .is_some_and(|v| v == "1" || v == "true");
                    if format == "html" {
                        if action_items_only {
                            return Err(Error::Invalid(
                                "Action items require Markdown format".into(),
                            ));
                        }
                        let mut reply = Reply::new(
                            "text/html; charset=utf-8",
                            self.store.export_html(canvas)?.into_bytes(),
                        );
                        reply.headers.push((
                            "Content-Disposition",
                            "attachment; filename=living-atlas.html",
                        ));
                        return Ok(reply);
                    }
                    if format != "markdown" {
                        return Err(Error::Invalid("Unsupported export format".into()));
                    }
                    return Ok(Reply::new(
                        "text/markdown; charset=utf-8",
                        self.store.export_markdown(action_items_only)?.into_bytes(),
                    ));
                }
                _ => {
                    if let Some(name) = route.strip_prefix("/api/assets/") {
                        let file = self.store.asset(&decode_segment(name)?)?;
                        return Ok(Reply::asset(file));
                    }
                    if let Some((plugin, file)) = route
                        .strip_prefix("/api/plugins/")
                        .and_then(|r| r.split_once("/files/"))
                    {
                        return plugin_resource(&self.plugins, plugin, file);
                    }
                    return Err(Error::Missing("Route not found".into()));
                }
            };
            return Ok(Reply::json(output));
        }
        if method == "POST" {
            let output = match route {
                "/api/links" => self.store.connect_cards(
                    required_text(body, "from_id")?,
                    required_text(body, "to_id")?,
                    optional_text(body, "kind")?.unwrap_or("related_to"),
                    optional_text(body, "explanation")?.unwrap_or_default(),
                )?,
                "/api/boards/create" => self.store.create_board_from_template(
                    required_text(body, "title")?,
                    required_text(body, "template")?,
                    body.fields()
                        .and_then(|fields| fields.get("lang"))
                        .map(|lang| {
                            lang.as_str()
                                .ok_or_else(|| Error::Invalid("Invalid template language".into()))
                        })
                        .transpose()?
                        .unwrap_or("zh"),
                    true,
                )?,
                "/api/batches/rollback" => self
                    .store
                    .rollback_batch(required_text(body, "batch_id")?)?,
                "/api/cards/batch-update" => self.store.batch_update_cards(&body["updates"])?,
                "/api/sketches" => self.store.add_freehand_sketch(
                    optional_text(body, "canvas_id")?,
                    body["points"].array(),
                    required_text(body, "ink")?,
                    coordinate(body, "strokeWidth")?,
                )?,
                "/api/sketches/sticker" => self.store.add_sticker(
                    optional_text(body, "canvas_id")?,
                    required_text(body, "text")?,
                    coordinate(body, "x")?,
                    coordinate(body, "y")?,
                )?,
                "/api/cards/move" => self.store.move_card_checked(
                    body["id"].text(),
                    coordinate(body, "x")?,
                    coordinate(body, "y")?,
                    body["layout_revision"].i64(),
                )?,
                "/api/cards/content" => {
                    self.store.update_card_content(
                        required_text(body, "id")?,
                        required_text(body, "title")?,
                        optional_text(body, "body_markdown")?
                            .ok_or_else(|| Error::Invalid("body_markdown is required".into()))?,
                        match &body["expected_revision"] {
                            Json::Null => None,
                            value => Some(value.i64().ok_or_else(|| {
                                Error::Invalid("Invalid expected_revision".into())
                            })?),
                        },
                    )?
                }
                "/api/cards/create" => self.store.create_card_with_options(
                    body["canvas_id"].text(),
                    body["title"].text(),
                    body["body"].text(),
                    (coordinate(body, "x")?, coordinate(body, "y")?),
                    CardOptions {
                        presentation: optional_text(body, "presentation")?.unwrap_or("sticky_note"),
                        region_id: match &body["region_id"] {
                            Json::Null => None,
                            _ => Some(required_text(body, "region_id")?),
                        },
                        status: capture_status(body)?,
                        tags: match &body["tags"] {
                            Json::Null => Vec::new(),
                            Json::Array(tags) => tags
                                .iter()
                                .map(|tag| {
                                    tag.as_str()
                                        .map(str::to_owned)
                                        .ok_or_else(|| Error::Invalid("Expected tag names".into()))
                                })
                                .collect::<Result<_>>()?,
                            _ => {
                                return Err(Error::Invalid(
                                    "Expected an array of tag names".into(),
                                ));
                            }
                        },
                    },
                )?,
                "/api/thread" => self.store.save_pupu_thread_checked(
                    body["canvas_id"].text(),
                    &body["thread"],
                    body["expected_updated_at"].f64(),
                )?,
                "/api/tags" => self.store.set_status(
                    body["id"].text(),
                    body["status"].text(),
                    body["layout_revision"].i64(),
                )?,
                "/api/marks" => self.store.add_mark(
                    body["target_id"].text(),
                    body["kind"].text(),
                    body["note"].text(),
                    &body["anchor"],
                )?,
                "/api/marks/resolve" => self
                    .store
                    .resolve_mark(body["id"].text(), body["resolution"].as_str())?,
                _ => {
                    let id = route
                        .strip_prefix("/api/plugins/")
                        .and_then(|r| r.strip_suffix("/message"))
                        .ok_or_else(|| Error::Missing("Route not found".into()))?;
                    self.plugins
                        .message(&self.store, &decode_segment(id)?, body)?
                }
            };
            return Ok(Reply::json(output));
        }
        if method == "DELETE" && route == "/api/links" {
            let id = match query.get("id") {
                Some(id) if !id.is_empty() => id,
                _ => required_text(body, "id")?,
            };
            return Ok(Reply::json(self.store.disconnect_card_link(id)?));
        }
        if method == "DELETE" && matches!(route, "/api/sketches/sticker" | "/api/sketches") {
            let canvas = query
                .get("canvas")
                .map(String::as_str)
                .or(optional_text(body, "canvas_id")?);
            let id = match query.get("id") {
                Some(id) => id,
                None => required_text(body, "id")?,
            };
            return Ok(Reply::json(if route.ends_with("/sticker") {
                self.store.delete_sticker(canvas, id)?
            } else {
                self.store.delete_sketch(canvas, id)?
            }));
        }
        if method == "DELETE" && route == "/api/thread" {
            let canvas = query
                .get("canvas")
                .map(String::as_str)
                .unwrap_or_else(|| body["canvas_id"].text());
            let id = query
                .get("id")
                .map(String::as_str)
                .unwrap_or_else(|| body["id"].text());
            if id.is_empty() {
                return Err(Error::Invalid("Thread ID is required".into()));
            }
            return Ok(Reply::json(self.store.delete_pupu_thread(canvas, id)?));
        }
        Err(Error::Invalid("Unsupported method".into()))
    }
}

fn required_text<'a>(body: &'a Json, key: &str) -> Result<&'a str> {
    body[key]
        .as_str()
        .filter(|value| !value.trim().is_empty() && !value.contains('\0'))
        .ok_or_else(|| Error::Invalid(format!("{key} is required")))
}

fn optional_text<'a>(body: &'a Json, key: &str) -> Result<Option<&'a str>> {
    body.fields()
        .and_then(|fields| fields.get(key))
        .map(|value| {
            value
                .as_str()
                .ok_or_else(|| Error::Invalid(format!("Invalid {key}")))
        })
        .transpose()
}

fn coordinate(body: &Json, key: &str) -> Result<f64> {
    body[key]
        .f64()
        .ok_or_else(|| Error::Invalid(format!("Coordinate {key} must be a number")))
}

fn capture_status(body: &Json) -> Result<Option<&str>> {
    let read = |key| match &body[key] {
        Json::Null => Ok(None),
        _ => required_text(body, key).map(Some),
    };
    match (read("status")?, read("initial_status")?) {
        (Some(a), Some(b)) if a != b => Err(Error::Invalid("Conflicting initial statuses".into())),
        (status, initial) => Ok(status.or(initial)),
    }
}

pub struct Reply {
    pub status: u16,
    pub mime: String,
    pub bytes: Vec<u8>,
    pub headers: Vec<(&'static str, &'static str)>,
}

impl Reply {
    fn new(mime: impl Into<String>, bytes: Vec<u8>) -> Self {
        Self {
            status: 200,
            mime: mime.into(),
            bytes,
            headers: Vec::new(),
        }
    }
    fn json(data: Json) -> Self {
        Self::new(
            "application/json; charset=utf-8",
            data.encode().into_bytes(),
        )
    }
    fn asset(file: File) -> Self {
        let mut reply = Self::new(file.mime, file.bytes);
        reply
            .headers
            .push(("Content-Security-Policy", "default-src 'none'; sandbox"));
        if !["image/", "video/", "audio/"]
            .iter()
            .any(|prefix| reply.mime.starts_with(prefix))
        {
            reply.headers.push(("Content-Disposition", "attachment"));
        }
        reply
    }
    pub fn error(status: u16, message: &str) -> Self {
        let mut reply = Self::json(Json::object([("error", message.into())]));
        reply.status = status;
        reply
    }
    pub fn failure(error: Error) -> Self {
        let status = match &error {
            Error::Missing(_) | Error::NotFound(_) => 404,
            Error::Invalid(_) => 400,
            Error::Conflict(_) => 409,
            Error::Io(e) if e.kind() == io::ErrorKind::NotFound => 404,
            Error::Io(e) if e.kind() == io::ErrorKind::PermissionDenied => 403,
            Error::Sqlite { code: 5 | 6, .. } => 503,
            _ => 500,
        };
        Self::error(status, &error.to_string())
    }

    pub fn reason(&self) -> &'static str {
        match self.status {
            200 => "OK",
            400 => "Bad Request",
            403 => "Forbidden",
            404 => "Not Found",
            405 => "Method Not Allowed",
            409 => "Conflict",
            413 => "Content Too Large",
            503 => "Service Unavailable",
            _ => "Internal Server Error",
        }
    }
}

const BRIDGE: &str = include_str!("../../../web/widget-bridge.js");

pub fn plugin_resource(plugins: &Plugins, id: &str, path: &str) -> Result<Reply> {
    let id = decode_segment(id)?;
    let parts = path
        .split('/')
        .map(decode_segment)
        .collect::<Result<Vec<_>>>()?;
    if parts.iter().any(|part| part.contains('/')) {
        return Err(Error::Invalid("Invalid plugin asset path".into()));
    }
    let mut file = plugins.file(&id, &parts.join("/"))?;
    let html = file.mime.starts_with("text/html");
    if html {
        let source = String::from_utf8(file.bytes)
            .map_err(|_| Error::Invalid("Plugin HTML must be UTF-8".into()))?;
        // Preserve doctype (layout mode) and install the bridge before any plugin script.
        let stripped = source.trim_start_matches('\u{feff}');
        let offset = if stripped
            .get(..9)
            .is_some_and(|s| s.eq_ignore_ascii_case("<!doctype"))
        {
            stripped.find('>').map_or(0, |index| index + 1)
        } else {
            0
        };
        file.bytes = format!(
            "{}<script>{BRIDGE}</script>{}",
            &stripped[..offset],
            &stripped[offset..]
        )
        .into_bytes();
    }
    let mut reply = Reply::new(file.mime, file.bytes);
    reply.headers.push(("Access-Control-Allow-Origin", "null"));
    if html {
        reply.headers.push(("Content-Security-Policy", PLUGIN_CSP));
    } else {
        reply
            .headers
            .push(("Content-Security-Policy", "default-src 'none'; sandbox"));
    }
    Ok(reply)
}

fn static_file(path: &str) -> Option<Reply> {
    let (kind, source) = match path {
        "/fonts/FiraCode-Regular.ttf" => {
            return Some(Reply::new(
                "font/ttf",
                include_bytes!("../../../web/fonts/FiraCode-Regular.ttf").to_vec(),
            ));
        }
        "/fonts/Excalifont-Regular.ttf" => {
            return Some(Reply::new(
                "font/ttf",
                include_bytes!("../../../web/fonts/Excalifont-Regular.ttf").to_vec(),
            ));
        }
        "/fonts/FiraCode-OFL.txt" => (
            "text/plain; charset=utf-8",
            include_str!("../../../web/fonts/FiraCode-OFL.txt"),
        ),
        "/fonts/Excalifont-OFL.txt" => (
            "text/plain; charset=utf-8",
            include_str!("../../../web/fonts/Excalifont-OFL.txt"),
        ),
        "/dom.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/dom.js"),
        ),
        "/media-cards.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/media-cards.js"),
        ),
        "/" | "/index.html" => (
            "text/html; charset=utf-8",
            include_str!("../../../web/index.html"),
        ),
        "/studio.css" => (
            "text/css; charset=utf-8",
            include_str!("../../../web/studio.css"),
        ),
        "/app.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/app.js"),
        ),
        "/logic.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/logic.js"),
        ),
        "/transport.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/transport.js"),
        ),
        "/markdown.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/markdown.js"),
        ),
        "/lightbox.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/lightbox.js"),
        ),
        "/theme.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/theme.js"),
        ),
        "/pupu.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/pupu.js"),
        ),
        "/shortcuts-sheet.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/shortcuts-sheet.js"),
        ),
        "/palette.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/palette.js"),
        ),
        "/command-palette.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/command-palette.js"),
        ),
        "/card-links.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/card-links.js"),
        ),
        "/history.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/history.js"),
        ),
        "/review-hub.js" => (
            "text/javascript; charset=utf-8",
            include_str!("../../../web/review-hub.js"),
        ),
        "/templates.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/templates.js"),
        ),
        "/workbench.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/workbench.js"),
        ),
        "/export-menu.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/export-menu.js"),
        ),
        "/widget-bridge.js" => ("application/javascript; charset=utf-8", BRIDGE),
        "/minimap.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/minimap.js"),
        ),
        "/wikilink-autocomplete.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/wikilink-autocomplete.js"),
        ),
        "/quick-capture.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/quick-capture.js"),
        ),
        "/board-filter.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/board-filter.js"),
        ),
        "/reader-pager.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/reader-pager.js"),
        ),
        "/reader-toc.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/reader-toc.js"),
        ),
        "/reader-stats.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/reader-stats.js"),
        ),
        "/board-outline.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/board-outline.js"),
        ),
        "/atlas-jump.js" => (
            "text/javascript; charset=utf-8",
            include_str!("../../../web/atlas-jump.js"),
        ),
        "/freehand.js" => (
            "text/javascript; charset=utf-8",
            include_str!("../../../web/freehand.js"),
        ),
        "/sync-conflict.js" => (
            "text/javascript; charset=utf-8",
            include_str!("../../../web/sync-conflict.js"),
        ),
        "/github-sync.js" => (
            "text/javascript; charset=utf-8",
            include_str!("../../../web/github-sync.js"),
        ),
        "/lan-share.js" => (
            "text/javascript; charset=utf-8",
            include_str!("../../../web/lan-share.js"),
        ),
        "/board-edits.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/board-edits.js"),
        ),
        "/canvas.js" => (
            "application/javascript; charset=utf-8",
            include_str!("../../../web/canvas.js"),
        ),
        _ => return None,
    };
    let mut reply = Reply::new(kind, source.as_bytes().to_vec());
    if path == "/" || path == "/index.html" {
        reply.headers.push(("Content-Security-Policy", APP_CSP));
    }
    Some(reply)
}

pub fn decode_segment(text: &str) -> Result<String> {
    let invalid = || Error::Invalid("Invalid URL encoding".into());
    let mut bytes = Vec::new();
    let mut rest = text.as_bytes();
    while let Some((&first, tail)) = rest.split_first() {
        if first == b'%' {
            let h = |b: u8| {
                (b as char)
                    .to_digit(16)
                    .map(|n| n as u8)
                    .ok_or_else(invalid)
            };
            if tail.len() < 2 {
                return Err(invalid());
            }
            bytes.push(h(tail[0])? << 4 | h(tail[1])?);
            rest = &tail[2..];
        } else {
            bytes.push(first);
            rest = tail;
        }
    }
    String::from_utf8(bytes).map_err(|_| invalid())
}

fn split_query(path: &str) -> Result<(&str, BTreeMap<String, String>)> {
    let (route, values) = path.split_once('?').unwrap_or((path, ""));
    let values = values
        .split('&')
        .filter_map(|field| field.split_once('='))
        .map(|(k, v)| {
            Ok((
                decode_segment(&k.replace('+', " "))?,
                decode_segment(&v.replace('+', " "))?,
            ))
        })
        .collect::<Result<_>>()?;
    Ok((route, values))
}

pub struct Server {
    listener: TcpListener,
    app: App,
    share: LanShare,
}

impl Server {
    pub fn new(listener: TcpListener, app: App) -> io::Result<Self> {
        let share = LanShare::new(listener.local_addr()?);
        Ok(Self {
            listener,
            app,
            share,
        })
    }

    pub fn lan_share(&self) -> &LanShare {
        &self.share
    }

    pub fn serve(self) -> io::Result<()> {
        self.run(None)
    }

    pub fn spawn(self) -> io::Result<RunningServer> {
        self.listener.set_nonblocking(true)?;
        let (stop, shutdown) = mpsc::channel();
        let share = self.share.clone();
        let thread = thread::Builder::new()
            .name("atlas-http".into())
            .spawn(move || self.run(Some(&shutdown)))?;
        Ok(RunningServer {
            share,
            stop,
            thread: Some(thread),
        })
    }

    fn run(self, shutdown: Option<&Receiver<()>>) -> io::Result<()> {
        let app = Arc::new(self.app);
        let share = Arc::new(self.share);
        let workers = Arc::new(AtomicUsize::new(0));
        loop {
            if shutdown.is_some_and(|stop| {
                matches!(
                    stop.try_recv(),
                    Ok(()) | Err(mpsc::TryRecvError::Disconnected)
                )
            }) {
                return Ok(());
            }
            let mut stream = match self.listener.accept() {
                Ok((stream, _)) => stream,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error) if error.kind() == io::ErrorKind::WouldBlock && shutdown.is_some() => {
                    if !matches!(
                        shutdown
                            .expect("nonblocking server")
                            .recv_timeout(Duration::from_millis(20)),
                        Err(mpsc::RecvTimeoutError::Timeout)
                    ) {
                        return Ok(());
                    }
                    continue;
                }
                Err(error) => return Err(error),
            };
            if workers.fetch_add(1, Ordering::Relaxed) >= 16 {
                workers.fetch_sub(1, Ordering::Relaxed);
                stream.set_nonblocking(false)?;
                stream.set_write_timeout(Some(Duration::from_secs(2)))?;
                let _ = write_reply(&mut stream, Reply::error(503, "Server is busy"));
                continue;
            }
            let app = Arc::clone(&app);
            let share = Arc::clone(&share);
            let workers = Arc::clone(&workers);
            thread::spawn(move || {
                struct Worker(Arc<AtomicUsize>);
                impl Drop for Worker {
                    fn drop(&mut self) {
                        self.0.fetch_sub(1, Ordering::Relaxed);
                    }
                }
                let _slot = Worker(workers);
                let _ = connection(stream, &app, &share);
            });
        }
    }
}

pub fn serve(listener: TcpListener, app: App) -> io::Result<()> {
    Server::new(listener, app)?.serve()
}

pub struct RunningServer {
    share: LanShare,
    stop: Sender<()>,
    thread: Option<thread::JoinHandle<io::Result<()>>>,
}

impl RunningServer {
    pub fn lan_share(&self) -> &LanShare {
        &self.share
    }
}

impl Drop for RunningServer {
    fn drop(&mut self) {
        let _ = self.stop.send(());
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn connection(mut stream: TcpStream, app: &App, share: &LanShare) -> io::Result<()> {
    stream.set_nonblocking(false)?;
    stream.set_read_timeout(Some(Duration::from_secs(12)))?;
    stream.set_write_timeout(Some(Duration::from_secs(20)))?;
    let mut reader = BufReader::new(&mut stream);
    let reply = request(&mut reader, app, Some(share));
    write_reply(&mut stream, reply)
}

fn write_reply(mut stream: impl Write, reply: Reply) -> io::Result<()> {
    write!(
        stream,
        "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n",
        reply.status,
        reply.reason(),
        reply.mime,
        reply.bytes.len()
    )?;
    for (name, value) in reply.headers {
        write!(stream, "{name}: {value}\r\n")?;
    }
    stream.write_all(b"\r\n")?;
    stream.write_all(&reply.bytes)
}

fn valid_host(host: &str) -> bool {
    host == "localhost"
        || host
            .strip_prefix("localhost:")
            .is_some_and(|p| p.parse::<u16>().is_ok())
        || host.parse::<SocketAddr>().is_ok()
        || host.parse::<IpAddr>().is_ok()
        || host == "[::1]"
}

fn request(reader: &mut impl BufRead, app: &App, share: Option<&LanShare>) -> Reply {
    let invalid = || Reply::error(400, "Invalid HTTP request");
    let mut header = Vec::new();
    let mut bounded = reader.take(MAX_HEADERS as u64);
    loop {
        let start = header.len();
        if !matches!(bounded.read_until(b'\n', &mut header), Ok(1..)) {
            return invalid();
        }
        if header[start..] == *b"\r\n" {
            break;
        }
    }
    let Ok(header) = std::str::from_utf8(&header) else {
        return invalid();
    };
    let Some((head, fields)) = header.split_once("\r\n") else {
        return invalid();
    };
    let mut parts = head.split_whitespace();
    let (Some(method), Some(path), Some("HTTP/1.1" | "HTTP/1.0"), None) =
        (parts.next(), parts.next(), parts.next(), parts.next())
    else {
        return invalid();
    };
    if !path.starts_with('/') || path.starts_with("//") {
        return invalid();
    }
    if !matches!(method, "GET" | "POST" | "DELETE") {
        return Reply::error(405, "Use GET, POST, or DELETE");
    }
    let mut headers = BTreeMap::new();
    for field in fields.split("\r\n").take_while(|s| !s.is_empty()) {
        let Some((key, value)) = field.split_once(':') else {
            return invalid();
        };
        if headers
            .insert(key.to_ascii_lowercase(), value.trim())
            .is_some()
        {
            return invalid();
        }
    }
    if headers.contains_key("transfer-encoding") {
        return invalid();
    }
    let host = headers.get("host").copied().unwrap_or_default();
    if !valid_host(host) {
        return Reply::error(403, "Open the server by localhost or its IP address");
    }
    if method == "GET" {
        let route = path.split('?').next().unwrap_or(path);
        if route == "/api/lan-share"
            && let Some(share) = share
        {
            return Reply::json(share.information());
        }
        if let Some(reply) = static_file(route) {
            return reply;
        }
    }
    let body = if method != "GET" {
        if headers
            .get("origin")
            .is_none_or(|origin| *origin != format!("http://{host}"))
            || headers.get("x-living-atlas") != Some(&"1")
        {
            return Reply::error(403, "Open this action from the Atlas board");
        }
        if method == "DELETE"
            && headers
                .get("content-length")
                .is_none_or(|value| *value == "0")
        {
            return app
                .api(method, path, &Json::Null)
                .unwrap_or_else(Reply::failure);
        }
        if headers
            .get("content-type")
            .is_none_or(|value| value.split(';').next() != Some("application/json"))
        {
            return invalid();
        }
        let Some(length) = headers
            .get("content-length")
            .and_then(|n| n.parse::<usize>().ok())
        else {
            return invalid();
        };
        if length > MAX_BODY {
            return Reply::error(413, "Request exceeds the upload limit");
        }
        // Grow with received bytes. Idle clients cannot reserve MAX_BODY up front.
        let mut raw = Vec::new();
        if reader.take(length as u64).read_to_end(&mut raw).is_err() || raw.len() != length {
            return invalid();
        }
        match std::str::from_utf8(&raw)
            .ok()
            .and_then(|s| Json::parse(s).ok())
        {
            Some(value) => value,
            None => return invalid(),
        }
    } else {
        Json::Null
    };
    app.api(method, path, &body).unwrap_or_else(Reply::failure)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn wire_serves_board_and_rejects_foreign_origin_before_writing() {
        use atlas_core::sqlite::Connection;
        let root = std::env::temp_dir().join(format!("atlas-http-{}", std::process::id()));
        std::fs::create_dir(&root).unwrap();
        let check = || {
            let db = Connection::open(&root.join("workspace.sqlite"), true).unwrap();
            db.batch(include_str!(
                "../../../../LivingAtlasMac/Sources/AtlasCore/Resources/schema.sql"
            ))
            .unwrap();
            db.batch("INSERT INTO workspace(id,title,created_at,updated_at) VALUES('fixture','Board','x','x');
                INSERT INTO canvas_view(id,title) VALUES ('atlas','Canvas');
                INSERT INTO region(id,view_id,x,y,width,height) VALUES ('group','atlas',0,0,520,350);").unwrap();
            let app = App::new(
                Store::open(&root).unwrap(),
                Plugins::new(root.join("plugins")),
            );
            let send = |raw: &str| request(&mut io::Cursor::new(raw.as_bytes()), &app, None);
            let html = send("GET / HTTP/1.1\r\nHost: 127.0.0.1:7788\r\n\r\n");
            assert_eq!(html.status, 200);
            assert!(
                String::from_utf8(html.bytes)
                    .unwrap()
                    .contains("src=\"./app.js\"")
            );
            let lightbox = send("GET /lightbox.js HTTP/1.1\r\nHost: 127.0.0.1:7788\r\n\r\n");
            assert_eq!(lightbox.status, 200);
            assert_eq!(lightbox.mime, "application/javascript; charset=utf-8");
            assert!(
                String::from_utf8(lightbox.bytes)
                    .unwrap()
                    .contains("createLightbox")
            );
            let scene = send("GET /api/board HTTP/1.1\r\nHost: localhost:7788\r\n\r\n");
            assert_eq!(scene.status, 200);
            assert_eq!(
                Json::parse(std::str::from_utf8(&scene.bytes).unwrap()).unwrap()["canvas"]["id"]
                    .text(),
                "atlas"
            );
            let bad = send(
                "POST /api/tags HTTP/1.1\r\nHost: localhost:7788\r\nOrigin: https://other.invalid\r\nContent-Length: 2\r\nContent-Type: application/json\r\nX-Living-Atlas: 1\r\n\r\n{}",
            );
            let body = r#"{"target_id":"group","kind":"todo","note":"Check the group"}"#;
            let post = format!(
                "POST /api/marks HTTP/1.1\r\nHost: localhost:7788\r\nOrigin: http://localhost:7788\r\nContent-Length: {}\r\nContent-Type: application/json\r\nX-Living-Atlas: 1\r\n\r\n{body}",
                body.len()
            );
            assert_eq!(send(&post).status, 200);
            assert_eq!(app.store.marks(None, true).unwrap()["total"].i64(), Some(1));
            let create = r#"{"canvas_id":"atlas","title":"Review note","body":"Check before release","x":-34.5,"y":80}"#;
            let mutate = |method, path, origin, payload: &str| {
                send(&format!(
                    "{method} {path} HTTP/1.1\r\nHost: localhost:7788\r\nOrigin: {origin}\r\nContent-Length: {}\r\nContent-Type: application/json\r\nX-Living-Atlas: 1\r\n\r\n{payload}",
                    payload.len()
                ))
            };
            let origin = "http://localhost:7788";
            let card = mutate("POST", "/api/cards/create", origin, create);
            assert_eq!(card.status, 200);
            let card = Json::parse(std::str::from_utf8(&card.bytes).unwrap()).unwrap();
            let position = Json::object([
                ("id", card["id"].clone()),
                ("x", 1.25.into()),
                ("y", (-8.5).into()),
            ]);
            assert_eq!(
                mutate("POST", "/api/cards/move", origin, &position.encode()).status,
                200
            );
            let get = |path: &str| {
                send(&format!(
                    "GET {path} HTTP/1.1\r\nHost: localhost:7788\r\n\r\n"
                ))
            };
            let parse = |reply: Reply| {
                assert_eq!(reply.status, 200);
                Json::parse(std::str::from_utf8(&reply.bytes).unwrap()).unwrap()
            };
            std::fs::create_dir_all(root.join("assets")).unwrap();
            for (name, mime) in [("clip.mp4", "video/mp4"), ("music.mp3", "audio/mpeg")] {
                std::fs::write(root.join("assets").join(name), b"sample").unwrap();
                let media = get(&format!("/api/assets/assets%2F{name}"));
                assert_eq!(media.status, 200);
                assert_eq!(media.mime, mime);
                assert!(
                    !media
                        .headers
                        .contains(&("Content-Disposition", "attachment"))
                );
            }
            for (path, bytes) in [
                (
                    "/fonts/Excalifont-Regular.ttf",
                    include_bytes!("../../../web/fonts/Excalifont-Regular.ttf").as_slice(),
                ),
                (
                    "/fonts/FiraCode-Regular.ttf",
                    include_bytes!("../../../web/fonts/FiraCode-Regular.ttf").as_slice(),
                ),
            ] {
                let font = get(path);
                assert_eq!(font.status, 200);
                assert_eq!(font.mime, "font/ttf");
                assert_eq!(font.bytes, bytes);
            }
            assert!(APP_CSP.contains("font-src 'self'"));
            assert_eq!(get("/media-cards.js").status, 200);
            assert_eq!(get("/shortcuts-sheet.js").status, 200);
            let note = get(&format!("/api/cards/obsidian?id={}", card["id"].text()));
            assert_eq!(note.status, 200);
            assert_eq!(note.mime, "text/markdown; charset=utf-8");
            assert!(
                std::str::from_utf8(&note.bytes)
                    .unwrap()
                    .contains("Check before release")
            );
            assert_eq!(get("/api/cards/obsidian?id=missing").status, 404);
            assert_eq!(get("/api/cards/obsidian").status, 404);
            let vault = get("/api/export/obsidian");
            assert_eq!(vault.status, 200);
            assert_eq!(vault.mime, "application/zip");
            assert!(vault.bytes.starts_with(b"PK\x03\x04"));
            assert!(vault.headers.contains(&(
                "Content-Disposition",
                r#"attachment; filename="living-atlas-obsidian-vault.zip""#
            )));
            let edit = Json::object([
                ("id", card["id"].clone()),
                ("title", "Revised".into()),
                ("body_markdown", "".into()),
                ("expected_revision", card["content_revision"].clone()),
            ])
            .encode();
            let edited = parse(mutate("POST", "/api/cards/content", origin, &edit));
            assert_eq!(edited["markdown"].text(), "");
            assert_eq!(
                mutate("POST", "/api/cards/content", origin, &edit).status,
                409
            );
            let rollback = Json::object([("batch_id", edited["batch_id"].clone())]);
            assert_eq!(
                mutate("POST", "/api/batches/rollback", origin, &rollback.encode()).status,
                200
            );
            assert_eq!(
                parse(get("/api/board"))["cards"].array()[0]["title"],
                card["title"]
            );
            assert_eq!(parse(get("/api/templates"))["templates"].array().len(), 5);
            assert_eq!(get("/history.js").status, 200);
            assert_eq!(get("/templates.js").status, 200);
            assert_eq!(get("/palette.js").status, 200);
            assert_eq!(get("/command-palette.js").status, 200);
            assert_eq!(get("/card-links.js").status, 200);
            let share = LanShare::new("192.168.1.20:7788".parse().unwrap());
            let lan = parse(request(
                &mut io::Cursor::new(
                    b"GET /api/lan-share HTTP/1.1\r\nHost: localhost:7788\r\n\r\n",
                ),
                &app,
                Some(&share),
            ));
            assert_eq!(lan["url"].text(), "http://192.168.1.20:7788/");
            assert!(lan["svg"].text().contains("shape-rendering=\"crispEdges\""));
            assert_eq!(
                parse(get("/api/search?q=review+NOTE")).array()[0]["target_id"],
                card["id"]
            );
            assert_eq!(get("/api/search?q=review&limit=501").status, 400);

            let peer = parse(mutate("POST", "/api/cards/create", origin, create));
            for path in [
                "/minimap.js",
                "/board-edits.js",
                "/github-sync.js",
                "/sync-conflict.js",
            ] {
                assert_eq!(get(path).status, 200);
            }
            let updates = Json::object([(
                "updates",
                vec![
                    Json::object([
                        ("id", card["id"].clone()),
                        ("status", "风险".into()),
                        ("y", 44_i64.into()),
                    ]),
                    Json::object([
                        ("id", peer["id"].clone()),
                        ("status", "已定稿".into()),
                        ("y", 44_i64.into()),
                    ]),
                ]
                .into(),
            )])
            .encode();
            let path = "/api/cards/batch-update";
            assert_eq!(
                mutate("POST", path, "https://other.invalid", &updates).status,
                403
            );
            let batch = parse(mutate("POST", path, origin, &updates));
            assert_eq!(batch["cards"].array().len(), 2);
            assert!(
                batch["cards"]
                    .array()
                    .iter()
                    .all(|row| row["y"].f64() == Some(44.0))
            );
            assert!(batch["batch_id"].as_str().is_some());

            assert_eq!(card["reader_state"]["presentation"].text(), "sticky_note");
            assert_eq!(card["parent_region_id"], Json::Null);
            let capture = r##"{"canvas_id":"atlas","title":"Field note","body":"One line","presentation":"standard","region_id":"group","x":12,"y":48,"status":"待定","tags":[" # Coast ","Coast"]}"##;
            let saved = parse(mutate("POST", "/api/cards/create", origin, capture));
            assert_eq!(saved["reader_state"]["presentation"].text(), "standard");
            assert_eq!(saved["parent_region_id"].text(), "group");
            assert_eq!(saved["tags"].array().len(), 2);
            assert_eq!(saved["tags"].array()[1]["name"].text(), "Coast");
            for invalid in [
                capture.replace("group", "missing"),
                capture.replace("standard", "unknown"),
            ] {
                assert_eq!(
                    mutate("POST", "/api/cards/create", origin, &invalid).status,
                    400
                );
            }

            for module in [
                "/atlas-jump.js",
                "/freehand.js",
                "/wikilink-autocomplete.js",
                "/board-outline.js",
                "/reader-pager.js",
                "/reader-toc.js",
                "/reader-stats.js",
                "/board-filter.js",
                "/quick-capture.js",
            ] {
                assert_eq!(get(module).status, 200);
            }
            let path = "/api/sketches";
            let payload = r#"{"canvas_id":"atlas","points":[{"x":1,"y":2},{"x":3,"y":1,"p":0.2}],"ink":"brass","strokeWidth":3}"#;
            assert_eq!(
                mutate("POST", path, "https://other.invalid", payload).status,
                403
            );
            let stroke = parse(mutate("POST", path, origin, payload));
            assert_eq!(stroke["points"].array()[1]["p"].f64(), Some(0.2));
            let erase = Json::object([("canvas_id", "atlas".into()), ("id", stroke["id"].clone())])
                .encode();
            assert_eq!(
                mutate("DELETE", path, "https://other.invalid", &erase).status,
                403
            );
            assert_eq!(
                parse(mutate("DELETE", path, origin, &erase))["changed"].as_bool(),
                Some(true)
            );
            let path = "/api/sketches/sticker";
            let payload = r#"{"canvas_id":"atlas","text":"Check the margins","x":-8.25,"y":65}"#;
            assert_eq!(
                mutate("POST", path, "https://other.invalid", payload).status,
                403
            );
            let sticker = parse(mutate("POST", path, origin, payload));
            let payload =
                Json::object([("canvas_id", "atlas".into()), ("id", sticker["id"].clone())])
                    .encode();
            assert_eq!(
                mutate("DELETE", path, "https://other.invalid", &payload).status,
                403
            );
            assert_eq!(parse(get("/api/board"))["sketches"].array().len(), 1);
            assert_eq!(
                parse(mutate("DELETE", path, origin, &payload))["changed"].as_bool(),
                Some(true)
            );
            assert!(parse(get("/api/board"))["sketches"].array().is_empty());

            let pair = Json::object([
                ("from_id", card["id"].clone()),
                ("to_id", peer["id"].clone()),
            ])
            .encode();
            let path = format!("/api/links?card_id={}", card["id"].text());
            assert_eq!(
                mutate("POST", "/api/links", "https://other.invalid", &pair).status,
                403
            );
            assert!(parse(get(&path)).array().is_empty());
            let receipt = parse(mutate("POST", "/api/links", origin, &pair));
            assert!(receipt["changed"].as_bool().unwrap());
            assert_eq!(parse(get(&path)).array()[0]["to"]["id"], peer["id"]);
            let delete_link = format!("/api/links?id={}", receipt["id"].text());
            assert_eq!(
                mutate("DELETE", &delete_link, "https://other.invalid", "").status,
                403
            );
            assert_eq!(parse(get(&path)).array().len(), 1);
            assert!(
                parse(mutate("DELETE", &delete_link, origin, ""))["changed"]
                    .as_bool()
                    .unwrap()
            );
            assert!(parse(get(&path)).array().is_empty());
            let template =
                r#"{"template":"research-synthesis","lang":"en","title":"Research review"}"#;
            let created = parse(mutate("POST", "/api/boards/create", origin, template));
            let id = created["batch_id"].text();
            let list = parse(get("/api/batches?limit=1"));
            assert_eq!(list["batches"].array()[0]["id"].text(), id);
            let diff = parse(get(&format!("/api/diff?batch={id}")));
            assert!(diff["addedCards"].array().len() > 4);
            assert_eq!(get(&format!("/api/diff?batch={id}&since={id}")).status, 400);
            let rollback_path = "/api/batches/rollback";
            let rollback = Json::object([("batch_id", id.into())]).encode();
            assert_eq!(
                mutate("POST", rollback_path, "https://other.invalid", &rollback).status,
                403
            );
            assert_eq!(
                parse(get(&format!("/api/diff?batch={id}")))["batch"]["status"].text(),
                "applied"
            );
            assert_eq!(mutate("POST", rollback_path, origin, &rollback).status, 200);
            assert_eq!(mutate("POST", rollback_path, origin, &rollback).status, 409);
            assert_eq!(
                parse(get(&format!("/api/diff?batch={id}")))["batch"]["status"].text(),
                "rolled_back"
            );
            let delete = "/api/thread?canvas=atlas&id=missing";
            assert_eq!(
                mutate("DELETE", delete, "https://other.invalid", "").status,
                403
            );
            assert_eq!(mutate("DELETE", delete, origin, "").status, 200);
            assert_eq!(bad.status, 403);
            assert_eq!(
                send("GET /api/board HTTP/1.1\r\nHost: other.invalid:7788\r\n\r\n").status,
                403
            );
        };
        let result = std::panic::catch_unwind(check);
        std::fs::remove_dir_all(root).unwrap();
        result.unwrap();
    }

    #[test]
    fn host_and_path_parser_reject_cross_origin_inputs() {
        assert!(valid_host("localhost:7788"));
        assert!(valid_host("[::1]:7788"));
        assert!(valid_host("192.168.1.8:7788"));
        assert!(!valid_host("untrusted.example:7788"));
        assert_eq!(
            decode_segment("assets%2F%E7%BA%B8.png").unwrap(),
            "assets/纸.png"
        );
        assert!(decode_segment("%").is_err());
    }
}
