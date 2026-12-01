<p align="center">
  <img src="docs/images/living-atlas-cover.jpg" alt="Living Atlas 封面插画：一本展开的地图集，一行朱红色的划线沿折页分出两条路径" width="100%" />
</p>

<h1 align="center">Living Atlas Studio</h1>

<p align="center">
  <strong>本地优先的 macOS 空间白板与知识图谱工作室</strong><br/>
  在同一张可缩放的暖纸画布上读 PDF、从一句回答分头追问、将整份 Markdown 设计稿展开为空间画板，并让「噗噗」或外部编码 Agent 与你协作。
</p>

<p align="center">
  <a href="https://github.com/ECxiaozong/living-atlas-studio/releases/latest">
    <img src="https://img.shields.io/github/v/release/ECxiaozong/living-atlas-studio?style=flat-square&color=2A4C5D&label=Download" alt="Latest Release" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-4A6070?style=flat-square" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.1%2B-C68B46?style=flat-square" alt="Swift 6.1+" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-4E7061?style=flat-square" alt="MIT License" />
  </a>
</p>

<p align="center">
  <a href="#快速下载与首次打开"><strong>快速下载与安装</strong></a> ·
  <a href="#噗噗统一侧栏与评审待办">噗噗协作与本地工具</a> ·
  <a href="#分享导出与完整备份">无损导出与分享</a> ·
  <a href="#cli-与-mcp">CLI 与 MCP</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="#从源码运行">从源码运行</a>
</p>

---

## 快速下载与首次打开

1. **下载最新版**：前往 [GitHub Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) 下载 `Living-Atlas-x.y.z-arm64.zip`（支持 **Apple Silicon Mac，macOS 14 或更高版本**）。
2. **安装到应用程序**：解压后将 **`Living Atlas.app`** 拖入「应用程序（`/Applications`）」文件夹。
3. **首次打开解除拦截**（因预览版采用本机签名、尚未购买 Apple 开发者公证，直接双击可能会被 macOS 提示“已损坏”或“无法验证开发者”，在终端执行一次即可正常打开）：

```sh
xattr -cr "/Applications/Living Atlas.app"
open "/Applications/Living Atlas.app"
```

4. **开始使用**：
   - 按 `⌘N` 新建图谱并选择一个本机文件夹（全部内容本地保存在 `workspace.sqlite` 与 `assets/` 中）；
   - 导入一份 PDF、粘贴一段 Markdown，或直接按 `⌘L` 呼出右侧 **「噗噗」**；
   - 如需接入大模型，按 `⌘,` 打开「模型与 AI」，支持 OpenAI 兼容 API、本机 **Codex CLI** 或 **ChatGPT 账户**；不配模型也能使用画板编辑、手绘和离线无损导出。

> **自动更新与更新日志**：应用内置检查更新与 SHA-256 校验下载，下载新版本前可预览改动内容，升级重启后首次打开会自动展示本次更新说明（完整记录见 [CHANGELOG.md](CHANGELOG.md)）。

---

## 核心亮点一览

| 场景 | Living Atlas 能做什么 |
| :--- | :--- |
| **非线性研究与追问** | 从文档或回答里的任意一句话就地分出多条追问，每张子卡保留来源与历史版本，回答生成中即可选句分叉 |
| **Markdown 设计画板** | 把长设计稿展开为带分组、图片、自适应表格与 Mermaid 流程图的无限空间画板，支持一键切换状态标签与增量同步 |
| **通用交互插件生态** | 在「设置 → 插件」管理本地插件（`atlas-widget-v1`），原生支持命令动作、画板原位轻量试玩、弹窗舞台与**左侧常驻全屏工作台**（`keepAlive` 秒切不销毁），自带文件桥与坐标批注闭环 |
| **「噗噗」真 Agent 侧栏** | 按需读长卡全文、跨画板与文档检索、读批注与手绘贴纸、生成可勾选且 `⌘Z` 可撤销改板方案，并采用冻结目录 + 追加前缀设计大幅提升 Prompt Cache 命中率 |
| **多格式无损分享与一键全包** | 支持单独导出或「全部格式打包」（文件夹 / `.zip` 压缩包），一次输出 Markdown 文档（含图片目录、Mermaid、表格、评审与贴纸）、离线交互 HTML、分组高清 PNG 图集与多页 PDF 画册 |
| **本地优先 & Agent 友好** | 单文件夹 SQLite 图谱，自带 `atlas` CLI 与 `atlas mcp` stdio 服务，支持局部高清截图、插件协议自检与外部 Agent 协作 |

---

## 噗噗统一侧栏与评审待办

右侧侧栏由吉祥物 **「噗噗」** 负责——**没有繁琐的「问答 / 改画板」模式切换**，所有讨论、本地工具和画板改动提案都在同一条清晰的时间线里完成：

- **零幻觉原生本地工具（离线可用）**：直接输入「导出成 markdown」「导出 html / pdf / png」或「定位到核心循环」，噗噗会直接调用本地无损引擎生成导出卡片（支持一键保存 `.md`、复制全文或跳转导出面板），绝不让大模型截断胡编；
- **统一问答与可撤销改板**：长代码行在窄侧栏内自动软换行、绝不裁切；需要改板时直接提出要求，噗噗会在同一条对话里给出可勾选的修改预览卡，确认应用后仍可随时 `⌘Z` 一键撤销。

![噗噗统一侧栏：同一时间线内的离线无损 Markdown 导出工具卡与窄栏自动换行代码块](docs/images/v0.26.2/pupu-unified.jpg)

<table>
  <tr>
    <td width="44%" valign="top">
      <img src="docs/images/v0.26.2/pupu-export-card.jpg" alt="噗噗离线原生导出卡片" />
      <br/><sub>输入「导出成 markdown」离线触发零幻觉原生工具卡，一键保存或复制无损文档。</sub>
    </td>
    <td width="56%" valign="top">
      <img src="docs/images/v0.26.1/meeting-review.jpg" alt="评审待办与标记定位" />
      <br/><sub>评审时可将疑问、风险和待办直接钉在卡片上，点击即可定位原处并导出会议纪要。</sub>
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
      <br/><strong>多分组总览与流畅缩放</strong><br/><sub>支持多画板标签、缩略图导航、`⌘K` 快速跳转，并针对百卡超密画板专门优化缩放与拖拽帧率。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/board-detail.jpg" alt="卡片图文表格与流程图近景" />
      <br/><strong>富文本、图片、表格与 Mermaid</strong><br/><sub>支持霞鹜文楷与现代黑体切换，代码使用 Fira Code 排版。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/document-sync.jpg" alt="Markdown 增量结构同步预览" />
      <br/><strong>设计稿增量对比同步</strong><br/><sub>原稿更新后按新增、修改、待核对逐条对照，仅勾选需要同步的部分。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/v0.26.1/sketch.jpg" alt="手绘工具条与激光笔标注" />
      <br/><strong>对齐连线、手绘草图与激光笔</strong><br/><sub>框选对齐分布、`⌘V` 粘贴图文网址，以及 Excalidraw 风格单键切换（`P/X/7` 画笔、`K/L` 激光笔、`R/O/A/T/E` 图形与橡皮擦）。</sub>
    </td>
  </tr>
</table>

---

## 分享导出与完整备份

| 导出格式 | 适用场景 |
| :--- | :--- |
| **Markdown 文档**（适合 AI / 归档） | 无损导出完整结构、图片目录、Mermaid、表格、已砍项与评审结论，可直接复制或交给 Coding Agent |
| **单文件交互网页（HTML）** | 发给同事用浏览器直接离线平移、缩放与搜索整张画板 |
| **按分组清晰图集（PNG 文件夹）** | 自动按分组输出高清 Retina 图集，超大分组自动拆页 |
| **多页设计画册（PDF）** | 按分组逐页翻阅汇报 |
| **选中分组 / 当前视野（单张 PNG）** | 快速复制或保存局部截图 |

<table>
  <tr>
    <td width="52%" valign="top">
      <img src="docs/images/v0.26.2/export-sheet.jpg" alt="重塑后的分享与导出画板弹窗" />
      <br/><sub>统一暖纸卡片、支持按分组筛选并显示卡片数，导出后支持一键「在访达中显示」。</sub>
    </td>
    <td width="48%" valign="top">
      <img src="docs/images/v0.26.2/whats-new.jpg" alt="v0.26.2 升级后自动更新说明卡" />
      <br/><sub>升级重启后首次打开自动展示本次更新要点，随时可在设置中回看更新日志。</sub>
    </td>
  </tr>
</table>

完整数据始终保存在本机文件夹中（`workspace.sqlite` + `assets/`），可通过「图谱与备份」导出完整项目副本并在另一台 Mac 无缝恢复。

---

## CLI 与 MCP

Living Atlas 随安装包附带本地命令行 `atlas` 与 `atlas mcp` stdio 服务，方便 Claude Code、Codex 等外部 Agent 直接读写你的设计画板：

1. **直接安装 `.zip` 发行版的用户（推荐）**：
   - 打开应用后进入 **`设置 (⌘,) → 外部 Agent 与 CLI`**，一键开启本地授权、复制现成的 MCP 客户端配置，并同步 `SKILL.md` 到 `~/.agents/skills/living-atlas-board/`。
   - 终端可直接调用随包命令：
     ```sh
     "/Applications/Living Atlas.app/Contents/Helpers/atlas" workspace list
     "/Applications/Living Atlas.app/Contents/Helpers/atlas" board list
     ```
2. **从源码仓库安装软链接与 Skill**：
   - 可运行 `./Tools/安装外部CLI与Skill.sh "/Applications/Living Atlas.app"` 将 `atlas` 装入 `PATH`。

更多说明见 [画板 Agent 工作流 (SKILL.md)](Resources/Skills/living-atlas-board/SKILL.md) 与 [MCP 配置与插件开发](Resources/Plugins/README.md)。

---

## 从源码运行

项目采用原生 **Swift / SwiftUI / AppKit / SQLite (GRDB)** 构建，需要 **macOS 14+** 与 **Swift 6.1+** 工具链：

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio
./Tools/构建应用.sh
open "dist/Living Atlas.app"
```

- 运行测试：`./Tools/运行测试.sh`
- 核心模块：[图谱与存储 (`Sources/AtlasCore`)](Sources/AtlasCore) · [原生界面 (`Sources/LivingAtlas`)](Sources/LivingAtlas) · [CLI (`Sources/AtlasCLI`)](Sources/AtlasCLI)
- 反馈问题：请附上应用版本号、macOS 版本与复现步骤前往 [GitHub Issues](https://github.com/ECxiaozong/living-atlas-studio/issues) 提交。

---

## 致谢与开源协议

Living Atlas Studio 使用 [GRDB.swift](https://github.com/groue/GRDB.swift)、markdown-it、KaTeX 与 Mermaid，字体采用霞鹜文楷 Lite 与 Fira Code，画板手绘交互受到 Excalidraw 启发。

本项目基于 [MIT License](LICENSE) 开源。
