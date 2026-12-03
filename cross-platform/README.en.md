# Living Atlas Studio

[简体中文](README.md)

Living Atlas Studio opens the same workspace on Windows, in an Android app, or in a phone browser on your local network. Review boards, capture notes, search across canvases, and export a copy for offline reading.

## Architecture and macOS compatibility

| Component | Responsibility |
| --- | --- |
| `crates/atlas-core` | SQLite through its C interface, workspace queries and transactions, board history, archive and document export, and QR encoding |
| `crates/atlas-cli` | The `atlas-rs` executable, named `atlas.exe` in the Windows build, with direct commands and a local stdio MCP server |
| `crates/atlas-server` | Local HTTP server that embeds the Web assets and exposes board data and actions |
| `web/` | Shared HTML, CSS, and JavaScript modules with Chinese and English interface copy |
| `src-tauri/` | Tauri 2 shell for Windows and Android, with native commands, file picking, and archive import and export |

Studio uses the macOS **SQLite schema version 1** directly. Opening a workspace requires no conversion or schema migration. Studio writes use the existing tables, revisions, and change history. The compatibility tests create real databases from the macOS app’s own `schema.sql`. Copy the workspace directory with its `assets/` tree or use `archive export` to take an SQLite snapshot with its attachments. Importing a `.latlas` or `.zip` creates a new directory and preserves the workspace ID.

The three Rust workspace crates have zero external crate dependencies. Web assets require no npm install. Tauri has a separate Cargo manifest and lockfile. Its dependencies and platform SDKs must be available locally for a fully offline build.

## Run from source

Run these commands from this directory. macOS and Linux builds use a system SQLite with JSON support. On Windows and Android, the build scripts link SQLite from the official amalgamation.

```sh
cargo build --locked --offline -p atlas-cli
./target/debug/atlas-rs info --workspace "/path/to/workspace"
./target/debug/atlas-rs serve --workspace "/path/to/workspace"
```

Open `http://127.0.0.1:7788`. The workspace path points to a directory containing `workspace.sqlite`.

## Capture and review on the board

- Waves 21–22 add six Command Palette actions. Press `⌘K` or `Ctrl+K` to find **Toggle Appearance**, **Open Review & Health**, **Fit Board**, **Copy Board Outline**, **Copy Review Summary**, or **Copy Action Brief**. The outline and summary cover the current board. The brief covers the whole workspace.
- Waves 23–27 bring matching Markdown reports to MCP and the CLI. For a workspace summary, use `get_workspace_info` with `format: "markdown"` or run `atlas-rs info --format markdown --workspace DIR`. Studio uses Warm Obsidian throughout dark mode. On Android, sheets, drawers, and Quick Capture clear the system gesture area.
- Wave 28 adds a bilingual word count, estimated reading time, and a 2px progress line to the Card Reader. Offline HTML Share adds a jump bar to cards with at least three level 1–3 headings and hides it when printing.
- In Wave 29, press `F` in the desktop Card Reader to toggle Focus Mode and read in a column up to 72ch wide. In Board Outline, collapse individual regions or use **Collapse all** and **Expand all**.
- Wave 30 lists custom tags in Board Spotlight by the number of cards using each one. Select a tag to combine it with region, status, and open-review filters. Select it again to turn it off, or use **Clear filters** to reset all conditions. Clicking a tag in the Card Reader closes the reader and highlights matching cards on the board.
- In Wave 31, Quick Capture accepts custom tags and suggests up to eight of the board’s most-used tags. One undo removes the new card and its tags together. Cards in Offline HTML Share also show a word count and estimated reading time.
- In Wave 32, select **Spotlight this region** in Board Outline to see its matching card count on the canvas. **Clear filters** restores the full board. The Card Reader updates word count and reading time as you edit Markdown. Press `Mod+Enter` to save, or cancel to return to the saved text.
- In Waves 33–34, choose **Locate on board** or press `G` in the Studio or Offline HTML Share Card Reader to close it and center the current card.
- In the Command Palette, type a tag name with or without `#` to see matching custom tags and their card counts. Select one to spotlight those cards. **Copy Board Tags** copies a Markdown summary when the board has a status or custom tag.
- The CLI command `atlas-rs tags --workspace DIR --format json|markdown` and MCP tool `list_board_tags` return the same read-only inventory in JSON or Markdown.
- In Wave 35, **Board at a glance** in Review & Health shows card and region counts, word count, and estimated reading time. Select a lifecycle status to spotlight matching cards. When a card has at least four links total, with links in both directions, filter by **All**, **Links to**, or **Referenced by**.
- In Wave 36, expand a History batch with two or more change kinds to filter by **All**, **Added**, **Edited**, or **Removed**. **Copy Change Summary** always copies the full batch. In the Card Reader, press `E` to edit the current card’s Markdown.
- In Waves 37–38, press `1` for 100% zoom on the Studio canvas or in an Offline HTML Share. Press `+` or `=` to zoom in and `-` to zoom out. The Studio Command Palette also offers **Actual Size (100%)**.
- In Waves 39–40, **Copy code** in the Studio Card Reader and Offline HTML Share reader copies a whole fenced code block, including indentation and blank lines. Plain HTTP uses a textarea fallback. The copy header is hidden in print.
- In a multi-board workspace, type a board name in the Command Palette to switch to it. In the image lightbox, press `0` to fit, `1` for actual size (100%), `+` or `=` to zoom in, and `-` to zoom out.
- In Waves 41–42, the Export menu and Command Palette both copy the full board Markdown or the meeting action brief in one action. For the full Markdown, press `⌘K` or `Ctrl+K`, then `Enter`. On plain HTTP, if automatic copying fails, the Markdown stays selected for manual copy.
- In Waves 43–44, **Frame matches** in Board Spotlight and Offline HTML Share centers matching cards at up to 100% zoom. In History, click an added or edited card or region that is still on the current board to locate it. In a Region Tour with at least two stops, press `Space` or use **Auto-play** and **Pause tour** in the tour controls. Auto-play advances every five seconds and pauses at the final stop.
- In Waves 45–46, leave the Command Palette search empty to see up to five cards in **Recently opened**. The list only includes cards that are still on the current board. Press `T` to jump to the top of the Card Reader in Studio or Offline HTML Share. In Studio, press `C` to copy the current card’s Markdown.
- In Waves 47–48, use `A−` and `A+` to choose one of three text sizes in the Studio Card Reader. Your choice is saved locally. In Offline HTML Share, press `?` for the keyboard reference and `R` to clear status and search filters. In Board Outline, select **Copy region Markdown** to copy the titles, tags, and bodies of the region’s direct cards in outline order.
- In Waves 49–50, press `←` to collapse a region and `→` to expand it in Board Outline. In the Card Reader, **Copy links** copies Wiki-link Markdown grouped under **Links to** and **Referenced by**. On the Studio canvas and in Offline HTML Share, press `F` to frame matching cards at up to 100% zoom and `R` to clear active filters.
- Click the zoom percentage in Studio or Offline HTML Share to switch between 100% and fit. When the current board has open reviews, choose **Copy open reviews** in **Review & Health** to copy them as a Markdown checklist.
- In Waves 51–52, the table of contents in the Studio Card Reader and Offline HTML Share highlights the current heading as you scroll. On the Studio canvas, press `N` for a new quick-capture card or `/` to open the Command Palette. When the current board has findings, choose **Copy health checklist** in **Review & Health → Health** to copy them as a Markdown checklist.
- In Waves 53–54, the Command Palette announces search status to screen readers and shows the current board’s matching card count beside each `#tag` result. In **Review & Health**, press `1`, `2`, or `3` to switch between **Decisions**, **Reviews**, and **Health**. When cards need a decision, **Copy decisions** puts the list on the clipboard as Markdown grouped by status. The Offline HTML Share Card Reader now offers three text sizes via `A−` and `A+`, with the choice saved when browser storage is available.
- In the Studio Card Reader and Offline HTML Share, a circular **Back to top** button appears after you scroll at least 480 px down a card. It scrolls smoothly, jumps immediately when reduced motion is enabled, and is hidden in print.
- When the Review Hub contains both open and resolved reviews, choose **All**, **Open**, or **Resolved** to filter them. In Board Outline, `↑` and `↓` cycle through visible regions and cards. Press `Enter` to jump or `Mod+Enter` to tour the selected region or the region containing the selected card.
- In the Card Reader, use **Previous** / **Next**, press `[` / `]`, or swipe right / left to turn a page. Cards follow Board Outline order within each region. Loose cards form their own sequence, and single cards have no pager. **Contents** appears when a card has at least three headings at levels 1–3. Tap a heading to jump to that section.
- In an Offline HTML Share, open a card and use the pager or `[` / `]` to read through the cards matching the current filters.
- In the Card Reader, **Copy `[[Link]]`** copies a safely formatted WikiLink. If a duplicate title would link to another card or region, the reader uses the card ID.
- Tap the **Quick Capture** floating button or press `N` / `Mod+Shift+N` to add a card. In Quick Capture or the card editor, type `[[` to autocomplete a WikiLink to a card or region on the current board. `Mod` is ⌘ on Mac and Ctrl on Windows. Press `?` for **Shortcuts & Gestures**.
- In Quick Capture, choose an initial status or tap it again to clear it. Each board remembers the last region you selected for the session. If that region is removed, the next capture opens on **Free Canvas**.
- On the board, press `Shift+Mod+R` to toggle the Review Hub (**Review & Health**). Press `0` to fit the whole board in the viewport.
- Press `Shift+Mod+O` for **Board Outline** and filter by region or card title. When reviews are open, select **Open Reviews** to narrow the outline. On the canvas, the **Needs Review** spotlight dims other cards and shows the matching and total card counts.
- Choose **Copy Outline** in Board Outline to copy the filtered outline as Markdown. In the Review Hub, **Copy Summary** copies decisions, open reviews, stickers, and board health findings as Markdown. **Copy Action Brief** copies the workspace-wide Markdown from **Export → Meeting Action Brief** in one tap.
- In **History**, expand a batch and choose **Copy Change Summary** to copy its changes as Markdown.
- In the Card Reader, tap **Pending**, **Final**, or **Cut** to set a status. Tap the active pill to clear it. **Risk** can coexist with any of the three. Undo a change in **History**. Cards with custom tags show them below the status controls in their original order.
- Choose **Export → Offline HTML** for a single file with Warm Parchment and Warm Night modes. Press `/` to search card titles and bodies. All space-separated terms must match. Click a result or press `Enter` for the first hit. In the field, `Esc` clears the query. Press it again to leave the field. Outside text inputs, `0` fits the board. Printing or saving as PDF lays out all cards and reviews on white pages with serif type.
- Warm-brass highlights show matching text in the Command Palette, Board Outline, Semantic Links search, and offline HTML search results.
- Choose **Export → Export Obsidian Vault (.zip)** for linked notes and their attachments. For one card, open it and select **Copy as Obsidian Note**. The MCP tool and Tauri command `export_card_obsidian` return the same Markdown as `GET /api/cards/obsidian?id=PLACEMENT_ID`.

Studio bundles Excalifont and the Fira Code monospace font for offline use, both under SIL OFL-1.1.

## Open a board on your phone

1. Connect your computer and phone to the same Wi-Fi.
2. In the Tauri desktop app, open a workspace, choose **Open on Phone** in the top bar or find it with **⌘K** / **Ctrl+K**, and select **Start LAN sharing**. For the browser version, run the CLI command below and open the desktop page. `atlas.exe` takes the same arguments on Windows.
3. Scan the QR code with your phone’s camera. You can scan the terminal QR code, or open **Open on Phone** in the desktop browser to scan the SVG or copy the link.

```sh
atlas-rs serve --workspace "/path/to/workspace" --qr
```

Without `--host`, `serve --qr` binds to the selected IPv4 interface. Standard `serve` defaults to loopback. If a VPN or multiple interfaces lead to the wrong address, pass the computer’s Wi-Fi IP explicitly as `--host`. Your firewall must allow the selected port on the local network. The Tauri app binds to the selected IPv4 interface on an available port. Sharing stays active after you dismiss the dialog. Choose **Stop sharing**, switch workspaces, or exit the app to close the listener. For CLI sharing, stop the command.

LAN sharing uses plain HTTP. Devices that can reach the port can view and edit the selected workspace without signing in. Use it on a trusted network. The read-only `GET /api/lan-share` endpoint returns `listen_address`, `url`, and `svg`. If the listener is loopback-only or a usable interface could not be selected, `url` and `svg` are `null`. QR output uses Byte mode, versions 1–5, level L Reed–Solomon correction, and supports URLs up to 106 bytes.

## Windows x64

Install Rust with the MSVC toolchain, Visual Studio 2022 C++ build tools, the Windows SDK, WebView2, and Node.js. Enable the Windows VBScript optional feature for WiX/MSI builds. Extract the SQLite 3.38 or newer amalgamation into a local directory. Start PowerShell from the **x64 Native Tools Command Prompt for VS 2022**. [Tauri prerequisites](https://v2.tauri.app/start/prerequisites/), [Tauri Windows installers](https://v2.tauri.app/distribute/windows-installer/), [SQLite amalgamation](https://www.sqlite.org/amalgamation.html)

```powershell
rustup target add x86_64-pc-windows-msvc
cargo install tauri-cli --version 2.11.4 --locked
.\scripts\build-windows.ps1 -SqliteSource C:\deps\sqlite\sqlite3.c
.\native\windows-x64\atlas.exe info --workspace "C:\Atlas\Workspace"
```

Use `-CliOnly` to build and test only `native/windows-x64/atlas.exe`. The full build also produces an MSI and an NSIS `-setup.exe` under `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/`. Run either installer, then use **Settings** to open the absolute path to your workspace.

## Android ARM64

On macOS or Linux, install Android Studio, the Android SDK Platform and Build Tools, a side-by-side NDK, and the JDK required by the generated Gradle project. The paths below are for macOS. Set `NDK_HOME` to the installed NDK directory. The first build needs the Tauri, Cargo, and Gradle dependencies cached or available for download. [Tauri Android prerequisites](https://v2.tauri.app/start/prerequisites/#android)

```sh
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
export ANDROID_HOME="$HOME/Library/Android/sdk"
export NDK_HOME="$ANDROID_HOME/ndk/<installed-version>"
rustup target add aarch64-linux-android
cargo install tauri-cli --version 2.11.4 --locked
./scripts/build-android.sh /path/to/sqlite3.c aarch64 --debug
find src-tauri/gen/android/app/build/outputs/apk -name '*.apk'
adb install -r /path/to/app-debug.apk
```

The Android Release APK targets `arm64-v8a` devices. To build it, configure signing and run the `aarch64` command above without `--debug`. For an x64 emulator, add the `x86_64-linux-android` Rust target and pass `x86_64` to the script. [Tauri Android signing](https://v2.tauri.app/distribute/sign/android/)

To continue editing with the Mac app, choose the same repository and branch under **Settings → GitHub cloud sync** in the native apps. When both copies have changed, the conflict summary shows local and cloud board counts side by side and lists titles unique to each copy. Choose which version to push or pull, or keep both.

Open **Settings** in the app and import a macOS `.latlas` export or a ZIP containing `workspace.sqlite` and `assets/`. Android opens the imported copy in its app-private storage. **Export Workspace** saves a ZIP to move back to the desktop. The [LAN QR flow](#open-a-board-on-your-phone) opens the live desktop workspace in the phone browser.

## Connect an MCP client

Build or install the CLI first. Use absolute paths for both the executable and workspace directory. The client launches the command over stdio and needs read and write access to that directory. MCP board creation and sync apply changes by default. Set `apply: false` to preview. Start with `get_workspace_info` to discover canvas and board IDs.

### Claude Desktop

In **Settings → Developer → Edit Config**, add the entry below under `mcpServers`. The file is `~/Library/Application Support/Claude/claude_desktop_config.json` on macOS or `%APPDATA%\Claude\claude_desktop_config.json` on Windows. Restart Claude Desktop after saving. [MCP local server guide](https://modelcontextprotocol.io/docs/develop/connect-local-servers)

```json
{
  "mcpServers": {
    "living-atlas": {
      "command": "/absolute/path/to/atlas-rs",
      "args": ["mcp", "--workspace", "/absolute/path/to/workspace"]
    }
  }
}
```

### Cursor

Add the server to `~/.cursor/mcp.json` for your account or to `.cursor/mcp.json` for a project. This example uses Windows paths. Use the Claude example’s paths for macOS or Linux. [Cursor MCP documentation](https://cursor.com/docs/context/mcp)

```json
{
  "mcpServers": {
    "living-atlas": {
      "command": "C:\\Atlas\\bin\\atlas.exe",
      "args": ["mcp", "--workspace", "C:\\Atlas\\Workspace"]
    }
  }
}
```

### Codex CLI

Register the same stdio command with the CLI, then run `codex mcp list` to verify the entry. [Codex MCP documentation](https://developers.openai.com/codex/mcp)

```sh
codex mcp add living-atlas -- /absolute/path/to/atlas-rs mcp --workspace "/absolute/path/to/workspace"
codex mcp list
```

Alternatively, add this entry to `~/.codex/config.toml`.

```toml
[mcp_servers.living-atlas]
command = "/absolute/path/to/atlas-rs"
args = ["mcp", "--workspace", "/absolute/path/to/workspace"]
```

For an existing portable Codex plugin, this is the equivalent JSON entry in the plugin root’s `mcp.json`. [Codex plugin package format](https://developers.openai.com/plugins/build/plugins)

```json
{
  "$schema": "https://agent-plugins.org/schemas/1.0.0/mcp.schema.json",
  "mcpServers": {
    "living-atlas": {
      "type": "stdio",
      "command": "/absolute/path/to/atlas-rs",
      "args": ["mcp", "--workspace", "/absolute/path/to/workspace"]
    }
  }
}
```

### MCP tool reference

The server uses UTF-8 JSON-RPC 2.0 over stdio. It supports newline-delimited JSON and responds with Content-Length framing when the request uses it. Run `tools/list` for the full argument schemas.

| Tool | Parameters and behavior |
| --- | --- |
| `get_workspace_info` | Defaults to JSON with workspace metadata, `canvases`, `board_index`, and review counts. Pass `format: "markdown"` for the same summary as `atlas-rs info --format markdown`. |
| `board_outline` | Returns the active canvas outline as JSON by default. Pass `format: "markdown"` for Markdown. Pass `canvas_id` or a `board_id` on that canvas to select another canvas. Combine `query` (title or tag) with `only_open_reviews` to show reviewed cards and regions with open marks. The CLI accepts `atlas-rs outline --workspace DIR [--board ID] [--query FILTER] [--only-open-reviews]`. |
| `export_card_obsidian` | Returns the Obsidian Markdown note for a placement identified by `card_id`, including frontmatter, WikiLinks, and open review callouts. |
| `search_workspace` | Searches cards, regions, open review marks, and text stickers by `query`, with optional `limit`. Defaults to JSON. Pass `format: "markdown"` for the same ranked list as `atlas-rs search --format markdown`. |
| `list_card_links` | Lists incoming and outgoing links for `card_id` |
| `connect_cards` | Connects `from_id` to `to_id`, with optional `kind` and `explanation` |
| `list_board_templates` | Returns template IDs with Chinese and English titles and descriptions |
| `create_board` | Uses `title` and either inline `markdown` or `template` with optional `lang`. Pass `apply: false` for a preview |
| `sync_board` | Updates `board_id` from inline `markdown`. Supports `apply` and `prune_protected` |
| `board_doctor` / `diagnose_board_health` | Reads review and structural health for the active board or an optional `canvas_id` or `board_id`. Pass `format: "markdown"` for a Markdown report. |
| `list_review_marks` | Lists marks and sketch annotations. Supports `canvas_id`, `board_id`, and `unresolved`. Defaults to JSON. Pass `format: "markdown"` for the same checklist as `atlas-rs marks --format markdown`. |
| `add_review_mark` | Adds `kind` and `note` to `target_id`, with optional `anchor` |
| `resolve_review_mark` | Records a `resolution` for `mark_id` |
| `board_diff` / `diff_board_changes` | Shows one `batch_id` or changes since `since_batch_id`, optionally for a `board_id`. Pass `format: "markdown"` for a Markdown summary. |
| `rollback_batch` | Reverts `batch_id` if its changes can still be safely reversed |
| `export_markdown` | Returns raw Markdown for the whole workspace. Set `action_items_only: true` for the meeting action brief (default `false`). |
| `export_board` | Exports `markdown`, `action-brief`, or `html`. Supports `canvas_id` and optional local `output` |

## CLI command reference

Run with `atlas-rs` or `atlas.exe`. Pass `--workspace DIR` for every row except `board templates`, `archive import`, help, and version. Arguments in brackets are optional.

| Command | Arguments and behavior |
| --- | --- |
| `info` | `[--format json\|markdown]`. Defaults to JSON. Markdown shows workspace totals and lists each canvas with its card and region counts. |
| `search` | `--query QUERY [--limit N] [--format json\|markdown]`. Defaults to JSON. Markdown lists ranked matches with their board titles and snippets. |
| `outline` | `atlas-rs outline --workspace DIR --format json\|markdown` selects the output format (default JSON). `--only-open-reviews` lists cards and regions with open reviews. Combine with `--query FILTER` or select a board with `--board ID`. |
| `marks` | `[--unresolved] [--canvas ID] [--format json\|markdown]`. Defaults to JSON. Markdown lists open and resolved marks, their resolutions, and sketch annotations. |
| `sticker add` | `--text TEXT --x X --y Y [--canvas ID]` |
| `board templates` | Lists available templates |
| `board create` | `--title TITLE` with either `--markdown FILE_OR_DASH` or `--template ID [--lang zh or en]`. Add `--apply` to save |
| `board sync` | `--board ID --markdown FILE_OR_DASH [--prune-protected] [--apply]` |
| `board diff` | `atlas-rs board diff --format json\|markdown` selects the output format (default JSON). Use `--batch ID` or `--since ID [--board BOARD_ID]`. |
| `board doctor` | `atlas-rs board doctor --workspace DIR --format json\|markdown` selects the report format (default JSON). Use `--board BOARD_ID` to select a board. |
| `board link list` | `--card PLACEMENT_ID` |
| `board link add` | `--from PLACEMENT_ID --to PLACEMENT_ID [--kind TYPE] [--explanation TEXT]` |
| `board link remove` | `--link RELATION_ID` |
| `archive export` | `--output ARCHIVE` with a `.latlas` or `.zip` suffix |
| `archive import` | `--archive ARCHIVE --output NEW_DIR` |
| `batch rollback` | `--batch ID` |
| `mcp` | Starts the stdio MCP server |
| `widget doctor` | Checks the workspace’s plugins |
| `widget install` | `--source FOLDER_OR_ZIP [--sha256 HEX]` |
| `export` | `[--format markdown or html] [--output FILE] [--action-items-only]`. Defaults to Markdown and writes to stdout if no output is given |
| `export-markdown` | `--output FILE [--action-items-only]` |
| `export-card-obsidian` | `atlas-rs export-card-obsidian --workspace DIR --id CARD_ID [--output FILE]` writes one placement’s Obsidian note to stdout or a file. |
| `export-obsidian` | `atlas-rs export-obsidian --workspace DIR --output notes.zip` writes a vault ZIP. Use a new directory name as the output to write the vault directly to a folder. |
| `serve` | `[--host IP] [--port 7788] [--plugin-dir DIR] [--qr]` |
| `help`, `--help`, `-h` | Shows the command summary |
| `--version` | Prints the CLI version |

For `--markdown`, pass a filename or `-` to read UTF-8 from stdin. `--action-items-only` applies to Markdown exports. CLI board creation and sync preview by default.

## Verify

```sh
bash scripts/verify-all.sh
```

The script checks Rust formatting and Clippy, runs the locked offline Rust and Tauri tests, stages Web assets, and runs the Node tests. It needs Rust, Node.js, ripgrep, SQLite, and cached Tauri dependencies for the current host.

The live HTTP test binds `127.0.0.1:0`, sends requests over TCP, and checks the resulting schema v1 database. Sandboxes that explicitly deny binding print a skip message. On a host with loopback access, require the live test with:

```sh
ATLAS_REQUIRE_LIVE_HTTP=1 cargo test --locked --offline -p atlas-server --test live_http -- --nocapture
```
