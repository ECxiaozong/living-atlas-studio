---
name: living-atlas-board
description: Turn a design discussion into a Living Atlas board, synchronize later revisions, inspect or repair spatial layout, export paginated board albums, or bring meeting questions back into the conversation using the local atlas CLI.
---

# Living Atlas boards

Use the same CLI flow from Codex, Claude Code, or Antigravity. If the client needs an explicit instruction, ask it to read `~/.agents/skills/living-atlas-board/SKILL.md`.

Run `atlas workspace list`, `atlas canvas list` and `atlas board list` to identify the open workspace and any existing board. If the command is outside PATH, try `~/.local/bin/atlas`. `APP_NOT_RUNNING` means the local socket is unavailable. Ask the user to open the intended 图谱 and check 设置 → 外部 Agent 与 CLI. Respect its global switch and per-图谱 permissions.

## Build or revise a board

For an empty board, run `atlas canvas create --title TITLE --focus`. For a populated board, `board create` opens a separate canvas when the active one contains cards or groups. It reuses and names an empty active canvas. Pass `--new-canvas` when the user explicitly asks for a separate page, `--into-current` when they ask to append here, or `--canvas ID` for a named destination. Use one destination flag per create. Sync locates the original canvas from the board ID.

Write each module as a `#` heading. Put parallel mechanics, characters or subsystems under sibling `##` headings. Give each 3–6 independent details as `- [标签] 短标题：一句话说明`. A module with at least two branches and six detail cards uses parallel lanes, up to three per row. Indent bullets for dependent details.

叙事、故事和背景必须保留完整连贯段落。把段落写在小节标题下，保留自然分段。只有并列机制、技能条目和清单对比才拆成列表卡。

Use leading stamps to distinguish decisions: `[核心]`, `[进阶]`, `[知识锁]`, `[联动]`, `[砍项]`, `[风险]` and `[已定稿]`. Stack them as `[核心][联动]`. Lead a review question with `[待定]` or `[TODO]` to make a yellow sticky.

For a core loop, combo or state transition include a concise fenced Mermaid diagram with a first-line `%% title: ...`. For multiple roles, boundaries or numerical alternatives include a Markdown comparison table. Put a bold caption immediately above the table. Use both when the design contains both a flow and a comparison. Diagrams render offline in the app.

Place local reference art with `![图注](/path/to/img.png)`. PNG, JPG, WebP, GIF, HEIC, TIFF and passive SVG are supported. Relative paths resolve beside `--markdown file.md` or from the CLI working directory for stdin. Use angle brackets for paths containing spaces. Missing images are skipped.

Keep unique `<!-- atlas:key -->` comments at the end of headings and bullets that may be renamed. Carry them into later revisions to preserve identity and meeting questions.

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

Read `result.status` and keep the `canvas_id`, `canvas_title`, `board_id` and `batch_id`. `applied` means the canvas changed. `reviewable` means the proposal is awaiting approval in Living Atlas. `unchanged` means no permitted board changes were needed. If a write needs retrying after a lost response, reuse the same `--request-id` and the same input. `atlas batch diff --id BATCH_ID` inspects a proposal and `atlas batch rollback --id BATCH_ID` reverts an authorized batch when dependencies allow.

## Check the layout

After every applied sync, inspect `result.regions` and `result.layout_warnings`. Each group has a stable key, region ID, world-coordinate bounds in points, and a `pinned` flag. A healthy board returns `[]`. A warning object lists pairs with overlapping bounds or insufficient spacing, full-width or full-height gaps, reading-order inversions, and `out_of_bounds_cards` (any child card whose frame escaped its parent region or whose `parent_region_id` drifted). A spacing-only pair has zero intersection area.

1. Use `atlas board sync --board ID --markdown plan.md --relayout auto --apply` for revisions. Auto packs groups in heading order around manually positioned groups and snaps any escaped unpinned child cards back into their parent lanes. Use `--relayout keep` to preserve positions where space allows. Use `--relayout all` when asked to reset the arrangement, reflow all cards inside modules, and clear group pins.
2. On warnings (including `out_of_bounds_cards`), run `atlas board layout --board ID --mode auto` (or `--mode all` for a full reset) and check the returned warnings again. Use `atlas board list --id ID` to inspect the current geometry later. If fixed groups conflict or impose a gap or inversion, identify their keys. Use `atlas board move --board ID --key KEY --x X --y Y` for an agreed position. A move pins the group and translates its cards together. Layout and move return a rollback batch ID when they change the board.
3. Before handoff, use `atlas canvas snapshot --canvas CANVAS_ID --output board.png --width 3200` to inspect the rendered board. Omitting `--canvas` selects the active canvas. Report any remaining conflicts with the snapshot.

## Share a board

Run `atlas board export --canvas CANVAS_ID --format atlas --output FOLDER` for a 2× PNG album. Choose `pdf` for the same pages in a review booklet, `html` for a searchable offline board, or `markdown` (with `.md` extension) for a lossless LLM/coding-agent engineering spec (YAML frontmatter, explicit `[砍项]` anti-scope guard, raw Mermaid code blocks, Markdown tables, relative `_assets/` images, review pins, and cross-card edges). Supply a new output path, including the matching extension for PDF, HTML, or Markdown. Omitting `--canvas` exports the active board. Read the returned path and counts.

## Review a meeting

Run `atlas board marks --board BOARD_ID --unresolved` and follow `next_offset` when present. Use the target title, excerpt and note to discuss each issue. Sync the revised plan after the user agrees. Only resolve a specific mark when the user has agreed its issue is addressed.

```bash
atlas board mark-resolve --id MARK_ID --resolution '首回合先展示潮汐预报，再开放航向选择。'
```

Run `atlas --help` for structured JSON input, grant behavior, and other command options.
