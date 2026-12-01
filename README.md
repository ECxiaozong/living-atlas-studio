![Living Atlas 封面插画：一本展开的地图集，一行朱红色的划线沿折页分出两条路径](docs/images/living-atlas-cover.jpg)

# Living Atlas Studio

**Living Atlas 是一款本地优先的 macOS 空间白板。** 在同一张可缩放的画布上，你可以读 PDF、从一句回答分出几条追问，也可以把整份 Markdown 设计稿展开成带图片、表格和流程图的方案板。问题保留来处，卡片可以重新编排，整张板还能导出成别人用浏览器就能打开的网页。

**[下载 Mac 版](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)** · [安装与第一次追问](#安装与第一次追问) · [CLI 与 MCP](#cli-与-mcp) · [从源码运行](#从源码运行)

[非线性问答](#从同一句话分头追问)　[阅读与聊天迁移](#把文档和旧聊天带进来)　[检索与外部研究](#找回材料和查阅网页)　[画板与文档同步](#从设计稿到空间画板)　[编辑与手绘](#编辑连线和手绘)　[助手与评审](#助手改板与评审待办)　[导出与备份](#分享成品或带走整个图谱)

## 从同一句话分头追问

![分叉示意：从「退潮后，灯塔与岸边之间露出了一条石路」分别追问「石路每天都会出现吗」和「过去的人怎样判断返程时间」](docs/images/one-source-two-questions.jpg)

选中海岸手记里的「退潮后，灯塔与岸边之间露出了一条石路」，你可以一边查潮汐规律，一边查守望人的返程记录。任何一支回答里遇到值得细读的词，都可以就地再问一层。

![运行中的北岬手记画板：同一条回答分别连到石路出现规律和守望人返程时间两个问题](docs/images/v0.26.1/branching.jpg)

图中每张子卡都带着自己引用的那句话。**回答还在生成时就能选句分叉**，停止或重新生成后，旧分支仍指向当时读到的版本。也可以选中两份材料之间的关系，带着两端的依据提问，在发送前查看本次引用了什么。

*本文实机图截自 macOS 发行版 v0.26.1（build 261）。北岬手记是演示项目，问答和助手提案使用示例内容。*

## 把文档和旧聊天带进来

**PDF 与 Markdown 可以并排读。** 下图左边是灯塔手记，高亮留在 PDF 原页。右上是围绕「远端那块白石」的追问，右下是自己写的值守笔记。点回答上的引文可以回到对应页和选区，引用过的笔记也能回到当时的版本。

![PDF 原页的黄色高亮、引用它的回答，以及画布上打开的 Markdown 笔记](docs/images/v0.26.1/reading-desk.jpg)

PDF 支持页内高亮、划线、文字批注和墨迹。没有文字层的扫描页可以框选区域提问。Markdown 既可导入也可直接写，段落、代码和表格能和问答放在同一处阅读。

**从旧聊天接着问。** 导入 ChatGPT 导出包、会话文件，或直接粘贴文本。先预览要带进图谱的会话，再从原消息里选段。下面这次导入保留了四条消息的角色、顺序和版本，日后还可以打开原档核对上下文。

![聊天导入窗口显示北岬展览会话、四条原消息、角色与版本](docs/images/v0.26.1/chat-import.jpg)

## 找回材料和查阅网页

**本地搜索**能查问题、回答和材料正文。比如只记得「石路」，搜索结果会列出出现过这个词的段落。可以打开来源，也可以直接引用命中片段提问。搜索范围可包含历史版本。配置模型后，还可以用自然语言描述要找的内容。

![搜索石路后的命中列表、原句预览，以及打开来源和引用提问的操作](docs/images/v0.26.1/local-search.jpg)

**外部研究**用于查公开网页、读取正文并保留来源地址。已有网页摘录时，也可以粘贴正文，选段提问或收藏到图谱。图中保留了 NOAA 原网页的地址与摘录。[示例原文](https://oceanservice.noaa.gov/facts/tides.html)

![外部研究窗口里的 NOAA 页面地址、手动粘贴的潮差定义和收藏入口](docs/images/v0.26.1/web-research.jpg)

## 从设计稿到空间画板

一份展陈草案可以展开成多个分组。缩小时看「登岛动线」「观测站」「夜航与灯号」之间的位置，右下的缩略图可以快速漫游。顶部几个标签分别放问题地图、原文和展签排版，都属于同一图谱。按 `⌘K` 输入卡片名或分组名可以直接跳过去，也能在这里找操作命令。

![展陈草案总览，六个分组、多个画板标签和右下缩略图同时可见](docs/images/v0.26.1/board-overview.jpg)

拉近「候潮的半小时」，能读到一路相连的说明卡、建筑图版和展签表格。卡片支持图片、列表、表格、Mermaid 流程图及中文行内 Markdown。正文可选霞鹜文楷或现代黑体，代码用等宽字体排版。

![展陈分组近景，候潮说明分别连到观测站立面图和展签清单](docs/images/v0.26.1/board-detail.jpg)

**设计稿改了，可以只同步选中的变更。** 第二稿新增了展签、修改了白石的说明，也删去了一道留题。预览把新增、更新和待核对条目分别列出，更新项可以对照旧文和新文，再勾选要应用的部分。

![同步画板结构预览，含新增展签、远端白石的旧文和新文，以及待核对的留题](docs/images/v0.26.1/document-sync.jpg)

## 编辑、连线和手绘

用 `⌘V` 放入文字、列表、图片或网址，用 `⌘D` 复制所选卡片。从卡片四边的连接点拖向另一张卡就能连线，再调整方向、颜色和线型。框选多张卡后，浮动工具条提供边缘对齐、居中和等距分布。图中选中的是三张同排展签。

![近岸石阶、远端白石和岬角观测站三张展签被框选，正上方显示对齐和分布工具条](docs/images/v0.26.1/board-alignment.jpg)

打开画笔工具条，用 `P` 自由画、`R` 画框、`O` 画圆、`A` 画箭头、`T` 写标注。图版上圈出的排线椭圆和箭头会留在画板里，适合边讲边改。演示时只想临时指出一处，用 `L` 激光笔，轨迹会自行消退。

![实机手绘工具条展开，观测站立面被交叉排线椭圆圈出，红箭头指向图版](docs/images/v0.26.1/sketch.jpg)

## 助手改板与评审待办

右侧 AI 助手有「问答」和「改画板」两种模式。可以针对整板提问，也可以选中某张卡，把讨论限定在它的内容上。在「改画板」里提出「补一张岸线对照卡，再加一条核对图注的便签」，会先看到两项可勾选的改动。确认后应用，也可以撤销。

![北岬画板的助手侧栏预览新增子卡和便签，并提供应用到画板按钮](docs/images/v0.26.1/assistant-edits.jpg)

评审时可以把疑问、风险和待办直接钉在对应卡片上。点待办会定位到原处，能看到它指的是哪张图、哪段文字。这里的「补一张面向海岸的立面图」就挂在观测站图版上。评审结束可以标记解决，或复制、导出会议纪要。

![观测站图版上的待修改标记、对应说明，以及右侧待处理和已解决列表](docs/images/v0.26.1/meeting-review.jpg)

## 分享成品，或带走整个图谱

| 要带走什么 | 选用的格式 |
| --- | --- |
| 一张能在浏览器里平移、缩放、查阅的画板 | 单文件交互 HTML |
| 按分组翻阅的画册 | 多页 PDF |
| 当前视野、选中的分组或整套分组图 | PNG，超大分组可拆页 |
| 可继续编辑或交给编程助手的规格 | Markdown |

![发行版的分享与导出窗口，列出图集、PDF、交互网页、单张 PNG 和 Markdown，并可逐组选择](docs/images/v0.26.1/export.jpg)

如果想在另一台 Mac **接着编辑**，从「图谱与备份」导出完整项目。图谱的内容和布局存在 `workspace.sqlite`，附件在 `assets/`，恢复备份会新建副本。使用在线模型时，本轮提问与选用的上下文会发往相应服务。

![图谱备份与恢复界面中的完整备份、恢复副本与本机恢复点](docs/images/v0.26.1/backup.jpg)

## 安装与第一次追问

1. 从发行页下载以 `arm64.zip` 结尾的包，解压后把 **Living Atlas.app** 拖入「应用程序」。当前预览版支持 **Apple Silicon Mac，macOS 14 或更高版本**。应用采用本机签名，尚未经过 Apple 公证。[下载发行包](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) · [Apple 首次打开说明](https://support.apple.com/zh-cn/102445)
2. 按 `⌘N` 新建图谱，选一个本机文件夹。导入一份有文字层的 PDF，或新写一段 Markdown。
3. 按 `⌘,` 打开「模型与 AI」，选择受支持的模型 API、本机 Codex CLI 或 ChatGPT 账户。回到材料，选中一句话并点「追问」。收到回答后，再从回答里选一句试试。

## CLI 与 MCP

应用随附 `atlas`。先打开图谱，在「设置 → 外部 Agent 与 CLI」授权，再从终端查看当前工作区与画板。

```sh
"/Applications/Living Atlas.app/Contents/Helpers/atlas" workspace list
"/Applications/Living Atlas.app/Contents/Helpers/atlas" board list
```

外部 Agent 可以从 Markdown 创建画板、预览后续修订、调整分组并导出结果。在源码目录运行 `./Tools/安装外部CLI与Skill.sh "/Applications/Living Atlas.app"` 即可安装命令和建图 Skill。随后，`atlas mcp` 可作为 MCP stdio 服务接入客户端。本地命令插件也可以出现在 `⌘K` 命令面板里。[画板 Agent 工作流](Resources/Skills/living-atlas-board/SKILL.md) · [MCP 配置与插件开发](Resources/Plugins/README.md)

![设置内的 MCP 配置复制按钮与本地命令插件入口](docs/images/v0.26.1/agent-mcp.jpg)

## 从源码运行

项目使用 Swift、SwiftUI、AppKit 和 SQLite，需要 Swift 6.1 或更高版本的 macOS 工具链。首次构建会下载锁定版本的 GRDB。

```sh
git clone https://github.com/ECxiaozong/living-atlas-studio.git
cd living-atlas-studio
./Tools/构建应用.sh
open 'dist/Living Atlas.app'
```

运行测试用 `./Tools/运行测试.sh`。阅读代码可以从 [图谱与存储](Sources/AtlasCore)、[原生界面](Sources/LivingAtlas) 或 [CLI](Sources/AtlasCLI) 入手。报告问题时，请附上应用版本、macOS 版本和复现步骤。[提交 Issue](https://github.com/ECxiaozong/living-atlas-studio/issues)

Living Atlas 使用 GRDB.swift、markdown-it、KaTeX 和 Mermaid，采用霞鹜文楷 Lite 与 Fira Code。画板的手绘交互受到 Excalidraw 启发。
