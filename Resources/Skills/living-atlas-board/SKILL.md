---
name: living-atlas-board
description: Turn a design discussion into a Living Atlas board, synchronize later revisions, manage card links, inspect or repair spatial layout, export paginated board albums, or bring meeting questions back into the conversation using the local atlas CLI.
---

# Living Atlas boards

Use the same CLI flow from Codex, Claude Code, or Antigravity. If the client needs an explicit instruction, ask it to read `~/.agents/skills/living-atlas-board/SKILL.md`.

Run `atlas workspace list`, `atlas canvas list` and `atlas board list` to identify the open workspace and any existing board. If the command is outside PATH, try `~/.local/bin/atlas`. `APP_NOT_RUNNING` means the local socket is unavailable. For a known project use the routing options below. For live work use `atlas app launch --wait` when authorized. Respect its global switch and per-图谱 permissions.

Read the active canvas with `atlas board outline [--workspace <path>] [--query <filter>] [--only-open-reviews]`. A query matches region titles, card titles and tags. A region match includes its cards. Add `--only-open-reviews` to keep cards with open reviews and matching regions with their own open reviews. Read `result.sections` in canvas order and use the filtered region, card, and open review counts for summaries. Loose cards have a null `regionId`. This command requires whole-workspace read access.

## CLI & MCP Capability Reference

Use `atlas --help` and `atlas DOMAIN ACTION --help` to check flags. Run `atlas mcp` over stdio and use `tools/list` for exact tool names and schemas. For example, `atlas ui focus --card ID` corresponds to `ui_focus` with `{"card":"ID"}`. Pass arrays for ID lists and JSON objects for proposals.

Without `--project`, commands normally target the running app. With `--project DIR` (MCP `project_dir`), a matching live project uses IPC. Store commands can also run headlessly. Respect `CAPABILITY_DENIED`. Commands offering `--apply` normally preview first. For MCP, explicitly set `apply: false` when previewing a board create or sync. Keep returned batch IDs for `atlas batch rollback --id ID`.

| Goal | Commands and checks |
| --- | --- |
| Project lifecycle | `app status`, `workspace list/create/open/rename/trash`, `package export/verify/import`. For a new project, use `atlas workspace create --project DIR --path DIR`. Import packages into a new directory. |
| Edit the board | `card get/create/edit/move/align/remove`, `region create/edit`, `canvas list/create/switch/rename/duplicate/delete`. Specify `--canvas ID` to target a particular board. |
| Quick notes | `inbox list/add/edit/promote/delete`. Promotion places a card and records the destination on the note. |
| Questions and evidence | `inquiry list/get/ask/retry/select-version/locate-source`, `doc list/get/import-pdf/create-markdown/edit-markdown/annotate/annotations/remove-annotation/export`. Use `atlas ask --question TEXT --from ID --quote TEXT --answer-body TEXT` for a grounded offline answer. PDF pages start at 1. |
| Archive and organize | `chat preview/import/list/messages/project` preserves links to original messages. Use `organize inspect` before `organize submit --json PLAN`. Use `research record-source/fetch` and `pupu list/send` for evidence and discussion. |
| Reports | `atlas board report --kind KIND` writes Markdown directly. Choose `full-markdown`, `action-brief`, `review-summary`, `decision-list`, `unresolved-todos` or `health-todos`. MCP uses `board_report`. |
| Emergent lenses & exports | Read-only headless or live tools: `atlas board summary [--canvas ID] [--format json\|markdown]` (`board_summary` — unified workspace & board dashboard digest covering cards, regions, links, open reviews, cloze coverage, Knowledge Locks due/mastered, and top tags); `atlas board bridges [--semantic] [--limit N]` (`board_bridges` — cross-board semantic bridges, hubs, orphans); `atlas board recall [--due-only] [--canvas ID] [--format json\|markdown\|anki]` (`board_recall` — Knowledge Locks stats, due queue, Markdown study sheet or Anki 2.1+ TSV); `atlas board essay [--canvas ID] [--cards ID1,ID2] [--title TITLE]` (`board_essay` — topologically ordered Markdown trail essay with transitions, `[[WikiLinks]]`, `{{cloze}}`, and APA references); `atlas board table [--canvas ID] [--status S] [--tag T] [--due-only] [--sort title\|status\|region\|links\|reviews\|words] [--descending] [--format json\|markdown\|csv]` (`board_table` — structured Table/Kanban projection in JSON, GFM Markdown, or RFC 4180 CSV); `atlas board citations [--canvas ID] [--workspace-all] [--format json\|apa\|mla\|chicago\|bibtex]` (`board_citations` — deduplicated academic bibliography in JSON, APA, MLA, Chicago, or BibTeX); `atlas board journal [--canvas ID] [--date YYYY-MM-DD] [--format json\|markdown]` (`board_journal` — daily digest of inbox captures & due Knowledge Locks); `atlas board backlinks [--canvas ID] [--card CARD_ID \| --writing DOC_ID \| --title TITLE]` (`board_backlinks` — explicit links, Atlas-wide `[[WikiLink]]` backlinks with excerpts, cross-board presences, and unlinked mentions). |
| Local tools | `config get/set` handles non-secret preferences. `plugin list/install/enable/disable/uninstall/run` manages bundled and local plugins. Run only trusted commands. |
| Sync and share | Start with `sync status` and `sync run --mode check`. Use `sync configure`, `sync run` and `sync resolve --keep local|remote|both` with explicit authorization. Push and pull force a direction. `share start/status/stop` controls LAN access. Treat pairing URLs as secrets and stop after use. |
| Live controls | Run `atlas ui actions --query TEXT` then `atlas ui command --id ID`. For a native button, use `atlas ui controls --window workspace` or `--window presenter` and `atlas ui perform --window workspace --id ID --action press`. Refresh IDs after layout changes. Check the action and scope before triggering it. Editors, web content and system dialogs are excluded. |
| Drawing tools | Use `atlas ui drawing --action pen --preset 1 --width 1.5 --color '#1971C2'` or `--action tool --tool eraser`. Use `atlas ui history --action undo` or `redo` in the current board or lecture. |
| Duplicate selected ink | Use `atlas ui drawing --action select --ids ID1,ID2` then `atlas ui drawing --action duplicate`. Inspect `selected_sketch_ids` for the new copies. |
| Live window | Check `atlas ui state [--launch]` before `ui camera/focus/select/spotlight/open/reader`. Use `ui command --id cmd.presentation` to toggle presentation or `ui tour` and `ui teleprompter` for lectures. Verify the returned workspace, canvas, panel and selection after changes. |

## Build or revise a board

Run `atlas board templates` to list the built-in templates and their IDs. Create a board with `atlas board create --title TITLE --template ID --apply --focus`. Choose one input per create: `--template`, `--markdown`, or `--json`. In MCP, call `list_board_templates` then pass `title` and `template` to `create_board`.

Use `lecture-course` (Online lecture / 网课教案) for a teaching board. The `living-atlas-lecture` skill covers rehearsal, pacing and handouts. Read `atlas board tour get --canvas CANVAS_ID` before editing. Preview a complete route with `atlas board tour set --board BOARD_ID --json lesson.json`, then add `--apply` when authorized. Example input is `{"spotlight":true,"stops":[{"key":"hook"},{"key":"key_model","curtain":true,"speakerNote":"Predict the next step."},{"key":"comparison","aspect16x9":true}]}`. Use `atlas board tour reset --canvas CANVAS_ID --apply` to restore the regional order. MCP exposes `get_board_tour`, `set_board_tour` and `reset_board_tour` with `canvas_id` or `board_id`. Pass `stops` and `spotlight` directly to the set tool. Writes default to preview and affect the whole canvas route.

For an empty board, run `atlas canvas create --title TITLE --focus`. For a populated board, `board create` opens a separate canvas when the active one contains cards or groups. It reuses and names an empty active canvas. Pass `--new-canvas` when the user explicitly asks for a separate page, `--into-current` when they ask to append here, or `--canvas ID` for a named destination. Use one destination flag per create. Sync locates the original canvas from the board ID.

Write each module as a `#` heading. Put parallel mechanics, characters or subsystems under sibling `##` headings. Give each 3–6 independent details as `- [标签] 短标题：一句话说明`. A module with at least two branches and six detail cards uses parallel lanes, up to three per row. Indent bullets for dependent details.

叙事、故事和背景必须保留完整连贯段落。把段落写在小节标题下，保留自然分段。只有并列机制、技能条目和清单对比才拆成列表卡。

Use leading stamps to distinguish decisions: `[核心]`, `[进阶]`, `[知识锁]`, `[联动]`, `[砍项]`, `[风险]` and `[已定稿]`. Stack them as `[核心][联动]`. Lead a review question with `[待定]` or `[TODO]` to make a yellow sticky.

For a core loop, combo or state transition include a concise fenced Mermaid diagram with a first-line `%% title: ...`. For multiple roles, boundaries or numerical alternatives include a Markdown comparison table. Put a bold caption immediately above the table. Use both when the design contains both a flow and a comparison. Diagrams render offline in the app.

Place local reference art with `![图注](/path/to/img.png)`. PNG, JPG, WebP, GIF, HEIC, TIFF and passive SVG are supported. Relative paths resolve beside `--markdown file.md` or from the CLI working directory for stdin. Use angle brackets for paths containing spaces. Missing images are skipped.

Keep unique `<!-- atlas:key=ID -->` comments at the end of headings and bullets that may be renamed. Carry them into later revisions to preserve identity and meeting questions. Existing `<!-- atlas:ID -->` comments work with the same IDs.

````bash
atlas board create --title '潮池能力评审' --markdown - --apply --focus <<'ATLAS'
# 三项能力与去重 <!-- atlas:abilities -->
## 河豚浮风弹 <!-- atlas:puffer -->
- [知识锁] 上浮：鼓气后浮出水面。 <!-- atlas:float -->
- [砍项] 水平冲刺：留给手枪虾。
- [待定][风险] 刺池出口：试玩时确认落点可见。
## 手枪虾破冲光火 <!-- atlas:shrimp -->
- [核心][联动] 滑行：浮出水面后向后出拳。 <!-- atlas:slide -->
- [进阶] 破障：近距离击碎脆壳。
- [已定稿] 边界：出拳只改变水平方向。

```mermaid
%% title: 刺池接力
flowchart LR
  A[河豚上浮] --> B[切换手枪虾] --> C[后拳滑行]
```

**能力边界对比**
| 能力 | 移动方向 | 解锁 |
| --- | --- | --- |
| 河豚 | 垂直 | 水面出口 |
| 手枪虾 | 水平 | 脆壳障碍 |
ATLAS
````

For a revision, pass the full revised plan to `atlas board sync --board BOARD_ID --markdown - --apply --focus`. Keep stable keys and include unchanged sections. Sync keeps manually arranged cards, hand-added images and sticky notes, and unresolved questions. Use `--workspace ID` when targeting a known workspace.

With the user’s agreement, add `--prune-protected` to a full revision to remove obsolete source cards with manual edits. Sync preserves unresolved review targets and their required parents. Use `--relayout all` to repack retained cards together with their group.

To remove a specific group and its cards, run `atlas board delete-region --board BOARD_ID --key REGION_KEY_OR_ID [--workspace ID] [--canvas ID]`. If the command reports unresolved marks, inspect them with `atlas board marks --board BOARD_ID --unresolved`. Add `--force` only when the user agrees to remove those marks with the group. Use the returned `batch_id` for rollback.

Read `result.status` and keep the `canvas_id`, `canvas_title`, `board_id` and `batch_id`. `applied` means the canvas changed. `reviewable` means the proposal is awaiting approval in Living Atlas. `unchanged` means no permitted board changes were needed. If a write needs retrying after a lost response, reuse the same `--request-id` and the same input. `atlas batch diff --id BATCH_ID` inspects a proposal and `atlas batch rollback --id BATCH_ID` reverts an authorized batch when dependencies allow.

## Draw an editable diagram

The example uses a card marked `<!-- atlas:key=core_question -->`, which the `lecture-course` template provides. Replace that key with a marker on your board. Set `CANVAS` to the destination canvas ID. Read the current layer and preview before writing.

```sh
atlas board sketch list --canvas "$CANVAS"
cat > flow.json <<'JSON'
{"elements":[
  {"id":"cache-gate","kind":"diamond","text":"Fresh?","ink":"blue","fillStyle":"hachure","near":{"target":"core_question","placement":"right","gap":84,"width":180,"height":108}},
  {"id":"cache-hit","kind":"rectangle","text":"Read copy","ink":"moss","fillStyle":"solid","near":{"target":"cache-gate","placement":"right","gap":96}},
  {"id":"cache-fetch","kind":"rectangle","text":"Fetch","ink":"terracotta","near":{"target":"cache-gate","placement":"below","gap":96}},
  {"id":"cache-input","kind":"arrow","from":{"target":"atlas:key=core_question","edge":"right"},"to":"cache-gate","text":"Check"},
  {"id":"cache-yes","kind":"arrow","from":"cache-gate","to":"cache-hit","text":"Yes","ink":"green"},
  {"id":"cache-no","kind":"arrow","from":"cache-gate","to":"cache-fetch","text":"No","strokeStyle":"dashed"}
]}
JSON
atlas board sketch draw --canvas "$CANVAS" --json flow.json
```

For an authorized write, repeat the draw command with `--apply`. Stable IDs update the same elements. Send complete definitions in dependency order. Anchors resolve to coordinates at draw time. After moving a card, rerun the diagram and inspect `atlas canvas snapshot`. Save the board `batch_id` for `atlas batch rollback --id BATCH_ID`. Use `--layer scratchpad` on draw and list for temporary lecture ink. Scratchpad writes create no board batch.

Use `near` with `above`, `below`, `left` or `right`. Anchors can be placement IDs, region IDs, stable keys or earlier sketch IDs. For fixed geometry use `x`, `y`, `width` and `height`. A `line` or `arrow` with three or more `points` has draggable waypoints. `freehand` accepts optional pressure `p` from 0 to 1. `strokeStyle` accepts `solid`, `dashed` or `dotted`.

```sh
atlas board sketch import-excalidraw --canvas "$CANVAS" --file lesson.excalidraw --offset-x 80 --offset-y 40
atlas board sketch remove --canvas "$CANVAS" --ids cache-input,cache-yes,cache-no
atlas board sketch clear --canvas "$CANVAS" --layer scratchpad
```

These commands preview by default. Confirm the scope before adding `--apply`. `--board` selects the containing canvas and narrows card and region lookup. Clear and `draw --clear` affect the **entire selected layer**. The importer binds `containerId` text, maps colors to the local palette and reports skipped unsupported items. Use `-` for stdin.

MCP supports `list_board_sketches`, `draw_board_sketch`, `import_excalidraw_sketch` and `clear_board_sketches`. Use `canvas_id` or `board_id`. Pass the same `elements` array to draw. Import takes a parsed `document` object and optional `offset_x` and `offset_y`. Set `apply` to true only for authorized writes.

## Manage card links

Use placement IDs from the active canvas. Run `atlas board link list` for all links or add `--card CARD_ID` for links in both directions. Each result includes the link ID, both card IDs and titles, the relation and localized label, and the note.

```bash
atlas board link add --from CARD_ID --to CARD_ID --relation depends_on
atlas board link remove --id LINK_ID
```

These commands preview by default. Add `--apply` for an authorized change. Omit `--relation` for `related_to`, or run `atlas board link add --help` for supported types. An existing equivalent link returns `unchanged` with its ID. Use `atlas batch rollback --id BATCH_ID` with the returned `batch_id` to reverse an applied change.

MCP uses `list_card_links` with optional `card_id`, `connect_cards` with `from_card_id`, `to_card_id`, optional `relation` and `note`, and `disconnect_card_link` with `link_id`. Use `apply: true` to commit and reuse `request_id` when retrying a write.

## Inspect changes since a sync

Keep the last applied `batch_id` as a checkpoint. Use `atlas board diff --batch BATCH_ID` to inspect that batch, including one that was rolled back. Run `atlas board diff --since BATCH_ID --board BOARD_ID` for the net changes after the checkpoint. Omit `--board` to compare the active canvas. The result contains `summaryCounts`, card and group changes, connection changes, and line counts with a short text preview. The MCP tool `diff_board_changes` accepts either `batch_id` or `since_batch_id`, with optional `board_id` in the second form. These reads require workspace-wide history access.

## Check the layout

Run `atlas board doctor` to inspect the active board, or `atlas board doctor --board BOARD_ID` to inspect a saved canvas or imported board by ID. MCP exposes the same report through `diagnose_board_health` with optional `board_id`. This read requires workspace-wide access and returns status counts, pending and risk cards, open marks, text stickers, and structural findings without changing the board.

After every applied sync, inspect `result.regions` and `result.layout_warnings`. Each group has a stable key, region ID, world-coordinate bounds in points, and a `pinned` flag. A healthy board returns `[]`. A warning object lists pairs with overlapping bounds or insufficient spacing, full-width or full-height gaps, reading-order inversions, and `out_of_bounds_cards` (any child card whose frame escaped its parent region or whose `parent_region_id` drifted). A spacing-only pair has zero intersection area.

1. Use `atlas board sync --board ID --markdown plan.md --relayout auto --apply` for revisions. Auto packs groups in heading order around manually positioned groups and snaps any escaped unpinned child cards back into their parent lanes. Use `--relayout keep` to preserve positions where space allows. Use `--relayout all` when asked to reset the arrangement, reflow all cards inside modules, and clear group pins.
2. On warnings (including `out_of_bounds_cards`), run `atlas board layout --board ID --mode auto` (or `--mode all` for a full reset) and check the returned warnings again. Use `atlas board list --id ID` to inspect the current geometry later. If fixed groups conflict or impose a gap or inversion, identify their keys. Use `atlas board move --board ID --key KEY --x X --y Y` for an agreed position. A move pins the group and translates its cards together. Layout and move return a rollback batch ID when they change the board.
3. Before handoff, inspect an exported PNG. Omit `--canvas` to use the active canvas. Use one of `--region` or `--card` for a local snapshot at 1600 px wide by default. A full board defaults to 3200 px. Set `WORKSPACE` to the authorized workspace directory and pass an output path inside it.

   ```bash
   atlas canvas snapshot --canvas CANVAS_ID --output "$WORKSPACE/board.png"
   atlas canvas snapshot --region '潮池能力' --output "$WORKSPACE/region.png"
   atlas canvas snapshot --card room_02 --output "$WORKSPACE/card.png"
   ```

   Region queries match ID, then exact or partial title. Card queries match placement ID, then an exact Widget `room` or `key`, then exact or partial title. Prefer IDs when titles repeat. Report any remaining layout conflicts with the snapshot.

## Work with interactive cards

1. Run `atlas widget spec` for the authoritative JSON contract and examples for the `atlas-widget-v1` WebKit bridge. Run `atlas widget doctor --plugin PLUGIN_ID` to inspect the installed manifest, entry, asset references and inline or sidebar configuration. Use `--plugins-dir PATH` for a separate registry. Both commands work offline with the app closed. Read the doctor's `checks` and fix failures before opening the widget.
2. Add an `atlas-widget` fenced block to the card's Markdown. Set `plugin` to the installed ID and use one `key: value` field per line. Extra fields such as `room`, `key` and `mode` become string params. For a manifest that enables `allowFileBridge`, `file` can bind a local file, with relative paths based on the workspace.
3. Use `atlas widget open --card QUERY [--mode play|edit] [--workspace ID] [--canvas ID]` to open the enabled widget on a card. Query by card ID, `room`, `key` or title. Set `widget.inline.supported` in the manifest to offer play in place on the card, including during presentation. Set optional `minWidth` and `minHeight` to positive dimensions.
4. Set `widget.sidebar.supported` to expose a workbench. Use `atlas widget open --plugin PLUGIN_ID --presentation workspace` for automatic binding or `--card QUERY --presentation workspace` for a particular card. In `presentation: "workspace"`, an empty `cardId` and absent `file` indicate the plugin should load its default project. Handle `contextChanged` to refresh params, marks and host theme without resetting the editor.

Register `window.LivingAtlasWidget.onMessage` before sending `ready` through `window.LivingAtlasWidget.send`. Set `protocol: "atlas-widget-v1"` on every message. Read `init` for `presentation`, `theme`, `hostTheme`, `params`, optional `file` and `marks`. Marks can carry a plugin-defined `anchor`. Handle a host `focusTarget` after `init` by navigating to its `match`.

- Send `save` with optional file `content`, `params`, `thumbnailDataUrl`, `thumbnailsByKey` or `thumbnailsByRoom`. Check `saved.ok` before reporting success. Keyed thumbnails update cards bound to the same file.
- Send `createMark` with `kind`, `text` and an `anchor` such as `{ "room": "room_02", "x": 120, "y": 64 }`. The host returns `markCreated` with the persisted mark on success and normalizes numeric anchor values to strings. Send `resolveMark` with `markId` and optional `resolution`, then check `markResolved.ok`.
- Send `focusTarget` with matching card params or `roomChanged` with a room ID to highlight a linked card on the board. Use `notify` for a short stage message.

## Share a board

Run `atlas board export --canvas CANVAS_ID --format atlas --output FOLDER` for a 2× PNG album. Choose `pdf` for the same pages in a review booklet, `html` for a searchable offline board, or `markdown` (with `.md` extension) for a lossless LLM/coding-agent engineering spec (YAML frontmatter, explicit `[砍项]` anti-scope guard, raw Mermaid code blocks, Markdown tables, relative `_assets/` images, review pins, and cross-card edges). Supply a new output path inside the authorized workspace directory, including the matching extension for PDF, HTML, or Markdown. Omitting `--canvas` exports the active board. Read the returned path and counts.

For a single Obsidian note, run `atlas board export-card-obsidian [--workspace <path>] --id <card-id> [--no-reviews]` with whole-workspace read access. Use a card placement ID from the outline. Read `result.id` and `result.markdown`.

For an Obsidian vault, run `atlas board export-obsidian --output FOLDER`. Choose a new or empty directory outside the atlas. The default `--scope workspace` includes all boards. Use `--scope current` for the active canvas, `--no-cards` to keep card text in board notes only, and `--no-reviews` to omit open review comments. Use `--workspace PATH` to select the authorized atlas explicitly. Read `result.output` for the destination. The result also reports board, individual card note, and asset counts.

## Review a meeting

Run `atlas board marks --board BOARD_ID --unresolved` and follow `next_offset` when present. The response also includes `sketch_annotations` for freehand canvas text stickers (`T` tool) mapped to their overlapping or nearest card and coordinates (also emitted under `## 画板手绘文字标注（Sketches）` in `atlas board export --format markdown`). Use the target title, excerpt and note to discuss each issue. Sync the revised plan after the user agrees. Only resolve a specific mark when the user has agreed its issue is addressed.

```bash
atlas board mark-resolve --id MARK_ID --resolution '首回合先展示潮汐预报，再开放航向选择。'
```

Run `atlas --help` for structured JSON input, grant behavior, and other command options.
