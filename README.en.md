<p align="center">
  <img src="docs/images/living-atlas-cover.jpg" alt="Living Atlas cover illustration: an open atlas with a crimson line splitting into two paths across the fold" width="100%" />
</p>

<h1 align="center">Living Atlas Studio</h1>

<p align="center">
  <strong>Local-first spatial design board, rich-media workspace, and AI collaboration studio</strong><br/>
  Read PDFs, branch follow-up questions from any passage, turn full Markdown specs into zoomable spatial boards with native media previews and lightbox inspection, and collaborate with Pupu or external coding agents.
</p>

<p align="center">
  <a href="https://github.com/ECxiaozong/living-atlas-studio/releases/latest">
    <img src="https://img.shields.io/github/v/release/ECxiaozong/living-atlas-studio?style=flat-square&color=2A4C5D&label=Download" alt="Latest Release" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-4A6070?style=flat-square" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Windows%20%26%20Android-Rust%20%2B%20Tauri%202-8B6B4A?style=flat-square" alt="Windows & Android Rust + Tauri 2" />
  <img src="https://img.shields.io/badge/Swift-6.1%2B-C68B46?style=flat-square" alt="Swift 6.1+" />
  <img src="https://img.shields.io/badge/Locale-简体中文%20%7C%20English-2A4C5D?style=flat-square" alt="Bilingual Chinese & English" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-4E7061?style=flat-square" alt="MIT License" />
  </a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> ·
  <strong>English</strong> ·
  <a href="#quick-download-macos">Quick Download</a> ·
  <a href="#platform-matrix">Windows &amp; Android</a> ·
  <a href="#highlights">Highlights</a> ·
  <a href="#cli-and-mcp">CLI &amp; MCP</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

---

## Platform Matrix

Living Atlas Studio uses a **single-folder, local-first storage format (`workspace.sqlite` `schema_version = 1` + `assets/`)**. Every platform shares the exact same SQLite schema and `atlas-widget-v1` plugin protocol:

| Platform | Stack | Path | Status |
| :--- | :--- | :--- | :--- |
| **macOS (Flagship)** | Native Swift 6 / SwiftUI / AppKit / GRDB / AVKit | Repository root (`Sources/`) | ✅ **Signed `.app` releases** ([Download Latest](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)) |
| **Windows / Linux / Android** | Zero-external-crate Rust core + `atlas-rs` CLI & stdio MCP + Web canvas + Tauri 2 | [`cross-platform/`](cross-platform/README.en.md) | 🚧 **Source & automated tests ready** (31 Rust/Tauri + 49 Node tests passing, includes LAN QR phone sharing; prebuilt `.msi`/`.apk` packages planned) |

---

## Quick Download (macOS)

1. **Download**: Grab `Living-Atlas-x.y.z-arm64.zip` from [GitHub Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) (**Apple Silicon, macOS 14+**).
2. **Install**: Unzip and drag **`Living Atlas.app`** into `/Applications`.
3. **First launch**: Preview builds are locally signed (not yet notarized with Apple), so clear quarantine once in Terminal:

```sh
xattr -cr "/Applications/Living Atlas.app"
open "/Applications/Living Atlas.app"
```

4. **Language selection**: Both English and Simplified Chinese are bundled (follows macOS language preferences automatically). To launch in English explicitly:

```sh
open -n "/Applications/Living Atlas.app" --args -AppleLanguages '(en)'
```

---

## Highlights

| Area | What Living Atlas Studio Offers |
| :--- | :--- |
| **Classic Parchment & Warm Obsidian Dark Mode** | Switch between **Classic Parchment (Light)**, **Warm Obsidian (Dark)**, and **Follow System** in Settings; synced across windows, Markdown readers, Retina board tiles, and plugin `hostTheme` (12.29:1 body contrast in dark mode). |
| **Native Rich Media Cards & Image Lightbox** | Double-click any board image, widget thumbnail, or Mermaid diagram to open a **full-resolution read-only lightbox** (pinch/wheel zoom `25%–800%`, drag to pan, copy original, board gallery flip). Native **Video Cards** (`AVPlayer` playback + first-frame posters for export), **Audio Cards** (inline waveform player), and **Web / Local `index.html` Preview Cards** (zero `manifest.json`, zero idle WebView memory). |
| **Spatial Productivity Suite** | **Board Spotlight** (`⇧⌘L`), **Presentation Tour** (`⇧⌘P` with custom routes & speaker notes), **Review & Health Inbox** (`⇧⌘R` with one-click Finalize & structural diagnostics), **Bilingual Templates** (`⌥⌘N`, 5 structured templates), **Interactive Minimap** (`⇧⌘M`), **Atomic Multi-Card Batch Bar**, **Card Semantic Links & Backlinks**, **Quick Capture** (`⌥⌘C`), **History Revision Diff**, and expanded **`⌘K`**. |
| **Pupu v2 Cache-Friendly Agent** | 4-layer append-only prefix maximizes Prompt Cache hit rates; includes paged PDF deep reading, long-card chunked reading, workspace search, review/sketch inspection, undoable board & link edit proposals, and per-board persisted chat history (up to 30 threads). |
| **Plugin Store & Persistent Workbenches** | `atlas-widget-v1` supports commands, inline mini-play, modal stages, and **persistent left-rail sidebar workbenches** (`keepAlive` instant switch); built-in **Plugin Store**, verified `.zip`/HTTPS installer (SHA-256 + Zip Slip protection + pre-install doctor + atomic rollback), and the built-in Meeting Timer plugin. |
| **Lossless Multi-Format Export** | Export individually or bundle **All Formats** (folder or `.zip`): lossless Markdown + **Meeting Action Brief**, **Offline Interactive HTML v2** (status filter, review/sketch drawer, light/dark toggle), 2× Retina PNG albums, and multi-page PDF booklets. |
| **Local-First CLI & MCP** | Bundled `atlas` CLI and `atlas mcp` stdio server (`board create/sync/diff/doctor/templates/link/delete-region`, `widget install/doctor/open`, `canvas snapshot`) with full `batch rollback`. |

---

## Keyboard Shortcuts (macOS)

| Shortcut | Action |
| :--- | :--- |
| `⌘K` | Global Command Palette (canvases, cards, marks, sketch stickers, templates, plugin workbenches, commands) |
| `⇧⌘L` | Board Spotlight filter bar (status tags, unresolved marks, keywords) |
| `⇧⌘P` | Board Presentation Tour mode (`←`/`→`/`Space` navigation, `Esc` exit) |
| `⇧⌘R` | Review & Health Inbox (pending/risk decisions, marks & stickers, structural doctor) |
| `⇧⌘M` | Toggle Interactive Board Minimap |
| `⌥⌘N` | Open Bilingual Board Templates Gallery |
| `⌥⌘C` | Quick Capture Card (`⌘↩` commits to a region or free sticky note) |
| `⌘L` | Toggle the Pupu AI sidebar |
| `Double-click image` | Open full-resolution Image Lightbox (`Esc` / `Space` / backdrop click closes) |

---

## CLI and MCP

- **Installed `.app` users**: Open **`Settings (⌘,) → External Agent & CLI`** to authorize local workspaces, copy ready-to-paste MCP client config, and install `SKILL.md` to `~/.agents/skills/living-atlas-board/`.
- **Example CLI commands**:

```sh
atlas board list
atlas board templates
atlas board create --title "Architecture Review" --template system-design --apply
atlas board sync --board <ID> --markdown spec.md --prune-protected --apply
atlas board doctor
atlas board diff --since <BATCH_ID>
atlas board link list
atlas widget install ./my-plugin.zip
```

See [Board Agent Workflow (SKILL.md)](Resources/Skills/living-atlas-board/SKILL.md) and [Plugin & MCP Developer Guide](Resources/Plugins/README.md) for details.

---

## Build from Source

### macOS Native App (Swift 6.1+ / macOS 14+)

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio
./Tools/构建应用.sh
open "dist/Living Atlas.app"
```

Run tests with `./Tools/运行测试.sh`. Core modules live in [`Sources/AtlasCore`](Sources/AtlasCore), [`Sources/LivingAtlas`](Sources/LivingAtlas), and [`Sources/AtlasCLI`](Sources/AtlasCLI).

### Windows / Android / Linux Cross-Platform Studio (Rust + Web + Tauri 2)

```sh
cd cross-platform
bash scripts/verify-all.sh
cargo run -p atlas-cli -- serve --workspace /path/to/atlas --qr
```

See [`cross-platform/README.en.md`](cross-platform/README.en.md) ([简体中文](cross-platform/README.md)) for architecture details, Windows/Android packaging scripts, 14 native Rust MCP tools, and 21 CLI subcommands.

---

## Acknowledgments & License

Built with [GRDB.swift](https://github.com/groue/GRDB.swift), markdown-it, KaTeX, Mermaid, LXGW WenKai Lite, Fira Code, and Tauri 2. Sketch interactions are inspired by Excalidraw.

Licensed under the [MIT License](LICENSE).
