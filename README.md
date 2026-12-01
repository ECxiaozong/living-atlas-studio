# Living Atlas Studio

Living Atlas 是一款本地优先的 macOS 空间白板。你可以把一份策划案铺成画板，在 PDF 原句旁继续追问，也可以把评审用的整张图导出给组员。卡片的位置可以反复调整，提问时引用的材料版本仍能找回。

**[下载 Mac 版](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)**　·　[安装与首次打开](#安装与首次打开)　·　[接入外部-agent](#接入外部-agent)　·　[从源码运行](#从源码运行)

![从总览看示例画板的分组、分支与空间布局](docs/images/board-overview.jpg)

## 安装与首次打开

1. 在[最新发行页](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)的 **Assets** 中下载名称以 `arm64.zip` 结尾的安装包。当前 Mac 版要求 macOS 14 或更高版本、Apple Silicon 芯片。
2. 解压，把 **Living Atlas.app** 拖入「应用程序」后打开。预览包使用本机签名，尚未经过 Apple 公证。如果 macOS 提示无法验证开发者，核对下载来源后，可按 [Apple 的首次打开说明](https://support.apple.com/zh-cn/102445)操作。
3. 按 `⌘N` 新建一个图谱并选择本机文件夹。已有项目可用 `⌘O` 打开。一个图谱可以包含多张画板，适合把总览、子系统和会议记录放在一起。

## 做一张可评审的策划板

在画布粘贴一段文字或一张截图，先写下想讨论的问题，再把证据摆到旁边。下面的「潮下旧城」示例把叙事段落、三步能力接力图、观测台插图和触发条件表放在同一组。总览用于找位置，拉近后能直接读卡片。

![潮下旧城分组近景，左侧是叙事和能力流程，右侧是观测台插图，下方是触发条件表](docs/images/board-detail.jpg)

| 想做的事 | 在画布上的操作 |
| --- | --- |
| 放入材料 | 用 `⌘V` 粘贴文字、列表、网址或图片，或从「新建」添加材料 |
| 排齐一组方案 | 多选卡片，使用浮动工具条对齐边缘或等距分布 |
| 补一条关系 | 从卡片边缘的连接点拖向目标卡，再设置方向或线型 |
| 找回刚才的位置 | 从「缩放与视图」进入概览，随后选「返回阅读视图」 |
| 找到材料或命令 | 按 `⌘K`，输入卡片名、分组名或操作名称 |

![选中三张便签后，浮动工具条提供对齐与等距排布](docs/images/align-cards.jpg)

## 从原文继续问

打开 PDF 或已保存的 Markdown，选中一句话，点「追问」并输入问题。后续可以从回答里的另一句话分叉，也能用「回到引用的原文」查看提问时的页码和版本。下面是专注阅读中的一次选句问答，左侧保留被引段落，右侧显示该问题的回答。

![PDF 原句被标亮，右侧显示与这段材料关联的问题和回答](docs/images/read-and-ask.jpg)

按 `⌘,` 打开「模型与 AI」，可选择受支持的 API、本机 Codex CLI 或 ChatGPT 账户。画板和附件存放在本机。使用在线模型时，本次请求选用的问题和上下文会发往所选服务。

## 在会议中批注，或请助手改板

打开画笔工具条后，用 `P` 自由画、`R` 画框、`O` 画椭圆、`A` 画箭头、`T` 加文字。要在演示时临时指出一处细节可用 `L` 激光笔，轨迹会自行消退。要留下修改意见，则用普通笔迹或文字。

![画布上的手绘形状、排线与所选对象的样式工具条](docs/images/sketch-craft.png)

也可以选中要讨论的卡片，打开右侧 AI 助手，说明希望怎样调整。编辑画板时会先看到变更预览，可检查涉及的卡片，再决定是否应用。

![右侧助手列出拟议改动，左侧同时保留所选卡片与上下文](docs/images/assistant-review.jpg)

## 把成果交给组员

| 组员需要什么 | 选择的格式 |
| --- | --- |
| 用浏览器平移、缩放、查阅整板 | 单文件交互网页（HTML） |
| 在会议里逐页讲解分组 | 多页 PDF 画册 |
| 把某张图放进文档或幻灯片 | 当前视野、选中分组或分组分页 PNG |
| 继续修改规格文字或交给编程助手 | Markdown 规格文档 |

![分享与导出画板窗口，可以选择格式、分组及当前视野](docs/images/export.jpg)

画板位于你选定的项目目录。`workspace.sqlite` 保存内容和布局，`assets/` 保存附件。要在另一台 Mac 继续编辑，请使用完整项目备份；HTML、PDF 与 PNG 适合交付阅读。

## 接入外部 Agent

先打开目标图谱，在「设置 → 外部 Agent 与 CLI」检查本机连接与该图谱的授权。下载版内置 `atlas`，可以直接列出当前工作区和画板。

```sh
"/Applications/Living Atlas.app/Contents/Helpers/atlas" workspace list
"/Applications/Living Atlas.app/Contents/Helpers/atlas" board list
```

如果已克隆本仓库，可运行 `./Tools/安装外部CLI与Skill.sh "/Applications/Living Atlas.app"` 安装命令和建图 Skill。随后用 `atlas --help` 查看命令，或以 `atlas mcp` 启动 MCP stdio 服务。[画板 Agent 工作流](Resources/Skills/living-atlas-board/SKILL.md) · [MCP 配置与本地插件](Resources/Plugins/README.md)

## 从源码运行

准备支持 Swift 6.1 或更高版本的 macOS 工具链，首次构建会下载锁定版本的 GRDB。

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio
./Tools/构建应用.sh
open 'dist/Living Atlas.app'
```

运行测试使用 `./Tools/运行测试.sh`。领域模型和 SQLite 存储在 `Sources/AtlasCore`，原生界面在 `Sources/LivingAtlas`，本机通信协议和命令行入口分别在 `Sources/AtlasIPC`、`Sources/AtlasCLI`。

Living Atlas 使用 GRDB.swift、markdown-it、KaTeX 和 Mermaid，并采用霞鹜文楷 Lite 与 Fira Code。手绘工具的交互受 Excalidraw 启发。
