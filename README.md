# Living Atlas Studio

> **本地优先的 AI 协同无限画布与空间知识工作台**
>
> 把笔记、PDF、决策卡片、手绘批注与围绕原文的 AI 追问放进同一张可缩放的立体画布。所有数据以 `workspace.sqlite` 保存在你的本机文件夹中，天然支持外部 AI Agent 通过内置 CLI 与 MCP 协议协同建图。

<p align="center">
  <a href="https://github.com/ECxiaozong/living-atlas-studio/releases/latest">
    <strong>⬇️ 下载最新版安装包（macOS Apple Silicon · v0.26.0）</strong>
  </a>
  &nbsp;·&nbsp;
  <a href="https://github.com/ECxiaozong/living-atlas-studio/releases">全部版本与更新日志</a>
  &nbsp;·&nbsp;
  <a href="Resources/Skills/living-atlas-board/SKILL.md">Agent Skill 说明</a>
</p>

![Living Atlas 无限画布总览](docs/images/board-overview.jpg)

---

## 快速安装（macOS Apple Silicon）

1. 前往 [**Releases 最新版本页**](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) 下载 **`Living-Atlas-0.26.0-arm64.zip`**。
2. 双击解压，将 **`Living Atlas.app`** 拖入「应用程序（`/Applications`）」文件夹。
3. 首次启动：当前版本采用本机签名（未经 Apple 付费公证）。如果 macOS 提示「无法验证开发者」或「已损坏」，请在终端执行一次去隔离命令后直接双击打开：

```sh
xattr -cr "/Applications/Living Atlas.app"
```

或在「系统设置 → 隐私与安全性」底部点击「仍要打开」（详见 [Apple 官方说明](https://support.apple.com/zh-cn/102445)）。

> **系统要求**：macOS 14.0+，Apple Silicon（M1 / M2 / M3 / M4）。后续新版本可直接在应用内「设置 → 软件更新」一键检查并自动更新。

---

## 核心特性

### 1. 流畅的无限画布与空间白板
- **120Hz 级流畅缩放与平移**：支持百卡级大型方案板、自动避让排版、地域泳道分组与概览鸟瞰视图。
- **高效编辑交互**：智能 `⌘V` 粘贴路由（纯文本 / 列表 / Markdown / 截图）、`⌘D` 快捷复制、多选 8 项对齐与等距分布、卡片四边锚点连线与连线样式面板。
- **精细中文排版**：内置开源双字重 **霞鹜文楷 Lite**（`Regular` + `Medium`）与代码字体 **FiraCode**，支持设置内一键切换「霞鹜文楷 / 现代黑体」，并针对中文标点优化行内 Markdown 粗体、斜体、代码与彩色标签胶囊。

### 2. Excalidraw 级手绘草图与演示批注

![Excalidraw 级矢量手绘与样式工具栏](docs/images/sketch-craft.png)

- **完整矢量手绘工具栏**：点击右下角画笔或快捷键唤起，支持 `P` 压感渐细自由画笔、`R` 双笔迹手绘矩形、`O` 手绘椭圆、`A` 箭头、`T` 原位文字标注、`E` 连续擦除与 `L` 激光笔（2.5 秒渐隐荧光拖尾，演讲模式可用且不污染画布数据）。
- **所选即所改**：支持单击选中、拖拽移动、四角缩放 / 箭头端点拖拽、`Shift` 正方形/正圆/45° 约束、4 种矿物墨色、3 档线宽与 **空心 / 实心 / `-41°` 交叉排线（Hachure）** 填充，并原生接入 `⌘Z / ⇧⌘Z` 撤销栈。

### 3. 围绕原文的 AI 问答与版本回源
- **原生 PDF / Markdown 阅读与选句追问**：拖选任意原文段落直接追问，答案支持 Markdown、代码高亮、KaTeX 数学公式与 Mermaid 图表。
- **跨版本精确回源**：每个分支都记录提问当时的原文快照与页码，点击「回到引用的原文」即可精准定位历史版本。
- **灵活的模型接入**：按 `⌘,` 打开设置，支持 OpenAI 兼容 API（如 DeepSeek 等）、ChatGPT 账户授权或本机已登录的 Codex CLI；本机中文语义检索完全离线可用。

### 4. 多格式导出与无损分享
- **交互式单文件 HTML**：保留手绘矢量层、彩色标签胶囊、便利贴层级、无损自适应文字/表格排版，自动将大尺寸不透明配图压缩为高质量 JPEG，方便团队直接用浏览器查阅。
- **高质量 8-bit PNG / PDF 快照**：画布与手绘批注一并高清导出，体积轻巧。
- **Agent Markdown 规格书**：一键导出结构化 Markdown 规格文档，方便继续喂给 AI 编码工具或归档。

### 5. 面向 AI Agent 的本地 CLI、MCP 与插件扩展
- **内置 `atlas` CLI 与 `atlas mcp`**：支持 Claude Code、Codex、Cursor 等外部 Agent 直接读取当前画板、创建/更新卡片、批量排版、截图巡检。
- **一键安装本机 CLI 与 Agent Skill**：
  ```sh
  ./Tools/安装外部CLI与Skill.sh
  ```
- **本地插件目录**：支持在 `~/.living-atlas/plugins` 扩展自定义命令（详见 [Resources/Plugins/README.md](Resources/Plugins/README.md)）。

---

## 从源码构建

需要 macOS 14+ 与包含 Swift 6.1+ 的 Xcode 或 Command Line Tools（首次构建会自动拉取锁定版本的 `GRDB.swift`）。

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio

# 构建并签名 Living Atlas.app
./Tools/构建应用.sh

# 启动应用
open 'dist/Living Atlas.app'
```

运行自动化测试套件：

```sh
./Tools/运行测试.sh
```

---

## 项目结构

```text
living-atlas-studio/
├── Sources/
│   ├── AtlasCore/      # 存储引擎（SQLite/GRDB）、排版/导出/快照、手绘模型、AI 请求与自动更新
│   ├── AtlasIPC/       # 本地 CLI 与主程序通信协议、MCP 工具定义
│   ├── AtlasCLI/       # `atlas` 命令行与 `atlas mcp` stdio 服务
│   └── LivingAtlas/    # macOS 原生 SwiftUI + AppKit 无限画布、手绘层与阅读器界面
├── Resources/
│   ├── Skills/         # 面向外部 AI Agent 的 `living-atlas-board` Skill
│   └── Plugins/        # 本地插件扩展说明
├── Tests/              # 核心与原生交互自动化测试
└── Tools/              # 构建、测试、文案校验与 CLI/Skill 安装脚本
```

---

## 开源致谢

- 字体：**LXGW WenKai Lite（霞鹜文楷轻便版）**（SIL OFL 1.1）、**FiraCode**（SIL OFL 1.1）
- 数据库与渲染：**GRDB.swift**、**markdown-it**、**KaTeX**、**Mermaid**
- 交互灵感：手绘笔触、交叉排线与激光笔手感致敬开源项目 **Excalidraw**
