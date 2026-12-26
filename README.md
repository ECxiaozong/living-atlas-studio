<div align="center">

# Living Atlas

**本地优先的非线性探究式超文本空间工作台**  
*把原文、提问、AI 回答、语义连线与手绘板书放在同一张可追溯的无限画板上*

[![Release](https://img.shields.io/github/v/release/ECxiaozong/living-atlas-studio?style=flat-square&color=2C4A5E)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-5C6B73?style=flat-square&logo=apple&logoColor=white)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6%20%7C%20SwiftUI%20%2B%20AppKit-B86B4B?style=flat-square&logo=swift&logoColor=white)](#架构与技术栈)
[![Local-First](https://img.shields.io/badge/Storage-Local--First%20SQLite-4A6B5D?style=flat-square)](#本地优先与开放生态)

[English](README.en.md) · [下载最新版](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) · [完整更新日志](CHANGELOG.md) · [跨平台与 Android](cross-platform/README.md)

<br/>

<img src="docs/screenshots/canvas-starter.png" alt="Living Atlas 空间画板与引用溯源示例" width="960" />

</div>

---

## 为什么做 Living Atlas？

传统的 AI 对话是一条越滚越长的线性消息流：追问一多就丢上下文，引用过的 PDF 或笔记一旦修改就再也找不到出处，AI 帮改东西也没法逐条预览或一键撤回。

**Living Atlas** 换了一种方式组织深度阅读、研究与思考：

- **非线性空间画板**：在 PDF 原文、Markdown 笔记或任意一段回答旁划词追问，直接长出可视化的知识分支，用分组和语义连线（支持、反驳、比较、依赖等）把零散念头织成图谱。
- **冻结来源，跨版本精准回源**：每一次提问都会冻结当时的原文片段与文档版本号。哪怕原文档后来大改甚至重排页码，点击「回到引用的原文」仍能精准定位并高亮当时那一句。
- **可控、可撤回的 AI 协作**：无论是右侧随行助手「噗噗」还是「AI 整理」，修改画板前都会先生成可读对照（Diff），由你勾选应用，并支持在「记录」页随时原子撤回。
- **真正本地优先，数据完全归你**：每个图谱都是一个独立文件夹（`workspace.sqlite` + `assets/`），离线可运行本地 CoreML 语义检索，支持导出 Obsidian Markdown 库、独立离线 HTML 与 GitHub 云同步。

---

## 核心功能一览

### 1. 无限空间画板、写作与知识图谱
- **多形态卡片、PDF 笔记分屏深读与一键摘录**：支持 PDF 原文、Markdown 笔记、AI 问答卡片、便签、图片、音视频与本地 HTML 预览卡；资料库支持 `⌥⌘S` **PDF + 笔记分屏工作台**（原生大纲目录侧栏、PDF 内 `⌘F` 搜索、页码直跳与 `⌥⌘I` 一键引文入笔），以及 `⌥⌘E` 一键「摘录为卡片」冻结历史版本锚点与可点击 `p.N` 回源胶囊；全工作台支持 `⇧⌘\` 沉浸专注模式。
- **Craft 级 Markdown 写作与行内 AI 写作伙伴**：所有编辑器共享 120 Hz 平滑光标、15 类 `/` 斜杠块、`⌘B/I/E/⇧⌘X/⇧⌘T` 快捷键、智能列表续行/缩进、选字悬浮格式条、图片粘贴直入资产库，以及 `⌘J` / `✨ AI` **行内 AI 写作伙伴**（6 项一键改写 + 自定义指令、本机/云端隐私透明标签、词与汉字级 Diff 预览、单步 `⌘Z` 替换或插入下方）。
- **跨画板反链、局部关系迷你图与邻域聚焦**：卡片头部一键打开统一「连接与反链」视图，内嵌可点击的放射状**局部关系迷你图**，汇总显式语义边、跨画板 `[[WikiLink]]` 反向链接、跨画板出现位置以及「未链接提及」一键转双链；按 `⌥⌘H` 启动画板 **1 跳 / 2 跳邻域聚焦**，并可直接对聚焦邻域一键发起「跨界类比」。
- **每日日志时间线与 60 Hz 密集概览**：随手记内置 30 天捕获密度条并支持 `⇧⌘D` 一键创建/打开当日日志卡幂等汇入今日随手记；拖拽与缩放卡片/分组呈现 Figma 级金色磁吸参考线与 `W × H` 标尺，演示模式支持 `G` 键总览网格，同屏 300 张卡片平移稳守 60 Hz。

### 2. 多模型接入、跨界类比综合与可控 AI 整理
- **零摩擦上手与真·本机模型直连**：内置免配模型即可探索的**示例图谱**；「设置 → 模型与 AI」提供 **DeepSeek / OpenAI / Anthropic / Gemini / Ollama（本机免密钥直连）** 一键预设与「测试并保存」，支持 ChatGPT 账户与本机 Codex CLI，凭据仅存于此 Mac 钥匙串。
- **多卡空间综合与「跨界类比」**：框选 2+ 张异构卡片即可一键发起「共识与分歧 / 结构化综述 / 行动清单 / 跨界类比（挖掘结构同构与“锁与钥匙”迁移洞见）/ 自定义提问」，实时流式渲染带 `[[双链]]` 引用的综述卡并自动建立语义连线（未配模型自动降级为离线结构化对比，支持一键重新综合与单步 `⌘Z` 撤回）。
- **意图预设 AI 整理 & 旧聊天迁移**：提供三档一键整理预设，先对照语义与空间虚影 Diff 再应用，随时在「记录」页原子撤回；支持拖入 ChatGPT 导出包（`.zip` / `.json`）或粘贴文本无损溯源。
- **离线多窗口语义检索**：内置本机 CoreML 中文语义向量与混合 RRF 排序，在搜索面板支持 `↑↓` 实时预览、`Return`/`⌘O` 直达来源与 `⌘↩` 原地追问。

<div align="center">
<img src="docs/screenshots/settings-models.png" alt="模型预设与安全配置" width="470" />
<img src="docs/screenshots/settings-plugins.png" alt="插件中心与扩展生态" width="470" />
</div>

### 3. 网课演播室与黑板教学（可选插件 `atlas-lecture-studio`）
普通用户默认零顶栏干扰；在「设置 → 插件」启用 **`atlas-lecture-studio`** 后，一键开启专业在线教学工作台：

- **铺卷、压感板书与多曲线函数作图**：支持拖入试卷 PDF/题图自动排题或一键打开「体验示例试卷」；内置 4 支自适应双主题压感笔、荧光笔、激光笔与 `⌥⌘G` 交互式向量函数作图（最多 3 条同屏曲线、自动二分求交点与零点/极值标注、渐近线断点）。
- **教师专属悬浮提词器（`⌥⌘T`）**：支持「讲授 / 解析」双页拆分、题号进度、`⌘+`/`⌘-`/`⌘0` 瞬时缩放、多模态视觉识图（黑板圈问、手写算式验算/提示与看图辅助）及无讲稿一键随堂备课卡。
- **双屏学生画面 & 板书回放讲义**：一键打开零教师控件泄露的学生投屏窗（实时直播/冻结）；下课导出带矢量板书的 PDF，或导出内置「播放板书推导」时序回放器（题号目录、键盘控速 `0.5×–4×`、暖夜深色切换与无控件打印）的离线 HTML 学生讲义。

<div align="center">
<img src="docs/screenshots/lecture-studio.png" alt="网课演播室与双屏直播" width="880" />
</div>

### 4. 本地优先与开放生态
- **命令行与 MCP 协议**：内置 `atlas` CLI 与 `atlas mcp` 服务，供外部 AI Agent 按授权读取、搜索、建卡、生成整理提案与撤回批次。
- **多格式分享与导出**：一键导出独立离线交互式 HTML（支持深色阅读、搜索与打印）、Obsidian Markdown 知识库（含 YAML Frontmatter 与 `[[WikiLinks]]`）、PNG 图集、PDF 合集，或开启手机局域网扫码预览与速记。
- **插件与多端同步**：通过官方 `atlas-github-sync` 插件基于 Git 仓库同步图谱与三方冲突对照，并可与 [跨平台 / Android 客户端](cross-platform/README.md) 共享同一仓库。

---

## 安装与使用

### 方式一：下载预编译版本（推荐 · macOS 14+ Apple Silicon）

1. 前往 [GitHub Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) 下载 `Living-Atlas-*-arm64.zip`。
2. 解压后将 `Living Atlas.app` 拖入 `/Applications`（「应用程序」文件夹）。
3. 由于当前开源发行版采用本机临时签名（暂未经过 Apple 公证），首次打开如遇 macOS 拦截提示，在终端执行一次以下命令即可正常使用：

```sh
xattr -cr "/Applications/Living Atlas.app"
open "/Applications/Living Atlas.app"
```

### 方式二：从源码构建

需要 macOS 14+ 与 Swift 6.1+ 工具链（首次构建将自动通过 SwiftPM 拉取锁定版本的 GRDB）：

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio
./Tools/构建应用.sh
open 'dist/Living Atlas.app'
```

按英文界面启动单次会话：

```sh
open -n 'dist/Living Atlas.app' --args -AppleLanguages '(en)'
```

---

## 常用快捷键

| 快捷键 | 功能 | 快捷键 | 功能 |
| --- | --- | --- | --- |
| `⌘K` | 打开命令面板与全局快速跳转 | `⌘L` | 打开 / 收起 AI 助手「噗噗」 |
| `⇧⌘O` | 打开画板大纲 | `⇧⌘M` | 显示 / 隐藏画板小地图 |
| `⇧⌘R` | 打开画板评审与健康体检 | `⇧⌘F` | 全文与语义检索当前图谱 |
| `⌥⌘C` | 快速捕获卡片 | `⌘0` / `1` | 全图适配 / 恢复 100% 缩放 |
| `⌘,` | 打开设置中心 | `⌘/` | 查看完整快捷键与手势速查 |

---

## 命令行（`atlas` CLI）与 MCP

在「设置 → 外部 Agent 与 CLI」中可一键安装 `atlas` 命令行与 Agent Skill，或直接运行仓库内封装脚本：

```sh
atlas workspace list
atlas board outline --format markdown
atlas search --query "状态恢复" --format markdown
atlas card create --title "新观察" --apply
atlas batch rollback --id <batch-id>
atlas mcp
```

带 `--apply` 的写操作默认只输出预览，所有已应用批次均支持通过 `batch_id` 原子撤回。详见 `atlas --help` 与 [画板协作指南](Resources/Skills/living-atlas-board/SKILL.md)、[网课授课指南](Resources/Skills/living-atlas-lecture/SKILL.md)。

---

## 自定义阅读主题

可在 `~/Library/Application Support/Living Atlas/theme.json` 覆盖纸面色彩与阅读/代码字体（重启生效，删除即恢复默认）：

```json
{
  "version": 1,
  "colors": { "paper": "#F5F5F3", "ink": "#272727", "selection": "#BBD2E5" },
  "fonts": { "code": "Menlo-Regular" }
}
```

支持的颜色字段：`paper`、`inset`、`ink`、`secondaryInk`、`line`、`accent`、`selection`（`#RRGGBB`）；字体字段支持已安装字体的 PostScript 名称（`reading`、`code`）。

---

## 架构与技术栈

```text
living-atlas-studio/
├── Sources/
│   ├── AtlasCore/        # SQLite (GRDB) 持久化、版本回源、本地 CoreML 语义检索、导出与同步引擎
│   ├── AtlasIPC/         # 本机 IPC 协议与共享双语资源
│   ├── AtlasCLI/         # `atlas` 命令行与 MCP Server
│   └── LivingAtlas/      # macOS 原生 SwiftUI + AppKit 空间画板、PDFKit/WebKit 阅读器与网课模块
├── Tests/                # AtlasCoreTests、LivingAtlasTests、NativeFlowTests 自动化测试套件
├── Resources/Skills/     # 面向外部 AI Agent 的 SKILL.md 协作规范
├── Tools/                # 构建、签名、文案校验、自动化测试与 UI 烟测脚本
└── cross-platform/       # 跨平台桌面端与 Android 客户端（Tauri / Rust / Web）
```

---

## 开发、校验与文档

```sh
# 校验中英双语文案键、占位符与术语一致性
python3 Tools/校验文案.py

# 运行测试套件（自动加载 Swift Testing 宏插件）
./Tools/运行测试.sh --filter AtlasCoreTests
./Tools/运行测试.sh

# 打包签名应用并校验双语资源
./Tools/构建应用.sh
```

- 完整版本变更记录见 [CHANGELOG.md](CHANGELOG.md)
- 测试覆盖与验收说明见 [coverage.md](coverage.md) 与 [progress.md](progress.md)
- 内置字体 **霞鹜文楷（LXGW WenKai Lite）** 与 **Excalifont** 均遵循 SIL OFL-1.1 协议，压感笔迹参考 Perfect Freehand（[许可声明](Sources/LivingAtlas/Resources/perfect-freehand-LICENSE.txt)）。
