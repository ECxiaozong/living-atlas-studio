//! A readable workspace snapshot. Wiki targets are allocated before rendering relations.
use crate::{
    Error, Result, archive, board_markdown as md,
    json::Json,
    mutations::stamp,
    sha256,
    store::{self, Store},
};
use std::{
    collections::{BTreeSet, HashMap, HashSet},
    fmt::Write as _,
    fs,
    io::{Cursor, Seek, Write},
    path::Path,
};

#[derive(Debug, Default, PartialEq, Eq)]
pub struct ObsidianExportSummary {
    pub board_count: usize,
    pub card_count: usize,
    pub asset_count: usize,
}

struct Vault<'a> {
    store: &'a Store,
    db: &'a crate::sqlite::Connection,
    write: &'a mut dyn FnMut(&str, &[u8]) -> Result<()>,
    asset_names: HashMap<String, String>,
    card_stems: HashSet<String>,
    board_links: Vec<String>,
    summary: ObsidianExportSummary,
}

fn slug(title: &str) -> String {
    let value = title
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join("-");
    if value.is_empty() {
        "note".into()
    } else {
        value.chars().take(40).collect()
    }
}

fn wiki(path: &str, title: &str) -> String {
    let alias = title
        .lines()
        .collect::<Vec<_>>()
        .join(" ")
        .replace('|', "｜")
        .replace('[', "［")
        .replace(']', "］");
    format!("[[{path}|{alias}]]")
}

fn card_title(card: &Json) -> &str {
    card["title"]
        .as_str()
        .filter(|s| !s.is_empty())
        .unwrap_or("Untitled")
}

fn callouts(marks: &[Json], target: &str) -> String {
    let mut out = String::new();
    for mark in marks
        .iter()
        .filter(|m| m["target_id"].text() == target && !store::resolved(m))
    {
        let kind = match mark["kind"].text() {
            "risk" | "warning" => "warning",
            "question" => "question",
            _ => "note",
        };
        writeln!(out, "\n> [!{kind}]").unwrap();
        for line in mark["note"].text().lines() {
            writeln!(out, "> {line}").unwrap();
        }
    }
    out
}

fn extension(mime: &str) -> &str {
    match mime {
        "image/png" => "png",
        "image/jpeg" => "jpg",
        "image/webp" => "webp",
        "image/svg+xml" => "svg",
        "image/gif" => "gif",
        "image/avif" => "avif",
        "image/heic" => "heic",
        "image/tiff" => "tiff",
        "image/bmp" => "bmp",
        "image/x-icon" => "ico",
        "application/pdf" => "pdf",
        "audio/mpeg" => "mp3",
        "audio/wav" | "audio/x-wav" => "wav",
        "audio/mp4" => "m4a",
        "audio/aac" => "aac",
        "audio/ogg" => "ogg",
        "audio/flac" => "flac",
        "video/mp4" => "mp4",
        "video/webm" => "webm",
        "video/quicktime" => "mov",
        _ => "bin",
    }
}

// Parse an inline Markdown destination, including angle brackets, balanced parentheses
// and an optional link title. The caller leaves unrecognized syntax byte-for-byte intact.
fn markdown_link(text: &str) -> Option<(&str, &str, &str)> {
    let (label, dest) = text
        .strip_prefix("![")
        .or_else(|| text.strip_prefix('['))?
        .split_once("](")?;
    if label.contains(['[', ']']) {
        return None;
    }
    let dest = dest.trim_start();
    let (reference, tail) = if let Some(angle) = dest.strip_prefix('<') {
        angle.split_once('>')?
    } else {
        let mut depth = 0;
        let end = dest.char_indices().find_map(|(index, c)| {
            match c {
                '(' => depth += 1,
                ')' if depth > 0 => depth -= 1,
                ')' => return Some(index),
                c if c.is_whitespace() && depth == 0 => return Some(index),
                _ => {}
            }
            None
        })?;
        dest.split_at(end)
    };
    let tail = tail.trim_start();
    let tail = if let Some(quote) = tail.chars().next().filter(|c| matches!(c, '"' | '\'')) {
        tail[1..].split_once(quote)?.1.trim_start()
    } else {
        tail
    };
    Some((label, reference, tail.strip_prefix(')')?))
}

fn bare_reference(text: &str) -> Option<&str> {
    // Raw content-addressed references can also occur outside Markdown link syntax.
    let prefix = [
        "atlas-image://",
        "atlas-asset://",
        "atlas-image:",
        "atlas-asset:",
        "../assets/",
        "./assets/",
        "assets/",
    ]
    .into_iter()
    .find(|p| text.starts_with(p))?;
    let length = prefix.len()
        + if prefix.ends_with("assets/") {
            3 + 64
        } else {
            64
        };
    let candidate = text.get(..length)?;
    let hash = candidate.get(length - 64..)?;
    if !store::is_hash(hash)
        || text[length..].starts_with(|c: char| c.is_alphanumeric() || "._/-".contains(c))
    {
        return None;
    }
    Some(candidate)
}

fn asset_key<'a>(reference: &'a str, aliases: &'a Json) -> Option<&'a str> {
    if let Some(hash) = aliases[reference].as_str().filter(|s| store::is_hash(s)) {
        return Some(hash);
    }
    for prefix in ["atlas-image:", "atlas-asset:"] {
        if let Some(rest) = reference.strip_prefix(prefix) {
            let hash = rest.strip_prefix("//").unwrap_or(rest);
            let stem = hash.split_once('.').map_or(hash, |(stem, _)| stem);
            return store::is_hash(stem).then_some(stem);
        }
    }
    if store::is_hash(reference) {
        return Some(reference);
    }
    let key = ["../assets/", "./assets/", "/api/assets/", "assets/"]
        .iter()
        .find_map(|prefix| reference.strip_prefix(prefix))?;
    if let Some((bucket, hash)) = key.split_once('/')
        && store::is_hash(hash)
    {
        return (bucket == &hash[..2]).then_some(hash);
    }
    store::safe_relative(key).then_some(key)
}

impl<'a> Vault<'a> {
    fn new(
        store: &'a Store,
        db: &'a crate::sqlite::Connection,
        write: &'a mut dyn FnMut(&str, &[u8]) -> Result<()>,
    ) -> Self {
        Self {
            store,
            db,
            write,
            asset_names: HashMap::new(),
            card_stems: HashSet::new(),
            board_links: Vec::new(),
            summary: ObsidianExportSummary::default(),
        }
    }

    fn asset(&mut self, reference: &str, aliases: &Json) -> Result<Option<String>> {
        let key = asset_key(reference, aliases).or_else(|| {
            // Older workspaces kept flat attachments referenced by basename alone.
            (store::safe_relative(reference)
                && !reference.contains('/')
                && Path::new(reference).extension().is_some()
                && self.store.root().join("assets").join(reference).is_file())
            .then_some(reference)
        });
        let Some(key) = key else {
            return Ok(None);
        };
        if let Some(path) = self.asset_names.get(key) {
            return Ok(Some(path.clone()));
        }
        let file = self.store.read_asset(self.db, key)?;
        let hash = if store::is_hash(key) {
            key.to_owned()
        } else {
            sha256::hex(&file.bytes)
        };
        let path = self
            .asset_names
            .get(&hash)
            .cloned()
            .unwrap_or_else(|| format!("assets/{hash}.{}", extension(&file.mime)));
        if !self.asset_names.contains_key(&hash) {
            (self.write)(&path, &file.bytes)?;
            self.summary.asset_count += 1;
        }
        self.asset_names.insert(hash, path.clone());
        self.asset_names.insert(key.into(), path.clone());
        Ok(Some(path))
    }

    fn rewrite_line(&mut self, line: &str, aliases: &Json) -> Result<String> {
        let mut text = line;
        let mut out = String::new();
        while !text.is_empty() {
            let mut consumed = text.chars().next().unwrap().len_utf8();
            if text.starts_with('`') {
                let run = md::backtick_run(text);
                consumed =
                    md::code_span(text, run).map_or(run, |(_, rest)| text.len() - rest.len());
            } else if text.starts_with('\\')
                && text.as_bytes().get(1).is_some_and(u8::is_ascii_punctuation)
            {
                consumed = 2;
            } else if let Some(wiki) = text.strip_prefix("[[")
                && let Some((inside, rest)) = wiki.split_once("]]")
            {
                let (target, suffix) =
                    inside.split_once('|').map_or((inside, ""), |(target, _)| {
                        (target, &inside[target.len()..])
                    });
                if asset_key(target, &Json::Null).is_some()
                    && let Some(path) = self.asset(target, &Json::Null)?
                {
                    write!(out, "[[{path}{suffix}]]").unwrap();
                    text = rest;
                    continue;
                }
                consumed = text.len() - rest.len();
            } else if let Some((label, reference, rest)) = markdown_link(text) {
                if let Some(path) = self.asset(reference, aliases)? {
                    if text.starts_with('!') {
                        write!(out, "![[{path}]]").unwrap();
                    } else {
                        write!(out, "[{label}](../{path})").unwrap();
                    }
                    text = rest;
                    continue;
                }
                consumed = text.len() - rest.len();
            } else if let Some(reference) = bare_reference(text)
                && !line[..line.len() - text.len()]
                    .ends_with(|c: char| c.is_alphanumeric() || "._/:-".contains(c))
                && let Some(path) = self.asset(reference, aliases)?
            {
                write!(out, "![[{path}]]").unwrap();
                text = &text[reference.len()..];
                continue;
            }
            out.push_str(&text[..consumed]);
            text = &text[consumed..];
        }
        Ok(out)
    }

    fn body(&mut self, card: &Json) -> Result<String> {
        let state = &card["reader_state"];
        let aliases = &card["image_refs"];
        let text = card["markdown"]
            .as_str()
            .filter(|s| !s.is_empty())
            .unwrap_or(card["ocr"].text());
        let mut body = Vec::new();
        let mut embeds = BTreeSet::new();
        let mut fence = None;
        let mut media = false;
        for line in text.split('\n') {
            if let Some(marker) = fence {
                if md::closes(line, marker) {
                    fence = None;
                } else if media
                    && let Some((key, source)) = line.split_once(':')
                    && matches!(key.trim(), "file" | "src" | "url" | "poster")
                    && let Some(path) = self.asset(source.trim(), aliases)?
                {
                    body.push(format!("{key}: ../{path}"));
                    embeds.insert(path);
                    continue;
                }
            } else if let Some((marker, info)) = md::fence(line) {
                fence = Some(marker);
                media = info == "atlas-media";
            } else {
                body.push(self.rewrite_line(line, aliases)?);
                continue;
            }
            body.push(line.to_owned());
        }
        let mut body = body.join("\n");
        if state["role"].text() == "diagram" && !body.contains("```") {
            body = format!("```mermaid\n{body}\n```");
        }
        for reference in [
            state["image_asset"].as_str(),
            state["media"]["source"].as_str(),
            state["media"]["poster"].as_str(),
            state["pdf_page"]["sourceSHA256"].as_str(),
            (card["document_kind"].text() == "pdf").then(|| card["original_asset_sha256"].text()),
        ]
        .into_iter()
        .flatten()
        {
            if let Some(path) = self.asset(reference, aliases)? {
                embeds.insert(path);
            }
        }
        for path in embeds {
            let embed = format!("![[{path}]]");
            if !body.contains(&embed) {
                body = format!("{embed}\n\n{body}");
            }
        }
        Ok(body)
    }

    fn card_path(&mut self, card: &Json) -> String {
        let id = card["id"].text();
        let uuid = id.len() == 36
            && id.bytes().enumerate().all(|(i, c)| {
                if matches!(i, 8 | 13 | 18 | 23) {
                    c == b'-'
                } else {
                    c.is_ascii_hexdigit()
                }
            });
        let identifier = if uuid {
            id.to_ascii_lowercase()
        } else {
            sha256::hex(id.as_bytes())
        };
        let base = format!("Cards/{}-{}", slug(card_title(card)), &identifier[..10]);
        let mut path = base.clone();
        for n in 2.. {
            if self.card_stems.insert(path.clone()) {
                break;
            }
            path = format!("{base}-{n}");
        }
        path
    }

    fn index_canvas<'s>(
        &mut self,
        canvas: &'s Json,
        cards: &'s [Json],
        regions: &'s [Json],
        edges: &[Json],
        boards: &'s [Json],
    ) -> Result<CanvasIndex<'s>> {
        let id = canvas["id"].text();
        let cards = spatial_order(cards);
        let regions = spatial_order(regions);
        let owners = region_owners(&cards, &regions);
        let mut members = HashMap::<Option<&str>, Vec<&Json>>::new();
        let mut notes = HashMap::new();
        for card in cards {
            let owner = card["reader_state"]["board_id"]
                .as_str()
                .filter(|s| !s.is_empty())
                .or_else(|| owners.get(card["parent_region_id"].text()).copied());
            members.entry(owner).or_default().push(card);
            let path = self.card_path(card);
            let link = wiki(&path, card_title(card));
            notes.insert(
                card["id"].text(),
                CardNote {
                    path,
                    link,
                    related: BTreeSet::new(),
                },
            );
        }
        for edge in edges {
            let from = edge["from"].text();
            let to = edge["to"].text();
            connect(&mut notes, from, to);
            if edge["direction"].text() == "undirected" {
                connect(&mut notes, to, from);
            }
        }

        let mut groups = Vec::new();
        for board in boards.iter().filter(|b| b["canvas_id"].text() == id) {
            let board_id = board["board_id"].text();
            let saved = store::setting(self.db, &format!("board.title.{board_id}"))?;
            let title = match saved.as_str() {
                Some(title) if !title.is_empty() => title.to_owned(),
                _ => {
                    let modules = members
                        .get(&Some(board_id))
                        .into_iter()
                        .flatten()
                        .filter(|c| c["reader_state"]["role"].text() == "module")
                        .map(|c| card_title(c))
                        .collect::<Vec<_>>();
                    if modules.is_empty() {
                        canvas["title"].text().to_owned()
                    } else {
                        modules.join(" · ")
                    }
                }
            };
            groups.push((Some(board_id), title));
        }
        groups.sort_by(|(id_a, a), (id_b, b)| (a, id_a).cmp(&(b, id_b)));
        if groups.is_empty()
            || members.contains_key(&None)
            || regions.iter().any(|r| !owners.contains_key(r["id"].text()))
        {
            groups.push((None, canvas["title"].text().to_owned()));
        }
        let boards = groups
            .into_iter()
            .map(|(board, title)| {
                let path = format!("Boards/{:02}-{}", self.board_links.len() + 1, slug(&title));
                let backlink = wiki(&path, &title);
                self.board_links.push(format!("- {backlink}"));
                BoardNotes {
                    board,
                    title,
                    path,
                    backlink,
                    cards: members.remove(&board).unwrap_or_default(),
                }
            })
            .collect();
        Ok(CanvasIndex {
            boards,
            notes,
            owners,
            regions,
        })
    }

    fn add_canvas(
        &mut self,
        scene: &Json,
        boards: &[Json],
        marks: &[Json],
        workspace_updated: &str,
    ) -> Result<()> {
        let canvas = &scene["canvas"];
        let CanvasIndex {
            boards,
            notes,
            owners,
            regions,
        } = self.index_canvas(
            canvas,
            scene["cards"].array(),
            scene["regions"].array(),
            scene["edges"].array(),
            boards,
        )?;
        for BoardNotes {
            board,
            title,
            path,
            backlink,
            cards,
        } in boards
        {
            let board_id = board.unwrap_or(canvas["id"].text());
            let updated = cards
                .iter()
                .filter_map(|c| c["updated_at"].as_str())
                .max()
                .unwrap_or(workspace_updated);
            let mut overview = format!(
                "---\nid: {}\ntitle: {}\ntype: living-atlas-board\nupdated_at: {}\n---\n\n# {title}\n",
                Json::from(board_id).encode(),
                Json::from(title.as_str()).encode(),
                Json::from(updated).encode()
            );
            overview += &callouts(marks, board_id);
            let mut sections = HashMap::<Option<&str>, Vec<&Json>>::new();
            for card in cards {
                sections
                    .entry(card["parent_region_id"].as_str())
                    .or_default()
                    .push(card);
            }
            for region in regions.iter().copied().map(Some).chain([None]) {
                let region_id = region.map(|r| r["id"].text());
                let section = sections.remove(&region_id).unwrap_or_default();
                if section.is_empty() && !region_id.is_some_and(|r| owners.get(r).copied() == board)
                {
                    continue;
                }
                let region_title = region.map(|r| r["title"].as_str().unwrap_or("Untitled"));
                writeln!(overview, "\n## {}", region_title.unwrap_or("Ungrouped")).unwrap();
                if let Some(r) = region_id {
                    overview += &callouts(marks, r);
                }
                for card in section {
                    let note = &notes[card["id"].text()];
                    let body = self.body(card)?;
                    let reviews = callouts(marks, card["id"].text());
                    write!(overview, "\n### {}", note.link).unwrap();
                    for tag in card["tags"].array() {
                        write!(overview, " [{}]", tag["name"].text()).unwrap();
                    }
                    writeln!(overview, "\n\n{body}\n{reviews}").unwrap();
                    let content =
                        note.render(card, &title, &backlink, region_title, &body, &reviews);
                    (self.write)(&format!("{}.md", note.path), content.as_bytes())?;
                    self.summary.card_count += 1;
                }
            }
            (self.write)(&format!("{path}.md"), overview.as_bytes())?;
        }
        Ok(())
    }
}

struct CanvasIndex<'a> {
    boards: Vec<BoardNotes<'a>>,
    notes: HashMap<&'a str, CardNote>,
    owners: HashMap<&'a str, &'a str>,
    regions: Vec<&'a Json>,
}

struct BoardNotes<'a> {
    board: Option<&'a str>,
    title: String,
    path: String,
    backlink: String,
    cards: Vec<&'a Json>,
}

struct CardNote {
    path: String,
    link: String,
    related: BTreeSet<String>,
}

impl CardNote {
    fn render(
        &self,
        card: &Json,
        board: &str,
        backlink: &str,
        region: Option<&str>,
        body: &str,
        reviews: &str,
    ) -> String {
        let tags: Vec<_> = card["tags"]
            .array()
            .iter()
            .map(|t| t["name"].clone())
            .collect();
        let status: Vec<_> = tags
            .iter()
            .filter(|t| md::status(t.text()).is_some())
            .cloned()
            .collect();
        let title = card_title(card);
        let mut note = String::from("---\n");
        for (key, value) in [
            ("id", card["id"].clone()),
            ("title", title.into()),
            ("board", board.into()),
            ("region", region.into()),
            ("status", status.into()),
            ("tags", tags.into()),
            ("updated_at", card["updated_at"].clone()),
        ] {
            writeln!(note, "{key}: {}", value.encode()).unwrap();
        }
        writeln!(note, "---\n\n# {title}\n\n{backlink}\n\n{body}").unwrap();
        note += reviews;
        if !self.related.is_empty() {
            note += "\n## Links\n\n";
            for target in &self.related {
                writeln!(note, "- {target}").unwrap();
            }
        }
        note
    }
}

fn connect(notes: &mut HashMap<&str, CardNote>, from: &str, to: &str) {
    if let Some(link) = notes.get(to).map(|n| n.link.clone())
        && let Some(source) = notes.get_mut(from)
    {
        source.related.insert(link);
    }
}

fn spatial_order(rows: &[Json]) -> Vec<&Json> {
    let mut rows: Vec<_> = rows.iter().collect();
    rows.sort_by(|a, b| {
        let axis = |key: &str| {
            a[key]
                .f64()
                .unwrap_or_default()
                .total_cmp(&b[key].f64().unwrap_or_default())
        };
        axis("y")
            .then_with(|| axis("x"))
            .then_with(|| a["id"].text().cmp(b["id"].text()))
    });
    rows
}

fn write_entries(
    store: &Store,
    mut write: impl FnMut(&str, &[u8]) -> Result<()>,
) -> Result<ObsidianExportSummary> {
    store.read_only()?.transaction(false, |db| {
        let meta = db.one("SELECT title,updated_at FROM workspace WHERE singleton=1", &[])?
            .ok_or_else(|| Error::Missing("Workspace metadata is missing".into()))?;
        let boards = store::board_index(db)?;
        let marks = store::stored_marks(db)?;
        let mut vault = Vault::new(store, db, &mut write);
        for canvas in store::canvases(db)? {
            let scene = store::scene(db, Some(canvas["id"].text()))?;
            vault.add_canvas(&scene, &boards, &marks, meta["updated_at"].text())?;
        }
        vault.summary.board_count = vault.board_links.len();
        let readme = format!(
            "---\ntitle: {}\nexported_at: {}\nsource: living-atlas\n---\n\n# {}\n\nBoards: {} · Cards: {} · Assets: {}\n\n{}\n",
            meta["title"].encode(),
            Json::from(stamp(db)?).encode(),
            meta["title"].text(),
            vault.summary.board_count,
            vault.summary.card_count,
            vault.summary.asset_count,
            vault.board_links.join("\n"),
        );
        (vault.write)("README.md", readme.as_bytes())?;
        Ok(vault.summary)
    })
}

// A loose card in a module's region (or nested region) belongs to that board.
fn region_owners<'a>(cards: &[&'a Json], regions: &[&'a Json]) -> HashMap<&'a str, &'a str> {
    let mut owners = HashMap::new();
    for card in cards {
        if let (Some(region), Some(board)) = (
            card["parent_region_id"].as_str(),
            card["reader_state"]["board_id"]
                .as_str()
                .filter(|id| !id.is_empty()),
        ) {
            if card["reader_state"]["role"].text() == "module" {
                owners.insert(region, board);
            } else {
                owners.entry(region).or_insert(board);
            }
        }
    }
    let parents: HashMap<_, _> = regions
        .iter()
        .filter_map(|r| Some((r["id"].text(), r["parent_region_id"].as_str()?)))
        .collect();
    for region in regions {
        let mut ancestors = Vec::new();
        let mut next = region["id"].text();
        while !owners.contains_key(next) && !ancestors.contains(&next) {
            ancestors.push(next);
            let Some(parent) = parents.get(next) else {
                break;
            };
            next = parent;
        }
        if let Some(&board) = owners.get(next) {
            for child in ancestors {
                owners.insert(child, board);
            }
        }
    }
    owners
}

/// Render the same note as the vault, reading attachment bytes only for this card.
pub fn export_single_card_obsidian(store: &Store, card_id: &str) -> Result<String> {
    store.read_only()?.transaction(false, |db| {
        let missing = || Error::NotFound("Card not found".into());
        let raw = store::raw_cards(db, "id", card_id)?
            .pop()
            .ok_or_else(missing)?;
        let card = store::card(db, raw)?;
        let boards = store::board_index(db)?;
        let mut discard_asset = |_: &str, _: &[u8]| Ok(());
        let mut vault = Vault::new(store, db, &mut discard_asset);
        // Earlier canvases reserve numbered board paths and disambiguate card filenames.
        for canvas in store::canvases(db)? {
            let id = canvas["id"].text();
            let selected = card["view_id"].text() == id;
            let placements = store::placement_summaries(db, id)?;
            let regions = store::regions(db, id)?;
            let edges = if selected {
                store::edges(db, &placements)?
            } else {
                Vec::new()
            };
            let index = vault.index_canvas(&canvas, &placements, &regions, &edges, &boards)?;
            if selected {
                let board = index
                    .boards
                    .iter()
                    .find(|b| b.cards.iter().any(|c| c["id"].text() == card_id))
                    .ok_or_else(missing)?;
                let region = regions
                    .iter()
                    .find(|r| r["id"] == card["parent_region_id"])
                    .map(|r| r["title"].as_str().unwrap_or("Untitled"));
                let body = vault.body(&card)?;
                let reviews = callouts(&store::stored_marks(db)?, card_id);
                return Ok(index.notes[card_id].render(
                    &card,
                    &board.title,
                    &board.backlink,
                    region,
                    &body,
                    &reviews,
                ));
            }
        }
        Err(missing())
    })
}

pub fn export_obsidian_vault_zip(store: &Store) -> Result<Vec<u8>> {
    let mut zip = Cursor::new(Vec::new());
    write_zip(store, &mut zip)?;
    Ok(zip.into_inner())
}

fn write_zip(store: &Store, output: impl Write + Seek) -> Result<ObsidianExportSummary> {
    let mut zip = archive::ZipWriter::new(output);
    let summary = write_entries(store, |path, bytes| {
        zip.entry(path, Some(bytes), bytes.len() as u64)
    })?;
    zip.finish()?;
    Ok(summary)
}

/// Publish a ZIP when the destination ends in .zip, otherwise a vault directory.
pub fn export_obsidian_vault(store: &Store, output: &Path) -> Result<ObsidianExportSummary> {
    if !output
        .extension()
        .is_some_and(|s| s.eq_ignore_ascii_case("zip"))
    {
        return write_obsidian_vault_dir(store, output);
    }
    let dest = destination(store, output)?;
    let stage = archive::stage(dest.parent().unwrap())?;
    let path = stage.0.join("vault.zip");
    let mut file = fs::File::create_new(&path)?;
    let summary = write_zip(store, &mut file)?;
    file.sync_all()?;
    drop(file);
    archive::publish_file(&path, &dest)?;
    Ok(summary)
}

fn destination(store: &Store, output: &Path) -> Result<std::path::PathBuf> {
    let parent = output
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."))
        .canonicalize()?;
    let dest = parent.join(
        output
            .file_name()
            .ok_or_else(|| Error::Invalid("Invalid destination".into()))?,
    );
    if dest.starts_with(store.root()) || dest.is_symlink() {
        return Err(Error::Invalid(
            "Choose a destination outside the workspace".into(),
        ));
    }
    Ok(dest)
}

pub fn write_obsidian_vault_dir(store: &Store, output_dir: &Path) -> Result<ObsidianExportSummary> {
    let dest = destination(store, output_dir)?;
    if dest.exists() && (!dest.is_dir() || fs::read_dir(&dest)?.next().transpose()?.is_some()) {
        return Err(Error::Conflict(
            "Choose a new or empty vault directory".into(),
        ));
    }
    let stage = archive::stage(dest.parent().unwrap())?;
    let summary = write_entries(store, |name, bytes| {
        let path = stage.0.join(name);
        fs::create_dir_all(path.parent().unwrap())?;
        Ok(fs::File::create_new(path)?.write_all(bytes)?)
    })?;
    // Windows cannot rename a directory onto an existing empty directory.
    #[cfg(windows)]
    if dest.is_dir() {
        fs::remove_dir(&dest)?;
    }
    fs::rename(&stage.0, dest)?;
    Ok(summary)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn single_card_matches_vault_frontmatter_links_assets_and_open_reviews() -> Result<()> {
        let temp = archive::stage(&std::env::temp_dir())?;
        let store = Store::create(temp.0.join("workspace"), "Study")?;
        let db = store.connect()?;
        db.batch(
            r#"INSERT INTO canvas_view(id,title) VALUES ('atlas','First'),('later','Second');
            INSERT INTO region(id,view_id,x,y,width,height) VALUES ('section','later',0,0,500,500);
            INSERT INTO workspace_settings VALUES ('region.title.section','"Specimens"',1,'now'),
                ('board.title.study','"Field notes"',1,'now');"#,
        )?;
        let image = b"test image";
        fs::write(store.root().join("assets/scan.png"), image)?;
        let card = store.create_card(
            "later",
            "Sample: \"A\"",
            "See [[Index|catalogue]].\n\n![Scan](assets/scan.png)",
            (0.0, 0.0),
            "standard",
            Some("section"),
        )?;
        let id = card["id"].text();
        let neighbor = store.create_sticky_note("later", "Adjacent", "", 40.0, 0.0)?;
        store.connect_cards(id, neighbor["id"].text(), "related_to", "")?;
        db.query(r#"UPDATE placement SET reader_state_json=json_set(reader_state_json,'$.board_id','study',
            '$.tags',json('[{"name":"待确认"},{"name":"field"}]')) WHERE id=?"#, &[id.into()])?;
        for (kind, note) in [
            ("todo", "Compare"),
            ("question", "When?\nWhere?"),
            ("risk", "Fragile"),
        ] {
            store.add_mark(id, kind, note, &Json::Null)?;
        }
        let resolved = store.add_mark(id, "todo", "Already checked", &Json::Null)?;
        store.resolve_mark(resolved["id"].text(), None)?;
        let note = export_single_card_obsidian(&store, id)?;
        let frontmatter = format!(
            "---\nid: {}\ntitle: {}\nboard: \"Field notes\"\nregion: \"Specimens\"\nstatus: [\"待确认\"]\ntags: [\"待确认\",\"field\"]\nupdated_at: {}\n---\n",
            card["id"].encode(),
            card["title"].encode(),
            card["updated_at"].encode()
        );
        assert!(note.starts_with(&frontmatter), "{note}");
        for fragment in [
            "[[Boards/02-field-notes|Field notes]]",
            "[[Index|catalogue]]",
            "> [!note]\n> Compare",
            "> [!question]\n> When?\n> Where?",
            "> [!warning]\n> Fragile",
            "## Links\n\n- [[Cards/adjacent-",
            &format!("![[assets/{}.png]]", sha256::hex(image)),
        ] {
            assert!(note.contains(fragment), "{fragment}");
        }
        assert!(!note.contains("Already checked"));
        let mut exported = Vec::new();
        write_entries(&store, |path, bytes| {
            if path.starts_with("Cards/sample-a-") {
                exported.extend_from_slice(bytes);
            }
            Ok(())
        })?;
        assert_eq!(exported, note.as_bytes());
        // An unrelated card's missing attachment must not prevent copying this one.
        store.create_sticky_note("atlas", "Other", "![](assets/absent.png)", 0.0, 0.0)?;
        assert_eq!(export_single_card_obsidian(&store, id)?, note);
        Ok(())
    }

    #[test]
    fn single_card_missing_or_soft_deleted_is_not_found() -> Result<()> {
        let temp = archive::stage(&std::env::temp_dir())?;
        let store = Store::create(&temp.0, "Study")?;
        let db = store.connect()?;
        db.batch("INSERT INTO canvas_view(id,title) VALUES ('atlas','Canvas')")?;
        let card = store.create_sticky_note("atlas", "Removed", "", 0.0, 0.0)?;
        db.query(
            "UPDATE content_node SET deleted_at='now' WHERE id=?",
            &[card["content_id"].clone()],
        )?;
        for id in [card["id"].text(), "absent", ""] {
            assert!(matches!(
                export_single_card_obsidian(&store, id),
                Err(Error::NotFound(_))
            ));
        }
        Ok(())
    }

    #[test]
    fn note_stems_and_aliases_are_portable() {
        assert_eq!(slug("../../图谱/Field : NOTES?"), "图谱-field-notes");
        assert_eq!(slug(" ../ "), "note");
        assert_eq!(slug(&"笔".repeat(160)).chars().count(), 40);
        assert_eq!(
            wiki("Boards/01-notes", "two\nlines [x]|y"),
            "[[Boards/01-notes|two lines ［x］｜y]]"
        );
    }

    #[test]
    fn markdown_destinations_keep_unicode_parentheses_and_titles() {
        assert_eq!(
            markdown_link("![a](<图 (1).png> \"display\") tail"),
            Some(("a", "图 (1).png", " tail"))
        );
        assert_eq!(
            markdown_link("![a](assets/图(1).png) tail"),
            Some(("a", "assets/图(1).png", " tail"))
        );
        assert!(asset_key("assets/../../private", &Json::Null).is_none());
        assert!(asset_key("https://example.org/assets/photo.png", &Json::Null).is_none());
    }
}
