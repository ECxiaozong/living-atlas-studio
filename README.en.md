<div align="center">

# Living Atlas

**A Local-First, Nonlinear Spatial Inquiry & Hypertext Workspace**  
*Built on Emergent Multiplicative Design — where frozen PDF sources, spatial cards, cross-domain analogies, and active recall locks multiply on one 60 Hz native macOS canvas*

[![Release](https://img.shields.io/github/v/release/ECxiaozong/living-atlas-studio?style=flat-square&color=2C4A5E)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-5C6B73?style=flat-square&logo=apple&logoColor=white)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6%20%7C%20105k%20LOC%20Native-B86B4B?style=flat-square&logo=swift&logoColor=white)](#architecture)
[![Local-First](https://img.shields.io/badge/Storage-Local--First%20SQLite%20%2B%20CoreML-4A6B5D?style=flat-square)](#local-first-open-ecosystem--cli--mcp)
[![Tests](https://img.shields.io/badge/Tests-199%20Suites%20%7C%2060%20Hz%20300--Card-C59A45?style=flat-square)](#verified-engineering-benchmarks)

[简体中文](README.md) · [Latest Release (v0.73.0)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) · [Full Changelog](CHANGELOG.md) · [Cross-Platform & Android](cross-platform/README.en.md)

<br/>

<img src="docs/screenshots/canvas-starter.png" alt="Living Atlas spatial canvas with versioned source provenance" width="960" />

</div>

---

## Why Living Atlas?

When reading dense papers, exploring a new discipline, or synthesizing months of research, linear chat feeds and siloed note tools break down in three structural ways:

1. **Linear threads fracture global self-attention** — Parallel follow-ups pile into one scrolling transcript, burying earlier insights and making it hard to see how ideas from distant domains illuminate each other.
2. **Citations break the moment sources evolve** — Copying quotes out of a PDF reader into a chat window and back into a note app severs version provenance whenever pages shift or drafts change.
3. **Black-box AI & duplicate silos** — You are forced to choose between opaque AI rewrites you cannot safely undo, or manually copying the same notes across separate whiteboards, databases, flashcard decks, and bibliography tools.

**Living Atlas** is a 100% native macOS workspace (Swift 6 / SwiftUI / AppKit / PDFKit / SQLite / CoreML) designed to unify deep reading, spatial synthesis, and durable retention:

| Dimension | Linear AI Chat | Obsidian / Heptabase | Notion / Craft | NotebookLM | **Living Atlas** |
| --- | :---: | :---: | :---: | :---: | :---: |
| **Nonlinear Spatial Branching** | Linear scroll | Whiteboards (no native AI branches) | Document / block pages | Single-column chat | **Infinite spatial canvas + in-place parallel branches** |
| **Cross-Version Frozen Provenance** | None | Fragile on document edits | No PDF page anchors | Cloud source summaries | **Immutable snapshots + PDF page/span anchors that survive edits** |
| **Zero-Duplication Lenses** | None | Community plugins | Separate database silos | None | **Same live cards projected as Canvas / Table / Kanban / Graph / Recall** |
| **Cross-Domain Discovery & Safe AI** | Plain text output | Overwrites text directly | Cloud-tied inline AI | Fixed overview formats | **Inline AI Diff + Analogy Spark + Bridge Radar + Atomic Rollback** |
| **Local-First & Offline** | Cloud-only | Local files (mostly lexical) | Cloud-first | Cloud-only | **Local SQLite + CoreML Hybrid Search + Keyless Local Ollama** |

---

## Emergent Multiplicative Design: 4 Primitives, Zero Silos

Rather than bolting on disconnected feature silos, Living Atlas is built around **4 orthogonal primitives** that multiply with one another — capture an idea once, and every lens works on the exact same live record:

```mermaid
flowchart LR
    A["1. Frozen Sources & Spatial Cards\nPDF Anchors · Markdown · Q&A · Inbox"] <--> B["2. Three-Layer Graph\nProvenance Edges · Regions · Semantic & Cross-Board [[Links]]"]
    A <--> C["3. Zero-Duplication Lenses\n60 Hz Canvas · Table/Kanban ⌥⌘B · Neighborhood ⇧⌘H · Bridge Radar ⇧⌘G"]
    B <--> C
    C <--> D["4. Governed AI & Retention\nInline AI ⌘J · Analogy Spark · Knowledge Locks ⌥⌘R · Daily Journal ⇧⌘D"]
    A <--> D
```

- **Frozen PDF Excerpt × Knowledge Lock (`⌥⌘E` → `⌥⌘R`)** — Extract a PDF passage into a linked spatial card and lock it for spaced recall. During review, press `⌘O` to jump straight back to the highlighted PDF page and its spatial neighborhood — never memorize decontextualized flashcards again.
- **Semantic Bridge Radar × Analogy Spark (`⇧⌘G` → Analogy Spark)** — Combines lexical/tag signals with on-device **CoreML embedding cosine similarity** to detect distant cross-board **Bridge Pairs** even with zero keyword overlap (`Semantic XX%`), then launches **1-click Analogy Spark** to synthesize structural isomorphisms and write typed links back onto the board.
- **Topological Trail-to-Essay × Split Reading Studio (`Compose Essay` → `⌥⌘S` / `⌘J`)** — Turn any multi-card selection, Neighborhood Spotlight web, or Table/Kanban batch into an untruncated long-form Markdown draft ordered topologically along directed links (preserving `[[WikiLinks]]`, `{{cloze}}`, and deduplicated APA References) straight inside WritingDesk for `⌘J` Inline AI refinement.
- **Table & Kanban × Live Spatial Canvas (`⌥⌘B`)** — Zero separate database to maintain: drag a Kanban card across Status or Region columns to update the live board atomically (with single-step `⌘Z` undo), or multi-select rows straight into Analogy Spark or Compose Essay.
- **Global Inbox × Daily Journal × Knowledge Locks × Media Timestamps (`⇧⌘D` / `[04:12]`)** — Track capture momentum on a framed 30-day activity folio, press `⇧⌘D` to pull captures and cross-board due Knowledge Locks, and click `[04:12]` timestamp chips anywhere on cards or notes to seek local audio/video playback to the exact second.

<div align="center">
<img src="docs/screenshots/atlas-graph-radar.png" alt="Atlas-Wide Semantic Bridge Radar with luminous golden cross-board bridge arc" width="960" />
<br/><br/>
<img src="docs/screenshots/board-kanban.png" alt="Zero-duplication Table and semantic Kanban view" width="474" />
<img src="docs/screenshots/knowledge-locks.png" alt="Archival Knowledge Locks active recall folio" width="474" />
</div>

---

## Core Capabilities

### 1. Infinite Spatial Canvas, Frozen Provenance & 60 Hz Engine
- **In-Place Branching & Frozen Manifests** — Select any passage in a PDF, Markdown note, or prior AI answer to spawn a parallel branch right beside it. Each run freezes its exact quotation, version anchor, and `material_manifest_json` so sibling branches never cross-contaminate.
- **Three-Layer Graph & Local Mini-Graph** — Strictly separates *actual inquiry provenance*, *region membership*, and *semantic relations* (*supports*, *critiques*, *compares*, *depends on*). Click any card's link pill for an interactive radial **Local Mini-Graph**, incoming cross-board `[[WikiLink]]` backlinks, **Also on Other Boards** chips, and 1-click **Unlinked Mentions** conversion.
- **Figma-Grade Snapping & Dense Overview** — Dragging or resizing cards displays crisp golden magnetic alignment guides, equal-spacing badges, and `W × H` pills (hold `⌘` to bypass); organize clusters with **Tidy Grid** or **Flow Tree**, focus 1-hop/2-hop webs with `⇧⌘H`, and pan 300-card boards at 60 Hz via GPU-batched `DenseOverview` + async background graph indexing.

### 2. Deep Reading & Everyday Writing Studio
- **Split-View PDF + Notes Studio (`⌥⌘S`)** — Pair a power PDF reader (**`PDFDocument.outlineRoot` TOC sidebar**, **non-blocking async `⌘F` find**, **page-jump pill**) beside your active Markdown note. Press `⌥⌘E` to create a linked spatial excerpt card with clickable `p.N` return, or `⌥⌘I` to insert a formatted blockquote + page citation straight into your note.
- **Craft-Grade Markdown, Interactive Colophon, Atlas-Wide Backlinks & Inline AI Writing Partner (`⌘J`)** — Every editor shares a 120 Hz smooth caret, 16 `/` slash blocks (including `/cloze`, callouts, LaTeX, Mermaid, tables, toggles), `⌘B/I/E/⇧⌘X/⇧⌘T/⇧⌘M` (instant `{{cloze}}` wrap/unwrap) shortcuts, smart list continuation, and native image paste into content-addressed storage. Standalone WritingDesk includes a quiet **Interactive Archival Colophon Bar** (live CJK/English word count, reading time, clickable `[[WikiLink]]`, `{{cloze}}`, `[mm:ss]` cycle-jump chips, 1-click UTF-16 heading jump, and a warm-gold **Backlinks (`← N`)** popover with 1-click jump back to any referring card across boards) plus native in-app **Study Cloze** preview masking. Press `⌘J` for 8 one-click Inline AI actions (Polish, Concise, Expand, Translate, Explain, Fix Grammar, **Make Cloze `{{term}}`**, **Key Points**) + custom prompts with a **Local vs. Cloud privacy badge**, LCS diff preview, and single-undo Replace or Insert Below.
- **Zen Focus Mode (`⇧⌘\`) & Media Timestamps (`[04:12]` / `⌘T`)** — Hide window chrome and side rails with a sleek brass exit pill; pin `[mm:ss]` timestamped note cards directly from inline audio cards or Video Theater (`⌘T`) and click any timestamp chip to jump straight to that exact second.

<div align="center">
<img src="docs/screenshots/split-reading-studio.png" alt="Split-View PDF and Trail-to-Essay Notes Studio" width="960" />
<br/><br/>
<img src="docs/screenshots/writing-studio-colophon.png" alt="Writing Studio live archival colophon bar and heading outline" width="474" />
<img src="docs/screenshots/template-gallery.png" alt="Blueprint Board Template Gallery with visual region chips" width="474" />
</div>

### 3. Zero-Duplication Lenses, Active Recall & Academic Publishing
- **Table & Kanban View (`⌥⌘B`)** — Sortable 6-column table and drag-and-drop Kanban (by Status or Region) over your live spatial cards, complete with instant search & 1-click reset, **Select All Visible** batch header checkbox, inline status pickers, clickable `#tag` filter pills on Kanban tiles, column quick-capture, due-recall filtering, and 1-click **GFM Markdown Table & RFC 4180 CSV copy**.
- **Knowledge Locks Active Recall (`⌥⌘R`)** — Offline SM-2+ / FSRS-lite spaced repetition bound directly to spatial cards, PDF excerpts, Analogy Spark cards, and inline `{{cloze}}` spans — with cloze-aware 1-keystroke locking in `⌥⌘C` Quick Capture & Menu Bar Inbox promotion, 1-click **Lock All Cloze Cards on Board**, batch locking, and 1-click **Markdown Study Sheet & Anki 2.1+ `.tsv` Deck export** (also via `atlas board recall --format markdown|anki`).
- **Atlas-Wide Graph & Bridge Radar (`⇧⌘G`)** — Interactive pan/zoom workspace graph computed off `@MainActor` (360-node layout in 1.54 ms) with a bespoke `AtlasSegmentedControl` discovery rail (**Bridges**, **Hubs**, **Orphans**) and live **CoreML Semantic** enrichment badge wired directly into cross-board **Analogy Spark**, plus **8 read-only CLI/MCP emergent lenses**: `atlas board summary` (unified workspace & board dashboard), `atlas board bridges`, `atlas board recall` (`--format json|markdown|anki`), `atlas board essay`, `atlas board table` (`--format json|markdown|csv`), `atlas board citations` (`--format json|apa|mla|chicago|bibtex`), `atlas board journal` (`--format json|markdown`), and `atlas board backlinks` (`--card | --writing | --title`).
- **Academic Citations & Portable Export (`⇧⌘E`)** — Auto-extract metadata from PDFs (including unlocked password PDFs and deduplicated excerpt cards), frozen web pages, and notes into **APA / MLA / Chicago / BibTeX** (`references.bib`), alongside offline interactive HTML (with built-in **Study Cloze (`C`)** flip-to-reveal mode and styled `[mm:ss]` timestamps), Obsidian Markdown vaults (with `recall_locked: true` frontmatter), PNG/PDF albums, Presentation Mode `G` Slide Grid, and QR-paired Phone LAN preview.

### 4. Governed AI Collaboration & Privacy Transparency
- **Zero-Friction Start & Keyless Local Ollama** — Explore an offline **Starter Atlas** before adding any key. **Settings → Models and AI** ships one-click presets for **DeepSeek, OpenAI, Anthropic, Gemini, and local Ollama (keyless loopback streaming)** with **Test & Save**, plus ChatGPT account and local Codex CLI — credentials stay exclusively in macOS Keychain.
- **Reviewable AI Organize & Lossless Chat Import** — Three one-click organize presets present semantic and spatial ghost diffs validated locally before committing atomically (with conflict-checked History rollback); drag in ChatGPT exports (`.zip` / `.json`) with full message provenance.
- **On-Device Hybrid Semantic Search** — SQLite FTS5 fused with multi-window max-pooled CoreML embeddings via weighted RRF for fast, zero-cloud semantic recall.

<div align="center">
<img src="docs/screenshots/settings-models.png" alt="Model provider presets and local Ollama setup" width="470" />
<img src="docs/screenshots/settings-plugins.png" alt="Opt-in plugin center" width="470" />
</div>

### 5. Online STEM Teaching Studio (Opt-In `atlas-lecture-studio` Plugin)
Everyday boards stay completely uncluttered. Enable **`atlas-lecture-studio`** in **Settings → Plugins** to unlock a native online teaching studio:

- **Adaptive Ink Blackboard & Multi-Curve Function Plotter** — Drag worksheets onto the blackboard or launch a 1-click offline Sample Worksheet; draw with 6 WCAG AA dark/light-adaptive inks, pressure pens, laser pointer, and `⌥⌘G` interactive vector **Function Plotter** (up to 3 curves, auto-detected intersections/roots/extrema, asymptote breaks).
- **Dark-Glass Presenter Teleprompter (`⌥⌘T`) & Replayable Handouts** — Split *Teach / Solution* presenter HUD with `⌘+`/`⌘-`/`⌘0` zoom and multimodal vision (*Circle & Ask*, handwriting checks); open a zero-chrome Student Stage and export vector PDFs or self-contained offline HTML handouts with a built-in chronological **Board Derivation Replay** scrubber (`0.5×–4×`, dark mode, print-clean CSS).

<div align="center">
<img src="docs/screenshots/lecture-studio.png" alt="Lecture Studio interactive blackboard and vector math plotting" width="600" />
<img src="docs/screenshots/lecture-teleprompter.png" alt="Floating dark-glass presenter teleprompter" width="320" />
</div>

---

## Verified Engineering Benchmarks

All figures below were measured directly in automated test suites on Apple Silicon (macOS):

| Benchmark | Measured Result | Notes |
| --- | --- | --- |
| **300-Card Canvas Pan Frame Gap (p95)** | **16.73 ms** (CPU draw median 14.07 ms) | Locked to 60 Hz VSync; pan input cost p95 `0.32 ms` |
| **360-Node Atlas-Wide Graph Layout** | **1.54 ms** | Off-`@MainActor` adaptive collision-free layout with zero UI hitch |
| **Offline Chinese Hybrid Search (Holdout)** | **83.3% Top-1 · 0.8981 MRR · 34.3 ms** | FTS5 + CoreML multi-window max-pool RRF; 100% Top-5 |
| **Native Codebase & Test Scale** | **322 source files (105,600+ LOC) · 194 test files (46,000+ LOC)** | 3,774 bilingual keys 100% aligned; 100% CLI/MCP parity; WCAG AA/AAA verified |

---

## Installation

### Option 1: Prebuilt App (Recommended · macOS 14+ Apple Silicon)

1. Download the latest `Living-Atlas-*-arm64.zip` from [GitHub Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest).
2. Unzip and drag `Living Atlas.app` into `/Applications`.
3. Open-source builds are currently ad-hoc signed (not Apple-notarized). If macOS Gatekeeper blocks first launch, clear quarantine once in Terminal:

```sh
xattr -cr "/Applications/Living Atlas.app"
open "/Applications/Living Atlas.app"
```

### Option 2: Build from Source

Requires macOS 14+ and Swift 6.1+ (SwiftPM fetches the pinned GRDB dependency on first build):

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio
./Tools/构建应用.sh
open 'dist/Living Atlas.app'
```

Launch a single session in English on a non-English macOS system:

```sh
open -n 'dist/Living Atlas.app' --args -AppleLanguages '(en)'
```

---

## Keyboard Shortcuts

| Category | Shortcut | Action | Shortcut | Action |
| --- | --- | --- | --- | --- |
| **Navigation** | `⌘K` | Command Palette & Quick Jump | `⇧⌘F` | Hybrid Semantic Search |
| | `⇧⌘O` | Board Outline | `⇧⌘\` | Zen Focus Mode |
| **Emergent Lenses** | `⌥⌘B` | Table & Kanban View | `⇧⌘G` | Atlas Graph & Bridge Radar |
| | `⇧⌘H` | 1-Hop / 2-Hop Neighborhood | `⌥⌘R` | Knowledge Locks Active Recall |
| **Read & Write** | `⌥⌘S` | Split PDF + Notes Studio | `⌥⌘E` / `⌥⌘I` | PDF Excerpt Card / Insert to Note |
| | `⌘J` | Inline AI Writing Partner | `⌘F` | Async In-PDF Find |
| **Daily & AI** | `⇧⌘D` | Today's Daily Journal | `⌘L` | Toggle Pupu AI Sidecar |
| | `⇧⌘E` | Share & Academic Citations | `G` / `⇧⌘P` | Slide Grid / Presentation Tour |
| **Preferences** | `⌘,` | Settings Center | `⌘/` | Full Shortcuts & Gestures Sheet |

---

## Local-First, Open Ecosystem & CLI / MCP

Every atlas is a self-contained folder (`workspace.sqlite` + content-addressed `assets/`) with zero vendor lock-in. Install the `atlas` CLI and Agent Skills in one click via **Settings → External Agents & CLI**:

```sh
atlas workspace list
atlas board outline --format markdown
atlas board bridges --semantic --limit 10
atlas board recall --due-only --format anki
atlas board essay --title "Synthesis Draft"
atlas search --query "state recovery" --format markdown
atlas card create --title "New observation" --apply
atlas batch rollback --id <batch-id>
atlas mcp
```

Write commands default to dry-run preview unless `--apply` is passed, and every committed batch can be rolled back atomically by `batch_id`. See [Board Collaboration Skill](Resources/Skills/living-atlas-board/SKILL.md) and [Lecture Studio Skill](Resources/Skills/living-atlas-lecture/SKILL.md). Enable the official `atlas-github-sync` plugin for Git-backed sync with three-way conflict preview and interoperability with the [Cross-Platform / Android client](cross-platform/README.en.md).

### Custom Reading Theme

Override surface colors or reading/code fonts in `~/Library/Application Support/Living Atlas/theme.json` (relaunch to apply; delete to reset):

```json
{
  "version": 1,
  "colors": { "paper": "#F5F5F3", "ink": "#272727", "selection": "#BBD2E5" },
  "fonts": { "code": "Menlo-Regular" }
}
```

---

## Architecture

```text
living-atlas-studio/
├── Sources/
│   ├── AtlasCore/        # SQLite (GRDB) versioned store, anchors, CoreML search, graph analytics, recall & citations
│   ├── AtlasIPC/         # Local IPC protocol and shared bilingual resources
│   ├── AtlasCLI/         # `atlas` CLI and `atlas mcp` stdio server
│   └── LivingAtlas/      # Native macOS SwiftUI + AppKit canvas, PDFKit/WebKit readers, multi-lens views & lecture studio
├── Tests/                # AtlasCoreTests, LivingAtlasTests, NativeFlowTests (176 automated test suites)
├── Resources/Skills/     # SKILL.md agent collaboration guides
├── Tools/                # Build, codesign, localization check, test runner & UI verification scripts
└── cross-platform/       # Cross-platform desktop & Android client (Tauri / Rust / Web)
```

---

## Development & Verification

```sh
# Verify bilingual localization keys, placeholders, and terminology glossary
python3 Tools/校验文案.py

# Run test suites (automatically wires Swift Testing macro plugins)
./Tools/运行测试.sh --filter AtlasCoreTests
./Tools/运行测试.sh

# Build signed app bundle and verify packaged localizations
./Tools/构建应用.sh
```

- Full release history: [CHANGELOG.md](CHANGELOG.md) · Coverage & progress: [coverage.md](coverage.md), [progress.md](progress.md)
- Bundled fonts **LXGW WenKai Lite** and **Excalifont** are licensed under SIL OFL-1.1; pressure-sensitive ink rendering references Perfect Freehand ([license](Sources/LivingAtlas/Resources/perfect-freehand-LICENSE.txt)).
