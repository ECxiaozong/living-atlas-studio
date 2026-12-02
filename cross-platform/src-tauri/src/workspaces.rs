use super::*;
use serde_json::{Value, json};

/// Resolve paths inside app-managed directories, including paths about to be created.
pub(super) fn checked_path(base: &Path, relative: &str) -> Result<PathBuf, String> {
    if !safe_relative(relative) {
        return Err("Invalid relative path".into());
    }
    let mut path = base.to_owned();
    for name in relative.split('/') {
        path.push(name);
        match fs::symlink_metadata(&path) {
            Ok(m) if m.is_symlink() => return Err("Symbolic links are not supported".into()),
            Ok(_) => (),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
            Err(e) => return Err(message(e)),
        }
    }
    Ok(path)
}

pub(super) fn managed_store(base: &Path, dir: &str) -> Result<Store, String> {
    if !dir.starts_with("workspaces/") || dir.split('/').count() != 2 {
        return Err("Invalid workspace directory".into());
    }
    checked_path(base, &format!("{dir}/workspace.sqlite"))?;
    Store::open(checked_path(base, dir)?).map_err(message)
}

fn remember(base: &Path, dir: &str) -> Result<(), String> {
    let temp = base.join(Store::new_id().map_err(message)?);
    fs::write(&temp, dir).map_err(message)?;
    let result = fs::rename(&temp, base.join("recent-workspace")).map_err(message);
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

pub(super) fn activate(
    base: &Path,
    active: &mut Option<Workspace>,
    dir: &str,
) -> Result<Value, String> {
    let store = managed_store(base, dir)?;
    let (id, title) = store.workspace_meta().map_err(message)?;
    remember(base, dir)?;
    *active = Some(Workspace::new(store));
    Ok(json!({"dir":dir, "workspace_id":id.to_lowercase(), "title":title}))
}

#[tauri::command]
pub(super) async fn atlas_create_workspace(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    title: String,
    template: Option<String>,
    lang: Option<String>,
) -> Result<String, String> {
    let base = root(&app)?;
    let mut active = session.project.lock().map_err(message)?;
    let dir = format!("workspaces/{}", Store::new_id().map_err(message)?);
    let path = checked_path(&base, &dir)?;
    fs::create_dir_all(path.parent().unwrap()).map_err(message)?;
    fs::create_dir(&path).map_err(message)?;
    let result = (|| {
        let store = Store::create(&path, &title).map_err(message)?;
        if let Some(tpl) = template.filter(|s| !s.is_empty()) {
            store
                .create_board_from_template(&title, &tpl, lang.as_deref().unwrap_or("zh"), true)
                .map_err(message)?;
        }
        activate(&base, &mut active, &dir).map(|v| v.to_string())
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(path);
    }
    result
}

#[tauri::command]
pub(super) async fn atlas_list_workspaces(
    app: tauri::AppHandle,
    session: State<'_, Session>,
) -> Result<String, String> {
    let base = root(&app)?;
    let active = session.project.lock().map_err(message)?;
    let folder = checked_path(&base, "workspaces")?;
    fs::create_dir_all(&folder).map_err(message)?;
    let mut rows = Vec::new();
    for entry in fs::read_dir(folder).map_err(message)? {
        let entry = entry.map_err(message)?;
        let dir = format!("workspaces/{}", entry.file_name().to_string_lossy());
        if let Ok(store) = managed_store(&base, &dir) {
            let (id, title) = store.workspace_meta().map_err(message)?;
            let selected = active
                .as_ref()
                .is_some_and(|w| w.app.store.root() == store.root());
            rows.push(
                json!({"dir":dir,"workspace_id":id.to_lowercase(),"title":title,"active":selected}),
            );
        }
    }
    rows.sort_by(|a, b| {
        a["title"]
            .as_str()
            .cmp(&b["title"].as_str())
            .then_with(|| a["dir"].as_str().cmp(&b["dir"].as_str()))
    });
    Ok(json!(rows).to_string())
}

#[tauri::command]
pub(super) async fn atlas_switch_workspace(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    dir: String,
) -> Result<bool, String> {
    let mut active = session.project.lock().map_err(message)?;
    activate(&root(&app)?, &mut active, &dir)?;
    Ok(true)
}

#[tauri::command]
pub(super) async fn atlas_delete_workspace(
    app: tauri::AppHandle,
    session: State<'_, Session>,
    dir: String,
) -> Result<bool, String> {
    let base = root(&app)?;
    let mut active = session.project.lock().map_err(message)?;
    delete(&base, &mut active, &dir)
}

fn delete(base: &Path, active: &mut Option<Workspace>, dir: &str) -> Result<bool, String> {
    let store = managed_store(base, dir)?;
    let recent = base.join("recent-workspace");
    let selected = active
        .as_ref()
        .is_some_and(|w| w.app.store.root() == store.root());
    let trash = unique_dir(&base.join("staging"), "delete")?;
    let moved = trash.join("workspace");
    fs::rename(store.root(), &moved).map_err(message)?;
    if fs::read_to_string(&recent).ok().as_deref() == Some(dir)
        && let Err(e) = fs::remove_file(&recent)
    {
        fs::rename(moved, store.root()).map_err(message)?;
        return Err(message(e));
    }
    if selected {
        *active = None;
    }
    fs::remove_dir_all(trash).map_err(message)?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn switching_and_deleting_preserve_the_session_and_recent_pointer() {
        let base = std::env::temp_dir().join(Store::new_id().unwrap());
        let mut active = None;
        for dir in ["workspaces/first", "workspaces/second"] {
            Store::create(base.join(dir), "Sample").unwrap();
            activate(&base, &mut active, dir).unwrap();
            assert_eq!(
                fs::read_to_string(base.join("recent-workspace")).unwrap(),
                dir
            );
        }
        assert!(delete(&base, &mut active, "workspaces/second/../first").is_err());
        delete(&base, &mut active, "workspaces/first").unwrap();
        assert_eq!(
            fs::read_to_string(base.join("recent-workspace")).unwrap(),
            "workspaces/second"
        );
        assert!(
            active
                .as_ref()
                .unwrap()
                .app
                .store
                .root()
                .ends_with("workspaces/second")
        );
        delete(&base, &mut active, "workspaces/second").unwrap();
        assert!(active.is_none());
        assert!(!base.join("recent-workspace").exists());
        assert_eq!(fs::read_dir(base.join("workspaces")).unwrap().count(), 0);
        fs::remove_dir_all(base).unwrap();
    }
}
