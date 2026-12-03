use atlas_core::{json::Json, sqlite::Connection, store::Store, widget::Plugins};
use atlas_server::{App, Server};
use std::{
    env, fs,
    io::{self, BufRead, BufReader, Read, Write},
    net::{SocketAddr, TcpListener, TcpStream},
    path::PathBuf,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

const SCHEMA: &str =
    include_str!("../../../../LivingAtlasMac/Sources/AtlasCore/Resources/schema.sql");
const TIMEOUT: Duration = Duration::from_secs(5);

struct Fixture(PathBuf);

impl Fixture {
    fn new() -> Self {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap();
        let root = env::temp_dir().join(format!(
            "atlas-live-http-{}-{}",
            std::process::id(),
            now.as_nanos()
        ));
        fs::create_dir(&root).unwrap();
        let fixture = Self(root);
        let db = Connection::open(&fixture.database(), true).unwrap();
        db.batch(SCHEMA).unwrap();
        db.batch(
            "INSERT INTO workspace(id,title,created_at,updated_at)
                VALUES ('workspace','Live review','2026-01-01','2026-01-01');
             INSERT INTO canvas_view(id,title) VALUES ('atlas','Live board');",
        )
        .unwrap();
        fixture
    }

    fn database(&self) -> PathBuf {
        self.0.join("workspace.sqlite")
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct Response {
    status: u16,
    headers: String,
    body: String,
}

impl Response {
    fn json(&self) -> Json {
        self.expect_ok("Content-Type: application/json");
        Json::parse(&self.body).unwrap()
    }

    fn expect_ok(&self, content_type: &str) {
        assert_eq!(self.status, 200, "{}", self.body);
        assert!(self.headers.contains(content_type), "{}", self.headers);
    }
}

fn exchange(address: SocketAddr, request: &str) -> Response {
    let mut stream = TcpStream::connect_timeout(&address, TIMEOUT).unwrap();
    stream.set_read_timeout(Some(TIMEOUT)).unwrap();
    stream.set_write_timeout(Some(TIMEOUT)).unwrap();
    stream.write_all(request.as_bytes()).unwrap();

    let mut reader = BufReader::new(stream);
    let mut headers = String::new();
    loop {
        let start = headers.len();
        assert!(
            reader.read_line(&mut headers).unwrap() > 0,
            "Incomplete headers: {headers}"
        );
        if &headers[start..] == "\r\n" {
            break;
        }
    }
    let status_line = headers.lines().next().unwrap();
    assert!(status_line.starts_with("HTTP/1.1 "));
    let status = status_line
        .split_whitespace()
        .nth(1)
        .unwrap()
        .parse()
        .unwrap();
    let length = headers
        .lines()
        .find_map(|line| line.strip_prefix("Content-Length: "))
        .unwrap()
        .parse()
        .unwrap();
    let mut body = vec![0; length];
    reader.read_exact(&mut body).unwrap();
    Response {
        status,
        headers,
        body: String::from_utf8(body).unwrap(),
    }
}

#[test]
fn capture_with_optional_status_and_custom_tags_rolls_back_in_one_batch() -> atlas_core::Result<()>
{
    let fixture = Fixture::new();
    let app = App::new(
        Store::open(&fixture.0)?,
        Plugins::new(fixture.0.join("plugins")),
    );
    let create = |body: &Json| app.api("POST", "/api/cards/create", body);
    let payload = Json::parse(
        r#"{"canvas_id":"atlas","title":"Field note","body":"One line","presentation":"standard","x":12,"y":48}"#,
    )?;
    for invalid in [Json::from("unknown"), Json::from(3_i64)] {
        let mut body = payload.clone();
        body.set("status", invalid)?;
        assert!(matches!(create(&body), Err(atlas_core::Error::Invalid(_))));
    }
    for invalid in [r#""coast""#, r#"["coast",7]"#] {
        let mut body = payload.clone();
        body.set("tags", Json::parse(invalid)?)?;
        assert!(matches!(create(&body), Err(atlas_core::Error::Invalid(_))));
    }
    assert!(app.store.list_batches(10)?.is_empty());
    assert!(app.store.scene(Some("atlas"))?["cards"].array().is_empty());
    for (status_key, names, expected) in [
        (None, None, "[]"),
        (None, Some("[]"), "[]"),
        (
            Some("status"),
            None,
            r#"[{"name":"风险","color":"terracotta"}]"#,
        ),
        (
            Some("initial_status"),
            Some(r##"[" # Coast ", "山", "Coast", " # ", "#风险", "  "]"##),
            r#"[{"name":"风险","color":"terracotta"},{"name":"Coast","color":"slate"},{"name":"山","color":"slate"}]"#,
        ),
    ] {
        let before = app.store.list_batches(10)?.len();
        let mut body = payload.clone();
        if let Some(key) = status_key {
            body.set(key, "风险")?;
        }
        if let Some(tags) = names {
            body.set("tags", Json::parse(tags)?)?;
        }
        let response = create(&body)?;
        let saved = Json::parse(std::str::from_utf8(&response.bytes).unwrap())?;
        let tags = Json::parse(expected)?;
        assert_eq!(saved["tags"], tags);
        let scene = app.store.scene(Some("atlas"))?;
        let [card] = scene["cards"].array() else {
            panic!("expected one saved card")
        };
        assert_eq!(card["id"], saved["id"]);
        assert_eq!(card["tags"], tags);
        let batches = app.store.list_batches(10)?;
        assert_eq!(batches.len(), before + 1);
        app.api(
            "POST",
            "/api/batches/rollback",
            &Json::object([("batch_id", batches[0]["id"].clone())]),
        )?;
        assert!(app.store.scene(Some("atlas"))?["cards"].array().is_empty());
    }
    Ok(())
}

#[test]
fn live_http_uses_a_real_listener_and_native_schema() {
    let listener = match TcpListener::bind("127.0.0.1:0") {
        Ok(listener) => listener,
        Err(error)
            if error.kind() == io::ErrorKind::PermissionDenied
                && env::var_os("ATLAS_REQUIRE_LIVE_HTTP").as_deref() != Some("1".as_ref()) =>
        {
            eprintln!("SKIP live HTTP: loopback bind denied by the sandbox ({error}).");
            return;
        }
        Err(error) => panic!("Could not bind the live HTTP fixture to 127.0.0.1:0: {error}"),
    };

    let fixture = Fixture::new();
    let app = App::new(
        Store::open(&fixture.0).unwrap(),
        Plugins::new(fixture.0.join("plugins")),
    );
    let server = Server::new(listener, app).unwrap().spawn().unwrap();
    let address = server.lan_share().listen_addr();
    let origin = format!("http://{address}");
    let get = |path| {
        exchange(
            address,
            &format!("GET {path} HTTP/1.1\r\nHost: {address}\r\n\r\n"),
        )
    };
    let post = |path, origin: &str, body: &str| {
        exchange(
            address,
            &format!(
                "POST {path} HTTP/1.1\r\nHost: {address}\r\nOrigin: {origin}\r\nContent-Type: application/json\r\nX-Living-Atlas: 1\r\nContent-Length: {}\r\n\r\n{body}",
                body.len()
            ),
        )
    };

    let html = get("/");
    html.expect_ok("Content-Type: text/html");
    assert!(html.body.contains("./app.js"));
    let js = get("/lan-share.js");
    js.expect_ok("Content-Type: text/javascript");
    assert!(js.body.contains("createLanShare"));
    let board = get("/api/board").json();
    assert_eq!(board["canvas"]["id"].text(), "atlas");
    assert!(board["cards"].array().is_empty());

    let created = post(
        "/api/cards/create", &origin,
        r#"{"canvas_id":"atlas","title":"Release notes","body":"Check the migration","x":40,"y":80}"#,
    ).json();
    let card_id = created["id"].text();
    assert!(!card_id.is_empty());
    assert_eq!(created["title"].text(), "Release notes");
    let revision = created["layout_revision"].i64().unwrap();
    let edited = post(
        "/api/cards/batch-update", &origin,
        &format!(r#"{{"updates":[{{"id":"{card_id}","layout_revision":{revision},"status":"待定","x":60,"y":-10}}]}}"#),
    ).json();
    assert_eq!(edited["changed"].as_bool(), Some(true));
    assert!(!edited["batch_id"].text().is_empty());
    assert_eq!(
        edited["cards"].array()[0]["layout_revision"].i64(),
        Some(revision + 1)
    );

    let sticker = post(
        "/api/sketches/sticker",
        &origin,
        r#"{"canvas_id":"atlas","text":"Check release timing","x":71.25,"y":-5}"#,
    )
    .json();
    assert_eq!(sticker["kind"].text(), "text");
    assert_eq!(sticker["points"].array()[0]["x"].f64(), Some(71.25));
    let board = get("/api/board").json();
    assert_eq!(board["cards"].array()[0]["x"].f64(), Some(60.0));
    assert_eq!(board["sketches"].array()[0]["id"], sticker["id"]);

    let hits = get("/api/search?q=migration").json();
    assert!(
        hits.array()
            .iter()
            .any(|hit| hit["target_id"].text() == card_id)
    );
    let doctor = get("/api/doctor").json();
    assert_eq!(doctor["canvas_id"].text(), "atlas");
    assert!(
        doctor["pending_and_risk_cards"]
            .array()
            .iter()
            .any(|card| card["id"].text() == card_id)
    );

    // Discovery describes the bound socket, even if a request supplies another IP in Host.
    let share = exchange(
        address,
        "GET /api/lan-share HTTP/1.1\r\nHost: 192.0.2.1:9999\r\n\r\n",
    )
    .json();
    assert_eq!(share.fields().unwrap().len(), 3);
    assert_eq!(share["listen_address"].text(), address.to_string());
    assert_eq!(share["url"], Json::Null);
    assert_eq!(share["svg"], Json::Null);

    let export = get("/api/export?format=html");
    export.expect_ok("Content-Type: text/html");
    assert!(
        export
            .headers
            .contains("attachment; filename=living-atlas.html")
    );
    assert!(export.body.contains("Release notes"));
    assert!(export.body.contains("Check release timing"));

    let database = fixture.database();
    let before = fs::read(&database).unwrap();
    let denied = post(
        "/api/cards/create",
        "https://evil.example",
        r#"{"canvas_id":"atlas","title":"Injected card","body":"Unexpected write","x":1,"y":2}"#,
    );
    assert_eq!(denied.status, 403, "{}", denied.body);
    assert_eq!(
        fs::read(&database).unwrap(),
        before,
        "Denied request changed the SQLite file"
    );
    assert!(!database.with_file_name("workspace.sqlite-wal").exists());
    let db = Connection::open_read_only(&database).unwrap();
    let count = db
        .one("SELECT count(*) AS n FROM placement", &[])
        .unwrap()
        .unwrap();
    assert_eq!(count["n"].i64(), Some(1));
    let schema = db
        .one("SELECT schema_version FROM schema_meta", &[])
        .unwrap()
        .unwrap();
    assert_eq!(schema["schema_version"].i64(), Some(1));

    drop(server);
    assert_eq!(
        TcpStream::connect_timeout(&address, TIMEOUT)
            .unwrap_err()
            .kind(),
        io::ErrorKind::ConnectionRefused
    );
}
