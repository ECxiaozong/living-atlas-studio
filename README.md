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

### 1. 无限空间画板与阅读工作台
- **多形态卡片同屏协作**：支持 PDF 原文、Markdown 笔记、AI 问答卡片、便签、图片、视频/音频与本地 HTML 预览卡；双击图片或 Mermaid 流程图可进入全分辨率只读灯箱。
- **无缝阅读与批注**：在「资料库」通过左侧目录快速切换多份 PDF 与 Markdown 笔记，支持拖拽导入；Markdown 切入预览即自动提交版本，立即可高亮、划线、文字批注与选句追问。
- **大规模画板流畅导航**：采用 GPU 合批密集概览（`DenseOverview`）、交互式画板小地图（`⇧⌘M`）、画板大纲（`⇧⌘O`）与全图/阅读位置往返，同屏 300 张卡片平移稳守 60 Hz 帧率。
- **全局随手记**：菜单栏与全局快捷键随时记下灵感与图片，一键送入当前画板。

### 2. 多模型接入与可控 AI 整理
- **零摩擦上手**：内置免配模型即可探索的**示例图谱**；「设置 → 模型与 AI」提供 **DeepSeek / OpenAI / Anthropic / Gemini / Ollama（本机）** 一键预设，也支持 ChatGPT 账户与本机 Codex CLI，凭据仅存于此 Mac 钥匙串。
- **AI 整理意图预设**：提供「理顺布局 / 归类与连线 / 深度梳理」三档一键整理，先对照差异再应用，拒绝“黑盒乱改”。
- **旧聊天迁移**：直接拖入 ChatGPT 导出包（`.zip` / `.json`）或粘贴文本，将历史对话转化为可溯源的画板卡片。
- **离线多窗口语义检索**：内置本机 CoreML 中文语义向量与混合 RRF 排序，按记得的大意即可召回相关片段，同时保留短词与代码精确查找。

<div align="center">
<img src="docs/screenshots/settings-models.png" alt="模型预设与安全配置" width="470" />
<img src="docs/screenshots/settings-plugins.png" alt="插件中心与扩展生态" width="470" />
</div>

### 3. 网课演播室与黑板教学（可选插件 `atlas-lecture-studio`）
普通用户默认零顶栏干扰；在「设置 → 插件」启用 **`atlas-lecture-studio`** 后，一键开启专业在线教学工作台：

- **铺卷与压感板书**：支持直接拖入试卷 PDF 或题目截图自动排题并预留演算区，支持 4 支自定义压感笔、荧光笔、激光笔、一键撤销与框选复制。
- **教师专属悬浮提词器（`⌥⌘T`）**：支持「讲授 / 解析」双页拆分、题号进度、LaTeX 多行公式渲染与无讲稿一键生成随堂备课卡，并内置圈问、查板书、AI 辅助画图。
- **双屏学生画面 & 课后讲义**：一键打开零教师控件泄露的学生投屏窗（支持实时直播/冻结切换）；下课后自动汇总讲授进度或自由板书统计，一键导出带板书的 PDF / HTML 学生讲义。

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
