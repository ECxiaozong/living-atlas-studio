//! Portable ZIP32 workspaces with consistent SQLite snapshots and staged validation.
use crate::{
    Error, Result,
    json::Json,
    plugin_zip::{inflate_to, update_crc},
    plugins::package_path,
    sha256,
    sqlite::Connection,
    store::{self, Store},
};
use std::{
    collections::HashSet,
    fs::{self, File},
    io::{self, BufReader, Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
};

pub const LIMIT: u64 = 2 * 1024 * 1024 * 1024;
const MAX_FILES: usize = 20000;

fn invalid() -> Error {
    Error::Invalid("Unsupported or damaged ZIP archive".into())
}
fn u16_at(bytes: &[u8], offset: usize) -> Result<u16> {
    Ok(u16::from_le_bytes(
        bytes
            .get(offset..offset + 2)
            .ok_or_else(invalid)?
            .try_into()
            .unwrap(),
    ))
}
fn u32_at(bytes: &[u8], offset: usize) -> Result<u32> {
    Ok(u32::from_le_bytes(
        bytes
            .get(offset..offset + 4)
            .ok_or_else(invalid)?
            .try_into()
            .unwrap(),
    ))
}
fn read_at<const N: usize>(file: &mut File, offset: u64) -> Result<[u8; N]> {
    let mut bytes = [0; N];
    file.seek(SeekFrom::Start(offset))?;
    file.read_exact(&mut bytes)?;
    Ok(bytes)
}

/// Extract into a private, empty staging directory owned by the caller.
pub fn extract(archive: &Path, root: &Path) -> Result<()> {
    if fs::read_dir(root)?.next().is_some() {
        return Err(Error::Invalid("ZIP staging directory must be empty".into()));
    }
    let mut file = File::open(archive)?;
    let length = file.metadata()?.len();
    if !(22..=LIMIT).contains(&length) {
        return Err(invalid());
    }
    let tail_size = length.min(65557);
    file.seek(SeekFrom::End(-(tail_size as i64)))?;
    let mut tail = vec![0; tail_size as usize];
    file.read_exact(&mut tail)?;
    let end = (0..=tail.len() - 22)
        .rev()
        .find(|&i| {
            tail[i..].starts_with(b"PK\x05\x06")
                && u16_at(&tail, i + 20).is_ok_and(|n| i + 22 + n as usize == tail.len())
        })
        .ok_or_else(invalid)?;
    let entries = u16_at(&tail, end + 10)? as usize;
    if u16_at(&tail, end + 4)? != 0
        || u16_at(&tail, end + 6)? != 0
        || u16_at(&tail, end + 8)? as usize != entries
        || entries == 0
        || entries > MAX_FILES
    {
        return Err(invalid());
    }
    let central = u64::from(u32_at(&tail, end + 16)?);
    let central_end = central + u64::from(u32_at(&tail, end + 12)?);
    if central_end != length - tail_size + end as u64 {
        return Err(invalid());
    }
    let mut offset = central;
    let mut total = 0u64;
    let mut paths = HashSet::new();
    for _ in 0..entries {
        let head = read_at::<46>(&mut file, offset)?;
        if !head.starts_with(b"PK\x01\x02")
            || u16_at(&head, 8)? & !0x80e != 0
            || u16_at(&head, 34)? != 0
        {
            return Err(invalid());
        }
        let mode = u32_at(&head, 38)? >> 16 & 0xf000;
        if !matches!(mode, 0 | 0x4000 | 0x8000) {
            return Err(invalid());
        }
        let name_len = u16_at(&head, 28)? as usize;
        let mut name = vec![0; name_len];
        file.read_exact(&mut name)?;
        offset +=
            (46 + name_len + u16_at(&head, 30)? as usize + u16_at(&head, 32)? as usize) as u64;
        if offset > central_end {
            return Err(invalid());
        }
        let name = std::str::from_utf8(&name).map_err(|_| invalid())?;
        let clean = name.strip_suffix('/').unwrap_or(name);
        if !package_path(clean) || !paths.insert(clean.to_lowercase()) {
            return Err(invalid());
        }
        let destination = root.join(clean);
        let expected_crc = u32_at(&head, 16)?;
        let compressed = u64::from(u32_at(&head, 20)?);
        let unpacked = u64::from(u32_at(&head, 24)?);
        total += unpacked;
        let directory = name.ends_with('/');
        if total > LIMIT
            || (directory && (unpacked != 0 || mode == 0x8000))
            || (!directory && mode == 0x4000)
        {
            return Err(invalid());
        }
        let local = u64::from(u32_at(&head, 42)?);
        let header = read_at::<30>(&mut file, local)?;
        let method = u16_at(&head, 10)?;
        let flags = u16_at(&head, 8)?;
        if !header.starts_with(b"PK\x03\x04")
            || u16_at(&header, 6)? != flags
            || u16_at(&header, 8)? != method
            || u16_at(&header, 26)? as usize != name_len
            || (flags & 8 == 0 && header[14..26] != head[16..28])
        {
            return Err(invalid());
        }
        let start = local + 30 + name_len as u64 + u64::from(u16_at(&header, 28)?);
        if start + compressed > central {
            return Err(invalid());
        }
        let mut local_name = vec![0; name_len];
        file.read_exact(&mut local_name)?;
        if local_name != name.as_bytes() {
            return Err(invalid());
        }
        file.seek(SeekFrom::Start(start))?;
        let source = (&mut file).take(compressed);
        let mut target: Box<dyn Write> = if directory {
            fs::create_dir_all(destination)?;
            Box::new(io::sink())
        } else {
            fs::create_dir_all(destination.parent().ok_or_else(invalid)?)?;
            Box::new(
                File::options()
                    .write(true)
                    .create_new(true)
                    .open(destination)?,
            )
        };
        let (written, crc) = match method {
            0 if compressed == unpacked => transfer(source, &mut target)?,
            8 => {
                let mut checked = CheckedWriter::new(&mut target);
                inflate_to(BufReader::new(source), unpacked as usize, &mut checked)?;
                (checked.written, !checked.crc)
            }
            _ => return Err(invalid()),
        };
        if written != unpacked || crc != expected_crc {
            return Err(invalid());
        }
    }
    if offset != central_end {
        return Err(invalid());
    }
    Ok(())
}

struct CheckedWriter<W> {
    output: W,
    written: u64,
    crc: u32,
}
impl<W> CheckedWriter<W> {
    fn new(output: W) -> Self {
        Self {
            output,
            written: 0,
            crc: !0,
        }
    }
}
impl<W: Write> Write for CheckedWriter<W> {
    fn write(&mut self, data: &[u8]) -> io::Result<usize> {
        let count = self.output.write(data)?;
        self.crc = update_crc(self.crc, &data[..count]);
        self.written += count as u64;
        Ok(count)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.output.flush()
    }
}

fn transfer(mut reader: impl Read, writer: impl Write) -> Result<(u64, u32)> {
    let mut writer = CheckedWriter::new(writer);
    io::copy(&mut reader, &mut writer)?;
    Ok((writer.written, !writer.crc))
}

fn write_zip(files: &[(String, PathBuf)], output: &Path) -> Result<()> {
    let mut zip = ZipWriter::new(File::create_new(output)?);
    for (name, path) in files {
        let source = (!name.ends_with('/'))
            .then(|| File::open(path))
            .transpose()?;
        let length = source
            .as_ref()
            .map(File::metadata)
            .transpose()?
            .map_or(0, |m| m.len());
        zip.entry(name, source, length)?;
    }
    zip.finish()?.sync_all()?;
    Ok(())
}

pub(crate) struct ZipWriter<W> {
    archive: W,
    central: Vec<u8>,
    names: HashSet<String>,
}

impl<W: Write + Seek> ZipWriter<W> {
    pub(crate) fn new(archive: W) -> Self {
        Self {
            archive,
            central: Vec::new(),
            names: HashSet::new(),
        }
    }

    pub(crate) fn entry(
        &mut self,
        name: &str,
        source: Option<impl Read>,
        length: u64,
    ) -> Result<()> {
        let directory = name.ends_with('/');
        if self.names.len() == MAX_FILES
            || !package_path(name.trim_end_matches('/'))
            || !self.names.insert(name.to_lowercase())
        {
            return Err(invalid());
        }
        let name = name.as_bytes();
        let offset = self.archive.stream_position()?;
        if length > LIMIT.saturating_sub(offset) || name.len() > u16::MAX as usize {
            return Err(invalid());
        }
        write_header(
            &mut self.archive,
            b"PK\x03\x04",
            &[20, 0x0800, 0, 0, 33],
            &[0, length as u32, length as u32],
            &[name.len() as u16, 0],
        )?;
        self.archive.write_all(name)?;
        let (size, crc) = if let Some(source) = source {
            transfer(source.take(length + 1), &mut self.archive)?
        } else {
            (0, 0)
        };
        if size != length {
            return Err(Error::Conflict(
                "Workspace file changed while exporting".into(),
            ));
        }
        let next = self.archive.stream_position()?;
        self.archive.seek(SeekFrom::Start(offset + 14))?;
        self.archive.write_all(&crc.to_le_bytes())?;
        self.archive.seek(SeekFrom::Start(next))?;
        write_header(
            &mut self.central,
            b"PK\x01\x02",
            &[20, 20, 0x0800, 0, 0, 33],
            &[crc, size as u32, size as u32],
            &[name.len() as u16, 0, 0, 0, 0],
        )?;
        self.central
            .extend(if directory { 16_u32 } else { 0 }.to_le_bytes());
        self.central.extend((offset as u32).to_le_bytes());
        self.central.extend(name);
        Ok(())
    }
    pub(crate) fn finish(mut self) -> Result<W> {
        let start = self.archive.stream_position()?;
        if start + self.central.len() as u64 + 22 > LIMIT {
            return Err(invalid());
        }
        self.archive.write_all(&self.central)?;
        let count = self.names.len() as u16;
        write_header(
            &mut self.archive,
            b"PK\x05\x06",
            &[0, 0, count, count],
            &[self.central.len() as u32, start as u32],
            &[0],
        )?;
        Ok(self.archive)
    }
}

fn write_header(
    mut out: impl Write,
    signature: &[u8],
    a: &[u16],
    b: &[u32],
    c: &[u16],
) -> io::Result<()> {
    out.write_all(signature)?;
    for word in a {
        out.write_all(&word.to_le_bytes())?;
    }
    for word in b {
        out.write_all(&word.to_le_bytes())?;
    }
    for word in c {
        out.write_all(&word.to_le_bytes())?;
    }
    Ok(())
}

const DATABASE: &str = "workspace.sqlite";
const MANIFEST: &str = "manifest.json";
const MANIFEST_LIMIT: u64 = 16 * 1024 * 1024;

pub(crate) struct Stage(pub(crate) PathBuf);

impl Drop for Stage {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn private_dir(path: &Path) -> io::Result<()> {
    let mut builder = fs::DirBuilder::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(path)
}

pub(crate) fn stage(parent: &Path) -> Result<Stage> {
    use std::sync::atomic::{AtomicU64, Ordering};
    static NEXT: AtomicU64 = AtomicU64::new(0);
    loop {
        let path = parent.join(format!(
            ".atlas-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        match private_dir(&path) {
            Ok(()) => return Ok(Stage(path)),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error.into()),
        }
    }
}

fn destination(path: &Path) -> Result<PathBuf> {
    let name = path.file_name().ok_or_else(invalid)?;
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    let path = parent.canonicalize()?.join(name);
    match fs::symlink_metadata(&path) {
        Ok(_) => Err(Error::Conflict(format!(
            "Destination already exists: {}",
            path.display()
        ))),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(path),
        Err(error) => Err(error.into()),
    }
}

fn is_latlas(path: &Path) -> bool {
    path.extension()
        .is_some_and(|ext| ext.eq_ignore_ascii_case("latlas"))
}

pub fn export(store: &Store, output: &Path) -> Result<()> {
    export_package(store, output, false)
}

/// Studio's workspace ZIP also carries its project-local widget files and plugins.
pub fn export_studio_zip(store: &Store, output: &Path) -> Result<()> {
    export_package(store, output, true)
}

fn export_package(store: &Store, output: &Path, studio_zip: bool) -> Result<()> {
    let output = destination(output)?;
    if output.starts_with(store.root()) {
        return Err(Error::Invalid(
            "Choose an archive destination outside the workspace".into(),
        ));
    }
    let stage = stage(output.parent().unwrap())?;
    let snapshot = stage.0.join(DATABASE);
    store.scrubbed_snapshot(&snapshot)?;
    let db = Connection::open(&snapshot, false)?;
    let strict = !studio_zip && is_latlas(&output);
    let assets = catalog(&db, store.root(), strict)?;
    let mut files = vec![(DATABASE.into(), snapshot.clone())];
    if strict {
        let metadata = db
            .one(
                "SELECT id,origin_workspace_id FROM workspace WHERE singleton=1",
                &[],
            )?
            .ok_or_else(invalid)?;
        let timestamp = db
            .one("SELECT strftime('%Y-%m-%dT%H:%M:%SZ','now') AS value", &[])?
            .ok_or_else(invalid)?;
        let mut manifest = Json::object([
            ("format_version", "1.0".into()),
            ("schema_version", 1_i64.into()),
            ("workspace_id", metadata["id"].clone()),
            ("created_at", timestamp["value"].clone()),
            ("producer_app_version", env!("CARGO_PKG_VERSION").into()),
            ("required_features", Vec::<Json>::new().into()),
            ("database", file_record(&snapshot, DATABASE)?),
            ("assets", assets.clone().into()),
        ]);
        if metadata["origin_workspace_id"] != Json::Null {
            manifest.set(
                "origin_workspace_id",
                metadata["origin_workspace_id"].clone(),
            )?;
        }
        if let Some(extensions) = store::setting(&db, "package.extensions")?.fields() {
            manifest.set("extensions", Json::Object(extensions.clone()))?;
        }
        validate_manifest(&manifest, &metadata["id"])?;
        let file = stage.0.join(MANIFEST);
        fs::write(&file, manifest.encode())?;
        files.push((MANIFEST.into(), file));
        for asset in assets {
            let path = asset["path"].text();
            files.push((path.into(), store.root().join(path)));
        }
    } else if studio_zip {
        for entry in fs::read_dir(store.root())? {
            let entry = entry?;
            let name = entry.file_name();
            let name = name.to_str().ok_or_else(invalid)?;
            if name.starts_with('.')
                || name.starts_with(DATABASE)
                || matches!(name, "tmp" | MANIFEST)
            {
                continue;
            }
            collect_files(store.root(), name, &mut files, studio_zip)?;
        }
    } else {
        match fs::symlink_metadata(store.root().join("assets")) {
            Ok(metadata) if metadata.is_dir() => {
                collect_files(store.root(), "assets", &mut files, false)?
            }
            Ok(_) => return Err(invalid()),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }
    }
    drop(db);
    if !files.iter().any(|(name, _)| name.starts_with("assets/")) {
        // Explicitly retain the asset directory for empty workspaces.
        files.push(("assets/".into(), stage.0.join("assets")));
    }
    let zip = stage.0.join("workspace.zip");
    write_zip(&files, &zip)?;
    // Verify that immutable assets did not change between hashing and writing.
    if strict {
        let verify = stage.0.join("verify");
        private_dir(&verify)?;
        extract(&zip, &verify)?;
        validate_workspace(&verify, true)?;
    }
    publish_file(&zip, &output)
}

pub(crate) fn publish_file(zip: &Path, output: &Path) -> Result<()> {
    match fs::hard_link(zip, output) {
        Ok(()) => return Ok(()),
        Err(error) if error.kind() == io::ErrorKind::AlreadyExists => return Err(error.into()),
        // A removable drive may not support hard links.
        Err(_) => {}
    }
    let mut target = File::options().write(true).create_new(true).open(output)?;
    let result = (|| {
        io::copy(&mut File::open(zip)?, &mut target)?;
        target.sync_all()
    })();
    drop(target);
    if result.is_err() {
        let _ = fs::remove_file(output);
    }
    Ok(result?)
}

pub fn import(source: &Path, output: &Path) -> Result<()> {
    let output = destination(output)?;
    let stage = stage(output.parent().unwrap())?;
    extract(source, &stage.0)?;
    validate_workspace(&stage.0, is_latlas(source))?;
    fs::create_dir_all(stage.0.join("assets"))?;
    // Reserve the final name exclusively before publishing the validated entries.
    private_dir(&output)?;
    #[cfg(not(windows))]
    let result = fs::rename(&stage.0, &output).map_err(Error::from);
    // Windows cannot replace an existing directory with rename.
    #[cfg(windows)]
    let result = (|| {
        for entry in fs::read_dir(&stage.0)? {
            let entry = entry?;
            fs::rename(entry.path(), output.join(entry.file_name()))?;
        }
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(output);
    }
    result
}

fn collect_files(
    root: &Path,
    relative: &str,
    files: &mut Vec<(String, PathBuf)>,
    studio_zip: bool,
) -> Result<()> {
    let path = root.join(relative);
    let ty = fs::symlink_metadata(&path)?.file_type();
    if studio_zip && ty.is_symlink() {
        return Ok(());
    }
    if !package_path(relative) || path.canonicalize()? != path {
        return Err(invalid());
    }
    if ty.is_dir() {
        for entry in fs::read_dir(path)? {
            let entry = entry?;
            let filename = entry.file_name();
            let filename = filename.to_str().ok_or_else(invalid)?;
            if studio_zip && filename.starts_with('.') {
                continue;
            }
            collect_files(root, &format!("{relative}/{filename}"), files, studio_zip)?;
        }
    } else if ty.is_file() && files.len() < MAX_FILES {
        files.push((relative.into(), path));
    } else {
        return Err(invalid());
    }
    Ok(())
}

fn file_record(path: &Path, relative: &str) -> Result<Json> {
    let meta = fs::symlink_metadata(path)?;
    if !meta.is_file() || meta.len() > LIMIT {
        return Err(invalid());
    }
    let (size, hash) = sha256::hex_reader(File::open(path)?.take(LIMIT + 1))?;
    Ok(Json::object([
        ("path", relative.into()),
        ("bytes", (size as i64).into()),
        ("sha256", hash.into()),
    ]))
}

fn catalog(db: &Connection, root: &Path, strict: bool) -> Result<Vec<Json>> {
    let mut records = Vec::new();
    for row in db.query("SELECT sha256, relative_path AS path, byte_count AS bytes, media_type, status FROM asset ORDER BY sha256", &[])? {
        let relative = row["path"].text();
        if !relative.starts_with("assets/") || !package_path(relative)
            || (strict && row["status"].text() != "ready") {
            return Err(Error::Invalid(format!("Invalid archived asset: {relative}")));
        }
        let root_file = root.join(relative);
        if root_file.canonicalize()? != root_file {
            return Err(invalid());
        }
        let mut record = file_record(&root_file, relative)?;
        verify_record(&row, &record)?;
        record.set("media_type", row["media_type"].clone())?;
        records.push(record);
    }
    Ok(records)
}

fn verify_record(expected: &Json, actual: &Json) -> Result<()> {
    if expected["bytes"] != actual["bytes"] || expected["sha256"] != actual["sha256"] {
        return Err(Error::Invalid(format!(
            "Archive member failed checksum: {}",
            actual["path"].text()
        )));
    }
    Ok(())
}

fn valid_uuid(value: &Json) -> bool {
    let id = value.text();
    id.len() == 36
        && id.bytes().enumerate().all(|(index, b)| {
            if matches!(index, 8 | 13 | 18 | 23) {
                b == b'-'
            } else {
                b.is_ascii_digit() || matches!(b, b'a'..=b'f')
            }
        })
}

fn validate_manifest(manifest: &Json, id: &Json) -> Result<()> {
    let database = &manifest["database"];
    if manifest["format_version"].text() != "1.0"
        || manifest["schema_version"].i64() != Some(1)
        || !valid_uuid(&manifest["workspace_id"])
        || &manifest["workspace_id"] != id
        || (manifest["origin_workspace_id"] != Json::Null
            && !valid_uuid(&manifest["origin_workspace_id"]))
        || !manifest["created_at"].text().ends_with('Z')
        || !(1..=64).contains(&manifest["producer_app_version"].text().chars().count())
        || !matches!(&manifest["required_features"], Json::Null)
            && !matches!(&manifest["required_features"], Json::Array(items) if items.is_empty())
        || manifest["extensions"] != Json::Null && manifest["extensions"].fields().is_none()
        || database["path"].text() != DATABASE
        || !store::is_hash(database["sha256"].text())
        || !database["bytes"].i64().is_some_and(|n| n > 0)
        || !matches!(&manifest["assets"], Json::Array(_))
    {
        return Err(Error::Invalid(
            "Invalid Living Atlas project manifest".into(),
        ));
    }
    for asset in manifest["assets"].array() {
        let hash = asset["sha256"].text();
        if !store::is_hash(hash)
            || asset["path"].text() != format!("assets/{}/{hash}", &hash[..2])
            || !(1..=128).contains(&asset["media_type"].text().chars().count())
            || !asset["bytes"].i64().is_some_and(|n| n >= 0)
        {
            return Err(invalid());
        }
    }
    Ok(())
}

fn validate_workspace(root: &Path, require_manifest: bool) -> Result<()> {
    let root = root.canonicalize()?;
    if !root.join(DATABASE).is_file()
        || [
            "workspace.sqlite-wal",
            "workspace.sqlite-shm",
            "workspace.sqlite-journal",
        ]
        .iter()
        .any(|name| root.join(name).exists())
    {
        return Err(Error::Invalid(
            "Expected a standalone workspace.sqlite snapshot".into(),
        ));
    }
    let store = Store::open(&root)?;
    let db = store.read_only()?;
    let check = db.query("PRAGMA quick_check", &[])?;
    if check.len() != 1
        || check[0]["quick_check"].text() != "ok"
        || !db.query("PRAGMA foreign_key_check", &[])?.is_empty()
    {
        return Err(Error::Invalid(
            "Archived SQLite database failed integrity checks".into(),
        ));
    }
    let manifest_path = root.join(MANIFEST);
    if require_manifest || manifest_path.exists() {
        let mut data = String::new();
        File::open(&manifest_path)?
            .take(MANIFEST_LIMIT + 1)
            .read_to_string(&mut data)?;
        if data.len() as u64 > MANIFEST_LIMIT {
            return Err(invalid());
        }
        let manifest = Json::parse(&data)?;
        validate_manifest(&manifest, &store::workspace(&db)?["id"])?;
        verify_record(
            &manifest["database"],
            &file_record(&root.join(DATABASE), DATABASE)?,
        )?;
        let mut expected = manifest["assets"].array().to_vec();
        expected.sort_by(|a, b| a["path"].text().cmp(b["path"].text()));
        let mut actual = catalog(&db, &root, true)?;
        actual.sort_by(|a, b| a["path"].text().cmp(b["path"].text()));
        if actual != expected {
            return Err(Error::Invalid(
                "Archived assets differ from the project manifest".into(),
            ));
        }
        let mut files = Vec::new();
        if root.join("assets").exists() {
            collect_files(&root, "assets", &mut files, false)?;
        }
        if files.len() != expected.len()
            || fs::read_dir(&root)?.any(|entry| {
                entry.is_err()
                    || !matches!(
                        entry.unwrap().file_name().to_str(),
                        Some(DATABASE | MANIFEST | "assets")
                    )
            })
        {
            return Err(invalid());
        }
    } else {
        catalog(&db, &root, false)?;
    }
    Ok(())
}
