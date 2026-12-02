use super::*;
use crate::workspaces::{activate, checked_path};
use atlas_core::{sha256::hex_reader, sqlite::Connection};
use base64::{Engine, engine::general_purpose::STANDARD};
use flate2::{Compression, read::MultiGzDecoder, write::GzEncoder};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    io::{self, Read},
};

const DB: &str = "workspace.sqlite";
const GZIP: &str = "workspace.sqlite.gz";
const ASSET_LIMIT: u64 = 45 * 1024 * 1024;
type SyncResult<T> = Result<T, String>;

fn uuid(value: &str) -> bool {
    value.len() == 36
        && value.bytes().enumerate().all(|(i, b)| {
            if matches!(i, 8 | 13 | 18 | 23) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit() && !b.is_ascii_uppercase()
            }
        })
}
fn hash(value: &str) -> bool {
    value.len() == 64
        && value
            .bytes()
            .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
}
fn asset_name(digest: &str) -> SyncResult<String> {
    if !hash(digest) {
        return Err("Invalid asset digest".into());
    }
    Ok(format!("assets/{}/{}", &digest[..2], digest))
}
fn asset_digest(path: &str) -> SyncResult<&str> {
    let digest = path.rsplit('/').next().unwrap_or("");
    if asset_name(digest)? != path {
        return Err("Invalid asset path".into());
    }
    Ok(digest)
}

fn new_stage(base: &Path, prefix: &str) -> SyncResult<(String, PathBuf)> {
    let id = format!("{prefix}{}", Store::new_id().map_err(message)?);
    let path = checked_path(base, &format!("staging/{id}"))?;
    fs::create_dir_all(path.parent().unwrap()).map_err(message)?;
    fs::create_dir(&path).map_err(message)?;
    Ok((id, path))
}
fn stage_dir(base: &Path, id: &str, prefix: &str) -> SyncResult<PathBuf> {
    if !id.strip_prefix(prefix).is_some_and(uuid) {
        return Err("Invalid stage ID".into());
    }
    let path = checked_path(base, &format!("staging/{id}"))?;
    if !path.is_dir() {
        return Err("Missing sync stage".into());
    }
    Ok(path)
}

#[tauri::command]
pub(super) async fn atlas_github_open_token_page(app: tauri::AppHandle) -> SyncResult<()> {
    #[cfg(target_os = "android")]
    {
        app.state::<AndroidFiles>()
            .0
            .run_mobile_plugin_async::<()>("openTokenPage", json!({}))
            .await
            .map_err(message)
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = app;
        Err("Use the token link in the browser".into())
    }
}

#[tauri::command]
pub(super) async fn atlas_github_token_get(app: tauri::AppHandle) -> SyncResult<String> {
    let path = checked_path(&root(&app)?, "github-sync.token")?;
    #[cfg(unix)]
    if path.exists() {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).map_err(message)?;
    }
    match fs::read_to_string(path) {
        Ok(s) => Ok(s.trim().into()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(message(e)),
    }
}
fn save_token(base: &Path, token: &str) -> SyncResult<bool> {
    let target = checked_path(base, "github-sync.token")?;
    let token = token.trim();
    if token.is_empty() {
        if target.exists() {
            fs::remove_file(target).map_err(message)?;
        }
    } else {
        let tmp = base.join(Store::new_id().map_err(message)?);
        let mut options = File::options();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut f = options.open(&tmp).map_err(message)?;
        let result = f.write_all(token.as_bytes()).and_then(|()| f.sync_all());
        drop(f);
        if let Err(e) = result.and_then(|()| fs::rename(&tmp, target)) {
            let _ = fs::remove_file(tmp);
            return Err(message(e));
        }
    }
    Ok(true)
}
#[tauri::command]
pub(super) async fn atlas_github_token_set(
    app: tauri::AppHandle,
    token: String,
) -> SyncResult<bool> {
    save_token(&root(&app)?, &token)
}

#[derive(Debug, PartialEq, Serialize, Deserialize)]
struct Asset {
    path: String,
    sha256: String,
    bytes: u64,
    media_type: String,
}

type AssetCatalog = BTreeMap<String, (Asset, String)>;

fn catalog(db: &Connection) -> SyncResult<AssetCatalog> {
    let mut assets = BTreeMap::new();
    let rows = db.query("SELECT sha256, relative_path, byte_count, media_type, status FROM asset ORDER BY sha256", &[]).map_err(message)?;
    for row in rows {
        let sha = row["sha256"].text();
        let relative = row["relative_path"].text();
        let media = row["media_type"].text();
        if row["status"].text() != "ready" {
            return Err("missingAsset".into());
        }
        if !safe_relative(relative)
            || !relative.starts_with("assets/")
            || !(1..=128).contains(&media.chars().count())
        {
            return Err("invalidManifest".into());
        }
        let asset = Asset {
            path: asset_name(sha)?,
            sha256: sha.into(),
            bytes: row["byte_count"]
                .i64()
                .and_then(|v| v.try_into().ok())
                .ok_or("Invalid asset size")?,
            media_type: media.into(),
        };
        assets.insert(sha.to_owned(), (asset, relative.into()));
    }
    Ok(assets)
}

fn portable_snapshot(store: &Store, path: &Path) -> SyncResult<()> {
    store.scrubbed_snapshot(path).map_err(message)?;
    let db = Connection::open(path, false).map_err(message)?;
    Store::verify_schema_v1(&db).map_err(message)?;
    // Legacy Studio imports may use a filename alias. The Mac reader compares
    // the manifest's content-addressed path to the value inside SQLite.
    db.batch(
        "UPDATE workspace SET id=lower(id) WHERE id<>lower(id);
        UPDATE asset SET relative_path='assets/'||substr(sha256,1,2)||'/'||sha256
        WHERE relative_path<>('assets/'||substr(sha256,1,2)||'/'||sha256);",
    )
    .map_err(message)
}

fn local_asset(store: &Store, digest: &str) -> SyncResult<PathBuf> {
    let db = database(store.root())?;
    let row = db
        .one(
            "SELECT relative_path FROM asset WHERE status='ready' AND sha256=?",
            &[digest.into()],
        )
        .map_err(message)?
        .ok_or("missingAsset")?;
    let path = row["relative_path"].text();
    if !path.starts_with("assets/") {
        return Err("Invalid local asset path".into());
    }
    checked_path(store.root(), path)
}

fn digest(path: &Path) -> SyncResult<(u64, String)> {
    hex_reader(File::open(path).map_err(message)?).map_err(message)
}
fn verify(path: &Path, size: u64, sha: &str) -> SyncResult<()> {
    if fs::metadata(path).map_err(message)?.len() != size || digest(path)?.1 != sha {
        return Err("checksumMismatch".into());
    }
    Ok(())
}
fn database(path: &Path) -> SyncResult<Connection> {
    Connection::open(&path.join(DB), false).map_err(message)
}

fn prepare(base: &Path, store: &Store, markdown: bool) -> SyncResult<Value> {
    let (id, stage) = new_stage(base, "gh-push-")?;
    let result = (|| {
        let sqlite = stage.join(DB);
        portable_snapshot(store, &sqlite)?;
        let snapshot = Store::open(&stage).map_err(message)?;
        let (workspace_id, title) = snapshot.workspace_meta().map_err(message)?;
        let workspace_id = workspace_id.to_ascii_lowercase();
        if !uuid(&workspace_id) {
            return Err("Invalid workspace ID".into());
        }
        let mut boards = Vec::new();
        if markdown {
            fs::create_dir(stage.join("boards")).map_err(message)?;
        }
        let mut exports = snapshot.board_index().map_err(message)?;
        for canvas in snapshot.canvases().map_err(message)? {
            if !exports.iter().any(|b| b["canvas_id"] == canvas["id"]) {
                exports.push(Json::object([
                    ("board_id", canvas["id"].clone()),
                    ("canvas_id", canvas["id"].clone()),
                    ("title", canvas["title"].clone()),
                ]));
            }
        }
        for (index, board) in exports.iter().enumerate() {
            let title = board["title"].text();
            let slug = title
                .split(|c: char| !c.is_alphanumeric())
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join("-")
                .to_lowercase();
            let slug: String = slug.chars().take(60).collect();
            let file = format!(
                "boards/{:02}-{}.md",
                index + 1,
                if slug.is_empty() { "board" } else { &slug }
            );
            let id = board["board_id"].text();
            if markdown {
                fs::write(
                    stage.join(&file),
                    snapshot
                        .export_markdown_scoped(Some(id), false)
                        .map_err(message)?,
                )
                .map_err(message)?;
            }
            boards.push(json!({"id":id,"title":title,"file":file}));
        }

        let assets: Vec<_> = catalog(&database(&stage)?)?
            .into_values()
            .map(|(a, _)| a)
            .collect();
        let (db_bytes, db_sha256) = digest(&sqlite)?;
        let mut encoder = GzEncoder::new(
            File::create(stage.join(GZIP)).map_err(message)?,
            Compression::default(),
        );
        io::copy(&mut File::open(sqlite).map_err(message)?, &mut encoder).map_err(message)?;
        encoder.finish().map_err(message)?;
        let (gzip_bytes, gzip_sha256) = digest(&stage.join(GZIP))?;
        Ok(
            json!({"stage_id":id,"workspace_id":workspace_id,"title":title,"db_sha256":db_sha256,"db_bytes":db_bytes,"gzip_sha256":gzip_sha256,"gzip_bytes":gzip_bytes,"assets":assets,"board_inventory":boards,"boards":if markdown { &boards[..] } else { &[] }}),
        )
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(&stage);
    }
    result
}

#[tauri::command]
pub(super) async fn atlas_github_prepare_push(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    export_markdown: bool,
) -> SyncResult<String> {
    Ok(prepare(&root(&app)?, &project(&session)?.store, export_markdown)?.to_string())
}

#[tauri::command]
pub(super) async fn atlas_github_read_staged(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    stage_id: String,
    kind: String,
    path: String,
) -> SyncResult<String> {
    let stage = stage_dir(&root(&app)?, &stage_id, "gh-push-")?;
    let data = match kind.as_str() {
        "asset" => {
            let sha = asset_digest(&path)?;
            let db = database(&stage)?;
            let row = db
                .one(
                    "SELECT byte_count FROM asset WHERE status='ready' AND sha256=?",
                    &[sha.into()],
                )
                .map_err(message)?
                .ok_or("missingAsset")?;
            let size = row["byte_count"]
                .i64()
                .and_then(|n| u64::try_from(n).ok())
                .ok_or("Invalid asset size")?;
            if size > ASSET_LIMIT {
                return Err("largeAsset".into());
            }
            let source = local_asset(&project(&session)?.store, sha)?;
            let mut bytes = Vec::new();
            File::open(source)
                .map_err(message)?
                .take(ASSET_LIMIT + 1)
                .read_to_end(&mut bytes)
                .map_err(message)?;
            if bytes.len() as u64 != size || atlas_core::sha256::hex(&bytes) != sha {
                return Err("Asset checksum mismatch".into());
            }
            bytes
        }
        "stage" => fs::read(checked_path(&stage, &path)?).map_err(message)?,
        _ => return Err("Invalid sync file".into()),
    };
    Ok(STANDARD.encode(data))
}

#[tauri::command]
pub(super) async fn atlas_github_pull_begin(app: tauri::AppHandle) -> SyncResult<String> {
    Ok(new_stage(&root(&app)?, "gh-pull-")?.0)
}
#[tauri::command]
pub(super) async fn atlas_github_pull_write(
    app: tauri::AppHandle,
    stage_id: String,
    rel_path: String,
    chunk_base64: String,
    append: bool,
) -> SyncResult<bool> {
    let stage = stage_dir(&root(&app)?, &stage_id, "gh-pull-")?;
    if rel_path != GZIP {
        asset_digest(&rel_path)?;
    }
    if chunk_base64.len() > 700_000 {
        return Err("Invalid chunk length".into());
    }
    let bytes = STANDARD.decode(chunk_base64).map_err(message)?;
    let path = checked_path(&stage, &rel_path)?;
    fs::create_dir_all(path.parent().unwrap()).map_err(message)?;
    let mut file = File::options()
        .write(true)
        .create(!append)
        .truncate(!append)
        .append(append)
        .open(path)
        .map_err(message)?;
    if file.metadata().map_err(message)?.len() + bytes.len() as u64 > archive::LIMIT {
        return Err("File exceeds size limit".into());
    }
    file.write_all(&bytes).map_err(message)?;
    Ok(true)
}

#[derive(Deserialize)]
struct Database {
    path: String,
    sha256: String,
    bytes: u64,
    gzip_sha256: String,
    gzip_bytes: u64,
}
#[derive(Deserialize)]
struct ManifestBoard {
    file: Option<String>,
}

#[derive(Deserialize)]
struct Manifest {
    #[serde(rename = "title")]
    _title: String,
    #[serde(rename = "device_name")]
    _device_name: String,
    synced_at: String,
    #[serde(rename = "producer_app_version")]
    _producer_app_version: String,
    boards: Vec<ManifestBoard>,
    format_version: String,
    schema_version: u32,
    workspace_id: String,
    database: Database,
    assets: Vec<Asset>,
}

fn validate(stage: &Path, m: &Manifest) -> SyncResult<(Store, AssetCatalog)> {
    let d = &m.database;
    if m.format_version != "1.0"
        || m.schema_version != 1
        || !m.synced_at.ends_with('Z')
        || !uuid(&m.workspace_id)
        || d.path != GZIP
        || !(1..=archive::LIMIT).contains(&d.bytes)
        || !(1..=archive::LIMIT).contains(&d.gzip_bytes)
        || !hash(&d.sha256)
        || !hash(&d.gzip_sha256)
    {
        return Err("Invalid sync manifest".into());
    }
    let mut files = std::collections::HashSet::new();
    for board in &m.boards {
        let Some(file) = &board.file else { continue };
        if !safe_relative(file)
            || !file.starts_with("boards/")
            || !file.ends_with(".md")
            || file.split('/').count() != 2
            || !files.insert(file)
        {
            return Err("invalidManifest".into());
        }
    }
    let gz = checked_path(stage, GZIP)?;
    verify(&gz, d.gzip_bytes, &d.gzip_sha256)?;
    let sqlite = checked_path(stage, DB)?;
    let mut decoder = MultiGzDecoder::new(File::open(gz).map_err(message)?);
    let mut output = File::create(&sqlite).map_err(message)?;
    if io::copy(&mut (&mut decoder).take(d.bytes), &mut output).map_err(message)? != d.bytes
        || decoder.read(&mut [0]).map_err(message)? != 0
    {
        return Err("Invalid database length".into());
    }
    drop(output);
    verify(&sqlite, d.bytes, &d.sha256)?;
    let db = database(stage)?;
    db.batch("PRAGMA trusted_schema=OFF").map_err(message)?;
    Store::verify_schema_v1(&db).map_err(message)?;
    let store = Store::open(stage).map_err(message)?;
    let integrity = db.query("PRAGMA integrity_check", &[]).map_err(message)?;
    if integrity.len() != 1
        || integrity[0]["integrity_check"].text() != "ok"
        || !db
            .query("PRAGMA foreign_key_check", &[])
            .map_err(message)?
            .is_empty()
        || store.workspace_meta().map_err(message)?.0 != m.workspace_id
    {
        return Err("Invalid workspace database".into());
    }
    Store::scrub_settings(&db).map_err(message)?;
    let assets = catalog(&db)?;
    if assets
        .values()
        .any(|(asset, relative)| asset.path != *relative)
    {
        return Err("Asset manifest path differs from database".into());
    }
    let mut seen = std::collections::HashSet::new();
    for asset in &m.assets {
        if !seen.insert(&asset.sha256) || assets.get(&asset.sha256).map(|(a, _)| a) != Some(asset) {
            return Err("Asset manifest differs from database".into());
        }
    }
    if assets.len() != seen.len() {
        return Err("Incomplete asset manifest".into());
    }
    let staged_assets = checked_path(stage, "assets")?;
    if staged_assets.exists() {
        for prefix in fs::read_dir(staged_assets).map_err(message)? {
            let prefix = prefix.map_err(message)?;
            if !prefix.file_type().map_err(message)?.is_dir() {
                return Err("Invalid staged asset folder".into());
            }
            for entry in fs::read_dir(prefix.path()).map_err(message)? {
                let entry = entry.map_err(message)?;
                let path = format!(
                    "assets/{}/{}",
                    prefix.file_name().to_string_lossy(),
                    entry.file_name().to_string_lossy()
                );
                if !entry.file_type().map_err(message)?.is_file()
                    || !assets.contains_key(asset_digest(&path)?)
                {
                    return Err("Unexpected staged asset".into());
                }
            }
        }
    }
    Ok((store, assets))
}

#[tauri::command]
pub(super) async fn atlas_github_has_asset(
    session: State<'_, Session>,
    workspace_id: String,
    path: String,
    bytes: u64,
) -> SyncResult<bool> {
    let sha = asset_digest(&path)?;
    let Ok(app) = project(&session) else {
        return Ok(false);
    };
    if !app
        .store
        .workspace_meta()
        .map_err(message)?
        .0
        .eq_ignore_ascii_case(&workspace_id)
    {
        return Ok(false);
    }
    Ok(local_asset(&app.store, sha)
        .and_then(|path| verify(&path, bytes, sha))
        .is_ok())
}

// Resolve every manifest entry before installing any files or backing up a live workspace.
fn asset_copies(
    stage: &Path,
    target: &Path,
    assets: &AssetCatalog,
    existing: &AssetCatalog,
) -> SyncResult<Vec<(PathBuf, PathBuf)>> {
    let mut copies = Vec::new();
    for (asset, relative) in assets.values() {
        let staged = checked_path(stage, &asset.path)?;
        let destination = checked_path(target, relative)?;
        if staged.exists() {
            verify(&staged, asset.bytes, &asset.sha256)?;
        }
        if destination.exists() {
            verify(&destination, asset.bytes, &asset.sha256)?;
            continue;
        }
        let source = if staged.exists() {
            staged
        } else {
            let (_, old_path) = existing
                .get(&asset.sha256)
                .ok_or("Missing required asset")?;
            let path = checked_path(target, old_path)?;
            verify(&path, asset.bytes, &asset.sha256)?;
            path
        };
        copies.push((source, destination));
    }
    Ok(copies)
}

fn install_assets(copies: Vec<(PathBuf, PathBuf)>) -> SyncResult<()> {
    for (file, destination) in copies {
        fs::create_dir_all(destination.parent().unwrap()).map_err(message)?;
        let temp = destination.with_file_name(Store::new_id().map_err(message)?);
        let result = fs::copy(file, &temp).and_then(|_| fs::rename(&temp, &destination));
        if let Err(e) = result {
            let _ = fs::remove_file(temp);
            return Err(message(e));
        }
    }
    Ok(())
}

fn fingerprint(store: &Store, stage: &Path) -> SyncResult<String> {
    let snapshot = stage.join(Store::new_id().map_err(message)?);
    portable_snapshot(store, &snapshot)?;
    let result = digest(&snapshot);
    fs::remove_file(snapshot).map_err(message)?;
    Ok(result?.1)
}
fn apply(
    base: &Path,
    active: &mut Option<Workspace>,
    stage: &Path,
    m: &Manifest,
    mode: &str,
    new_id: bool,
    expected: Option<&str>,
) -> SyncResult<Value> {
    let (incoming, assets) = validate(stage, m)?;
    match mode {
        "new_workspace" => {
            let folder = Store::new_id().map_err(message)?;
            if new_id {
                database(stage)?
                    .query(
                        "UPDATE workspace SET id=?,origin_workspace_id=?,updated_at=strftime('%Y-%m-%dT%H:%M:%fZ','now') WHERE singleton=1",
                        &[folder.as_str().into(), m.workspace_id.as_str().into()],
                    )
                    .map_err(message)?;
            }
            let local = fingerprint(&incoming, stage)?;
            let dir = format!("workspaces/{folder}");
            let target = checked_path(base, &dir)?;
            fs::create_dir_all(target.parent().unwrap()).map_err(message)?;
            fs::create_dir(&target).map_err(message)?;
            let result = (|| {
                fs::create_dir(target.join("assets")).map_err(message)?;
                install_assets(asset_copies(stage, &target, &assets, &AssetCatalog::new())?)?;
                fs::rename(stage.join(DB), target.join(DB)).map_err(message)?;
                let mut meta = activate(base, active, &dir)?;
                meta["local_sha256"] = local.into();
                Ok(meta)
            })();
            if result.is_err() {
                let _ = fs::remove_dir_all(target);
            }
            result
        }
        "replace_active" if !new_id => {
            let workspace = active.as_mut().ok_or("Open a workspace")?;
            let store = &workspace.app.store;
            let (id, _) = store.workspace_meta().map_err(message)?;
            if !id.eq_ignore_ascii_case(&m.workspace_id) {
                return Err("syncWorkspaceChanged".into());
            }
            #[cfg(any(desktop, target_os = "android"))]
            if workspace.lan.is_some() {
                return Err("syncStopSharing".into());
            }
            if let Some(sha) = expected
                && fingerprint(store, stage)? != sha
            {
                return Err("syncWorkspaceChanged".into());
            }
            let copies = asset_copies(
                stage,
                store.root(),
                &assets,
                &catalog(&database(store.root())?)?,
            )?;
            let ts = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map_err(message)?
                .as_nanos();
            let backup = checked_path(base, &format!("sync-backups/{}-{ts}.zip", m.workspace_id))?;
            fs::create_dir_all(backup.parent().unwrap()).map_err(message)?;
            archive::export_studio_zip(store, &backup).map_err(message)?;
            install_assets(copies)?;
            // Store holds a path, not a live connection. SQLite's backup API commits
            // the replacement atomically and handles destination WAL/SHM itself.
            database(store.root())?
                .restore_from(&database(stage)?)
                .map_err(message)?;
            let reopened = Store::open(store.root()).map_err(message)?;
            let dir = reopened
                .root()
                .strip_prefix(base.canonicalize().map_err(message)?)
                .unwrap_or(reopened.root())
                .to_string_lossy()
                .replace('\\', "/");
            let (_, title) = reopened.workspace_meta().map_err(message)?;
            let local = fingerprint(&reopened, stage)?;
            *active = Some(Workspace::new(reopened));
            Ok(
                json!({"dir":dir,"workspace_id":m.workspace_id,"title":title,"backup_path":backup,"local_sha256":local}),
            )
        }
        _ => Err("Invalid pull mode".into()),
    }
}

#[tauri::command]
pub(super) async fn atlas_github_pull_apply(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    stage_id: String,
    manifest_json: String,
    mode: String,
    assign_new_id: bool,
    expected_local_sha256: Option<String>,
) -> SyncResult<String> {
    let base = root(&app)?;
    let stage = stage_dir(&base, &stage_id, "gh-pull-")?;
    let manifest = serde_json::from_str(&manifest_json).map_err(message)?;
    let mut active = session.project.lock().map_err(message)?;
    Ok(apply(
        &base,
        &mut active,
        &stage,
        &manifest,
        &mode,
        assign_new_id,
        expected_local_sha256.as_deref(),
    )?
    .to_string())
}

#[tauri::command]
pub(super) async fn atlas_github_stage_cleanup(
    app: tauri::AppHandle,
    stage_id: String,
) -> SyncResult<bool> {
    let prefix = if stage_id.starts_with("gh-pull-") {
        "gh-pull-"
    } else {
        "gh-push-"
    };
    fs::remove_dir_all(stage_dir(&root(&app)?, &stage_id, prefix)?).map_err(message)?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use atlas_core::sha256::hex;
    struct Fixture {
        base: PathBuf,
        store: Store,
        snapshot: Value,
        manifest: Value,
        stage: PathBuf,
    }
    impl Fixture {
        fn new() -> Self {
            let base = std::env::temp_dir().join(Store::new_id().unwrap());
            let store = Store::create(base.join("workspaces/local"), "Sample").unwrap();
            store
                .create_board_from_template("Review", "meeting-review", "en", true)
                .unwrap();
            let db = database(store.root()).unwrap();
            for key in [
                "Credential.provider",
                "secret.private",
                "CLI.Auth.test",
                "automation.permission.edit",
                "device.authorization.test",
                "view.keep",
            ] {
                db.query(
                    "INSERT INTO workspace_settings VALUES(?, ?, 1, 'now')",
                    &[key.into(), "\"offline-test-setting\"".into()],
                )
                .unwrap();
            }
            let data = b"asset";
            let sha = hex(data);
            let path = asset_name(&sha).unwrap();
            fs::create_dir_all(store.root().join(&path).parent().unwrap()).unwrap();
            fs::write(store.root().join(&path), data).unwrap();
            db.query(
                "INSERT INTO asset VALUES(?,5,'text/plain',?,'ready','now')",
                &[sha.into(), path.as_str().into()],
            )
            .unwrap();
            let snapshot = prepare(&base, &store, true).unwrap();
            let manifest = json!({"format_version":"1.0","schema_version":1,"workspace_id":snapshot["workspace_id"],"title":"Sample","device_name":"Android","synced_at":"2026-12-02T15:30:00Z","producer_app_version":"0.30.0",
                "database":{"path":GZIP,"bytes":snapshot["db_bytes"],"sha256":snapshot["db_sha256"],"gzip_bytes":snapshot["gzip_bytes"],"gzip_sha256":snapshot["gzip_sha256"]},"assets":snapshot["assets"],"boards":snapshot["boards"]});
            let (_, stage) = new_stage(&base, "gh-pull-").unwrap();
            fs::copy(
                base.join("staging")
                    .join(snapshot["stage_id"].as_str().unwrap())
                    .join(GZIP),
                stage.join(GZIP),
            )
            .unwrap();
            fs::create_dir_all(stage.join(&path).parent().unwrap()).unwrap();
            fs::write(stage.join(path), data).unwrap();
            Self {
                base,
                store,
                snapshot,
                manifest,
                stage,
            }
        }
        fn parsed(&self) -> Manifest {
            serde_json::from_value(self.manifest.clone()).unwrap()
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.base);
        }
    }
    fn setting_exists(db: &Connection, key: &str) -> bool {
        db.one(
            "SELECT 1 FROM workspace_settings WHERE key=?",
            &[key.into()],
        )
        .unwrap()
        .is_some()
    }

    #[test]
    fn edited_card_and_undo_history_travel_in_the_portable_snapshot() {
        let f = Fixture::new();
        let scene = f.store.scene(None).unwrap();
        let canvas = scene["canvas"]["id"].text();
        let original = f
            .store
            .create_sticky_note(canvas, "Log", "Original", 4., 6.)
            .unwrap();
        let edited = f
            .store
            .update_card_content(
                original["id"].text(),
                "Logbook",
                "Updated",
                original["content_revision"].i64(),
            )
            .unwrap();
        let snapshot = prepare(&f.base, &f.store, true).unwrap();
        let stage = f
            .base
            .join("staging")
            .join(snapshot["stage_id"].as_str().unwrap());
        let copy = Store::open(stage).unwrap();
        let card = || {
            copy.scene(Some(canvas)).unwrap()["cards"]
                .array()
                .iter()
                .find(|c| c["id"] == original["id"])
                .unwrap()
                .clone()
        };
        assert_eq!(card()["title"].text(), "Logbook");
        assert_eq!(card()["markdown"].text(), "Updated");
        copy.rollback_batch(edited["batch_id"].text()).unwrap();
        assert_eq!(card()["version_id"], original["version_id"]);
        assert_eq!(copy.info().unwrap()["schema_version"].i64(), Some(1));
    }

    #[test]
    fn disabling_readable_files_preserves_the_local_conflict_inventory() {
        let f = Fixture::new();
        let staged = prepare(&f.base, &f.store, false).unwrap();
        assert_eq!(staged["board_inventory"], f.snapshot["boards"]);
        assert!(!staged["board_inventory"].as_array().unwrap().is_empty());
        assert_eq!(staged["boards"], json!([]));
        let stage = f
            .base
            .join("staging")
            .join(staged["stage_id"].as_str().unwrap());
        assert!(!stage.join("boards").exists());
    }

    #[test]
    fn snapshot_is_scrubbed_and_matches_both_digests() {
        let f = Fixture::new();
        let bytes = fs::read(f.stage.join(GZIP)).unwrap();
        assert_eq!(&bytes[..3], &[0x1f, 0x8b, 8]);
        assert_eq!(hex(&bytes), f.snapshot["gzip_sha256"]);
        let mut inflated = Vec::new();
        MultiGzDecoder::new(&bytes[..])
            .read_to_end(&mut inflated)
            .unwrap();
        assert_eq!(hex(&inflated), f.snapshot["db_sha256"]);
        let stage = f
            .base
            .join("staging")
            .join(f.snapshot["stage_id"].as_str().unwrap());
        let db = database(&stage).unwrap();
        for key in [
            "Credential.provider",
            "secret.private",
            "CLI.Auth.test",
            "automation.permission.edit",
            "device.authorization.test",
        ] {
            assert!(!setting_exists(&db, key));
            assert!(setting_exists(&database(f.store.root()).unwrap(), key));
        }
        assert!(setting_exists(&db, "view.keep"));
        assert!(
            stage
                .join(f.snapshot["boards"][0]["file"].as_str().unwrap())
                .is_file()
        );
        assert_eq!(
            fingerprint(&f.store, &f.stage).unwrap(),
            f.snapshot["db_sha256"]
        );
    }

    #[test]
    fn replacement_verifies_assets_and_preserves_the_previous_workspace_in_a_backup() {
        let f = Fixture::new();
        let db = database(f.store.root()).unwrap();
        db.batch("PRAGMA journal_mode=WAL; UPDATE workspace SET title='Before pull'")
            .unwrap();
        let mut active = Some(Workspace::new(f.store.clone()));
        let old = fingerprint(&f.store, &f.stage).unwrap();
        let path = f
            .stage
            .join(f.manifest["assets"][0]["path"].as_str().unwrap());
        fs::write(&path, b"wrong").unwrap();
        assert!(
            apply(
                &f.base,
                &mut active,
                &f.stage,
                &f.parsed(),
                "replace_active",
                false,
                Some(&old)
            )
            .is_err()
        );
        assert_eq!(f.store.workspace_meta().unwrap().1, "Before pull");
        fs::remove_file(path).unwrap(); // Reuse the already verified local asset.
        let result = apply(
            &f.base,
            &mut active,
            &f.stage,
            &f.parsed(),
            "replace_active",
            false,
            Some(&old),
        )
        .unwrap();
        assert_eq!(result["title"], "Sample");
        assert_eq!(
            active.unwrap().app.store.workspace_meta().unwrap().1,
            "Sample"
        );
        assert_eq!(
            result["local_sha256"],
            fingerprint(&f.store, &f.stage).unwrap()
        );
        let recovered = f.base.join("recovered");
        fs::create_dir(&recovered).unwrap();
        archive::extract(
            Path::new(result["backup_path"].as_str().unwrap()),
            &recovered,
        )
        .unwrap();
        assert_eq!(
            Store::open(recovered).unwrap().workspace_meta().unwrap().1,
            "Before pull"
        );
    }

    #[test]
    fn pull_scrubs_remote_secrets_and_reidentifies_an_independent_copy() {
        let mut f = Fixture::new();
        // Model a third-party producer which included a setting in its valid snapshot.
        let raw = fs::read(f.store.root().join(DB)).unwrap();
        let mut encoder = GzEncoder::new(Vec::new(), Compression::default());
        encoder.write_all(&raw).unwrap();
        let gz = encoder.finish().unwrap();
        fs::write(f.stage.join(GZIP), &gz).unwrap();
        f.manifest["database"] = json!({"path":GZIP,"bytes":raw.len(),"sha256":hex(&raw),"gzip_bytes":gz.len(),"gzip_sha256":hex(&gz)});
        let mut active = None;
        let result = apply(
            &f.base,
            &mut active,
            &f.stage,
            &f.parsed(),
            "new_workspace",
            true,
            None,
        )
        .unwrap();
        assert_ne!(result["workspace_id"], f.manifest["workspace_id"]);
        assert!(uuid(result["workspace_id"].as_str().unwrap()));
        let ws = active.unwrap();
        let db = database(ws.app.store.root()).unwrap();
        assert!(!setting_exists(&db, "CLI.Auth.test"));
        assert!(setting_exists(&db, "view.keep"));
        assert_eq!(
            db.one("SELECT origin_workspace_id FROM workspace", &[])
                .unwrap()
                .unwrap()["origin_workspace_id"]
                .text(),
            f.manifest["workspace_id"]
        );
        assert_eq!(
            fs::read_to_string(f.base.join("recent-workspace")).unwrap(),
            result["dir"]
        );
        assert_eq!(
            result["local_sha256"],
            fingerprint(&ws.app.store, &f.stage).unwrap()
        );
    }

    #[test]
    fn invalid_compressed_or_uncompressed_snapshots_and_incomplete_catalogs_are_rejected() {
        let f = Fixture::new();
        let mut m = f.parsed();
        m.database.bytes -= 1;
        assert!(validate(&f.stage, &m).is_err());
        let mut m = f.parsed();
        m.database.sha256 = "0".repeat(64);
        assert!(validate(&f.stage, &m).is_err());
        let mut m = f.parsed();
        m.assets.clear();
        assert!(validate(&f.stage, &m).is_err());
        let mut m = f.parsed();
        m.workspace_id = Store::new_id().unwrap();
        assert!(validate(&f.stage, &m).is_err());
        fs::write(f.stage.join(GZIP), b"invalid").unwrap();
        assert!(validate(&f.stage, &f.parsed()).is_err());
    }

    #[test]
    fn valid_hashes_cannot_hide_a_changed_schema_or_invalid_sqlite_file() {
        let f = Fixture::new();
        let source = f.base.join("other.sqlite");
        portable_snapshot(&f.store, &source).unwrap();
        Connection::open(&source, false)
            .unwrap()
            .batch("CREATE TABLE unsupported(extra TEXT)")
            .unwrap();
        for raw in [fs::read(source).unwrap(), vec![0; 4096]] {
            let mut encoder = GzEncoder::new(Vec::new(), Compression::default());
            encoder.write_all(&raw).unwrap();
            let gzip = encoder.finish().unwrap();
            fs::write(f.stage.join(GZIP), &gzip).unwrap();
            let mut m = f.parsed();
            m.database.bytes = raw.len() as u64;
            m.database.sha256 = hex(&raw);
            m.database.gzip_bytes = gzip.len() as u64;
            m.database.gzip_sha256 = hex(&gzip);
            assert!(validate(&f.stage, &m).is_err());
            assert_eq!(f.store.workspace_meta().unwrap().1, "Sample");
        }
    }
    #[test]
    fn legacy_aliases_are_normalized_only_in_the_portable_copy() {
        let f = Fixture::new();
        let original = database(f.store.root()).unwrap();
        let asset = &f.manifest["assets"][0];
        let sha = asset["sha256"].as_str().unwrap();
        let canonical = asset["path"].as_str().unwrap();
        fs::rename(
            f.store.root().join(canonical),
            f.store.root().join("assets/note.txt"),
        )
        .unwrap();
        original.batch("UPDATE asset SET relative_path='assets/note.txt'; UPDATE workspace SET id=upper(id)").unwrap();
        let push = prepare(&f.base, &f.store, true).unwrap();
        let stage = f
            .base
            .join("staging")
            .join(push["stage_id"].as_str().unwrap());
        let snapshot = Store::open(&stage).unwrap();
        let id = snapshot.workspace_meta().unwrap().0;
        assert_eq!(id, push["workspace_id"]);
        assert_eq!(
            snapshot.board_index().unwrap()[0]["board_id"].text(),
            push["boards"][0]["id"]
        );
        assert_eq!(
            catalog(&database(&stage).unwrap()).unwrap()[sha].1,
            canonical
        );
        assert_eq!(
            fs::read(local_asset(&f.store, sha).unwrap()).unwrap(),
            b"asset"
        );
        assert_eq!(f.store.workspace_meta().unwrap().0, id.to_uppercase());
        assert_eq!(fingerprint(&f.store, &f.stage).unwrap(), push["db_sha256"]);
    }

    #[test]
    fn sync_stages_are_isolated_and_tokens_are_private() {
        let f = Fixture::new();
        let base = &f.base;
        assert!(stage_dir(base, "../workspaces/local", "gh-pull-").is_err());
        assert!(crate::workspaces::managed_store(base, "workspaces/local/..").is_err());
        assert!(checked_path(&f.stage, "assets/../workspace.sqlite").is_err());
        #[cfg(unix)]
        {
            use std::os::unix::fs::{PermissionsExt, symlink};
            symlink(base, f.stage.join("link")).unwrap();
            assert!(checked_path(&f.stage, "link/file").is_err());
            save_token(base, "  test-only  ").unwrap();
            let path = base.join("github-sync.token");
            assert_eq!(
                fs::metadata(&path).unwrap().permissions().mode() & 0o777,
                0o600
            );
            assert_eq!(fs::read_to_string(&path).unwrap(), "test-only");
            save_token(base, "").unwrap();
            assert!(!path.exists());
        }
    }
}
