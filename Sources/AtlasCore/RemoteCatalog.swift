import AtlasIPC

extension AtlasCommandCatalog {
  static var remoteCommands: [Command] {
    let id = Field("id", required: true)
    let clear = Field("clear", .toggle), close = Field("close", .toggle)
    func action(_ choices: [String]) -> Field { Field("action", required: true, choices: choices) }
    func live(_ method: String, _ description: String, _ fields: [Field] = [], permissions: [Command.Permission] = []) -> Command {
      Command(method, method.replacingOccurrences(of: ".", with: "_"), description,
        fields + [Field("launch", .toggle)], handler: .remote, permissions: permissions, mode: .appUI,
        readOnly: ["ui.state","ui.actions","ui.controls","share.status"].contains(method))
    }
    func local(_ method: String, _ description: String, _ fields: [Field] = [],
               _ permissions: [Command.Permission] = [], read: Bool = false) -> Command {
      Command(method, method.replacingOccurrences(of: ".", with: "_"), description, fields,
              handler: .peripheral, permissions: permissions, readOnly: read)
    }
    return [
      live("ui.state", "Read the live viewport, selection, panels and presentation state."),
      live("ui.blackboard", "Change the active board mode or pin a question when scrolling.", [Field("mode", choices: ["standard","blackboard"]), Field("pin", .boolean)], permissions: [.apply]),
      live("ui.camera", "Move the live camera or frame visible objects.", [
        Field("x", .number), Field("y", .number), Field("zoom", .number), Field("lock-zoom", .boolean), Field("fit", choices: ["all","selection"]),
        Field("mode", choices: ["reading","overview","distant","return-reading"])]),
      live("ui.focus", "Focus a card, group or inquiry turn.", [Field("card"),Field("region"),Field("turn")]),
      live("ui.select", "Replace or clear the live selection.", [Field("cards", .strings),Field("regions", .strings),clear]),
      live("ui.spotlight", "Filter the live board.", [Field("query"),Field("status", choices: ["pending","approved","risk","cut"]),
        Field("tag"),Field("only-open-reviews", .toggle),clear]),
      live("ui.open", "Show or close a panel.", [Field("panel", required: true, choices: [
        "outline","review-hub","diff-inspector","search","command-palette","settings","shortcuts","minimap",
        "quick-capture","global-inbox"]),close]),
      live("ui.reader", "Open a card or document in the reader, or close it.", [Field("open"),close]),
      live("ui.tour", "Control the live tour. Use pen with preset 1–5, #RRGGBB color, width 0.5–32, opacity 0.05–1 and thinning 0–1.", [
        action(["start","next","previous","jump","reveal","spotlight","tool","pen","undo-scratchpad","redo-scratchpad","clear-scratchpad","save-scratchpad","stop"]),
        Field("stop"),Field("tool", choices: ["select","laser","pen","arrow","rectangle","ellipse","diamond","line","text","eraser"]),
        Field("preset", .integer), Field("color"), Field("width", .number),
        Field("opacity", .number), Field("thinning", .number), Field("enabled", .boolean)]),
      live("ui.controls", "Find actionable native controls in the active workspace or presenter. Does not return text field values.", [
        Field("window", choices: ["workspace","presenter"]), Field("query"), Field("limit", .integer), Field("offset", .integer)], permissions: [.full]),
      live("ui.perform", "Run one enabled control from ui controls. Refresh its ID after layout changes.", [
        id, action(["press","increment","decrement","show-menu","set-number"]),
        Field("window", choices: ["workspace","presenter"]), Field("value", .number)], permissions: [.full]),
      live("ui.actions", "List available static and dynamic palette actions, optionally filtered by text.", [Field("query"), Field("limit", .integer), Field("offset", .integer)], permissions: [.full]),
      live("ui.history", "Undo or redo in the current board or lecture.", [action(["undo","redo"])], permissions: [.full]),
      live("ui.drawing", "Control the drawing toolbar on the board or in a lecture.", [
        action(["tool","pen","reset-pen","cycle-pen","close","cancel","actual-size","frames","add-frame","select","duplicate","copy","paste","erase"]),
        Field("tool", choices: ["select","laser","pen","arrow","rectangle","ellipse","diamond","line","text","eraser"]),
        Field("preset", .integer), Field("color"), Field("width", .number), Field("opacity", .number),
        Field("thinning", .number), Field("id"), Field("ids", .strings), Field("points", .array, flag: "json")], permissions: [.full]),
      live("ui.journal", "Teacher-only observations. Add to a stop or search the active workspace by text, title and tag.", [
        action(["add","list","search"]), Field("text"), Field("query"), Field("stop"), Field("canvas"), Field("limit", .integer), Field("offset", .integer)], permissions: [.full]),
      live("ui.teleprompter", "Control the presenter window and timer. The capture preference is locked on. Share only the main window.", [
        action(["open","close","timer-start","timer-pause","timer-reset","font-up","font-down","capture-shield",
          "compact","tools","auto-dim","opacity","font-size","check","reset-progress"]),
        Field("shield", .boolean), Field("enabled", .boolean), Field("step", .integer),
        Field("opacity", .number), Field("size", .number)]),
      live("ui.command", "Execute an available action ID from ui actions.", [id], permissions: [.full]),
      live("share.status", "Check the app's LAN preview."),
      live("share.start", "Start a LAN preview and return a private pairing URL.", [Field("port", .integer)], permissions: [.full]),
      live("share.stop", "Stop LAN sharing.", permissions: [.apply]),
      local("sync.status", "Show the GitHub configuration and local sync cursor.", read: true),
      local("sync.configure", "Set the repository, branch or interval (0 disables automatic sync).",
        [Field("repo"),Field("branch"),Field("auto-minutes", .integer)], [.full]),
      local("sync.run", "Check without writing, force push or pull, or synchronize with conflict detection.",
        [Field("mode", choices: ["check","push","pull","sync"])], [.full]),
      local("sync.resolve", "Resolve a conflict. Both downloads a separate copy.", [Field("keep", required: true,
        choices: ["local","remote","both"])], [.full]),
      local("plugin.list", "List installed and featured plugins.", read: true),
      local("plugin.install", "Install a bundled ID or a local ZIP or directory.", [Field("id"), Field("source", .path)], [.full]),
      local("plugin.enable", "Enable an installed plugin.", [id], [.full]),
      local("plugin.disable", "Disable an installed plugin.", [id], [.full]),
      local("plugin.uninstall", "Uninstall a local plugin.", [id], [.full]),
      local("plugin.run", "Run an enabled, installed command plugin.", [id], [.full]),
      local("config.get", "Read non-secret appearance and model preferences.", read: true),
      local("config.set", "Update preferences. Disabling agent access requires local reactivation in Settings.",
        [Field("theme", choices: ["light","dark","system"]), Field("provider-url"), Field("model"),
         Field("smooth-cursor", .boolean), Field("agent-enabled", .boolean)], [.full]),
      local("board.report", "Render board Markdown to standard output.", [
        Field("kind", required: true, choices: ["full-markdown","action-brief","review-summary","decision-list","unresolved-todos","health-todos"]),
        Field("canvas", name: "canvas_id"),Field("board", name: "board_id")], read: true),
      local("board.bridges", "Inspect the Atlas-wide knowledge graph, hubs, orphans and cross-cluster analogy bridges.", [
        Field("semantic", .toggle),
        Field("limit", .integer)], read: true),
      local("board.recall", "Inspect Knowledge Locks spaced-repetition statistics and due recall cards, or export them as Markdown or Anki TSV.", [
        Field("due-only", .toggle),
        Field("canvas", name: "canvas_id"),
        Field("limit", .integer),
        Field("format", choices: ["json", "markdown", "anki"])], read: true),
      local("board.essay", "Assemble a topologically ordered Markdown essay from a canvas or specific card IDs, preserving WikiLinks, clozes and APA citations.", [
        Field("canvas", name: "canvas_id"),
        Field("cards", name: "card_ids"),
        Field("title")], read: true),
      local("board.table", "Project the active or specified canvas into a structured table (JSON, GFM Markdown, or RFC 4180 CSV) with optional status, tag, query, sort, and due-only recall filters.", [
        Field("canvas", name: "canvas_id"),
        Field("query"),
        Field("status"),
        Field("tag"),
        Field("due-only", .toggle),
        Field("sort", choices: ["title", "status", "region", "links", "reviews", "words"]),
        Field("descending", .toggle),
        Field("format", choices: ["json", "markdown", "csv"])], read: true),
      local("board.citations", "Extract deduplicated academic citations (PDFs, frozen web pages, notes) from a canvas or the whole workspace in JSON, APA, MLA, Chicago, or BibTeX format.", [
        Field("canvas", name: "canvas_id"),
        Field("workspace-all", .toggle),
        Field("format", choices: ["json", "apa", "mla", "chicago", "bibtex"])], read: true),
      local("board.journal", "Preview a day's Daily Journal digest (today's Global Inbox captures, cross-board due Knowledge Locks, and existing journal card content) in JSON or Markdown.", [
        Field("canvas", name: "canvas_id"),
        Field("date"),
        Field("format", choices: ["json", "markdown"])], read: true),
      local("board.backlinks", "Inspect explicit card links, Atlas-wide [[WikiLink]] backlinks, cross-board presences, and unlinked mentions for a card placement or Markdown note.", [
        Field("canvas", name: "canvas_id"),
        Field("card", name: "card_id"),
        Field("writing", name: "writing_id"),
        Field("title")], read: true),
      local("board.summary", "Return a unified workspace and board dashboard summary (boards, cards, regions, links, open reviews, cloze coverage, Knowledge Locks due/mastered, and top tags) in JSON or Markdown.", [
        Field("canvas", name: "canvas_id"),
        Field("format", choices: ["json", "markdown"])], read: true)
    ]
  }
}
