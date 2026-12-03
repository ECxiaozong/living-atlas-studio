# Living Atlas Studio

[English](README.en.md)

Windows 桌面和 Android 共用画板界面。Rust 内核直接读写 macOS schema v1 图谱。CLI、MCP、本地预览和 Tauri 共用画板、变更历史、评审批注和导出逻辑。Web 与 Tauri 也共用噗噗会话。

## 离线运行

从本目录运行。macOS 和 Linux 使用系统 SQLite，需要启用 JSON 函数。测试直接加载同仓库 macOS 应用的 `schema.sql`，在临时目录中建立 SQLite 文件。Rust 工作区没有第三方 crate，前端也无需安装 npm 依赖。

```sh
cargo test --locked --offline
node --test web/tests/*.test.mjs
cargo run --locked --offline -p atlas-cli -- info --workspace "/path/to/workspace"
cargo run --locked --offline -p atlas-cli -- marks --workspace "/path/to/workspace" --unresolved
cargo run --locked --offline -p atlas-cli -- export --workspace "/path/to/workspace" --output atlas.md
cargo run --locked --offline -p atlas-cli -- export --workspace "/path/to/workspace" --action-items-only --output meeting-action-brief.md
cargo run --locked --offline -p atlas-cli -- serve --workspace "/path/to/workspace" --port 7788
```

浏览器访问 `http://127.0.0.1:7788`。要在手机直接打开同一图谱，请参照下方的扫码步骤。

`info` 输出画板、分组、卡片、未解决批注和文字贴纸计数。`marks` 输出 `marks`、`total`、`sketch_annotations` 和 `next_offset`。可用 `--canvas ID` 指定画板。Markdown 按画板和分组保留正文、表格、插件块、草稿、附件引用、批注和贴纸坐标，并明确标记 `[砍项]`。迁移附件二进制时携带图谱目录或图谱 ZIP。

「导出 → 离线 HTML」生成当前画板的单文件快照，含正文、完整表格、评审批注和文字贴纸。浏览器可离线切换暖羊皮纸和暖夜深色、按状态聚焦，以及从批注跳回画板。按 `/` 搜索标题和正文，空格分隔的词须全部命中。点击结果可定位卡片，按 `Enter` 定位首条。在搜索框内按 `Esc` 清空，再按一次移出焦点。在搜索框外按 `0` 查看全图。打印或存为 PDF 时，`@media print` 将全部卡片和批注排成白底、衬线字体的分页文稿。Web 使用 `GET /api/export?format=html&canvas=ID`，CLI 默认导出图谱当前画板。

「导出 → 导出 Obsidian 知识库 (.zip)」将各画板的笔记、WikiLink 和引用的附件打包。CLI 可用 `atlas-rs export-obsidian --workspace DIR --output notes.zip`，将输出改为新目录名即可直接生成知识库目录。只需一张卡片时，打开卡片并选择「复制为 Obsidian 笔记」。CLI 使用 `atlas-rs export-card-obsidian --workspace DIR --id CARD_ID [--output FILE]`，默认将笔记写到标准输出，`CARD_ID` 为卡片的放置 ID。同一份 Markdown 可通过 MCP 工具或 Tauri 命令 `export_card_obsidian` 获取，HTTP 使用 `GET /api/cards/obsidian?id=PLACEMENT_ID`。

「导出 → 会议行动清单」保留待定、风险、砍项、有未解决批注或关联手绘贴纸的卡片，以及相关分组、未解决批注和文字贴纸。Web 路由为 `GET /api/export?action_items_only=1`。CLI 的 `export` 省略 `--output` 时输出到 stdout，原有的 `export-markdown --output` 仍可使用。

## 手机扫码查看

让手机和电脑连接同一个 Wi-Fi。Tauri 桌面端打开图谱后，从顶部或 `⌘K` / `Ctrl+K` 选择「手机扫码查看」，再选择「开启局域网分享」。关闭弹窗后仍可访问。选择「停止分享」、切换图谱或退出应用会关闭监听。

通过 CLI 分享时，在电脑上运行以下命令。Windows 把 `atlas-rs` 换成 `atlas.exe`。

```sh
atlas-rs serve --workspace "/path/to/workspace" --qr
```

`--qr` 会自动选择本机的局域网地址，并打印可用手机相机扫描的二维码。也可在电脑浏览器的「手机扫码查看」弹窗里扫码或复制链接。如果 VPN 或多网卡导致自动选择的地址不对，可用 `--host` 指定电脑的 Wi-Fi IP。防火墙需要允许该端口的局域网访问。停止 CLI 进程会关闭分享。

分享使用 HTTP，能访问该端口的设备无需登录即可读写所选图谱，请在可信网络使用。只读 `GET /api/lan-share` 返回 `listen_address`、`url` 和 `svg`。只绑定环回地址或找不到可用地址时，后两项为 `null`。

## 工程结构

| 目录 | 职责 |
| --- | --- |
| `crates/atlas-core` | SQLite C FFI 和事务、JSON、画板查询、画板与会话写回、Markdown、插件协议 |
| `crates/atlas-cli` | 原生 CLI，包含 `info`、`marks`、`board`、`batch`、`widget`、`export`、`serve`、`mcp` |
| `crates/atlas-server` | HTTP 和静态文件，提供 `/api/board`、`/api/assets/:file`、`/api/cards/move`、`/api/cards/create`、`/api/thread`、`/api/export` 以及画板模板、历史查询和回滚路由 |
| `web` | HTML/CSS、原生 ES Modules 和 TypeScript 契约。浏览器语言驱动中英词表 |
| `src-tauri` | Tauri 2 命令、应用文件协议、图谱 ZIP 导入导出。独立 Cargo manifest 和锁文件 |

### 画板

#### Markdown 建板与同步

```sh
atlas-rs board create --workspace DIR --title "设计评审" --markdown review.md --apply
atlas-rs board sync --workspace DIR --board BOARD_ID --markdown review.md
atlas-rs board sync --workspace DIR --board BOARD_ID --markdown review.md --prune-protected --apply
atlas-rs batch rollback --workspace DIR --batch BATCH_ID
atlas-rs export --workspace DIR --format html --output review.html
```

`--markdown -` 从标准输入读取 UTF-8。省略 `--apply` 会预览变更。用 `##` 划分大区，用 `###` 或列表建立卡片。在大区或卡片标题末尾加 `<!-- atlas:key=review -->`，改名后仍能匹配同一条目。建板结果的 `board_id` 用于同步，`batch_id` 用于回滚。同步保留受保护卡片的坐标和正文。`--prune-protected` 清理源文已删除的内容，保留未解决批注、人工卡片和仍在使用的连线所依赖的条目。

顶部「外观」可选暖羊皮纸、暖夜深色或跟随系统。首次打开使用暖羊皮纸。Studio 随包提供 Excalifont 和等宽字体 Fira Code，离线可用，两者均采用 SIL OFL-1.1 许可。已加载的插件会收到新的 `hostTheme`。

用卡片标题旁的手柄拖动卡片。聚焦手柄后可用方向键微调，按住 Shift 每次移动 10 个画板单位。「新建便利贴」把新卡片放在视口中心。移动与创建将内容、坐标及变更历史写入图谱。手机支持单指平移和双指缩放。

从画板底部开始巡演，左右方向键换站，Esc 退出。默认按顶层分组的 y、x 坐标排序，无分组时使用顶层卡片。可读取 `view.board.tour.v1.<canvasId>` 或 `board.tour.v1.<canvasId>` 中的自定义路线，例如 `{"stops":[{"regionID":"group-id","title":"开场"},"second-group-id"]}`。不存在的站点会跳过。

#### 小地图、批量编辑和文字贴纸

桌面右下角的小地图显示大区、卡片和当前视口。点击可平移到对应位置，也可以拖动视口框。按 `M` 或点击「小地图」切换展开状态，窄屏默认收起。

按住 `Shift` 点击卡片可选中或取消选中。批量操作条支持设为待定、风险、已定稿或砍项，以及左对齐、顶对齐和水平分布。风险可与生命周期状态并存。水平分布至少需要三张卡片，按卡片之间的空隙等距排列。空间不足时，从左向右排开卡片。每次提交生成一条变更记录，可在「历史」中整批回滚。

在工具栏或 `⌘K` / `Ctrl+K` 面板选择「添加文字贴纸」，再点击或轻触画板上的位置。按 Enter 可将贴纸放在视口中央，右键点击空白画板可直接输入。点击已有文字贴纸可打开删除入口。图谱仍使用 SQLite schema v1。贴纸沿用 macOS 的 `canvas.<ID>.sketches.v1` 画板键和旧版 `canvas.sketches.v1` 共享图层回退规则。贴纸位置按原始精度存储，批注清单沿用原生的坐标取整约定。

```sh
atlas-rs sticker add --workspace DIR --text "核对证据" --x -24.5 --y 180
atlas-rs marks --workspace DIR --canvas CANVAS_ID
atlas-rs board doctor --workspace DIR --board CANVAS_ID
```

- `POST /api/cards/batch-update` 接收 `{"updates":[{"id":"PLACEMENT_ID","layout_revision":1,"status":"待定","x":20,"y":80}]}`。每项至少提供 `status`、`x` 或 `y` 之一。`layout_revision` 可用于检测并发改动。结果中的 `batch_id` 可交给 `atlas-rs batch rollback --workspace DIR --batch BATCH_ID`。
- `POST /api/sketches/sticker` 接收 `text`、`x`、`y` 和可选的 `canvas_id`。`DELETE /api/sketches/sticker` 接收 `id` 和可选的 `canvas_id`。省略画板 ID 时使用图谱当前画板。HTTP 写入沿用同源校验，Tauri 分别使用 `atlas_batch_update_cards`、`atlas_add_sticker` 和 `atlas_delete_sticker`。

### 搜索与语义连线

在顶部打开「搜索」，或按 `⌘K` / `Ctrl+K`。面板可以切换画板和已启用的插件工作台，也可定位卡片、大区、评审批注与手绘文字贴纸。用上下方向键选择，Enter 打开，Esc 关闭。新建便利贴、从模板新建画板、巡演、历史和噗噗也可从面板进入。

第 21–22 波新增六个面板快捷命令：「切换明暗外观」「打开评审与健康」「适应全图」「复制画板大纲」「复制评审摘要」「复制行动纪要」。大纲和评审摘要取自当前画板，行动纪要汇总整个工作区，三者均可复制为 Markdown。

第 23–27 波让 MCP 与 CLI 提供一致的 Markdown 报告。查看工作区摘要时，可向 `get_workspace_info` 传入 `format: "markdown"`，或运行 `atlas-rs info --format markdown --workspace DIR`。Studio 的深色界面统一采用暖夜深色（Warm Obsidian）。Android 上的弹窗、抽屉和快速收集按钮会避开系统手势区域。

第 28–30 波更新了阅读和画板筛选体验。

- 卡片阅读器按中英文显示字词数和预计阅读时间，滚动长文时以 2px 细线显示进度。桌面端按 `F` 可切换专注模式，正文版心最宽为 72ch。
- 离线 HTML 中，卡片有至少三个一至三级标题时会显示目录跳转栏，打印时自动隐藏。画板大纲支持按区域折叠，也可全部折叠或展开。
- 当前画板有自定义标签时，筛选栏会按使用卡片数列出标签。点标签可与区域、状态和待审阅条件叠加，再点一次取消该标签。「清除筛选」重置全部条件。在阅读器中点标签会关闭阅读器，回到画板并高亮匹配卡片。

第 31–32 波补充了速记、筛选和阅读操作。

- 速记时可输入自定义标签，也可从当前画板最常用的八个标签中选取。卡片和标签一起保存，一次撤销即可全部撤回。
- 在画板大纲中点大区旁的「聚光灯筛选此大区」，即可回到画布查看该区域的匹配卡片数。点「清除筛选」恢复全图。
- 卡片阅读器在编辑 Markdown 时实时显示字词数和预计阅读时间。按 `Mod+Enter` 保存，取消编辑会返回已保存的正文。离线 HTML 分享中的卡片也显示字词数和预计阅读时间。

第 33–34 波将卡片定位和标签清单带到更多入口。

- 在 Studio 或离线 HTML 分享的卡片阅读器中，点「定位到画板」或按 `G`，即可关闭阅读器并将当前卡片居中。
- 在命令面板输入标签名（可带 `#`），即可看到匹配的自定义标签和卡片数。选中标签可在画板上高亮匹配卡片。画板有状态或自定义标签时，「复制画板标签清单」可复制 Markdown 摘要。
- CLI 的 `atlas-rs tags --workspace DIR --format json|markdown` 和 MCP 的 `list_board_tags` 提供同一份只读清单。两者均支持 JSON 和 Markdown。

第 35 波在「评审与体检」中加入「画板概览」，显示卡片数、大区数、字词数和预计阅读时间。点选生命周期状态即可在画板上高亮匹配卡片。卡片的连线总数达到四条且两个方向都有连线时，可按「全部」「引用」「被引用」筛选。

第 36 波支持在「历史记录」中按「全部」「新增」「修改」「移除」筛选。展开含两种及以上变更类型的记录即可使用筛选。「复制变更摘要」始终复制整批变更。在卡片阅读器中按 `E` 可编辑当前卡片的 Markdown 正文。

第 37–38 波中，Studio 画布和离线 HTML 分享都可按 `1` 恢复实际大小（100%），按 `+`、`=` 放大，按 `-` 缩小。Studio 命令面板也可选择「实际大小 100%」。

第 39–40 波中，Studio 卡片阅读器和离线 HTML 分享的阅读器都可点「复制代码」复制整个 Markdown 围栏代码块，保留缩进与空行。普通 HTTP 下会使用文本框回退复制，打印时隐藏复制栏。多画板工作区可在命令面板输入画板名称切换画板。图片灯箱中按 `0` 适应窗口，按 `1` 查看原图大小（100%），按 `+` 或 `=` 放大，按 `-` 缩小。

第 41–42 波中，导出菜单和命令面板均可一键复制完整画板 Markdown 或会议行动简报。按 `⌘K` 或 `Ctrl+K`，再按 `Enter` 即可复制完整 Markdown。普通 HTTP 下若自动复制失败，文本会保持选中，方便手动复制。

第 43–44 波中，画板聚焦和离线 HTML 分享在筛选有结果时显示「居中匹配」，将匹配卡片居中，缩放最高为 100%。在「历史记录」中，点击仍在当前画板上的新增或修改卡片、大区，即可定位。至少两站的区域巡演可按 `Space` 或使用巡演控制条上的「自动演示」「暂停演示」，每 5 秒前进一站，到末站时暂停。

第 45–46 波中，命令面板在搜索框为空时显示「最近打开」，列出当前画板最近打开且仍存在的最多 5 张卡片。在 Studio 和离线 HTML 分享的卡片阅读器中按 `T` 回到顶部。在 Studio 卡片阅读器中按 `C` 复制当前卡片的 Markdown。

第 47–48 波中，Studio 卡片阅读器可用 `A−`、`A+` 调节三档正文字号，设置保存在本机。离线 HTML 分享中按 `?` 查看快捷键，按 `R` 清除状态筛选和搜索。在画板大纲中，点「复制分区 Markdown」可按大纲顺序复制该分区直属卡片的标题、标签和正文。

第 49–50 波中，在画板大纲按 `←` 收起区域、`→` 展开区域。卡片阅读器中的「复制关联清单」按「指向」和「被引用」分组复制 Wiki 链接 Markdown。在 Studio 画布和离线 HTML 分享中，按 `F` 居中匹配卡片（最高 100%），按 `R` 清除当前筛选。

点击 Studio 或离线 HTML 分享的缩放百分比，可在 100% 和全图之间切换。当前画板有待解决的批注时，可在「评审与体检」中选择「复制待解决清单」，将它们复制为 Markdown 待办清单。

第 51–52 波中，Studio 卡片阅读器和离线 HTML 分享的目录会随滚动高亮当前章节。在 Studio 画布上按 `N` 新建速记卡片，按 `/` 打开命令面板。当前画板有体检发现时，可在「评审与体检 → 健康体检」选择「复制体检清单」，复制为 Markdown 待办清单。

第 53–54 波中，命令面板会向屏幕阅读器播报搜索状态，并在 `#标签` 结果旁显示当前画板匹配的卡片数。在「评审与体检」中按 `1`、`2`、`3` 切换「待拍板」「批注与贴纸」「健康体检」。有待拍板的卡片时，点「复制决策清单」可按状态复制为 Markdown。离线 HTML 分享的卡片阅读器也可用 `A−`、`A+` 调节三档字号，并在浏览器允许时保存设置。

在 Studio 卡片阅读器或离线 HTML 分享中，向下滚动至少 480 px 时会出现圆形「回到顶部」按钮。点击后平滑返回，开启「减少动态效果」时立即返回。打印时隐藏此按钮。

在「评审与体检」的「批注与贴纸」中，同时有待解决和已解决批注时，可按「全部」「待解决」「已解决」筛选。在画板大纲中，用 `↑`、`↓` 循环选择可见区域和卡片，按 `Enter` 跳转，按 `Mod+Enter` 从所选区域或其成员卡片开始区域导览。

在卡片阅读器中，点「上一张」或「下一张」、按 `[` 或 `]`，也可向右滑回上一张、向左滑到下一张。同一区域内按画板大纲顺序翻页；未分组卡片单独翻阅，只有一张时隐藏翻页栏。正文有至少三个一至三级标题时会显示「目录」，点标题即可跳到对应段落。

打开离线 HTML 分享文件中的卡片后，可用翻页按钮或 `[`、`]` 继续阅读符合当前筛选条件的卡片。

在卡片阅读器选择「复制 [[链接]]」即可复制安全格式的 WikiLink。若重名会让链接指向另一张卡片或区域，阅读器会改用卡片 ID。

点击「速记卡片」悬浮按钮，或按 `N` / `Mod+Shift+N`。速记和卡片编辑器中输入 `[[`，即可按标题补全当前画板的卡片或区域链接。`Mod` 在 Mac 上是 ⌘，在 Windows 上是 Ctrl。按 `?` 查看「快捷键与手势」。

速记时可点选一个初始状态，再点一次即可清除。本次会话会记住每块画板上次选择的区域。区域被移除后，下次速记会选中「自由画布」。

按 `Shift+Mod+O` 打开「画板大纲」，按区域或卡片标题筛选。有未解决批注时，可开启「有待审阅」，CLI 对应 `atlas-rs outline --workspace DIR --only-open-reviews`。在画布上开启「有待审阅」聚焦筛选，会淡化其余卡片，并显示匹配数和卡片总数。「复制大纲」将筛选结果复制为 Markdown。CLI 可用 `atlas-rs outline --workspace DIR --format json|markdown` 选择输出格式，默认为 JSON。

命令面板、画板大纲、语义连线搜索和离线 HTML 搜索结果都用暖黄铜色标出命中文字。

打开卡片后可查看出向连线和入向反链。选择连线中的卡片可跨画板定位。「添加连线」可以搜索另一张卡片，再选连线类型和填写说明。移除连线会留下一条可回滚的变更记录。

```sh
atlas-rs search --workspace DIR --query "索引 design" --limit 20
atlas-rs board link list --workspace DIR --card PLACEMENT_ID
atlas-rs board link add --workspace DIR --from PLACEMENT_ID --to OTHER_PLACEMENT_ID --kind supports --explanation "补充设计依据"
atlas-rs board link remove --workspace DIR --link RELATION_ID
atlas-rs batch rollback --workspace DIR --batch BATCH_ID
```

- `atlas-rs info --workspace DIR [--format json|markdown]` 默认输出 JSON。Markdown 汇总工作区的画布、卡片、区域、未解决批注和手绘文字标注，并按画布列出卡片数和区域数。
- `atlas-rs search --format json|markdown` 和 `atlas-rs marks --format json|markdown` 默认输出 JSON。选择 Markdown 可分别得到带摘录的命中列表，或带解决结论和手绘贴纸的批注清单。
- 检索支持中文子串和英文整词，多个词可分布在同一卡片的不同字段。默认最多 50 条，可指定 0–500 条。每个结果的 `highlights` 是 `snippet` 上按 Unicode 码点计数的半开区间。评审批注的 `target_id` 定位原卡片或大区，`item_id` 指定批注。
- 同一对内容允许不同类型的连线。无向连线交换两端仍视为同一条。有向连线按方向去重。重复建立或移除返回 `changed: false`，只有发生变更时才返回 `batch_id`。
- HTTP 使用 `GET /api/search?q=QUERY&limit=N`、`GET /api/links?card_id=PLACEMENT_ID`、`POST /api/links`（`from_id`、`to_id`、可选的 `kind` 和 `explanation`）以及 `DELETE /api/links`（JSON 对象中的 `id` 或查询参数 `id`）。写入使用已有同源校验。
- MCP 提供只读的 `search_workspace`（`query`、可选的 `limit`）、`list_card_links`（`card_id`）和写入工具 `connect_cards`。Tauri 使用同名命令和 `disconnect_card_link`。

### 评审与体检

```sh
atlas-rs board doctor --workspace DIR
atlas-rs board doctor --workspace DIR --board BOARD_ID --format markdown
```

体检默认读取当前画板，`--board` 也接受画布 ID。`--format json|markdown` 选择报告格式，默认为 JSON。MCP 的 `board_doctor` 和 `board_outline` 均接受 `format: "markdown"`。HTTP 使用 `GET /api/doctor?canvas=ID` 或 `?board=ID`，Tauri 使用 `board_doctor`，MCP 也可使用只读工具 `diagnose_board_health`。报告包含状态计数、待拍板卡片、未解决批注、文字贴纸和结构告警。核心与风险是可并存的标签，状态计数可以重叠。定稿更新生命周期状态并保留风险标签。失去目标的未解决批注出现在健康体检中。

顶部「评审与体检」提供「待拍板」「批注与贴纸」「健康体检」三个页签。「复制评审摘要」将待拍板事项、未解决批注、贴纸和体检结果复制为 Markdown。「复制行动纪要」可一键复制整个工作区的会议行动清单，与导出菜单生成的 Markdown 一致。条目可定位画板对象。评审支持直接定稿与解决批注。有关联插件的批注也可打开插件锚点。手机上抽屉从底部打开，定位后收起，双指捏合围绕触点中点缩放。

在画板上按 `Shift+Mod+R` 打开或收起「评审与体检」，按 `0` 让整块画板适应视口。

在卡片阅读器中，点按「待定」「已定稿」或「砍项」即可切换状态，再点已选标签即可清除。「风险」可与其中任一状态并存。可在「历史记录」撤销这次更改。卡片带有自定义标签时，阅读器会按原顺序在状态按钮下方显示标签。

### 便携图谱包

```sh
atlas-rs archive export --workspace DIR --output atlas.zip
atlas-rs archive export --workspace DIR --output atlas.latlas
atlas-rs archive import --archive atlas.latlas --output NEW_DIR
```

两种格式都从 SQLite 一致快照打包，包含已提交的 WAL 数据，排除 SQLite 临时文件。`.zip` 携带整个资产目录，包括旧版平铺附件。`.latlas` 按原生 1.0 清单打包数据库与已登记资产，并验证 SHA-256。导入先在临时目录检查路径、CRC、SQLite schema v1 与资产完整性，成功后发布到新目录。输出的父目录须已存在，导入保留工作区 ID。

### 模板与历史

```sh
atlas-rs board templates
atlas-rs board create --workspace DIR --title "Launch review" --template meeting-review --lang en --apply
atlas-rs board diff --workspace DIR --batch BATCH_ID
atlas-rs board diff --workspace DIR --since BATCH_ID --board BOARD_ID
```

内置系统设计、产品规格、会议评审、研究综述和创意原型五套模板。中英文模板共用稳定的 Markdown 锚点，状态标签沿用 macOS 的存储值。CLI 默认生成中文内容，省略 `--apply` 可预览。Web 和 Tauri 的「从模板新建画板」支持选择内容语言，创建后会切换到新画板并适应视口。

在「记录」中展开批次，点按「复制变更摘要」即可复制该批次的 Markdown 摘要。CLI 的 `atlas-rs board diff --format json|markdown` 可选择输出格式，默认 JSON。MCP 的 `board_diff` 接受 `format: "markdown"`。

「记录」可展开卡片、大区和连线的变更，也可定位仍在画板中的卡片。单批 Diff 支持查看已回滚批次当时的变化。范围 Diff 默认查询当前画板，可以传 `--board` 指定画板。范围内已经相抵的原批次与回滚记录会一并略过。早于或等于起点的变更在范围内被回滚时，仍会显示该回滚的影响。

历史路由包括 `GET /api/batches?limit=50`、`GET /api/diff?batch=ID`、`GET /api/diff?since=ID&board=BOARD_ID` 和 `POST /api/batches/rollback`。模板路由包括 `GET /api/templates` 和 `POST /api/boards/create`。回滚沿用浏览器同源校验和 SQLite 事务冲突检查。旧版地图操作和整理批次可查看 Diff。Studio 的回滚入口适用于支持反向执行的画板日志操作，后来有关联修改或依赖时会保留现状。

### MCP

Claude Desktop 可在「设置 → 开发者 → 编辑配置」添加以下本地 stdio 配置，保存后重启。Cursor 可把同一配置加入 `~/.cursor/mcp.json` 或项目的 `.cursor/mcp.json`。将路径替换为本机 CLI 可执行文件和图谱目录，Windows 使用 `atlas.exe`。

```json
{
  "mcpServers": {
    "living-atlas": {
      "command": "/absolute/path/to/atlas-rs",
      "args": ["mcp", "--workspace", "/absolute/path/to/workspace"]
    }
  }
}
```

Codex CLI 可直接注册同一个命令。

```sh
codex mcp add living-atlas -- /absolute/path/to/atlas-rs mcp --workspace "/absolute/path/to/workspace"
codex mcp list
```

三种客户端的配置路径、Windows JSON 示例及工具参数见[英文 MCP 接入指南](README.en.md#connect-an-mcp-client)。

| 只读工具 | 查询与输出 |
| --- | --- |
| `get_workspace_info` | 默认返回 JSON，包含工作区元数据、画布与画板索引及批注统计。传入 `format: "markdown"` 可得到与 `atlas-rs info --format markdown` 相同的摘要。 |
| `search_workspace` | 按 `query` 搜索卡片、区域、未解决批注和文字贴纸，可用 `limit` 限制条数。默认返回 JSON；传入 `format: "markdown"` 可得到与 `atlas-rs search --format markdown` 相同的排序结果。 |
| `list_review_marks` | 列出批注与手绘标注，支持 `canvas_id`、`board_id` 和 `unresolved`。默认返回 JSON；传入 `format: "markdown"` 可得到与 `atlas-rs marks --format markdown` 相同的清单。 |

服务器使用 UTF-8 JSON-RPC 2.0，默认按行传输，也会用 Content-Length 帧回复以该格式发来的请求。`get_workspace_info` 的 `canvases` 与 `board_index` 分别提供画布标识和可同步画板标识。工具在 `tools/list` 提供参数 Schema，结构化结果在 MCP 文本内容中沿用原生 `protocol_version`、`request_id` 与 `result` 或 `error` 信封。MCP 建板和同步默认应用变更，传入 `apply: false` 可预览。只读工具 `export_markdown` 默认返回整个工作区的 Markdown 原文，传入 `action_items_only: true` 即返回行动纪要。单画布工具 `export_board` 支持 `markdown`、`action-brief` 和 `html`，省略 `output` 时将内容随工具结果返回。

### 噗噗 AI

打开「噗噗 AI → 模型设置」，填写 OpenAI-compatible Base URL（例如 `https://api.openai.com/v1`）、API Key 和模型。客户端把当前问题、近期对话和限定长度的画板大纲发送到模型服务的 `/chat/completions`。大纲含画板、分组、卡片标题和状态标签。服务需允许当前浏览器或 WebView 来源的 CORS 请求，包括 `Content-Type` 和 `Authorization` 请求头。HTTPS 服务适用于 Web 和 Tauri，HTTP 本机地址供允许环回连接的运行环境使用。

模型设置保存在当前客户端的 `localStorage`，聊天记录写入图谱的 SQLite 文件。会话索引使用 `view.pupu.threads.v1.<canvasId>`，正文使用该键加上会话 UUID 的后缀。每张画板保留最近的 30 个会话。macOS 可从同一图谱打开记录，断网时也可查看历史。

内核使用 `view.board.review.*`、`view.pupu.threads.v1.*`、`canvas.<id>.sketches.v1` 和旧版 `canvas.sketches.v1`。标签写回保留 reader state 中的其他字段，标签与批注同时进入 macOS 能读的变更历史。图片支持原生 `assets/<前两位>/<sha256>` 和平铺文件。文字贴纸的世界坐标来自原始记录，宽高使用跨平台字体估算，靠近边界时关联结果可能与 AppKit 略有差异。

### 插件

从图谱下的 `plugins/<id>/manifest.json` 或默认 `~/.living-atlas/plugins` 加载，也可用 `serve --plugin-dir DIR` 指定目录。原生客户端可在「插件」安装 ZIP。内置会议计时器从左侧打开。启用且声明 `widget.sidebar.supported: true` 的插件也出现在左侧。`keepAlive: true` 会在返回画板时保留该插件的状态。Web 插件沿用 manifest v1/v2 和 `atlas-widget-v1` 的 `send` / `onMessage`，并提供 `ready`、`init`、`save`、`createMark`、`resolveMark`、`focusTarget` 和 `hostTheme`。工作台支持关联同一工程文件的卡片定位、批注和缩略图更新。

CLI 可体检当前插件目录并安装本地包。安装写入图谱的插件目录。`--sha256` 校验 ZIP 文件字节。

```sh
atlas-rs widget doctor --workspace DIR
atlas-rs widget install --workspace DIR --source ./widget
atlas-rs widget install --workspace DIR --source ./widget.zip --sha256 SHA256_HEX
```

可移植插件需要本地 `widget.entry` 及静态资源。文件回写要求 `allowFileBridge: true`，且绑定到图谱目录内的文件。优先在卡片的 `file:` 字段使用相对路径，原有 macOS 绝对路径迁移后需要重新绑定。macOS 命令插件和外部开发服务器不属于此壳的插件运行方式。

## Windows x64

使用 **x64 Native Tools Command Prompt for VS 2022** 启动 PowerShell。在安装了 MSVC C++ 工具、Windows SDK、WebView2、Node 和 Rust MSVC 工具链的机器上运行。将 SQLite 官方 amalgamation 解压到本地，使用 SQLite 3.38 或以后版本。打包 MSI 还需要系统启用 VBScript。相关要求见 [Tauri Windows 安装包](https://v2.tauri.app/distribute/windows-installer/) 和 [SQLite amalgamation](https://www.sqlite.org/amalgamation.html)。

```powershell
rustup target add x86_64-pc-windows-msvc
cargo install tauri-cli --version 2.11.4 --locked
.\scripts\build-windows.ps1 -SqliteSource C:\deps\sqlite\sqlite3.c
```

- CLI 输出在 `native/windows-x64/atlas.exe`。加 `-CliOnly` 可仅运行离线测试和 CLI 构建。
- `.msi` 和 `-setup.exe` 输出在 `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/`。
- 在客户端「设置」输入图谱文件夹的绝对路径后打开。CLI 用法与 `atlas-rs` 一致。
- 脚本将 SQLite 静态链接到产物。如需用 SQLite DLL，令 `ATLAS_SQLITE_LIB_DIR` 指向匹配目标架构的 `sqlite3.lib` 导入库，设置 `ATLAS_SQLITE_LINK_KIND=dylib`，并把配套的 `sqlite3.dll` 放到运行时可搜索的位置。SQLite 需包含 JSON、FTS5 和 RTREE。

## Android

需要 Android Studio、SDK Platform、Build Tools、NDK、用于该 Gradle 模板的 JDK，以及 Rust Android 目标。以下示例在 macOS 上运行。初始化和首次打包需要缓存或下载 Tauri、Cargo 和 Gradle 依赖。环境安装见 [Tauri 平台先决条件](https://v2.tauri.app/start/prerequisites/#android) 和 [Tauri CLI](https://v2.tauri.app/reference/cli/)。

```sh
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
export ANDROID_HOME="$HOME/Library/Android/sdk"
export NDK_HOME="$ANDROID_HOME/ndk/<installed-version>"
rustup target add aarch64-linux-android x86_64-linux-android
cargo install tauri-cli --version 2.11.4 --locked
./scripts/build-android.sh /path/to/sqlite3.c aarch64 --debug
find src-tauri/gen/android/app/build/outputs/apk -name '*.apk'
adb install -r /path/to/app-debug.apk
```

Android 实机的 Release APK 面向 `arm64-v8a`。配置签名后，用上例的 `aarch64` 目标构建并省去 `--debug`。x64 模拟器使用 `x86_64`。脚本在首次构建时运行 `cargo tauri android init`，装入 Kotlin 文件选择器桥接，并针对所选 ABI 编译 SQLite。[Tauri Android 签名指南](https://v2.tauri.app/distribute/sign/android/)

要与 Mac 继续编辑同一图谱，在原生应用的「设置 → GitHub 云同步」中选择相同的仓库和分支。两端都有修改时，冲突摘要会并排列出本机与云端的画板数量和各自独有的标题，供你选择推送本机版本、采用云端版本或保留两份。

在「设置」用系统文件选择器导入 macOS 导出的 `.latlas` 或包含 `workspace.sqlite` 与 `assets/` 的 ZIP。Android 在应用私有目录打开解包后的 SQLite。用「导出图谱」把修改后的目录保存为 ZIP，解压后可在桌面继续使用。这个流程适用于手动往返。若需在 Android 浏览器操作桌面当前打开的同一份数据库，可使用 CLI 局域网预览。

## CI 构建模板

[Windows 和 Android CI](docs/ci-windows-android.yml) 是手动触发的 GitHub Actions 参考模板。Windows x64 作业调用已有构建脚本并上传 `atlas.exe`、NSIS 和 MSI。Android 作业配置 Android API 36 和 NDK，构建 `aarch64-linux-android` debug APK 并上传 APK。首次构建外壳需要依赖下载或预热缓存。模板遵循 [Tauri 平台先决条件](https://v2.tauri.app/start/prerequisites/) 和 [GitHub 构建说明](https://v2.tauri.app/distribute/pipelines/github/)。

## 验证

```sh
bash scripts/verify-all.sh
```

脚本依次检查 Rust 格式和 Clippy、工作区离线测试、Web 资源打包、Tauri 离线测试、Node 测试与个人项目名。运行前准备 Rust、Node.js、ripgrep、系统 SQLite 以及当前平台的 Tauri 构建环境。Tauri 依赖缓存需预先可用，脚本按现有锁文件离线运行。

核心测试使用真实 SQLite，覆盖多画板、分组、卡片、草稿、长表格、语义连线、手绘贴纸、资产、噗噗会话、标签互斥、批注、插件文件回写、缩略图和 CLI JSON。HTTP 测试直接通过请求解析器读取实际图谱。Tauri 测试用 SQLite 快照和 ZIP 往返验证目录传输。Phase 2 验证覆盖卡片移动和创建的事务回滚、会话逐出、行动清单过滤、巡演路线边界与插件主题消息。Phase 3 增加 Markdown 建板到批次回滚、原生 `atlas-widget`、Store/Deflate ZIP 安装、SHA-256、路径边界、离线 HTML 和插件工作台的自动化验证。Phase 4 增加两种 stdio 帧的 MCP 子进程测试、原生日志样本、同源回滚、十套语言与模板组合的布局测试，以及 Web 抽屉和模板弹窗交互测试。Phase 5 验证 CLI、MCP 和 HTTP 的体检报告一致，体检前后 SQLite 字节一致，并覆盖 WAL 快照、图片归档、路径穿越拒绝、手机捏合与评审操作。Phase 6 验证跨画板双语检索的排序和 SQLite 字节一致性、连线去重与批次回滚、HTTP 同源保护，以及命令面板和卡片连线侧栏。Phase 7 增加小地图坐标换算与拖拽、多卡状态和布局批量回滚、原生贴纸存储与读取、HTTP 同源写入和 Web 贴纸交互的验证。Phase 8 验证 QR 矩阵与输出、扫码弹窗和复制交互，并通过 TCP 回环请求检查 HTTP 路由及跨源拒绝前后的 SQLite 状态。禁止绑定端口的沙箱会明确打印跳过原因。可在宿主机运行 `ATLAS_REQUIRE_LIVE_HTTP=1 cargo test --locked --offline -p atlas-server --test live_http -- --nocapture`，令绑定失败视为测试失败。已有 TypeScript 编译器时，可运行 `tsc -p web/tsconfig.json` 验证逻辑和数据契约。

2026-12-02 在 macOS 跑通了离线测试、Clippy、格式检查和 Web 资源打包。另用原生 Swift `AtlasStore` 打开 Rust 建板及同步后的 SQLite，读到两个大区、五张卡片、表格、状态标签及会议计时器绑定，原生布局检查返回零条警告。

### 界面词表

画板供桌面和手机上的图谱使用者查阅、编辑和评审。界面帮助用户识别当前画板、记录评审、导出画板或行动清单。对象统一称「画板」「便利贴」「会话」「插件」，菜单用「离线 HTML」表示下载格式。失败提示给出可采取的下一步，模型设置说明发送范围。标签保留原始值，英文界面翻译显示名称。

使用记录的用户要能看出改了什么、定位到哪里、回滚会影响哪些内容。模板弹窗在提交之前显示模板、画板名称和内容语言。界面沿用「记录」「卡片」「大区」「回滚」这组称呼。风险说明使用短句，确认按钮直接写「回滚这次变更」。

评审抽屉回答「哪些卡片需要定稿」「哪些批注待解决」「哪里有结构问题」。页签使用任务名，操作用「定稿」「解决批注」「打开插件锚点」。空态和错误用一句话说明当前结果。

桌面用户通常已会用相机扫码，会在需要把当前图谱转到手机时打开弹窗。弹窗保留二维码、同 Wi-Fi 提示和局域网链接。开启 Tauri 分享前说明读写范围，复制后在链接下反馈结果。词表统一用「手机扫码查看」「局域网链接」「复制链接」「停止分享」。
