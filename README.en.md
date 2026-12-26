# Living Atlas Studio for macOS

[简体中文](README.md)

Living Atlas keeps questions, answers, and source material together on a board. Select a passage in a PDF, a Markdown note, or a previous answer to start a follow-up beside it. Each question keeps the quotation and document version you used, so you can return to the original passage after the document changes.

## What’s new in v0.31.0 (2026-12-26)

- **Zero-friction onboarding & safe model setup.** First-launch atlases live cleanly in `~/Documents/Living Atlas` alongside a built-in **Starter Atlas** that works offline without an API key. **Settings → Models and AI** adds one-click **DeepSeek / OpenAI / Anthropic / Gemini / Ollama** presets with **Test & Save**, fixing key loss on endpoint edits and unsaved test connections.
- **Core canvas, organize & library polish.** Fixed Pupu sidebar blanking expanded cards; upgraded the selection bar with clear text labels; redesigned **AI Organize** around 3 one-click intent presets with auto-selection; fixed SQLite timestamps and added **inline Rollback** in History; added a persistent 196pt **PDF sidebar** with drag-and-drop in Library; auto-publish non-empty Markdown drafts on Preview so highlighting and citations work immediately; reordered `⌘K` with daily actions first.
- **Opt-in Lecture Studio (`atlas-lecture-studio`).** Keeps everyday boards clutter-free while giving teachers a polished online studio when enabled: direct Laser, Undo, and **Live / Frozen** Student Stage controls on the blackboard bar, drag-and-drop PDF/image worksheet import on the welcome card, dark-glass teleprompter pacing counters with an empty-note AI brief CTA, and warm archival styling for the Pen Inspector and freehand End-of-Class recap.
- **Multi-window local semantic search & 60 Hz dense canvas.** Upgraded on-device CoreML Chinese retrieval with multi-window max-pooling + weighted RRF (lifting frozen holdout Top-1 from `9/18` to **`15/18`**, MRR **`0.8981`**). Added GPU-batched `DenseOverview` rendering and a shared non-persistent WebKit host, cutting 300-card pan callback p95 by **47.6%** to **`16.73 ms`**.

### Installing from GitHub Releases (macOS)

Download `Living-Atlas-0.31.0-arm64.zip` from [Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest), unzip it, and move `Living Atlas.app` into `/Applications`. Because builds are currently ad-hoc signed (not Apple-notarized), clear macOS Gatekeeper quarantine once if prompted:

```sh
xattr -cr "/Applications/Living Atlas.app"
open "/Applications/Living Atlas.app"
```

## Recent updates (Waves 25–26 · macOS)

- **Wave 25 · Reviews and offline reading.** Choose **Copy open reviews** in the Review & Health Inbox to copy a Markdown checklist. Press `T` to go to the top of an offline HTML card. Click the board’s zoom pill to switch between `100%` and **Fit**.
- **Wave 26 · Outline and offline shortcuts.** Choose **Copy region Markdown** beside a Board Outline region to copy its direct cards in outline order. In offline HTML, press `F` to frame matches, `R` to clear status and search filters, or `?` to open the shortcuts dialog.

## Earlier updates (Waves 23–24 · macOS)

- **Wave 23 · History diff and offline reading.** Filter the History Diff Inspector by **All**, **Added**, **Edited**, or **Removed**. Copy fenced code blocks with one click in the offline HTML reader. On the canvas, press `1` for 100% zoom, or `+` and `-` to zoom in and out.
- **Wave 24 · Offline navigation and board copy.** Use the circular **Back to top** button on long cards or choose **Frame matches** after filtering by status or keyword. Press `⌘K` and choose **Copy Full Board Markdown** to copy the current board’s Markdown to the clipboard.

## Earlier updates (Waves 21–22 · macOS)

- **Wave 21 · Tags and offline navigation.** List board tags with the read-only `atlas board tags --format json|markdown` command, or press `⌘K` and choose **Copy Board Tags**. In the offline HTML card reader, choose **Locate on board** or press `G` to return to the card’s position.
- **Wave 22 · Board at a Glance.** The Review & Health Inbox shows card and region totals, word count, and estimated reading time. Click a lifecycle status to open Board Spotlight on matching cards. When both open and resolved marks exist, the Reviews tab offers **All**, **Open**, and **Resolved**.

## Earlier updates (Waves 19–20 · macOS)

- **Wave 19 · Board Outline and Card Detail.** Press `⇧⌘O` to collapse individual regions or choose **Collapse all** or **Expand all**. Filtering opens matching regions automatically. Card Detail shows the word count and estimated reading time in English or Chinese.
- **Wave 20 · Editing and offline reading.** The count and reading time update as you edit the card body. Open a card in an offline HTML share or page with `[` and `]` to see its reading stats in the browser’s language. Cards without readable words and printed pages omit the summary.

## Earlier updates (Waves 17–18 · macOS)

- **Wave 17 · CLI and shortcuts.** Run `atlas search --format markdown --query "tide"` for search results or `atlas canvas list --format markdown` for the board list. Press `⌘/` to open Shortcuts & Gestures, now in sync with the board outline, tour, and review commands.
- **Wave 18 · Offline HTML reader.** Click **Prev** or **Next**, or press `[` or `]`, to turn pages in the order of the current status and search results. The footer shows your position in tabular digits (for example, `2 / 5`) and the region when present. A card with at least three nonempty level 1–3 headings shows a jump bar above its body. Select a heading to scroll to it.

## Earlier updates (Waves 15–16 · macOS)

- **Copy a card link.** Right-click a single card and choose **Copy [[Link]]** beside **Copy as Obsidian Note** to paste `[[Card title]]` into your notes.
- **Copy board Markdown.** Press `⌘K` and search for **Copy Board Outline (Markdown)**, **Copy Review Summary (Markdown)**, or **Copy Meeting Action Brief**. Each command copies from the current board.
- **Share a change summary.** Choose **Copy changes as Markdown** in the History/Diff Inspector. In Terminal, run `atlas board diff --format markdown --batch <batch-id>` for one batch, or use `--since <batch-id>` for subsequent changes.
- **Quick Capture.** Enter the title and body in warm-parchment `AtlasInputWell` fields. Choose a **Pending**, **Finalized**, **Risk**, or **Cut** status pill, or click the selected pill again to clear it.

## Earlier updates (Waves 12–14 · macOS)

- **Copy Markdown.** Copy the review summary from the Review & Health Inbox (⇧⌘R) or the filtered outline from Board Outline (⇧⌘O). The CLI equivalents are `atlas board doctor --format markdown` and `atlas board outline --format markdown`. Both default to JSON.
- **Card relations.** The relations popover highlights matching card titles and region names in warm brass and uses tabular digits for link counts.
- **Offline HTML search.** Press `/` to search card titles and bodies. All terms must match, in any order. Matching title text appears in warm brass. Press `Enter` to open the first result, `Esc` to clear the query, and `Esc` again to leave the field. Outside the field, press `0` to fit the board. Clearing the query keeps the selected status filter.

## Earlier updates (Waves 10–11)

- **Search highlights.** On Mac, the Command Palette (`⌘K`) marks query terms in result titles and subtitles with a soft brass tint. Board Outline (`⇧⌘O`) highlights matches in region and card titles.
- **Single-card Obsidian notes.** Run `atlas board export-card-obsidian --id <card-id>` on Mac to get one card’s Markdown. The cross-platform MCP stdio tool `export_card_obsidian` takes a `card_id`.
- **Open reviews.** Add `--only-open-reviews` to `atlas board outline` on Mac or `atlas-rs outline` in the cross-platform CLI to find cards and regions with outstanding marks. Pass `"only_open_reviews": true` to the cross-platform MCP stdio tool `board_outline` for the same filter.
- **Offline HTML sharing.** Boards exported by either client support Warm Night dark mode. When you print or save to PDF, the browser uses the export’s `@media print` layout.

## Earlier updates (Waves 8–9)

- **Shortcuts & Gestures.** Press `⌘/` on Mac or `?` in the cross-platform client (including Android) to open the keyboard and gesture reference sheet.
- **Board Outline.** The Mac outline shows totals for regions, cards, and open reviews. When reviews are open, select **Open Reviews** beside the search field and narrow the list by region name, card title, or tag. Reviews attached directly to a region also appear.
- **Command line.** Read a structured board outline with `atlas board outline` on Mac or `atlas-rs outline` in the cross-platform CLI.
- **Cross-platform capture and review.** Open the Quick-Capture sheet with the floating button, `N`, or `Mod+Shift+N`. Choose **Copy as Obsidian Note** on a single card. In Canvas Spotlight, filter by review status and see the match count update as you search.

## Earlier updates (Waves 5–7)

- **Board Outline and Quick-Jump.** Press ⇧⌘O on Mac, search for a region or card, select it with the arrow keys, and press Return to jump. The cross-platform client, including Android, also offers the outline, live `[[` WikiLink suggestions, and a side-by-side comparison of GitHub sync conflicts.
- **Obsidian notes.** Right-click a single card and choose **Copy as Obsidian Note** to paste its Markdown with YAML properties, WikiLinks, and open review callouts. Export a whole vault with `atlas board export-obsidian --output <directory>`. The cross-platform client can export a directory or a `.zip` archive.
- **GitHub sync.** Click the Mac top-bar sync pill to see the repository, branch, latest synced commit, and auto-sync interval. Choose **Sync Now** to sync in place or **Review Conflict** to open the comparison in the workbench.
- **Cross-platform builds.** The on-demand GitHub Actions template builds Windows x64 NSIS and MSI installers and an Android ARM64 APK. [Workflow template](Tools/github-crossplatform-ci.yml)

## Boards and cloud sync in v0.30.0

- **Read media on the board.** Cards support video, audio, web pages, and local HTML. Open Media Theater for a larger view or page through a PDF in the built-in full-window reader with a `kind: file` card. The full-resolution image lightbox plays animated GIF, APNG, and WebP. Zoom in and pan with two fingers on the trackpad.
- **Link and present.** Type `[[` in a card body, Quick Capture, or a Markdown note. Choose a region or card with the arrow keys and insert its title with Tab or Return. Follow a `[[WikiLink]]` or `#atlas:` jump capsule and press ⌘[ to retrace your visits. Use a region’s ▶ button to start a slide tour there, or press ⇧⌘P to start a board tour.
- **Teaching.** Start a tour with ⇧⌘P and change stops with ← / →. Draw with P or 7, erase with E or 0 and press E again to return to your last tool. Before lifting the eraser, hold Option and sweep back over a stroke to restore it. Use L for lines and K for the laser. Use ⌥1, ⌥2 or ⌥3 for the saved pens (initially black, red and highlighter) and C to cycle. Click the color and width control to set a custom color, width, opacity and pen pressure response. Use `[` and `]` to change width. Changes are saved per pen. During a lecture, ⌘Z and ⇧⌘Z apply only to temporary ink. Each eraser drag counts as one edit.
- **Pin the question.** The rail uses the question number in the title, falling back to tour position. Scroll past the question to keep its image at the top left. Click the title to return, resize the image or use the pin in the rail to toggle this feature. Tours follow the selected stop. Outside a tour, the image follows your scroll position.
- **Background OCR.** Problems without supplied text enter a persistent queue after import. The app processes them while the project is open and shows progress at the lower left. Use `atlas blackboard ocr-status --batch ID` to check progress. For offline work use `blackboard ocr-next` with `--project` to process one image at a time.
- **Teleprompter.** Toggle the floating panel with ⌥⌘T. The slider adjusts only the backdrop, initially at 62% opacity. Open Teaching tools for opacity, the timer, font size, stops, pens and observation field. Share only the main window and check the audience preview. Sharing the whole screen or app can expose notes. Use blackboard handout export for students. Regular tour HTML includes speaker notes.
- **Teach and Solution.** Put the worked solution at the end of the script under a separate `**【答案解析】**` or `## 解析` heading. The panel remembers the selected tab and both scroll positions for each stop until closed. Checkboxes keep their original numbering. Unmarked scripts stay in a single tab. Standard `aligned` equations support `&=`.
- **Teleprompter AI.** Open Prepare and choose Concepts, Practice, Pattern or Explore to generate a teaching cue with your current model. Only the current title, problem text (OCR fallback) and speaker notes are sent. Images, ink and student observations stay local. Select Script, Teach or Solution to return. Switching tasks or stops and closing the panel cancel the active request. Completed replies are reused within the open panel for unchanged materials and model. Copy or regenerate as needed. Check formulas and answers before teaching. Replies are never added automatically to scripts or handouts.
- **Circle & ask.** On an image problem, press ⌥⌘5 or click Circle & ask in the teleprompter. Circle an expression with the pen or mouse. On release, the image-capable Codex connection receives the whole problem and a close-up of the circled area. You can circle print, the pinned problem or writing below the question. The red outline marks the target on the problem image. The close-up includes ink, except on the pinned copy. No desktop capture or speaker notes are attached. Esc cancels. The gesture leaves no mark and ordinary drawing never triggers a request.
- **Draw.** Press ⌥⌘6 or click Draw in the bottom row. The model receives this problem’s title and text (or OCR). An image-capable Codex connection also receives the available problem image. Check the diagram and click Add to board. The elements are selected together in free space below the problem. Move or resize them together, edit individually, or undo the insertion in one step. Scroll down or zoom out if there is too little room.
- **Live edits.** Strokes fade as you sweep the eraser. Release to erase them together. Hold ⌥ and sweep back over a stroke before releasing to keep it. Press 1 to select strokes and drag or resize them with a single preview.
- **Copy a selection.** Press `1` and drag a box around the marks. Press `⌘D` or click Duplicate selection in the drawing toolbar. Hold `⌥` and drag inside the selection to place a copy. Add `Shift` to constrain movement to one axis. Handles still resize. Use `⌘C` and `⌘V` to paste near the pointer, even at another stop. Each insertion is one undo step.
- **Live controls.** Run `atlas ui actions` to discover available commands or `atlas ui controls --window presenter` to find panel buttons. Use `atlas ui drawing` for drawing tools and `atlas ui history` to undo or redo. Search local observations across routes in this workspace with `atlas ui journal --action search --query derivative`. See the [teaching guide](Resources/Skills/living-atlas-lecture/SKILL.md).
- **Type and draw.** Bundled LXGW WenKai Lite (霞鹜文楷) pairs Chinese text with Excalifont’s hand-drawn Latin letters and digits. Both fonts use the SIL OFL-1.1 license. Compatible drawing tablets support pressure-sensitive ink ribbons, automatic tail erasing, and a hover preview of the nib.
- **Sync through GitHub.** Install and enable the first official plugin, `atlas-github-sync`, then set the repository, branch, and personal access token (PAT). The macOS Keychain holds the token. Each push publishes a gzip snapshot, deduplicated assets, and optional readable `boards/*.md` in one Git commit. A three-way comparison detects conflicting edits, and pulls back up the local atlas to a `.latlas` archive before replacing it. Choose **Sync Now** in the top-bar popover or choose **Sync to GitHub Now** in ⌘K. Enable auto-sync to sync at your chosen interval whenever an atlas is open.
- **Export an Obsidian Markdown vault.** Export the current board or the whole atlas. Open `README.md` for an index of `Boards/*.md`. By default, the vault includes individual `Cards/*.md` notes, YAML frontmatter, and Obsidian callouts for open review marks. Shared attachments appear once in `assets/`.
- **Preview GitHub sync conflicts side by side.** Compare devices, board and attachment counts, snapshot sizes, and boards unique to each version before choosing the local version, the cloud version, or a separate copy.
- **Preview a board and capture notes from your phone.** Open **Phone LAN Preview** and scan the QR code over Wi-Fi or Tailscale. Read the board in your phone’s browser and send a quick note back to it. The native bridge has no extra dependencies and creates a new pairing token for each session.
- **Continue on Android.** The v0.30.0 `arm64-v8a` companion syncs with the Mac through GitHub. It supports `atlas-media` rich cards, `[[WikiLinks]]`, Region Tour, mobile card editing, and Android Back navigation. Sketch by touch or with a pressure-sensitive stylus. Excalifont and FiraCode are bundled.

## Build and run

Use a macOS toolchain with Swift 6.1 or later. The deployment target is macOS 14. Development and performance testing have focused on Apple Silicon. Swift Package Manager fetches the pinned GRDB dependency on the first build.

From the directory containing `Package.swift`, run the packaging script to build the app and its CLI helper, copy resources, sign the bundle, and check its localizations.

```sh
./Tools/构建应用.sh
open 'dist/Living Atlas.app'
```

The app follows your macOS language preferences. English and Simplified Chinese are included, with Simplified Chinese as the development language. To start a new instance in English for one session, run

```sh
open -n 'dist/Living Atlas.app' --args -AppleLanguages '(en)'
```

## Start an atlas

1. Press **⌘N** to create an atlas in a folder of your choice, or **⌘O** to open an existing one.
2. Write a question on the empty board or import a PDF or Markdown file. Select a passage and choose **Ask About Selection**. Press **⌘↩** to submit.
3. Stop a streaming answer to keep the text received so far. Retry to create another answer version. Choose **Return to Cited Passage** to reopen the source as it was when you asked.

Use **⌘K** to find a command, card, or group. Drag a card by its title bar and press **⌘Z** to undo a move. Use the overview to navigate a large board, then return to your previous reading position. The board’s Help menu lists gestures and keyboard shortcuts.

## Models and Pupu

Open **Settings → Models and AI** (**⌘,**) to choose a connection. Sign in with a ChatGPT account, enter an API key and model endpoint, or select a signed-in local Codex CLI. The CLI sends model requests to the cloud using that account’s quota. Model credentials are stored in this Mac’s keychain. The built-in Q&A and Pupu prompts currently request answers in Chinese, including when the interface is in English.

Open **Pupu** with **⌘L** to ask about a board or preview changes. You can ask it to export the board as Markdown offline. When you organize materials with a model, review the selected versions and the proposed changes before applying them.

## Reading, review, and sharing

- **Read and annotate.** Highlight passages, add notes, and draw on a PDF page or a saved Markdown layout. Questions preserve the source version and selection. Importing chat history also keeps the original export.
- **Review a board.** Group cards, connect related passages, and add review marks during a presentation. Record a resolution or export the meeting notes.
- **Share a board.** Export a Markdown folder with images, an interactive HTML page, a PNG image set, or a PDF album. Choose All Formats to export them together, optionally as a ZIP archive.
- **Back up an atlas.** Each project folder holds a SQLite database and attachments. Use **Settings → Atlases and Backups** to create a full backup or restore a separate copy with its history.

## Command line and plugins

```sh
./Tools/atlas launch
./Tools/atlas workspace list
```

Manage local client access in **Settings → External Agents and CLI**. You can install the bundled command-line tool and agent skill, disable access, or set permissions for a single atlas. **Settings → Plugins** lets you install plugins or link a development folder.

### Inquiry workflows

Use `atlas --help` for the catalog or `atlas inquiry ask --help` for one command. Without `--project`, these commands use the app's current project. With `--project DIR`, they use the matching open project or run locally with the same permissions. Commands that accept `--apply` preview by default.

```sh
atlas doc create-markdown --project "$project" --title Notes --body notes.md --apply
atlas ask --project "$project" --from "$document_id" --quote "high tide" --question "When?" --answer-body "At noon" --apply
atlas inquiry locate-source --project "$project" --turn "$turn_id"
atlas organize inspect --project "$project"
atlas organize submit --project "$project" --json plan.json --apply
atlas batch rollback --project "$project" --id "$batch_id"
```

Use a unique quote or a half-open range of Unicode code points starting at zero. For Markdown use the rendered `plain_text` from `doc get`. For PDFs select a page starting at 1. Use `--focus` with the running app. Omit `--answer-body` to use the configured model, or select `--provider codex-cli`. A supplied answer records the source and skips the model call.

`chat preview` reads the export locally. After import, `chat project --mode raw` creates linked excerpts. For proposal mode pass an object with an `items` array. Each item has `kind` (excerpt, interpretation or question), `title`, `body` and `sources` copied from the `source` objects in `chat messages`. An excerpt must match its source. For `organize submit`, replace the example placement IDs with IDs from `organize inspect`.

```json
{"title":"Pair","edits":[{"action":"move","target":"A","peer":"B","reason":"Related evidence"}]}
```

`research record-source` stores supplied evidence. `research fetch --apply` uses the configured DeepSeek credentials and fetches the first result for a search. `pupu send` appends immediately. Use `--reply-body` for an offline exchange. In `atlas mcp`, use `tools/list` to inspect argument schemas. Pass `project_dir`, `apply: true`, and the `proposal` object directly when applicable.

## Reading theme

To customize the reading surface, create `~/Library/Application Support/Living Atlas/theme.json` and reopen the app. Omitted fields use the defaults. Remove the file to restore the built-in theme.

```json
{
  "version": 1,
  "colors": { "paper": "#F5F5F3", "ink": "#272727", "selection": "#BBD2E5" },
  "fonts": { "code": "Menlo-Regular" }
}
```

Color keys include `paper`, `inset`, `ink`, `secondaryInk`, `line`, `accent`, and `selection`, using `#RRGGBB`. Use the PostScript name of an installed font for `reading` or `code`.

## Development and verification

The client uses SwiftUI, AppKit, PDFKit, and WebKit. AtlasCore handles persistence through GRDB. AtlasIPC shares AtlasCore’s localization source and ships its own resource bundle for the CLI.

```sh
python3 Tools/校验文案.py
./Tools/运行测试.sh --filter LocalizationTests
./Tools/运行测试.sh
```

The catalog check compares keys, format arguments, and escaped percent signs in both languages against the typed accessors. The packaging script launches the signed app in each language and checks the resources it actually loads.

For native window smoke tests, see `./Tools/living-ui --help`. Test coverage, hardware observations, and remaining verification work are documented in the [coverage report](coverage.md) and [development notes](progress.md) (Simplified Chinese).
