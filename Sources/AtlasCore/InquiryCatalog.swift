import AtlasIPC

extension AtlasCommandCatalog {
  static var inquiryCommands: [Command] {
    let id = Field("id", required: true), turn = Field("turn", required: true)
    let canvas = Field("canvas", name: "canvas_id"), region = Field("region")
    let version = Field("version"), title = Field("title"), body = Field("body", .body, required: true)
    let apply = Field("apply", .toggle), page = Field("page", .integer), answer = Field("answer-body")
    let input = Field("input", .path, required: true), archive = Field("archive", required: true)
    let selection = [Field("quote"), Field("start", .integer), Field("end", .integer), page]
    let conversation = Field("conversation")
    func flow(_ method: String, _ name: String, _ summary: String, _ fields: [Field],
              _ permissions: [Command.Permission] = [], read: Bool = false) -> Command {
      Command(method, name, summary, fields, handler: .flow, permissions: permissions, readOnly: read)
    }
    let coordinates = " Pages start at 1. Use a unique quote or zero-based Unicode code points [start,end)."
    return [
      flow("inquiry.list", "list_inquiries", "List turns and active answer versions.", [canvas], read: true),
      flow("inquiry.get", "get_inquiry", "Read all runs, manifests and frozen sources.", [id], [.history], read: true),
      flow("inquiry.ask", "ask_inquiry", "Ask or branch from a source. Supply answer_body to record an answer offline." + coordinates,
        [Field("question", required: true), Field("from")] + selection + [canvas, region, answer,
          Field("provider", choices: ["active", "codex-cli"]), apply], [.create, .previewable]),
      flow("inquiry.retry", "retry_inquiry", "Generate or supply another answer to the same turn.",
        [turn, answer, apply], [.create, .history, .previewable]),
      flow("inquiry.select-version", "select_inquiry_version", "Select a saved answer version.",
        [turn, Field("version", required: true), apply], [.history, .previewable]),
      flow("inquiry.locate-source", "locate_inquiry_source", "Resolve the historical citation and optionally reveal it in the app.",
        [turn, Field("focus", .toggle)], [.history]),
      flow("doc.list", "list_documents", "List PDF and Markdown documents.",
        [Field("kind", choices: ["pdf", "markdown"])], read: true),
      flow("doc.get", "get_document", "Read a document or a specific version. Pages start at 1.", [id, version, page], read: true),
      flow("doc.import-pdf", "import_pdf", "Import a PDF. Supply canvas or coordinates to place it.",
        [Field("file", .path, required: true), title, Field("password"), canvas, Field("x", .number), Field("y", .number), apply],
        [.create, .previewable]),
      flow("doc.create-markdown", "create_markdown", "Create and place a Markdown document.",
        [Field("title", required: true), body, canvas, region, apply], [.create, .previewable]),
      flow("doc.edit-markdown", "edit_markdown", "Publish a new immutable Markdown version.", [id, body, title, apply], [.previewable]),
      flow("doc.annotate", "annotate_document", "Mark a passage. Ink accepts a color name or #RRGGBB." + coordinates,
        [id, Field("kind", required: true, choices: ["highlight", "underline", "note"])] + selection +
          [Field("note"), Field("ink"), apply], [.create, .previewable]),
      flow("doc.annotations", "list_annotations", "Read annotations and their original anchors.", [id, version], [.history], read: true),
      flow("doc.remove-annotation", "remove_annotation", "Remove a saved annotation.",
        [Field("annotation-id", required: true), apply], [.removal, .previewable]),
      flow("doc.export", "export_document", "Export Markdown or an annotated PDF copy.",
        [id, Field("format", required: true, choices: ["markdown", "pdf"]), Field("output", .path, required: true)]),
      flow("chat.preview", "preview_chat", "Inspect an export locally without saving it.", [input], read: true),
      flow("chat.import", "import_chat", "Import selected conversations from a ZIP, JSON or text file.",
        [input, Field("conversations", .strings), Field("all", .toggle), apply], [.create, .previewable]),
      flow("chat.list", "list_chats", "List imported chat archives.", [], read: true),
      flow("chat.messages", "chat_messages", "Read saved message versions and branch links.", [archive, conversation], [.history], read: true),
      flow("chat.project", "project_chat", "Project raw messages or proposal items with exact sources.",
        [archive, conversation, canvas, Field("mode", choices: ["raw","proposal"]), Field("proposal", .object, flag: "json"), apply],
        [.create, .history, .previewable]),
      flow("organize.inspect", "inspect_organization", "Read organization objects, regions and allowed actions.",
        [canvas, Field("ids", .strings)], read: true),
      flow("organize.submit", "submit_organization", "Validate edits or an organize-plan/1 envelope and compute layout.",
        [Field("proposal", .object, required: true, flag: "json"), canvas, apply], [.propose, .previewable]),
      flow("research.record-source", "record_research_source", "Freeze supplied web evidence without fetching the URL.",
        [Field("url", required: true), Field("title", required: true), body, apply], [.create, .previewable]),
      flow("research.fetch", "fetch_research", "Fetch a URL or search and fetch the first result with configured research credentials.",
        [Field("query-or-url", required: true), apply], [.create, .previewable]),
      flow("pupu.list", "list_pupu_threads", "Read canvas conversations.", [canvas], [.history], read: true),
      flow("pupu.send", "send_pupu_message", "Append an exchange. Supply reply_body to avoid a model call.",
        [Field("message", required: true), Field("thread"), Field("reply-body"), canvas], [.create, .apply, .history]),
    ]
  }
}
