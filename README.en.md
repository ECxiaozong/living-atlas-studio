<div align="center">

# Living Atlas

**A Local-First, Nonlinear Spatial Inquiry & Hypertext Workspace**  
*Keep source documents, questions, AI answers, semantic links, and live teaching ink on one traceable infinite board*

[![Release](https://img.shields.io/github/v/release/ECxiaozong/living-atlas-studio?style=flat-square&color=2C4A5E)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-5C6B73?style=flat-square&logo=apple&logoColor=white)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6%20%7C%20SwiftUI%20%2B%20AppKit-B86B4B?style=flat-square&logo=swift&logoColor=white)](#architecture)
[![Local-First](https://img.shields.io/badge/Storage-Local--First%20SQLite-4A6B5D?style=flat-square)](#local-first--open-ecosystem)

[简体中文](README.md) · [Latest Release](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) · [Full Changelog](CHANGELOG.md) · [Cross-Platform & Android](cross-platform/README.en.md)

<br/>

<img src="docs/screenshots/canvas-starter.png" alt="Living Atlas spatial canvas with source-anchored citations" width="960" />

</div>

---

## Why Living Atlas?

Linear AI chat feeds collapse under real research: follow-up threads bury earlier context, quoted passages break the moment a PDF or Markdown file is revised, and bulk AI edits are hard to inspect or undo.

**Living Atlas** replaces the endless scroll with a structured, evidence-anchored spatial workspace:

- **Nonlinear Inquiry Canvas** — Select any passage in a PDF, Markdown note, or prior answer to branch a follow-up right beside it. Group ideas into regions and connect them with typed semantic relations (*supports*, *critiques*, *compares*, *depends on*).
- **Frozen Sources & Cross-Version Return** — Every question freezes the exact quotation and document version used when you asked. Even after the source changes or pages shift, **Return to Cited Passage** jumps back to the original version and highlights the exact span.
- **Reviewable, Rollbackable AI** — Whether collaborating with the **Pupu** sidecar or running **AI Organize**, proposed changes appear as a structured diff first and can be rolled back atomically from **History**.
- **True Local-First Ownership** — Each atlas is a portable folder (`workspace.sqlite` + `assets/`) with offline CoreML semantic search, Obsidian vault export, standalone offline HTML sharing, and optional GitHub sync.

---

## Core Capabilities

### 1. Spatial Canvas & Reading Workbench
- **Rich Multi-Format Cards** — Mix PDFs, Markdown notes, Q&A threads, sticky notes, images, video/audio, and read-only web/local HTML preview cards on one board. Double-click any image or Mermaid diagram to inspect it in a full-resolution lightbox.
- **Frictionless Reading & Annotation** — Switch across PDFs and notes via persistent sidebars with drag-and-drop import. Switching a Markdown draft to Preview automatically publishes a version so highlights, annotations, and quote-to-ask work immediately.
- **60 Hz Dense Board Navigation** — GPU-batched `DenseOverview` rendering, interactive minimap (`⇧⌘M`), collapsible Board Outline (`⇧⌘O`), and Overview ↔ Reading Position round-trips keep 300-card boards fluid at 60 Hz.
- **Global Quick Capture** — Jot notes or images from anywhere via the menu bar or global hotkey and send them straight onto the active board.

### 2. Multi-Provider AI & Safe Organization
- **Zero-Friction Start** — Explore an offline-ready **Starter Atlas** before adding any API key. **Settings → Models and AI** includes one-click presets for **DeepSeek, OpenAI, Anthropic, Gemini, and Ollama (local)** with **Test & Save**, plus ChatGPT account and local Codex CLI connections. Credentials live strictly in the macOS Keychain.
- **Intent-Based AI Organize** — Pick from *Organize Layout*, *Group & Link*, or *Deep Synthesis* presets to preview diffs before applying, with one-click rollback in History.
- **Chat Archive Migration** — Drag in ChatGPT exports (`.zip` / `.json`) or paste raw threads to convert prior conversations into traceable board cards.
- **On-Device Semantic Search** — Local CoreML multi-window embeddings combined with hybrid RRF find passages by meaning while preserving exact phrase and code search.

<div align="center">
<img src="docs/screenshots/settings-models.png" alt="Model provider presets and safe save" width="470" />
<img src="docs/screenshots/settings-plugins.png" alt="Plugin center and extensions" width="470" />
</div>

### 3. Online Teaching Studio (Opt-In `atlas-lecture-studio` Plugin)
Everyday boards stay completely uncluttered. Enabling **`atlas-lecture-studio`** in **Settings → Plugins** unlocks a full online STEM teaching studio:

- **Worksheet Layout & Pressure Ink** — Drag PDFs or problem screenshots directly onto the blackboard to lay out problems with generous writing space; draw with 4 customizable pressure-sensitive pens, highlighter, laser pointer, undo, and lasso duplication.
- **Floating Presenter Teleprompter (`⌥⌘T`)** — Dark-glass non-activating HUD with split *Teach / Solution* tabs, pacing counter, multi-line LaTeX rendering, one-click AI lesson briefs on empty notes, Circle & Ask, handwriting checks, and AI-assisted diagrams.
- **Clean Dual-Screen Student Stage & Handouts** — Open a dedicated audience window with zero teacher chrome (with Live / Freeze controls) and export student-ready PDF or HTML handouts with ink at the end of class.

<div align="center">
<img src="docs/screenshots/lecture-studio.png" alt="Online teaching blackboard and live student stage" width="880" />
</div>

### 4. Local-First & Open Ecosystem
- **CLI & MCP Server** — Ships with the `atlas` CLI and `atlas mcp` stdio server so external AI agents can read, search, create cards, submit diffs, and roll back batches under per-atlas permissions.
- **Portable Sharing** — Export interactive offline HTML (dark mode, live search, print layout), full Obsidian Markdown vaults (YAML frontmatter + `[[WikiLinks]]` + deduplicated `assets/`), PNG sets, PDF albums, or launch a QR-paired Phone LAN preview.
- **Plugins & Multi-Device Sync** — Sync across devices via Git with the official `atlas-github-sync` plugin (three-way conflict preview + local `.latlas` backup), interoperable with the [Cross-Platform & Android client](cross-platform/README.en.md).

---

## Installation

### Option 1: Prebuilt App (Recommended · macOS 14+ Apple Silicon)

1. Download `Living-Atlas-*-arm64.zip` from [GitHub Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest).
2. Unzip and drag `Living Atlas.app` into `/Applications`.
3. Builds are currently ad-hoc signed (not Apple-notarized). If macOS Gatekeeper blocks first launch, clear quarantine once in Terminal:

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

## Essential Shortcuts

| Shortcut | Action | Shortcut | Action |
| --- | --- | --- | --- |
| `⌘K` | Command Palette & Quick Jump | `⌘L` | Toggle Pupu AI Collaborator |
| `⇧⌘O` | Board Outline | `⇧⌘M` | Toggle Board Minimap |
| `⇧⌘R` | Review & Health Inbox | `⇧⌘F` | Full-Text & Semantic Search |
| `⌥⌘C` | Quick Capture Card | `⌘0` / `1` | Fit Board / 100% Zoom |
| `⌘,` | Settings Center | `⌘/` | Shortcuts & Gestures Reference |

---

## CLI (`atlas`) & MCP

Install the bundled CLI and agent skills from **Settings → External Agents and CLI**, or run commands directly:

```sh
atlas workspace list
atlas board outline --format markdown
atlas search --query "state recovery" --format markdown
atlas card create --title "Field Note" --apply
atlas batch rollback --id <batch-id>
atlas mcp
```

Write commands default to preview mode unless `--apply` is passed, and applied batches can be rolled back atomically by `batch_id`. See `atlas --help`, [Board Skill Guide](Resources/Skills/living-atlas-board/SKILL.md), and [Lecture Skill Guide](Resources/Skills/living-atlas-lecture/SKILL.md).

---

## Custom Reading Theme

Create `~/Library/Application Support/Living Atlas/theme.json` and relaunch to customize reading colors and fonts (delete the file to restore defaults):

```json
{
  "version": 1,
  "colors": { "paper": "#F5F5F3", "ink": "#272727", "selection": "#BBD2E5" },
  "fonts": { "code": "Menlo-Regular" }
}
```

Supported color keys (`#RRGGBB`): `paper`, `inset`, `ink`, `secondaryInk`, `line`, `accent`, `selection`. Font keys (`reading`, `code`) take installed PostScript font names.

---

## Architecture

```text
living-atlas-studio/
├── Sources/
│   ├── AtlasCore/        # SQLite (GRDB) persistence, versioned citations, CoreML semantic search, exporters & sync
│   ├── AtlasIPC/         # Local IPC protocol & shared bilingual catalogs
│   ├── AtlasCLI/         # `atlas` CLI & MCP stdio server
│   └── LivingAtlas/      # Native macOS SwiftUI + AppKit spatial board, PDFKit/WebKit readers & lecture studio
├── Tests/                # AtlasCoreTests, LivingAtlasTests, NativeFlowTests suites
├── Resources/Skills/     # External AI Agent SKILL.md guides
├── Tools/                # Build, codesign, localization check, test runner & UI smoke scripts
└── cross-platform/       # Cross-platform desktop & Android companion (Tauri / Rust / Web)
```

---

## Development & Verification

```sh
# Verify English & Simplified Chinese localization parity and terminology
python3 Tools/校验文案.py

# Run test suites (automatically loads Swift Testing macro plugin)
./Tools/运行测试.sh --filter AtlasCoreTests
./Tools/运行测试.sh

# Build signed app bundle and verify packaged localizations
./Tools/构建应用.sh
```

- Release history: [CHANGELOG.md](CHANGELOG.md)
- Verification coverage & development notes: [coverage.md](coverage.md) · [progress.md](progress.md)
- Bundled fonts **LXGW WenKai Lite** and **Excalifont** are licensed under SIL OFL-1.1; variable-width ink builds on Perfect Freehand ([license](Sources/LivingAtlas/Resources/perfect-freehand-LICENSE.txt)).
