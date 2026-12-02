#[cfg(test)]
#[path = "archive.rs"]
mod archive_tests;
mod github_sync;
mod workspaces;

use atlas_core::{
    archive,
    json::Json,
    plugins,
    store::{Store, safe_relative},
    widget::{Plugins, decode_base64},
};
use atlas_server::{App, Reply};
use serde::Serialize;
use std::{
    fs::{self, File},
    io::Write,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};
use tauri::{Manager, State};

#[derive(Default)]
struct Session {
    project: Arc<Mutex<Option<Workspace>>>,
    upload: Mutex<Option<PathBuf>>,
}

struct Workspace {
    app: Arc<App>,
    #[cfg(any(desktop, target_os = "android"))]
    lan: Option<atlas_server::RunningServer>,
}

impl Workspace {
    fn new(store: Store) -> Self {
        let plugins = Plugins::for_workspace(store.root());
        Self {
            app: Arc::new(App::new(store, plugins)),
            #[cfg(any(desktop, target_os = "android"))]
            lan: None,
        }
    }
}

#[derive(Serialize)]
struct IpcReply {
    status: u16,
    body: String,
}

fn message(error: impl std::fmt::Display) -> String {
    error.to_string()
}

fn root(app: &tauri::AppHandle) -> Result<PathBuf, String> {
    let dir = app.path().app_data_dir().map_err(message)?;
    fs::create_dir_all(&dir).map_err(message)?;
    Ok(dir)
}

#[cfg(not(target_os = "android"))]
fn open(session: &Session, directory: &Path) -> Result<bool, String> {
    let store = Store::open(directory).map_err(message)?;
    *session.project.lock().map_err(message)? = Some(Workspace::new(store));
    Ok(true)
}

#[tauri::command]
fn atlas_open(session: State<'_, Session>, directory: String) -> Result<bool, String> {
    #[cfg(target_os = "android")]
    {
        let _ = (session, directory);
        Err("Use Import workspace archive".into())
    }
    #[cfg(not(target_os = "android"))]
    {
        open(&session, Path::new(directory.trim()))
    }
}

#[tauri::command]
fn atlas_open_recent(app: tauri::AppHandle, session: State<'_, Session>) -> Result<bool, String> {
    let dir = root(&app)?;
    let recent = dir.join("recent-workspace");
    if !recent.is_file() {
        return Ok(false);
    }
    let relative = fs::read_to_string(recent).map_err(message)?;
    let mut active = session.project.lock().map_err(message)?;
    *active = Some(Workspace::new(workspaces::managed_store(&dir, &relative)?));
    Ok(true)
}

fn project(session: &Session) -> Result<Arc<App>, String> {
    session
        .project
        .lock()
        .map_err(message)?
        .as_ref()
        .map(|workspace| workspace.app.clone())
        .ok_or_else(|| "Open a workspace".to_owned())
}

#[tauri::command]
fn atlas_lan_share(session: State<'_, Session>, enabled: Option<bool>) -> Result<String, String> {
    #[cfg(any(desktop, target_os = "android"))]
    {
        let mut project = session.project.lock().map_err(message)?;
        let workspace = project.as_mut().ok_or("Open a workspace")?;
        match enabled {
            Some(true) if workspace.lan.is_none() => {
                let ip = atlas_server::desktop_lan_ip().map_err(message)?;
                #[cfg(target_os = "android")]
                if !matches!(ip, std::net::IpAddr::V4(addr) if addr.is_private() || addr.is_link_local())
                {
                    return Err("Connect to a local network before sharing".into());
                }
                let listener = std::net::TcpListener::bind((ip, 0)).map_err(message)?;
                let server = atlas_server::Server::new(listener, (*workspace.app).clone())
                    .map_err(message)?;
                workspace.lan = Some(server.spawn().map_err(message)?);
            }
            Some(false) => workspace.lan = None,
            _ => {}
        }
        let info = workspace
            .lan
            .as_ref()
            .map_or(Json::Null, |server| server.lan_share().information());
        Ok(info.encode())
    }
    #[cfg(not(any(desktop, target_os = "android")))]
    {
        let _ = (session, enabled);
        Err("Start LAN sharing from a desktop".into())
    }
}

#[tauri::command]
async fn atlas_request(
    session: State<'_, Session>,
    method: String,
    path: String,
    body: String,
) -> Result<IpcReply, String> {
    let project = project(&session)?;
    let active = session.project.clone();
    if path.starts_with("/api/assets/")
        || path.contains("/files/")
        || body.len() > 144 * 1024 * 1024
    {
        return Err("Use the resource protocol for files".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        // Keep an edit on its original workspace throughout validation and execution.
        let guard = active.lock().map_err(message)?;
        if !guard
            .as_ref()
            .is_some_and(|w| Arc::ptr_eq(&project, &w.app))
        {
            return Err("Workspace changed".into());
        }
        let json = Json::parse(&body).map_err(message)?;
        let result = project
            .api(&method, &path, &json)
            .unwrap_or_else(Reply::failure);
        Ok(IpcReply {
            status: result.status,
            body: String::from_utf8(result.bytes).map_err(message)?,
        })
    })
    .await
    .map_err(message)?
}

#[tauri::command]
async fn search_workspace(session: State<'_, Session>, query: String) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "GET".into(),
        format!("/api/search?{query}"),
        "null".into(),
    )
    .await
}

#[tauri::command]
async fn list_card_links(session: State<'_, Session>, query: String) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "GET".into(),
        format!("/api/links?{query}"),
        "null".into(),
    )
    .await
}

#[tauri::command]
async fn connect_cards(session: State<'_, Session>, body: String) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/links".into(), body).await
}

#[tauri::command]
async fn disconnect_card_link(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "DELETE".into(), "/api/links".into(), body).await
}

#[tauri::command]
async fn atlas_batch_update_cards(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "POST".into(),
        "/api/cards/batch-update".into(),
        body,
    )
    .await
}

#[tauri::command]
async fn atlas_add_sketch(session: State<'_, Session>, body: String) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/sketches".into(), body).await
}

#[tauri::command]
async fn atlas_delete_sketch(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "DELETE".into(), "/api/sketches".into(), body).await
}

#[tauri::command]
async fn atlas_add_sticker(session: State<'_, Session>, body: String) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/sketches/sticker".into(), body).await
}

#[tauri::command]
async fn atlas_delete_sticker(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "DELETE".into(),
        "/api/sketches/sticker".into(),
        body,
    )
    .await
}

#[tauri::command]
async fn atlas_move_card(session: State<'_, Session>, body: String) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/cards/move".into(), body).await
}

#[tauri::command]
async fn atlas_update_card_content(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/cards/content".into(), body).await
}

#[tauri::command]
async fn atlas_create_sticky_note(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/cards/create".into(), body).await
}

#[tauri::command]
async fn atlas_save_pupu_thread(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/thread".into(), body).await
}

#[tauri::command]
async fn atlas_delete_pupu_thread(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "DELETE".into(), "/api/thread".into(), body).await
}

#[tauri::command]
async fn atlas_list_batches(
    session: State<'_, Session>,
    limit: Option<u32>,
) -> Result<IpcReply, String> {
    let path = format!("/api/batches?limit={}", limit.unwrap_or(50));
    atlas_request(session, "GET".into(), path, "null".into()).await
}

#[tauri::command]
async fn board_doctor(
    session: State<'_, Session>,
    query: Option<String>,
) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "GET".into(),
        format!("/api/doctor?{}", query.unwrap_or_default()),
        "null".into(),
    )
    .await
}

#[tauri::command]
async fn atlas_board_diff(session: State<'_, Session>, query: String) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "GET".into(),
        format!("/api/diff?{query}"),
        "null".into(),
    )
    .await
}

#[tauri::command]
async fn atlas_rollback_batch(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/batches/rollback".into(), body).await
}

#[tauri::command]
async fn atlas_list_templates(session: State<'_, Session>) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "GET".into(),
        "/api/templates".into(),
        "null".into(),
    )
    .await
}

#[tauri::command]
async fn atlas_create_board_from_template(
    session: State<'_, Session>,
    body: String,
) -> Result<IpcReply, String> {
    atlas_request(session, "POST".into(), "/api/boards/create".into(), body).await
}

fn unique_dir(parent: &Path, prefix: &str) -> Result<PathBuf, String> {
    fs::create_dir_all(parent).map_err(message)?;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(message)?
        .as_nanos();
    for index in 0..64 {
        let path = parent.join(format!("{prefix}-{now}-{index}"));
        match fs::create_dir(&path) {
            Ok(()) => return Ok(path),
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(message(error)),
        }
    }
    Err("Could not allocate a staging directory".into())
}

#[tauri::command]
fn atlas_import_begin(app: tauri::AppHandle, session: State<'_, Session>) -> Result<(), String> {
    let path = unique_dir(&root(&app)?.join("staging"), "upload")?.join("source.zip");
    File::create(&path).map_err(message)?;
    let old = session.upload.lock().map_err(message)?.replace(path);
    if let Some(old) = old.and_then(|p| p.parent().map(Path::to_owned)) {
        let _ = fs::remove_dir_all(old);
    }
    Ok(())
}

#[tauri::command]
fn atlas_import_chunk(session: State<'_, Session>, chunk: String) -> Result<(), String> {
    if chunk.len() > 720_000 {
        return Err("Upload chunk is too large".into());
    }
    let bytes = decode_base64(&chunk).map_err(message)?;
    let upload = session.upload.lock().map_err(message)?;
    let path = upload.as_ref().ok_or("Start the upload first")?;
    let mut file = File::options().append(true).open(path).map_err(message)?;
    if file.metadata().map_err(message)?.len() + bytes.len() as u64 > archive::LIMIT {
        return Err("The archive exceeds 2 GiB".into());
    }
    file.write_all(&bytes).map_err(message)
}

fn package_root(path: &Path, required: &str) -> Result<PathBuf, String> {
    if path.join(required).is_file() {
        return Ok(path.to_owned());
    }
    let candidates: Vec<_> = fs::read_dir(path)
        .map_err(message)?
        .filter_map(|entry| entry.ok())
        .map(|entry| entry.path())
        .filter(|folder| folder.join(required).is_file())
        .collect();
    if candidates.len() == 1 {
        Ok(candidates[0].clone())
    } else {
        Err(format!("Archive must contain {required}"))
    }
}

#[tauri::command]
async fn atlas_import_commit(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    plugin: bool,
) -> Result<bool, String> {
    let source = session
        .upload
        .lock()
        .map_err(message)?
        .take()
        .ok_or("Start the upload first")?;
    tauri::async_runtime::spawn_blocking(move || {
        let session = app.state::<Session>();
        let directory = root(&app)?;
        let stage = source.parent().ok_or("Invalid upload path")?.to_owned();
        let contents = stage.join("contents");
        let result = (|| {
            if plugin {
                let mut active = session.project.lock().map_err(message)?;
                let store = active.as_ref().ok_or("Open a workspace")?.app.store.clone();
                plugins::install(&store, &source, None).map_err(message)?;
                *active = Some(Workspace::new(store));
                Ok(true)
            } else {
                fs::create_dir(&contents).map_err(message)?;
                archive::extract(&source, &contents).map_err(message)?;
                let source = package_root(&contents, "workspace.sqlite")?;
                Store::open(&source).map_err(message)?;
                let path = unique_dir(&directory.join("workspaces"), "atlas")?;
                fs::remove_dir(&path).map_err(message)?;
                if let Err(error) = fs::rename(&source, &path) {
                    let _ = fs::remove_dir(&path);
                    return Err(message(error));
                }
                let relative = path
                    .strip_prefix(&directory)
                    .map_err(message)?
                    .to_string_lossy()
                    .replace('\\', "/");
                let mut active = session.project.lock().map_err(message)?;
                if let Err(error) = workspaces::activate(&directory, &mut active, &relative) {
                    let _ = fs::remove_dir_all(path);
                    return Err(error);
                }
                Ok(true)
            }
        })();
        let _ = fs::remove_dir_all(stage);
        result
    })
    .await
    .map_err(message)?
}

#[cfg(target_os = "android")]
struct AndroidFiles(tauri::plugin::PluginHandle<tauri::Wry>);

#[cfg(target_os = "android")]
async fn publish(
    app: &tauri::AppHandle,
    source: &Path,
    name: &str,
    mime: &str,
) -> Result<String, String> {
    let plugin = app.state::<AndroidFiles>();
    #[derive(Serialize)]
    struct Export<'a> {
        source: &'a str,
        name: &'a str,
        mime: &'a str,
    }
    #[derive(serde::Deserialize)]
    struct Exported {
        path: String,
    }
    let result: Exported = plugin
        .0
        .run_mobile_plugin_async(
            "export",
            Export {
                source: source.to_str().ok_or("Invalid export path")?,
                name,
                mime,
            },
        )
        .await
        .map_err(message)?;
    Ok(result.path)
}

#[cfg(not(target_os = "android"))]
async fn publish(
    app: &tauri::AppHandle,
    source: &Path,
    name: &str,
    _mime: &str,
) -> Result<String, String> {
    let directory = app.path().download_dir().map_err(message)?;
    let filename = Path::new(name);
    let stem = filename
        .file_stem()
        .and_then(|p| p.to_str())
        .ok_or("Invalid filename")?;
    let extension = filename
        .extension()
        .and_then(|p| p.to_str())
        .ok_or("Invalid filename")?;
    for index in 0..1000 {
        let target = directory.join(if index == 0 {
            name.to_owned()
        } else {
            format!("{stem} ({index}).{extension}")
        });
        match File::options().create_new(true).write(true).open(&target) {
            Ok(mut output) => {
                let result = File::open(source)
                    .and_then(|mut input| std::io::copy(&mut input, &mut output))
                    .and_then(|_| output.sync_all());
                drop(output);
                if result.is_err() {
                    let _ = fs::remove_file(&target);
                }
                result.map_err(message)?;
                return Ok(target.to_string_lossy().into_owned());
            }
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(message(error)),
        }
    }
    Err("Could not find an available download filename".into())
}

#[tauri::command]
async fn atlas_export_archive(
    app: tauri::AppHandle,
    session: State<'_, Session>,
) -> Result<String, String> {
    let store = project(&session)?.store.clone();
    let folder = unique_dir(&root(&app)?.join("staging"), "export")?;
    let path = folder.join("living-atlas.zip");
    let result = {
        let path = path.clone();
        tauri::async_runtime::spawn_blocking(move || archive::export_studio_zip(&store, &path))
            .await
    };
    let result = match result {
        Ok(Ok(())) => publish(&app, &path, "living-atlas.zip", "application/zip").await,
        Ok(Err(error)) => Err(message(error)),
        Err(error) => Err(message(error)),
    };
    let _ = fs::remove_dir_all(folder);
    result
}

#[tauri::command]
async fn export_card_obsidian(
    session: State<'_, Session>,
    query: String,
) -> Result<IpcReply, String> {
    atlas_request(
        session,
        "GET".into(),
        format!("/api/cards/obsidian?{query}"),
        "null".into(),
    )
    .await
}

#[tauri::command]
async fn export_obsidian_vault(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    publish_file: Option<bool>,
) -> Result<tauri::ipc::Response, String> {
    use atlas_core::export_obsidian;
    let store = project(&session)?.store.clone();
    if !publish_file.unwrap_or(false) {
        let bytes = tauri::async_runtime::spawn_blocking(move || {
            export_obsidian::export_obsidian_vault_zip(&store)
        })
        .await
        .map_err(message)?
        .map_err(message)?;
        return Ok(tauri::ipc::Response::new(bytes));
    }
    // Publish through Downloads / Android's document picker without round-tripping the ZIP through JS.
    let filename = "living-atlas-obsidian-vault.zip";
    let folder = unique_dir(&root(&app)?.join("staging"), "export")?;
    let path = folder.join(filename);
    let output = path.clone();
    let staged = tauri::async_runtime::spawn_blocking(move || {
        export_obsidian::export_obsidian_vault(&store, &output)
    })
    .await;
    let result = match staged {
        Ok(Ok(_)) => publish(&app, &path, filename, "application/zip").await,
        Ok(Err(error)) => Err(message(error)),
        Err(error) => Err(message(error)),
    };
    let _ = fs::remove_dir_all(folder);
    result.map(|_| tauri::ipc::Response::new(Vec::<u8>::new()))
}

#[tauri::command]
async fn atlas_export_text(
    app: tauri::AppHandle,
    filename: String,
    content: String,
) -> Result<String, String> {
    let mime = match filename.as_str() {
        "living-atlas.md" | "meeting-action-brief.md" => "text/markdown",
        "living-atlas.html" => "text/html",
        _ => return Err("Invalid export filename".into()),
    };
    let folder = unique_dir(&root(&app)?.join("staging"), "export")?;
    let path = folder.join(&filename);
    let result = match fs::write(&path, content) {
        Ok(()) => publish(&app, &path, &filename, mime).await,
        Err(error) => Err(message(error)),
    };
    let _ = fs::remove_dir_all(folder);
    result
}

fn window_handler(
    key: String,
    handler: impl Fn(tauri::ipc::Invoke<tauri::Wry>) -> bool,
) -> impl Fn(tauri::ipc::Invoke<tauri::Wry>) -> bool {
    move |invoke| {
        let authorized = invoke
            .message
            .headers()
            .get("x-atlas-window")
            .and_then(|value| value.to_str().ok())
            == Some(key.as_str());
        if authorized {
            handler(invoke)
        } else {
            invoke
                .resolver
                .reject("This command belongs to the Atlas window");
            true
        }
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let ipc_key = atlas_core::sqlite::Connection::open(Path::new(":memory:"), true)
        .and_then(|db| db.one("SELECT lower(hex(randomblob(32))) AS key", &[]))
        .expect("generate window key")
        .expect("window key")["key"]
        .text()
        .to_owned();
    let init = format!(
        r#"
        if (window === window.top &&
            ((location.protocol === 'tauri:' && location.hostname === 'localhost') ||
             location.origin === 'https://tauri.localhost')) {{
            Object.defineProperty(window, '__atlasCommandKey', {{ value: '{ipc_key}' }});
        }}
    "#
    );
    let builder = tauri::Builder::default()
        .append_invoke_initialization_script(init)
        .manage(Session::default())
        .register_asynchronous_uri_scheme_protocol("atlas-files", |context, request, responder| {
            let state = context.app_handle().state::<Session>();
            let project = project(&state);
            std::thread::spawn(move || {
                let path = request.uri().path();
                let result = if request.method().as_str() != "GET"
                    || !(path.starts_with("/api/assets/")
                        || path.starts_with("/api/plugins/") && path.contains("/files/"))
                {
                    Reply::error(404, "Resource not found")
                } else {
                    match project {
                        Ok(project) => project
                            .api("GET", path, &Json::Null)
                            .unwrap_or_else(Reply::failure),
                        Err(error) => Reply::error(409, &error),
                    }
                };
                let mut response = tauri::http::Response::builder()
                    .status(result.status)
                    .header("Content-Type", result.mime)
                    .header("X-Content-Type-Options", "nosniff")
                    .header("Cache-Control", "no-store");
                for (name, value) in result.headers {
                    response = response.header(name, value);
                }
                responder.respond(
                    response
                        .body(result.bytes)
                        .expect("valid Atlas resource response"),
                );
            });
        })
        .invoke_handler(window_handler(
            ipc_key,
            tauri::generate_handler![
                workspaces::atlas_create_workspace,
                workspaces::atlas_list_workspaces,
                workspaces::atlas_switch_workspace,
                workspaces::atlas_delete_workspace,
                github_sync::atlas_github_open_token_page,
                github_sync::atlas_github_token_set,
                github_sync::atlas_github_token_get,
                github_sync::atlas_github_prepare_push,
                github_sync::atlas_github_read_staged,
                github_sync::atlas_github_pull_begin,
                github_sync::atlas_github_pull_write,
                github_sync::atlas_github_pull_apply,
                github_sync::atlas_github_stage_cleanup,
                github_sync::atlas_github_has_asset,
                atlas_open,
                atlas_open_recent,
                atlas_request,
                atlas_lan_share,
                atlas_move_card,
                atlas_batch_update_cards,
                atlas_add_sketch,
                atlas_delete_sketch,
                atlas_add_sticker,
                atlas_delete_sticker,
                search_workspace,
                list_card_links,
                connect_cards,
                disconnect_card_link,
                atlas_list_batches,
                atlas_board_diff,
                board_doctor,
                atlas_rollback_batch,
                atlas_list_templates,
                atlas_create_board_from_template,
                atlas_create_sticky_note,
                atlas_update_card_content,
                atlas_save_pupu_thread,
                atlas_delete_pupu_thread,
                atlas_import_begin,
                atlas_import_chunk,
                atlas_import_commit,
                atlas_export_archive,
                export_obsidian_vault,
                export_card_obsidian,
                atlas_export_text
            ],
        ));
    #[cfg(target_os = "android")]
    let builder = builder.plugin(
        tauri::plugin::Builder::<tauri::Wry, ()>::new("atlas-files")
            .setup(|app, api| {
                let plugin =
                    api.register_android_plugin("studio.livingatlas.crossplatform", "AtlasFiles")?;
                app.manage(AndroidFiles(plugin));
                Ok(())
            })
            .build(),
    );
    builder
        .run(tauri::generate_context!())
        .expect("start Living Atlas");
}
