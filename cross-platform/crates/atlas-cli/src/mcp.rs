//! JSON-RPC MCP over UTF-8 stdio. Reply in the same framing as the request.
use atlas_core::{
    Error, Result,
    board_diff::{DiffQuery, format_board_diff_markdown},
    board_doctor::format_board_doctor_markdown,
    board_outline::{board_outline_filtered, format_board_outline_markdown, read_board_outline},
    export_obsidian::export_single_card_obsidian,
    json::Json,
    plugins::Plugins,
    search::{DEFAULT_LIMIT, format_search_results_markdown},
    sqlite::Connection,
    store::{Store, format_review_marks_markdown, format_workspace_info_markdown},
    tags::format_board_tags_markdown,
    templates::list_board_templates,
};
use std::{
    io::{self, BufRead, Read, Write},
    path::PathBuf,
};

const MAX_MESSAGE: u64 = 32 * 1024 * 1024;
const MAX_HEADERS: u64 = 8192;
const VERSIONS: [&str; 4] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

const TOOLS: &str = r#"[
    {"name":"get_workspace_info","description":"Read workspace metadata, canvas and board IDs, and review counts.","inputSchema":{"type":"object","properties":{}}},
    {"name":"list_board_tags","description":"Count statuses and custom tags on visible cards on the selected or active canvas. Each custom tag lists up to 50 placement IDs in ascending order.","inputSchema":{"type":"object","properties":{"canvas_id":{"type":"string","minLength":1}}}},
    {"name":"board_outline","description":"Read the active canvas outline, or select a canvas by its ID or a board it contains. Optionally filter by title or tag and by open reviews.","inputSchema":{"type":"object","properties":{
        "board_id":{"type":"string","minLength":1},"canvas_id":{"type":"string","minLength":1},"query":{"type":"string"},"only_open_reviews":{"type":"boolean","default":false}
    },"not":{"required":["board_id","canvas_id"]}}},
    {"name":"export_card_obsidian","description":"Read a card placement as inline Obsidian Markdown with frontmatter, WikiLinks and open review callouts.","inputSchema":{"type":"object","properties":{
        "card_id":{"type":"string","minLength":1}
    },"required":["card_id"]}},
    {"name":"search_workspace","description":"Search current cards, regions, open review marks, and text stickers across all canvases.","inputSchema":{"type":"object","properties":{
        "query":{"type":"string","maxLength":256},"limit":{"type":"integer","minimum":0,"maximum":500,"default":50}
    },"required":["query"]}},
    {"name":"list_card_links","description":"List incoming and outgoing semantic links for a card placement.","inputSchema":{"type":"object","properties":{
        "card_id":{"type":"string","minLength":1}
    },"required":["card_id"]}},
    {"name":"connect_cards","description":"Connect two card placements and return the relation ID and change batch. An existing link is returned without creating another batch.","inputSchema":{"type":"object","properties":{
        "from_id":{"type":"string","minLength":1},"to_id":{"type":"string","minLength":1},
        "kind":{"type":"string","enum":["supports","critiques","depends_on","reinterprets","compares","analogous_to","related_to"],"default":"related_to"},
        "explanation":{"type":"string","maxLength":8192}
    },"required":["from_id","to_id"]}},
    {"name":"list_board_templates","description":"List board template IDs and their Chinese and English titles and descriptions.","inputSchema":{"type":"object","properties":{}}},
    {"name":"create_board","description":"Create a board from inline Markdown or a template. Set apply to false to preview.","inputSchema":{"type":"object","properties":{
        "title":{"type":"string","minLength":1,"maxLength":240},
        "markdown":{"type":"string","minLength":1,"description":"Inline Markdown source."},
        "template":{"type":"string","enum":["system-design","product-spec","meeting-review","research-synthesis","creative-prototype"]},
        "lang":{"type":"string","enum":["zh","en"],"default":"zh"},
        "apply":{"type":"boolean","default":true}
    },"required":["title"],"oneOf":[{"required":["markdown"],"not":{"anyOf":[{"required":["template"]},{"required":["lang"]}]}},{"required":["template"],"not":{"required":["markdown"]}}]}},
    {"name":"sync_board","description":"Synchronize a board with revised Markdown. Protected material is preserved by default. Set apply to false to preview.","inputSchema":{"type":"object","properties":{
        "board_id":{"type":"string","minLength":1},"markdown":{"type":"string","description":"Revised inline Markdown."},
        "prune_protected":{"type":"boolean","default":false,"description":"Remove source-deleted items when reviews, manual cards, and connections permit."},
        "apply":{"type":"boolean","default":true}
    },"required":["board_id","markdown"]}},
    {"name":"diagnose_board_health","description":"Read review and structural health for the active or specified board.","inputSchema":{"type":"object","properties":{
        "canvas_id":{"type":"string","minLength":1},"board_id":{"type":"string","minLength":1}
    }}},
    {"name":"board_doctor","description":"Read the active or specified board’s decisions, open reviews and structural health as JSON or Markdown.","inputSchema":{"type":"object","properties":{
        "canvas_id":{"type":"string","minLength":1},"board_id":{"type":"string","minLength":1}
    }}},
    {"name":"list_review_marks","description":"List review marks and sketch annotations, optionally scoped to a canvas or board.","inputSchema":{"type":"object","properties":{
        "canvas_id":{"type":"string","minLength":1},"board_id":{"type":"string","minLength":1},"unresolved":{"type":"boolean","default":false}
    }}},
    {"name":"add_review_mark","description":"Add a question, risk, todo, or approval to a card or region.","inputSchema":{"type":"object","properties":{
        "target_id":{"type":"string","minLength":1},"kind":{"type":"string","enum":["question","risk","todo","approved"]},
        "note":{"type":"string","minLength":1},"anchor":{"type":"object","description":"Optional anchor fields."}
    },"required":["target_id","kind","note"]}},
    {"name":"resolve_review_mark","description":"Resolve a review mark and record the resolution.","inputSchema":{"type":"object","properties":{
        "mark_id":{"type":"string","minLength":1},"resolution":{"type":"string","minLength":1}
    },"required":["mark_id","resolution"]}},
    {"name":"board_diff","description":"Inspect one applied batch or the net board changes since an applied batch as JSON or Markdown.","inputSchema":{"type":"object","properties":{
        "batch_id":{"type":"string","minLength":1},"since_batch_id":{"type":"string","minLength":1},
        "board_id":{"type":"string","minLength":1,"description":"Board ID for a range. Defaults to the active canvas."}
    },"oneOf":[{"required":["batch_id"],"not":{"anyOf":[{"required":["since_batch_id"]},{"required":["board_id"]}]}},{"required":["since_batch_id"],"not":{"required":["batch_id"]}}]}},
    {"name":"rollback_batch","description":"Revert an applied board batch if its affected fields and dependencies still permit rollback.","inputSchema":{"type":"object","properties":{
        "batch_id":{"type":"string","minLength":1}
    },"required":["batch_id"]}},
    {"name":"export_markdown","description":"Read workspace Markdown across all canvases. Set action_items_only to return the meeting action brief.","inputSchema":{"type":"object","properties":{
        "action_items_only":{"type":"boolean","default":false}
    }}},
    {"name":"export_board","description":"Export one canvas as Markdown, an action brief, or offline HTML. Content is returned inline unless an output filename is supplied.","inputSchema":{"type":"object","properties":{
        "canvas_id":{"type":"string","minLength":1},"format":{"type":"string","enum":["markdown","action-brief","html"]},
        "output":{"type":"string","minLength":1,"description":"Optional local .md or .html filename."}
    },"required":["format"]}}
]"#;

pub fn run(store: &Store) -> Result<()> {
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    let tools = catalog()?;
    while let Some((framed, data)) = read_message(&mut input)? {
        let request = std::str::from_utf8(&data)
            .ok()
            .and_then(|text| Json::parse(text).ok());
        if let Some(response) = request.map_or_else(
            || Some(error(Json::Null, -32700, "Parse error")),
            |request| handle(store, &tools, &request),
        ) {
            let encoded = response.encode();
            if framed {
                write!(output, "Content-Length: {}\r\n\r\n{encoded}", encoded.len())?;
            } else {
                writeln!(output, "{encoded}")?;
            }
            output.flush()?;
        }
    }
    Ok(())
}

fn read_message(input: &mut impl BufRead) -> Result<Option<(bool, Vec<u8>)>> {
    let mut line = Vec::new();
    loop {
        line.clear();
        if input
            .by_ref()
            .take(MAX_MESSAGE + 1)
            .read_until(b'\n', &mut line)?
            == 0
        {
            return Ok(None);
        }
        if line.len() as u64 > MAX_MESSAGE {
            return Err(Error::Invalid("MCP message exceeds 32 MiB".into()));
        }
        if !line.iter().all(u8::is_ascii_whitespace) {
            break;
        }
    }
    let header = |prefix: &[u8]| {
        line.get(..prefix.len())
            .is_some_and(|value| value.eq_ignore_ascii_case(prefix))
    };
    if !header(b"content-length:") && !header(b"content-type:") {
        return Ok(Some((false, line)));
    }
    let invalid = || Error::Invalid("Invalid MCP Content-Length frame".into());
    let mut length = None;
    let mut budget = MAX_HEADERS;
    loop {
        budget = budget.checked_sub(line.len() as u64).ok_or_else(invalid)?;
        let line_text = std::str::from_utf8(&line).map_err(|_| invalid())?;
        if line_text.trim().is_empty() {
            break;
        }
        let (name, value) = line_text.split_once(':').ok_or_else(invalid)?;
        if name.eq_ignore_ascii_case("content-length") {
            if length.is_some() {
                return Err(invalid());
            }
            let size = value.trim().parse::<u64>().map_err(|_| invalid())?;
            if size > MAX_MESSAGE {
                return Err(invalid());
            }
            length = Some(size as usize);
        }
        line.clear();
        if input.by_ref().take(budget).read_until(b'\n', &mut line)? == 0 {
            return Err(invalid());
        }
    }
    let mut body = vec![0; length.ok_or_else(invalid)?];
    input.read_exact(&mut body)?;
    Ok(Some((true, body)))
}

fn supports_markdown_format(name: &str) -> bool {
    matches!(
        name,
        "get_workspace_info"
            | "board_doctor"
            | "diagnose_board_health"
            | "board_outline"
            | "board_diff"
            | "search_workspace"
            | "list_board_tags"
            | "list_review_marks"
    )
}

fn catalog() -> Result<Json> {
    let mut tools = Json::parse(TOOLS)?.array().to_vec();
    let mut aliases = Vec::new();
    for tool in &mut tools {
        let read_only = matches!(
            tool["name"].text(),
            "get_workspace_info"
                | "board_outline"
                | "export_card_obsidian"
                | "export_markdown"
                | "list_board_templates"
                | "list_board_tags"
                | "list_review_marks"
                | "diagnose_board_health"
                | "board_doctor"
                | "board_diff"
                | "search_workspace"
                | "list_card_links"
        );
        let mut schema = tool["inputSchema"].clone();
        schema.set("additionalProperties", false)?;
        let mut props = schema["properties"].clone();
        if supports_markdown_format(tool["name"].text()) {
            props.set(
                "format",
                Json::parse(r#"{"type":"string","enum":["json","markdown"],"default":"json"}"#)?,
            )?;
        }
        props.set(
            "workspace",
            Json::object([
                ("type", "string".into()),
                ("minLength", 1_i64.into()),
                (
                    "description",
                    "Optional ID or folder of the workspace configured at server startup.".into(),
                ),
            ]),
        )?;
        props.set(
            "request_id",
            Json::object([("type", "string".into()), ("minLength", 1_i64.into())]),
        )?;
        schema.set("properties", props)?;
        tool.set("inputSchema", schema)?;
        tool.set(
            "annotations",
            Json::object([
                ("readOnlyHint", read_only.into()),
                ("openWorldHint", false.into()),
            ]),
        )?;
        if tool["name"].text() == "board_diff" {
            let mut alias = tool.clone();
            alias.set("name", "diff_board_changes")?;
            aliases.push(alias);
        }
    }
    tools.extend(aliases);
    Ok(Json::object([("tools", tools.into())]))
}

fn response(id: Json, kind: &str, value: Json) -> Json {
    Json::object([("jsonrpc", "2.0".into()), ("id", id), (kind, value)])
}

fn error(id: Json, code: i64, message: &str) -> Json {
    response(
        id,
        "error",
        Json::object([("code", code.into()), ("message", message.into())]),
    )
}

fn handle(store: &Store, tools: &Json, request: &Json) -> Option<Json> {
    let id = request["id"].clone();
    let valid_id = matches!(id, Json::String(_) | Json::Number(_));
    let has_id = request
        .fields()
        .is_some_and(|fields| fields.contains_key("id"));
    let Some(method) = request["method"]
        .as_str()
        .filter(|_| request["jsonrpc"].text() == "2.0" && (!has_id || valid_id))
    else {
        return Some(error(
            if valid_id { id } else { Json::Null },
            -32600,
            "Invalid Request",
        ));
    };
    // No notifications return a response or execute a tool.
    if !has_id {
        return None;
    }
    let params = &request["params"];
    if request
        .fields()
        .is_some_and(|fields| fields.contains_key("params"))
        && params.fields().is_none()
    {
        return Some(error(id, -32602, "Expected object parameters"));
    }
    let result = match method {
        "initialize" => {
            let requested = params["protocolVersion"].text();
            let version = VERSIONS
                .into_iter()
                .find(|version| *version == requested)
                .unwrap_or(VERSIONS[0]);
            Json::object([
                ("protocolVersion", version.into()),
                (
                    "capabilities",
                    Json::object([("tools", Json::object([("listChanged", false.into())]))]),
                ),
                (
                    "serverInfo",
                    Json::object([
                        ("name", "living-atlas".into()),
                        ("version", env!("CARGO_PKG_VERSION").into()),
                    ]),
                ),
            ])
        }
        "ping" => Json::object([]),
        "tools/list" => tools.clone(),
        "tools/call" => {
            let name = params["name"].text();
            let Some(tool) = tools["tools"]
                .array()
                .iter()
                .find(|tool| tool["name"].text() == name)
            else {
                return Some(error(id, -32602, "Unknown or missing tool name"));
            };
            let name = if name == "diff_board_changes" {
                "board_diff"
            } else {
                name
            };
            let empty = Json::object([]);
            let args = params
                .fields()
                .and_then(|params| params.get("arguments"))
                .unwrap_or(&empty);
            let result = match validate_args(&tool["inputSchema"], args) {
                Err(message) if name == "export_card_obsidian" => Err(Error::Invalid(message)),
                Err(message) => return Some(error(id, -32602, &message)),
                Ok(()) => {
                    if let Err(Error::Invalid(message)) = check_mode(name, args) {
                        return Some(error(id, -32602, &message));
                    }
                    call_tool(store, name, args)
                }
            };
            tool_reply(store, name, args, result)
        }
        _ => return Some(error(id, -32601, "Method not found")),
    };
    Some(response(id, "result", result))
}

fn validate_args(schema: &Json, arguments: &Json) -> std::result::Result<(), String> {
    let args = arguments
        .fields()
        .ok_or("Expected tool arguments as an object")?;
    for required in schema["required"].array() {
        if !args.contains_key(required.text()) {
            return Err(format!("Missing {}", required.text()));
        }
    }
    for (key, value) in args {
        let property = &schema["properties"][key];
        let valid = match property["type"].text() {
            "string" => value.as_str().is_some_and(|text| {
                let count = text.chars().count() as i64;
                count >= property["minLength"].i64().unwrap_or(0)
                    && count <= property["maxLength"].i64().unwrap_or(i64::MAX)
                    && !text.contains('\0')
                    && text.len() <= 16 * 1024 * 1024
            }),
            "integer" => value.i64().is_some_and(|number| {
                number >= property["minimum"].i64().unwrap_or(i64::MIN)
                    && number <= property["maximum"].i64().unwrap_or(i64::MAX)
            }),
            "boolean" => value.as_bool().is_some(),
            "object" => value.fields().is_some(),
            _ => false,
        };
        if !valid
            || (!property["enum"].array().is_empty() && !property["enum"].array().contains(value))
        {
            return Err(format!("Invalid argument: {key}"));
        }
    }
    Ok(())
}

fn diff_query(args: &Json) -> Result<DiffQuery<'_>> {
    DiffQuery::new(
        args["batch_id"].as_str(),
        args["since_batch_id"].as_str(),
        args["board_id"].as_str(),
    )
}

fn check_mode(name: &str, args: &Json) -> Result<()> {
    if name == "board_outline" && args["board_id"] != Json::Null && args["canvas_id"] != Json::Null
    {
        return Err(Error::Invalid("Specify board_id or canvas_id".into()));
    }
    if name == "board_diff" {
        diff_query(args)?;
    }
    if name == "create_board" {
        let markdown = args["markdown"].as_str().is_some();
        let template = args["template"].as_str().is_some();
        if markdown == template || (markdown && args["lang"] != Json::Null) {
            return Err(Error::Invalid(
                "Specify either markdown or template with an optional language".into(),
            ));
        }
    }
    Ok(())
}

fn call_tool(store: &Store, name: &str, args: &Json) -> Result<Json> {
    if let Some(workspace) = args["workspace"].as_str()
        && std::fs::canonicalize(workspace).ok().as_deref() != Some(store.root())
        && store.info()?["workspace"]["id"].text() != workspace
    {
        return Err(Error::Missing(
            "Workspace does not match the MCP server's configured workspace".into(),
        ));
    }
    let apply = args["apply"].as_bool().unwrap_or(true);
    match name {
        "get_workspace_info" => {
            let info = store.info()?;
            if args["format"].text() == "markdown" {
                Ok(format_workspace_info_markdown(&info).into())
            } else {
                Ok(info)
            }
        }
        "board_outline" => {
            let query = args["query"].as_str();
            let only_open_reviews = args["only_open_reviews"].as_bool().unwrap_or(false);
            let outline = |canvas| {
                if args["format"].text() == "markdown" {
                    let report = read_board_outline(store, canvas, query, only_open_reviews)?;
                    Ok(format_board_outline_markdown(&report).into())
                } else {
                    board_outline_filtered(store, canvas, query, only_open_reviews)
                }
            };
            if let Some(id) = args["board_id"].as_str() {
                let boards = store.board_index()?;
                let mut canvases = boards
                    .iter()
                    .filter(|row| row["board_id"].text() == id)
                    .map(|row| row["canvas_id"].text());
                let canvas = canvases.next().unwrap_or(id);
                if canvases.next().is_some() {
                    return Err(Error::Invalid(
                        "Board spans multiple canvases. Specify canvas_id.".into(),
                    ));
                }
                outline(Some(canvas))
            } else {
                outline(args["canvas_id"].as_str())
            }
        }
        "export_card_obsidian" => {
            export_single_card_obsidian(store, args["card_id"].text()).map(Json::from)
        }
        "search_workspace" => {
            let query = args["query"].text();
            let limit = args["limit"]
                .i64()
                .map_or(DEFAULT_LIMIT, |limit| limit as usize);
            let results = store.search_workspace(query, limit)?;
            if args["format"].text() == "markdown" {
                Ok(format_search_results_markdown(query, results.array()).into())
            } else {
                Ok(results)
            }
        }
        "list_card_links" => store.list_card_links(args["card_id"].text()),
        "connect_cards" => store.connect_cards(
            args["from_id"].text(),
            args["to_id"].text(),
            args["kind"].as_str().unwrap_or("related_to"),
            args["explanation"].text(),
        ),
        "list_board_templates" => Ok(list_board_templates()),
        "create_board" => match args["template"].as_str() {
            Some(id) => store.create_board_from_template(
                args["title"].text(),
                id,
                args["lang"].as_str().unwrap_or("zh"),
                apply,
            ),
            None => store.create_board(args["title"].text(), args["markdown"].text(), apply),
        },
        "sync_board" => store.sync_board(
            args["board_id"].text(),
            args["markdown"].text(),
            args["prune_protected"].as_bool().unwrap_or(false),
            apply,
        ),
        "board_doctor" | "diagnose_board_health" => {
            let report = store.read_board_doctor(
                args["canvas_id"].as_str(),
                args["board_id"].as_str(),
                &Plugins::for_workspace(store.root()),
            )?;
            if args["format"].text() == "markdown" {
                Ok(format_board_doctor_markdown(&report).into())
            } else {
                Ok(report.summary)
            }
        }
        "list_board_tags" => {
            let report = store.list_board_tags(args["canvas_id"].as_str())?;
            if args["format"].text() == "markdown" {
                Ok(format_board_tags_markdown(&report).into())
            } else {
                Ok(report)
            }
        }
        "list_review_marks" => {
            let marks = store.board_marks(
                args["canvas_id"].as_str(),
                args["board_id"].as_str(),
                args["unresolved"].as_bool().unwrap_or(false),
            )?;
            if args["format"].text() == "markdown" {
                Ok(format_review_marks_markdown(&marks).into())
            } else {
                Ok(marks)
            }
        }
        "add_review_mark" => store.add_mark(
            args["target_id"].text(),
            args["kind"].text(),
            args["note"].text(),
            &args["anchor"],
        ),
        "resolve_review_mark" => {
            store.resolve_mark(args["mark_id"].text(), args["resolution"].as_str())
        }
        "board_diff" => {
            let diff = store.board_diff(diff_query(args)?)?;
            if args["format"].text() == "markdown" {
                Ok(format_board_diff_markdown(&diff).into())
            } else {
                Ok(diff)
            }
        }
        "rollback_batch" => store.rollback_batch(args["batch_id"].text()),
        "export_markdown" => store
            .export_markdown(args["action_items_only"].as_bool().unwrap_or(false))
            .map(Json::from),
        "export_board" => export(store, args),
        _ => unreachable!("validated MCP tool name"),
    }
}

fn tool_reply(store: &Store, name: &str, args: &Json, result: Result<Json>) -> Json {
    let markdown_output = name == "export_markdown"
        || (supports_markdown_format(name) && args["format"].text() == "markdown");
    if markdown_output && let Ok(Json::String(markdown)) = result {
        return text_reply(markdown, false);
    }
    let is_error = result.is_err();
    // Preserve the native AgentReply envelope inside the MCP text content.
    let request_id = args["request_id"]
        .as_str()
        .map(str::to_owned)
        .or_else(|| new_request_id(store).ok());
    let (key, value) = match result {
        Ok(value) => ("result", value),
        Err(error) => {
            let code = match error {
                Error::Missing(_) | Error::NotFound(_) => "NOT_FOUND",
                Error::Conflict(_) => "CONFLICT",
                Error::Invalid(_) => "INVALID_ARGUMENT",
                _ => "INTERNAL_ERROR",
            };
            (
                "error",
                Json::object([("code", code.into()), ("message", error.to_string().into())]),
            )
        }
    };
    let structured = (name == "board_outline" && !is_error).then(|| value.clone());
    let envelope = Json::object([
        ("protocol_version", 1_i64.into()),
        ("request_id", request_id.into()),
        (key, value),
    ]);
    let mut reply = text_reply(envelope.encode(), is_error);
    if let Some(outline) = structured {
        reply
            .set("structuredContent", outline)
            .expect("object reply");
    }
    reply
}

fn text_reply(text: String, is_error: bool) -> Json {
    Json::object([
        (
            "content",
            vec![Json::object([
                ("type", "text".into()),
                ("text", text.into()),
            ])]
            .into(),
        ),
        ("isError", is_error.into()),
    ])
}

fn new_request_id(store: &Store) -> Result<String> {
    let db = Connection::open_read_only(&store.root().join("workspace.sqlite"))?;
    Ok(db
        .one("SELECT lower(hex(randomblob(16))) AS id", &[])?
        .unwrap_or_default()["id"]
        .text()
        .to_owned())
}

fn export(store: &Store, args: &Json) -> Result<Json> {
    let selected = args["canvas_id"].as_str();
    let canvas = match selected {
        Some(canvas) => Some(canvas.to_owned()),
        None => store.scene(None)?["canvas"]["id"]
            .as_str()
            .map(str::to_owned),
    };
    let format = args["format"].text();
    let content = match format {
        "html" => store.export_html(canvas.as_deref())?,
        "markdown" | "action-brief" => {
            store.export_markdown_scoped(canvas.as_deref(), format == "action-brief")?
        }
        _ => unreachable!("validated export format"),
    };
    let mut result = Json::object([("format", format.into()), ("canvas_id", canvas.into())]);
    if let Some(output) = args["output"].as_str() {
        let mut path = PathBuf::from(output);
        if path.is_relative() {
            path = store.root().join(path);
        }
        super::write_export(path.clone(), format, &content)?;
        result.set("output", path.to_string_lossy().as_ref())?;
    } else {
        result.set("content", content)?;
    }
    Ok(result)
}
