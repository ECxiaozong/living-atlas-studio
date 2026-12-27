<div align="center">

# Living Atlas

**本地优先的非线性探究式超文本工作空间**  
*以「涌现式乘法设计」连接原始文献、空间卡片、跨界类比与主动回忆知识锁*

[![Release](https://img.shields.io/github/v/release/ECxiaozong/living-atlas-studio?style=flat-square&color=2C4A5E)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-5C6B73?style=flat-square&logo=apple&logoColor=white)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6%20%7C%20105k%20LOC%20Native-B86B4B?style=flat-square&logo=swift&logoColor=white)](#架构与技术栈)
[![Local-First](https://img.shields.io/badge/Storage-Local--First%20SQLite%20%2B%20CoreML-4A6B5D?style=flat-square)](#本地优先开放生态与-cli--mcp)
[![Tests](https://img.shields.io/badge/Tests-200%20Suites%20%7C%2060%20Hz%20300--Card-C59A45?style=flat-square)](#实测工程指标)

[English](README.en.md) · [下载最新版 (v0.74.0)](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) · [完整更新日志](CHANGELOG.md) · [跨平台与 Android](cross-platform/README.md)

<br/>

<img src="docs/screenshots/canvas-starter.png" alt="Living Atlas 空间画板与版本化引用溯源" width="960" />

</div>

---

## 为什么做 Living Atlas？

在深度阅读论文、系统学习新学科或推进复杂研究时，线性 AI 对话与割裂的笔记工具会暴露三个结构性瓶颈：

1. **线性对话割裂了全局自注意力**：追问一分叉，上下文就开始串扰膨胀，早期洞察被淹没在消息流里，你很难把不同领域的碎片放在同一视野里互相照亮。
2. **引文一旦改版就断链**：在 PDF 阅读器复制原句、粘贴进聊天框、再抄回笔记软件——原文只要增删页码或修订草稿，就再也找不到当年提问时的精确版本与上下文。
3. **黑盒 AI 整理与多工具孤岛**：要么放任 AI 静默改写笔记失去掌控感，要么在白板、数据库、闪卡、图谱与文献管理软件之间来回搬运同一份资料。

**Living Atlas** 用纯原生 macOS（Swift 6 / SwiftUI / AppKit / PDFKit / SQLite / CoreML）重塑深度思考工作流：

| 对比维度 | 通用线性 AI 对话 | Obsidian / Heptabase | Notion / Craft | NotebookLM | **Living Atlas** |
| --- | :---: | :---: | :---: | :---: | :---: |
| **非线性空间分支追问** | 线性消息流 | 白板卡片（非原生分支问答） | 文档/块级页面 | 单栏对话 | **无限空间画板 + 原地并行分支** |
| **跨版本冻结引文回源** | 无版本锚点 | 易随文档修改失效 | 无 PDF 页级锚点 | 云端来源摘要 | **不可变快照 + PDF 物理页/锚点精准回源** |
| **多视角零冗余透镜** | 无 | 依赖社区插件拼装 | 独立数据库孤岛 | 无 | **同一份卡片实时投影为画板 / 表格 / 看板 / 图谱 / 知识锁** |
| **跨界类比与可控 AI** | 直接输出文本 | 第三方插件直接覆写 | 行内 AI（云端绑定） | 固定格式综述 | **行内 AI Diff + 跨界类比 + 桥接雷达 + 事务级安全撤回** |
| **本地优先与离线能力** | 纯云端 | 本地文件（偏关键词搜索） | 云端为主 | 纯云端 | **本地 SQLite + CoreML 混合语义检索 + 本机 Ollama 免密直连** |

---

## 涌现式乘法设计：4 个原语，零数据孤岛

Living Atlas 刻意避免“加法堆功能”的臃肿设计，而是围绕 **4 组正交基础原语**彼此相乘，让每一份知识只需记录一次，就能在不同认知视角下自然涌现新价值：

```mermaid
flowchart LR
    A["1. 不可变来源与空间卡片\nPDF 冻结锚点 · Markdown · 问答 · 随手记"] <--> B["2. 三类解耦关系网\n真实来源边 · 分组归属 · 语义边 & 跨画板 [[双链]]"]
    A <--> C["3. 零冗余多视角透镜\n60 Hz 画板 · 表格/看板 ⌥⌘B · 邻域 ⇧⌘H · 桥接雷达 ⇧⌘G"]
    B <--> C
    C <--> D["4. 可控 AI 与主动内化\n行内 AI ⌘J · 跨界类比 · 知识锁复习 ⌥⌘R · 今日日志 ⇧⌘D"]
    A <--> D
```

- **PDF 冻结摘录 × 知识锁（`⌥⌘E` → `⌥⌘R`）**：选中论文原句一键建卡并上锁；间隔复习时按 `⌘O` 直接一跳回到当年高亮的 PDF 原页与空间邻域，彻底告别孤立背闪卡。
- **全图谱语义桥接雷达 × 跨界类比（`⇧⌘G` → Analogy Spark）**：结合词法标签与本机 **CoreML 句向量余弦相似度**，即便零关键词重叠也能在跨画板、跨分组间自动发现隐含结构同构的远距离「桥接对」，一键激发**跨界类比**并写回可追溯连线。
- **拓扑路径成文 × 分屏精写（`路径成文` → `⌥⌘S` / `⌘J`）**：框选画板卡片、邻域聚焦或表格多选，按有向因果边与父子拓扑序自动组装为完整 Markdown 长文草稿（保留 `[[双链]]`、`{{填空}}` 与去重 APA 参考文献），一键进入 PDF + 笔记分屏工作台配合行内 AI 精修。
- **表格/看板 × 实时空间画板（`⌥⌘B`）**：无需维护第二份数据库——拖拽看板卡片改状态或换分组，实时原子更新空间画板（单步 `⌘Z` 撤回）；表格内多选卡片可直接发起跨界类比或路径成文。
- **随手记 × 每日日志 × 到期知识锁 × 媒体时间戳（`⇧⌘D` / `[04:12]`）**：30 天捕获热力卡记录灵感节奏，`⇧⌘D` 一键打开当日日志卡并列出跨画板到期知识锁 `[[双链]]`；在卡片或视频剧场记录 `[04:12]` 时间戳芯片，点击直跳本板音视频原秒点。

<div align="center">
<img src="docs/screenshots/atlas-graph-radar.png" alt="全图谱语义桥接雷达与跨画板流金桥接弧" width="960" />
<br/><br/>
<img src="docs/screenshots/board-kanban.png" alt="零冗余表格与语义色看板视图" width="474" />
<img src="docs/screenshots/knowledge-locks.png" alt="典藏卡片式知识锁主动回忆复习" width="474" />
</div>

---

## 核心功能一览

### 1. 无限空间画板、版本化回源与 60 Hz 引擎
- **原地分支追问与冻结来源**：在 PDF 原文、Markdown 笔记或任意 AI 回答旁划词追问，自动冻结 `PDFAnchor` / 文本快照与 `material_manifest_json` 上下文清单，防止分支串扰；即使原文档改版重排页码，点击引用仍精准回溯历史版本。
- **三类边解耦与跨画板反链图谱**：严格分离「真实追问来源」「区域分组」与「后验语义关系（支持/反驳/比较/依赖）」；卡片头部 O(1) 连接徽章一步直开统一「连接与反链」面板，内嵌**放射状局部关系迷你图**、跨画板 `[[WikiLink]]` 反向链接、「同时出现在其他画板」及「未链接提及」一键转双链。
- **Figma 级磁吸排布与密集概览**：拖拽与缩放实时呈现金色磁吸参考线、等距微标与 `W × H` 尺寸胶囊（按住 `⌘` 自由脱离）；支持一键「整齐网格」「脉络树」、聚光灯 `#标签` 组合筛选与 `⇧⌘H` **1 跳 / 2 跳邻域聚焦**；GPU 合批 `DenseOverview` 搭配异步后台图谱索引，300 卡画布平移稳守 60 Hz。

### 2. 深度阅读与精写工作台
- **PDF + 笔记分屏深读工作台（`⌥⌘S`）**：左侧原生 PDF 深度阅读器内置 **`PDFDocument.outlineRoot` 大纲目录侧栏**、**非阻塞异步 `⌘F` 页内搜索**与**页码直跳胶囊**；选中原文按 `⌥⌘E` 一键「摘录为卡片」带可点击 `p.N` 回源胶囊，或按 `⌥⌘I` 一键将格式化块引用与页码插入右侧活跃笔记。
- **Craft 级 Markdown、交互牌记大纲、全图谱反链与行内 AI 写作伙伴（`⌘J`）**：全编辑器共享 120 Hz 平滑光标、16 类 `/` 斜杠结构化块（含 `/cloze` 知识锁填空、Callout、LaTeX 公式、Mermaid、表格、折叠块等）、`⌘B/I/E/⇧⌘X/⇧⌘T/⇧⌘M`（一键包裹 `{{填空}}`）快捷键、智能列表续行与图片粘贴直入内容寻址资产库；独立笔记工作台底部自带**典藏交互牌记栏**（中英字数、阅读时长，点击 `[[双链]]` / `{{填空}}` / `[mm:ss]` 微标或大纲标题即刻按精确 UTF-16 偏移循环跳转并闪烁高亮，另有暖金 **「反向链接（`← N`）」** 浮窗一键回跳全图谱引用卡片），预览模式自动浮现暖金 **「填空自测」** 开关；选字按 `⌘J` 呼出**行内 AI 写作伙伴**，内置 8 项一键改写（润色/精简/扩写/中英互译/通俗解释/修正语法/**生成填空 `{{概念}}`**/**提炼要点**）+ 自定义指令、**本机/云端透明隐私标签**、词与汉字级 LCS Diff 预览及单步 `⌘Z` 替换/插入下方。
- **沉浸专注模式（`⇧⌘\`）与媒体时间戳（`[04:12]` / `⌘T`）**：一键收起顶栏、左侧导航栏与侧边列表，进入纯粹的暖纸读写心流；在音频卡播放栏或视频剧场按 `⌘T` 一键生成关联原媒体的 `[mm:ss]` 时间戳笔记卡，点击即可直跳原秒点。

<div align="center">
<img src="docs/screenshots/split-reading-studio.png" alt="PDF + 笔记分屏深读与路径成文长文工作台" width="960" />
<br/><br/>
<img src="docs/screenshots/writing-studio-colophon.png" alt="笔记工作台实时牌记、双链/填空/时间戳计数与标题大纲" width="474" />
<img src="docs/screenshots/template-gallery.png" alt="可视大区蓝图芯片画板模板库" width="474" />
</div>

### 3. 零冗余多视角透镜、主动回忆与学术导出
- **表格与看板双视图（`⌥⌘B`）**：对画板真实卡片提供 6 维排序、即时搜索与重置筛选、表头「全选当前结果」批量联动、行内改状态、按状态/分组拖拽看板、可点击 `#标签` 快筛胶囊、列尾快速建卡，以及按当前筛选结果一键复制 **GFM Markdown 表格**或 **RFC 4180 CSV**。
- **知识锁主动回忆（`⌥⌘R`）**：内置离线 SM-2+ / FSRS-lite 间隔调度，支持 `⌥⌘C` 速记与菜单栏随手记自动识别 `{{填空}}` 一键入锁、一键锁定当前画板全部填空卡、批量锁定，以及一键导出折叠式 **Markdown 复习单**与 **Anki 2.1+ `.tsv` 闪卡组**（同步支持 `atlas board recall --format markdown|anki`）。
- **全图谱桥接雷达（`⇧⌘G`）**：后台毫秒级布局整个图谱的全部画板（360 节点仅 1.54 ms），交互画布配合定制分段轨「桥接发现 / 核心枢纽 / 孤岛卡片」三栏雷达与 CoreML 离线语义增强徽章，并对外开放 **8 项只读 CLI / MCP 涌现工具**：`atlas board summary`（全图谱与画板仪表盘汇总）、`atlas board bridges`、`atlas board recall`（`--format json|markdown|anki`）、`atlas board essay`、`atlas board table`（`--format json|markdown|csv`）、`atlas board citations`（`--format json|apa|mla|chicago|bibtex`）、`atlas board journal`（`--format json|markdown`）与 `atlas board backlinks`（`--card | --writing | --title`）。
- **学术引用与多格式分享（`⇧⌘E`）**：自动读取 PDF 元数据（含已解锁加密 PDF 与摘录卡去重）、冻结网页与笔记，一键生成 **APA / MLA / Chicago / BibTeX** 并导出 `references.bib`；另支持独立离线交互式 HTML（含 `{{填空}}` 一键 **「填空自测」(`C`)** 翻牌复习与 `[mm:ss]` 时间戳排版）、Obsidian Markdown 库（含 `recall_locked: true` 与 `[[WikiLinks]]`）、PNG/PDF 图集、演示模式 `G` 键总览网格及局域网手机扫码预览。

### 4. 可控 AI 协作、隐私透明与插件生态
- **多模型直连与本机 Ollama 零密钥**：内置免配模型即可探索的**示例图谱**；提供 **DeepSeek / OpenAI / Anthropic / Gemini / Ollama（本机回环地址免密直连）** 一键预设与「测试并保存」，支持 ChatGPT 账户与本机 Codex CLI，密钥仅存于此 Mac 钥匙串。
- **三档意图 AI 整理 & 旧聊天无损迁移**：先展示语义与画布虚影 Diff，经四重本地校验与用户勾选后再单事务提交，支持「记录」页随时冲突检测并原子撤回；支持导入 ChatGPT 导出包（`.zip` / `.json`）保留完整消息溯源。
- **完全离线 CoreML 混合语义检索**：结合 SQLite FTS5 与多窗口最大池化 CoreML 中文句向量做加权 RRF 融合，零数据上传即可自然语言召回。

<div align="center">
<img src="docs/screenshots/settings-models.png" alt="多模型预设与安全配置" width="470" />
<img src="docs/screenshots/settings-plugins.png" alt="插件中心与按需启停生态" width="470" />
</div>

### 5. 网课演播室与黑板教学（可选插件 `atlas-lecture-studio`）
日常画板保持零冗余干扰；在「设置 → 插件」按需启用 **`atlas-lecture-studio`** 后，解锁完整理工科在线教学工作台：

- **自适应压感板书与多曲线函数作图**：支持拖入试卷 PDF/题图自动排题或一键体验离线 3 题样卷；内置 6 色深浅双主题 WCAG AA 自适应油墨、压感笔、激光笔与 `⌥⌘G` 向量函数作图（最多 3 条同屏曲线、自动二分求交点/零点/极值、渐近线断点保护）。
- **教师悬浮暗色毛玻璃提词器（`⌥⌘T`）**：支持「讲授 / 解析」双页拆分、`⌘+`/`⌘-`/`⌘0` 字号缩放、多模态视觉识图（黑板圈问、手写算式核验与随堂助教）；支持一键开启零教师控件泄露的学生投屏窗，以及导出自带**「播放板书推导」时序回放器**（题号目录、键盘控速 `0.5×–4×`、暖夜深色与无控件打印）的离线 HTML / 矢量 PDF 讲义。

<div align="center">
<img src="docs/screenshots/lecture-studio.png" alt="网课演播室交互黑板与数学作图" width="600" />
<img src="docs/screenshots/lecture-teleprompter.png" alt="教师悬浮毛玻璃双页提词器" width="320" />
</div>

---

## 实测工程指标

以下指标均在 Apple Silicon（macOS）真实工程自动化测试中实测测得：

| 维度 | 实测指标 | 说明 |
| --- | --- | --- |
| **300 卡片画布平移帧间隔 (p95)** | **16.73 ms**（CPU 绘制中位数 14.07 ms） | 贴合 60 Hz 垂直同步，平移输入处理 p95 `0.32 ms` |
| **全图谱 360 节点后台布局** | **1.54 ms** | 脱离 `@MainActor` 计算，自适应防标签重叠，主线程零卡顿 |
| **离线中文混合语义检索（留出集）** | **Top-1 83.3% · MRR 0.8981 · 34.3 ms** | FTS5 + CoreML 多窗口最大池化 RRF，Top-5 命中率 100% |
| **代码与自动化验证规模** | **322 源文件（105,600+ 行）· 194 测试文件（46,000+ 行）** | 中英双语 3,774 词条 100% 键对齐，CLI/MCP 100% 命令对齐，深浅主题 WCAG AA/AAA 校验通过 |

---

## 安装与快速上手

### 方式一：下载预编译版本（推荐 · macOS 14+ Apple Silicon）

1. 前往 [GitHub Releases](https://github.com/ECxiaozong/living-atlas-studio/releases/latest) 下载最新 `Living-Atlas-*-arm64.zip`。
2. 解压后将 `Living Atlas.app` 拖入 `/Applications`（「应用程序」文件夹）。
3. 开源发行版当前采用本机临时签名（暂未经过 Apple 公证），首次打开如遇 macOS 安全拦截，在终端执行一次清除隔离属性即可：

```sh
xattr -cr "/Applications/Living Atlas.app"
open "/Applications/Living Atlas.app"
```

### 方式二：从源码构建

需要 macOS 14+ 与 Swift 6.1+ 工具链（首次构建将通过 SwiftPM 自动拉取锁定版本的 GRDB）：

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

## 快捷键速查

| 类别 | 快捷键 | 功能 | 快捷键 | 功能 |
| --- | --- | --- | --- | --- |
| **核心导航** | `⌘K` | 命令面板与全局跳转 | `⇧⌘F` | 全图谱混合语义检索 |
| | `⇧⌘O` | 画板大纲 | `⇧⌘\` | 沉浸专注模式（Zen Focus） |
| **涌现透镜** | `⌥⌘B` | 表格与看板双视图 | `⇧⌘G` | 全图谱桥接雷达 |
| | `⇧⌘H` | 1 跳 / 2 跳邻域聚焦 | `⌥⌘R` | 知识锁主动回忆复习 |
| **阅读写作** | `⌥⌘S` | PDF + 笔记分屏深读 | `⌥⌘E` / `⌥⌘I` | PDF 摘录为卡片 / 引文入笔 |
| | `⌘J` | 行内 AI 写作伙伴 | `⌘F` | PDF 异步页内查找 |
| **记录与协作** | `⇧⌘D` | 今日日志（汇入随手记） | `⌘L` | 打开 / 收起随行助手「噗噗」 |
| | `⇧⌘E` | 分享与学术引用导出 | `G` / `⇧⌘P` | 演示总览网格 / 开始演示 |
| **帮助与设置** | `⌘,` | 设置中心 | `⌘/` | 完整快捷键与手势速查 |

---

## 本地优先、开放生态与 CLI / MCP

每个图谱都是一个自包含的本地目录（`workspace.sqlite` + 内容寻址 `assets/`），无专有云锁死。在「设置 → 外部 Agent 与 CLI」可一键安装 `atlas` 命令行与 Agent Skill：

```sh
atlas workspace list
atlas board outline --format markdown
atlas board bridges --semantic --limit 10
atlas board recall --due-only --format anki
atlas board essay --title "架构复盘"
atlas search --query "状态恢复" --format markdown
atlas card create --title "新观察" --apply
atlas batch rollback --id <batch-id>
atlas mcp
```

所有带 `--apply` 的写操作默认只输出预览，且每个已提交批次均可通过 `batch_id` 原子撤回。详见 [画板协作指南](Resources/Skills/living-atlas-board/SKILL.md) 与 [网课授课指南](Resources/Skills/living-atlas-lecture/SKILL.md)。通过官方插件 `atlas-github-sync` 还可基于 Git 仓库与 [跨平台 / Android 客户端](cross-platform/README.md) 进行三方冲突可控的多端同步。

### 自定义阅读主题

在 `~/Library/Application Support/Living Atlas/theme.json` 中可覆盖纸面色彩与字体（重启生效，删除恢复默认）：

```json
{
  "version": 1,
  "colors": { "paper": "#F5F5F3", "ink": "#272727", "selection": "#BBD2E5" },
  "fonts": { "code": "Menlo-Regular" }
}
```

---

## 架构与技术栈

```text
living-atlas-studio/
├── Sources/
│   ├── AtlasCore/        # SQLite (GRDB) 版本化持久化、锚点回源、CoreML 语义检索、图谱分析、知识锁与学术引用引擎
│   ├── AtlasIPC/         # 本机 IPC 协议与共享双语资源
│   ├── AtlasCLI/         # `atlas` 命令行与 `atlas mcp` stdio 服务
│   └── LivingAtlas/      # macOS 原生 SwiftUI + AppKit 空间画板、PDFKit/WebKit 阅读器、多透镜视图与网课模块
├── Tests/                # AtlasCoreTests、LivingAtlasTests、NativeFlowTests（176 个自动化测试文件）
├── Resources/Skills/     # 面向外部 AI Agent 的 SKILL.md 协作规范
├── Tools/                # 构建、签名、双语文案校验、自动化测试与 UI 验收脚本
└── cross-platform/       # 跨平台桌面端与 Android 客户端（Tauri / Rust / Web）
```

---

## 开发与校验

```sh
# 校验中英双语文案键、占位符与术语一致性
python3 Tools/校验文案.py

# 运行测试套件（自动加载 Swift Testing 宏插件）
./Tools/运行测试.sh --filter AtlasCoreTests
./Tools/运行测试.sh

# 打包签名应用并校验双语资源
./Tools/构建应用.sh
```

- 完整版本变更记录见 [CHANGELOG.md](CHANGELOG.md) · 测试覆盖与工程进度见 [coverage.md](coverage.md) 与 [progress.md](progress.md)
- 内置字体 **霞鹜文楷（LXGW WenKai Lite）** 与 **Excalifont** 遵循 SIL OFL-1.1 协议，压感笔迹算法参考 Perfect Freehand（[许可声明](Sources/LivingAtlas/Resources/perfect-freehand-LICENSE.txt)）。
