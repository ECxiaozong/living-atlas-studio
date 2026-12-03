mod mcp;

use atlas_core::{
    Error, Result, archive,
    board_diff::{DiffQuery, format_board_diff_markdown},
    board_doctor::format_board_doctor_markdown,
    board_outline::{board_outline_filtered, format_board_outline_markdown, read_board_outline},
    export_single_card_obsidian,
    plugins::{self, Plugins},
    search::{format_search_results_markdown, parse_limit},
    store::{Store, format_review_marks_markdown, format_workspace_info_markdown},
    tags::format_board_tags_markdown,
    templates::list_board_templates,
};
use atlas_server::{App, Server};
use std::{
    env, fs,
    io::{Read, Write},
    net::{IpAddr, TcpListener},
    path::PathBuf,
};

const HELP: &str = "atlas-rs info --workspace DIR [--format json|markdown]
atlas-rs outline --workspace DIR [--board ID] [--query FILTER] [--only-open-reviews] [--format json|markdown]
atlas-rs search --workspace DIR --query QUERY [--limit N] [--format json|markdown]
atlas-rs tags --workspace DIR [--canvas ID] [--format json|markdown]
atlas-rs marks --workspace DIR [--unresolved] [--canvas ID] [--format json|markdown]
atlas-rs sticker add --workspace DIR --text TEXT --x X --y Y [--canvas ID]
atlas-rs board templates
atlas-rs board create --workspace DIR --title TITLE (--markdown FILE|- | --template ID [--lang zh|en]) [--apply]
atlas-rs board sync --workspace DIR --board ID --markdown FILE|- [--prune-protected] [--apply]
atlas-rs board diff --workspace DIR (--batch ID | --since ID [--board BOARD_ID]) [--format json|markdown]
atlas-rs board doctor --workspace DIR [--board BOARD_ID] [--format json|markdown]
atlas-rs board link list --workspace DIR --card PLACEMENT_ID
atlas-rs board link add --workspace DIR --from PLACEMENT_ID --to PLACEMENT_ID [--kind TYPE] [--explanation TEXT]
atlas-rs board link remove --workspace DIR --link RELATION_ID
atlas-rs archive export --workspace DIR --output ARCHIVE
atlas-rs archive import --archive ARCHIVE --output DIR
atlas-rs batch rollback --workspace DIR --batch ID
atlas-rs mcp --workspace DIR
atlas-rs widget doctor --workspace DIR
atlas-rs widget install --workspace DIR --source FOLDER_OR_ZIP [--sha256 HEX]
atlas-rs export --workspace DIR [--format markdown|html] [--output FILE] [--action-items-only]
atlas-rs export-markdown --workspace DIR --output FILE
atlas-rs export-obsidian --workspace DIR --output DIR_OR_ZIP
atlas-rs export-card-obsidian --workspace DIR --id CARD_ID [--output FILE]
atlas-rs serve --workspace DIR [--port 7788] [--host IP] [--plugin-dir DIR] [--qr]
serve defaults to 127.0.0.1. With --qr, it defaults to the detected LAN address.";

fn main() -> std::process::ExitCode {
    match run() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("{error}");
            std::process::ExitCode::FAILURE
        }
    }
}

fn run() -> Result<()> {
    let mut args = env::args_os().skip(1);
    let command = args
        .next()
        .and_then(|s| s.into_string().ok())
        .unwrap_or_else(|| "--help".into());
    if matches!(command.as_str(), "-h" | "--help" | "help") {
        println!("{HELP}");
        return Ok(());
    }
    if command == "--version" {
        println!("atlas-rs {}", env!("CARGO_PKG_VERSION"));
        return Ok(());
    }
    let command = if matches!(
        command.as_str(),
        "board" | "batch" | "widget" | "archive" | "sticker"
    ) {
        let subcommand = args
            .next()
            .and_then(|v| v.into_string().ok())
            .unwrap_or_default();
        format!("{command} {subcommand}")
    } else {
        command
    };
    let command = if command == "board link" {
        let action = args
            .next()
            .and_then(|v| v.into_string().ok())
            .unwrap_or_default();
        format!("{command} {action}")
    } else {
        command
    };
    let (values, flags): (&[&str], &[&str]) = match command.as_str() {
        "info" => (&["--format"], &[]),
        "mcp" | "board templates" | "widget doctor" => (&[], &[]),
        "outline" => (
            &["--board", "--query", "--format"],
            &["--only-open-reviews"],
        ),
        "search" => (&["--query", "--limit", "--format"], &[]),
        "board link list" => (&["--card"], &[]),
        "board link add" => (&["--from", "--to", "--kind", "--explanation"], &[]),
        "board link remove" => (&["--link"], &[]),
        "tags" => (&["--canvas", "--format"], &[]),
        "marks" => (&["--canvas", "--format"], &["--unresolved"]),
        "sticker add" => (&["--canvas", "--text", "--x", "--y"], &[]),
        "export" => (&["--output", "--format"], &["--action-items-only"]),
        "export-markdown" => (&["--output"], &["--action-items-only"]),
        "export-card-obsidian" => (&["--id", "--output"], &[]),
        "serve" => (&["--port", "--host", "--plugin-dir"], &["--qr"]),
        "board create" => (
            &["--title", "--markdown", "--template", "--lang"],
            &["--apply"],
        ),
        "board doctor" => (&["--board", "--format"], &[]),
        "archive export" | "export-obsidian" => (&["--output"], &[]),
        "archive import" => (&["--archive", "--output"], &[]),
        "board diff" => (&["--batch", "--since", "--board", "--format"], &[]),
        "board sync" => (
            &["--board", "--markdown"],
            &["--apply", "--prune-protected"],
        ),
        "batch rollback" => (&["--batch"], &[]),
        "widget install" => (&["--source", "--sha256"], &[]),
        _ => return Err(Error::Invalid(format!("Unknown command {command}\n{HELP}"))),
    };
    let mut options = std::collections::BTreeMap::new();
    let mut switches = std::collections::BTreeSet::new();
    while let Some(key) = args.next() {
        let key = key
            .into_string()
            .map_err(|_| Error::Invalid("Option names must be UTF-8".into()))?;
        if flags.contains(&key.as_str()) {
            if !switches.insert(key.clone()) {
                return Err(Error::Invalid(format!("Duplicate option {key}")));
            }
        } else if (key == "--workspace" && command != "archive import")
            || values.contains(&key.as_str())
        {
            let value = args
                .next()
                .ok_or_else(|| Error::Invalid(format!("{key} requires a value")))?;
            if options.insert(key.clone(), value).is_some() {
                return Err(Error::Invalid(format!("Duplicate option {key}")));
            }
        } else {
            return Err(Error::Invalid(format!("Unknown option {key}\n{HELP}")));
        }
    }
    let required = |key| {
        options
            .get(key)
            .ok_or_else(|| Error::Invalid(format!("{key} is required")))
    };
    let text = |key| {
        options
            .get(key)
            .map(|v| {
                v.to_str()
                    .ok_or_else(|| Error::Invalid(format!("{key} must be UTF-8")))
            })
            .transpose()
    };
    let required_text =
        |key| text(key)?.ok_or_else(|| Error::Invalid(format!("{key} is required")));
    let markdown_requested = || match text("--format")?.unwrap_or("json") {
        "json" => Ok(false),
        "markdown" => Ok(true),
        _ => Err(Error::Invalid("--format must be json or markdown".into())),
    };
    if command == "board templates" {
        println!("{}", list_board_templates().encode());
        return Ok(());
    }
    if command == "archive import" {
        return archive::import(
            &PathBuf::from(required("--archive")?),
            &PathBuf::from(required("--output")?),
        );
    }
    let store = Store::open(PathBuf::from(required("--workspace")?))?;
    match command.as_str() {
        "archive export" => archive::export(&store, &PathBuf::from(required("--output")?))?,
        "board doctor" => {
            let plugins = Plugins::for_workspace(store.root());
            let board = text("--board")?;
            match text("--format")?.unwrap_or("json") {
                "json" => println!("{}", store.board_doctor(None, board, &plugins)?.encode()),
                "markdown" => {
                    let report = store.read_board_doctor(None, board, &plugins)?;
                    print!("{}", format_board_doctor_markdown(&report));
                }
                _ => return Err(Error::Invalid("--format must be json or markdown".into())),
            }
        }
        "outline" => {
            let board = text("--board")?;
            let query = text("--query")?;
            let only_open = switches.contains("--only-open-reviews");
            match text("--format")?.unwrap_or("json") {
                "json" => println!(
                    "{}",
                    board_outline_filtered(&store, board, query, only_open)?.encode()
                ),
                "markdown" => {
                    let outline = read_board_outline(&store, board, query, only_open)?;
                    print!("{}", format_board_outline_markdown(&outline));
                }
                _ => return Err(Error::Invalid("--format must be json or markdown".into())),
            }
        }
        "search" => {
            let markdown = markdown_requested()?;
            let query = required_text("--query")?;
            let results = store.search_workspace(query, parse_limit(text("--limit")?)?)?;
            if markdown {
                print!("{}", format_search_results_markdown(query, results.array()));
            } else {
                println!("{}", results.encode());
            }
        }
        "board link list" => println!(
            "{}",
            store.list_card_links(required_text("--card")?)?.encode()
        ),
        "board link add" => println!(
            "{}",
            store
                .connect_cards(
                    required_text("--from")?,
                    required_text("--to")?,
                    text("--kind")?.unwrap_or("related_to"),
                    text("--explanation")?.unwrap_or_default(),
                )?
                .encode()
        ),
        "board link remove" => println!(
            "{}",
            store
                .disconnect_card_link(required_text("--link")?)?
                .encode()
        ),
        "info" => {
            let markdown = markdown_requested()?;
            let info = store.info()?;
            if markdown {
                print!("{}", format_workspace_info_markdown(&info));
            } else {
                println!("{}", info.encode());
            }
        }
        "tags" => {
            let markdown = markdown_requested()?;
            let report = store.list_board_tags(text("--canvas")?)?;
            if markdown {
                print!("{}", format_board_tags_markdown(&report));
            } else {
                println!("{}", report.encode());
            }
        }
        "marks" => {
            let markdown = markdown_requested()?;
            let marks = store.marks(text("--canvas")?, switches.contains("--unresolved"))?;
            if markdown {
                print!("{}", format_review_marks_markdown(&marks));
            } else {
                println!("{}", marks.encode());
            }
        }
        "sticker add" => {
            let coordinate = |key| {
                required_text(key)?
                    .parse::<f64>()
                    .map_err(|_| Error::Invalid(format!("{key} must be a number")))
            };
            let sticker = store.add_sticker(
                text("--canvas")?,
                required_text("--text")?,
                coordinate("--x")?,
                coordinate("--y")?,
            )?;
            println!("{}", sticker.encode());
        }
        "mcp" => mcp::run(&store)?,
        "board create" => {
            let title = required_text("--title")?;
            let apply = switches.contains("--apply");
            let output = match (
                options.get("--markdown"),
                text("--template")?,
                text("--lang")?,
            ) {
                (Some(file), None, None) => {
                    store.create_board(title, &read_markdown(file.into())?, apply)?
                }
                (None, Some(id), lang) => {
                    store.create_board_from_template(title, id, lang.unwrap_or("zh"), apply)?
                }
                _ => {
                    return Err(Error::Invalid(
                        "Specify either --markdown or --template with optional --lang".into(),
                    ));
                }
            };
            println!("{}", output.encode());
        }
        "board sync" => {
            let output = store.sync_board(
                required_text("--board")?,
                &read_markdown(PathBuf::from(required("--markdown")?))?,
                switches.contains("--prune-protected"),
                switches.contains("--apply"),
            )?;
            println!("{}", output.encode());
        }
        "board diff" => {
            let query = DiffQuery::new(text("--batch")?, text("--since")?, text("--board")?)?;
            match text("--format")?.unwrap_or("json") {
                "json" => println!("{}", store.board_diff(query)?.encode()),
                "markdown" => print!("{}", format_board_diff_markdown(&store.board_diff(query)?)),
                _ => return Err(Error::Invalid("--format must be json or markdown".into())),
            }
        }
        "batch rollback" => println!(
            "{}",
            store.rollback_batch(required_text("--batch")?)?.encode()
        ),
        "widget doctor" => {
            let report = Plugins::for_workspace(store.root()).doctor()?;
            println!("{}", report.encode());
            if report["ok"].as_bool() != Some(true) {
                return Err(Error::Invalid("Some plugins failed validation".into()));
            }
        }
        "widget install" => {
            let manifest = plugins::install(
                &store,
                &PathBuf::from(required("--source")?),
                text("--sha256")?,
            )?;
            println!("{}", manifest.encode());
        }
        "export-obsidian" => {
            let output = PathBuf::from(required("--output")?);
            let summary = atlas_core::export_obsidian::export_obsidian_vault(&store, &output)?;
            println!(
                "{}",
                atlas_core::json::Json::object([
                    ("board_count", summary.board_count.into()),
                    ("card_count", summary.card_count.into()),
                    ("asset_count", summary.asset_count.into()),
                    ("output", output.to_string_lossy().as_ref().into()),
                ])
                .encode()
            );
        }
        "export" | "export-markdown" | "export-card-obsidian" => {
            let action_items = switches.contains("--action-items-only");
            let format = text("--format")?.unwrap_or("markdown");
            let content = match format {
                "markdown" if command == "export-card-obsidian" => {
                    let id = required_text("--id")?;
                    if id.trim().is_empty() {
                        return Err(Error::Invalid("--id requires a non-empty card ID".into()));
                    }
                    export_single_card_obsidian(&store, id)?
                }
                "markdown" => store.export_markdown(action_items)?,
                "html" if !action_items => store.export_html(None)?,
                "html" => {
                    return Err(Error::Invalid(
                        "--action-items-only requires Markdown format".into(),
                    ));
                }
                _ => return Err(Error::Invalid("--format must be markdown or html".into())),
            };
            if let Some(path) = options.get("--output") {
                write_export(PathBuf::from(path), format, &content)?;
            } else if command != "export-markdown" {
                std::io::stdout().lock().write_all(content.as_bytes())?;
            } else {
                return Err(Error::Invalid("--output is required".into()));
            }
        }
        "serve" => {
            let show_qr = switches.contains("--qr");
            let host = match text("--host")? {
                Some(host) => host
                    .parse::<IpAddr>()
                    .map_err(|_| Error::Invalid("--host requires an IP address".into()))?,
                None if show_qr => atlas_server::desktop_lan_ip().map_err(|error| {
                    Error::Invalid(format!(
                        "Could not find a LAN address ({error}). Pass --host with your LAN IP address."
                    ))
                })?,
                None => std::net::Ipv4Addr::LOCALHOST.into(),
            };
            let port: u16 = text("--port")?
                .unwrap_or("7788")
                .parse()
                .map_err(|_| Error::Invalid("--port requires a valid port".into()))?;
            let plugins = options
                .get("--plugin-dir")
                .map(|path| Plugins::new(PathBuf::from(path)))
                .unwrap_or_else(|| Plugins::for_workspace(store.root()));
            let listener = TcpListener::bind((host, port))?;
            let server = Server::new(listener, App::new(store, plugins))?;
            let share = server.lan_share();
            println!("Living Atlas listening on http://{}", share.listen_addr());
            if show_qr {
                if let Some((url, qr)) = share.target() {
                    println!("Open on phone at {url}");
                    print!("{}", qr.to_terminal(true));
                    std::io::stdout().flush()?;
                } else {
                    eprintln!(
                        "No phone link available. Pass --host with your LAN IP address (or --host 0.0.0.0 to select one automatically)."
                    );
                }
            }
            server.serve()?;
        }
        _ => return Err(Error::Invalid(format!("Unknown command {command}\n{HELP}"))),
    }
    Ok(())
}

fn read_markdown(path: PathBuf) -> Result<String> {
    const LIMIT: u64 = 16 * 1024 * 1024;
    let mut markdown = String::new();
    if path.as_os_str() == "-" {
        std::io::stdin()
            .lock()
            .take(LIMIT + 1)
            .read_to_string(&mut markdown)?;
    } else {
        fs::File::open(path)?
            .take(LIMIT + 1)
            .read_to_string(&mut markdown)?;
    }
    if markdown.len() as u64 > LIMIT {
        return Err(Error::Invalid("Markdown exceeds 16 MiB".into()));
    }
    if markdown.contains('\0') {
        return Err(Error::Invalid("Markdown contains a NUL character".into()));
    }
    Ok(markdown)
}

fn write_export(output: PathBuf, format: &str, content: &str) -> Result<()> {
    let extensions: &[&str] = if format == "html" {
        &["html", "htm"]
    } else {
        &["md", "markdown"]
    };
    if !output
        .extension()
        .and_then(|v| v.to_str())
        .is_some_and(|v| extensions.iter().any(|ext| ext.eq_ignore_ascii_case(v)))
    {
        return Err(Error::Invalid(format!(
            "--output requires a {} filename",
            extensions.join(" or ")
        )));
    }
    if output.is_symlink() {
        return Err(Error::Invalid(
            "Export output must be a regular file".into(),
        ));
    }
    // Replacing the directory entry avoids modifying a database or asset via a hard link.
    let parent = output
        .parent()
        .ok_or_else(|| Error::Invalid("Invalid output path".into()))?;
    let temp = parent.join(format!(".atlas-export-{}.tmp", std::process::id()));
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&temp)?;
    let result = file
        .write_all(content.as_bytes())
        .and_then(|()| file.sync_all());
    drop(file);
    let result = result.and_then(|()| fs::rename(&temp, &output));
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result?;
    Ok(())
}
