<p align="center">
  <img src="docs/images/living-atlas-cover.jpg" alt="Living Atlas 封面插画：一本展开的地图集，一行朱红色的划线沿折页分出两条路径" width="100%" />
</p>

<h1 align="center">Living Atlas Studio</h1>

<p align="center">
  <strong>本地优先的空间画板、富媒体创作与 AI 协作工作室</strong><br/>
  在同一张可缩放的暖羊皮纸（或暖夜深色）无限画板上读 PDF、分叉追问、将整份 Markdown 设计稿展开为空间画板，内置原图灯箱与视频/音频/本地网页预览，并让「噗噗」或外部 Coding Agent 与你无缝协作。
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
  <strong>简体中文</strong> ·
  <a href="README.en.md">English</a> ·
  <a href="#快速下载与首次打开">快速下载</a> ·
  <a href="#多端架构与跨平台支持">Windows &amp; Android 跨平台</a> ·
  <a href="#核心亮点一览">核心亮点</a> ·
  <a href="#cli-与-mcp">CLI &amp; MCP</a> ·
  <a href="CHANGELOG.md">更新日志</a>
</p>

---

## 多端架构与跨平台支持

Living Atlas Studio 采用**单文件夹本地优先架构（`workspace.sqlite` `schema_version = 1` + `assets/`）**，所有端共用完全同构的数据库与 `atlas-widget-v1` 插件协议：

| 平台 | 技术栈 | 仓库路径 | 当前状态 |
| :--- | :--- | :--- | :--- |
| **macOS（主力旗舰端）** | 原生 Swift 6 / SwiftUI / AppKit / GRDB / AVKit | 仓库根目录（`Sources/`） | ✅ **正式发布签名 `.app`**（[下载最新版](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)） |
| **Windows / Linux / Android（跨平台端）** | 零外部依赖 Rust 核心 + `atlas-rs` CLI & stdio MCP + 暖纸/暖夜 Web 画板 + Tauri 2 | [`cross-platform/`](cross-platform/README.md) | 🚧 **源码与自动化测试就绪**（31 项 Rust/Tauri + 49 项 Node 测试通过，支持局域网手机扫码直连；预编译 `.msi` / `.apk` 随目标环境打包补齐） |

---

## 快速下载与首次打开（macOS）

1. **下载最新版**：前往 [GitHub Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) 下载 `Living-Atlas-x.y.z-arm64.zip`（支持 **Apple Silicon Mac，macOS 14 或更高版本**）。
2. **安装到应用程序**：解压后将 **`Living Atlas.app`** 拖入「应用程序（`/Applications`）」文件夹。
3. **首次打开解除拦截**（预览版采用本机签名、尚未购买 Apple 开发者公证，直接双击可能会被 macOS 提示“已损坏”或“无法验证开发者”，在终端执行一次即可正常打开）：

```sh
xattr -cr "/Applications/Living Atlas.app"
open "/Applications/Living Atlas.app"
```

4. **开始使用**：
   - 按 `⌘N` 新建图谱并选择本机文件夹（全部内容保存在 `workspace.sqlite` 与 `assets/` 中），或按 **`⌥⌘N`** 从 5 套双语精装模板一键开板；
   - 拖入 PDF、Markdown、图片、视频（`.mp4`/`.mov`/`.webm`）、音频（`.mp3`/`.wav`/`.m4a`/`.ogg`/`.flac`）或本地 `index.html`，或按 **`⌥⌘C`** 快速捕获卡片；
   - 按 **`⌘L`** 呼出右侧 **「噗噗」**；如需接入大模型，按 `⌘,` 打开「模型与 AI」，支持 OpenAI 兼容 API、本机 **Codex CLI** 或 **ChatGPT 账户**；不配模型也能完整使用画板编辑、富媒体预览、手绘和离线无损导出。

> **完整中英双语 & 自动更新**：应用内置简体中文与完整英文界面（跟随系统语言，亦可用 `-AppleLanguages '(en)'` 单独指定），内置 SHA-256 校验更新与版本更新说明（完整记录见 [CHANGELOG.md](CHANGELOG.md)）。

---

## 核心亮点一览

| 模块 | Living Atlas 能做什么 |
| :--- | :--- |
| **暖纸浅色 & 暖夜深色外观** | 「设置 → 通用与操控」一键切换**经典暖纸（浅色）/ 暖夜深色（Warm Obsidian）/ 跟随系统**，全窗口、阅读器、画板切片与插件 `hostTheme` 实时同步（深色正文对比度达 12.29:1） |
| **富媒体画板与原图灯箱** | 双击画板图片、插件缩略图或 Mermaid 图表弹出**全分辨率灯箱**（捏合/滚轮 `25%–800%`、拖拽、复制原图、多图翻页，绝不改画板尺寸）；原生支持**视频卡**（`AVPlayer` 播放 + 首帧封面与导出降级）、**音频卡**（波形试听条、单实例防串音）与**网页 / 本地 `index.html` 只读预览卡**（免 `manifest.json`、收起零内存占用） |
| **画板效率工作流** | **聚焦筛选**（`⇧⌘L`，按状态/批注/关键词高亮）、**巡演演示模式**（`⇧⌘P`，自定义路线与讲述备注 HUD）、**评审与健康体检中心**（`⇧⌘R`，待拍板一键定稿、批注贴纸汇总、重叠/缺失资源体检）、**交互小地图**（`⇧⌘M`）、**多选原子批量状态/对齐**（单次 `⌘Z` 撤销）、**卡片语义连线与反链透视**、**快速捕获**（`⌥⌘C`）、**历史变更 Diff 透视镜**与全域 **`⌘K`** |
| **「噗噗」v2 高缓存真 Agent** | 4 层冻结前缀架构大幅提升 Prompt Cache 命中率；内置长卡分段读、PDF 逐页深读、跨画板检索、批注贴纸读取、改板与跨卡连线提案（`⌘Z` 撤销），支持按画板持久化的多轮历史对话（最多 30 条）与暖纸卡片气泡 |
| **通用插件生态与插件商店** | `atlas-widget-v1` 完整支持命令、画板原位试玩、弹窗舞台与**左侧常驻全屏工作台**（`keepAlive` 秒切不销毁）；内置**插件商店**、本地 `.zip`/HTTPS 安全安装（SHA-256 校验 + Zip Slip 防护 + 安装前体检 + 原子回滚）与示范「会议计时器」插件 |
| **多格式无损分享与一键全包** | 单独导出或「全部格式打包」（文件夹 / `.zip`）：无损 Markdown（含**会议行动清单**）、**离线交互 HTML v2**（状态筛选、批注/贴纸抽屉跳转、浅深阅读切换）、2× Retina PNG 图集与多页 PDF 画册 |
| **本地优先 & Agent 友好** | 单文件夹 SQLite 图谱，自带 `atlas` CLI 与 `atlas mcp` stdio 服务，支持 `board create/sync/diff/doctor/templates/link/delete-region`、局部高清截图与可回滚事务批次 |

---

## 快捷操作速查（macOS）

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘K` | 全局命令面板（跨画板、卡片、未解决批注、手绘贴纸、模板、插件工作台与全部指令） |
| `⇧⌘L` | 画板聚焦筛选条（按状态标签 / 未解决批注 / 关键词高亮聚焦） |
| `⇧⌘P` | 画板巡演演示模式（自定义站点、讲述备注、`←`/`→`/`Space` 飞跃翻页） |
| `⇧⌘R` | 评审收件箱与画板健康体检中心（待拍板一键定稿 / 批注贴纸 / 结构体检） |
| `⇧⌘M` | 交互式画板小地图（点击与拖动漫游无限画板） |
| `⌥⌘N` | 精装双语画板模板库（5 套结构模板一键建板） |
| `⌥⌘C` | 快速捕获卡片（`⌘↩` 落入指定大区或自由便利贴） |
| `⌘L` | 呼出 / 收起右侧「噗噗」AI 侧栏 |
| `双击图片` | 打开全分辨率图片灯箱查看（`Esc` / `Space` / 点遮罩关闭） |

---

## 噗噗统一侧栏与评审待办

右侧侧栏由吉祥物 **「噗噗」** 负责——**没有繁琐的「问答 / 改画板」模式切换**，所有讨论、本地工具、历史会话和画板改动提案都在同一条清晰的时间线里完成：

- **高缓存命中真 Agent + 多轮历史持久化**：支持按画板保存最多 30 条对话随时切换继续，点击缓存徽标查看 Token 与缓存命中明细；内置 `read_cards`、`search_workspace`、`list_documents`、`read_document_pages`、`list_marks_and_sketches`、`propose_board_edits`（含跨卡连线提案）；
- **零幻觉原生本地工具（离线可用）**：直接输入「导出成 markdown」「导出 html / pdf / png」或「定位到核心循环」，噗噗会直接调用本地无损引擎，绝不让大模型截断胡编。

![噗噗统一侧栏：同一时间线内的离线无损 Markdown 导出工具卡与窄栏自动换行代码块](docs/images/v0.26.2/pupu-unified.jpg)

<table>
  <tr>
    <td width="44%" valign="top">
      <img src="docs/images/v0.26.2/pupu-export-card.jpg" alt="噗噗离线原生导出卡片" />
      <br/><sub>输入「导出成 markdown」离线触发零幻觉原生工具卡，一键保存或复制无损文档。</sub>
    </td>
    <td width="56%" valign="top">
      <img src="docs/images/v0.26.1/meeting-review.jpg" alt="评审待办与标记定位" />
      <br/><sub>评审时可将疑问、风险和待办直接钉在卡片上，配合 ⇧⌘R 评审中心集中拍板与导出会议清单。</sub>
    </td>
  </tr>
</table>

---

## 从同一句话分头追问

![分叉示意：从同一句话分出两条独立追问路径](docs/images/one-source-two-questions.jpg)

选中材料里的任意一句，可以同时展开多条研究支线；任何一条回答里遇到新线索，都能继续向下追问，停止或重新生成也不会丢失旧分支的原始引用上下文。

![运行中的画板分叉追问效果](docs/images/v0.26.1/branching.jpg)

---

## 阅读、旧聊天迁移与检索

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/reading-desk.jpg" alt="PDF 高亮与 Markdown 并排阅读" />
      <br/><strong>PDF 与 Markdown 并排读</strong><br/><sub>支持页内高亮、划线、墨迹与扫描页框选提问，点击引文直接回到原页选区。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/chat-import.jpg" alt="导入旧聊天记录" />
      <br/><strong>从旧聊天接着问</strong><br/><sub>支持导入 ChatGPT 导出包或粘贴文本，保留角色顺序与原档上下文。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/local-search.jpg" alt="本地全文与语义检索" />
      <br/><strong>本地检索与历史版本</strong><br/><sub>检索问题、回答与材料正文（含历史版本），命中片段可直接打开来源或引用追问。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/web-research.jpg" alt="外部网页研究摘录" />
      <br/><strong>外部网页研究</strong><br/><sub>读取公开网页正文并保留原址与摘录，随时收藏入图谱继续追问。</sub>
    </td>
  </tr>
</table>

---

## 从设计稿到空间画板，编辑与手绘

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/board-overview.jpg" alt="多分组空间画板总览" />
      <br/><strong>多分组总览、小地图与 2× Retina 切片</strong><br/><sub>支持多画板标签、交互小地图（⇧⌘M）、224 MiB Retina LRU 缓存与百卡超密画板流畅缩放。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/board-detail.jpg" alt="卡片图文表格与流程图近景" />
      <br/><strong>富文本、富媒体、自适应表格与 Mermaid</strong><br/><sub>支持原图灯箱、视频/音频/本地 HTML 预览卡、霞鹜文楷与现代黑体切换及 Fira Code 排版。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/document-sync.jpg" alt="Markdown 增量结构同步预览" />
      <br/><strong>设计稿增量对比同步与历史 Diff</strong><br/><sub>原稿更新后按新增、修改、待核对逐条对照，支持 protected 保护态清理并在「记录」面板透视任意批次 Diff。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/sketch.jpg" alt="手绘工具条与激光笔标注" />
      <br/><strong>对齐连线、手绘草图与激光笔</strong><br/><sub>多选原子批量改状态与对齐、`⌘V` 粘贴图文网址，以及 Excalidraw 风格单键切换（`P/X/7` 画笔、`K/L` 激光笔、`R/O/A/T/E` 图形与橡皮擦）。</sub>
    </td>
  </tr>
</table>

---

## 分享导出与完整备份

| 导出格式 | 适用场景 |
| :--- | :--- |
| **Markdown 文档 & 会议行动清单** | 无损导出完整结构、图片目录、富媒体链接、Mermaid、表格、已砍项与评审结论；支持勾选「仅导出会议行动清单」 |
| **单文件交互网页（HTML v2）** | 离线浏览器打开，自带状态标签筛选、评审批注/贴纸抽屉跳转与浅色/暖夜阅读模式切换 |
| **按分组清晰图集（PNG 文件夹）** | 自动按分组输出高清 Retina 图集，超大分组自动拆页，视频/音频卡自动渲染封面与波形 |
| **多页设计画册（PDF）** | 按分组逐页翻阅汇报 |
| **全部格式打包（文件夹 / `.zip`）** | 一键打包上述所有格式，导出后一键在访达中显示 |

<table>
  <tr>
    <td width="52%" valign="top">
      <img src="docs/images/v0.26.2/export-sheet.jpg" alt="重塑后的分享与导出画板弹窗" />
      <br/><sub>统一暖纸卡片、支持按分组筛选并显示卡片数，支持会议行动清单与全格式 ZIP 打包。</sub>
    </td>
    <td width="48%" valign="top">
      <img src="docs/images/v0.26.2/whats-new.jpg" alt="升级后自动更新说明卡" />
      <br/><sub>升级重启后首次打开自动展示本次更新要点，随时可在设置中回看更新日志。</sub>
    </td>
  </tr>
</table>

完整数据始终保存在本机文件夹中（`workspace.sqlite` + `assets/`），可通过「图谱与备份」导出完整项目副本，并在 macOS、Windows 与 Android 之间无缝共享。

---

## CLI 与 MCP

Living Atlas 随安装包附带本地命令行 `atlas` 与 `atlas mcp` stdio 服务（Windows/Linux 跨平台端另提供独立免 macOS 的 Rust 原生 `atlas-rs` 与 `atlas-rs mcp`，详见 [`cross-platform/README.md`](cross-platform/README.md)）：

1. **直接安装 `.zip` 发行版的用户（推荐）**：
   - 打开应用后进入 **`设置 (⌘,) → 外部 Agent 与 CLI`**，一键开启本地授权、复制现成的 MCP 客户端配置，并同步 `SKILL.md` 到 `~/.agents/skills/living-atlas-board/`。
   - 终端常用命令示例：
     ```sh
     atlas board list
     atlas board templates
     atlas board create --title "架构评审" --template system-design --apply
     atlas board sync --board <ID> --markdown spec.md --prune-protected --apply
     atlas board doctor
     atlas board diff --since <BATCH_ID>
     atlas board link list
     atlas widget install ./my-plugin.zip
     ```
2. **从源码仓库安装软链接与 Skill**：
   - 运行 `./Tools/安装外部CLI与Skill.sh "/Applications/Living Atlas.app"` 将 `atlas` 装入 `PATH`。

更多说明见 [画板 Agent 工作流 (SKILL.md)](Resources/Skills/living-atlas-board/SKILL.md) 与 [MCP 配置与插件开发](Resources/Plugins/README.md)。

---

## 从源码运行

### macOS 原生版（Swift 6.1+ / macOS 14+）

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio
./Tools/构建应用.sh
open "dist/Living Atlas.app"
```

- 运行测试：`./Tools/运行测试.sh`
- 核心模块：[图谱与存储 (`Sources/AtlasCore`)](Sources/AtlasCore) · [原生界面 (`Sources/LivingAtlas`)](Sources/LivingAtlas) · [CLI 与 MCP (`Sources/AtlasCLI`)](Sources/AtlasCLI)

### Windows / Android / Linux 跨平台版（Rust + Web + Tauri 2）

```sh
cd cross-platform
bash scripts/verify-all.sh
cargo run -p atlas-cli -- serve --workspace /path/to/atlas --qr
```

完整架构、Windows/Android 构建步骤、14 个原生 MCP 工具与 21 条 CLI 子命令见 [`cross-platform/README.md`](cross-platform/README.md)（[English](cross-platform/README.en.md)）。

---

## 致谢与开源协议

Living Atlas Studio 使用 [GRDB.swift](https://github.com/groue/GRDB.swift)、markdown-it、KaTeX 与 Mermaid，字体采用霞鹜文楷 Lite 与 Fira Code，画板手绘交互受到 Excalidraw 启发，跨平台桌面与移动壳采用 Tauri 2。

本项目基于 [MIT License](LICENSE) 开源。
