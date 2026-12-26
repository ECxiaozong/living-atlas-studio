---
name: living-atlas-lecture
description: Prepare, rehearse, and deliver math/STEM online classes in Living Atlas (在 Living 上备课、铺卷、写提词器讲稿与深度解析、画教学图、导出学生讲义). Use whenever the user asks to prepare a worksheet, exam folder, or problem set in Living Atlas, teach in forward or reverse order, or update live teleprompter notes. Also supports conceptual overview maps.
---

# Living Atlas lecture preparation

## Start with a borderless blackboard sheet

For STEM, problem solving and one-on-one tutoring, use a vertical sheet. For humanities, architecture or a conceptual overview, see **Build an overview map** below. Check the intended project and canvas first. Use the local `atlas` CLI or `atlas mcp`. Run preparation with `--project DIR` or MCP `project_dir` when the app is closed. On `CAPABILITY_DENIED`, preserve drafts and report the missing grant.

Start a fresh canvas for a new problem set. The layout starts at the origin and sets the tour, so applying it twice can overlap existing work. Save the returned canvas ID in `CANVAS`.

```sh
atlas canvas create --title "Derivatives · 1" --mode blackboard --focus --project "$PROJECT"
# To convert an existing tab instead
atlas canvas mode --id "$CANVAS" --mode blackboard --project "$PROJECT"
```

Prepare `problems.json` in the exact teaching order requested by the user (e.g., reverse order when asked "从后往前讲"). Use one tightly cropped screenshot per problem and at least 2400 pt of blank calculation space (default 2600). Use absolute image paths. Supply verified `problemText` for search when available; otherwise the app runs local OCR. Preserve the problem’s notation and verify every intermediate calculation. Deliver directly into Living Atlas teleprompter `speakerNote`—do not generate extra offline teacher documents unless asked, and never alter the user’s teleprompter opacity, width, or window layout during prep.

Keep `title` student-facing (problem number and concise topic). Put pacing cues such as `有余时只讲思路` only in `speakerNote`.

### Teaching philosophy & quality bar (fixed quality floor, open pedagogical design)

You are a master mathematics teacher with deep mathematical insight, pedagogical creativity, and crystal-clear exposition. Assume the teacher has **not** worked through the problem beforehand, has little prep time, and needs to truly understand the problem on the very first read well enough to derive it live on the blackboard for a student.

**Fix the delivery contract and quality floor; leave pedagogical design open.**
- Treat **every problem** as an independent, self-contained teaching task. Never compress depth, cut corners, or let quality drift on later problems because a worksheet has 20+ questions (batch work if needed to avoid context pressure).
- Freely choose the exposition order, teaching angle, intuition, and depth that best illuminate *this specific problem*. Never force every problem into an identical rigid template or chapter count, never cap explanation length to fit the teleprompter, and never pad with mechanical stock phrasing or artificial alternative solutions. If a cleaner, more intuitive, or more teachable approach exists than the standard answer, prefer or highlight it.
- **Make the non-obvious obvious**: explain *why* a substitution, auxiliary function, case split, or proof strategy comes to mind from clues in the statement. For abstract definitions, proofs, or tricky recurrences, lower the barrier with plain-language restatements, small concrete numbers, counterexamples, or special-to-general transitions.
- **Show complete, gap-free derivations**: keep key algebraic/calculus steps explicit; never hide difficult steps behind "显然", "易得", "容易得到", or "化简可得". Verify domains, boundary cases, equivalence, sufficiency/necessity, and special cases. When a formal derivation stays abstract, pair it with a concrete or geometric intuition.
- **Draw when the picture explains a step.** Place a structured ```` ```atlas-diagram ```` block beside the reasoning it supports. Look proactively for zeroes and intersections, derivative signs, tangents and extrema, piecewise branches and open or closed endpoints, analytic geometry constructions, shaded regions and 2D projections with hidden edges. Try a number line or relation sketch for an abstract definition. Use a sign table or aligned equations when clearer. Skip decorative figures and diagrams that only repeat the text.
- **Check the hardest transition in each solution.** Cover the next line and try deriving it from the previous one. If that requires two moves, a sign choice or an unstated identity, expose the missing move. For instance, when differentiating a quotient, show the substituted numerator before factoring if a factor or cancellation controls the next argument. Distinguish roots on a parameter axis from points on the original graph.
- **Choose the easiest proof to teach.** Before adding auxiliary points, look for an existing segment, symmetry or midpoint that gives the same direction or length. Try removing each extra construction. Prefer the shortest argument that still explains how to discover it and proves all conditions. Keep a longer route only when it clarifies something essential.
- **Review the hard parts again after drafting the figures.** Ask which relation a student would have to hold in their head. If the proof relies on a changing subset, a recursive move, an invariant, or a comparison between curves, illustrate that specific transition near the relevant step. A small labelled configuration, a before/after sketch, or a table exposing the mechanism can help even in a non-geometry problem. A graph of an earlier easy part does not explain a later hard part. If no useful drawing fits, work through concrete values and explain how the general argument follows. Verify that point labels, scale, endpoints and any sample cases agree with the text.
- Read [the math diagram reference](references/math-diagram.md) on demand for exact fields, expression syntax, limits, progressive steps and seven minimal examples.
- **Before committing any `speakerNote` with diagrams**, run `atlas blackboard validate-diagram --markdown note.md` or MCP `validate_blackboard_diagram` with the decoded note as `markdown`. Check the fence count, review warnings and require `valid: true`. Fix and recheck every error before applying a layout or tour update. If a figure cannot be expressed reliably, replace it with a table, formula or construction cue.

### Dual-page generation workflow (「讲授」cockpit + 「解析」textbook)

Always write each `speakerNote` **solution-first**, then distill the live-teaching cockpit—never write a short outline first and mechanically expand it:
1. **Solve & explain fully first** (placed after a standalone `**【答案解析】**` line): write a complete, self-contained mathematical explanation with clear `##` / `###` section headings (so the teleprompter’s sub-question navigation bar picks them up), standalone centered `$$...$$` display math (broken across lines cleanly for narrow panels), sign tables, and embedded ```` ```atlas-diagram ```` blocks where helpful. Do **not** put `- [ ]` checkboxes inside `**【答案解析】**` or「讲授」steps—checkboxes visually clutter live reading.
2. **Distill the concise「讲授」cockpit (above `**【答案解析】**`)**: surface only what the teacher needs at a glance while writing—opening cue, clean numbered or bulleted board steps (`1. ...` or `- ...`, never `- [ ]` checkboxes), core formulas/answer, and common student traps.
3. **Silent internal check before committing**: verify mathematical correctness, zero unexplained leaps, first-read clarity for a teacher who hasn’t pre-solved it, visual/table opportunities, LaTeX cleanliness, and exact completeness of problem numbers, sub-questions, and requested teaching order (do not print the checklist into the notes).

For multi-part problems or multiple methods, link each「讲授」step to its corresponding「解析」heading by default. Follow the mathematical meaning even when the two pages teach in different orders.
Append the same stable anchor to both lines, e.g. `1. 化成平方 <!-- sec:q3-step2 -->` and `### 化成平方 <!-- sec:q3-step2 -->`.
Use a unique ID per destination for deterministic navigation. The app hides anchors on both pages.
Before applying, verify that every linked step resolves to exactly one heading in that problem and stays in the intended method. Simple problems need no anchors.

Minimal JSON schema example (shape only—adapt structure and depth freely to each problem):

```json
{
  "problems": [
    {
      "title": "B8 第 20 题 · 导数",
      "image": "/abs/path/q20.png",
      "problemText": "Verified statement text for search...",
      "workspaceHeight": 2800,
      "axes": {"size": 320},
      "speakerNote": "<concise live-teaching cockpit>\n\n**【答案解析】**\n\n## 第一问\n<complete, self-contained explanation with $$...$$, sign tables, and optional ```atlas-diagram``` blocks>"
    }
  ]
}
```

If `tags` is omitted, the preview suggests Chinese math topics from the title and supplied problem text. Background recognition can add topics after import. Supply an array of tag names to override them or an empty array to disable them. Teacher notes and answers are excluded from topic matching.

Preview, check the order and spacing, then apply the authorized layout once. Keep its `batch_id` for rollback. The command makes bare 1× images, clean guides with `roughness: 0` and a tour in problem order. MCP `layout_blackboard_problems` accepts the same `problems` array plus `canvas_id` and `apply`.

```sh
atlas blackboard layout-problems --json problems.json --canvas "$CANVAS" --project "$PROJECT"
atlas blackboard layout-problems --json problems.json --canvas "$CANVAS" --project "$PROJECT" --apply
atlas board tour get --canvas "$CANVAS" --project "$PROJECT"
```

Use a title such as `B8 第 20 题 · 导数` so the question catalog displays the printed number even when a lesson runs in reverse order. Tour positions and `--stop` arguments still use route order. Check `question_numbers` in `atlas ui state`.

A successful apply returns `batch_id` and `ocr`. A queued batch has already been written. Never reapply it to wait for OCR. Use the same `--request-id` when retrying the same import after a transport error. Preview never runs OCR. Images with supplied `problemText` skip recognition. The app drains pending batches on project open. When working entirely offline, call `ocr-next` once per pending image until `remaining` is zero. Check `failed` and `skipped` before relying on text search.

```sh
atlas blackboard ocr-status --batch "$BATCH" --project "$PROJECT"
atlas blackboard ocr-next --batch "$BATCH" --project "$PROJECT"
```

For individual additions use ⌘V, `atlas blackboard place-image --image PATH --x 0 --y Y`, or `atlas card create --title Formula --presentation blackboard_text --font-size 32 --ink '#1971C2' --body '$y=mx+b$'`. Add `--canvas "$CANVAS"`, `--project "$PROJECT"` and `--apply` as appropriate. Text sizes are 18, 24, 32 and 42. Use `atlas board sketch draw` for extra geometry with `"roughness":0`.

Group companion images and blackboard text with `--problem STOP_OR_PLACEMENT_ID` and `--role reference|diagram|supplement|example`. Use `--role problem` for a new question. MCP equivalents are `place_blackboard_image` and `create_card` with `role` and `problem`.

## Teach and export a problem set

Open the active sheet and check `atlas ui state`. Zoom is unlocked by default. Scroll to pan. Use `atlas ui camera --lock-zoom true` only when a fixed scale is requested. Use ⌘1 or the 100% control to restore scale. In class, 1–4 select saved pens. ⌥1–⌥5 also work, with the highlighter in slot 5. C switches between the last two pens. Click the active pen to customize it, use the three dots for width presets, or adjust with [ and ]. Shift-drag draws a straight line. Hold E to erase and release to resume drawing. Hold Option and retrace an accidental erasure before lifting to restore strokes. Tab collapses or restores the teleprompter. Jump from the bottom question catalog and press ⌘[ to return to the previous question and camera position.

Start the tour and open ⌥⌘T. Keep the existing backdrop and window dimensions unless explicitly asked to change them. Open Teaching tools for the timer, text size, pen controls and observation field. Check off each step, use compact peek while writing, and record misconceptions in the teacher-only note field. Share only the main window and verify the audience preview. Full-display or whole-app recording can expose teacher notes, even when the capture preference is locked. The journal stays on the teacher’s device. Worked solutions remain part of the project.

```sh
atlas blackboard lesson-summary --canvas "$CANVAS" --project "$PROJECT"
atlas blackboard export-handout --mode classroom_notes --order taught --canvas "$CANVAS" --output "$PROJECT/work.pdf" --project "$PROJECT"
atlas blackboard export-handout --mode complete_handout --canvas "$CANVAS" --output "$PROJECT/work.html" --project "$PROJECT"
```

Export before clearing any scratchpad work. Read taught problems, local dates and page ranges via `get_blackboard_lesson_summary`. Select a lesson with `--session ID`. Use `classroom_notes` for taught questions, `complete_handout` for all, or `pure_ink` for board work. Omitting the mode retains legacy cropping. References require `--include-references true`. Ink is included by default. Pure ink omits diagrams unless explicitly enabled. Other modes include diagrams by default. Multi-page solutions share one PDF bookmark. The export trims unused paper and omits presenter notes, private observations and hidden answer summaries. Check the page count, legibility and last line of each solution. Use a fresh output filename. MCP uses `export_blackboard_handout`. General tour HTML can contain speaker notes.

### Student PDF review

For a post-class request, start with classroom notes in teaching order. Read the lesson summary and page map. Check rendered pages against the board, including the first and last line of each long calculation, chart annotations, and whether a diagram or a stray tap was the only evidence of teaching a question. Use the actual session times when available. On older sheets, ink order is an estimate. Do not claim an exact duration from it.

If the student copy needs explanation to make sense, add short, verified bridges when composing the requested PDF. Explain the missing reason for a substitution, a sign change, or a rejected root, keeping original handwriting and the problem visible. Separate additions from classroom ink. Never paste private speaker notes, pacing cues or unverified guesses into the student copy. If repaginated, check the final bookmarks and use the final student PDF's page numbers in the class summary. Keep the original board intact.

## Rehearse with the live window

Confirm the workspace and canvas in `atlas ui state`. Add `--launch` to start the app when requested. For a prepared problem sheet, use the generated route. For a custom overview, set the route with `atlas board tour set`. Live controls execute immediately.

```sh
atlas ui tour --action start
atlas ui teleprompter --action open
atlas ui teleprompter --action timer-start
atlas ui tour --action reveal
atlas ui tour --action next
atlas ui tour --action tool --tool laser
atlas ui state
atlas ui teleprompter --action timer-pause
atlas ui teleprompter --action close
atlas ui tour --action stop
```

Select temporary ink with `atlas ui drawing --action select --ids ID1,ID2`. Use `atlas ui drawing --action duplicate` for one independent copy of the group. This preserves the clipboard. To transfer strokes between stops, `--action copy` replaces the system clipboard and `--action paste` inserts the copied ink near the pointer. Inspect `selected_sketch_ids` after inserting. One `atlas ui history --action undo` removes the group.

While the panel is open, use the following controls as needed. Opacity affects only the backdrop (0.35 to 1, default 0.62). Step numbers start at 1 within the current stop. Only mark steps or record observations the teacher requested. Keep private journal results out of student handouts.

```sh
atlas ui teleprompter --action opacity --opacity 0.55
atlas ui teleprompter --action tools --enabled true
atlas ui teleprompter --action compact --enabled false
atlas ui teleprompter --action auto-dim --enabled true
atlas ui teleprompter --action font-size --size 20
atlas ui teleprompter --action check --step 1 --enabled true
atlas ui teleprompter --action reset-progress
atlas ui journal --action add --text "$OBSERVATION"
atlas ui journal --action list --stop 1
atlas ui journal --action search --query "$TOPIC"
```

Use `previous`, `jump --stop ID_OR_POSITION` (positions start at 1), or `spotlight --enabled true` with `ui tour --action`. Check the curtain and stop title in `ui state`. Save or clear scratchpad ink only when requested using `save-scratchpad` or `clear-scratchpad`. For temporary ink, use the tour actions `undo-scratchpad` and `redo-scratchpad`. The `pen` action takes `--preset 1` (1–5) and optional `--color "#6633CC" --width 2.5 --opacity 0.85 --thinning 0.6`. Changes persist for the selected pen. Omit thinning for the highlighter. The teleprompter also supports `font-up`, `font-down`, `timer-reset` and `capture-shield --shield true`. The shield preference cannot be disabled. It does not guarantee protection against capture. Verify the shared window in the audience preview. MCP tools are `ui_state`, `ui_tour` and `ui_teleprompter`, with the same action values.

## Build an overview map

Identify the audience, duration, prior knowledge and one observable outcome from the brief. Keep source citations with claims. Flag unresolved facts. Design a prediction before showing an explanation.

For a 15-minute lesson, try 2 minutes for a hook and vote, 5 for the mechanism, 4 for a worked example, 2 for a counterexample and 2 for a check and Q&A. Scale the plan and leave room for answers. Use one question per card, a short heading and at most a few lines at speaking distance. Move explanations into notes. Split any step that requires scrolling to see both question and answer.

Use `atlas board templates` and `atlas board create --title "Cache behavior" --template lecture-course --new-canvas --apply --focus` for a ready-to-rehearse example when creation is authorized. For a specific subject, write a UTF-8 Markdown file instead. Keep the following marker names stable so later syncs can match the same ideas. A top-level heading makes a region. Use bullets for cards and bold captions immediately before the Mermaid fence and comparison table. The caption carries the key, so omit Mermaid title directives here.

````markdown
# Predict the second load <!-- atlas:key=hook -->
- Which request will finish first? Vote before we measure. <!-- atlas:key=core_question -->
# Trace the decision <!-- atlas:key=mechanisms -->
**Lookup flow** <!-- atlas:key=key_model -->
```mermaid
flowchart LR
  A[Request] --> B[Lookup]
  B --> C[Use fresh copy]
  B --> D[Fetch missing copy]
```
**Two paths** <!-- atlas:key=comparison -->
| Case | Source | Cost |
| --- | --- | --- |
| Fresh hit | Disk | Read |
| Miss | Server | Fetch and store |
# Try two requests within one minute <!-- atlas:key=worked_example -->
- What if the server changed the image while the copy was fresh? <!-- atlas:key=pitfalls -->
# Explain the tradeoff in one sentence <!-- atlas:key=wrap_up -->
- [Pending] What would you measure to choose a lifetime? <!-- atlas:key=qa_prompt -->
````

Keep parallel mechanism lanes comparable. Give each lane the same sequence of input, decision and outcome. Use a short offline `flowchart LR` and a comparison table with concrete values or outcomes. Avoid remote renderers.

Create with `atlas board create --title "Lesson" --markdown lesson.md --apply --focus` or revise the source with `atlas board sync --board "$BOARD" --markdown lesson.md --apply`. Retain `result.canvas_id` as `CANVAS`, `result.board_id` as `BOARD`, and the batch ID for review. A `reviewable` result still needs approval. Inspect `atlas board list --id "$BOARD"` and preserve manual edits. Reuse the same request ID and payload on retries after a lost acknowledgment.

## Write and rehearse the route

Read `atlas board tour get --canvas "$CANVAS"` first. Save existing `result.route` for reference. Set replaces the entire canvas route even when `--board` narrows the target search. Preserve unrelated stops when editing a shared canvas. Convert saved `targetKind` values into `region`, `card` or `viewport` inputs. Prefer keys from the Markdown for future edits.

Use conversational notes in the teacher’s language. Give a prompt, wait cue, likely answer and bridge to the next step. Put the question before the covered answer. For example, save this as `tour.json`.

```json
{
  "spotlight": true,
  "stops": [
    {"key":"hook","title":"First prediction","speakerNote":"Vote in chat. Which load finishes first? Give it ten seconds."},
    {"key":"core_question","speakerNote":"What would make you change your vote?"},
    {"region":"mechanisms","aspect16x9":true,"curtain":true,"title":"Two paths","speakerNote":"Name the decision first. Press U after a prediction."},
    {"card":"key_model","speakerNote":"Trace a miss with the pen. Now follow a hit."},
    {"key":"comparison","aspect16x9":true,"speakerNote":"Read across the two rows. Which cost disappeared?"},
    {"key":"worked_example","speakerNote":"Run the same request twice within a minute."},
    {"key":"pitfalls","curtain":true,"title":"One complication","speaker_note":"Ask what changed on the server, then reveal."},
    {"key":"wrap_up","speakerNote":"Give me the tradeoff in one sentence."},
    {"key":"qa_prompt","speakerNote":"What would you measure next? Take two questions."}
  ]
}
```

Choose one selector per stop. `key` matches a marked region or card. `region` and `card` accept an ID, key or exact title. Use the placement ID for duplicate card titles. `aspect16x9` freezes a padded camera frame around the resolved target. Recompute after layout changes. An explicit `"viewport":{"x":80,"y":100,"width":1280,"height":720}` uses world coordinates. Check adjacent frames for early spoilers. A curtain covers the current target during playback and resets on restart.

```sh
atlas board tour set --canvas "$CANVAS" --board "$BOARD" --json tour.json
atlas board tour set --canvas "$CANVAS" --board "$BOARD" --json tour.json --apply --focus
atlas board tour get --canvas "$CANVAS" --format markdown
atlas board doctor --board "$BOARD" --format markdown
atlas canvas snapshot --canvas "$CANVAS" --output "$WORKSPACE/lesson.png"
```

Run the apply line only after verifying the preview and write authorization. `--json -` accepts stdin. To restore automatic regional order, preview `atlas board tour reset --canvas "$CANVAS"` and add `--apply` for an authorized reset. MCP equivalents are `get_board_tour`, `set_board_tour` and `reset_board_tour`. Supply `canvas_id` and optionally `board_id`. Pass `stops` and `spotlight` directly as arguments. Set and reset default to preview. Use `apply: true` to commit and optional `focus: true` on set. Use `diagnose_board_health` and `snapshot_canvas` for checks.

Set `WORKSPACE` to the authorized project directory and choose fresh output paths. Inspect the PNG at laptop size. Check clipping, unreadable tables, overlaps, empty groups and stale targets. Zoom into individual sections with `--region` or `--card` and repeat after fixes.

## Draw the decision before rehearsal

For the cache lesson, place a decision beside the prediction card. Keep the arrows short and use the pen during the reveal. Set `CANVAS` to the destination canvas ID. Read the current layer and preview before writing.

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

For an authorized write, repeat the draw command with `--apply`. Stable IDs update the same elements. Send complete definitions in dependency order. Anchors resolve to coordinates at draw time. After moving a card, rerun the diagram and inspect `atlas canvas snapshot`. Save the board `batch_id` for `atlas batch rollback --id BATCH_ID`. For custom freehand ink, set `strokeHex` to a #RRGGBB color, `strokeWidth` on the Excalidraw scale, and `strokeOpacity` and `thinning` in the range 0–1. Use `--layer scratchpad` on draw and list for temporary lecture ink. Scratchpad writes create no board batch.

Use `near` with `above`, `below`, `left` or `right`. Anchors can be placement IDs, region IDs, stable keys or earlier sketch IDs. For fixed geometry use `x`, `y`, `width` and `height`. A `line` or `arrow` with three or more `points` has draggable waypoints. `freehand` accepts optional pressure `p` from 0 to 1. `strokeStyle` accepts `solid`, `dashed` or `dotted`.

```sh
atlas board sketch import-excalidraw --canvas "$CANVAS" --file lesson.excalidraw --offset-x 80 --offset-y 40
atlas board sketch remove --canvas "$CANVAS" --ids cache-input,cache-yes,cache-no
atlas board sketch clear --canvas "$CANVAS" --layer scratchpad
```

These commands preview by default. Confirm the scope before adding `--apply`. `--board` selects the containing canvas and narrows card and region lookup. Clear and `draw --clear` affect the **entire selected layer**. The importer binds `containerId` text, retains RGB and opacity for freehand strokes and maps other colors to the local palette and reports skipped unsupported items. Use `-` for stdin.

MCP supports `list_board_sketches`, `draw_board_sketch`, `import_excalidraw_sketch` and `clear_board_sketches`. Use `canvas_id` or `board_id`. Pass the same `elements` array to draw. Import takes a parsed `document` object and optional `offset_x` and `offset_y`. Set `apply` to true only for authorized writes.

## Teach and deliver

- Start the board tour with ⇧⌘P and no region selected. Open the teleprompter with ⌥⌘T, verify the main note bubble is hidden, and check the actual audience preview. Share only the main window. Screen recorders may ignore the panel’s capture preference.
- Use ←/→ to step and U to reveal. Press K for laser, P/X/7 for pen, A/5 for arrow, R for rectangle, O for ellipse, D for diamond, L/6 for line, T/8 for text, E/0 for eraser and V for selection. Press E again to return to the previous tool. In lecture mode ⌘Z and ⇧⌘Z undo and redo temporary ink only. One eraser drag is one edit. In select mode double-click a shape or connector to edit its label. Save useful ink to the board before exporting. Clear the remaining scratchpad before the next class.
- For chapter timing, install and enable Lecture Studio from the app marketplace. Check `atlas widget doctor --plugin atlas-lecture-studio`. Open the sidebar with `atlas widget open --plugin atlas-lecture-studio --presentation workspace`. To record marks, put `plugin: atlas-lecture-studio` in an `atlas-widget` fenced block on a lesson card and open that card’s widget. Review `atlas board marks --board "$BOARD" --unresolved` after class.
- HTML includes readable speaker notes even if the bubble is hidden. Remove private cues from the student copy before sharing. Run `atlas board export --canvas "$CANVAS" --format html --output "$WORKSPACE/lesson.html"` and test offline. Check previous, next, direct jumps and the notes toggle. Deliver file paths, the stop count, timing, actual checks and outstanding issues.

## Prompt playbook

- **New class** — “Use living-atlas-lecture to turn these readings into a 25-minute first-year seminar. Start with a vote, compare two explanations and end with one transfer question. Preview the route before applying.”
- **Revision** — “Keep these keys and placements. Split the dense example, add a misconception reveal, regenerate frozen frames and inspect a snapshot. List any remaining conflicts.”
- **Rehearsal** — “Walk through the route as a student on a laptop. Flag spoilers, notes that sound written, and sections that overrun. Prepare a student-safe offline handout.”
