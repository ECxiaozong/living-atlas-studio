# Living Atlas · 更新记录 / Changelog

## v0.74.0（2026-12-27）

### 多画板切换栏待复习角标与画板管理/来源精读弹窗典藏精修 / Multi-Board Due-Recall Badges & Archival Board / Source Sheets Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 多画板切换栏待复习微标 / Multi-Board `CanvasSwitcher` Due-Recall Badges | 多画板切换栏（`CanvasSwitcher`）为存在待复习知识锁的画板标签实时叠加暖金数字微标，跨画板切换时一眼识别哪些画板有知识锁等待主动回忆。 | Added live warm-gold Knowledge Locks due-count badges directly on multi-board `CanvasSwitcher` tabs so you can spot boards awaiting active recall across your Atlas at a glance. |
| 画板管理与来源精读弹窗典藏精修 / Archival Craft for `CanvasEditorSheet` & Source Reader Sheets | 全面升级新建/重命名/删除画板弹窗以及搜索原件、冻结网页来源精读弹窗：引入 `AtlasCompassEmblem` 徽章、1.5pt 古铜顶线、定制 `AtlasSwitchStyle` 拨动开关（彻底告别系统蓝勾选框）、暖金焦点输入槽、赤陶危险确认按钮与内凹精读容器。 | Upgraded `CanvasEditorSheet` (Create/Rename/Delete) plus the Search Origin and Frozen Web Source reader sheets with `AtlasCompassEmblem` headers, 1.5pt antique-brass top hairlines, bespoke `AtlasSwitchStyle`, gold-focused inputs, terracotta destructive confirmations, and recessed reading wells. |

## v0.73.0（2026-12-27）

### 第 8 项只读涌现 CLI/MCP 工具 `board.summary` 与画板大纲知识锁筛选 / Headless `board.summary` Dashboard Tool & Outline Knowledge Locks Filter

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 无头全局仪表盘 `atlas board summary`（`board_summary`） / Headless `board.summary` CLI & MCP Tool | 新增第 8 项只读涌现外部智能体工具 `atlas board summary [--canvas ID] [--format json\|markdown]`（MCP `board_summary`）：单次调用即可聚合全图谱画板数、文档数、卡片/区域/连线/未解决批注、填空覆盖率、知识锁复习进度与高频标签。 | Added the 8th read-only emergent agent tool `atlas board summary [--canvas ID] [--format json\|markdown]` (MCP `board_summary`) returning a single-call workspace & board dashboard covering boards, documents, cards, regions, links, open reviews, cloze coverage, Knowledge Locks stats, and top tags. |
| 画板大纲（`⇧⌘O`）知识锁徽标与快筛 / Board Outline (`⇧⌘O`) Knowledge Locks Badge & Filter | 画板大纲为已入锁卡片叠加暖金盾徽，并在搜索栏右侧新增动态「知识锁 N」筛选胶囊（仅在存在锁卡时呈现，且支持仅复制筛选后的知识锁大纲 Markdown）；同步在快捷键面板（`⌘/`）补齐图谱搜索（`⇧⌘F`）。 | Added warm-gold Knowledge Lock shield icons on locked card rows and a dynamic **Locked N** filter pill inside Board Outline (`⇧⌘O`, preserving filtered Markdown copy), plus documented `⇧⌘F` Atlas Search in the `⌘/` shortcuts sheet. |

## v0.72.0（2026-12-27）

### 空间聚焦栏「含填空 / 知识锁」快筛与卡片关系浮窗一键入锁 / Spatial Study Spotlight (Cloze & Knowledge Locks) & Relations Popover Lock Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 空间聚焦栏主动回忆快筛 / Spatial Study Spotlight Filters (`Cloze` & `Locked`) | 在空间画板聚焦栏新增暖金「含填空」与「知识锁」动态筛选胶囊（仅在画板存在对应卡片时呈现计数）：一键淡出非学习卡片、点亮全部填空或已入锁卡片，并用 `↑/↓` 顺次聚焦巡检。 | Added dynamic warm-gold **Cloze** (`{{...}}`) and **Locked** (Knowledge Locks) toggle pills directly inside the Board Spotlight bar — dimming non-study cards to reveal your spatial recall coverage and stepping through cards with `↑/↓`. |
| 卡片关系浮窗一键入锁与紧凑排布 / `CardRelationsPopover` Knowledge Lock & Vertical Craft | 在卡片关系浮窗顶栏新增暖金知识锁盾徽开关（查看双向链接、未链接提及与邻域星图时可直接锁定/解锁），并修复短关系列表的顶部对齐自适应高度。 | Added a warm-gold 1-click Knowledge Lock shield toggle to `CardRelationsPopover`'s header bar alongside top-aligned vertical auto-sizing so short relation lists render cleanly with zero dead space. |

## v0.71.0（2026-12-27）

### 全图谱搜索一键入知识锁与主动回忆会话流转精修 / Search-to-Recall 1-Click Knowledge Locking & Active Recall Session Fluidity

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 图谱搜索直达知识锁（`⌘L`） / Search-to-Recall 1-Click Locking (`⌘L`) | 在图谱搜索（`⇧⌘F`）右侧预览栏新增暖金 `{{填空}}` 盾徽与一键「加入知识锁 / 移出知识锁」（`⌘L`）按钮：无需离开搜索即可跨画板为命中的任意卡片开启或取消间隔重复知识锁，关闭搜索后自动同步画板角标。 | Added warm-gold `{{cloze}}` shield badges and 1-click **Lock / Unlock for Recall** (`⌘L`) directly inside Atlas Search (`⇧⌘F`) preview results — arming or disarming any matched card across any board without leaving search and syncing board badges immediately on dismiss. |
| 主动回忆「跳过（`S`）」与会话精修 / Recall Session Skip (`S`), Unlock & Remaining Pill | 升级知识锁（`⌥⌘R`）主动回忆界面：卡片右上角由裸数字升级为「剩余 N 张」典藏圆角徽标；底部新增「跳过 · `S`」（将当前卡片轮转到队列末尾且不改写 SRS 间隔）与「移出知识锁」快捷操作。 | Upgraded Knowledge Locks (`⌥⌘R`) review stage with a framed `N left` archival counter pill, non-destructive `Skip · S` deferral to the back of the session queue (without mutating SRS intervals), and a 1-click mid-session Unlock control. |

## v0.70.0（2026-12-27 · 里程碑版本 / Milestone）

### 笔记预览「填空自测」实时进度与青灰完成态，及全栈零瑕疵里程碑 / Live In-App Study Cloze Progress in `WritingDesk` & Full-Stack Milestone

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 笔记预览填空自测实时进度 / Live In-App Study Cloze Progress | 为 `WritingPreview` 新增 `clozeProgress` 桥接回调，使笔记工作台预览态的「填空自测」胶囊实时显示揭示进度（`填空自测 · 1/3`），并在全部答出后转为青灰 `checkmark.circle.fill` 完成徽章，与离线 HTML 分享板达成 100% 统一体验。 | Added `clozeProgress` bridge callback from `WritingPreview` to `WritingDesk` so the Preview Study Cloze pill displays live `revealed/total` counts and transitions to a sage-green `checkmark.circle.fill` badge once every blank is recalled — 100% aligned with offline HTML exports. |
| v0.70.0 全栈里程碑健康巡检 / v0.70.0 Full-Stack Milestone Verification | 全量 `AtlasCoreTests` + `LivingAtlasTests`（246 项核心测试）及 Wave V–AZ 全部涌现/美学/CLI/MCP/WebKit 套件 100% 通过（196 个测试文件、4.6 万余行测试代码），3,780 组双语词条零违例，Apple Silicon Release 构建零警告。 | Full-stack milestone verification passing across `AtlasCoreTests`, `LivingAtlasTests` (246 core tests), and all Wave V–AZ emergent/craft/CLI/MCP/WebKit suites (196 test files, 3,780 aligned bilingual keys, 0 Release warnings). |

## v0.69.0（2026-12-27）

### 离线 HTML 分享板填空自测进度计数与典藏古铜顶线 / Offline HTML Study Cloze Progress Counter & Archival Brass Masthead

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 离线 HTML 填空自测进度与完成态 / Live Study Cloze Progress (`revealed/total`) | 离线导出的交互式 HTML 分享板开启「填空自测（`C`）」后，顶栏按钮实时显示揭示进度（如 `填空自测 · 2/5`），全部翻出后亮起青灰完成态；同时支持在卡片精读弹窗内直按 `C` 切换自测，并在 `?` 快捷键弹窗补全 `<kbd>C</kbd>` 说明。 | Exported offline HTML boards' Study Cloze (`C`) button now displays live `revealed/total` progress and transitions to a sage-green completion state once every blank is revealed; also supports pressing `C` inside the card reader dialog and documents `<kbd>C</kbd>` in `?` Shortcuts Help. |
| 离线分享板古铜顶线印记 / Archival Brass Masthead | 为离线导出 HTML 顶栏注入细腻的 1.5px 古铜顶线，使分享出的独立单文件网页与原生 macOS 工作台保持一致的典藏美学气质。 | Added a subtle 1.5px antique-brass top hairline to exported offline HTML boards so shared standalone pages mirror the native macOS archival craft. |

## v0.68.0（2026-12-27）

### 菜单栏随手记浮窗一键上板（含填空自动入锁）与开源展柜全景刷新 / Menu Bar Inbox 1-Click Send to Board & Storefront Gallery Refresh

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 菜单栏浮窗一键发送到画板 / Menu Bar Inbox 1-Click Send to Board | 在 macOS 菜单栏随手记浮窗的最近记录行新增暖金 `{{填空}}` 盾徽与一键「发送到画板」（`↗`）按钮：无需切入随手记主页即可一键将随手记录推送到当前活跃画板，且含 `{{填空}}` 的卡片自动武装为知识锁复习卡。 | Added warm-gold `{{cloze}}` shield badges and 1-click **Send to Board** (`↗`) buttons directly on recent rows inside the macOS Menu Bar Inbox popover — promoting captures to the active board and auto-arming cloze notes into Knowledge Locks on arrival. |
| 开源展柜实景画廊与双语文档刷新 / Refreshed Storefront Gallery & Bilingual Docs | 同步刷新 `docs/screenshots/` 旗舰 2× Retina 实景图与中英双语 `README`，完整呈现图谱雷达典藏分段轨、表格全选批量栏、分屏双卷轴古铜工艺及 7 项只读涌现 CLI/MCP 工具矩阵。 | Refreshed `docs/screenshots/` 2× Retina flagship gallery and bilingual `README` docs showcasing the `AtlasSegmentedControl` Graph Radar rail, Table Select-All, twin-folio Split Reading Studio, and all 7 read-only emergent CLI/MCP tools. |

## v0.67.0（2026-12-27）

### 随手记 `{{填空}}` 自动入锁与随手记/速记典藏分段升级 / Cloze-Aware Global Inbox Promotion & Archival Segmented Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 随手记 `{{填空}}` 自动入锁 / Cloze-Aware Inbox → Board Promotion | 通过「发送到画板」或 `atlas inbox promote` 将含 `{{填空}}` 的随手记推送到画板时，自动将新卡片登记为知识锁复习卡（普通笔记不受影响），并在随手记输入框与动态卡片上实时显示暖金 `{{N}}` 填空盾徽。 | Promoting any Global Inbox note containing valid `{{cloze}}` spans (`Send to Board` or `atlas inbox promote`) automatically arms the created board card into Knowledge Locks, paired with live warm-gold `{{N}}` badges in `GlobalInboxComposer` and feed cards. |
| 随手记与速记典藏分段升级 / Archival Segmented Controls & Brass Composer | 将随手记筛选栏（全部 / 含图 / 置顶）与速记弹窗（`⌥⌘C`）去向切换升级为定制 `AtlasSegmentedControl`，并为随手记主输入卡补齐 1.5pt 古铜顶线。 | Upgraded `GlobalInboxView`'s filter bar and `QuickCaptureCardSheet`'s destination switcher to `AtlasSegmentedControl`, and added a clipped 1.5pt antique-brass top hairline to `GlobalInboxComposer`. |

## v0.66.0（2026-12-27）

### 表格全选批量联动与看板标签快筛，及图谱雷达 CoreML 离线语义徽章与典藏分段轨 / Table Select-All & Tag Filter Craft + Graph Radar CoreML Badge & Segmented Rail

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 表格全选、重置筛选与看板标签快筛 / Table Select-All, Filter Reset & Kanban Tag Pills | 表格视图（`⌥⌘B`）表头新增「全选当前结果」复选框（筛选任意子集后一键批量路径成文/类比/入锁）、一键「重置」筛选按钮、看板卡片可点击 `#标签` 快筛胶囊，并为底部批量浮栏补齐 1.5pt 古铜顶线与快捷清空按钮。 | Added a **Select All Visible** header checkbox (`board.tableKanban.selectAll`), 1-click **Reset** filters chip, clickable `#tag` filter pills on Kanban tiles, and a brass-rimmed archival batch action bar with inline clear in `BoardTableKanbanView` (`⌥⌘B`). |
| 全图谱雷达典藏分段轨与 CoreML 徽章 / Graph Radar Segmented Rail & CoreML Badge | 全图谱桥接雷达（`⇧⌘G`）侧栏切换条升级为定制 `AtlasSegmentedControl` 弹性滑块，节点卡片补齐画板路径微胶囊细边，并在离线 CoreML 句向量完成增强后点亮「CoreML 语义已增强」青灰徽章。 | Upgraded the Atlas Graph & Bridge Radar (`⇧⌘G`) right rail to `AtlasSegmentedControl`, added framed board-path pills on bridge/node cards, and surfaced a sage **CoreML Semantic** badge when on-device embeddings finish enriching bridges. |

## v0.65.0（2026-12-27 · 里程碑版本 / Milestone）

### 只读全图谱反链 CLI/MCP 工具（`board backlinks`）与全栈零瑕疵里程碑 / Headless `board.backlinks` CLI/MCP Tool & Full-Stack Milestone

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 全图谱反链 CLI/MCP 工具 / Headless `board.backlinks` (`board_backlinks`) | 新增只读命令行与 MCP 工具 `atlas board backlinks`（`board_backlinks`），支持按画板卡片（`--card`）或笔记文档（`--writing` / `--title`）返回显式卡片连线、跨画板 `[[双链]]` 反向链接与上下文摘录、跨画板出现位置及未链接提及，补齐 7 项只读涌现代理工具矩阵，同步更新内置 Agent Skill 与命令面板映射。 | Added read-only CLI & MCP tool `atlas board backlinks` (`board_backlinks`) for both canvas cards (`--card`) and Markdown notes (`--writing` / `--title`), returning explicit edges, Atlas-wide `[[WikiLink]]` backlinks with snippets, cross-board presences, and unlinked mentions — completing 7 read-only emergent CLI/MCP tools. |
| v0.65.0 全栈健康巡检 / Full-Stack Milestone Verification | 全量核心测试与涌现/美学/CLI/MCP 回归套件 100% 通过（191 个测试文件、4.6 万余行测试代码），Apple Silicon Release 构建零警告，3,762 组双语词条零违例。 | Full-stack milestone verification passing across `AtlasCoreTests`, `LivingAtlasTests`, and all Wave V–AU emergent/craft/CLI/MCP suites (191 test suites, 0 Release warnings, 3,762 aligned bilingual L10n keys). |

## v0.64.0（2026-12-27）

### 笔记工作台全图谱反向链接浮窗与分屏双卷轴典藏工艺 / Atlas-Wide Backlinks in `WritingDesk` & Matched Twin-Folio Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 笔记工作台全图谱反向链接 / Atlas-Wide Backlinks in `WritingDesk` | 新增 `AtlasStore.writingBacklinks(documentID:title:)`，并在笔记工作台底部牌记栏自动呈现暖金反链徽章（`← N`）；点击展开典藏反链浮窗，即刻阅览全图谱任意画板通过 `[[双链]]` 引用本笔记的来源卡片、所属画板胶囊与上下文摘录，并支持一键跳转对应画板卡片。 | Added `AtlasStore.writingBacklinks(documentID:title:)` and an interactive warm-gold Backlinks pill (`← N`) in `WritingDesk`'s colophon bar. Click to inspect every card across any board referencing the note via `[[WikiLinks]]` with board badges, context snippets, and 1-click jump straight to the referring card. |
| 分屏双卷轴古铜工艺闭环 / Twin-Folio Split Studio Craft | 为笔记工作台左侧目录、独立写作卷轴以及大纲/反链浮窗补齐 1.5pt 古铜顶线，使分屏深读（`⌥⌘S`）中的 `ReadingPaper` 与 `WritingDesk` 形成对称典藏双卷轴。 | Matched clipped 1.5pt antique-brass top hairlines across `WritingDesk`'s sidebar, standalone sheet, and Outline/Backlinks popovers so Split Reading Studio (`⌥⌘S`) pairs `ReadingPaper` and `WritingDesk` as twin archival folios. |

## v0.63.0（2026-12-27）

### 一键锁定画板全部填空卡与原文阅读工作台典藏精修 / 1-Click Lock All Board Cloze Cards & Archival PDF Reading Studio Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 一键锁定画板全部填空卡 / 1-Click Lock All Board Cloze Cards | 在知识锁（`⌥⌘R` 顶栏与空态）和命令面板（`⌘K`）新增「锁定当前画板所有填空卡」入口；底层 `AtlasStore.boardClozePlacementIDs` / `lockAllClozeCardsOnBoard` 自动扫描所有含合法 `{{填空}}` 的卡片与笔记（自动跳过代码块与 LaTeX 公式）并单事务幂等入锁，完整闭合 `⇧⌘M` 创作 → 批量入锁 → 主动回忆链路。 | Added 1-click **Lock All Cloze Cards on Board** in Knowledge Locks (`⌥⌘R` header & empty state) and Command Palette (`⌘K`). `AtlasStore.boardClozePlacementIDs` / `lockAllClozeCardsOnBoard` idempotently arms every board card & note with valid `{{cloze}}` spans while skipping fenced/inline code and LaTeX math. |
| 原文阅读器典藏精修 / Archival `ReadingPaper` Studio Craft | 为资料库与分屏深读工作台的原文列表与 PDF 阅读器补齐 1.5pt 古铜顶线、资料计数圆弧胶囊、选中金边标尺、暖金聚焦页内查找栏与跳页弹窗、以及罗盘徽章虚线拖放区。 | Upgraded `ReadingPaper` (Library & Split Reading Studio) with 1.5pt antique-brass top hairlines, framed source-count pill, gold active-source indicator, warm-gold focus-rimmed PDF Find bar & Jump-Page popover, and archival compass drop zone. |

## v0.62.0（2026-12-27）

### 全编辑器一键 `{{填空}}` 创作（`⇧⌘M` / `/cloze` / 悬浮格式条）与展柜实景刷新 / 1-Keystroke `{{Cloze}}` Authoring Everywhere (`⇧⌘M`, `/cloze`, Format Bar) + Storefront Refresh

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 一键 `{{填空}}` 创作流 / 1-Keystroke `{{Cloze}}` Authoring (`⇧⌘M` & `/cloze`) | 在全应用所有 Markdown 编辑器新增第 16 项 `/cloze`（`/填空`）斜杠指令（光标自动落入 `{{|}}`）、`⇧⌘M` 选区一键包裹/解除 `{{填空}}`（单步 `⌘Z` 撤销），并在悬浮格式条新增暖金盾牌按钮与典藏金边，零摩擦联动知识锁、笔记填空自测与离线 HTML 自测。 | Added the 16th `/` slash command (`/cloze`, auto-centering caret inside `{{|}}`), `⇧⌘M` instant wrap/unwrap `{{cloze}}` with single-step undo, and a warm-gold shield button + brass rim on the floating selection format bar across every editor. |
| 开源展柜实景刷新 / Storefront Retina Refresh | 基于定制典藏分段控件、187 处零毛刺圆弧胶囊与全透镜古铜顶线，刷新 `README.md` / `README.en.md` 展柜实景截图。 | Refreshed Storefront README 2× Retina screenshots showcasing `AtlasSegmentedControl`, 187 artifact-free circular pills, Export Table/Deck menus, and antique-brass hairlines across all lenses. |

## v0.61.0（2026-12-27）

### 全应用定制典藏分段控件（`AtlasSegmentedControl`）全面替换系统灰条 / Bespoke Archival Segmented Controls (`AtlasSegmentedControl`) Across 9 Core Views

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 定制典藏分段滑块 / Bespoke `AtlasSegmentedControl` | 全新设计 `AtlasSegmentedControl`（暖纸/黑曜石微凹槽 + 古铜金边悬浮滑块 + `matchedGeometryEffect` 弹性过渡 + 矿物蓝图标），一次性替换资料库、设置中心、表格/看板、学术引用、手写批注、评审待办、回收站、黑板指南与画板同步等 9 大核心视图共 13 处系统灰色分段器，彻底告别工具软件表单感。 | Designed a bespoke `AtlasSegmentedControl` (recessed Warm Parchment / Warm Obsidian track + brass-rimmed spring-sliding thumb + mineral-blue active icons), replacing 13 stock macOS segmented controls across 9 core views (Library, Settings, Table/Kanban, Citations, InkDesk, Review Hub, Protection, Blackboard Guide, and Board Sync). |
| 黑板指南精修与防回归守护 / Blackboard Guide Polish & Guard | 为网课黑板指南补齐罗盘学士帽徽章与衬线标头，并新增 `WaveAQArchivalSegmentedCraftTests` 守护测试与深浅双主题 2× Retina 实景验收。 | Added a compass graduation medallion and serif title to the Blackboard Guide sheet, paired with `WaveAQArchivalSegmentedCraftTests` regression guards and 2× Retina Light & Dark captures. |

## v0.60.0（2026-12-27 · 里程碑版本 / Milestone）

### 笔记预览原生交互式「填空自测」与全栈零瑕疵里程碑 / Native In-App Study Cloze in Writing Preview & Full-Stack Milestone

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 笔记预览原生「填空自测」 / Native In-App **Study Cloze** (`WritingPreview` + `WritingDesk`) | 笔记工作台预览模式遇到含 `{{填空}}` 的长文或路径成文草稿时，顶栏自动浮现暖金「填空自测」开关（无填空笔记零打扰）：开启后原地将全部填空遮罩为暖金胶囊，点击单个词条翻牌揭示，再点复原，与应用外离线 HTML 分享板保持 100% 一致的交互手感。 | Notes & Trail Essays containing `{{cloze}}` spans in `WritingDesk` Preview automatically surface a warm-gold **Study Cloze** toggle that masks every cloze into a click-to-reveal archival chip in place (zero clutter when no clozes exist), unifying in-app reading with offline HTML Study Cloze. |
| v0.60.0 里程碑全栈验证 / Milestone Full-Stack Verification | 完成 `AtlasCoreTests` + `LivingAtlasTests` + Wave V–AP 全栈回归验证，集齐 6 项只读涌现 CLI/MCP 工具（`bridges`/`recall`/`essay`/`table`/`citations`/`journal`）、100% 弹窗/浮栏古铜典藏美学与 187 处圆弧微胶囊零毛刺像素精修。 | Full-stack verification across `AtlasCoreTests`, `LivingAtlasTests`, and Wave V–AP emergent/craft/CLI/MCP suites — uniting 6 read-only emergent CLI/MCP lenses (`bridges`, `recall`, `essay`, `table`, `citations`, `journal`), 100% antique-brass framing, and 187 artifact-free circular pills. |

## v0.59.0（2026-12-27）

### 只读每日日志简报 CLI/MCP（`board journal`），及全应用弹窗与微胶囊 100% 典藏闭环 / Headless Daily Journal Brief CLI & MCP (`board journal`), Plus 100% Modal & Pill Craft Closure

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 只读每日日志简报 CLI & MCP / Headless `atlas board journal` (`board_journal`) | 新增只读命令行与 MCP 工具 `atlas board journal`（`board_journal`），聚合当日随手记捕获、跨画板到期知识锁与现有日志卡，支持 `--date YYYY-MM-DD` 与 `--format json\|markdown` 零写入预览，同步升级命令面板映射与内置 Agent Skill。 | Added read-only CLI & MCP tool `atlas board journal` (`board_journal`) combining daily Global Inbox captures, cross-board due Knowledge Locks, and existing journal cards in `json` or `markdown`, upgrading Command Palette & Agent Skill parity. |
| 100% 典藏弹窗与圆弧微胶囊收官 / 100% Modal Brass & Artifact-Free Pill Closure | 为分享导出面板与 `⇧⌘O` 画板大纲补齐 1.5pt 古铜顶线，并将剩余 11 个视图中 26 处 `cornerRadius: 99` 连续胶囊全部升级为标准圆弧胶囊（同步纳入自动化防回归守护测试），达成全应用零毛刺典藏工艺闭环。 | Added 1.5pt antique-brass top hairlines to `BoardShareSheet` and `BoardOutlineSheet`, upgraded the remaining 26 `cornerRadius: 99` continuous pills across 11 views to `Capsule(style: .circular)`, and extended the automated pill-craft regression guard. |

## v0.58.0（2026-12-27）

### 只读学术引用命令行与 MCP（`board citations`），及演示浮栏/快捷键速查典藏升级 / Headless Academic Citations CLI & MCP (`board citations`), Plus Presentation HUD & Shortcuts Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 只读学术引用 CLI & MCP / Headless `atlas board citations` (`board_citations`) | 新增只读命令行与 MCP 工具 `atlas board citations`（`board_citations`），与 `⇧⌘E` 学术引用面板共享去重提取引擎，支持 `--canvas`、`--workspace-all` 与 `--format json\|apa\|mla\|chicago\|bibtex` 一键输出标准参考文献或 `.bib` 条目，同步更新内置 Agent Skill。 | Added read-only CLI & MCP tool `atlas board citations` (`board_citations`) sharing the `⇧⌘E` citation engine, with `--canvas`, `--workspace-all`, and `--format json\|apa\|mla\|chicago\|bibtex`, synced into bundled Agent Skills. |
| 演示浮栏与快捷键速查典藏精修 / Presentation HUD & Shortcuts Sheet Craft | 为演示模式底部悬浮工具栏、演讲者备注浮卡与 `⌘/` 快捷键速查表补齐 1.5pt 古铜顶线，并在快捷键速查中增补 `⌥⌘C` 快速建卡与 `⇧⌘E` 学术引用，让演示与键盘导航保持全应用一致的典藏质感。 | Added clipped 1.5pt antique-brass top hairlines to `BoardPresentationHUD`, its floating speaker-note card, and `BoardShortcutsSheet`, and surfaced `⌥⌘C` Quick Capture and `⇧⌘E` Citations in the `⌘/` cheat sheet. |

## v0.57.0（2026-12-27）

### 全应用 48 个视图 161 处微胶囊描边像素级精修 / App-Wide Pixel-Precision Pill Craft Across 48 Views (161 Capsules Upgraded)

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 全应用胶囊像素级精修 / System-Wide `Capsule(style: .circular)` Upgrade | 在 2× Retina 实景视觉审查中定位 macOS 26/27 SwiftUI 连续曲线胶囊描边的左右微毛刺，统一升级 48 个界面文件、161 处状态胶囊、卡片徽章、知识锁芯片、批处理浮栏、快速建卡与表格/看板标签为标准圆弧胶囊，呈现珠宝级无毛刺描边。 | Audited and upgraded 161 pill badges across 48 views (canvas cards, batch toolbar, Quick Capture, Table/Kanban, Knowledge Locks, Graph Radar, and popovers) to `Capsule(style: .circular)`, eliminating macOS 26/27 continuous-capsule stroke overshoot artifacts. |
| 像素工艺防回归守护与文档刷新 / Pill Craft Regression Guard & README Sync | 新增 `WaveAMArchivalPillCraftTests` 静态防回归测试确保后续迭代不再引入毛刺胶囊，并同步刷新中英双语 README 的涌现式 CLI/MCP 工具与离线 HTML「填空自测」说明。 | Added `WaveAMArchivalPillCraftTests` to guard against future continuous-capsule regressions and refreshed bilingual README highlights for `board table`, offline HTML Study Cloze, and Obsidian recall metadata. |

## v0.56.0（2026-12-27）

### 只读表格投影命令行与 MCP（`board table`），及网课提词器典藏精修 / Headless Table Projection CLI & MCP (`board table`), Plus Lecture Teleprompter Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 只读表格投影 CLI & MCP / Headless `atlas board table` (`board_table`) | 新增只读命令行与 MCP 工具 `atlas board table`（`board_table`），与 `⌥⌘B` 表格/看板透镜共享 `BoardTableProjection` 引擎，支持 `--canvas`、`--query`、`--status`、`--tag`、`--due-only`、`--sort`、`--descending` 及 `--format json\|markdown\|csv`，并升级命令面板映射与内置 Agent Skill。 | Added read-only CLI & MCP tool `atlas board table` (`board_table`) sharing the exact `⌥⌘B` Table/Kanban `BoardTableProjection` engine, with `--canvas`, `--query`, `--status`, `--tag`, `--due-only`, `--sort`, `--descending`, and `--format json\|markdown\|csv`, plus Command Palette & Agent Skill sync. |
| 网课提词器典藏精修 / Floating STEM Teleprompter Archival Craft | 为暗色磨砂悬浮提词器补齐 1.5pt 古铜顶线、暖金精装页码胶囊、顶栏渐变分隔线与工具抽屉微金边，在保持免激活手写流畅性与纯净无勾选框讲稿的同时实现全应用美学统一。 | Refined the floating dark-glass STEM lecture teleprompter with a clipped 1.5pt antique-brass top hairline, warm-gold framed stop counter, delicate header rule, and gold-trimmed reading controls while preserving pen-friendly non-activating ergonomics. |

## v0.55.0（2026-12-27）

### 卡片连接与迷你图浮窗、记录归档页及随手记时间轴典藏收官 / Card Relations Popover, History Folio & Inbox Timeline Archival Finale

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 卡片连接与局部迷你图浮窗典藏精修 / `CardRelationsPopover` Archival Craft | 为卡片连接与反链浮窗补齐典藏罗盘图谱徽章、衬线标头、古铜顶线、精装计数胶囊与金边聚焦搜索框，让局部迷你星图与跨画板反链探索呈现出与全图谱雷达一致的典藏工艺。 | Elevated `CardRelationsPopover` with a compass graph medallion, serif header, antique-brass top hairline, framed count pills, and a gold-focus search well matching the Atlas Graph Radar. |
| 记录卷宗与随手记时间轴收官 / History Folio & Inbox Timeline Polish | 为「记录」归档卷宗与「随手记」30 天活动热力卡补齐古铜顶线与衬线层次，完成全应用所有侧栏页面与浮窗的 100% 视觉统一。 | Added clipped antique-brass hairlines to the History folio and 30-day Global Inbox timeline card, completing 100% Warm Parchment / Warm Obsidian archival craft across every sidebar view and popover. |

## v0.54.0（2026-12-27）

### 表格/看板视图一键复制 Markdown 表格与 CSV，及三大涌现透镜古铜美学闭环 / 1-Click Table/Kanban Markdown & CSV Copy, Plus Full Emergent Lens Craft Unification

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 表格视图一键复制 Markdown 表格与 CSV / 1-Click GFM Markdown & RFC 4180 CSV Export (`BoardTableProjection`) | `⌥⌘B` 表格与看板视图新增「导出表格」菜单：按当前筛选（状态/标签/到期知识锁/关键词）与排序结果，一键复制带 `[[双链]]` 的 GFM Markdown 表格或标准 RFC 4180 UTF-8 CSV，直接粘贴进论文、周报或电子表格。 | Added a 1-click **Export Table** menu to `⌥⌘B` Table & Kanban View that copies the currently filtered & sorted projection as a GFM Markdown table (preserving `[[WikiLinks]]`) or RFC 4180 UTF-8 CSV. |
| 三大全屏涌现透镜古铜闭环与黑板引导卡精修 / Full Emergent Lens Craft & Blackboard Welcome Fix | 为 `⌥⌘B` 表格/看板补齐 1.5pt 古铜顶线（实现表格/看板、知识锁、全图谱三大全屏透镜 100% 视觉统一），同时放宽网课黑板欢迎卡操作区宽度以彻底消除按钮文字截断。 | Completed 1.5pt antique-brass hairline unification across all three full-screen emergent lenses (Table/Kanban, Knowledge Locks, Atlas Graph) and prevented button-label truncation on `BlackboardWelcomeCard`. |

## v0.53.0（2026-12-27）

### 网课黑板欢迎卡与倒计时/工具浮栏典藏升级，及设置中心键帽精修 / Blackboard Welcome & Floating HUD Archival Polish, Plus Settings Keycap Refinement

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 网课黑板欢迎卡与课堂浮栏统一 / Blackboard Welcome & Classroom Floating HUDs (`BlackboardClassroom.swift`) | 全面升级网课黑板引导卡（罗盘学士帽徽章、衬线标头、古铜顶线、精装步骤圆章与虚线拖入槽），并为课堂倒计时胶囊与板书悬浮工具栏补齐古铜顶线（完整保留悬浮阴影），达成探究画板与网课演播室 100% 视觉统一。 | Elevated the Lecture Blackboard welcome card (compass graduation medallion, serif title, antique-brass hairline, ringed step numerals & dashed archival drop well) and added clipped brass hairlines (preserving floating shadow) to the classroom countdown pill and floating ink bar. |
| 设置中心键帽精修与涌现快捷键一览 / Settings Center Keycap Polish (`SettingsCenterView.swift`) | 为设置中心加入古铜顶线与精装等宽键帽徽章，并直接收录表格/看板（`⌥⌘B`）、知识锁（`⌥⌘R`）与全图谱桥接雷达（`⇧⌘G`）三大核心涌现透镜快捷键。 | Added an antique-brass top hairline and framed monospaced shortcut keycaps to Settings Center, surfacing core emergent lens shortcuts (`⌥⌘B`, `⌥⌘R`, `⇧⌘G`). |

## v0.52.0（2026-12-27）

### 离线分享 HTML 新增交互式「填空自测」模式与全图谱雷达典藏收官 / Interactive Offline HTML Study Cloze Mode & Atlas Graph Archival Hairline

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 离线分享 HTML「填空自测」模式 / Offline HTML Interactive Study Cloze Mode (`BoardShare.js`, `BoardShare.css`) | 导出含 `{{填空}}` 的单文件离线交互式 HTML 分享板或手机预览时，顶栏自动浮现「填空自测」开关（快捷键 `C`，无填空画板保持零按钮干扰）：开启后将全部填空遮罩为暖金胶囊，点击画板或阅读弹窗内任意词条即可原地翻牌揭示答案，且打印时自动还原全部正文。 | Exported offline HTML boards and Phone LAN previews containing `{{cloze}}` spans automatically surface a **Study Cloze** toggle (shortcut `C`; omitted when no clozes exist) that masks every cloze into a warm-gold chip you can click to flip and reveal in place — while printing cleanly. |
| 全图谱桥接雷达古铜顶线 / Atlas Graph & Bridge Radar Archival Hairline (`⇧⌘G`) | 为 `⇧⌘G` 全图谱桥接雷达补齐 1.5pt 古铜顶线，与 `⌥⌘R` 知识锁共同达成双全屏涌现透镜的典藏工艺收官。 | Completed antique-brass top hairline unification on `⇧⌘G` Atlas Graph & Bridge Radar, matching `⌥⌘R` Knowledge Locks across both full-screen emergent lenses. |

## v0.51.0（2026-12-27）

### 离线分享 HTML 与阅读器 `{{填空}}`/`[mm:ss]` 典藏排版、Obsidian 知识锁元数据及 Agent Skill 升级 / Archival `{{Cloze}}` & `[mm:ss]` Styling in Shared HTML, Obsidian Recall Metadata & Agent Skill Sync

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 分享 HTML 与正文阅读器典藏词元排版 / Archival `{{Cloze}}` & `[mm:ss]` Styling (`BoardShare.css`, `AnswerMarkdown.swift`) | 离线交互式 HTML 分享板、手机局域网预览与 Markdown 正文阅读器全面接入暖金点线 `mark.atlas-cloze` 高亮、等宽矿物蓝 `span.atlas-time` 时间戳胶囊与古铜顶线卡片阅读弹窗，彻底消除浏览器默认亮黄高亮，确保导出网页与原生 macOS 客户端视觉一致。 | Styled `mark.atlas-cloze` (antique-gold dotted highlight), `span.atlas-time` (monospaced mineral pills), and brass-trimmed card reader modals across exported offline HTML, Phone LAN preview, and Markdown previews for 100% visual parity with the native app. |
| Obsidian 知识锁元数据与外部 Agent Skill 同步 / Obsidian `recall_locked` YAML & Bundled `SKILL.md` Update | Obsidian 仓库导出自动为已锁定知识锁卡片写入 `recall_locked: true`（便于 Dataview 筛选复习，未锁定卡片保持零改动）；内置 `living-atlas-board/SKILL.md` 同步收录 `board bridges`、`board recall`（含 `--format markdown\|anki`）与 `board essay` 全部无头与 MCP 能力。 | Obsidian Vault export now emits `recall_locked: true` in YAML frontmatter for locked cards (Dataview-ready, zero change to unlocked cards); bundled `living-atlas-board/SKILL.md` now documents `board bridges`, `board recall` (Markdown/Anki), and `board essay`. |

## v0.50.0（2026-12-27）

### 半百里程碑：知识锁复习单与 Anki 卡组零冗余导出（UI + CLI/MCP） / v0.50.0 Milestone: Portable Knowledge Locks Study Sheet & Anki Deck Export (UI + CLI/MCP)

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 知识锁复习单与 Anki `.tsv` 导出 / Knowledge Locks Markdown & Anki 2.1+ TSV Export (`RecallDeckExporter`) | `⌥⌘R` 知识锁复习面板新增「导出卡组」菜单，支持一键复制带折叠答案与 `[[双链]]` 溯源的 Markdown 复习单、复制或导出标准 Anki 2.1+ UTF-8 `.tsv` 闪卡组（自动保留 `living-atlas` / `cloze` / `pdf-excerpt` 标签并安全转义 HTML），同时补齐古铜顶线。 | Added a 1-click **Export Deck** menu to `⌥⌘R` Knowledge Locks (Copy Markdown Study Sheet with collapsible answers & `[[WikiLinks]]`, Copy Anki 2.1+ UTF-8 TSV, or Save `.tsv` file with automatic `living-atlas` / `cloze` / `pdf-excerpt` tags) plus an antique-brass top hairline. |
| 命令行与 MCP 复习卡组导出 / CLI & MCP `board.recall --format markdown\|anki` | `atlas board recall` 与 MCP `board_recall` 新增 `--format json\|markdown\|anki` 选项，让外部智能体与自动化脚本直接拉取结构化复习队列或生成可导入 Anki 的闪卡（MCP 服务升级至 `0.50.0`）。 | Extended `atlas board recall` and MCP `board_recall` with `--format json\|markdown\|anki` (bumping MCP server to `0.50.0`), backed by full core regression verification (246/246 `AtlasCoreTests` + 17/17 `LivingAtlasTests`, 3,703 aligned bilingual keys). |

## v0.49.0（2026-12-27）

### 授课结课总结、数学函数绘图仪与手写批注台典藏精修，及双语门面文档全面同步 / STEM Lecture Recap, Function Plotter & Ink Desk Archival Craft, Plus Storefront Docs Refresh

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 理工科教学与手写批注典藏统一 / STEM Recap, Function Plotter & Ink Desk Archival Craft | 以典藏罗盘徽章、古铜顶线与精装度量卡片全面升级课后总结导出面板（授课时长药丸、进度徽章与多行提示保护）、数学函数绘图仪（双环古铜坐标画板）及手写批注工作台，完成教学与探究全链路 100% 美学闭环。 | Elevated `EndOfClassSheet` (compass graduation medallion, framed duration pill, mineral progress plaques & multiline wrap), `BlackboardFunctionPlotSheet` (compass `f(x)` medallion & double-rimmed brass coordinate plate), and `InkDesk` across Warm Parchment and Warm Obsidian. |
| 双语旗舰门面文档同步 / Bilingual Storefront README Refresh | 同步刷新 `README.md` 与 `README.en.md` 最新实测规模与特性矩阵，覆盖无头 `board.essay`、速记自动入锁与笔记交互牌记等近期里程碑。 | Refreshed bilingual `README.md` and `README.en.md` with verified codebase/test metrics and CLI/MCP guides. |

## v0.48.0（2026-12-27）

### 速记卡片自动识别 `{{填空}}` 一键入锁，以及命令面板、批量浮栏与菜单栏速记典藏精修 / Cloze-Aware 1-Keystroke Quick Capture Recall Locking & Archival Floating Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 速记卡片 `{{填空}}` 自动入锁 / Cloze-Aware 1-Keystroke Quick Capture Locking (`⌥⌘C`) | `⌥⌘C` 速记卡片弹窗新增「锁定为知识锁」护盾开关：输入 `{{填空}}` 时自动点亮暖金护盾与 `{{N}}` 计数，按 `⌘↩` 一步落板并登记间隔复习（亦支持手动覆写）。 | Added a tactile **Lock for Recall** shield toggle to `⌥⌘C` Quick Capture that automatically detects `{{cloze}}` spans, shows a live warm-gold `{{N}}` badge, and arms spaced repetition in a single `⌘↩` keystroke. |
| 悬浮交互层典藏美学统一 / Command Palette, Batch Toolbar & Menu Bar Inbox Craft | 统一 `⌘K` 命令面板（古铜顶线与微缩键帽提示栏）、画板多选批量浮栏（古铜顶线、精装计数胶囊与矿物蓝星芒）及系统菜单栏全局速记浮窗（罗盘徽章、衬线标头与精装缩略槽）。 | Unified `⌘K` Command Palette, the Canvas Multi-Select Batch Toolbar, and the macOS Menu Bar Global Inbox popover with clipped antique-brass hairlines, compass emblems, and miniature keycaps. |

## v0.47.0（2026-12-27）

### CLI / MCP 拓扑路径成文工具、笔记牌记一键循环跳转与聚光灯筛选栏典藏精修 / CLI / MCP Trail-to-Essay Tool, Interactive Colophon Token Jump & Archival Spotlight Bar

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 无头 CLI / MCP 拓扑路径成文 / Headless CLI & MCP `atlas board essay` (`board_essay`) | 新增只读命令行与 MCP 工具 `atlas board essay`（`board_essay`），支持按有向语义连线与父子层级将整张画板或指定卡片子集无损拼装为带过渡引文、`[[双链]]`、`{{填空}}` 与去重 APA 参考文献的 Markdown 长文。 | Added read-only CLI & MCP tool `atlas board essay` (`board_essay`) to assemble any canvas or card subset into a topologically ordered Markdown essay preserving transitions, `[[WikiLinks]]`, `{{cloze}}` spans, and deduplicated APA citations. |
| 笔记牌记词元一键循环跳转 / Interactive Colophon Token Cycle-Jump (`WritingDesk`) | 笔记工作台底部牌记栏的 `[[双链]]`、`{{填空}}` 与 `[mm:ss]` 时间戳微标升级为交互式循环跳转按钮，点击即按精确 UTF-16 词元偏移定位并触发 macOS 原生高亮提示。 | Turned `WritingDesk`'s colophon `[[WikiLink]]`, `{{cloze}}`, and `[mm:ss]` badges into clickable cycle-jump navigators highlighting each exact UTF-16 token span. |
| 画板聚光灯筛选栏典藏精修 / Archival Spotlight Filter Bar (`BoardSpotlightBar`) | 为画板聚光灯筛选栏加入古铜顶线（完整保留悬浮阴影）、矿物色状态圆点、金边聚焦搜索槽（含一键清空）与鎏金命中计数胶囊。 | Elevated `BoardSpotlightBar` with a clipped antique-brass top hairline (preserving floating shadow), mineral status dots, a gold-focus search well with inline clear, and a framed match-counter pill. |

## v0.46.0（2026-12-27）

### 笔记工作台标题大纲一键精准跳转与关系/聊天导入面板典藏收官 / Interactive Writing Studio Heading Jump & Relation/Chat Import Archival Polish

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 笔记工作台大纲一键跳转 / Interactive Writing Studio Heading Jump | 点击独立笔记工作台底部牌记大纲中的任意 `#`/`##`/`###` 章节标题，自动按精确 UTF-16 偏移定位光标、平滑滚动至目标章节并触发 macOS 原生高亮提示，长文写作与「路径成文」导航一气呵成。 | Clicking any `#`/`##`/`###` heading inside WritingDesk's colophon outline jumps the caret to its exact UTF-16 offset, scrolls the section into view, and flashes macOS's native find indicator for effortless long-form editing. |
| 关系核验与聊天导入面板典藏收官 / Relation Evidence & Chat Archive Import Craft | 为关系依据核验面板与旧聊天归档导入面板补齐古铜顶线与典藏纸面层次，完成全应用所有弹窗与工作台的 100% 视觉语言统一。 | Completed antique-brass hairline unification across the Relation Evidence panel and Chat Archive Import sheet, bringing 100% design-system consistency to every window and modal. |

## v0.45.0（2026-12-27）

### 命令面板一键锁定知识锁、欢迎卡与专注微标精修及旗舰门面画廊更新 / `⌘K` Lock for Recall Command, Welcome & Zen HUD Polish, and Storefront Gallery Refresh

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| `⌘K` 命令面板锁定知识锁 / `⌘K` Lock for Recall (`cmd.lock-selected-recall`) | 在画板选中任意单张或多张卡片后，可直接通过 `⌘K` 命令面板搜索「加入知识锁 / Lock for Recall」一键登记主动回忆（同步 100% 纳入 `CLIParityGateTests` 门控）。 | Enroll any single or multi-card selection into **Knowledge Locks** straight from the `⌘K` Command Palette (`cmd.lock-selected-recall`, 100% verified by `CLIParityGateTests`). |
| 欢迎页、专注微标与门面画廊升级 / Welcome Card, Zen HUD & Storefront Gallery Refresh | 欢迎页最近图谱卡片补齐精致边框层次，专注模式退出微标升级为古铜指示点与键帽胶囊；更新双语门面 README，新增笔记工作台实时牌记与蓝图模板库 2× Retina 实景展示并同步最新工程基准数据。 | Refined Welcome recent-atlas framing and upgraded the Zen Focus exit pill with antique-brass keycap styling; refreshed bilingual storefront READMEs with 2× Retina Writing Studio Colophon & Blueprint Template Gallery screenshots and verified benchmark counts. |

## v0.44.0（2026-12-27）

### 视频剧场 `⌘T` 快捷记时间戳，及灯箱、媒体、PDF 预览与协作者侧栏典藏收官 / Video Theater `⌘T` Timestamp Pinning & Gallery Lightbox, PDF & Sidebar Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 视频剧场 `⌘T` 一键记时间戳 / Video Theater `⌘T` Timestamp Shortcut | 视频剧场顶栏「记时间戳」升级为古铜微标样式并绑定 `⌘T` 快捷键，观摩讲座或录屏时无需移动光标即可生成带 `.depends_on` 语义边的时间戳笔记卡。 | Upgraded Video Theater's **Pin Timestamp** pill with antique-brass styling and bound `⌘T` so learners can spawn linked `[mm:ss]` timestamp notes without leaving the keyboard. |
| 全屏灯箱、媒体、PDF 预览与侧栏典藏统一 / Full-Screen Lightbox, Media, PDF & Collaborator Sidebar Craft | 以暖羊皮纸与暖黑曜石双主题典藏罗盘设计系统收官全屏图片灯箱（古铜底线、罗盘衬线标头与鎏金翻页键）、视频剧场、PDF 快速预览与 AI 协作者侧栏，全应用 100% 视觉统一。 | Unified the full-screen Image Lightbox (brass hairline, compass serif title & gold-trimmed paging controls), Video Theater, Quick PDF Preview, and Collaborator Sidebar under our Warm Parchment / Warm Obsidian archival craft system. |

## v0.43.0（2026-12-27）

### 行内 AI 一键「生成填空」与「提炼要点」，及制图罗盘小地图精修 / Inline AI Make Cloze & Key Points, Plus Cartographic Compass Minimap

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 行内 AI 生成填空与提炼要点 / Inline AI `Make Cloze` & `Key Points` (`⌘J`) | 选字 `⌘J` 行内 AI 写作伙伴新增「生成填空」（自动将 2–4 个核心概念包裹为 `{{概念}}` 并跳过代码块与公式，替换后立即触发暖金点线高亮、牌记计数并一键加入知识锁复习）与「提炼要点」，升级为对称 4×2 触感键帽网格与罗盘星芒典藏浮窗。 | Added **Make Cloze** (wrapping 2–4 core concepts in `{{term}}` while skipping code/math, immediately activating warm-gold dotted highlights and Knowledge Locks) and **Key Points** to the `⌘J` Inline AI Writing Partner in a tactile 4×2 archival atelier popover. |
| 制图罗盘小地图 / Cartographic Compass Minimap (`⇧⌘M`) | 画板小地图升级为制图罗盘插图风格，加入淡雅坐标十字线、古铜双环内框与右下角星标，在暖羊皮纸与暖黑曜石双主题下呈现克制典雅的全局方位感。 | Elevated the `⇧⌘M` Spatial Minimap into a cartographic compass inset with subtle center crosshairs, double-rimmed antique brass hairline, and corner compass star across Warm Parchment and Warm Obsidian. |

## v0.42.0（2026-12-27）

### 笔记工作台实时牌记与标题大纲栏，以及整理、研究、引用面板典藏级精修 / Live Writing Studio Colophon & Section Outline, Plus Archival Desk Craft

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 笔记工作台实时牌记与结构大纲 / Live Writing Studio Colophon & Outline (`WritingDocumentMetrics`) | 独立笔记工作台底部新增典藏牌记栏，复用现有安全解析引擎实时统计中英混排字数、预计阅读时长、`[[双链]]`、`{{填空}}` 与 `[mm:ss]` 时间戳数量（严格跳过代码块与公式），并在多章节长文中自动浮现标题大纲按钮，无缝衔接「路径成文」与分屏写作。 | Added a quiet archival colophon bar to `WritingDesk` computing live CJK/English word count, reading time, `[[WikiLink]]`, `{{cloze}}`, and `[mm:ss]` timestamp counts (strictly skipping code & LaTeX math) plus a 1-click heading outline popover for multi-section Trail-to-Essay drafts. |
| 写作、整理、研究与引用面板典藏统一 / Writing, Organization, Research & Citation Desk Craft | 以暖羊皮纸与暖黑曜石双主题典藏工艺统一笔记侧栏（罗盘徽章、计数胶囊与黄铜激活条）、笔记空态引导、AI 整理台、外部研究台、引用原文核验面板与文字批注弹窗，保持全应用零割裂的质感与高对比度可读性。 | Unified the WritingDesk sidebar (compass emblem, count pill & leading brass focus bar), empty state, AI Organization Desk, Web Research Desk, Citation Verification panel, and Comment Sheet in Warm Parchment and Warm Obsidian. |

## v0.41.0（2026-12-27）

### 批量一键加入知识锁、蓝图卡片模板库、光箱演示总览与进度微标 / Batch Knowledge Locking, Blueprint Template Gallery, Lightbox Storyboard & Tour Progress

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 批量一键加入知识锁 / Batch Lock for Recall (`lockCardsForRecall`) | 画板多选浮栏与表格/看板多选栏均新增一键「加入知识锁」，以单事务幂等锁定多张卡片并自动解析 `{{填空}}` 与刷新到期徽标，零孤岛联动空间探索、表格筛选与间隔复习。 | Added 1-click **Lock for Recall** to both the canvas multi-select bar and Table/Kanban batch bar, idempotently enrolling multiple cards (with automatic `{{cloze}}` parsing) in a single transaction. |
| 蓝图模板库、光箱分镜墙与典藏细节精修 / Blueprint Template Gallery, Lightbox Storyboard & Archival Folio Polish | 画板模板库升级为可视化大区蓝图芯片卡片与顶部矿物色选中指示条；演示模式浮栏新增底部古铜进度微线，G 键演示总览网格升级为典藏暗箱分镜墙；同步以典藏罗盘语言精修更新日志（精装分卷卡）与局域网手机预览（双框二维码铭牌）。 | Upgraded Board Template Gallery with visual region blueprint chips and top mineral accent bars; added a subtle antique-brass pacing hairline to the presentation HUD and elevated the `G`-key Slide Overview into a gallery lightbox storyboard, alongside framed Changelog folios and double-framed LAN QR plaques. |

## v0.40.0（2026-12-27）

### 100% CLI / MCP 命令对齐、图谱桥接与知识锁 Agent 工具及评审历史搜索典藏统一 / 100% CLI / MCP Parity, Agent Graph Bridges & Recall Tools, and Final Archival Craft Unification

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 外部 Agent 桥接与知识锁只读命令 / Agent Graph Bridges & Recall CLI/MCP (`board.bridges`, `board.recall`) | 新增一等只读 CLI 与 MCP 工具 `atlas board bridges [--semantic] [--limit N]`（暴露全图谱跨板/跨簇桥接对、离线 CoreML 语义相似度、枢纽与孤岛）与 `atlas board recall [--due-only] [--canvas ID]`（暴露知识锁统计与待复习卡片队列），补齐全部 8 项近期命令面板动作实现 100% CLI/MCP 对齐并将 MCP 服务端升级至 `0.40.0`。 | Added first-class read-only CLI & MCP tools `atlas board bridges [--semantic] [--limit N]` (exposing Atlas-wide cross-cluster bridges, CoreML semantic similarity, hubs & orphans) and `atlas board recall [--due-only] [--canvas ID]` (exposing Knowledge Locks stats & due queue), achieving 100% Command Palette–CLI/MCP parity and bumping MCP server to `0.40.0`. |
| 评审、变更历史与搜索面板典藏收官 / Review Hub, Revision History & Search Archival Unification | 以暖羊皮纸与暖黑曜石双主题典藏罗盘设计语言完成最后三大高频面板精修：评审与健康体检（黄铜顶线、罗盘清单徽章、矿物色状态圆点胶囊与精装索引行）、画板变更历史（罗盘时钟衬线标头、批次计数徽章与柔和回滚胶囊）以及图谱搜索面板（黄铜顶线与计数徽标）。 | Completed full-app Warm Parchment & Warm Obsidian archival craft unification across Board Review Hub (brass hairline, compass checklist emblem, mineral status dots & framed index rows), Revision History (compass ledger cards & refined rollback pills), and Atlas Search. |

## v0.39.0（2026-12-27）

### 音频卡一键记时间戳与导出、大纲、快捷键面板典藏级视觉统一 / Inline Audio Timestamp Pinning & Utility Sheet Archival Unification

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 音频卡内嵌一键记时间戳 / Inline Audio Card Timestamp Pinning (`⏱`) | 画板音频卡播放栏新增一键「记时间戳」按钮，试听课程录音或语音备忘时即刻生成关联原音频的 `[mm:ss]` 时间戳笔记卡（自动复制 `[mm:ss]` 到剪贴板并建立有向语义边），无缝接入知识锁与路径成文。 | Added a 1-click **Pin Timestamp** button right on inline canvas audio cards to spawn linked `[mm:ss]` timestamp notes beside the recording (and copy `[mm:ss]`), multiplying seamlessly with Knowledge Locks and Trail-to-Essay. |
| 实用面板典藏设计系统统一 / Utility Sheet Archival Design Unification | 全面统一分享与学术引用（对称 2×2 出版网格、零截断标签与精装引用预览）、画板大纲（罗盘衬线标头）、快捷键铭牌（黄铜顶线与最新功能速查）及卡片关系迷你星图双环黄铜焦点胶囊，在暖羊皮纸与暖黑曜石双主题下达到一致的典藏级视觉体验。 | Unified Share & Academic Citations (symmetrical 2×2 publishing grid, zero-truncation badges & framed bibliography preview), Board Outline, Keyboard Shortcuts plate, and Card Relations Mini-Graph focal double-ring across Warm Parchment and Warm Obsidian. |

## v0.38.0（2026-12-27）

### 交互式音视频时间戳锚点与日常核心界面典藏级视觉精修 / Interactive Media Timestamp Anchors & Everyday Archival Craft Pass

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 交互式音视频时间戳锚点 / Interactive Media Timestamp Anchors (`[04:12]`) | 在任意空间卡片、笔记与知识锁中书写 `[04:12]` 或 `[1:02:15]` 自动渲染为暖金交互芯片（严格跳过代码块、公式与标准 Markdown 链接），点击即刻定位播放当前画板音频或视频对应秒点；视频剧场顶栏新增「记时间戳」，一键生成关联原视频的时间戳笔记卡。 | Bare `[04:12]` and `[1:02:15]` spans in spatial cards, notes, and Knowledge Locks render as clickable warm-gold timestamp chips (skipping code, math, and standard Markdown links) that seek local audio/video cards to the exact second; Video Theater gains a 1-click **Pin Timestamp** button spawning a linked timestamp note. |
| 日常核心界面典藏级精修 / Archival Craft Pass (Light & Warm Obsidian) | 以暖羊皮纸与暖黑曜石双主题典藏工艺全面打磨四大高频日常界面：随手记（衬线标头、罗盘徽章与 30 天精装热力卡）、快速建卡（黄铜顶线、`⌥⌘C`/`⌘↩` 键帽与矿物状态胶囊）、卡片关系迷你星图（星盘轨道环、流金弧形连线与柔光焦点胶囊）及命令面板（左侧黄铜激活指示条）。 | Elevated four high-frequency everyday surfaces in both Warm Parchment and Warm Obsidian: Global Inbox (serif header, compass emblem & framed 30-day activity folio), Quick Capture (brass top hairline, `⌥⌘C`/`⌘↩` keycaps & mineral status pills), Card Relations Mini-Graph (astrolabe ring & curved Bezier spokes), and Command Palette leading brass focus accent. |

## v0.37.0（2026-12-27）

### 离线 CoreML 语义桥接雷达、拓扑路径成文、全链路 `{{填空}}` 高亮与典藏级视觉精修 / On-Device CoreML Semantic Bridges, Topological Trail-to-Essay, Native `{{Cloze}}` Highlighting & Archival Craft Pass

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 离线 CoreML 语义桥接雷达 / On-Device CoreML Semantic Bridges (`⇧⌘G`) | 复用搜索旁路缓存的 512 维 CoreML 句向量与 `Accelerate` (`vDSP`) 余弦计算，在全图谱桥接雷达中自动发现**零关键词重叠**的跨板/跨簇深层同构桥接（展示「语义 XX%」徽标）；升级 `NLTokenizer` 纯词信号提取与无重叠星图自适应排布（360 节点仅 **1.54 ms**）。 | Reuses cached 512-dim CoreML passage embeddings + `Accelerate` (`vDSP`) cosine scoring to discover cross-cluster/cross-board bridges with **zero keyword overlap** (`Semantic XX%` badge), alongside `NLTokenizer` pure-word signal extraction and collision-free constellation layout (360 nodes in **1.54 ms**). |
| 拓扑路径成文 / Topological Trail-to-Essay (`路径成文`) | 支持从画板多选浮栏、邻域聚焦、`⌘K` 命令面板及表格/看板批量条一键将多张空间卡片按有向语义边与父子拓扑序组装为完整无截断的 Markdown 长文草稿，保留 `[[双链]]`、`{{填空}}`、有向边过渡语与去重 APA 参考文献，直接移交笔记工作台配合 `⌘J` 行内 AI 精修。 | Converts multi-selected cards, Neighborhood Spotlight trails, or Table/Kanban batches into an untruncated long-form Markdown draft ordered topologically along directed semantic links & parent hierarchy, preserving `[[WikiLinks]]`, `{{cloze}}`, edge transition cues, and deduplicated APA References, handing off directly into WritingDesk (`⌘J` Inline AI ready). |
| 全链路 `{{填空}}` 高亮与第六轮 8 项加固 / Native `{{Cloze}}` Highlighting & Round-6 Hardening | 画板卡片、笔记预览与回答流原生以暖金点线渲染 `{{填空}}` 并严格跳过代码块与 `$...$`/`$$...$$` 公式；修复跨板已激发桥接退场、删除画板清理知识锁、每日日志跨板 `[[板/卡]]` 双链、遮罩层隔离 `⌘D`/`⌘Z`、早醒定时器与看板拖拽高亮等全部 8 项边界问题。 | Native warm-gold dotted `{{cloze}}` highlighting across canvas cards and Markdown previews (strictly skipping code and LaTeX math); resolved all 8 Round-6 findings including retiring already-sparked cross-board bridges, pruning recall decks on board deletion, qualified cross-board daily journal links, overlay `⌘D`/`⌘Z` gating, and Kanban drop-target highlights. |
| 典藏级美学精修与双主题 2× Retina 验收 / Archival Art-Piece Craft & 2× Retina Showcase | 以「暖羊皮纸 / 暖黑曜石」典藏质感全面重铸知识锁学习卡片（黄铜顶线、四色键帽评分卡）、表格/看板（真实矿物语义色胶囊与泳道顶条）、星图雷达（星盘刻度环与流金贝塞尔桥接弧）及设置中心，并构建自动化 2× Retina 双主题视觉验收与门面截图流水线。 | Elevated Knowledge Locks (archival brass folio & semantic 1–4 keycap deck), Table/Kanban (mineral semantic pills & lane accent hairlines), Atlas Bridge Radar (cartographic astrolabe rings & luminous golden Bezier arcs), and Settings Center to archival Warm Parchment / Warm Obsidian craft with automated 2× Retina visual capture. |

## v0.36.0（2026-12-26）

### 零冗余表格与看板双视图、知识锁主动回忆、全图谱桥接雷达与深度打磨 / Zero-Duplication Table & Kanban, Knowledge Locks Active Recall, Atlas Bridge Radar & Hardening

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 零冗余表格与看板双视图 / Zero-Duplication Table & Kanban (`⌥⌘B`) | 无需维护独立数据库，直接将画板真实空间卡片投影为可多选排序的**表格**与按状态/分组拖拽的**看板**；每次状态更改与列拖拽均为单事务原子修改（支持 `⌘Z` 撤回），多选可直接触发「跨界类比（Analogy Spark）」与综合综述。 | Project live spatial cards with zero duplication into a sortable multi-select **Table** and drag-and-drop **Kanban** (grouped by Status or Region); every edit is an atomic undoable canvas batch, and multi-select feeds straight into **Analogy Spark** & **Synthesis**. |
| 涌现式知识锁主动回忆 / Emergent Knowledge Locks (`⌥⌘R`) | 原生附着在任意卡片、PDF 冻结摘录、跨界类比卡与 Markdown `{{填空}}` 上的间隔复习引擎（SM-2+ / FSRS-lite）：`Space` 揭示、`1–4` 评分与下期间隔预览、`⌘O` 一键跳回冻结高亮的 PDF 原页与画板邻域；自动联动到期琥珀微标、表格/看板「待复习」筛选与 `⇧⌘D` 今日日志 `[[双链]]`。 | Native spaced-repetition overlay on any card, frozen PDF excerpt, Analogy Spark card, or Markdown `{{cloze}}` span (SM-2+ / FSRS-lite): `Space` reveal, `1–4` ratings, `⌘O` jump straight to the highlighted PDF page & spatial neighborhood; multiplies with due badges, Table/Kanban `Due Recall` filter, and Today's Journal `[[WikiLinks]]`. |
| 全图谱桥接雷达 / Atlas-Wide Graph & Bridge Radar (`⇧⌘G`) | 在可取消后台线程对全图谱所有画板执行秒级布局与关系分析（360 节点布局仅 4.3 ms），交互画布配套「桥接发现 / 核心枢纽 / 孤岛卡片」三栏雷达：自动识别远距离共享信号的跨域桥接对，支持一键跨板激发「跨界类比」并自动建立可追溯连线。 | Off-`@MainActor` workspace-wide graph & discovery engine (360-node layout in 4.3 ms) with an interactive pan/zoom canvas and **Bridges / Hubs / Orphans** rail: surfaces distant cross-cluster/cross-board bridge pairs with 1-click **Spark Analogy Bridge** synthesis & linking. |
| 第五轮 8 项深度加固 / Round-5 Hardening (8 Fixes) | 移除 `WKProcessPool` 编译警告；邻域聚焦迁至 `⇧⌘H` 并补齐中文输入法键码；消除异步图谱刷新徽章闪烁；PDF 页内搜升级非阻塞异步查找并隔离分屏快捷键；行内 AI 补传 ±500 字上下文、展示真实报错并防失焦断流；学术引用按 PDF 摘录去重；修复演示网格键盘穿透与改名日志重复建卡。 | Removed deprecated `WKProcessPool` warnings; moved Neighborhood Spotlight to `⇧⌘H` with IME keyCodes; fixed async link-pill flicker; made in-PDF search async without hijacking Split Studio keys; added ±500-char context, real error diagnostics & stream resilience to Inline AI; deduplicated PDF excerpt citations; fixed Slide Grid key leaks and renamed daily journal deduplication. |

## v0.35.0（2026-12-26）

### 局部关系迷你图、邻域聚焦、每日日志时间线、学术引用导出与演示总览网格 / Interactive Local Mini-Graph, Neighborhood Spotlight, Daily Journal, Academic Citations & Slide Grid

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 异步图谱索引、局部迷你图与邻域聚焦 / Async Graph, Mini-Graph & Neighborhood Spotlight | 将跨画板 `boardConnectionIndex()` 移出 `@MainActor` 改为可取消后台任务，彻底消除大工作区主线程刷新卡顿；关系面板内嵌可点击的放射状「局部关系迷你图」，画板新增 `⌥⌘H`「1 跳 / 2 跳邻域聚焦」，并在邻域浮栏支持一键对邻域发起「跨界类比」。 | Moved cross-board `boardConnectionIndex()` off `@MainActor` into a cancellable background task; embedded an interactive radial **Local Mini-Graph** in the connections popover and added `⌥⌘H` **1-Hop / 2-Hop Neighborhood Spotlight** on canvas with 1-click **Analogy Spark** on the focused web. |
| 每日日志与 30 天随手记时间线 / Daily Journal & 30-Day Activity Strip | 随手记新增 30 天捕获密度时间线条（点击任意日期按日筛选）；全应用新增 `⇧⌘D`「今日日志」，一键在当前画板打开或创建当日日志卡并幂等汇入今日随手记（重复拉取不重插，单步撤销）。 | Added a clickable **30-Day Activity Strip** in Global Inbox for day-level filtering, plus `⇧⌘D` **Today's Journal** to open or create a dated journal card on the active board and idempotently pull today's captures without duplication. |
| 学术引用导出与演示总览网格 / Academic Citations & Presentation Slide Grid | 分享与导出新增「学术引用」模式，自动读取 PDF 元数据、冻结网页与画板卡片生成 APA / MLA / Chicago / BibTeX 引用，支持一键复制或导出 `references.bib`；演示模式新增 `G` 键「总览网格」，支持全览跳转与 `Esc` 优先收起网格。 | Added **Academic Citations** mode in Share & Export supporting APA, MLA, Chicago, and BibTeX (deduplicated cite keys, LaTeX escaping, `references.bib` export); added the `G`-key **Slide Overview Grid** in Presentation Mode with Escape-first dismissal. |

## v0.34.0（2026-12-26）

### 行内 AI 写作伙伴、跨界类比综合、PDF 笔记分屏深读、未链接提及与专注模式 / Inline AI Writing Partner, Analogy Spark, Split PDF + Notes Studio, Unlinked Mentions & Zen Focus

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 行内 AI 写作伙伴与本机 Ollama 免密修复 / Inline AI Writing Partner & Local Ollama Fix | 全应用 Markdown 编辑器新增行内 AI 写作伙伴（选字条 `✨ AI` 或 `⌘J` 呼出，支持润色/精简/扩写/中英互译/通俗解释/修正语法及自定义指令，内置本机/云端透明隐私标签、实时流式生成、词与汉字级差异对比预览及单步 `⌘Z` 撤回替换/插入下方）；修复本机 Ollama（`127.0.0.1` / `localhost` / `[::1]`）无需 API 密钥直连流式生成。 | Added an archival **Inline AI Writing Partner** across every Markdown editor (`✨ AI` pill or `⌘J`, 6 one-click verbs + custom instruction, explicit Local/Cloud destination badge, live streaming, word/CJK inline diff preview, and single-undo Replace/Insert Below); fixed local Ollama/loopback endpoints to stream cleanly without requiring an API key. |
| 跨界类比综合与未链接提及 / Analogy Spark & Unlinked Mentions | 多卡空间综合新增「跨界类比（Analogy Spark）」一等意图，专门提炼不同领域卡片之间的结构同构映射表与“锁与钥匙”式知识迁移洞见（同步接入多选浮栏、重跑菜单与 `⌘K` 命令面板）；关系面板新增「未链接提及」一键转 `[[双链]]`，聚光灯聚焦栏支持 `#标签` 组合过滤，搜索面板升级键盘直达，提词器新增 `⌘+`/`⌘-`/`⌘0` 快速缩放。 | Added **Cross-Domain Analogy Spark** synthesis to uncover structural isomorphisms and Lock-and-Key knowledge transfers across selected cards (wired into the batch bar, re-synthesis menu, and `⌘K` palette); added 1-click **Unlinked Mentions** linking, Spotlight `#tag` filter chips, keyboard-first Atlas Search, and teleprompter `⌘+`/`⌘-`/`⌘0` font zoom. |
| PDF + 笔记分屏深读工作台与专注模式 / Split PDF + Notes Studio, PDF Power-Reader & Zen Focus | 资料库新增「PDF + 笔记分屏工作台」（`⌥⌘S`）与 `⌥⌘I` 一键引文入笔（自动生成 Markdown 块引用与页码标注，无笔记时自动新建）；PDF 阅读器新增原生大纲目录侧栏（`PDFDocument.outlineRoot`）、PDF 内 `⌘F` 搜索栏（含命中计数与上下跳转）及页码直跳胶囊；全工作台支持 `⇧⌘\` 沉浸专注模式，一键收起顶栏与侧栏专注读写。 | Added **Split-View PDF + Notes Reading Studio** (`⌥⌘S`) with 1-click **Insert Excerpt to Note** (`⌥⌘I`, auto-creating a note if needed); upgraded the PDF reader with a native outline TOC sidebar, in-PDF `⌘F` Find bar with match counts, and a clickable page-jump pill; added distraction-free **Zen Focus Mode** (`⇧⌘\`) hiding chrome with a minimal floating exit pill. |

## v0.33.0（2026-12-26）

### 日常写作精修、PDF 一键摘录、跨画板反链图谱、自定义多卡综合与多曲线作图 / Markdown Craft, PDF Excerpt Cards, Cross-Board Backlinks, Synthesis v2 & Multi-Curve Plotter

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 日常 Markdown 写作与 PDF 摘录 / Markdown Craft & PDF Excerpt | 全应用编辑器新增 `⌘B/I/E/⇧⌘X/⇧⌘T` 快捷键、智能列表续行与 `Tab` 缩进、选字悬浮格式条、粘贴/拖拽图片直入内容寻址资产库以及 `/quote` `/note` `/toggle` `/date` 新斜杠块；PDF 选句新增 `⌥⌘E` 一键「摘录为卡片」，自动冻结 `PDFAnchor`、建立 `direct_source` 语义边并在卡片头部显示可点击回源的 `p.N` 胶囊（单步 `⌘Z` 撤回）。 | Added `⌘B/I/E/⇧⌘X/⇧⌘T` formatting shortcuts, smart list continuation/indentation, floating selection formatting pill, native image paste/drop into Markdown, and `/quote` `/note` `/toggle` `/date` slash blocks; added `⌥⌘E` 1-click **Excerpt to Card** on PDF selections with frozen `PDFAnchor`, `direct_source` links, and clickable `p.N` jump pills (single-step `⌘Z` undo). |
| 跨画板反链图谱与多卡综合 v2 / Backlinks, Cross-Board Graph & Synthesis v2 | 关系面板升级为统一「连接与反链」视图，完整展示 `[[WikiLink]]` 反向链接（含上下文与跨画板提及）及「同时出现在其他画板」胶囊，`[[` 补全与点击正式支持跨画板跳转；多卡综合新增「自定义问题综合…」、100ms 节流实时格式化 Markdown 流式渲染与一键「重新综合 / 切换意图」。 | Upgraded the connections inspector with incoming `[[WikiLink]]` **Backlinks** (context snippets + cross-board mentions) and **Also on Other Boards** presence pills, plus cross-board `[[` autocomplete & navigation; upgraded multi-card synthesis with **Ask Selected Cards**, live formatted Markdown streaming, and **Re-synthesize / Switch Intent**. |
| 深色模式油墨、多曲线作图、缩放磁吸与讲义回放 v2 / Dark Inks, Multi-Curve Plotter, Resize Snap & Replay v2 | 全量 6 色草图/作图油墨升级深色模式自适应（全部 ≥ 5.0:1 WCAG AA 对比度）；黑板函数作图升级支持最多 3 条曲线同屏、自动二分求交点标注、`[-2π, 2π]` 区间、`↩` 确认与 `⌥⌘G` 快捷键；新增画板缩放磁吸参考线与实时 `W × H` 尺寸胶囊；离线 HTML 讲义升级顶部题号目录、键盘回放（`Space`/`←`/`→`）、`0.5×–4×` 四档倍速与暖夜深色切换。 | Made all 6 sketch/plot inks dark-mode adaptive (`≥ 5.0:1` WCAG AA contrast); upgraded Function Plotter to up to 3 simultaneous curves with automatic intersection detection, `[-2π, 2π]` presets, `↩` insert, and `⌥⌘G`; added canvas resize magnetic snap guides with `W × H` pills; upgraded offline HTML handouts with sticky Problem TOC, keyboard replay (`Space`/`←`/`→`), `0.5×–4×` speed cycle, and Warm Night dark mode. |

## v0.32.0（2026-12-26）

### 空间知识综合、斜杠编辑、磁吸参考线与理工科网课演播室跃升 / Spatial Synthesis, Slash Commands, Magnetic Guides & STEM Lecture Studio

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 多卡空间综合与智能排布 / Multi-Card Synthesis & Smart Layouts | 框选 2+ 画板卡片一键发起「综合对比」（共识与分歧 / 结构化综述 / 行动清单），自动建卡、嵌入 `[[双链]]` 与语义连线（联网实时流式推理、离线结构化降级、单步 `⌘Z` 撤回）；新增「整齐网格」与「脉络树」智能排布；卡片头部新增 O(1) 外链计数徽章一键直达关系面板。 | Select 2+ cards for one-click **Synthesize** (Consensus & Tensions / Structured Synthesis / Action Checklist) with inline `[[WikiLinks]]`, automatic semantic edges, live streaming, offline structured fallback, and single-step `⌘Z` undo; added **Tidy Grid** and **Flow Tree** layouts plus clickable card link-count pills. |
| Markdown `/` 斜杠菜单与磁吸参考线 / Slash Menu & Snap Guides | 全应用编辑器新增 `/` 斜杠命令菜单（11 类结构化块、智能光标落点、IME 与代码块保护、`/link` 无缝衔接 `[[` 双链）；拖拽画板卡片或分组实时显示 Figma 级 1pt 金色磁吸对齐线与等距胶囊，按住 `⌘` 随时切换自由拖拽。 | Added a `/` Markdown Slash Command Menu across all editors (11 structured blocks, smart caret placement, IME/fence protection, and `/link` handoff to `[[` WikiLinks); added Figma-grade 1pt golden magnetic snap guides & equal-spacing pills when dragging cards or regions (hold `⌘` to bypass). |
| 网课函数作图与板书回放 / STEM Function Plotter & HTML Ink Replay | 网课演播室新增交互式向量「函数作图」（安全递归下降公式解析、隐式乘法、渐近线断点、自动零点/极值标注、实时预览与单步撤销）；升级离线 `.html` 学生讲义导出，内置零外链的「播放板书推导」时序回放器（播放/暂停/单步/倍速/进度条）与干净 `@media print` 打印排版。 | Added an interactive vector **Function Plotter** to Lecture Studio (safe recursive-descent parser, implicit multiplication, asymptote splitting, auto root/extrema annotations, live preview, single-step undo); upgraded offline `.html` handouts with a zero-CDN chronological **Board Derivation Replay** scrubber and print-safe CSS. |

## v0.31.1（2026-12-26）

### 网课多模态识图、离线样卷与二轮体验精修 / Multimodal Lecture Vision, Sample Worksheet & Round-2 UX Polish

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 网课多模态视觉与样卷 / Lecture Vision & Sample Worksheet | 打通 OpenAI 兼容多模态视觉接口（支持 GPT-4o/4.1/5、Gemini、Claude、Qwen-VL、LLaVA 等），解锁黑板「圈问」、手写算式验算/提示与看图辅助；新增一键离线 3 题「体验示例试卷」（含几何向量图与双轨讲授/解析稿），提词器内恢复学生随堂观察栏与「揭晓参考解析」按钮。 | Wired OpenAI-compatible multimodal vision (`ProviderProfile.supportsVision`) across GPT-4o/4.1/5, Gemini, Claude, and Qwen-VL for Circle & Ask, handwriting check/hints, and visual prompts; added a 1-click offline 3-problem Sample Worksheet (`StarterWorksheet`) and restored in-teleprompter Student Observation & Reveal Answer controls. |
| 暖夜深色与全量双语 / Warm Obsidian & Localization | 提升暖夜深色模式次级文字与占位符对比度至 WCAG AA/AAA；修复设置中心与插件商店在英文环境下的残留硬编码中文；统一搜索、关系面板、分享与评审中心的暖纸控件（消除默认系统蓝框与原生 Checkbox）。 | Raised Warm Obsidian dark mode contrast to WCAG AA/AAA (`≥ 10.18:1` primary, `≥ 4.78:1` secondary); fixed remaining English localization leaks in Settings & Plugins; unified archival warm-parchment controls across Search, Relations, Share, and Review Hub. |
| 防误触与错误恢复 / Safety Gates & Recovery | 「下课小结」新增「继续上课」安全撤回按钮；「噗噗」侧栏新增明确失败态、一键重试与「去配置模型」引导；画板公开分享与局域网分享增加发送前确认门控。 | Added a safe **Continue Class** escape hatch on End-of-Class; added explicit failure state, retry, and **Configure Model** action in Pupu sidebar; added pre-publish confirmation gates to Board Share & LAN Share. |

## v0.31.0（2026-12-26）

### 全链路体验、网课演播室、语义检索与性能升级 / UX Overhaul, Lecture Studio, Semantic Search & Performance

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 首用与模型配置 / Onboarding & Models | 统一首次图谱路径至 `~/Documents/Living Atlas` 并内置免配模型即可探索的示例图谱；模型设置新增 DeepSeek / OpenAI / Anthropic / Gemini / Ollama 预设与「测试并保存」，修复修改地址清空密钥与默认 `deepseek-chat`。 | Unified initial atlas storage under `~/Documents/Living Atlas` with an offline-ready Starter Atlas; added one-click provider presets with **Test & Save** and fixed URL-edit key clearing. |
| 画板、整理与资料库 / Canvas, Organize & Library | 修复打开「噗噗」侧栏致卡片正文变白；AI 整理升级为三档一键意图预设并折叠高级选项；「记录」页修复 SQLite 时间戳并支持行内确认撤回；「资料库 → 原文」新增 196pt 左侧 PDF 目录与拖放导入；Markdown 预览自动提交初版，即刻支持批注与追问；`⌘K` 高频动作前置并增加底部渐隐。 | Fixed Pupu sidebar blanking expanded cards; added 3 one-click AI Organize intent presets; fixed History SQLite timestamps with inline Rollback; added a 196pt PDF sidebar with drag-and-drop; auto-publish Markdown drafts on Preview; prioritized daily actions in `⌘K`. |
| 网课演播室 / Lecture Studio | 解耦为可选插件 `atlas-lecture-studio`；黑板顶栏直出激光笔、撤销与学生窗（含直播/冻结状态胶囊），欢迎卡支持拖入 PDF/题图铺卷；暗色毛玻璃提词器新增题号进度与无讲稿一键随堂备课卡；画笔弹窗与下课小结统一暖纸视觉并支持自由板书课统计。 | Decoupled into opt-in `atlas-lecture-studio` plugin; added direct Laser, Undo, and Live/Frozen Student Stage controls plus welcome-card drag-and-drop; unified dark-glass teleprompter styling with pacing counter and empty-note brief CTA; added archival pen inspector and freehand End-of-Class recap. |
| 本地语义检索 / Local Semantic Search | 升级多窗口最大池化向量与混合 RRF 融合（18 题独立留出集 Top-1 从 9/18 跃升至 15/18，MRR 0.6806 → 0.8981；6 题营地集 Top-1 达 6/6，MRR 1.0000），修复大纲筛选误匹配合成未分组标题。 | Upgraded local semantic retrieval with multi-window max-pooled embeddings and weighted RRF (holdout Top-1 `9/18 → 15/18`, MRR `0.6806 → 0.8981`; camp Top-1 `6/6`, MRR `1.0000`) and fixed synthetic loose-section outline filtering. |
| 300 卡性能与内存 / 300-Card Perf & Memory | 新增 GPU 合批密集概览 `DenseOverview`、连线障碍空间索引与共享无持久化 WebKit 宿主：同屏 300 卡平移回调 p95 从 `31.92 ms` 降至 `16.73 ms`（-47.6%），6 阅读器总 RSS 中位数下降约 19.6%，同步升级丝滑五次曲线运镜。 | Added GPU-batched `DenseOverview`, edge obstacle spatial indexing, and a shared non-persistent WebKit host: 300-card pan p95 dropped `31.92 ms → 16.73 ms` (`-47.6%`), 6-reader median RSS fell ~19.6%, paired with quintic cinematic tour glides. |

## 历史记录 / Earlier Releases

### Wave 25–26 · macOS

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| Wave 25 · 评审收件箱 / Review & Health Inbox | 「复制待解决清单」把待解决评审复制为 Markdown 待办清单。 | **Copy open reviews** copies open reviews as a Markdown checklist. |
| Wave 25 · 离线 HTML / Offline HTML | 阅读时按 `T` 回到顶部，点画板缩放读数在 `100%` 与「全图」之间切换。 | Press `T` to go to the top of a card. Click the zoom pill to toggle between `100%` and **Fit**. |
| Wave 26 · 画板大纲 / Board Outline | 「复制分区 Markdown」按大纲顺序复制分区的直属卡片。 | **Copy region Markdown** copies a region’s direct cards in outline order. |
| Wave 26 · 离线 HTML / Offline HTML | 按 `F` 居中匹配，按 `R` 清除状态和搜索筛选，按 `?` 查看快捷键。 | Press `F` to frame matches, `R` to clear status and search filters, and `?` for the shortcuts dialog. |

### Wave 23–24 · macOS

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| Wave 23 · 历史差异 / History diff | 历史差异检查器可切换「全部」「新增」「修改」「移除」。 | Filter the History Diff Inspector by **All**, **Added**, **Edited**, or **Removed**. |
| Wave 23 · 离线 HTML / Offline HTML | 阅读器可一键复制围栏代码块。画板用 `1` 恢复 100% 缩放，用 `+` 和 `-` 放大或缩小。 | Copy fenced code blocks in one click. Use `1` for 100% zoom and `+` or `-` to zoom in or out. |
| Wave 24 · 离线 HTML / Offline HTML | 长卡片阅读器新增圆形「回到顶部」按钮。有筛选结果时，「居中匹配」可将匹配卡片移入视野，缩放最高为 100%。 | Long cards gain a circular **Back to top** button. When filters return results, **Frame matches** brings them into view at up to 100% zoom. |
| Wave 24 · 复制整板 / Board copy | 按 `⌘K` 选择「复制整板 Markdown」，将当前画板的 Markdown 复制到剪贴板。 | Choose **Copy Full Board Markdown** in `⌘K` to copy the current board’s Markdown to the clipboard. |

### Wave 21–22 · macOS

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| Wave 21 · 标签与定位 / Tags and navigation | 用只读命令 `atlas board tags --format json\|markdown` 查看标签，或按 `⌘K` 选择「复制画板标签清单」。离线 HTML 卡片阅读器可用「定位到画板」或 `G` 返回卡片位置。 | List tags with the read-only `atlas board tags --format json\|markdown` command or choose **Copy Board Tags** in the `⌘K` palette. In the offline HTML card reader, **Locate on board** or `G` returns to the card’s position. |
| Wave 22 · 画板概览 / Board at a Glance | 评审收件箱显示卡片数、分组数、字数和预计阅读时长。点选状态即可聚焦对应卡片。待解决与已解决标记并存时，可按解决状态筛选。 | The Review & Health Inbox shows board totals and reading time. Click a lifecycle status to open Board Spotlight. Reviews offers **All**, **Open**, and **Resolved** when both kinds of mark are present. |

### Wave 19–20 · macOS

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| Wave 19 · 大纲与详情 / Outline and detail | 画板大纲（`⇧⌘O`）可逐组折叠、全部收起或全部展开，筛选时自动展开匹配分组。卡片详情通过 `BoardReadingStats` 显示中英文版字数与预计阅读时长。 | Board Outline (`⇧⌘O`) adds collapsible regions, Collapse all, Expand all, and automatic expansion of filter matches. Card Detail uses `BoardReadingStats` for Chinese and English word counts and reading times. |
| Wave 20 · 阅读统计 / Reading stats | 卡片详情在编辑时实时更新统计。离线 HTML 阅读器在打开卡片和翻页时显示双语统计，正文无可计数字词或打印时隐藏。 | Card Detail updates reading stats as you type. The offline HTML reader shows a localized count and reading time on open and on each page turn. Empty and image-only cards and printouts omit the summary. |

### Wave 17–18 · macOS

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| Wave 17 · CLI / 快捷键 | 用 `atlas search --format markdown --query "潮汐"` 或 `atlas canvas list --format markdown` 输出 Markdown。按 `⌘/` 查看同步更新的「快捷键与手势」。 | Export search results with `atlas search --format markdown --query "tide"` or list boards with `atlas canvas list --format markdown`. The updated Shortcuts & Gestures sheet opens with `⌘/`. |
| Wave 18 · 离线 HTML / Offline HTML | 用页脚按钮或 `[`、`]` 按状态和搜索筛选顺序翻页。等宽数字显示页码，旁边标出所属分组。正文有至少三个非空的一至三级标题时，可从标题栏跳到对应段落。 | Page through status and search matches with the footer buttons or `[` and `]`. A tabular counter shows the position alongside the region. Cards with at least three nonempty level 1–3 headings gain a heading jump bar. |

### Wave 15–16 · macOS

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 历史差异 / History diff | 历史差异检查器可复制 Markdown 变更摘要。命令行支持 `atlas board diff --format markdown`，搭配 `--batch` 或 `--since` 选择范围。 | Copy a Markdown change summary from the History/Diff Inspector or run `atlas board diff --format markdown` with `--batch` or `--since`. |
| 快速新建卡片 / Quick Capture | 标题和正文改用暖纸色 `AtlasInputWell` 输入框，可点选待定、已定稿、风险或砍项状态标签。 | Quick Capture uses warm-parchment `AtlasInputWell` fields for the title and body, with optional Pending, Finalized, Risk, and Cut status pills. |
| 复制 / Copy | 右键单卡可「复制 [[链接]]」。按 `⌘K` 可复制当前画板的大纲、评审摘要或会议行动纪要。 | Choose **Copy [[Link]]** from a card’s context menu. Press `⌘K` to copy the current board outline, review summary, or meeting action brief as Markdown. |

### Wave 12–14 · macOS

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| Markdown | 评审收件箱和画板大纲新增复制按钮。命令行可用 `atlas board doctor --format markdown` 输出评审摘要，用 `atlas board outline --format markdown` 输出大纲。 | Copy Markdown from the Review & Health Inbox or Board Outline. Use `atlas board doctor --format markdown` for the review summary or `atlas board outline --format markdown` for the outline. |
| 卡片关系 / Card relations | 关系面板用暖黄铜色标出搜索词，链接数量使用等宽数字。 | The card relations popover uses warm-brass search highlights and tabular digits for link counts. |
| 离线 HTML / Offline HTML | 按 `/` 跨标题和正文搜索多个词，标题命中词以暖黄铜色显示。`Enter` 打开首项，`Esc` 清空或退出搜索，`0` 查看全图。 | Press `/` for live multi-term search across card titles and bodies, with warm-brass title highlights. `Enter` opens the first result, `Esc` clears or leaves search, and `0` fits the board. |

### Wave 10–11

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 搜索高亮 / Search highlights | Mac 命令面板（`⌘K`）在标题和副标题中用淡黄铜色标出搜索词，画板大纲（`⇧⌘O`）在区域和卡片标题中标出搜索词。 | Warm-brass highlights mark query terms in Mac Command Palette (`⌘K`) titles and subtitles and Board Outline (`⇧⌘O`) region and card titles. |
| Obsidian | Mac 上运行 `atlas board export-card-obsidian --id <card-id>` 可导出单卡笔记。跨平台 MCP stdio 提供 `export_card_obsidian`。 | Export one card with `atlas board export-card-obsidian --id <card-id>` on Mac or the cross-platform MCP stdio tool `export_card_obsidian`. |
| 待审阅大纲 / Open reviews | `atlas board outline` 和 `atlas-rs outline` 均支持 `--only-open-reviews`。跨平台 MCP stdio 工具 `board_outline` 接受 `"only_open_reviews": true`。 | Filter `atlas board outline` or `atlas-rs outline` with `--only-open-reviews`. The cross-platform MCP stdio tool `board_outline` accepts `"only_open_reviews": true`. |
| 离线 HTML / Offline HTML | Mac 和跨平台客户端导出的画板均支持暖夜深色阅读和 `@media print` 打印版式。 | Offline HTML exports from both clients support Warm Night dark mode and a print layout via `@media print`. |

### Wave 8–9

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 快捷键与手势 / Shortcuts & Gestures | Mac 按 `⌘/`、跨平台客户端（含 Android）按 `?` 打开速查表。 | Open the reference sheet with `⌘/` on Mac or `?` in the cross-platform client, including Android. |
| 大纲 / Outline | Mac 大纲显示分组、卡片和待审阅总数。「有待审阅」可与搜索同时使用。运行 `atlas board outline`（Mac）或 `atlas-rs outline`（跨平台）可只读输出结构化大纲。 | The Mac outline shows region, card, and open review totals. Combine **Open Reviews** with search. Read a structured outline with `atlas board outline` (Mac) or `atlas-rs outline` (cross-platform). |
| 跨平台 / Cross-platform | 浮动按钮、`N` 或 `Mod+Shift+N` 打开快速捕捉面板。单卡可「复制为 Obsidian 笔记」。Canvas Spotlight 可筛选审阅状态并实时显示匹配数。 | Open the Quick-Capture sheet with the floating button, `N`, or `Mod+Shift+N`. Use **Copy as Obsidian Note** on one card. Canvas Spotlight adds a review filter and live match count. |

### Wave 5–7

| 功能 / Feature | 简体中文 | English |
| --- | --- | --- |
| 导航 / Navigation | Mac 上按 ⇧⌘O 打开画板大纲并快速跳转。跨平台客户端（含 Android）也支持大纲与快速跳转，以及输入 `[[` 实时补全链接。 | Open Board Outline with ⇧⌘O on Mac. The cross-platform client, including Android, also supports outline navigation, Quick-Jump, and live `[[` WikiLink autocomplete. |
| Obsidian | 通过 `atlas board export-obsidian` 导出整库。跨平台客户端可导出目录或 `.zip`。Mac 新增「复制为 Obsidian 笔记」，保留单卡属性、链接与评审标注。 | Export a vault with `atlas board export-obsidian` or choose a directory or `.zip` in the cross-platform client. On Mac, **Copy as Obsidian Note** preserves a card’s properties, links, and review callouts. |
| GitHub 同步 / Sync | 跨平台客户端可并排查看本机和云端冲突。Mac 顶栏同步面板可查看最近提交、立即同步或打开工作台对比冲突。 | Compare local and cloud conflicts side by side in the cross-platform client. The Mac sync popover shows the last synced commit and offers **Sync Now** and **Review Conflict**. |
| 构建 / Builds | 新增 Windows x64（NSIS、MSI）和 Android ARM64 APK 的 GitHub Actions 构建模板。 | Build Windows x64 NSIS and MSI installers and an Android ARM64 APK with the [GitHub Actions template](Tools/github-crossplatform-ci.yml). |

## v0.30.0

| 功能 | 简体中文 | English |
| --- | --- | --- |
| 媒体 / Media | 视频、音频、网页及本地 HTML 卡片可在媒体剧场展开。`kind: file` 支持内置全窗口 PDF 阅读。原图灯箱可播放 GIF、APNG、动态 WebP，并支持触控板双指平移。 | Open video, audio, web pages, and local HTML in Media Theater. Read PDF file cards (`kind: file`) in the full-window PDF theater. The full-resolution lightbox supports animated GIF, APNG, and WebP with two-finger trackpad panning. |
| 字体 / Type | 内置霞鹜文楷与 Excalifont，搭配中文和手绘拉丁字母、数字，许可证均为 SIL OFL-1.1。 | Bundled LXGW WenKai Lite and Excalifont pair Chinese text with hand-drawn Latin letters and digits under SIL OFL-1.1. |
| 导航 / Navigation | 输入 `[[` 补全区域或卡片。通过 `[[WikiLinks]]` 或 `#atlas:` 胶囊跳转，用 ⌘[ 逐步返回。点击 ▶ 或按 ⇧⌘P 开始区域巡览演示。 | Type `[[` for live region and card suggestions. Follow `[[WikiLinks]]` and `#atlas:` jump capsules, then press ⌘[ to step back. Start Region Tour Slides with ▶ or ⇧⌘P. |
| 数位笔 / Stylus | 支持真实压感笔迹、笔尾自动擦除与笔尖悬停预览。 | Native macOS tablet input supports pressure ribbons, automatic tail erasing, and hover nib previews. |
| 同步 / Sync | 首款官方插件 `atlas-github-sync` 使用钥匙串保存 PAT，以原子提交发布 gzip 快照、去重附件和可读的 `boards/*.md`。三方比较检测冲突，拉取前保存 `.latlas` 备份。支持顶栏同步、⌘K 立即同步和后台自动同步。 | The first official plugin, `atlas-github-sync`, keeps its PAT in Keychain and atomically publishes gzip snapshots, deduplicated assets, and readable `boards/*.md`. Three-way conflict checks and pre-pull `.latlas` backups protect local edits. Sync from the top bar, from ⌘K, or automatically in the background. |
| Obsidian | 将当前画板或整个图谱导出为 Markdown 库，包含 `README.md` 索引、`Boards/*.md`、可选的 `Cards/*.md`、YAML frontmatter、待处理评审的 Obsidian 标注块及去重的 `assets/`。 | Export a board or workspace as a vault with a `README.md` index, `Boards/*.md`, optional `Cards/*.md`, YAML frontmatter, Obsidian callouts for open reviews, and deduplicated `assets/`. |
| 冲突预览 / Conflict preview | 并排比较本机与云端的设备、画板数、附件数、快照大小和各端独有的画板，再决定保留哪个版本或另存副本。 | Compare local and cloud devices, board and attachment counts, snapshot sizes, and boards unique to each side before choosing a version or saving a copy. |
| 手机预览与速记 / Phone preview and capture | 一键开启原生共享，经 Wi-Fi 或 Tailscale 扫码即可在手机浏览器中预览画板并添加速记。无需额外依赖，每次共享使用独立配对令牌。 | Start the native bridge in one click, then scan the QR code over Wi-Fi or Tailscale to preview the board and add quick notes. The bridge has no extra dependencies and uses a per-session pairing token. |
| Android | v0.30.0 `arm64-v8a` 客户端与 Mac 兼容 GitHub 云同步，支持 `atlas-media` 媒体卡片、`[[WikiLinks]]`、区域巡览、触屏与压感笔绘图、手机卡片编辑和 Android 返回键导航，内置 Excalifont 与 FiraCode。 | The v0.30.0 `arm64-v8a` companion supports Mac-compatible GitHub sync, `atlas-media` rich cards, `[[WikiLinks]]`, Region Tour, touch and pressure-sensitive stylus sketching, card editing, and Android Back navigation. Excalifont and FiraCode are bundled. |
