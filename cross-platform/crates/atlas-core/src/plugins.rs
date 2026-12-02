//! Local plugin discovery, validation and atomic installation.
use crate::{
    Error, Result,
    json::Json,
    plugin_zip, sha256,
    store::{self, File, Store},
};
use std::{
    collections::HashSet,
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

const BUILTIN_ID: &str = "atlas-meeting-timer";
const BUILTIN_MANIFEST: &str = include_str!("meeting_timer/manifest.json");
const MAX_MANIFEST: usize = 1024 * 1024;

#[derive(Clone)]
pub struct Plugins {
    root: PathBuf,
    fallback: Option<PathBuf>,
}

pub(crate) struct Plugin {
    pub manifest: Json,
    root: Option<PathBuf>,
}

pub(crate) fn package_path(path: &str) -> bool {
    store::safe_relative(path)
        && path.split('/').all(|component| {
            let stem = component
                .split('.')
                .next()
                .unwrap_or("")
                .trim_end()
                .to_ascii_uppercase();
            !component
                .chars()
                .any(|c| c.is_control() || "<>\"|?*".contains(c))
                && !matches!(
                    stem.as_str(),
                    "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
                )
                && !["COM", "LPT"].iter().any(|prefix| {
                    stem.strip_prefix(prefix).is_some_and(|number| {
                        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "¹", "²", "³"]
                            .contains(&number)
                    })
                })
        })
}

fn valid_id(id: &str) -> bool {
    id.len() <= 128
        && id.as_bytes().first().is_some_and(u8::is_ascii_alphanumeric)
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
        && package_path(id)
}

fn invalid(message: &str) -> Error {
    Error::Invalid(message.into())
}

fn local_metadata(path: &Path) -> Result<fs::Metadata> {
    let metadata = fs::symlink_metadata(path)?;
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if metadata.file_attributes() & 0x400 != 0 {
            return Err(invalid("Plugin path contains a reparse point"));
        }
    }
    Ok(metadata)
}

fn directory(path: &Path) -> Result<()> {
    if !local_metadata(path)?.file_type().is_dir() {
        return Err(invalid("Plugin directory must be a real directory"));
    }
    Ok(())
}

fn real_file(root: &Path, relative: &str) -> Result<PathBuf> {
    if !package_path(relative) {
        return Err(invalid("Plugin path leaves its package"));
    }
    let mut path = root.to_owned();
    let mut parts = relative.split('/').peekable();
    while let Some(part) = parts.next() {
        path.push(part);
        let kind = local_metadata(&path)?.file_type();
        if !(if parts.peek().is_some() {
            kind.is_dir()
        } else {
            kind.is_file()
        }) {
            return Err(invalid(
                "Plugin entry must be a regular file without symbolic links",
            ));
        }
    }
    store::confined_file(root, relative)
}

fn bounded_file(path: &Path, limit: usize) -> Result<Vec<u8>> {
    let mut data = Vec::new();
    fs::File::open(path)?
        .take(limit as u64 + 1)
        .read_to_end(&mut data)?;
    if data.len() > limit {
        return Err(invalid("Plugin exceeds its size limit"));
    }
    Ok(data)
}

fn load_manifest(root: &Path) -> Result<Json> {
    let raw = bounded_file(&real_file(root, "manifest.json")?, MAX_MANIFEST)?;
    Json::parse(std::str::from_utf8(&raw).map_err(|_| invalid("Plugin manifest must be UTF-8"))?)
}

fn validate(root: &Path, manifest: &Json, id: &str) -> Result<()> {
    let version = &manifest["schemaVersion"];
    if !valid_id(id)
        || manifest["id"].text() != id
        || manifest["name"].text().trim().is_empty()
        || (*version != Json::Null && !matches!(version.i64(), Some(1 | 2)))
        || (manifest["enabled"] != Json::Null && manifest["enabled"].as_bool().is_none())
    {
        return Err(invalid(
            "Invalid plugin manifest ID, name, schema version or enabled flag",
        ));
    }
    let widget = &manifest["widget"];
    let entry = widget["entry"].text();
    let kind = store::mime_for(Path::new(entry));
    if !kind.starts_with("text/html") {
        return Err(invalid("widget.entry must point to an HTML file"));
    }
    real_file(root, entry)?;
    let sidebar = &widget["sidebar"];
    if *sidebar != Json::Null
        && (sidebar["supported"].as_bool().is_none()
            || (sidebar["keepAlive"] != Json::Null && sidebar["keepAlive"].as_bool().is_none())
            || sidebar["defaultMode"]
                .as_str()
                .is_some_and(|mode| !matches!(mode, "play" | "edit"))
            || ["label", "icon", "defaultMode"].iter().any(|key| {
                sidebar[*key] != Json::Null
                    && !sidebar[*key].as_str().is_some_and(|text| {
                        !text.trim().is_empty()
                            && text.chars().count() <= 120
                            && !text.contains(char::is_control)
                    })
            }))
    {
        return Err(invalid("Invalid widget.sidebar declaration"));
    }
    Ok(())
}

fn walk(
    root: &Path,
    relative: &Path,
    destination: Option<&Path>,
    totals: &mut Totals,
) -> Result<()> {
    if relative.components().count() > 64 {
        return Err(invalid("Plugin directory is too deeply nested"));
    }
    directory(&root.join(relative))?;
    for item in fs::read_dir(root.join(relative))? {
        let item = item?;
        let name = item.file_name();
        let name = name
            .to_str()
            .filter(|path| package_path(path))
            .ok_or_else(|| invalid("Unsafe plugin file name"))?;
        let relative = relative.join(name);
        let key = relative
            .iter()
            .map(|name| name.to_string_lossy().to_lowercase())
            .collect::<Vec<_>>()
            .join("/");
        totals.count += 1;
        if totals.count > plugin_zip::MAX_FILES || !totals.paths.insert(key) {
            return Err(invalid("Too many or duplicate plugin files"));
        }
        let path = item.path();
        let metadata = local_metadata(&path)?;
        let kind = metadata.file_type();
        if kind.is_dir() {
            if let Some(dest) = destination {
                fs::create_dir(dest.join(&relative))?;
            }
            walk(root, &relative, destination, totals)?;
        } else if kind.is_file() {
            let limit = plugin_zip::MAX_EXPANDED - totals.bytes;
            if metadata.len() > limit as u64 {
                return Err(invalid("Plugin exceeds its expanded size limit"));
            }
            if let Some(dest) = destination {
                let name = relative
                    .iter()
                    .map(|part| part.to_string_lossy())
                    .collect::<Vec<_>>()
                    .join("/");
                let contents = bounded_file(&real_file(root, &name)?, limit)?;
                totals.bytes += contents.len();
                fs::OpenOptions::new()
                    .write(true)
                    .create_new(true)
                    .open(dest.join(&relative))?
                    .write_all(&contents)?;
            } else {
                totals.bytes += metadata.len() as usize;
            }
        } else {
            return Err(Error::Invalid(format!(
                "Plugin contains a symbolic link or special file: {}",
                relative.display()
            )));
        }
    }
    Ok(())
}

fn diagnose(root: &Path, manifest: &Json) -> Result<()> {
    walk(root, Path::new(""), None, &mut Totals::default())?;
    let entry = real_file(root, manifest["widget"]["entry"].text())?;
    let html = bounded_file(&entry, plugin_zip::MAX_EXPANDED)?;
    std::str::from_utf8(&html).map_err(|_| invalid("widget.entry HTML must be UTF-8"))?;
    Ok(())
}

#[derive(Default)]
struct Totals {
    count: usize,
    bytes: usize,
    paths: HashSet<String>,
}

impl Plugins {
    pub fn new(root: impl Into<PathBuf>) -> Self {
        Self {
            root: root.into(),
            fallback: None,
        }
    }

    pub fn for_workspace(workspace: &Path) -> Self {
        let fallback = std::env::var_os("HOME")
            .or_else(|| std::env::var_os("USERPROFILE"))
            .map(|home| PathBuf::from(home).join(".living-atlas/plugins"));
        Self {
            root: workspace.join("plugins"),
            fallback,
        }
    }

    pub fn default_dir(workspace: &Path) -> PathBuf {
        Self::for_workspace(workspace).root().to_owned()
    }

    fn root(&self) -> &Path {
        if let Some(fallback) = &self.fallback
            && fs::symlink_metadata(&self.root)
                .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound)
        {
            return fallback;
        }
        &self.root
    }

    fn disk(&self, id: &str) -> Result<Plugin> {
        if !valid_id(id) {
            return Err(invalid("Invalid plugin ID"));
        }
        directory(self.root())?;
        let path = self.root().join(id);
        directory(&path)?;
        let root = path.canonicalize()?;
        if root.parent() != Some(self.root().canonicalize()?.as_path()) {
            return Err(invalid("Plugin directory escapes its registry"));
        }
        let manifest = load_manifest(&root)?;
        validate(&root, &manifest, id)?;
        Ok(Plugin {
            manifest,
            root: Some(root),
        })
    }

    pub(crate) fn load(&self, id: &str) -> Result<Plugin> {
        let plugin = if id == BUILTIN_ID
            && fs::symlink_metadata(self.root().join(id))
                .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound)
        {
            Plugin {
                manifest: Json::parse(BUILTIN_MANIFEST)?,
                root: None,
            }
        } else {
            self.disk(id)?
        };
        if plugin.manifest["enabled"].as_bool() == Some(false) {
            return Err(Error::Missing("Plugin is disabled".into()));
        }
        Ok(plugin)
    }

    fn ids(&self) -> Result<Vec<String>> {
        match directory(self.root()) {
            Err(Error::Io(e)) if e.kind() == std::io::ErrorKind::NotFound => return Ok(vec![]),
            result => result?,
        }
        let mut ids = Vec::new();
        for item in fs::read_dir(self.root())? {
            let item = item?;
            let id = item.file_name().to_string_lossy().into_owned();
            if !id.starts_with('.') {
                ids.push(id);
            }
        }
        ids.sort();
        Ok(ids)
    }

    pub fn list(&self) -> Result<Json> {
        let mut ids = self.ids()?;
        if !ids.iter().any(|id| id == BUILTIN_ID) {
            ids.push(BUILTIN_ID.into());
        }
        let mut plugins: Vec<_> = ids
            .iter()
            .filter_map(|id| self.load(id).ok().map(|p| p.manifest))
            .collect();
        plugins.sort_by(|a, b| {
            a["name"]
                .text()
                .cmp(b["name"].text())
                .then_with(|| a["id"].text().cmp(b["id"].text()))
        });
        Ok(plugins.into())
    }

    pub fn doctor(&self) -> Result<Json> {
        let mut plugins = Vec::new();
        for id in self.ids()? {
            let result = self.disk(&id).and_then(|plugin| {
                let root = plugin.root.as_ref().unwrap();
                diagnose(root, &plugin.manifest)
            });
            plugins.push(Json::object([
                ("id", id.into()),
                ("ok", result.is_ok().into()),
                ("error", result.err().map(|err| err.to_string()).into()),
            ]));
        }
        Ok(Json::object([
            (
                "ok",
                plugins
                    .iter()
                    .all(|p| p["ok"].as_bool() == Some(true))
                    .into(),
            ),
            ("plugins", plugins.into()),
        ]))
    }

    pub fn file(&self, id: &str, name: &str) -> Result<File> {
        let plugin = self.load(id)?;
        let bytes = if let Some(root) = plugin.root {
            bounded_file(&real_file(&root, name)?, plugin_zip::MAX_EXPANDED)?
        } else {
            match name {
                "index.html" => include_bytes!("meeting_timer/index.html").as_slice(),
                "timer.js" => include_bytes!("meeting_timer/timer.js").as_slice(),
                "timer.css" => include_bytes!("meeting_timer/timer.css").as_slice(),
                _ => return Err(Error::Missing("Plugin asset not found".into())),
            }
            .to_vec()
        };
        Ok(File {
            mime: store::mime_for(Path::new(name)).into(),
            bytes,
        })
    }
}

struct Stage(PathBuf);
impl Drop for Stage {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn stage(root: &Path) -> Result<Stage> {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    loop {
        let path = root.join(format!(
            ".install-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let mut options = fs::DirBuilder::new();
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            options.mode(0o700);
        }
        match options.create(&path) {
            Ok(()) => return Ok(Stage(path)),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e.into()),
        }
    }
}

pub fn install(store: &Store, source: &Path, expected_sha256: Option<&str>) -> Result<Json> {
    let shape = local_metadata(source)?.file_type();
    let zip = if shape.is_dir() {
        if expected_sha256.is_some() {
            return Err(invalid("--sha256 applies to ZIP package bytes"));
        }
        None
    } else if shape.is_file() {
        let data = bounded_file(source, plugin_zip::MAX_ARCHIVE)?;
        if let Some(expected) = expected_sha256
            && (!store::is_hash(&expected.to_ascii_lowercase())
                || !sha256::hex(&data).eq_ignore_ascii_case(expected))
        {
            return Err(invalid("Plugin ZIP SHA-256 mismatch"));
        }
        Some(data)
    } else {
        return Err(invalid("Plugin source must be a directory or a ZIP file"));
    };

    // Stage below the workspace, on the same filesystem as the registry.
    let stage = stage(store.root())?;
    let extracted = stage.0.join("package");
    fs::create_dir(&extracted)?;
    let root = if let Some(data) = zip {
        plugin_zip::extract(&data, &extracted)?;
        if extracted.join("manifest.json").is_file() {
            extracted
        } else {
            let mut package = None;
            for entry in fs::read_dir(&extracted)? {
                let entry = entry?;
                let name = entry.file_name();
                if name == "__MACOSX" || name == ".DS_Store" {
                    continue;
                }
                if package.replace(entry.path()).is_some() {
                    return Err(invalid("Plugin ZIP must have one package root"));
                }
            }
            let package = package.ok_or_else(|| invalid("Plugin ZIP has no manifest"))?;
            directory(&package)?;
            package
        }
    } else {
        let source = source.canonicalize()?;
        if stage.0.starts_with(&source) {
            return Err(invalid(
                "Plugin source contains the installer staging directory",
            ));
        }
        walk(
            &source,
            Path::new(""),
            Some(&extracted),
            &mut Totals::default(),
        )?;
        extracted
    };
    let root = root.canonicalize()?;
    let manifest = load_manifest(&root)?;
    let id = manifest["id"].text();
    validate(&root, &manifest, id)?;
    diagnose(&root, &manifest)?;

    let registry = store.root().join("plugins");
    // Reserve the workspace writer until the last, atomic filesystem operation.
    // This connection changes no rows and releases the reservation when dropped.
    let lease = store.connect()?;
    lease.batch("BEGIN IMMEDIATE")?;
    match directory(&registry) {
        Ok(()) => {
            if registry.canonicalize()?.parent() != Some(store.root()) {
                return Err(invalid("Plugin registry escapes workspace"));
            }
            for item in fs::read_dir(&registry)? {
                if item?.file_name().to_string_lossy().eq_ignore_ascii_case(id) {
                    return Err(Error::Conflict(format!("Plugin {id} is already installed")));
                }
            }
            fs::rename(&root, registry.join(id))?;
        }
        Err(Error::Io(e)) if e.kind() == std::io::ErrorKind::NotFound => {
            let pending = stage.0.join("registry");
            fs::create_dir(&pending)?;
            fs::rename(&root, pending.join(id))?;
            fs::rename(&pending, &registry)?;
        }
        Err(error) => return Err(error),
    }
    Ok(manifest)
}
