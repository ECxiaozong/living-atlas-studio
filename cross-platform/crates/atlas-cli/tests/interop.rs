use atlas_core::{Error, json::Json, sqlite::Connection, store::Store, widget::Plugins};
use atlas_server::App;
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};

const SCHEMA: &str =
    include_str!("../../../../LivingAtlasMac/Sources/AtlasCore/Resources/schema.sql");
const ASSET: &str = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
const PNG: &str = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aASsAAAAASUVORK5CYII=";
const MARKDOWN: &str = "# 校对记录\n\n| ID | 状态 | 完整描述 |\n| --- | --- | --- |\n| A | 待定 | 这是一段需要完整保留的长文字，没有摘要，也不能丢失 Markdown 表格。 |\n\n```atlas-widget\nplugin: demo-widget\nfile: scene.json\nroom: one\n```\n";

struct Fixture(PathBuf);
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

impl Fixture {
    fn new() -> Self {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let sequence = NEXT.fetch_add(1, Ordering::Relaxed);
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let path = std::env::temp_dir().join(format!(
            "atlas-interop-{}-{now}-{sequence}",
            std::process::id()
        ));
        fs::create_dir(&path).unwrap();
        let fixture = Self(path);
        let root = &fixture.0;
        let db = Connection::open(&root.join("workspace.sqlite"), true).unwrap();
        db.batch(SCHEMA).unwrap();
        db.batch("
            INSERT INTO workspace(id,title,created_at,updated_at) VALUES('fixture','Studio', '2026-01-01','2026-01-01');
            INSERT INTO canvas_view(id,title) VALUES ('atlas','Review'),('second','Reference'),('reading','Reading');
            INSERT INTO topic(id,title,created_at) VALUES ('topic','Original group','2026-01-01');
            INSERT INTO region(id,view_id,topic_id,x,y,width,height) VALUES ('region','atlas','topic',-12,10,1340,620),('other','second',NULL,10,20,500,700);
            INSERT INTO region(id,view_id,parent_region_id,x,y,width,height) VALUES ('child-region','atlas','region',15,40,570,510);
            INSERT INTO content_node(id,kind,title,created_at) VALUES ('n1','note','Card One','2026-01-01'),('n2','note','Card Two','2026-01-01'),('n3','note','Reference','2026-01-01');
            INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at) VALUES
                ('v1','n1',1,'placeholder','placeholder',printf('%064d',0),'user','user','2026-01-01'),
                ('v2','n2',1,'排除范围正文','排除范围正文',printf('%064d',0),'user','user','2026-01-01'),
                ('v3','n3',1,'Reference','Reference',printf('%064d',0),'user','user','2026-01-01');
        ".replace("('v1','n1',1,'placeholder','placeholder',", &format!("('v1','n1',1,'{}','{}',",MARKDOWN.replace('\'',"''"),MARKDOWN.replace('\'',"''"))).as_str()).unwrap();
        db.batch("
            UPDATE content_node SET current_version_id=CASE id WHEN 'n1' THEN 'v1' WHEN 'n2' THEN 'v2' ELSE 'v3' END;
            INSERT INTO placement(id,view_id,target_kind,content_id,parent_region_id,x,y,width,height,display_mode,reader_state_json) VALUES
                ('card1','atlas','content','n1','region',70,100,460,410,'reading','{\"presentation\":\"standard\",\"role\":\"module\",\"board_id\":\"board1\",\"tags\":[{\"name\":\"未定稿\",\"color\":\"ochre\"},{\"name\":\"核心\",\"color\":\"slate\"}],\"unknown\":{\"seed\":18446744073709551615}}'),
                ('card2','atlas','content','n2','child-region',580,195,310,260,'reading','{\"presentation\":\"sticky_note\",\"role\":\"note\",\"board_parent\":\"card1\",\"tags\":[{\"name\":\"砍项\",\"color\":\"plum\"}]}'),
                ('card3','second','content','n3','other',40,45,440,360,'reading','{}'),
                ('reader','reading','content','n3',NULL,0,0,248,116,'reading','{}');
            INSERT INTO draft(id,owner_kind,content_id,base_content_version_id,edit_serial,body_text,saved_at) VALUES ('draft1','content','n3','v3',2,'Unsaved reference','2026-01-01');
            INSERT INTO reference_snapshot(id,source_kind,content_version_id,created_at) VALUES ('a','content','v1','2026-01-01'),('b','content','v2','2026-01-01');
            INSERT INTO semantic_relation(id,created_at) VALUES ('edge','2026-01-01');
            INSERT INTO relation_version(id,relation_id,ordinal,from_reference_id,to_reference_id,relation_type,direction,epistemic_kind,explanation,actor_kind,created_at)
                VALUES ('edge-v','edge',1,'a','b','critiques','directed','exploratory','Shared rationale','user','2026-01-01');
            UPDATE semantic_relation SET current_version_id='edge-v';
            INSERT INTO workspace_settings VALUES ('region.title.region','\"Renamed group\"',1,'2026-01-01'),
              ('view.activeCanvas','\"atlas\"',1,'2026-01-01'),
              ('view.canvas.second.map.camera','{\"x\":40,\"y\":30,\"zoom\":0.7}',1,'2026-01-01'),
              ('view.map.relation-pair.edge','{\"relation\":\"edge\",\"lhs\":\"card1\",\"rhs\":\"card2\"}',1,'2026-01-01'),
              ('view.board.review.mark0','{\"id\":\"mark0\",\"target_id\":\"card1\",\"target_title\":\"Card One\",\"region_title\":\"Renamed group\",\"kind\":\"risk\",\"note\":\"确认边界\",\"resolved\":false,\"created_at\":\"2026-01-01T00:00:00.000Z\",\"anchor\":{\"x\":\"70\"}}',1,'2026-01-01'),
              ('canvas.sketches.v1','[{\"id\":\"legacy\",\"kind\":\"text\",\"points\":[{\"x\":75,\"y\":105}],\"ink\":\"red\",\"strokeWidth\":2.4,\"filled\":false,\"text\":\"重新校对\",\"fontSize\":17,\"seed\":18446744073709551615,\"revision\":1},{\"id\":\"arrow\",\"kind\":\"arrow\",\"points\":[{\"x\":12,\"y\":15},{\"x\":100,\"y\":190}],\"ink\":\"red\",\"strokeWidth\":2.4,\"filled\":false,\"seed\":1,\"revision\":1}]',1,'2026-01-01'),
              ('canvas.second.sketches.v1','[]',1,'2026-01-01'),
              ('view.pupu.threads.v1.atlas','[{\"id\":\"THREAD-ID\",\"title\":\"Saved question\",\"updatedAt\":1,\"messageCount\":1}]',1,'2026-01-01'),
              ('view.pupu.threads.v1.atlas.THREAD-ID','{\"messages\":[{\"user\":true,\"text\":\"Saved question\"}]}',1,'2026-01-01');
            INSERT INTO document(id,kind,title,created_at) VALUES ('doc','markdown','Source','2026-01-01');
            INSERT INTO document_version(id,document_id,ordinal,markdown_text,source_metadata_json,created_at)
                VALUES ('dv','doc',1,'![local](figure.png)','{\"image_aliases\":{\"alias.png\":\"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\"}}','2026-01-01');
            UPDATE document SET current_version_id='dv';
            INSERT INTO placement(id,view_id,target_kind,document_id,parent_region_id,x,y,width,height,display_mode)
                VALUES ('doc-card','second','document','doc','other',470,45,340,250,'reading');
        ").unwrap();
        let relative = format!("assets/ba/{ASSET}");
        fs::create_dir_all(root.join("assets/ba")).unwrap();
        fs::write(root.join(&relative), b"abc").unwrap();
        db.query("INSERT INTO asset(sha256,byte_count,media_type,relative_path,created_at) VALUES (?,3,'image/png',?,'2026-01-01')", &[ASSET.into(),relative.into()]).unwrap();
        db.query(
            "INSERT INTO document_asset VALUES ('dv',?,'image','figure.png')",
            &[ASSET.into()],
        )
        .unwrap();
        fs::write(root.join("assets/flat.png"), b"fixture").unwrap();
        fs::write(root.join("scene.json"), r#"{"loaded":1}"#).unwrap();
        let plugin = root.join("plugins/demo-widget");
        fs::create_dir_all(plugin.join("web")).unwrap();
        fs::write(plugin.join("manifest.json"),r#"{"schemaVersion":2,"id":"demo-widget","name":"Demo widget","widget":{"entry":"web/index.html","allowFileBridge":true,"sidebar":{"supported":true},"inline":{"supported":true}}}"#).unwrap();
        fs::write(
            plugin.join("web/index.html"),
            r#"<!doctype html><script type="module" src="./app.js"></script>"#,
        )
        .unwrap();
        fs::write(
            plugin.join("web/app.js"),
            "window.LivingAtlasWidget.ready();",
        )
        .unwrap();
        fixture
    }
    fn db(&self) -> Connection {
        Connection::open(&self.0.join("workspace.sqlite"), false).unwrap()
    }
    fn store(&self) -> Store {
        Store::open(&self.0).unwrap()
    }
    fn cli(&self, args: &[&str]) -> std::process::Output {
        Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
            .args(args)
            .arg("--workspace")
            .arg(&self.0)
            .output()
            .unwrap()
    }
}

fn parse(data: &[u8]) -> Json {
    Json::parse(std::str::from_utf8(data).unwrap()).unwrap()
}

#[test]
fn mac_schema_scene_and_cli_round_trip() {
    let f = Fixture::new();
    let store = f.store();
    let info = f.cli(&["info"]);
    assert!(
        info.status.success(),
        "{}",
        String::from_utf8_lossy(&info.stderr)
    );
    let info = parse(&info.stdout);
    for (field, value) in [
        ("schema_version", 1),
        ("boards", 2),
        ("regions", 3),
        ("cards", 4),
        ("unresolved_marks", 1),
        ("sketch_annotations", 1),
    ] {
        assert_eq!(info[field].i64(), Some(value), "{field}");
    }
    let scene = store.scene(None).unwrap();
    assert_eq!(scene["canvas"]["id"].text(), "atlas");
    assert_eq!(scene["regions"].array()[0]["title"].text(), "Renamed group");
    let card = &scene["cards"].array()[0];
    assert_eq!(card["saved_markdown"].text(), MARKDOWN);
    assert!(card["display_markdown"].text().contains("| 完整描述 |"));
    assert!(!card["display_markdown"].text().contains("atlas-widget"));
    assert_eq!(card["widget"]["params"]["room"].text(), "one");
    assert_eq!(card["reader_state"]["role"].text(), "module");
    assert_eq!(scene["edges"].array().len(), 2);
    assert_eq!(scene["edges"].array()[0]["to"].text(), "card2");
    assert_eq!(scene["edges"].array()[1]["kind"].text(), "parent");
    assert_eq!(scene["sketches"].array().len(), 2);
    assert_eq!(store.asset(&format!("{ASSET}.png")).unwrap().bytes, b"abc");
    assert_eq!(store.asset("flat.png").unwrap().bytes, b"fixture");
    assert!(store.asset("../workspace.sqlite").is_err());
    let second = store.scene(Some("second")).unwrap();
    assert!(second["sketches"].array().is_empty());
    assert_eq!(
        second["cards"].array()[0]["markdown"].text(),
        "Unsaved reference"
    );
    assert_eq!(
        second["cards"].array()[1]["image_refs"]["alias.png"].text(),
        ASSET
    );
    assert_eq!(second["canvas"]["camera"]["zoom"].f64(), Some(0.7));
    assert_eq!(
        store.thread("atlas", "THREAD-ID").unwrap()["messages"].array()[0]["text"].text(),
        "Saved question"
    );
    let marks = f.cli(&["marks", "--unresolved"]);
    assert!(marks.status.success());
    let marks = parse(&marks.stdout);
    assert_eq!(marks["marks"].array()[0]["board_id"].text(), "board1");
    assert_eq!(marks["marks"].array()[0]["target_excerpt"].text(), MARKDOWN);
    assert_eq!(marks["next_offset"], Json::Null);
    let note = &marks["sketch_annotations"].array()[0];
    assert_eq!(note["text"].text(), "重新校对");
    assert_eq!(note["ink"].text(), "red");
    assert_eq!(note["x"].i64(), Some(75));
    assert_eq!(note["y"].i64(), Some(105));
    assert_eq!(note["relation"].text(), "overlap");
    assert_eq!(note["target_card_id"].text(), "card1");
    let dest = f.0.join("specified.md");
    let result = f.cli(&["export-markdown", "--output", dest.to_str().unwrap()]);
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let markdown = fs::read_to_string(dest).unwrap();
    for expected in [
        MARKDOWN,
        "[砍项]",
        "请勿实现",
        "排除范围正文",
        "(75, 105)",
        "重新校对",
        "确认边界",
        "Unsaved reference",
        "18446744073709551615",
    ] {
        assert!(markdown.contains(expected), "{expected}");
    }
    for line in markdown.lines().filter(|l| l.starts_with("<!-- atlas:")) {
        let json = line
            .split_once(' ')
            .unwrap()
            .1
            .split_once(' ')
            .unwrap()
            .1
            .strip_suffix(" -->")
            .unwrap();
        Json::parse(json).unwrap();
    }
}

#[test]
fn mutations_preserve_swift_storage_and_undo_images() {
    let f = Fixture::new();
    let store = f.store();
    let result = store.set_status("card1", "已定稿", Some(1)).unwrap();
    let tags = result["tags"].array();
    assert_eq!(
        tags.iter()
            .map(|tag| tag["name"].text())
            .collect::<Vec<_>>(),
        ["已定稿", "核心"]
    );
    assert_eq!(
        store.set_status("card1", "已定稿", Some(1)).unwrap(),
        result
    );
    assert!(matches!(
        store.set_status("card1", "砍项", Some(1)),
        Err(Error::Conflict(_))
    ));
    store.set_status("card1", "砍项", Some(2)).unwrap();
    store.set_status("card1", "待定", Some(3)).unwrap();
    let add = store
        .add_mark(
            "region",
            "todo",
            "  refactor  ",
            &Json::object([("room", "one".into()), ("x", 93.5.into())]),
        )
        .unwrap();
    let id = add["id"].text();
    assert_eq!(add["note"].text(), "refactor");
    assert_eq!(add["anchor"]["x"].text(), "93.5");
    let done = store.resolve_mark(id, Some("  verified  ")).unwrap();
    assert_eq!(done["resolved"].as_bool(), Some(true));
    assert_eq!(done["resolution"].text(), "verified");
    assert!(done["resolved_at"].text().ends_with('Z'));
    assert_eq!(store.resolve_mark(id, None).unwrap(), done);
    assert_eq!(store.marks(None, true).unwrap()["total"].i64(), Some(1));
    let db = f.db();
    let row = db
        .one(
            "SELECT reader_state_json,layout_revision FROM placement WHERE id='card1'",
            &[],
        )
        .unwrap()
        .unwrap();
    assert_eq!(row["layout_revision"].i64(), Some(4));
    assert!(
        row["reader_state_json"]
            .text()
            .contains("18446744073709551615")
    );
    let meta = Json::parse(row["reader_state_json"].text()).unwrap();
    assert_eq!(meta["board_id"].text(), "board1");
    assert_eq!(meta["tags"].array()[1]["name"].text(), "核心");
    let raw = db
        .one(
            "SELECT value_json,revision FROM workspace_settings WHERE key=?",
            &[format!("view.board.review.{id}").into()],
        )
        .unwrap()
        .unwrap();
    assert_eq!(raw["revision"].i64(), Some(2));
    assert_eq!(Json::parse(raw["value_json"].text()).unwrap(), done);
    let history = db
        .one(
            "SELECT value_json FROM workspace_settings WHERE key='map.history'",
            &[],
        )
        .unwrap()
        .unwrap();
    assert_eq!(
        Json::parse(history["value_json"].text()).unwrap()["applied"]
            .array()
            .len(),
        5
    );
    let operations = db
        .query("SELECT * FROM change_operation ORDER BY rowid", &[])
        .unwrap();
    assert_eq!(operations.len(), 5);
    assert_eq!(operations[0]["target_kind"].text(), "placement");
    assert_eq!(operations[4]["target_kind"].text(), "workspace_settings");
    assert_eq!(operations[4]["expected_revision"].i64(), Some(1));
    assert!(
        db.query("PRAGMA foreign_key_check", &[])
            .unwrap()
            .is_empty()
    );
    assert_eq!(
        db.one("PRAGMA integrity_check", &[]).unwrap().unwrap()["integrity_check"].text(),
        "ok"
    );
    db.batch("UPDATE schema_meta SET schema_version=2").unwrap();
    assert!(matches!(Store::open(&f.0), Err(Error::Invalid(_))));
}

#[test]
fn preview_routes_and_unmodified_mac_widget_contract() {
    let f = Fixture::new();
    let store = f.store();
    let api = App::new(store.clone(), Plugins::new(f.0.join("plugins")));
    assert_eq!(
        api.api("GET", "/api/plugins", &Json::Null).unwrap().status,
        200
    );
    let html = api
        .api(
            "GET",
            "/api/plugins/demo-widget/files/web/index.html",
            &Json::Null,
        )
        .unwrap();
    let html = String::from_utf8(html.bytes).unwrap();
    assert!(html.starts_with("<!doctype html><script>"));
    assert!(html.find("LivingAtlasWidget").unwrap() < html.find("type=\"module\"").unwrap());
    assert!(
        api.api(
            "GET",
            "/api/plugins/demo-widget/files/%2e%2e/scene.json",
            &Json::Null
        )
        .is_err()
    );
    assert!(
        api.api("GET", "/api/assets/%2e%2e%2fworkspace.sqlite", &Json::Null)
            .is_err()
    );
    let mut binding = String::new();
    let call = |kind: &str, mut fields: Json, binding: &str| {
        fields.set("type", kind).unwrap();
        fields.set("protocol", "atlas-widget-v1").unwrap();
        let input = Json::object([
            ("cardId", "card1".into()),
            ("presentation", "workspace".into()),
            ("binding", binding.into()),
            ("message", fields),
        ]);
        api.api("POST", "/api/plugins/demo-widget/message", &input)
            .map(|r| parse(&r.bytes))
    };
    let ready = call("ready", Json::object([]), &binding).unwrap();
    binding = ready["_atlasBinding"].text().into();
    assert_eq!(ready["file"]["content"].text(), r#"{"loaded":1}"#);
    assert_eq!(ready["params"]["mode"].text(), "edit");
    assert_eq!(ready["hostTheme"]["canvasBg"].text(), "#F7F3E8");
    assert_eq!(ready["marks"].array()[0]["text"].text(), "确认边界");
    let marked = call(
        "createMark",
        Json::object([
            ("kind", "risk".into()),
            ("text", "test mark".into()),
            (
                "anchor",
                Json::object([("room", "one".into()), ("x", 92_i64.into())]),
            ),
        ]),
        &binding,
    )
    .unwrap();
    assert_eq!(marked["mark"]["anchor"]["x"].text(), "92");
    let id = marked["mark"]["id"].text();
    assert_eq!(
        call(
            "resolveMark",
            Json::object([("markId", id.into())]),
            &binding
        )
        .unwrap()["ok"]
            .as_bool(),
        Some(true)
    );
    assert_eq!(
        call(
            "focusTarget",
            Json::object([("match", Json::object([("room", "one".into())]))]),
            &binding
        )
        .unwrap()["cardId"]
            .text(),
        "card1"
    );
    let post = call(
        "save",
        Json::object([
            ("content", Json::object([("saved", true.into())])),
            ("thumbnailDataUrl", PNG.into()),
            (
                "params",
                Json::object([("room", "two".into()), ("mode", "play".into())]),
            ),
        ]),
        &binding,
    )
    .unwrap();
    assert_eq!(post["ok"].as_bool(), Some(true));
    assert_eq!(
        fs::read_to_string(f.0.join("scene.json")).unwrap(),
        r#"{"saved":true}"#
    );
    let scene = store.scene(None).unwrap();
    let card = &scene["cards"].array()[0];
    assert_eq!(card["widget"]["params"]["room"].text(), "two");
    assert_eq!(card["widget"]["params"]["mode"].text(), "play");
    let asset = card["reader_state"]["image_asset"].text();
    assert!(
        f.0.join(format!("assets/{}/{asset}", &asset[..2]))
            .is_file()
    );
    assert!(store.asset(asset).unwrap().bytes.starts_with(b"\x89PNG"));
    assert_eq!(
        f.db()
            .one(
                "SELECT count(*) AS total FROM content_version WHERE node_id='n1'",
                &[]
            )
            .unwrap()
            .unwrap()["total"]
            .i64(),
        Some(2)
    );
    assert!(
        call(
            "save",
            Json::object([("params", Json::object([("room", "spoof".into())]))]),
            "stale"
        )
        .is_err()
    );
}

#[test]
fn sqlite_transaction_rolls_back_and_open_never_creates() {
    let f = Fixture::new();
    let db = f.db();
    let outcome: atlas_core::Result<()> = db.transaction(true, |db| {
        db.batch("UPDATE workspace SET title='discard this'")?;
        Err(Error::Invalid("abort".into()))
    });
    assert!(outcome.is_err());
    assert_eq!(
        f.store().info().unwrap()["workspace"]["title"].text(),
        "Studio"
    );
    let file = Path::new(&f.0).join("absent.sqlite");
    assert!(Connection::open(&file, false).is_err());
    assert!(!file.exists());
}

#[test]
fn card_move_and_sticky_creation_round_trip_through_schema_v1() {
    let f = Fixture::new();
    let store = f.store();
    let moved = store.move_card("card1", -42.125, 200.75).unwrap();
    assert_eq!(moved["layout_revision"].i64(), Some(2));
    assert_eq!(
        moved["reader_state"]["layout_pin_only"].as_bool(),
        Some(true)
    );
    assert!(matches!(
        store.move_card_checked("card1", 40.0, 50.0, Some(1)),
        Err(Error::Conflict(_))
    ));
    assert!(matches!(
        store.move_card("reader", 0.0, 0.0),
        Err(Error::Missing(_))
    ));
    assert!(matches!(
        store.move_card("card1", f64::NAN, 0.0),
        Err(Error::Invalid(_))
    ));
    assert_eq!(store.move_card("card1", -42.125, 200.75).unwrap(), moved);
    let sticky = store
        .create_sticky_note("second", "  新便利贴  ", "abc", -910.5, 543.25)
        .unwrap();
    let reopened = f.store();
    assert_eq!(reopened.info().unwrap()["schema_version"].i64(), Some(1));
    assert!(
        reopened.scene(Some("atlas")).unwrap()["cards"]
            .array()
            .contains(&moved)
    );
    assert!(
        reopened.scene(Some("second")).unwrap()["cards"]
            .array()
            .contains(&sticky)
    );
    assert_eq!(sticky["title"].text(), "新便利贴");
    assert_eq!(sticky["saved_markdown"].text(), "abc");
    assert_eq!(sticky["x"].f64(), Some(-910.5));
    assert_eq!(sticky["y"].f64(), Some(543.25));
    assert_eq!(sticky["reader_state"]["presentation"].text(), "sticky_note");
    assert_eq!(sticky["reader_state"]["role"].text(), "note");
    assert_eq!(
        sticky["reader_state"]["pinned_by_user"].as_bool(),
        Some(true)
    );

    let db = f.db();
    let content = &sticky["content_id"];
    let row = db.one("SELECT n.kind,n.content_revision,v.* FROM content_node n JOIN content_version v ON n.current_version_id=v.id WHERE n.id=?", std::slice::from_ref(content))
        .unwrap().unwrap();
    assert_eq!(row["kind"].text(), "idea");
    assert_eq!(row["content_revision"].i64(), Some(2));
    assert_eq!(row["ordinal"].i64(), Some(1));
    assert_eq!(row["plain_text"].text(), "abc");
    assert_eq!(row["body_sha256"].text(), ASSET);
    assert_eq!(row["actor_kind"].text(), "user");
    let outbox = db.one("SELECT version_id FROM index_outbox WHERE entity_kind='content' AND operation='upsert' AND entity_id=?", std::slice::from_ref(content))
        .unwrap().unwrap();
    assert_eq!(outbox["version_id"], sticky["version_id"]);

    let operations = db
        .query("SELECT * FROM change_operation ORDER BY rowid", &[])
        .unwrap();
    assert_eq!(operations.len(), 3);
    assert_eq!(operations[0]["operation_type"].text(), "canvas_region_edit");
    assert_eq!(operations[0]["expected_revision"].i64(), Some(1));
    assert_eq!(
        parse(operations[0]["before_json"].text().as_bytes())["x"].f64(),
        Some(70.0)
    );
    assert_eq!(
        parse(operations[0]["after_json"].text().as_bytes())["x"].f64(),
        Some(-42.125)
    );
    assert_eq!(operations[1]["batch_id"], operations[2]["batch_id"]);
    assert_eq!(operations[1]["target_kind"].text(), "content_node");
    assert!(
        parse(operations[1]["before_json"].text().as_bytes())["deleted_at"]
            .as_str()
            .is_some()
    );
    assert_eq!(operations[2]["before_json"], Json::Null);
    let placement_after = parse(operations[2]["after_json"].text().as_bytes());
    assert_eq!(placement_after["content_id"], sticky["content_id"]);
    assert_eq!(placement_after["view_id"].text(), "second");
    let history = db
        .one(
            "SELECT value_json FROM workspace_settings WHERE key='canvas.second.map.history'",
            &[],
        )
        .unwrap()
        .unwrap();
    assert_eq!(
        parse(history["value_json"].text().as_bytes())["applied"].array(),
        [operations[2]["batch_id"].clone()]
    );
    assert!(
        db.query("PRAGMA foreign_key_check", &[])
            .unwrap()
            .is_empty()
    );

    db.batch("CREATE TRIGGER reject_audit BEFORE INSERT ON change_operation BEGIN SELECT RAISE(ABORT,'reject audit'); END;").unwrap();
    assert!(
        store
            .create_sticky_note("second", "Should roll back", "", 40.0, 50.0)
            .is_err()
    );
    assert!(store.move_card("card1", 40.0, 50.0).is_err());
    assert!(
        db.one(
            "SELECT id FROM content_node WHERE title='Should roll back'",
            &[]
        )
        .unwrap()
        .is_none()
    );
    assert!(
        store.scene(Some("atlas")).unwrap()["cards"]
            .array()
            .contains(&moved)
    );
}

#[test]
fn meeting_action_brief_keeps_each_action_and_omits_finished_material() {
    let f = Fixture::new();
    let store = f.store();
    let db = f.db();
    let mut ids = Vec::new();
    for (i, title) in [
        "Risk-only card",
        "Open-review card",
        "Sticker-only card",
        "Resolved-review card",
        "Ordinary card",
    ]
    .into_iter()
    .enumerate()
    {
        let id = store
            .create_sticky_note("atlas", title, "Note body", 3000.0 + 1200.0 * i as f64, 0.0)
            .unwrap()["id"]
            .clone();
        ids.push(id);
    }
    db.query("UPDATE placement SET reader_state_json=json_set(reader_state_json,'$.tags',json('[{\"name\":\"风险\",\"color\":\"terracotta\"}]')) WHERE id=?", &ids[..1]).unwrap();
    db.query(
        "UPDATE placement SET parent_region_id='region' WHERE id=?",
        &ids[1..2],
    )
    .unwrap();
    db.batch("INSERT INTO region(id,view_id,x,y,width,height) VALUES ('quiet-zone','atlas',9600,10,680,300);
        INSERT INTO workspace_settings VALUES ('region.title.quiet-zone','\"Excluded group\"',1,'x');
        UPDATE workspace_settings SET value_json=json_insert(value_json,'$[#]',json(
          '{\"id\":\"sticker\",\"kind\":\"text\",\"points\":[{\"x\":5410,\"y\":10}],\"fontSize\":17,\"text\":\"Verify packaging\"}'))
          WHERE key='canvas.sketches.v1';").unwrap();
    db.query(
        "UPDATE placement SET parent_region_id='quiet-zone' WHERE id=?",
        &ids[3..4],
    )
    .unwrap();
    store.set_status("card1", "待定", None).unwrap();
    store
        .add_mark(ids[1].text(), "todo", "Open review text", &Json::Null)
        .unwrap();
    let mark = store
        .add_mark(ids[3].text(), "todo", "Done review text", &Json::Null)
        .unwrap();
    store.resolve_mark(mark["id"].text(), Some("Done")).unwrap();
    let output = f.cli(&["export", "--action-items-only"]);
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let brief = String::from_utf8(output.stdout).unwrap();
    for expected in [
        "# 会议行动清单",
        "[待定]",
        "[风险]",
        "[砍项]",
        "Risk-only card",
        "Open-review card",
        "Sticker-only card",
        "Open review text",
        "Verify packaging",
        "Renamed group",
        "未解决批注",
    ] {
        assert!(brief.contains(expected), "missing {expected}");
    }
    for omitted in [
        "Resolved-review card",
        "Done review text",
        "Excluded group",
        "Ordinary card",
        "Unsaved reference",
        "Shared rationale",
    ] {
        assert!(!brief.contains(omitted), "unexpected {omitted}");
    }
    let app = App::new(store, Plugins::new(f.0.join("plugins")));
    let reply = app
        .api("GET", "/api/export?action_items_only=1", &Json::Null)
        .unwrap();
    assert_eq!(reply.mime, "text/markdown; charset=utf-8");
    assert_eq!(reply.bytes, brief.as_bytes());
    let full = app.api("GET", "/api/export", &Json::Null).unwrap();
    assert!(
        String::from_utf8(full.bytes)
            .unwrap()
            .contains("Done review text")
    );
}

// The same keys emitted by Foundation's default JSONEncoder for the native summary,
// display message and synthesized Codable cases in PupuItem.
fn mac_pupu_record(id: &str) -> Json {
    Json::parse(&format!(r#"{{
    "summary":{{"id":"{id}","title":"Saved question","updatedAt":818467200.25,"messageCount":2}},
    "messages":[
      {{"id":"66EF565A-4E2F-4E24-8027-F836CDDA8E15","createdAt":818467198,"user":true,"text":"Saved question","modelTurn":false,"sources":[],"applied":false,"appliedCount":0,"localExport":false,"preparing":false,"steps":[],"usage":[]}},
      {{"id":"9A6FA15B-580A-4EB3-9E4B-C07694F7D9D0","createdAt":818467200.25,"user":false,"text":"Saved answer","modelTurn":true,"sources":[],"applied":false,"appliedCount":0,"localExport":false,"preparing":false,"steps":[],"usage":[]}}
    ],
    "conversation":{{"native":true,"history":[{{"user":{{"_0":"Saved question"}}}},{{"assistant":{{"_0":"Saved answer","_1":[],"reasoning":""}}}}]}}
    }}"#)).unwrap()
}

#[test]
fn pupu_index_payload_and_eviction_match_macos_settings() {
    let f = Fixture::new();
    let store = f.store();
    let app = App::new(store.clone(), Plugins::new(f.0.join("plugins")));
    let db = f.db();
    let key = "view.pupu.threads.v1.second";
    let original_id = "81422BC0-6569-4A6E-8834-318D6C01B9A3";
    let original = mac_pupu_record(original_id);
    db.query(
        "INSERT INTO workspace_settings VALUES (?, ?, 1, 'x'), (?, ?, 1, 'x')",
        &[
            key.into(),
            Json::Array(vec![original["summary"].clone()])
                .encode()
                .into(),
            format!("{key}.{original_id}").into(),
            original.encode().into(),
        ],
    )
    .unwrap();
    assert_eq!(store.thread("second", original_id).unwrap(), original);
    let first = mac_pupu_record("77777777-7777-4777-8777-777777777777");
    let payload = Json::object([("canvas_id", "second".into()), ("thread", first.clone())]);
    let saved = app.api("POST", "/api/thread", &payload).unwrap();
    assert_eq!(
        parse(&saved.bytes).array(),
        [first["summary"].clone(), original["summary"].clone()]
    );
    assert_eq!(
        f.store()
            .thread("second", first["summary"]["id"].text())
            .unwrap(),
        first
    );
    let mut changed = first.clone();
    let mut summary = first["summary"].clone();
    summary.set("updatedAt", 818467201.0).unwrap();
    changed.set("summary", summary).unwrap();
    store
        .save_pupu_thread_checked("second", &changed, Some(818467200.25))
        .unwrap();
    assert!(matches!(
        store.save_pupu_thread_checked("second", &first, Some(818467200.25)),
        Err(Error::Conflict(_))
    ));
    assert!(store.save_pupu_thread("second", &Json::Null).is_err());
    for n in 0..29 {
        store
            .save_pupu_thread(
                "second",
                &mac_pupu_record(&format!("00000000-0000-4000-8000-{n:012X}")),
            )
            .unwrap();
    }
    let index = db
        .one(
            "SELECT value_json FROM workspace_settings WHERE key=?",
            &[key.into()],
        )
        .unwrap()
        .unwrap();
    let index = parse(index["value_json"].text().as_bytes());
    assert_eq!(index.array().len(), 30);
    assert_eq!(index.array()[29], changed["summary"]);
    assert!(
        db.one(
            "SELECT key FROM workspace_settings WHERE key=?",
            &[format!("{key}.{original_id}").into()]
        )
        .unwrap()
        .is_none()
    );
    let id = first["summary"]["id"].text();
    let deleted = app
        .api(
            "DELETE",
            "/api/thread",
            &Json::object([("canvas_id", "second".into()), ("id", id.into())]),
        )
        .unwrap();
    assert_eq!(parse(&deleted.bytes).array().len(), 29);
    assert!(matches!(store.thread("second", id), Err(Error::Missing(_))));
    assert!(
        db.one(
            "SELECT key FROM workspace_settings WHERE key=?",
            &[format!("{key}.{id}").into()]
        )
        .unwrap()
        .is_none()
    );
    assert_eq!(
        store.thread("atlas", "THREAD-ID").unwrap()["messages"]
            .array()
            .len(),
        1
    );

    db.batch("INSERT INTO workspace_settings VALUES ('board.tour.v1.second','{\"stops\":[{\"regionID\":\"other\"}]}',1,'x');").unwrap();
    assert_eq!(
        store.scene(Some("second")).unwrap()["tour"]["stops"].array()[0]["regionID"].text(),
        "other"
    );
}

fn completed(output: std::process::Output) -> Json {
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    parse(&output.stdout)
}

fn no_overlaps(items: &[Json], width: &str, height: &str) {
    for (i, a) in items.iter().enumerate() {
        for b in &items[..i] {
            let value = |item: &Json, key: &str| item[key].f64().unwrap();
            let (ax, ay, bx, by) = (value(a, "x"), value(a, "y"), value(b, "x"), value(b, "y"));
            assert!(
                ax + value(a, width) <= bx
                    || bx + value(b, width) <= ax
                    || ay + value(a, height) <= by
                    || by + value(b, height) <= ay,
                "{} overlaps {}",
                a["title"].text(),
                b["title"].text()
            );
        }
    }
}

#[test]
fn markdown_board_cli_preserves_protected_cards_prunes_empty_ancestors_and_rolls_back() {
    use std::io::Write;
    use std::process::Stdio;

    let f = Fixture::new();
    let db = f.db();
    assert_eq!(
        db.one("SELECT schema_version FROM schema_meta", &[])
            .unwrap()
            .unwrap()["schema_version"]
            .i64(),
        Some(1)
    );
    let source = f.0.join("board.md");
    let table = (1..=42)
        .map(|i| {
            format!(
                "| {i} | 风险 | 表格完整行 {i} — {} |\n",
                "完整说明 ".repeat(15)
            )
        })
        .collect::<String>();
    let core = format!(
        "# 讨论资料\n\n## 议程 <!-- atlas:key=agenda -->\n### 保留的卡片 [待定] #风险 <!-- atlas:keep -->\n源正文\n\n```atlas-widget\nplugin: atlas-meeting-timer\naction: open\n```\n\n| ID | 状态 | 描述 |\n| --- | --- | --- |\n{table}"
    );
    let obsolete = "\n## 废弃区域 <!-- atlas:obsolete -->\n### 孤立父标题 <!-- atlas:parent -->\n#### 已编辑后代 <!-- atlas:desc -->\n待撤除\n\n## 仍有批注 <!-- atlas:reviewed -->\n- 待说明 <!-- atlas:reviewed-card -->\n";
    fs::write(&source, format!("{core}{obsolete}")).unwrap();
    let path = source.to_str().unwrap();
    let create = ["board", "create", "--title", "会议讨论", "--markdown", path];
    assert_eq!(completed(f.cli(&create))["status"].text(), "preview");
    assert!(db.one("SELECT 1 FROM change_batch", &[]).unwrap().is_none());
    let created = completed(f.cli(&[&create[..], &["--apply"]].concat()));
    let (board, canvas) = (created["board_id"].text(), created["canvas_id"].text());
    let store = f.store();
    let scene = store.scene(Some(canvas)).unwrap();
    let for_key = |key: &str| {
        scene["cards"]
            .array()
            .iter()
            .find(|c| c["reader_state"]["source_key"].text() == key)
            .unwrap()
    };
    let keep = for_key("id/keep");
    assert_eq!(keep["widget"]["plugin_id"].text(), "atlas-meeting-timer");
    assert_eq!(keep["reader_state"]["anchor"]["line"].i64(), Some(3));
    assert!(
        db.one(
            "SELECT 1 FROM node_origin WHERE content_version_id=?",
            &[keep["version_id"].clone()]
        )
        .unwrap()
        .is_some()
    );
    let table_card = scene["cards"]
        .array()
        .iter()
        .find(|c| c["reader_state"]["role"].text() == "table")
        .unwrap();
    assert!(table_card["display_height"].f64().unwrap() > 42.0 * 24.0);
    assert!(table_card["markdown"].text().contains("表格完整行 42"));
    no_overlaps(scene["cards"].array(), "display_width", "display_height");
    no_overlaps(scene["regions"].array(), "width", "height");

    // A native/manual edit uses immutable versions and pinned_by_user on the placement.
    let keep_id = keep["id"].text();
    let position = keep["y"].f64().unwrap() + 5.0;
    store
        .move_card(keep_id, keep["x"].f64().unwrap(), position)
        .unwrap();
    db.query("UPDATE placement SET reader_state_json=json_remove(reader_state_json,'$.layout_pin_only') WHERE id=?", &[keep_id.into()]).unwrap();
    db.query("INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at,supersedes_version_id)
        VALUES('manual',?,2,'手改正文','手改正文',printf('%064d',0),'user','user','2026-01-02',?)", &[keep["content_id"].clone(),keep["version_id"].clone()]).unwrap();
    db.query("UPDATE content_node SET current_version_id='manual',content_revision=content_revision+1 WHERE id=?", &[keep["content_id"].clone()]).unwrap();
    let desc = for_key("id/desc");
    let parent = for_key("id/parent");
    store
        .move_card(
            desc["id"].text(),
            desc["x"].f64().unwrap(),
            desc["y"].f64().unwrap() + 5.0,
        )
        .unwrap();
    let marked = for_key("id/reviewed-card");
    store
        .add_mark(marked["id"].text(), "question", "未解决的批注", &Json::Null)
        .unwrap();

    let changed = core
        .replace("[待定] #风险", "[待定] #风险 #已定稿 #核心")
        .replace("源正文", "修改后的源正文");
    let mut child = Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
        .args([
            "board",
            "sync",
            "--board",
            board,
            "--markdown",
            "-",
            "--workspace",
        ])
        .arg(&f.0)
        .arg("--apply")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(changed.as_bytes())
        .unwrap();
    let synced = completed(child.wait_with_output().unwrap());
    assert_eq!(synced["status"].text(), "applied");
    let before = store.scene(Some(canvas)).unwrap();
    let updated = before["cards"]
        .array()
        .iter()
        .find(|c| c["id"].text() == keep_id)
        .unwrap();
    assert_eq!(updated["y"].f64(), Some(position));
    assert_eq!(updated["markdown"].text(), "手改正文");
    assert_eq!(
        updated["tags"]
            .array()
            .iter()
            .map(|tag| tag["name"].text())
            .collect::<Vec<_>>(),
        ["已定稿", "风险", "核心"]
    );
    assert!(
        before["cards"]
            .array()
            .iter()
            .any(|card| card["id"] == parent["id"])
    );
    assert_eq!(before["regions"].array().len(), 3);
    no_overlaps(before["cards"].array(), "display_width", "display_height");
    no_overlaps(before["regions"].array(), "width", "height");

    fs::write(&source, &changed).unwrap();
    let unchanged = completed(f.cli(&[
        "board",
        "sync",
        "--board",
        board,
        "--markdown",
        path,
        "--apply",
    ]));
    assert_eq!(unchanged["status"].text(), "unchanged");
    let prune = completed(f.cli(&[
        "board",
        "sync",
        "--board",
        board,
        "--markdown",
        path,
        "--prune-protected",
        "--apply",
    ]));
    let pruned = store.scene(Some(canvas)).unwrap();
    assert_eq!(pruned["regions"].array().len(), 2);
    assert!(
        !pruned["cards"]
            .array()
            .iter()
            .any(|card| card["id"] == parent["id"] || card["id"] == desc["id"])
    );
    assert!(
        pruned["cards"]
            .array()
            .iter()
            .any(|card| card["id"] == marked["id"])
    );
    assert_eq!(pruned["marks"].array().len(), 1);
    assert!(
        db.one(
            "SELECT count(*) AS count FROM change_operation WHERE batch_id=?",
            &[prune["batch_id"].clone()]
        )
        .unwrap()
        .unwrap()["count"]
            .i64()
            .unwrap()
            > 4
    );
    let rollback = completed(f.cli(&["batch", "rollback", "--batch", prune["batch_id"].text()]));
    assert_eq!(rollback["rollback_of_batch_id"], prune["batch_id"]);
    let after = store.scene(Some(canvas)).unwrap();
    for field in ["cards", "regions"] {
        let snapshot = |scene: &Json| {
            let mut rows = scene[field].array().to_vec();
            for row in &mut rows {
                for field in ["revision", "layout_revision", "content_revision"] {
                    row.fields_mut().unwrap().remove(field);
                }
            }
            rows.sort_by(|a, b| a["id"].text().cmp(b["id"].text()));
            rows
        };
        assert_eq!(snapshot(&before), snapshot(&after));
    }
    assert!(
        db.query("PRAGMA foreign_key_check", &[])
            .unwrap()
            .is_empty()
    );
    assert!(
        !f.cli(&["batch", "rollback", "--batch", prune["batch_id"].text()])
            .status
            .success()
    );
}

type ZipMember<'a> = (&'a str, &'a [u8], Option<&'a [u8]>);

fn zip_fixture(entries: &[ZipMember<'_>]) -> Vec<u8> {
    fn put16(out: &mut Vec<u8>, value: u16) {
        out.extend(value.to_le_bytes());
    }
    fn put32(out: &mut Vec<u8>, value: u32) {
        out.extend(value.to_le_bytes());
    }
    fn crc32(bytes: &[u8]) -> u32 {
        !bytes.iter().fold(!0u32, |crc, byte| {
            (0..8).fold(crc ^ u32::from(*byte), |crc, _| {
                (crc >> 1) ^ (if crc & 1 == 1 { 0xedb88320 } else { 0 })
            })
        })
    }
    let mut zip = Vec::new();
    let mut central = Vec::new();
    for &(name, body, deflated) in entries {
        let offset = zip.len() as u32;
        let encoded = deflated.unwrap_or(body);
        let method = if deflated.is_some() { 8 } else { 0 };
        zip.extend(b"PK\x03\x04");
        put16(&mut zip, 20);
        put16(&mut zip, 0);
        put16(&mut zip, method);
        put32(&mut zip, 0);
        put32(&mut zip, crc32(body));
        put32(&mut zip, encoded.len() as u32);
        put32(&mut zip, body.len() as u32);
        put16(&mut zip, name.len() as u16);
        put16(&mut zip, 0);
        zip.extend(name.as_bytes());
        zip.extend(encoded);
        central.extend(b"PK\x01\x02");
        put16(&mut central, 0x314);
        central.extend(&zip[offset as usize + 4..offset as usize + 30]);
        for _ in 0..3 {
            put16(&mut central, 0);
        }
        put32(
            &mut central,
            if name.ends_with('/') {
                0x41ed0010
            } else {
                0x81a40000
            },
        );
        put32(&mut central, offset);
        central.extend(name.as_bytes());
    }
    let offset = zip.len() as u32;
    zip.extend(&central);
    zip.extend(b"PK\x05\x06");
    put32(&mut zip, 0);
    put16(&mut zip, entries.len() as u16);
    put16(&mut zip, entries.len() as u16);
    put32(&mut zip, central.len() as u32);
    put32(&mut zip, offset);
    put16(&mut zip, 0);
    zip
}

#[test]
fn local_plugin_install_validates_manifest_zip_crc_hash_and_paths_atomically() {
    let f = Fixture::new();
    let registry = f.0.join("plugins");
    let folder = f.0.join("candidate");
    fs::create_dir(&folder).unwrap();
    let manifest = |id: &str| {
        format!(
            r#"{{"schemaVersion":2,"id":"{id}","name":"Fixture plugin","widget":{{"entry":"index.html","sidebar":{{"supported":true,"keepAlive":true}}}}}}"#
        )
    };
    fs::write(folder.join("manifest.json"), manifest("folder-widget")).unwrap();
    fs::write(folder.join("index.html"), "<p>Folder widget</p>").unwrap();
    let source = folder.to_str().unwrap();
    assert_eq!(
        completed(f.cli(&["widget", "install", "--source", source]))["id"].text(),
        "folder-widget"
    );

    let archive = f.0.join("plugin.zip");
    let archive_path = archive.to_str().unwrap();
    let compressed: Vec<_> = b"edccd10980300c45d15532812e501cc20d421a6c405321d1ae2f3a845feff77239e55c56bd4d07f1a65e99d82ba54a7313dea9aa5858f7a061d9a85ac8156f20efa9f1dd2cf9064b3d622af3b914983061c2840913264c983061fe623e".chunks_exact(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(),16).unwrap()).collect();
    let html =
        "<p>Review agenda and technical decisions with discussion notes and action items.</p>"
            .repeat(36);
    let package = manifest("archive-widget");
    let zip = zip_fixture(&[
        ("bundle/", b"", None),
        ("__MACOSX/", b"", None),
        ("bundle/manifest.json", package.as_bytes(), None),
        ("bundle/index.html", html.as_bytes(), Some(&compressed)),
    ]);
    fs::write(&archive, &zip).unwrap();
    assert!(
        !f.cli(&[
            "widget",
            "install",
            "--source",
            archive_path,
            "--sha256",
            &"0".repeat(64)
        ])
        .status
        .success()
    );
    assert!(!registry.join("archive-widget").exists());
    completed(f.cli(&["widget", "install", "--source", archive_path]));
    assert_eq!(
        fs::read_to_string(registry.join("archive-widget/index.html")).unwrap(),
        html
    );
    assert!(
        !f.cli(&["widget", "install", "--source", archive_path])
            .status
            .success()
    );
    assert!(
        completed(f.cli(&["widget", "doctor"]))["ok"]
            .as_bool()
            .unwrap()
    );

    let package = manifest("rejected-widget");
    for malicious in [
        "../escaped.html",
        "bundle/../escaped.html",
        "bundle/CON.txt",
        "bundle/C:/escaped.html",
    ] {
        fs::write(
            &archive,
            zip_fixture(&[
                ("bundle/manifest.json", package.as_bytes(), None),
                ("bundle/index.html", b"safe", None),
                (malicious, b"unsafe", None),
            ]),
        )
        .unwrap();
        assert!(
            !f.cli(&["widget", "install", "--source", archive_path])
                .status
                .success(),
            "{malicious}"
        );
        assert!(!registry.join("rejected-widget").exists());
        assert!(!f.0.join("escaped.html").exists());
        assert!(
            !fs::read_dir(&f.0)
                .unwrap()
                .map(|item| item.unwrap())
                .any(|e| e.file_name().to_string_lossy().starts_with(".install-"))
        );
    }
    let mut damaged = zip_fixture(&[
        ("manifest.json", package.as_bytes(), None),
        ("index.html", b"correct bytes", None),
    ]);
    let pos = damaged
        .windows(13)
        .position(|w| w == b"correct bytes")
        .unwrap();
    damaged[pos] = b'C';
    fs::write(&archive, &damaged).unwrap();
    assert!(
        !f.cli(&["widget", "install", "--source", archive_path])
            .status
            .success()
    );
    assert!(!registry.join("rejected-widget").exists());

    let installed = registry.join("folder-widget");
    fs::write(
        installed.join("manifest.json"),
        manifest("folder-widget").replace("\"keepAlive\":true", "\"keepAlive\":\"yes\""),
    )
    .unwrap();
    let report = f.cli(&["widget", "doctor"]);
    assert!(!report.status.success());
    assert!(String::from_utf8_lossy(&report.stdout).contains("widget.sidebar"));
    fs::write(
        installed.join("manifest.json"),
        manifest("folder-widget").replace("index.html", "../index.html"),
    )
    .unwrap();
    assert!(!f.cli(&["widget", "doctor"]).status.success());
    #[cfg(unix)]
    {
        fs::write(installed.join("manifest.json"), manifest("folder-widget")).unwrap();
        fs::remove_file(installed.join("index.html")).unwrap();
        std::os::unix::fs::symlink(folder.join("index.html"), installed.join("index.html"))
            .unwrap();
        assert!(!f.cli(&["widget", "doctor"]).status.success());
        assert!(
            Plugins::new(&registry)
                .file("folder-widget", "index.html")
                .is_err()
        );
        std::os::unix::fs::symlink(folder.join("index.html"), folder.join("escaped-link")).unwrap();
        fs::write(folder.join("manifest.json"), manifest("rejected-widget")).unwrap();
        assert!(
            !f.cli(&["widget", "install", "--source", source])
                .status
                .success()
        );
        assert!(!registry.join("rejected-widget").exists());
    }
    let api = App::new(f.store(), Plugins::new(&registry));
    let listing = api.api("GET", "/api/plugins", &Json::Null).unwrap();
    let plugins = parse(&listing.bytes);
    assert!(
        plugins
            .array()
            .iter()
            .any(|p| p["id"].text() == "atlas-meeting-timer"
                && p["widget"]["sidebar"]["keepAlive"].as_bool() == Some(true))
    );
    let timer = api
        .api(
            "GET",
            "/api/plugins/atlas-meeting-timer/files/index.html",
            &Json::Null,
        )
        .unwrap();
    assert!(
        String::from_utf8(timer.bytes)
            .unwrap()
            .contains("LivingAtlasWidget")
    );
    let ready = api
        .api(
            "POST",
            "/api/plugins/atlas-meeting-timer/message",
            &Json::object([
                ("cardId", "".into()),
                ("presentation", "workspace".into()),
                (
                    "message",
                    Json::object([
                        ("protocol", "atlas-widget-v1".into()),
                        ("type", "ready".into()),
                    ]),
                ),
            ]),
        )
        .unwrap();
    assert_eq!(parse(&ready.bytes)["presentation"].text(), "workspace");
}

#[test]
fn offline_jump_anchors_and_pressure_ribbons_survive_export() {
    let fixture = Fixture::new();
    let store = fixture.store();
    let points = Json::parse(r#"[{"x":-10,"y":5,"p":0.1},{"x":50,"y":10,"p":0.9}]"#).unwrap();
    store
        .add_freehand_sketch(None, points.array(), "brass", 3.0)
        .unwrap();
    store.create_sticky_note("atlas","Agenda",
        "| Stop | Link |\n| --- | --- |\n| `a|[[card1]]` | [[renamed   GROUP|Overview]] |\n| 2 | [Next](#atlas:Card Two) |\n\n``[[card1]]``\n\n~~~\n[[card1]]\n~~~\n\n[[unclosed",0.0,0.0).unwrap();
    let html = store.export_html(None).unwrap();
    for expected in [
        r##"href="#atlas-region-region">↗ Overview</a></td>"##,
        r##"href="#atlas-card-card2">↗ Next</a></td>"##,
        r#"id="atlas-region-region""#,
        r#"id="atlas-card-card2""#,
        r#"<path class="freehand" fill="var(--accent)" d="M"#,
        "<code>[[card1]]</code>",
        "[[unclosed",
    ] {
        assert!(html.contains(expected), "{expected}");
    }
    assert!(!html.contains(r##"href="#atlas-card-card1""##));
    let path = html
        .split_once(r#"<path class="freehand""#)
        .unwrap()
        .1
        .split_once("/>")
        .unwrap()
        .0;
    assert_eq!(path.matches('Q').count(), 4);
}

#[test]
fn offline_html_cli_and_http_include_board_reviews_stickers_and_complete_content() {
    let f = Fixture::new();
    let db = f.db();
    let markdown = format!(
        "## Review\n\n**原样保留** *斜体* ~~旧版~~ [地址](https://example.invalid/)\n\n<script>window.no = true</script>\n\n| 指标 | 说明 |\n| --- | --- |\n{}",
        (1..=75)
            .map(|i| format!("| {i} | 检查项 {i} |\n"))
            .collect::<String>()
    );
    db.query("INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at)
        VALUES('v-html','n1',2,?,?,printf('%064d',0),'user','user','2026-01-02')",
        &[markdown.as_str().into(),markdown.as_str().into()]).unwrap();
    db.batch("UPDATE content_node SET current_version_id='v-html' WHERE id='n1'")
        .unwrap();
    let output = f.0.join("board.html");
    assert!(
        f.cli(&[
            "export",
            "--format",
            "html",
            "--output",
            output.to_str().unwrap()
        ])
        .status
        .success()
    );
    let html = fs::read_to_string(output).unwrap();
    for expected in [
        "<!doctype html>",
        "data-filter=\"pending\"",
        "data-filter=\"risk\"",
        "data-filter=\"final\"",
        "data-filter=\"core\"",
        "data-filter=\"cut\"",
        "opacity:0.22",
        "theme-toggle",
        "data-theme=\"dark\"",
        "review-marks",
        "确认边界",
        "sketch-stickers",
        "重新校对",
        "data-target=\"atlas-card-",
        "<strong>原样保留</strong>",
        "<em>斜体</em>",
        "<del>旧版</del>",
        "&lt;script&gt;",
        "检查项 75",
    ] {
        assert!(html.contains(expected), "{expected}");
    }
    assert_eq!(html.matches("<tr>").count(), 76);
    assert!(!html.contains("https://"));
    assert!(!html.contains("<script src="));
    assert!(!html.contains("<link rel="));
    assert!(!html.contains("<script>window.no"));
    let api = App::new(f.store(), Plugins::new(f.0.join("plugins")));
    let reply = api
        .api("GET", "/api/export?format=html&canvas=atlas", &Json::Null)
        .unwrap();
    assert_eq!(reply.mime, "text/html; charset=utf-8");
    assert!(
        reply
            .headers
            .iter()
            .any(|(name, _)| *name == "Content-Disposition")
    );
    assert_eq!(String::from_utf8(reply.bytes).unwrap(), html);
}

#[test]
fn protected_source_moves_keep_the_native_parent_and_unkeyed_status_changes_keep_identity() {
    let f = Fixture::new();
    let store = f.store();
    let initial = "## 第一组 <!-- atlas:key=first -->\n### 保留 <!-- atlas:key=retained -->\n旧素材\n\n## 第二组 <!-- atlas:key=second -->\n- [待定] 接口选择\n";
    let created = store.create_board("评审", initial, true).unwrap();
    let canvas = created["canvas_id"].text();
    let board = created["board_id"].text();
    let initial_scene = store.scene(Some(canvas)).unwrap();
    let lookup = |scene: &Json, title: &str| {
        scene["cards"]
            .array()
            .iter()
            .find(|c| c["title"].text() == title)
            .unwrap()
            .clone()
    };
    let retained = lookup(&initial_scene, "保留");
    let item = lookup(&initial_scene, "接口选择");
    store
        .move_card(
            retained["id"].text(),
            retained["x"].f64().unwrap(),
            retained["y"].f64().unwrap() + 3.0,
        )
        .unwrap();
    let changed = "## 第二组 <!-- atlas:key=second -->\n- [已确认] 接口选择\n### 保留 <!-- atlas:key=retained -->\n新来源\n- 后续发现\n";
    let sync = store.sync_board(board, changed, true, true).unwrap();
    let scene = store.scene(Some(canvas)).unwrap();
    let kept = lookup(&scene, "保留");
    assert_eq!(kept["markdown"], retained["markdown"]);
    assert_eq!(
        kept["reader_state"]["board_parent"],
        retained["reader_state"]["board_parent"]
    );
    let child = lookup(&scene, "后续发现");
    assert_eq!(child["reader_state"]["board_parent"], retained["id"]);
    assert_eq!(child["parent_region_id"], retained["parent_region_id"]);
    let updated = lookup(&scene, "接口选择");
    assert_eq!(updated["id"], item["id"]);
    assert_eq!(updated["tags"].array()[0]["name"].text(), "已定稿");
    no_overlaps(scene["cards"].array(), "display_width", "display_height");
    no_overlaps(scene["regions"].array(), "width", "height");
    store
        .add_mark(child["id"].text(), "question", "新批注", &Json::Null)
        .unwrap();
    assert!(matches!(
        store.rollback_batch(sync["batch_id"].text()),
        Err(Error::Conflict(_))
    ));
    assert_eq!(store.scene(Some(canvas)).unwrap()["cards"], scene["cards"]);
}

#[test]
fn mcp_stdio_round_trip_in_both_framings() {
    use std::io::{BufRead, BufReader, Read, Write};
    use std::process::Stdio;

    for framed in [false, true] {
        let fixture = Fixture::new();
        let schema_sql = || {
            fixture
                .db()
                .query(
                    "SELECT type,name,sql FROM sqlite_master ORDER BY type,name",
                    &[],
                )
                .unwrap()
        };
        let schema = schema_sql();
        let mut child = Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
            .arg("mcp")
            .arg("--workspace")
            .arg(&fixture.0)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let mut stdin = child.stdin.take().unwrap();
        let mut stdout = BufReader::new(child.stdout.take().unwrap());
        let mut send = |message: &str| {
            if framed {
                let length = message.len();
                write!(
                    stdin,
                    "Content-Type: application/json\r\nContent-Length: {length}\r\n\r\n{message}"
                )
                .unwrap();
            } else {
                writeln!(stdin, "{message}").unwrap();
            }
            stdin.flush().unwrap();
        };
        let mut receive = || {
            let mut line = String::new();
            assert!(stdout.read_line(&mut line).unwrap() > 0);
            let response = if framed {
                let len = line
                    .trim()
                    .strip_prefix("Content-Length: ")
                    .unwrap()
                    .parse::<usize>()
                    .unwrap();
                line.clear();
                assert_eq!(stdout.read_line(&mut line).unwrap(), 2);
                assert_eq!(line, "\r\n");
                let mut bytes = vec![0; len];
                stdout.read_exact(&mut bytes).unwrap();
                parse(&bytes)
            } else {
                parse(line.as_bytes())
            };
            assert_eq!(response["jsonrpc"].text(), "2.0");
            response
        };
        send(
            r#"{"jsonrpc":"2.0","id":"handshake","method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"integration-test","version":"1"}}}"#,
        );
        let init = receive();
        assert_eq!(init["id"].text(), "handshake");
        assert_eq!(init["result"]["protocolVersion"].text(), "2024-11-05");
        assert_eq!(
            init["result"]["capabilities"]["tools"]["listChanged"].as_bool(),
            Some(false)
        );
        send(r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#);
        send(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#);
        let list = receive();
        assert_eq!(list["id"].i64(), Some(2));
        let expected = [
            "get_workspace_info",
            "board_outline",
            "export_card_obsidian",
            "search_workspace",
            "list_card_links",
            "connect_cards",
            "list_board_templates",
            "create_board",
            "sync_board",
            "list_review_marks",
            "list_board_tags",
            "diagnose_board_health",
            "board_doctor",
            "add_review_mark",
            "resolve_review_mark",
            "board_diff",
            "diff_board_changes",
            "rollback_batch",
            "export_markdown",
            "export_board",
        ];
        assert_eq!(list["result"]["tools"].array().len(), expected.len());
        for name in expected {
            let tool = list["result"]["tools"]
                .array()
                .iter()
                .find(|tool| tool["name"].text() == name)
                .unwrap();
            assert_eq!(tool["inputSchema"]["type"].text(), "object");
            assert!(tool["inputSchema"]["properties"].fields().is_some());
            if name == "export_markdown" {
                let filter = &tool["inputSchema"]["properties"]["action_items_only"];
                assert_eq!(filter["type"].text(), "boolean");
                assert_eq!(filter["default"].as_bool(), Some(false));
                assert_eq!(tool["annotations"]["readOnlyHint"].as_bool(), Some(true));
            }
            if name == "board_outline" {
                let filter = &tool["inputSchema"]["properties"]["only_open_reviews"];
                assert_eq!(filter["type"].text(), "boolean");
                assert_eq!(filter["default"].as_bool(), Some(false));
            }
            if matches!(
                name,
                "board_doctor"
                    | "board_outline"
                    | "board_diff"
                    | "diff_board_changes"
                    | "search_workspace"
                    | "list_review_marks"
                    | "list_board_tags"
            ) {
                let format = &tool["inputSchema"]["properties"]["format"];
                assert_eq!(format["default"].text(), "json");
                assert_eq!(
                    format["enum"],
                    Json::parse(r#"["json","markdown"]"#).unwrap()
                );
                assert_eq!(tool["annotations"]["readOnlyHint"].as_bool(), Some(true));
            }
            if matches!(
                name,
                "search_workspace"
                    | "list_card_links"
                    | "connect_cards"
                    | "board_outline"
                    | "export_card_obsidian"
            ) {
                assert_eq!(
                    tool["annotations"]["readOnlyHint"].as_bool(),
                    Some(name != "connect_cards")
                );
            }
        }
        let mut call = |index: i64, name: &str, arguments: Json, is_error| {
            let request = Json::object([
                ("jsonrpc", "2.0".into()),
                ("id", index.into()),
                ("method", "tools/call".into()),
                (
                    "params",
                    Json::object([("name", name.into()), ("arguments", arguments)]),
                ),
            ]);
            send(&request.encode());
            let reply = receive();
            assert_eq!(reply["id"].i64(), Some(index));
            assert_eq!(reply["error"], Json::Null);
            let result = &reply["result"];
            assert_eq!(result["isError"].as_bool(), Some(is_error));
            let [content] = result["content"].array() else {
                panic!("{reply:?}")
            };
            assert_eq!(content["type"].text(), "text");
            let envelope = Json::parse(content["text"].text()).unwrap();
            assert_eq!(envelope["protocol_version"].i64(), Some(1));
            assert!(!envelope["request_id"].text().is_empty());
            if name == "board_outline" && !is_error {
                assert_eq!(result["structuredContent"], envelope["result"]);
            }
            envelope[if is_error { "error" } else { "result" }].clone()
        };
        let store = fixture.store();
        let sqlite = fixture.0.join("workspace.sqlite");
        let before = fs::read(&sqlite).unwrap();
        for (args, canvas, query) in [
            (Json::object([]), None, None),
            (
                Json::object([("board_id", "second".into())]),
                Some("second"),
                None,
            ),
            (
                Json::object([("board_id", "board1".into()), ("query", "draft".into())]),
                Some("atlas"),
                Some("draft"),
            ),
            (
                Json::object([("canvas_id", "second".into()), ("query", "Source".into())]),
                Some("second"),
                Some("Source"),
            ),
        ] {
            let expected = atlas_core::board_outline::board_outline(&store, canvas, query).unwrap();
            if query.is_some() {
                assert_eq!(expected["card_count"].i64(), Some(1));
            }
            assert_eq!(call(17, "board_outline", args, false), expected);
        }
        for (args, cli_args, cards) in [
            (
                r#"{"only_open_reviews":true}"#,
                vec!["--only-open-reviews"],
                1,
            ),
            (
                r#"{"board_id":"board1","query":"draft","only_open_reviews":true}"#,
                vec![
                    "--board",
                    "atlas",
                    "--query",
                    "draft",
                    "--only-open-reviews",
                ],
                1,
            ),
            (
                r#"{"canvas_id":"atlas","query":"Card Two","only_open_reviews":true}"#,
                vec!["--query", "Card Two", "--only-open-reviews"],
                0,
            ),
            (r#"{"only_open_reviews":false}"#, vec![], 2),
        ] {
            let outline = call(20, "board_outline", Json::parse(args).unwrap(), false);
            assert_eq!(outline["card_count"].i64(), Some(cards));
            let mut cli = vec!["outline"];
            cli.extend(cli_args);
            assert_eq!(outline, completed(fixture.cli(&cli)));
        }
        let note = atlas_core::export_single_card_obsidian(&store, "card1").unwrap();
        assert!(note.starts_with("---\nid: \"card1\"\n"));
        assert!(note.contains("[[Cards/"));
        assert!(note.contains("> [!warning]\n> 确认边界"));
        assert_eq!(
            call(
                18,
                "export_card_obsidian",
                Json::object([("card_id", "card1".into())]),
                false
            )
            .as_str(),
            Some(note.as_str())
        );
        for (args, code, message) in [
            (Json::object([]), "INVALID_ARGUMENT", "Missing card_id"),
            (
                Json::object([("card_id", "missing".into())]),
                "NOT_FOUND",
                "Card not found",
            ),
        ] {
            let error = call(19, "export_card_obsidian", args, true);
            assert_eq!(error["code"].text(), code);
            assert_eq!(error["message"].text(), message);
        }
        assert_eq!(fs::read(&sqlite).unwrap(), before);
        let tmpl = |apply: bool| {
            Json::object([
                ("title", "Sample meeting".into()),
                ("template", "meeting-review".into()),
                ("lang", "en".into()),
                ("apply", apply.into()),
            ])
        };
        let draft = call(3, "create_board", tmpl(false), false);
        assert_eq!(draft["status"].text(), "preview");
        assert_eq!(draft["batch_id"], Json::Null);
        assert_eq!(fixture.store().canvases().unwrap().len(), 2);
        let board = call(4, "create_board", tmpl(true), false);
        let sync = call(5, "sync_board", Json::object([
            ("board_id", board["board_id"].clone()), ("apply", true.into()),
            ("markdown", "## Agenda and materials <!-- atlas:key=agenda -->\n\n### [风险] Revised question <!-- atlas:key=question -->\n\nA second agenda.\n".into()),
        ]), false);
        let batch = || Json::object([("batch_id", sync["batch_id"].clone())]);
        let diff = call(6, "diff_board_changes", batch(), false);
        assert_eq!(diff["batch"]["id"], sync["batch_id"]);
        assert!(diff["modifiedCards"].array().iter().any(|item| {
            item["title"]["after"].text() == "Revised question"
                && item["statusTags"]["after"].array()[0]["name"].text() == "风险"
                && item["body"]["addedCount"].i64() == Some(1)
        }));
        let html = call(
            7,
            "export_board",
            Json::object([
                ("canvas_id", board["canvas_id"].clone()),
                ("format", "html".into()),
            ]),
            false,
        );
        assert!(html["content"].text().starts_with("<!doctype html>"));
        assert!(html["content"].text().contains("A second agenda."));
        let reverted = call(8, "rollback_batch", batch(), false);
        assert_eq!(reverted["rollback_of_batch_id"], sync["batch_id"]);
        assert_eq!(
            call(9, "rollback_batch", batch(), true)["code"].text(),
            "CONFLICT"
        );
        let marks = call(
            10,
            "list_review_marks",
            Json::object([("canvas_id", "atlas".into())]),
            false,
        );
        assert_eq!(
            marks["sketch_annotations"].array()[0]["id"].text(),
            "legacy"
        );
        let mark = call(
            11,
            "add_review_mark",
            Json::object([
                ("target_id", "card1".into()),
                ("kind", "question".into()),
                ("note", "Can this be reused?".into()),
            ]),
            false,
        );
        let resolved = call(
            12,
            "resolve_review_mark",
            Json::object([
                ("mark_id", mark["id"].clone()),
                ("resolution", "Use the current version.".into()),
            ]),
            false,
        );
        assert_eq!(resolved["resolved"].as_bool(), Some(true));
        let info = call(13, "get_workspace_info", Json::object([]), false);
        assert_eq!(info["schema_version"].i64(), Some(1));
        assert_eq!(info["canvases"].array().len(), 3);
        assert!(
            info["board_index"]
                .array()
                .iter()
                .any(|item| item["board_id"] == board["board_id"])
        );
        assert_eq!(
            call(14, "list_board_templates", Json::object([]), false)["templates"]
                .array()
                .len(),
            5
        );
        send("{");
        let malformed = receive();
        assert_eq!(malformed["id"], Json::Null);
        assert_eq!(malformed["error"]["code"].i64(), Some(-32700));
        send(
            r#"{"jsonrpc":"2.0","id":15,"method":"tools/call","params":{"name":"create_board","arguments":{"title":"Invalid","template":"system-design","markdown":"Both sources"}}}"#,
        );
        assert_eq!(receive()["error"]["code"].i64(), Some(-32602));
        send(
            r#"{"jsonrpc":"2.0","id":21,"method":"tools/call","params":{"name":"board_outline","arguments":{"only_open_reviews":"true"}}}"#,
        );
        assert_eq!(receive()["error"]["code"].i64(), Some(-32602));
        send(r#"{"jsonrpc":"2.0","id":16,"method":"ping"}"#);
        assert_eq!(receive()["result"], Json::object([]));
        drop(stdin);
        let mut extra = Vec::new();
        stdout.read_to_end(&mut extra).unwrap();
        let output = child.wait_with_output().unwrap();
        assert!(output.status.success(), "{:?}", output.stderr);
        assert!(extra.is_empty(), "unexpected stdout: {extra:?}");
        assert_eq!(schema_sql(), schema);
        assert_eq!(
            fixture
                .db()
                .one("SELECT schema_version FROM schema_meta", &[])
                .unwrap()
                .unwrap()["schema_version"]
                .i64(),
            Some(1)
        );
    }
}

#[test]
fn cli_history_reconstructs_patches_and_excludes_reverted_pairs() {
    let fixture = Fixture::new();
    let store = fixture.store();
    let base = store.create_board("History", "## Old region <!-- atlas:key=region -->\n\n### [待定] Original <!-- atlas:key=card -->\n\nOriginal line\n\n### Gone <!-- atlas:key=gone -->\n\nRemove this.\n", true).unwrap();
    let board = base["board_id"].text();
    let canvas = base["canvas_id"].text();
    let source = |title: &str, line: &str| {
        format!(
            "## New region <!-- atlas:key=region -->\n\n### [已定稿] {title} <!-- atlas:key=card -->\n\n{line}\n"
        )
    };
    let first = store
        .sync_board(board, &source("Edited", "Edited line"), false, true)
        .unwrap();
    let discarded = store
        .sync_board(board, &source("Discarded", "Discarded line"), false, true)
        .unwrap();
    store.rollback_batch(discarded["batch_id"].text()).unwrap();
    let active = store.scene(Some(canvas)).unwrap();
    let card = active["cards"]
        .array()
        .iter()
        .find(|card| card["title"].text() == "Edited")
        .unwrap();
    let id = card["id"].text();
    let x = card["x"].f64().unwrap();
    let y = card["y"].f64().unwrap();
    store
        .move_card_checked(id, x + 20.0, y - 3.0, card["layout_revision"].i64())
        .unwrap();
    store.move_card_checked("card1", 99.0, 39.0, None).unwrap();
    let one = completed(fixture.cli(&["board", "diff", "--batch", first["batch_id"].text()]));
    let change = one["modifiedCards"]
        .array()
        .iter()
        .find(|item| item["card"]["id"].text() == id)
        .unwrap();
    assert_eq!(change["title"]["before"].text(), "Original");
    assert_eq!(change["title"]["after"].text(), "Edited");
    assert_eq!(
        change["statusTags"]["after"].array()[0]["name"].text(),
        "已定稿"
    );
    assert_eq!(change["movement"], Json::Null);
    assert_eq!(
        change["body"]["lines"].array()[0]["text"].text(),
        "Original line"
    );
    assert_eq!(one["removedCards"].array()[0]["title"].text(), "Gone");
    assert_eq!(
        one["renamedRegions"].array()[0]["title"]["after"].text(),
        "New region"
    );
    let old = completed(fixture.cli(&["board", "diff", "--batch", discarded["batch_id"].text()]));
    assert_eq!(old["batch"]["status"].text(), "rolled_back");
    assert!(
        old["modifiedCards"]
            .array()
            .iter()
            .any(|item| item["title"]["after"].text() == "Discarded")
    );
    let range = completed(fixture.cli(&[
        "board",
        "diff",
        "--since",
        base["batch_id"].text(),
        "--board",
        board,
    ]));
    assert_eq!(range["boardID"].text(), board);
    assert_eq!(range["isRange"].as_bool(), Some(true));
    let change = range["modifiedCards"]
        .array()
        .iter()
        .find(|item| item["card"]["id"].text() == id)
        .unwrap();
    assert_eq!(change["title"]["after"].text(), "Edited");
    assert_eq!(change["movement"]["deltaX"].f64(), Some(20.0));
    assert_eq!(change["movement"]["deltaY"].f64(), Some(-3.0));
    assert!(!range.encode().contains("Discarded"));
    assert!(!range.encode().contains("card1"));
    let after_edit = completed(fixture.cli(&[
        "board",
        "diff",
        "--since",
        first["batch_id"].text(),
        "--board",
        board,
    ]));
    assert_eq!(after_edit["modifiedCards"].array().len(), 1);
    assert_eq!(after_edit["modifiedCards"].array()[0]["title"], Json::Null);
    assert_eq!(
        after_edit["modifiedCards"].array()[0]["movement"]["deltaX"].f64(),
        Some(20.0)
    );
    assert!(
        !fixture
            .cli(&[
                "board",
                "diff",
                "--batch",
                first["batch_id"].text(),
                "--board",
                board
            ])
            .status
            .success()
    );
}

#[test]
fn all_bilingual_templates_create_with_stable_keys_and_no_overlap() {
    let fixture = Fixture::new();
    let catalog = completed(
        Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
            .args(["board", "templates"])
            .output()
            .unwrap(),
    );
    let ids: Vec<_> = catalog["templates"]
        .array()
        .iter()
        .map(|template| template["id"].text())
        .collect();
    assert_eq!(
        ids,
        [
            "system-design",
            "product-spec",
            "meeting-review",
            "research-synthesis",
            "creative-prototype"
        ]
    );
    let store = fixture.store();
    let overlaps = |a: &Json, b: &Json| {
        let at = |row: &Json, key: &str| row[key].f64().unwrap();
        for (axis, extent) in [("x", "width"), ("y", "height")] {
            if at(a, axis) + at(a, extent) <= at(b, axis)
                || at(b, axis) + at(b, extent) <= at(a, axis)
            {
                return false;
            }
        }
        true
    };
    for id in ids {
        let mut sources = Vec::new();
        for lang in ["zh", "en"] {
            let title = format!("{id} {lang}");
            let created = completed(fixture.cli(&[
                "board",
                "create",
                "--template",
                id,
                "--lang",
                lang,
                "--title",
                &title,
                "--apply",
            ]));
            let scene = store.scene(created["canvas_id"].as_str()).unwrap();
            assert_eq!(scene["canvas"]["title"].text(), title);
            let cards = scene["cards"].array();
            let regions = scene["regions"].array();
            assert_eq!(regions.len(), 3);
            assert!(cards.len() >= 7);
            for items in [cards, regions] {
                for (i, a) in items.iter().enumerate() {
                    for b in &items[i + 1..] {
                        assert!(
                            !overlaps(a, b),
                            "{id}/{lang}: {} intersects {}",
                            a["title"].text(),
                            b["title"].text()
                        );
                    }
                }
            }
            for card in cards {
                let region = regions
                    .iter()
                    .find(|region| region["id"] == card["parent_region_id"])
                    .unwrap();
                assert!(overlaps(card, region));
                assert!(regions.iter().filter(|r| overlaps(card, r)).count() == 1);
            }
            assert!(
                cards
                    .iter()
                    .any(|c| c["reader_state"]["role"].text() == "table"
                        && c["display_markdown"].text().contains("25%"))
            );
            assert!(cards.iter().any(|c| {
                c["tags"]
                    .array()
                    .iter()
                    .any(|tag| tag["name"].text() == "核心")
            }));
            let keys = cards
                .iter()
                .map(|card| card["reader_state"]["source_key"].text().to_owned())
                .collect::<std::collections::BTreeSet<_>>();
            assert_eq!(keys.len(), cards.len());
            assert!(keys.iter().all(|key| key.starts_with("id/")), "{keys:?}");
            sources.push(keys);
        }
        assert_eq!(sources[0], sources[1], "{id}");
    }
}

#[test]
fn history_reads_native_map_organization_and_relation_operations() {
    let fixture = Fixture::new();
    let db = fixture.db();
    db.batch("
        INSERT INTO change_batch(id,status,actor_kind,read_scope_json,write_scope_json,base_revisions_json,
            policy_revision_at_plan,summary,created_at,applied_at)
        VALUES
            ('native-map','applied','user','[]','[]','{}',1,'Move card','2026-01-01T00:00:00Z','2026-01-01T00:00:00Z'),
            ('native-organize','applied','ai','[]','[]','{}',1,'图谱整理 · Organize','2026-01-01T00:00:01Z','2026-01-01T00:00:01Z'),
            ('native-relation','applied','user','[]','[]','{}',1,'Retire connection','2026-01-01T00:00:02Z','2026-01-01T00:00:02Z');
        INSERT INTO change_operation(id,batch_id,ordinal,operation_type,target_kind,target_id,facet,expected_revision,before_json,after_json)
        VALUES
            ('legacy-op','native-map',0,'map_placement','placement','card1','layout',1,
              json_object('id','card1','kind','content','target','n1','x',50,'y',75,'topic','region','board',
                json((SELECT reader_state_json FROM placement WHERE id='card1'))),
              json_object('id','card1','kind','content','target','n1','x',70,'y',100,'topic','region','board',
                json((SELECT reader_state_json FROM placement WHERE id='card1')))),
            ('organization-op','native-organize',0,'move','content','n1','layout',1,
              json_object('id','card1','kind','content','target','n1','region','region','x',70,'y',100),
              json_object('id','edit','action','move','target','card1','x',112,'y',125)),
            ('relation-op','native-relation',0,'canvas_relation_edit','semantic_relation','edge','relation',1,
              json_object('current_version_id','edge-v','deleted_at',NULL),
              json_object('current_version_id','edge-v','deleted_at','2026-01-01T00:00:02Z'));
        UPDATE placement SET x=112,y=125 WHERE id='card1';
        UPDATE semantic_relation SET deleted_at='2026-01-01T00:00:02Z' WHERE id='edge';
    ").unwrap();

    let store = fixture.store();
    let batches = store.list_batches(5).unwrap();
    assert_eq!(
        batches
            .iter()
            .map(|batch| batch["id"].text())
            .collect::<Vec<_>>(),
        ["native-relation", "native-organize", "native-map"]
    );
    assert_eq!(batches[0]["can_rollback"].as_bool(), Some(true));
    assert_eq!(batches[1]["can_rollback"].as_bool(), Some(false));
    assert_eq!(batches[0]["op_count"].i64(), Some(1));
    assert_eq!(batches[1]["summary"].text(), "Organize");
    let legacy = store.batch_diff("native-map").unwrap();
    let change = &legacy["modifiedCards"].array()[0];
    assert_eq!(change["card"]["id"].text(), "card1");
    assert_eq!(change["movement"]["deltaX"].f64(), Some(20.0));
    assert_eq!(change["movement"]["after"]["y"].f64(), Some(100.0));
    let range = store.diff_since("native-map", None).unwrap();
    assert_eq!(
        range["modifiedCards"].array()[0]["movement"]["deltaX"].f64(),
        Some(42.0)
    );
    assert_eq!(
        range["removedEdges"].array()[0]["relationKind"].text(),
        "critiques"
    );
    let rollback = store.rollback_batch("native-relation").unwrap();
    let inverse = store.batch_diff(rollback["batch_id"].text()).unwrap();
    assert_eq!(inverse["addedEdges"].array()[0]["id"].text(), "edge");
    let no_relation_delta = store.diff_since("native-map", None).unwrap();
    assert_eq!(
        no_relation_delta["summaryCounts"]["edgeChanges"].i64(),
        Some(0)
    );
    let anchored_at_rollback = store.diff_since("native-relation", None).unwrap();
    assert_eq!(
        anchored_at_rollback["summaryCounts"]["edgeChanges"].i64(),
        Some(1)
    );
}

#[test]
fn templates_open_new_canvases_and_rollback_preserves_a_newer_active_board() {
    let fixture = Fixture::new();
    fixture
        .db()
        .batch(
            "
        INSERT INTO canvas_view(id,title) VALUES ('empty','Empty canvas');
        UPDATE workspace_settings SET value_json='\"empty\"' WHERE key='view.activeCanvas';
    ",
        )
        .unwrap();
    let store = fixture.store();
    let first = store
        .create_board_from_template("First", "system-design", "en", true)
        .unwrap();
    assert_ne!(first["canvas_id"].text(), "empty");
    assert_eq!(
        store.scene(Some("empty")).unwrap()["canvas"]["title"].text(),
        "Empty canvas"
    );

    let second = store
        .create_board_from_template("Second", "product-spec", "en", true)
        .unwrap();
    store.rollback_batch(first["batch_id"].text()).unwrap();
    assert!(matches!(
        store.scene(first["canvas_id"].as_str()),
        Err(Error::Missing(_))
    ));
    assert_eq!(
        store.scene(None).unwrap()["canvas"]["id"],
        second["canvas_id"]
    );
    store.rollback_batch(second["batch_id"].text()).unwrap();
    let scene = store.scene(None).unwrap();
    assert!(
        scene["canvases"]
            .array()
            .iter()
            .any(|canvas| canvas["id"].text() == "empty")
    );
}

#[test]
fn phase5_board_doctor_matches_cli_mcp_and_http_without_writing_sqlite() {
    use std::{io::Write, process::Stdio};

    let fixture = Fixture::new();
    let db = fixture.db();
    db.batch(
        "UPDATE placement SET x=120,y=110,parent_region_id=NULL,
         reader_state_json=json_set(reader_state_json,'$.tags',json('[{\"name\":\"风险\",\"color\":\"terracotta\"}]'),
         '$.board_id','board1') WHERE id='card2';
         INSERT INTO region(id,view_id,x,y,width,height) VALUES ('empty','atlas',-900,-900,600,600);
         INSERT INTO workspace_settings VALUES
         ('board.title.board1','\"Meeting notes\"',1,'2026'),
         ('view.board.review.orphan','{\"id\":\"orphan\",\"target_id\":\"deleted-card\",\"target_title\":\"Deleted card\",\"note\":\"Follow up\",\"resolved\":false,\"canvas_id\":\"atlas\",\"board_id\":\"board1\"}',1,'2026');",
    )
    .unwrap();
    drop(db);
    fs::remove_dir_all(fixture.0.join("plugins/demo-widget")).unwrap();
    fs::remove_file(fixture.0.join("scene.json")).unwrap();
    let db_path = fixture.0.join("workspace.sqlite");
    let before = fs::read(&db_path).unwrap();

    let default = fixture.cli(&["board", "doctor"]);
    let explicit = fixture.cli(&["board", "doctor", "--format", "json"]);
    assert!(explicit.status.success());
    assert_eq!(default.stdout, explicit.stdout);
    let report = completed(default);
    let markdown = fixture.cli(&[
        "board", "doctor", "--board", "board1", "--format", "markdown",
    ]);
    assert!(markdown.status.success());
    let markdown = String::from_utf8(markdown.stdout).unwrap();
    assert!(
        markdown
            .starts_with("# Meeting notes\n\nCards (2) · Final 0 · Pending 1 · Risk 1 · Cut 0\n\n")
    );
    assert!(markdown.contains("## Decisions\n\n- Card One · Renamed group · Pending"));
    assert!(markdown.contains("## Open Reviews\n\n- 确认边界 · Card One · Risk"));
    assert!(markdown.contains("## Health\n\n"));
    let invalid = fixture.cli(&["board", "doctor", "--format", "html"]);
    assert!(!invalid.status.success());
    assert!(invalid.stdout.is_empty());
    assert!(String::from_utf8_lossy(&invalid.stderr).contains("--format must be json or markdown"));
    let outline = fixture.cli(&[
        "outline",
        "--board",
        "atlas",
        "--query",
        "Card",
        "--only-open-reviews",
        "--format",
        "markdown",
    ]);
    assert!(outline.status.success());
    assert_eq!(report["status_counts"]["total"].i64(), Some(2));
    for status in ["核心", "待定", "风险"] {
        assert_eq!(report["status_counts"][status].i64(), Some(1));
    }
    assert_eq!(report["status_counts"]["无状态"].i64(), Some(0));
    let decisions = report["pending_and_risk_cards"].array();
    assert_eq!(decisions.len(), 2);
    assert_eq!(decisions[0]["region_title"].text(), "Renamed group");
    assert_eq!(decisions[1]["status"].text(), "风险");
    assert_eq!(report["unresolved_marks"].array()[0]["id"].text(), "mark0");
    assert_eq!(
        report["sketch_annotations"].array()[0]["id"].text(),
        "legacy"
    );
    let findings = report["findings"].array();
    for kind in [
        "overlapping_cards",
        "empty_region",
        "ungrouped_card",
        "missing_widget_plugin",
        "missing_widget_file",
        "orphaned_mark",
    ] {
        assert!(
            findings
                .iter()
                .any(|finding| finding["kind"].text() == kind),
            "{kind}: {findings:?}"
        );
    }

    let scoped = completed(fixture.cli(&["board", "doctor", "--board", "board1"]));
    assert_eq!(scoped["board_id"].text(), "board1");
    assert_eq!(scoped["status_counts"]["total"].i64(), Some(2));
    assert!(
        scoped["findings"]
            .array()
            .iter()
            .any(|issue| issue["mark_id"].text() == "orphan")
    );
    let second = completed(fixture.cli(&["board", "doctor", "--board", "second"]));
    assert_eq!(second["canvas_id"].text(), "second");
    assert!(
        !second["findings"]
            .array()
            .iter()
            .any(|issue| issue["kind"].text() == "orphaned_mark")
    );
    assert!(
        !fixture
            .cli(&["board", "doctor", "--board", "missing"])
            .status
            .success()
    );

    let app = App::new(fixture.store(), Plugins::for_workspace(&fixture.0));
    let response = app
        .api("GET", "/api/doctor?canvas=atlas", &Json::Null)
        .unwrap();
    assert_eq!(response.status, 200);
    assert_eq!(parse(&response.bytes), report);
    assert!(app.api("POST", "/api/doctor", &Json::Null).is_err());

    let mut mcp = Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
        .arg("mcp")
        .arg("--workspace")
        .arg(&fixture.0)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let mut input = mcp.stdin.take().unwrap();
    for message in [
        r#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#,
        r#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"diagnose_board_health","arguments":{"canvas_id":"atlas"}}}"#,
        r#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"board_doctor","arguments":{"board_id":"board1","format":"markdown"}}}"#,
        r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"board_outline","arguments":{"board_id":"board1","query":"Card","only_open_reviews":true,"format":"markdown"}}}"#,
        r#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"board_doctor","arguments":{"format":"html"}}}"#,
        r#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"board_outline","arguments":{"format":"html"}}}"#,
        r#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"board_doctor","arguments":{}}}"#,
    ] {
        writeln!(input, "{message}").unwrap();
    }
    drop(input);
    let output = mcp.wait_with_output().unwrap();
    assert!(output.status.success());
    let replies: Vec<_> = output
        .stdout
        .split(|byte| *byte == b'\n')
        .filter(|line| !line.is_empty())
        .map(parse)
        .collect();
    let tool = replies[0]["result"]["tools"]
        .array()
        .iter()
        .find(|tool| tool["name"].text() == "diagnose_board_health")
        .unwrap();
    assert_eq!(tool["annotations"]["readOnlyHint"].as_bool(), Some(true));
    assert_eq!(replies[1]["result"]["isError"].as_bool(), Some(false));
    let envelope = Json::parse(replies[1]["result"]["content"].array()[0]["text"].text()).unwrap();
    assert_eq!(envelope["result"], report);
    for (reply, expected) in [
        (&replies[2], markdown.as_bytes()),
        (&replies[3], outline.stdout.as_slice()),
    ] {
        let result = &reply["result"];
        assert_eq!(result["isError"].as_bool(), Some(false));
        let [content] = result["content"].array() else {
            panic!("expected one Markdown brief")
        };
        assert_eq!(content["type"].text(), "text");
        assert_eq!(content["text"].text().as_bytes(), expected);
    }
    for reply in &replies[4..6] {
        assert_eq!(reply["error"]["code"].i64(), Some(-32602));
        assert!(reply["error"]["message"].text().contains("format"));
    }
    let default = Json::parse(replies[6]["result"]["content"].array()[0]["text"].text()).unwrap();
    assert_eq!(default["result"], report);
    assert_eq!(fs::read(db_path).unwrap(), before);
}

fn run_archive(
    command: &str,
    source_option: &str,
    source: &Path,
    output: &Path,
) -> std::process::Output {
    Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
        .args(["archive", command, source_option])
        .arg(source)
        .arg("--output")
        .arg(output)
        .output()
        .unwrap()
}

#[test]
fn phase5_archives_round_trip_wal_snapshot_with_image_and_native_manifest() {
    let workspace = Fixture::new();
    let output = Fixture::new();
    let db = workspace.db();
    let png = atlas_core::widget::decode_base64(PNG.split_once(',').unwrap().1).unwrap();
    let hash = "0036f0d9a3e04e9a23f0b5643a19eb841c15f6f4ed64937c8e9717e3474d93ec";
    let name = format!("assets/00/{hash}");
    fs::create_dir_all(workspace.0.join("assets/00")).unwrap();
    fs::write(workspace.0.join(&name), &png).unwrap();
    db.batch(
        "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;
        UPDATE workspace SET id='f520e1d9-f995-4c57-b952-41dec729b046',title='Committed in WAL';
        INSERT INTO workspace_settings VALUES ('cli.auth.test','\"local-token\"',1,'2026');",
    )
    .unwrap();
    db.query("INSERT INTO asset(sha256,byte_count,media_type,relative_path,created_at) VALUES (?,?,'image/png',?,'2026')",
        &[hash.into(), png.len().into(), name.as_str().into()]).unwrap();
    let db_path = workspace.0.join("workspace.sqlite");
    let wal_path = workspace.0.join("workspace.sqlite-wal");
    let before = fs::read(&db_path).unwrap();
    let wal = fs::read(&wal_path).unwrap();
    let schema = |db: &Connection| {
        db.query(
            "SELECT type,name,sql FROM sqlite_master ORDER BY type,name",
            &[],
        )
        .unwrap()
    };

    for extension in ["zip", "latlas"] {
        let archive = output.0.join(format!("workspace.{extension}"));
        let imported = output.0.join(extension);
        let result = run_archive("export", "--workspace", &workspace.0, &archive);
        assert!(
            result.status.success(),
            "{}",
            String::from_utf8_lossy(&result.stderr)
        );
        let result = run_archive("import", "--archive", &archive, &imported);
        assert!(
            result.status.success(),
            "{}",
            String::from_utf8_lossy(&result.stderr)
        );
        assert_eq!(fs::read(imported.join(&name)).unwrap(), png);
        let restored = Store::open(&imported).unwrap();
        assert_eq!(
            restored.info().unwrap()["workspace"]["title"].text(),
            "Committed in WAL"
        );
        assert_eq!(restored.asset(hash).unwrap().bytes, png);
        let snapshot = Connection::open_read_only(&imported.join("workspace.sqlite")).unwrap();
        assert_eq!(schema(&snapshot), schema(&db));
        assert!(
            snapshot
                .one(
                    "SELECT * FROM workspace_settings WHERE key='cli.auth.test'",
                    &[]
                )
                .unwrap()
                .is_none()
        );
        assert!(!imported.join("workspace.sqlite-wal").exists());
        assert!(!imported.join("workspace.sqlite-shm").exists());
        if extension == "zip" {
            assert_eq!(
                fs::read(imported.join("assets/flat.png")).unwrap(),
                b"fixture"
            );
        } else {
            let manifest = parse(&fs::read(imported.join("manifest.json")).unwrap());
            assert_eq!(manifest["format_version"].text(), "1.0");
            assert_eq!(manifest["assets"].array().len(), 2);
        }
        assert!(
            !run_archive("import", "--archive", &archive, &imported)
                .status
                .success()
        );
        assert_eq!(fs::read(imported.join(&name)).unwrap(), png);
    }

    assert_eq!(fs::read(db_path).unwrap(), before);
    assert_eq!(fs::read(wal_path).unwrap(), wal);
    assert!(
        db.one(
            "SELECT * FROM workspace_settings WHERE key='cli.auth.test'",
            &[]
        )
        .unwrap()
        .is_some()
    );
}

#[test]
fn phase5_archive_import_rejects_invalid_packages_and_removes_staging() {
    let fixture = Fixture::new();
    let db_path = fixture.0.join("workspace.sqlite");
    fixture
        .db()
        .batch("UPDATE schema_meta SET schema_version=2")
        .unwrap();
    let wrong_schema = fs::read(db_path).unwrap();
    let malicious = zip_fixture(&[
        ("assets/last.png", b"partial", None),
        ("../escape.png", b"bad", None),
    ]);
    let missing = zip_fixture(&[("assets/image.png", b"partial", None)]);
    let unsupported = zip_fixture(&[("workspace.sqlite", &wrong_schema, None)]);
    for (name, bytes) in [
        ("escape", malicious),
        ("missing", missing),
        ("schema", unsupported),
    ] {
        let archive = fixture.0.join(format!("{name}.zip"));
        fs::write(&archive, bytes).unwrap();
        let target = fixture.0.join(format!("destination-{name}"));
        let result = run_archive("import", "--archive", &archive, &target);
        assert!(!result.status.success(), "{name}");
        assert!(!target.exists(), "{name}");
        assert!(!fixture.0.join("escape.png").exists());
        assert!(fs::read_dir(&fixture.0).unwrap().all(|entry| {
            !entry
                .unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with(".atlas-")
        }));
    }
}

fn mcp_reply(fixture: &Fixture, tool: &str, arguments: Json) -> Json {
    use std::io::Write;
    use std::process::Stdio;
    let mut child = Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
        .arg("mcp")
        .arg("--workspace")
        .arg(&fixture.0)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let frame = Json::object([
        ("jsonrpc", "2.0".into()),
        ("id", 1_i64.into()),
        ("method", "tools/call".into()),
        (
            "params",
            Json::object([("name", tool.into()), ("arguments", arguments)]),
        ),
    ]);
    writeln!(child.stdin.take().unwrap(), "{}", frame.encode()).unwrap();
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success(), "{:?}", output);
    parse(&output.stdout)
}

fn phase6_mcp(fixture: &Fixture, tool: &str, arguments: Json) -> (bool, Json) {
    let reply = mcp_reply(fixture, tool, arguments);
    let result = &reply["result"];
    let [content] = result["content"].array() else {
        panic!("{reply:?}")
    };
    (
        result["isError"].as_bool().unwrap(),
        Json::parse(content["text"].text()).unwrap(),
    )
}

#[test]
fn export_markdown_matches_cli_bytes_without_writing_sqlite() {
    let fixture = Fixture::new();
    let db = fixture.db();
    let data_version = || db.one("PRAGMA data_version", &[]).unwrap().unwrap();
    let before = data_version();
    for flag in [None, Some(false), Some(true)] {
        let mut args = Json::object([]);
        if let Some(value) = flag {
            args.set("action_items_only", value).unwrap();
        }
        let cli = if flag == Some(true) {
            fixture.cli(&["export", "--action-items-only"])
        } else {
            fixture.cli(&["export"])
        };
        assert!(cli.status.success(), "{cli:?}");
        let reply = mcp_reply(&fixture, "export_markdown", args);
        assert_eq!(reply["result"]["isError"].as_bool(), Some(false));
        let [content] = reply["result"]["content"].array() else {
            panic!("{reply:?}");
        };
        assert_eq!(content["type"].text(), "text");
        assert_eq!(content["text"].text().as_bytes(), cli.stdout);
        assert_eq!(data_version(), before);
    }
}

#[test]
fn board_diff_formats_match_cli_and_mcp_for_batches_and_ranges() {
    let fixture = Fixture::new();
    let store = fixture.store();
    let batch = store
        .connect_cards("card1", "card3", "supports", "First line.\nSecond line.")
        .unwrap();
    let id = batch["batch_id"].text();
    store.move_card_checked("card1", 90.0, 95.0, None).unwrap();
    for (scope, args, expected_detail) in [
        (
            vec!["--batch", id],
            Json::object([("batch_id", id.into())]),
            "First line. Second line.",
        ),
        (
            vec!["--since", id, "--board", "board1"],
            Json::object([("since_batch_id", id.into()), ("board_id", "board1".into())]),
            "Position",
        ),
    ] {
        let cli = |extra: &[&str]| fixture.cli(&[&["board", "diff"][..], &scope, extra].concat());
        let default = cli(&[]);
        assert!(default.status.success());
        let json = cli(&["--format", "json"]);
        assert!(json.status.success());
        assert_eq!(default.stdout, json.stdout);
        let expected_json = parse(&json.stdout);
        let markdown = cli(&["--format", "markdown"]);
        assert!(markdown.status.success());
        assert!(String::from_utf8_lossy(&markdown.stdout).contains(expected_detail));
        let invalid = cli(&["--format", "html"]);
        assert!(!invalid.status.success());
        assert!(invalid.stdout.is_empty());
        assert!(
            String::from_utf8_lossy(&invalid.stderr).contains("--format must be json or markdown")
        );

        for tool in ["board_diff", "diff_board_changes"] {
            for format in [None, Some("json"), Some("markdown"), Some("html")] {
                let mut arguments = args.clone();
                if let Some(value) = format {
                    arguments.set("format", value).unwrap();
                }
                let reply = mcp_reply(&fixture, tool, arguments);
                if format == Some("html") {
                    assert_eq!(reply["error"]["code"].i64(), Some(-32602));
                    assert!(reply["error"]["message"].text().contains("format"));
                    continue;
                }
                assert_eq!(reply["result"]["isError"].as_bool(), Some(false));
                let [content] = reply["result"]["content"].array() else {
                    panic!("{reply:?}")
                };
                assert_eq!(content["type"].text(), "text");
                let text = content["text"].text();
                if format == Some("markdown") {
                    assert_eq!(text.as_bytes(), markdown.stdout);
                } else {
                    assert_eq!(Json::parse(text).unwrap()["result"], expected_json);
                }
            }
        }
    }
}

#[test]
fn workspace_info_search_and_marks_formats_match_cli_and_mcp() {
    let fixture = Fixture::new();
    for (args, tool, arguments, expected_json, expected_markdown) in [
        (
            vec!["info"],
            "get_workspace_info",
            Json::object([]),
            fixture.store().info().unwrap(),
            "# Studio\n\nCanvases: 2 · Cards: 4 · Regions: 3 · Open reviews: 1 · Sketch annotations: 1\n\n## Canvases\n\n- Review · Cards: 2 · Regions: 2\n- Reference · Cards: 2 · Regions: 1\n",
        ),
        (
            vec!["search", "--query", "One", "--limit", "1"],
            "search_workspace",
            Json::object([("query", "One".into()), ("limit", 1_i64.into())]),
            fixture.store().search_workspace("One", 1).unwrap(),
            "# Search: One\n\n1 match\n\n- Card One · Review — Card One\n",
        ),
        (
            vec!["marks", "--canvas", "atlas", "--unresolved"],
            "list_review_marks",
            Json::object([("canvas_id", "atlas".into()), ("unresolved", true.into())]),
            fixture.store().marks(Some("atlas"), true).unwrap(),
            "# Review Marks\n\n1 open / 1 total\n\n- [ ] 确认边界 · Card One · risk\n\n## Sketch annotations\n\n- 重新校对 · Card One\n",
        ),
    ] {
        let run = |extra: &[&str]| fixture.cli(&[args.as_slice(), extra].concat());
        let default = run(&[]);
        assert!(default.status.success());
        assert_eq!(parse(&default.stdout), expected_json);
        let json = run(&["--format", "json"]);
        assert!(json.status.success());
        assert_eq!(json.stdout, default.stdout);
        let markdown = run(&["--format", "markdown"]);
        assert!(markdown.status.success());
        assert_eq!(markdown.stdout, expected_markdown.as_bytes());
        let invalid = run(&["--format", "html"]);
        assert!(!invalid.status.success());
        assert!(invalid.stdout.is_empty());
        assert_eq!(invalid.stderr, b"--format must be json or markdown\n");

        for format in [None, Some("json"), Some("markdown"), Some("html")] {
            let mut arguments = arguments.clone();
            if let Some(value) = format {
                arguments.set("format", value).unwrap();
            }
            let reply = mcp_reply(&fixture, tool, arguments);
            if format == Some("html") {
                assert_eq!(reply["error"]["code"].i64(), Some(-32602));
                assert_eq!(reply["error"]["message"].text(), "Invalid argument: format");
                continue;
            }
            assert_eq!(reply["result"]["isError"].as_bool(), Some(false));
            let [content] = reply["result"]["content"].array() else {
                panic!("{reply:?}")
            };
            assert_eq!(content["type"].text(), "text");
            let text = content["text"].text();
            if format == Some("markdown") {
                assert_eq!(text.as_bytes(), markdown.stdout);
            } else {
                assert_eq!(Json::parse(text).unwrap()["result"], expected_json);
            }
        }
    }
}

#[test]
fn phase6_search_ranks_bilingual_cross_canvas_results_and_never_writes() {
    let f = Fixture::new();
    f.db().batch(r#"
        UPDATE content_node SET title='Quantum 量子' WHERE id='n1';
        INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at)
            VALUES ('v4','n3',2,'A draft-free Quantum 量子 reference','A draft-free Quantum 量子 reference',printf('%064d',0),'user','user','2026-01-01');
        UPDATE content_node SET current_version_id='v4' WHERE id='n3';
        UPDATE placement SET reader_state_json='{"tags":[{"name":"Quantum 量子","color":"ochre"}]}'
            WHERE id='card2';
        INSERT INTO workspace_settings VALUES
            ('view.board.review.open','{"id":"open","target_id":"card3","kind":"risk","note":"Review Quantum 量子","resolved":false}',1,'2026-01-01'),
            ('view.board.review.closed','{"id":"closed","target_id":"card3","kind":"risk","note":"Resolved Quantum 量子","resolved":true}',1,'2026-01-01'),
            ('canvas.atlas.sketches.v1','[{"id":"sticker","kind":"text","points":[{"x":201,"y":105}],"text":"Note on Quantum 量子"}]',1,'2026-01-01');
        INSERT INTO region(id,view_id,x,y,width,height) VALUES ('research-region','second',0,0,200,200);
        INSERT INTO workspace_settings VALUES ('region.title.research-region','"Quantum 量子 region"',1,'2026-01-01');
    "#).unwrap();
    let bytes = fs::read(f.0.join("workspace.sqlite")).unwrap();
    let app = App::new(f.store(), Plugins::for_workspace(&f.0));
    for (query, encoded) in [
        ("QUANTUM", "QUANTUM"),
        ("量子", "%E9%87%8F%E5%AD%90"),
        ("quantum 量子", "quantum+%E9%87%8F%E5%AD%90"),
    ] {
        let cli = f.cli(&["search", "--query", query]);
        assert!(cli.status.success(), "{:?}", cli);
        let result = parse(&cli.stdout);
        let hits = result.array();
        let targets = hits
            .iter()
            .map(|hit| hit["target_id"].text())
            .collect::<Vec<_>>();
        assert_eq!(
            &targets[..4],
            &["card1", "card2", "research-region", "card3"]
        );
        assert_eq!(targets.len(), 6);
        assert_eq!(hits[2]["count"].i64(), Some(0));
        assert!(targets[4..].contains(&"sticker") && targets[4..].contains(&"card3"));
        assert!(
            hits.windows(2)
                .all(|pair| pair[0]["score"].i64() >= pair[1]["score"].i64())
        );
        assert_eq!(hits[3]["canvas_title"].text(), "Reference");
        let review = hits
            .iter()
            .find(|hit| hit["kind"].text() == "review_mark")
            .unwrap();
        assert_eq!(review["item_id"].text(), "open");
        assert_eq!(review["target_id"].text(), "card3");
        let sticker = hits
            .iter()
            .find(|hit| hit["kind"].text() == "sticker")
            .unwrap();
        assert_eq!(sticker["canvas_id"].text(), "atlas");
        for hit in hits {
            let chars: Vec<_> = hit["snippet"].text().chars().collect();
            assert!(chars.len() <= 122);
            for range in hit["highlights"].array() {
                let matched: String = chars[range.array()[0].i64().unwrap() as usize
                    ..range.array()[1].i64().unwrap() as usize]
                    .iter()
                    .collect();
                assert!(matches!(matched.as_str(), "Quantum" | "量子"));
            }
            assert!(!hit["highlights"].array().is_empty());
        }
        let (error, mcp) = phase6_mcp(
            &f,
            "search_workspace",
            Json::object([("query", query.into()), ("limit", 50_i64.into())]),
        );
        assert!(!error, "{mcp:?}");
        assert_eq!(mcp["result"], result);
        let http = app
            .api("GET", &format!("/api/search?q={encoded}"), &Json::Null)
            .unwrap();
        assert_eq!(parse(&http.bytes), result);
    }
    assert_eq!(
        parse(
            &f.cli(&["search", "--query", "quant", "--limit", "1"])
                .stdout
        )
        .array()
        .len(),
        0
    );
    assert_eq!(
        parse(&f.cli(&["search", "--query", "量", "--limit", "1"]).stdout)
            .array()
            .len(),
        1
    );
    assert!(
        parse(&f.cli(&["search", "--query", "Unsaved"]).stdout)
            .array()
            .is_empty()
    );
    assert_eq!(fs::read(f.0.join("workspace.sqlite")).unwrap(), bytes);
}

#[test]
fn region_search_counts_live_direct_cards_across_boards() {
    let f = Fixture::new();
    let db = f.db();
    db.batch(
        "
        INSERT INTO workspace_settings VALUES
            ('region.title.child-region','\"Child group\"',1,'2026-01-01'),
            ('region.title.other','\"Other group\"',1,'2026-01-01');
    ",
    )
    .unwrap();
    let counts = || {
        f.store()
            .search_workspace("group", 30)
            .unwrap()
            .array()
            .iter()
            .filter(|hit| hit["kind"].text() == "region")
            .map(|hit| {
                (
                    hit["target_id"].text().to_owned(),
                    hit["count"].i64().unwrap(),
                )
            })
            .collect::<std::collections::BTreeMap<_, _>>()
    };
    assert_eq!(
        counts(),
        [
            ("child-region".into(), 1),
            ("other".into(), 2),
            ("region".into(), 1)
        ]
        .into()
    );
    db.batch(
        "
        UPDATE placement SET parent_region_id='region' WHERE id='card2';
        UPDATE content_node SET deleted_at='2026-01-02' WHERE id='n3';
    ",
    )
    .unwrap();
    assert_eq!(
        counts(),
        [
            ("child-region".into(), 0),
            ("other".into(), 1),
            ("region".into(), 2)
        ]
        .into()
    );
}

#[test]
fn phase6_links_share_native_schema_and_rollback_with_no_duplicate_heads() {
    let f = Fixture::new();
    let db = f.db();
    let schema = || {
        db.query(
            "SELECT type,name,sql FROM sqlite_master ORDER BY type,name",
            &[],
        )
        .unwrap()
    };
    let original = schema();
    let cli = |args: &[&str]| {
        let output = f.cli(args);
        assert!(output.status.success(), "{:?}", output);
        parse(&output.stdout)
    };
    let list = |id| cli(&["board", "link", "list", "--card", id]);
    let add = |from, to| cli(&["board", "link", "add", "--from", from, "--to", to]);
    let remove = |id| cli(&["board", "link", "remove", "--link", id]);
    let rollback = |batch: &Json| cli(&["batch", "rollback", "--batch", batch["batch_id"].text()]);
    let args =
        |from: &str, to: &str| Json::object([("from_id", from.into()), ("to_id", to.into())]);

    assert_eq!(list("card1").array()[0]["id"].text(), "edge");
    let before = fs::read(f.0.join("workspace.sqlite")).unwrap();
    assert!(
        !f.cli(&["board", "link", "add", "--from", "card1", "--to", "card1"])
            .status
            .success()
    );
    assert!(phase6_mcp(&f, "connect_cards", args("card3", "card3")).0);
    assert_eq!(fs::read(f.0.join("workspace.sqlite")).unwrap(), before);
    let added = add("card1", "card3");
    let id = added["id"].text();
    let diff = cli(&["board", "diff", "--batch", added["batch_id"].text()]);
    let [edge] = diff["addedEdges"].array() else {
        panic!("{diff:?}")
    };
    assert_eq!(edge["id"].text(), id);
    assert_eq!(edge["canvasID"].text(), "atlas");
    assert_eq!(edge["toCanvasID"].text(), "second");
    assert_eq!(added["changed"].as_bool(), Some(true));
    let before_duplicate = fs::read(f.0.join("workspace.sqlite")).unwrap();
    let (error, duplicate) = phase6_mcp(&f, "connect_cards", args("card3", "card1"));
    assert!(!error, "{duplicate:?}");
    assert_eq!(duplicate["result"]["id"].text(), id);
    assert_eq!(duplicate["result"]["changed"].as_bool(), Some(false));
    assert_eq!(duplicate["result"]["batch_id"], Json::Null);
    let links = list("card3");
    let link = &links.array()[0];
    assert_eq!(link["from"]["id"].text(), "card1");
    assert_eq!(link["to"]["canvas_id"].text(), "second");
    assert_eq!(link["to"]["id"].text(), "card3");
    let (error, mcp_list) = phase6_mcp(
        &f,
        "list_card_links",
        Json::object([("card_id", "card3".into())]),
    );
    assert!(!error, "{mcp_list:?}");
    assert_eq!(mcp_list["result"], links);
    assert_eq!(
        fs::read(f.0.join("workspace.sqlite")).unwrap(),
        before_duplicate
    );

    let removed = remove(id);
    assert!(list("card3").array().is_empty());
    rollback(&removed);
    assert_eq!(list("card3").array()[0]["id"].text(), id);
    rollback(&added);
    assert!(list("card3").array().is_empty());

    let (error, mcp) = phase6_mcp(&f, "connect_cards", args("card3", "doc-card"));
    assert!(!error, "{mcp:?}");
    let mcp_id = mcp["result"]["id"].text();
    assert_eq!(list("doc-card").array()[0]["from"]["id"].text(), "card3");
    assert!(
        f.store().scene(Some("second")).unwrap()["edges"]
            .array()
            .iter()
            .any(|edge| edge["id"].text() == mcp_id)
    );
    let removed = remove(mcp_id);
    let replacement = add("card3", "doc-card");
    assert!(
        !f.cli(&["batch", "rollback", "--batch", removed["batch_id"].text()])
            .status
            .success()
    );
    assert_eq!(list("doc-card").array().len(), 1);
    rollback(&replacement);
    rollback(&removed);
    assert_eq!(list("doc-card").array()[0]["id"].text(), mcp_id);
    assert_eq!(schema(), original);
    assert_eq!(f.store().info().unwrap()["schema_version"].i64(), Some(1));
    assert!(
        db.query("PRAGMA foreign_key_check", &[])
            .unwrap()
            .is_empty()
    );
}

#[test]
fn phase7_batch_updates_are_atomic_and_rollback_restores_both_cards() {
    let f = Fixture::new();
    let store = f.store();
    let db = f.db();
    let snapshot = || {
        db.query(
            "SELECT id,x,y,reader_state_json FROM placement WHERE view_id='atlas' ORDER BY id",
            &[],
        )
        .unwrap()
    };
    let before = snapshot();
    let updates = |source| Json::parse(source).unwrap();
    for rejected in [
        r#"[{"id":"card1","x":-12},{"id":"card2","x":-12,"layout_revision":999}]"#,
        r#"[{"id":"card1","x":-12},{"id":"missing","x":-12}]"#,
        r#"[{"id":"card1","x":-12},{"id":"card3","x":-12}]"#,
        r#"[{"id":"card1","x":-12},{"id":"card1","status":"已定稿"}]"#,
        r#"[{"id":"card1","x":-12},{"id":"card2","x":null}]"#,
        r#"[{"id":"card1","x":-12},{"id":"card2","status":"unknown"}]"#,
    ] {
        assert!(store.batch_update_cards(&updates(rejected)).is_err());
        assert_eq!(snapshot(), before);
        assert!(
            db.query("SELECT id FROM change_batch", &[])
                .unwrap()
                .is_empty()
        );
    }

    let risk = store
        .batch_update_cards(&updates(
            r#"[{"id":"card1","status":"风险"},{"id":"card2","status":"风险"}]"#,
        ))
        .unwrap();
    let risk_baseline = snapshot();
    for (index, lifecycle) in ["未定稿", "砍项"].into_iter().enumerate() {
        let tags = risk["cards"].array()[index]["tags"].array();
        assert!(tags.iter().any(|tag| tag["name"].text() == lifecycle));
        assert!(
            tags.iter()
                .any(|tag| tag["name"].text() == "风险" && tag["color"].text() == "terracotta")
        );
    }
    let aligned = updates(
        r#"[{"id":"card1","layout_revision":2,"x":-12.5,"y":27.25,"status":"已定稿"},{"id":"card2","layout_revision":2,"x":-12.5,"y":27.25,"status":"已定稿"}]"#,
    );
    let receipt = store.batch_update_cards(&aligned).unwrap();
    assert_eq!(receipt["changed"].as_bool(), Some(true));
    assert_eq!(receipt["cards"].array().len(), 2);
    for card in receipt["cards"].array() {
        assert_eq!(card["x"].f64(), Some(-12.5));
        assert_eq!(card["y"].f64(), Some(27.25));
        assert_eq!(card["layout_revision"].i64(), Some(3));
        let names: Vec<_> = card["tags"]
            .array()
            .iter()
            .map(|tag| tag["name"].text())
            .collect();
        assert!(names.contains(&"已定稿") && names.contains(&"风险"));
        assert!(!names.contains(&"未定稿") && !names.contains(&"砍项"));
    }
    assert_eq!(
        receipt["cards"].array()[0]["reader_state"]["unknown"]["seed"].encode(),
        "18446744073709551615"
    );
    let batch = receipt["batch_id"].text();
    let ops = db.query(
        "SELECT target_id,expected_revision FROM change_operation WHERE batch_id=? ORDER BY ordinal",
        &[batch.into()],
    ).unwrap();
    assert_eq!(ops.len(), 2);
    assert_eq!(ops[0]["target_id"].text(), "card1");
    assert_eq!(ops[1]["target_id"].text(), "card2");
    assert!(
        ops.iter()
            .all(|op| op["expected_revision"].i64() == Some(2))
    );

    let idle = store
        .batch_update_cards(&updates(
            r#"[{"id":"card1","x":-12.5},{"id":"card2","status":"已定稿"}]"#,
        ))
        .unwrap();
    assert_eq!(idle["batch_id"], Json::Null);
    assert_eq!(
        db.query("SELECT id FROM change_batch", &[]).unwrap().len(),
        2
    );
    let reverted = completed(f.cli(&["batch", "rollback", "--batch", batch]));
    assert_eq!(reverted["rollback_of_batch_id"], receipt["batch_id"]);
    assert_eq!(snapshot(), risk_baseline);
    completed(f.cli(&["batch", "rollback", "--batch", risk["batch_id"].text()]));
    assert_eq!(snapshot(), before);
    assert_eq!(store.info().unwrap()["schema_version"].i64(), Some(1));
    assert!(
        db.query("PRAGMA foreign_key_check", &[])
            .unwrap()
            .is_empty()
    );
}

#[test]
fn reader_status_removal_preserves_other_tags_and_can_be_rolled_back() {
    let f = Fixture::new();
    let store = f.store();
    let update = |fields: &str| {
        store.batch_update_cards(&Json::parse(&format!(r#"[{{"id":"card1",{fields}}}]"#)).unwrap())
    };
    let risk = update(r#""status":"风险","layout_revision":1"#).unwrap();
    let card = &risk["cards"].array()[0];
    for invalid in [
        r#""remove_status":"未定稿","layout_revision":1"#,
        r#""remove_status":"核心","layout_revision":2"#,
        r#""remove_status":"风险","status":"砍项","layout_revision":2"#,
    ] {
        assert!(update(invalid).is_err());
    }
    let cleared = update(r#""remove_status":"未定稿","layout_revision":2"#).unwrap();
    let current = &cleared["cards"].array()[0];
    assert_eq!(current["layout_revision"].i64(), Some(3));
    assert_eq!(current["tags"].array(), &card["tags"].array()[1..]);
    let no_change = update(r#""remove_status":"未定稿","layout_revision":3"#).unwrap();
    assert_eq!(no_change["changed"].as_bool(), Some(false));
    let clear_risk = update(r#""remove_status":"风险","layout_revision":3"#).unwrap();
    assert_eq!(
        clear_risk["cards"].array()[0]["tags"].array(),
        &current["tags"].array()[..1]
    );
    for receipt in [&clear_risk, &cleared] {
        completed(f.cli(&["batch", "rollback", "--batch", receipt["batch_id"].text()]));
    }
    let scene = store.scene(Some("atlas")).unwrap();
    let restored = scene["cards"]
        .array()
        .iter()
        .find(|row| row["id"] == card["id"])
        .unwrap();
    assert_eq!(restored["reader_state"], card["reader_state"]);
}

#[test]
fn phase7_cli_sticker_round_trips_scene_marks_and_doctor() {
    let f = Fixture::new();
    let db = f.db();
    let store = f.store();
    let setting = |key: &str| {
        db.one(
            "SELECT value_json FROM workspace_settings WHERE key=?",
            &[key.into()],
        )
        .unwrap()
        .map(|row| row["value_json"].text().to_owned())
    };
    let shared = setting("canvas.sketches.v1").unwrap();
    let second = setting("canvas.second.sketches.v1");
    let native: Vec<Json> = Json::parse(&shared).unwrap().array().to_vec();
    let text = "校对边界\nA second line";
    let sticker = completed(f.cli(&[
        "sticker", "add", "--text", text, "--x", "83.5", "--y", "115.25",
    ]));
    let id = &sticker["id"];
    assert_eq!(id.text().len(), 36);
    assert_eq!(sticker["kind"].text(), "text");
    assert_eq!(sticker["ink"].text(), "ink");
    assert_eq!(sticker["text"].text(), text);
    assert_eq!(sticker["strokeWidth"].f64(), Some(2.4));
    assert_eq!(sticker["filled"].as_bool(), Some(false));
    assert_eq!(sticker["fontSize"].i64(), Some(17));
    assert_eq!(sticker["revision"].i64(), Some(1));
    assert!(sticker["seed"].i64().unwrap() > 0);
    assert_eq!(
        sticker["points"].array(),
        Json::parse(r#"[{"x":83.5,"y":115.25}]"#).unwrap().array()
    );

    let scoped = setting("canvas.atlas.sketches.v1").unwrap();
    let stored = Json::parse(&scoped).unwrap();
    assert_eq!(&stored.array()[..2], native);
    assert_eq!(stored.array()[2], sticker);
    assert_eq!(setting("canvas.sketches.v1").unwrap(), shared);
    assert_eq!(setting("canvas.second.sketches.v1"), second);
    let scene = store.scene(Some("atlas")).unwrap();
    assert_eq!(scene["sketches"], stored);
    let marks = completed(f.cli(&["marks", "--canvas", "atlas"]));
    let doctor = completed(f.cli(&["board", "doctor", "--board", "atlas"]));
    for output in [&scene, &marks, &doctor] {
        let annotation = output["sketch_annotations"]
            .array()
            .iter()
            .find(|row| &row["id"] == id)
            .unwrap();
        assert_eq!(annotation["text"].text(), text);
        assert_eq!(annotation["x"].f64(), Some(84.0));
        assert_eq!(annotation["y"].f64(), Some(115.0));
        assert_eq!(annotation["target_card_id"].text(), "card1");
        assert_eq!(annotation["relation"].text(), "overlap");
    }

    let other = completed(f.cli(&[
        "sticker",
        "add",
        "--canvas",
        "second",
        "--text",
        "另一个画板",
        "--x",
        "-240",
        "--y",
        "62",
    ]));
    assert_eq!(
        store.scene(Some("second")).unwrap()["sketches"].array(),
        &[other]
    );
    assert!(
        !store.delete_sticker(Some("atlas"), "arrow").unwrap()["changed"]
            .as_bool()
            .unwrap()
    );
    assert!(
        store.delete_sticker(Some("atlas"), id.text()).unwrap()["changed"]
            .as_bool()
            .unwrap()
    );
    assert!(
        !store.delete_sticker(Some("atlas"), id.text()).unwrap()["changed"]
            .as_bool()
            .unwrap()
    );
    assert_eq!(
        store.scene(Some("atlas")).unwrap()["sketches"].array(),
        native
    );
    for output in [
        completed(f.cli(&["marks", "--canvas", "atlas"])),
        completed(f.cli(&["board", "doctor", "--board", "atlas"])),
    ] {
        assert!(
            output["sketch_annotations"]
                .array()
                .iter()
                .all(|row| &row["id"] != id)
        );
    }
    assert_eq!(setting("canvas.sketches.v1").unwrap(), shared);
    assert_eq!(store.info().unwrap()["schema_version"].i64(), Some(1));
}

#[test]
fn card_obsidian_cli_streams_or_writes_the_exact_utf8_note() {
    let f = Fixture::new();
    let expected = atlas_core::export_single_card_obsidian(&f.store(), "card1").unwrap();
    let output = f.cli(&["export-card-obsidian", "--id", "card1"]);
    assert!(output.status.success());
    assert!(output.stderr.is_empty());
    assert_eq!(output.stdout, expected.as_bytes());

    let path = f.0.join("card.md");
    let output = f.cli(&[
        "export-card-obsidian",
        "--id",
        "card1",
        "--output",
        path.to_str().unwrap(),
    ]);
    assert!(output.status.success());
    assert!(output.stdout.is_empty() && output.stderr.is_empty());
    assert_eq!(fs::read(path).unwrap(), expected.as_bytes());
}

#[test]
fn card_obsidian_cli_reports_missing_arguments_and_unknown_cards() {
    let f = Fixture::new();
    for (args, message) in [
        (vec!["export-card-obsidian"], "--id is required"),
        (vec!["export-card-obsidian", "--id", ""], "--id requires"),
        (
            vec!["export-card-obsidian", "--id", "absent"],
            "Card not found",
        ),
    ] {
        let output = f.cli(&args);
        assert!(!output.status.success());
        assert!(output.stdout.is_empty());
        assert!(String::from_utf8_lossy(&output.stderr).contains(message));
    }
    let output = Command::new(env!("CARGO_BIN_EXE_atlas-rs"))
        .args(["export-card-obsidian", "--id", "card1"])
        .output()
        .unwrap();
    assert!(!output.status.success());
    assert!(String::from_utf8_lossy(&output.stderr).contains("--workspace is required"));
}

#[test]
fn obsidian_cli_and_http_export_the_same_portable_notes() {
    use atlas_core::archive::extract;
    let f = Fixture::new();
    let output = Fixture(f.0.with_extension("exports"));
    fs::create_dir(&output.0).unwrap();
    let db = f.db();
    db.batch(r#"
        INSERT INTO workspace_settings VALUES ('board.title.board1','"图 / 谱"',1,'2026-01-01'),
            ('view.board.review.board','{"target_id":"board1","kind":"note","note":"Board review"}',1,'2026-01-01'),
            ('view.board.review.region','{"target_id":"region","kind":"question","note":"Region review"}',1,'2026-01-01'),
            ('view.board.review.card','{"target_id":"doc-card","kind":"question","note":"First line\nNext line"}',1,'2026-01-01'),
            ('view.board.review.done','{"target_id":"doc-card","kind":"risk","note":"Obsolete","resolved":true}',1,'2026-01-01');
        UPDATE canvas_view SET title='../CON:?' WHERE id='second';
        UPDATE content_node SET title='标记 / [] | :' WHERE id IN ('n1','n2');
        UPDATE placement SET id='12345678-1000-4000-8000-000000000001' WHERE id='card1';
        UPDATE placement SET id='12345678-1000-4000-8000-000000000002' WHERE id='card2';
        UPDATE workspace_settings SET value_json=json_set(value_json,'$.target_id','12345678-1000-4000-8000-000000000001')
            WHERE key='view.board.review.mark0';
    "#).unwrap();
    let body = format!(
        "![](atlas-image:{ASSET})\n![](assets/ba/{ASSET})\n![[assets/ba/{ASSET}|figure]]\n[[Journal]]\n[File](../assets/ba/{ASSET})\n`![](assets/ba/{ASSET})`\n~~~md\n![](assets/ba/{ASSET})\n~~~\n![Remote](https://example.org/assets/ba/{ASSET})"
    );
    db.query(
        "UPDATE draft SET body_text=? WHERE id='draft1'",
        &[body.into()],
    )
    .unwrap();

    let vault = output.0.join("Vault");
    fs::create_dir(&vault).unwrap();
    let zip = output.0.join("Vault.ZIP");
    for dest in [&vault, &zip] {
        let result = f.cli(&["export-obsidian", "--output", dest.to_str().unwrap()]);
        assert!(
            result.status.success(),
            "{}",
            String::from_utf8_lossy(&result.stderr)
        );
        let summary = parse(&result.stdout);
        for (key, count) in [("board_count", 2), ("card_count", 4), ("asset_count", 1)] {
            assert_eq!(summary[key].i64(), Some(count));
        }
        assert_eq!(summary["output"].text(), dest.to_str().unwrap());
    }
    let app = App::new(f.store(), Plugins::for_workspace(&f.0));
    let response = app.api("GET", "/api/export/obsidian", &Json::Null).unwrap();
    assert_eq!(response.mime, "application/zip");
    assert!(response.headers.contains(&(
        "Content-Disposition",
        r#"attachment; filename="living-atlas-obsidian-vault.zip""#
    )));
    let http = output.0.join("download.zip");
    fs::write(&http, response.bytes).unwrap();

    for archive in [zip, http] {
        let unpacked = archive.with_extension("extracted");
        fs::create_dir(&unpacked).unwrap();
        extract(&archive, &unpacked).unwrap();
        let readme = fs::read_to_string(unpacked.join("README.md")).unwrap();
        assert!(readme.starts_with("---\ntitle: \"Studio\"\nexported_at: \""));
        assert!(readme.contains("Boards: 2 · Cards: 4 · Assets: 1"));
        assert!(readme.contains("[[Boards/01-图-谱|图 / 谱]]"));
        assert!(readme.contains("[[Boards/02-con|../CON:?]]"));
        for (folder, count) in [("Boards", 2), ("Cards", 4), ("assets", 1)] {
            let expected = fs::read_dir(vault.join(folder))
                .unwrap()
                .map(|f| f.unwrap().file_name())
                .collect::<Vec<_>>();
            assert_eq!(expected.len(), count);
            assert_eq!(fs::read_dir(unpacked.join(folder)).unwrap().count(), count);
            for name in expected {
                assert_eq!(
                    fs::read(vault.join(folder).join(&name)).unwrap(),
                    fs::read(unpacked.join(folder).join(name)).unwrap()
                );
            }
        }
    }
    let board = fs::read_to_string(vault.join("Boards/01-图-谱.md")).unwrap();
    for fragment in [
        "type: living-atlas-board",
        "id: \"board1\"",
        "## Renamed group",
        "updated_at: \"2026-01-01\"",
        "[[Cards/标记-12345678-1|标记 / ［］ ｜ :]]",
        "[[Cards/标记-12345678-1-2|",
        "> [!note]\n> Board review",
        "> [!question]\n> Region review",
        "> [!warning]\n> 确认边界",
    ] {
        assert!(board.contains(fragment), "{fragment}");
    }
    let first = fs::read_to_string(vault.join("Cards/标记-12345678-1.md")).unwrap();
    for fragment in [
        "region: \"Renamed group\"",
        "board: \"图 / 谱\"",
        "status: [",
        "tags: [",
        "## Links\n\n- [[Cards/标记-12345678-1-2|",
    ] {
        assert!(first.contains(fragment), "{fragment}");
    }
    let second = fs::read_to_string(vault.join("Boards/02-con.md")).unwrap();
    let embed = format!("![[assets/{ASSET}.png]]");
    assert_eq!(second.matches(&embed).count(), 3); // Two explicit references and an imported filename alias.
    for fragment in [
        "[[Journal]]",
        "> [!question]\n> First line\n> Next line",
        &format!("![[assets/{ASSET}.png|figure]]"),
        &format!("[File](../assets/{ASSET}.png)"),
        &format!("`![](assets/ba/{ASSET})`"),
        &format!("~~~md\n![](assets/ba/{ASSET})\n~~~"),
        &format!("![Remote](https://example.org/assets/ba/{ASSET})"),
    ] {
        assert!(second.contains(fragment), "{fragment}");
    }
    assert!(!second.contains("Obsolete"));
    assert_eq!(
        fs::read(vault.join(format!("assets/{ASSET}.png"))).unwrap(),
        b"abc"
    );
}

#[test]
fn obsidian_rejects_unsafe_destinations_and_damaged_assets_without_partial_files() {
    use atlas_core::export_obsidian::{export_obsidian_vault, export_obsidian_vault_zip};
    let f = Fixture::new();
    let output = Fixture(f.0.with_extension("exports"));
    fs::create_dir(&output.0).unwrap();
    let store = f.store();
    for dest in [&f.0, &f.0.join("vault"), &f.0.join("vault.zip")] {
        assert!(export_obsidian_vault(&store, dest).is_err());
    }
    let existing = output.0.join("existing");
    fs::create_dir(&existing).unwrap();
    fs::write(existing.join("keep"), b"original").unwrap();
    assert!(export_obsidian_vault(&store, &existing).is_err());
    assert_eq!(fs::read(existing.join("keep")).unwrap(), b"original");
    #[cfg(unix)]
    {
        let alias = output.0.join("alias");
        std::os::unix::fs::symlink(&f.0, &alias).unwrap();
        assert!(export_obsidian_vault(&store, &alias.join("vault.zip")).is_err());
        assert!(export_obsidian_vault(&store, &alias).is_err());
    }
    fs::write(f.0.join("assets/ba").join(ASSET), b"bad").unwrap();
    for name in ["Vault", "Vault.zip"] {
        let dest = output.0.join(name);
        assert!(export_obsidian_vault(&store, &dest).is_err());
        assert!(!dest.exists());
    }
    assert!(export_obsidian_vault_zip(&store).is_err());
    assert!(!fs::read_dir(&output.0).unwrap().any(|f| {
        f.unwrap()
            .file_name()
            .to_string_lossy()
            .starts_with(".atlas-")
    }));
}

#[test]
fn obsidian_keeps_named_boards_loose_cards_and_media_on_their_own_notes() {
    let f = Fixture::new();
    let db = f.db();
    db.batch(r#"
        INSERT INTO workspace_settings VALUES ('board.title.board1','"Alpha"',1,'2026-01-01'),
            ('board.canvas.board2','"atlas"',1,'2026-01-01'), ('board.title.board2','"Beta"',1,'2026-01-01');
        UPDATE placement SET reader_state_json=json_set(reader_state_json,'$.board_id','board2') WHERE id='card2';
        INSERT INTO placement(id,view_id,target_kind,content_id,x,y,width,height,display_mode)
            VALUES ('loose','atlas','content','n3',0,0,248,116,'reading');
    "#).unwrap();
    let video = b"video fixture";
    let sha = atlas_core::sha256::hex(video);
    fs::write(f.0.join("assets/clip.mp4"), video).unwrap();
    db.query(
        "UPDATE draft SET body_text=? WHERE id='draft1'",
        &["```atlas-media\nkind: video\nsrc: clip.mp4\nposter: assets/flat.png\n```".into()],
    )
    .unwrap();
    let output = Fixture(f.0.with_extension("exports"));
    let summary = atlas_core::write_obsidian_vault_dir(&f.store(), &output.0).unwrap();
    assert_eq!(
        (summary.board_count, summary.card_count, summary.asset_count),
        (4, 5, 3)
    );
    let read = |stem: &str| fs::read_to_string(output.0.join("Boards").join(stem)).unwrap();
    let alpha = read("01-alpha.md");
    assert!(alpha.contains("|Card One]]") && !alpha.contains("|Card Two]]"));
    let beta = read("02-beta.md");
    assert!(beta.contains("|Card Two]]") && !beta.contains("|Card One]]"));
    let loose = read("03-review.md");
    assert!(loose.contains("## Ungrouped"));
    assert!(loose.contains(&format!("![[assets/{sha}.mp4]]")));
    assert!(loose.contains(&format!("src: ../assets/{sha}.mp4")));
    assert_eq!(
        fs::read(output.0.join(format!("assets/{sha}.mp4"))).unwrap(),
        video
    );
}

#[test]
fn outline_orders_direct_placements_and_aggregates_filtered_open_reviews_read_only() {
    let fixture = Fixture::new();
    fixture.db().batch(r#"
        UPDATE content_node SET title='**Card** One · note_id_key' WHERE id='n1';
        UPDATE content_node SET title='河床 Sample' WHERE id='n2';
        UPDATE workspace_settings SET value_json='"Field 记录"' WHERE key='region.title.region';
        INSERT INTO region(id,view_id,x,y,width,height) VALUES
            ('outline.loose','atlas',40,10,300,200), ('ahead','atlas',-90,30,300,200);
        INSERT INTO placement(id,view_id,target_kind,content_id,parent_region_id,x,y,width,height,display_mode,reader_state_json) VALUES
            ('upper','atlas','content','n2','region',120,0,200,100,'overview','{}'),
            ('left','atlas','content','n2','region',-25,100,200,100,'overview','{}'),
            ('last','atlas','content','n2',NULL,-100,50,200,100,'overview','{}'),
            ('first','atlas','content','n1',NULL,100,0,200,100,'overview','{"tags":[{"name":"Fieldwork"},{"name":"石英"},{"name":"ガラス"}]}');
        UPDATE placement SET reader_state_json=json_insert(reader_state_json,'$.tags[#]',json('{"name":"风险","color":"terracotta"}'))
            WHERE id='card1';
        INSERT INTO workspace_settings VALUES
            ('view.board.review.region','{"target_id":"region","resolved":false}',1,'2026'),
            ('view.board.review.closed','{"target_id":"upper","resolved":true}',1,'2026'),
            ('view.board.review.extra','{"target_id":"card1","resolved":false}',1,'2026'),
            ('view.board.review.loose','{"target_id":"first","resolved":false}',1,'2026'),
            ('view.board.review.other','{"target_id":"other","resolved":false}',1,'2026'),
            ('view.board.review.gone','{"target_id":"gone","resolved":false}',1,'2026');
    "#).unwrap();
    let path = fixture.0.join("workspace.sqlite");
    let before = fs::read(&path).unwrap();
    let read = |query: &str| completed(fixture.cli(&["outline", "--query", query]));
    let full = completed(fixture.cli(&["outline", "--board", "atlas"]));
    assert_eq!(read(" \n"), full);
    assert_eq!(full["region_count"].i64(), Some(4));
    assert_eq!(full["card_count"].i64(), Some(6));
    assert_eq!(full["open_review_count"].i64(), Some(4));
    let sections = full["sections"].array();
    let ids = |rows: &[Json]| {
        rows.iter()
            .map(|row| row["id"].text().to_owned())
            .collect::<Vec<_>>()
    };
    assert_eq!(
        ids(sections),
        [
            "region",
            "outline.loose",
            "ahead",
            "child-region",
            "outline.loose."
        ]
    );
    assert_eq!(
        ids(sections[0]["cards"].array()),
        ["upper", "left", "card1"]
    );
    assert_eq!(ids(sections[3]["cards"].array()), ["card2"]);
    assert_eq!(ids(sections[4]["cards"].array()), ["first", "last"]);
    assert_eq!(sections[4]["region_id"], Json::Null);
    assert_eq!(sections[0]["open_review_count"].i64(), Some(3));
    assert_eq!(sections[0]["cards"].array()[2], Json::parse(r#"{
        "id":"card1", "title":"Card One · note_id_key", "status":"风险", "tags":["未定稿","核心","风险"], "open_review_count":2
    }"#).unwrap());
    assert_eq!(sections[4]["cards"].array()[0]["status"], Json::Null);

    for (query, section_ids, card_ids, counts) in [
        (
            "",
            vec!["region", "outline.loose."],
            vec!["card1", "first"],
            vec![3, 1],
        ),
        (
            " ｆＩＥＬＤ ",
            vec!["region", "outline.loose."],
            vec!["card1", "first"],
            vec![3, 1],
        ),
        ("记录", vec!["region"], vec!["card1"], vec![3]),
        ("Card One", vec!["region"], vec!["card1"], vec![3]),
        ("rIsK", vec!["region"], vec!["card1"], vec![3]),
        ("未分组卡片", vec!["outline.loose."], vec!["first"], vec![1]),
        ("河床", vec![], vec![], vec![]),
    ] {
        let result = completed(fixture.cli(&["outline", "--only-open-reviews", "--query", query]));
        let sections = result["sections"].array();
        assert_eq!(ids(sections), section_ids, "{query}");
        assert_eq!(
            sections
                .iter()
                .flat_map(|s| ids(s["cards"].array()))
                .collect::<Vec<_>>(),
            card_ids,
            "{query}"
        );
        assert_eq!(
            sections
                .iter()
                .map(|s| s["open_review_count"].i64().unwrap())
                .collect::<Vec<_>>(),
            counts,
            "{query}"
        );
        assert_eq!(
            result["region_count"].i64(),
            Some(i64::from(section_ids.contains(&"region")))
        );
        assert_eq!(result["card_count"].i64(), Some(card_ids.len() as i64));
        assert_eq!(result["open_review_count"].i64(), Some(counts.iter().sum()));
    }
    for query in ["", "Untitled"] {
        let direct = completed(fixture.cli(&[
            "outline",
            "--board",
            "second",
            "--only-open-reviews",
            "--query",
            query,
        ]));
        assert_eq!(ids(direct["sections"].array()), ["other"]);
        assert!(direct["sections"].array()[0]["cards"].array().is_empty());
        assert_eq!(direct["open_review_count"].i64(), Some(1));
    }

    for (query, regions, cards, reviews, matched_ids) in [
        ("记录", 1, 3, 3, vec!["upper", "left", "card1"]),
        (
            " ｆＩＥＬＤ ",
            1,
            4,
            4,
            vec!["upper", "left", "card1", "first"],
        ),
        ("SaMp", 2, 4, 1, vec!["upper", "left", "card2", "last"]),
        ("河床", 2, 4, 1, vec!["upper", "left", "card2", "last"]),
        ("石英", 0, 1, 1, vec!["first"]),
        ("ｶﾞﾗｽ", 0, 1, 1, vec!["first"]),
        ("ｶﾗｽ", 0, 0, 0, vec![]),
        ("风险", 1, 1, 3, vec!["card1"]),
        ("rIsK", 1, 1, 3, vec!["card1"]),
        ("排除范围正文", 0, 0, 0, vec![]),
    ] {
        let result = read(query);
        assert_eq!(result["region_count"].i64(), Some(regions), "{query}");
        assert_eq!(result["card_count"].i64(), Some(cards), "{query}");
        assert_eq!(result["open_review_count"].i64(), Some(reviews), "{query}");
        assert_eq!(
            result["sections"]
                .array()
                .iter()
                .flat_map(|s| ids(s["cards"].array()))
                .collect::<Vec<_>>(),
            matched_ids,
            "{query}"
        );
    }
    assert!(
        !fixture
            .cli(&["outline", "--board", "missing"])
            .status
            .success()
    );
    assert!(
        !fixture
            .cli(&["outline", "--board", "reading"])
            .status
            .success()
    );
    assert_eq!(fs::read(path).unwrap(), before);
}

#[test]
fn outline_format_defaults_to_json_and_exports_the_filtered_markdown() {
    let fixture = Fixture::new();
    let default = fixture.cli(&["outline"]);
    assert!(default.status.success());
    let explicit = fixture.cli(&["outline", "--format", "json"]);
    assert!(explicit.status.success());
    assert_eq!(default.stdout, explicit.stdout);
    assert_eq!(completed(default)["card_count"].i64(), Some(2));

    let markdown = fixture.cli(&[
        "outline",
        "--format",
        "markdown",
        "--only-open-reviews",
        "--query",
        "Card",
    ]);
    assert!(markdown.status.success());
    assert_eq!(
        String::from_utf8(markdown.stdout).unwrap(),
        concat!(
            "# Review\n\n1 region · 1 card · 1 open review · Filter “Card” · Open reviews only\n\n",
            "## Renamed group · 1 open review\n\n- Card One · 未定稿, 核心 · 1 open review\n"
        )
    );
    let other = fixture.cli(&[
        "outline", "--board", "second", "--format", "markdown", "--query", "absent",
    ]);
    assert!(other.status.success());
    assert_eq!(
        String::from_utf8(other.stdout).unwrap(),
        "# Reference\n\n0 regions · 0 cards · 0 open reviews · Filter “absent”\n"
    );
    let invalid = fixture.cli(&["outline", "--format", "html"]);
    assert!(!invalid.status.success());
    assert!(invalid.stdout.is_empty());
    assert!(String::from_utf8_lossy(&invalid.stderr).contains("--format must be json or markdown"));
}

#[test]
fn outline_defaults_to_active_canvas_and_falls_back_to_atlas() {
    let fixture = Fixture::new();
    fixture
        .db()
        .batch(
            r#"UPDATE workspace_settings SET value_json='"second"' WHERE key='view.activeCanvas';"#,
        )
        .unwrap();
    let active = completed(fixture.cli(&["outline"]));
    assert_eq!(
        active,
        completed(fixture.cli(&["outline", "--board", "second"]))
    );
    assert_eq!(active["sections"].array().len(), 1);
    assert_eq!(active["sections"].array()[0]["region_id"].text(), "other");
    assert_eq!(active["open_review_count"].i64(), Some(0));
    fixture
        .db()
        .batch(
            r#"UPDATE workspace_settings SET value_json='"stale"' WHERE key='view.activeCanvas';
        INSERT INTO canvas_view(id,title) VALUES ('empty','Empty');"#,
        )
        .unwrap();
    assert_eq!(
        completed(fixture.cli(&["outline"])),
        completed(fixture.cli(&["outline", "--board", "atlas"]))
    );
    let empty = completed(fixture.cli(&["outline", "--board", "empty"]));
    assert_eq!(
        empty,
        Json::parse(r#"{"region_count":0,"card_count":0,"open_review_count":0,"sections":[]}"#)
            .unwrap()
    );
}

#[test]
fn tags_inventory_scopes_live_cards_and_matches_mcp_without_sqlite_writes() {
    let fixture = Fixture::new();
    let db = fixture.db();
    db.batch(r#"
        INSERT INTO canvas_view(id,title) VALUES ('empty','Empty');
        UPDATE canvas_view SET title='Field
        notes' WHERE id='atlas';
        UPDATE placement SET reader_state_json='{"tags":[{"name":"Shared"},{"name":"alpha"},{"name":"待确认"},{"name":"Pending"},{"name":"风险"}]}' WHERE id='card1';
        UPDATE placement SET reader_state_json='{"tags":[{"name":"Shared"},{"name":"Alpha"},{"name":"已确认"},{"name":"__layout"},{"name":"Internal:state"}]}' WHERE id='card2';
        UPDATE content_node SET deleted_at='2026-01-02' WHERE id='n3';
        INSERT INTO placement(id,view_id,target_kind,content_id,x,y,width,height,display_mode,reader_state_json)
            VALUES ('deleted','atlas','content','n3',1,1,100,100,'reading','{"tags":[{"name":"Deleted"}]}');
        UPDATE placement SET reader_state_json='{"tags":[{"name":"Other canvas"}]}' WHERE id='doc-card';
        UPDATE workspace_settings SET value_json='"empty"' WHERE key='view.activeCanvas';
    "#).unwrap();
    let data_version = || db.one("PRAGMA data_version", &[]).unwrap().unwrap();
    let before = data_version();
    let path = fixture.0.join("workspace.sqlite");
    let bytes = fs::read(&path).unwrap();
    for (canvas, expected) in [
        (
            None,
            "# Board Tags — Empty\n\nTagged cards: 0 · Unique custom tags: 0\n\nNo tags on this board.\n",
        ),
        (
            Some("atlas"),
            concat!(
                "# Board Tags — Field notes\n\nTagged cards: 2 · Unique custom tags: 3\n\n",
                "## Statuses\n\n- pending: 1\n- final: 1\n- risk: 1\n\n## Custom Tags\n\n- #Shared (2)\n- #Alpha (1)\n- #alpha (1)\n"
            ),
        ),
    ] {
        let mut args = vec!["tags"];
        let mut arguments = Json::object([]);
        if let Some(canvas) = canvas {
            args.extend(["--canvas", canvas]);
            arguments.set("canvas_id", canvas).unwrap();
        }
        let default = fixture.cli(&args);
        assert!(default.status.success());
        let report = parse(&default.stdout);
        assert_eq!(report["canvas_id"].text(), canvas.unwrap_or("empty"));
        if canvas.is_some() {
            assert_eq!(report["custom_tags"], Json::parse(r#"[{"name":"Shared","card_count":2,"card_ids":["card1","card2"]},{"name":"Alpha","card_count":1,"card_ids":["card2"]},{"name":"alpha","card_count":1,"card_ids":["card1"]}]"#).unwrap());
        } else {
            assert_eq!(report["custom_tags"], Json::Array(vec![]));
            assert_eq!(report["status_counts"], Json::object([]));
        }
        for format in ["json", "markdown"] {
            let cli = fixture.cli(&[args.as_slice(), &["--format", format]].concat());
            assert!(cli.status.success());
            arguments.set("format", format).unwrap();
            let reply = mcp_reply(&fixture, "list_board_tags", arguments.clone());
            assert_eq!(reply["result"]["isError"].as_bool(), Some(false));
            let text = reply["result"]["content"].array()[0]["text"].text();
            if format == "markdown" {
                assert_eq!(cli.stdout, expected.as_bytes());
                assert_eq!(text.as_bytes(), cli.stdout);
            } else {
                assert_eq!(cli.stdout, default.stdout);
                assert_eq!(Json::parse(text).unwrap()["result"], report);
            }
        }
    }
    let invalid = fixture.cli(&["tags", "--format", "html"]);
    assert!(!invalid.status.success());
    assert!(invalid.stdout.is_empty());
    assert_eq!(invalid.stderr, b"--format must be json or markdown\n");
    let invalid = mcp_reply(
        &fixture,
        "list_board_tags",
        Json::object([("format", "html".into())]),
    );
    assert_eq!(invalid["error"]["code"].i64(), Some(-32602));
    for canvas in ["reading", "missing"] {
        assert_eq!(
            fixture.cli(&["tags", "--canvas", canvas]).stderr,
            b"Board not found\n"
        );
    }
    assert_eq!(before, data_version());
    assert_eq!(bytes, fs::read(path).unwrap());

    db.batch("DELETE FROM workspace_settings WHERE key='view.activeCanvas'")
        .unwrap();
    assert_eq!(
        completed(fixture.cli(&["tags"]))["canvas_id"].text(),
        "atlas"
    );
}
