![Living Atlas 封面插画：一本展开的地图集，一行朱红色的划线沿折页分出两条路径](docs/images/living-atlas-cover.jpg)

# Living Atlas Studio

**Living Atlas 是一款本地优先的 macOS 非线性问答与阅读工具。** 把 PDF、Markdown、旧聊天和 AI 回答放在同一张画布上。选中一句话，可以沿着它问到底，也可以回到这里，从另一个角度再问一次。每条分支都保留出发时的原文。

**[下载 Mac 版](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)** · [安装与第一次追问](#安装与第一次追问) · [CLI 与 MCP](#cli-与-mcp) · [从源码运行](#从源码运行)

## 一句话可以有几个下文

![分叉示意：从「退潮后，灯塔与岸边之间露出了一条石路」分别追问「石路每天都会出现吗」和「过去的人怎样判断返程时间」](docs/images/one-source-two-questions.jpg)

读这本海岸手记时，你可以先沿着石路追问潮汐规律。如果回答提到了潮汐表，选中「潮汐表」就能往下问一层。等想起另一个问题，回到手记里的原句，另开一支去查灯塔守望人的返程记录。

- **回答还在生成，也能分叉。** 读到值得追究的一句就可以提问。此时引用的是已经出现的那段文字。后来停止、重试或得到了新版回答，旧问题依然指向当时的版本。
- **两份材料之间也能提问。** 把自己的笔记和一段原文连起来，选中这条关系，就能带着两端的依据问「我的解释和原文差在哪里？」发送前可以查看本次引用的材料。
- **从结论走回出处。** 在分支里点「回到引用的原文」，可以重新读到来源。PDF 保留页码和选区，Markdown 与历史回答保留被引用的版本。

## 从文档、旧聊天或空白画布开始

| 手上有什么 | 可以从哪里开始 |
| --- | --- |
| 一篇 PDF | 在页内划线、写批注或画墨迹，选中原句发问。扫描页没有文字层时，也可以框选一块区域作为引用。 |
| 一份 Markdown 或自己的笔记 | 导入已有文档，或在画布上直接写。边读边改、摘句提问，日后仍可打开摘录时的版本。 |
| 一段旧对话 | 导入 ChatGPT 导出包或粘贴聊天文本，预览并选择会话。从一条旧消息里摘出片段继续问，需要时返回原档核对上下文。 |
| 一个刚想到的问题 | 直接在空白画布提问，等读到有意思的回答，再决定从哪句话分叉。 |

![真实阅读界面：左页选中了 PDF 里关于进程结束的一句说明，右侧沿着它追问搜索页应恢复哪些数据](docs/images/read-and-ask.jpg)

图中问的是一个具体的工程问题：进程被系统终止后，搜索词和结果列表各该怎么恢复？左边是实验手册里的原句，右边是围绕它展开的回答，两边可以对照着读。

## 把积累下来的材料找回来

**本地图谱检索**可以查问题、回答和资料原文，也可以把历史版本纳入范围。记不起标题时，试着搜索还记得的半句话，从命中段落回到材料。配置模型后，还可以用自然语言描述要找的内容。

需要补充外部资料时，**外部研究**可以搜索公开网页、读取正文并选段提问。网页选段保留来源地址。已经积累了许多材料时，可以请 **AI 助手**提出分组或布局方案，先查看具体改动，再决定采用哪些。

## 在空间里组织和分享

![示例画板局部：潮下旧城的叙事段落、能力接力流程、观测台插图和触发条件表排在同一组](docs/images/board-detail.jpg)

在这张游戏设计示例里，顺着箭头可以读出「河豚上浮 → 虾拳破障 → 灯鱼引航」的玩法顺序，往下看就是每种能力的触发条件。画板能并排放置正文、图片、表格和流程图；你可以拖动、连线、多选对齐，也可以给同一个图谱建几张不同用途的画板。

要讲解一条路线，可以直接在画板上画箭头、加文字，或用会自行消退的激光笔。要把成果带走，**交互式 HTML** 可以在浏览器里平移缩放，**PDF 画册**可以按组翻页，**PNG** 适合取当前视野或某个分组，**Markdown** 则保留可继续编辑的规格文字。

<details>
<summary>查看手绘批注和助手改板的实际界面</summary>

![手绘批注：带排线的矩形与椭圆之间画有红色箭头，下方工具条可修改样式](docs/images/sketch-craft.png)

![画板助手：在当前画布旁查看助手提出的修改](docs/images/assistant-review.jpg)

</details>

## 安装与第一次追问

1. 从发行页下载以 `arm64.zip` 结尾的包，解压后把 **Living Atlas.app** 拖入「应用程序」。当前预览版支持 **Apple Silicon Mac，macOS 14 或更高版本**。应用采用本机签名，尚未经过 Apple 公证。[下载发行包](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) · [Apple 首次打开说明](https://support.apple.com/zh-cn/102445)
2. 按 `⌘N` 新建图谱，选一个本机文件夹。导入一份有文字层的 PDF，或新写一段 Markdown。
3. 按 `⌘,` 打开「模型与 AI」，选择受支持的模型 API、本机 Codex CLI 或 ChatGPT 账户。回到材料，选中一句话并点「追问」。收到回答后，再从回答里选一句试试。

**数据保存在你选择的项目目录里。** `workspace.sqlite` 存放图谱内容与布局，`assets/` 存放附件。使用在线模型时，问题和本次请求选用的上下文会发送到相应服务。换机继续编辑时，在「备份与恢复」导出完整图谱，在另一台 Mac 上恢复为副本。

## CLI 与 MCP

应用随附 `atlas`。先打开图谱，在「设置 → 外部 Agent 与 CLI」授权，再从终端查看当前工作区与画板。

```sh
"/Applications/Living Atlas.app/Contents/Helpers/atlas" workspace list
"/Applications/Living Atlas.app/Contents/Helpers/atlas" board list
```

外部 Agent 可以从 Markdown 创建画板、预览后续修订、调整分组并导出结果。在源码目录运行 `./Tools/安装外部CLI与Skill.sh "/Applications/Living Atlas.app"` 即可安装命令和建图 Skill。随后，`atlas mcp` 可作为 MCP stdio 服务接入客户端；本地命令插件也可以出现在 `⌘K` 命令面板里。[画板 Agent 工作流](Resources/Skills/living-atlas-board/SKILL.md) · [MCP 配置与插件开发](Resources/Plugins/README.md)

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
