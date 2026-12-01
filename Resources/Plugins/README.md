# Living Atlas 扩展与插件开发指南

Living Atlas 提供三种零侵入扩展方式：
1. **标准 MCP Server（`atlas mcp`）** — 供外部 Coding Agent / IDE 直连画板；
2. **本地命令插件（`~/.living-atlas/plugins/`）** — 自动出现在 `⌘K` 命令面板；
3. **交互式画板插件（Widget Plugin v1 / `atlas-widget-v1`）** — 在画板卡片上以「高清静态预览图 + 点击懒加载 WKWebView 交互舞台」运行任意本地 Web 微应用，并支持双向文件回写与自动刷新画板缩略图。

---

## 1. 标准 MCP Server（给 Claude Desktop / Cursor / Windsurf）

安装 `atlas` 后，在客户端 MCP 配置文件中加入：

```json
{
  "mcpServers": {
    "living-atlas": {
      "command": "/Users/你的用户名/.local/bin/atlas",
      "args": ["mcp"]
    }
  }
}
```

也可直接在 **Living Atlas → 设置（`⌘,`）→ 外部 Agent 与 CLI** 一键复制完整 JSON。

可用工具包含：`list_workspaces`、`list_canvases`、`create_canvas`、`list_boards`、`create_board`、`sync_board`、`layout_board`、`move_board_region`、`snapshot_canvas`、`export_board`（支持 `atlas` / `pdf` / `html` / `markdown`）、`list_review_marks`、`resolve_review_mark`。

---

## 2. 本地插件目录与 Manifest v2

所有本地插件统一放在 `~/.living-atlas/plugins/<plugin-id>/`（**支持符号链接**，开发期可直接 `ln -s /path/to/your-plugin ~/.living-atlas/plugins/<plugin-id>`）。

每个插件根目录包含一份 `manifest.json`（向后兼容旧版纯命令插件，支持仅命令、仅交互 Widget、或两者兼具）：

```json
{
  "schemaVersion": 2,
  "id": "my-interactive-widget",
  "name": "我的交互插件",
  "version": "1.0.0",
  "description": "一句话说明插件用途",
  "icon": "gamecontroller",
  "command": "run.py",
  "args": [],
  "keywords": "custom 插件",
  "timeoutSeconds": 15,
  "widget": {
    "entry": "web/index.html",
    "actionLabel": "试玩 / 编辑",
    "devUrl": "http://127.0.0.1:8130",
    "allowFileBridge": true,
    "defaultWidth": 1040,
    "defaultHeight": 720,
    "inline": {
      "supported": true,
      "actionLabel": "直接试玩",
      "minWidth": 360,
      "minHeight": 220
    }
  }
}
```

- **安全边界**：`command` 与 `widget.entry` 解析后必须严格位于该插件解析后的根目录之内；`devUrl` 仅允许 `http://127.0.0.1` 或 `http://localhost`。
- 可在 **设置 → 插件 → 插件商店** 一键安装官方零依赖示例命令插件与示例交互插件（`sample-grid-widget`）。

---

## 3. 交互式画板插件（`atlas-widget-v1`）

### 3.1 在画板卡片中声明

任何普通卡片正文（或通过 `atlas board create / sync` 从 Markdown 导入）只需包含一张可选的静态预览图 + 一个 ```` ```atlas-widget ```` 键值块：

````markdown
![首关悬崖预览](assets/room_02_cliff.png)

```atlas-widget
plugin: example-level-editor
action: 试跳这个房间
file: /Users/you/project/level.scene.json
room: room_02_cliff
mode: play
```
````

- 画布平时**仅渲染静态预览图 + 底部暖纸插件动作条**（零常驻 WebView 内存占用，PDF / PNG / HTML / Markdown 导出天然无损，原始代码块自动隐藏）；
- 同事未安装该插件时，自动优雅降级为静态预览图 + 只读提示；
- 保留键：`plugin`、`action`、`title`、`file`、`dev_url`；其余任意键值（如 `room`、`mode`）自动收入 `params` 透传给插件。

### 3.2 内置沙箱托管 `atlas-plugin://<plugin-id>/`

Living Atlas 通过自定义 `WKURLSchemeHandler` 直接托管插件目录内的静态文件（无需手动启动 `http.server`）：
- 严格校验相对路径防穿越，返回 `Cache-Control: no-store`（修改代码后点「重新加载」立即可见）；
- 完整返回标准 MIME Type：`.html`、`.js`/`.mjs`（`application/javascript; charset=utf-8`，原生支持 ES Modules）、`.css`、`.json`、`.png`/`.jpg`/`.webp`/`.svg`、`.woff2`/`.ttf`、`.wasm`、`.mp3`/`.wav`/`.ogg`；
- 如插件配置了 `devUrl`，舞台顶栏支持一键切换到本地开发端口热重载。

### 侧边栏工作台

在版本 1 或 2 的 manifest 的 `widget` 对象中加入 `sidebar` 字段，例如：

```json
{
  "entry": "index.html",
  "sidebar": { "supported": true, "label": "场景编辑", "icon": "square.grid.2x2", "defaultMode": "edit", "keepAlive": true }
}
```

`label`、`icon` 默认使用插件名称与图标，`defaultMode` 可选 `edit`（默认）或 `play`。首次打开时加载网页。默认在切换视图后保留编辑状态，`keepAlive: false` 使网页在离开时关闭。切换图谱、停用或卸载插件会结束会话。

`atlas widget open --plugin <id> --presentation workspace` 优先绑定当前画板的工程。用 `--card <query> --presentation workspace` 打开指定卡片。MCP 的 `open_widget` 支持相同的 `plugin`、`card`、`presentation` 参数。工作台通过 `init.presentation === "workspace"` 识别宿主位置，无卡片时收到空 `cardId`、默认模式和空批注列表。文件内容仍需要 `allowFileBridge`。绑定同一工程文件的卡片共享批注及缩略图更新，带坐标的批注通过 `focusTarget.match` 定位。已打开的网页可处理 `contextChanged`（`cardId`、`params`、`marks`、`hostTheme`），在返回时更新侧栏数据并保留本地编辑状态。切换到另一份绑定文件时，同一网页会收到包含新工程内容的 `init`，随后处理定位消息。

### 3.3 双向协议（`atlas-widget-v1`）

Living Atlas 在文档启动前（`atDocumentStart`）自动注入 `window.LivingAtlasWidget`：

- `window.LivingAtlasWidget.send(payload)`：插件向 Host 发消息；
- `window.LivingAtlasWidget.onMessage(fn)`：注册回调（Host 派发消息时也会同步触发 `window.postMessage(payload, '*')`，双通道兼容）。

#### 1) 握手与初始化（防竞态）
插件初始化完成后主动发送 `ready`：
```js
window.LivingAtlasWidget.send({ protocol: 'atlas-widget-v1', type: 'ready' });
```
Host 收到后立即回发 `init`：
```json
{
  "protocol": "atlas-widget-v1",
  "type": "init",
  "pluginId": "example-level-editor",
  "cardId": "...",
  "presentation": "sheet",
  "params": { "room": "room_02_cliff", "mode": "play" },
  "file": { "path": "/abs/path/to/file.json", "content": "<原文件 UTF-8 字符串>" },
  "theme": "light",
  "hostTheme": {
    "appearance": "light",
    "canvasBg": "#F7F3E8",
    "surfaceBg": "#FAF6ED",
    "ink": "#252C31",
    "accent": "#2A4C5D",
    "brass": "#B5966A",
    "fontFamily": "..."
  },
  "marks": [{ "id": "...", "kind": "risk", "text": "跳跃距离偏极限", "resolved": false }]
}
```

#### 2) 保存回写、多卡缩略图同步、消除批注与跨卡高亮
插件保存时发送 `save`：
```js
window.LivingAtlasWidget.send({
  protocol: 'atlas-widget-v1',
  type: 'save',
  content: JSON.stringify(project, null, 2), // 字符串或 JSON 对象；仅在 allowFileBridge=true 且卡片绑定 file 时原子回写
  thumbnailDataUrl: 'data:image/png;base64,...', // 可选：自动更新当前卡片静态预览图
  thumbnailsByKey: { room_01_mouth: 'data:image/png;base64,...', world: 'data:image/png;base64,...' }, // 可选（兼容别名 thumbnailsByRoom）：单事务批量刷新绑定同一 file 的多张卡片缩略图
  params: { room: 'room_02_cliff', mode: 'edit' } // 可选：无损更新卡片 atlas-widget 块参数
});
```
Host 落盘并刷新画布后回发 `{ protocol: 'atlas-widget-v1', type: 'saved', ok: true }`。

- **消除画板批注红点**：`window.LivingAtlasWidget.send({ protocol: 'atlas-widget-v1', type: 'resolveMark', markId, resolution: '已加宽平台' })` → Host 同步标记解决并回发 `{ type: 'markResolved', markId, ok: true }`。
- **跨卡脉冲高亮**：`window.LivingAtlasWidget.send({ protocol: 'atlas-widget-v1', type: 'focusTarget', match: { room: 'room_02_cliff' } })`（兼容别名 `{ type: 'roomChanged', room: 'room_02_cliff' }`）。
- **CLI / MCP 现场呼起**：`atlas widget open --card <id-or-room-or-title> [--mode play|edit]`（MCP 工具：`open_widget`），可直接平滑定位到对应卡片并打开交互舞台。

#### 3) 轻提示
```js
window.LivingAtlasWidget.send({ protocol: 'atlas-widget-v1', type: 'notify', message: '关卡校验通过' });
```

---

## 4. 打包分发与上架插件市场（`plugins-registry.json`）

1. 在插件目录内运行以下命令。ZIP 根目录应包含 `manifest.json`，也支持在 ZIP 顶层包一层发布目录。将 HTML、JS、CSS、字体和其他所需文件放进包内。归档只接受普通文件与目录，复制实际资源后再打包。
2. 用单独的测试目录离线安装。成功时 CLI 返回插件 ID、版本和体检结果。把 ZIP 上传到支持 HTTPS 的静态站点或 Release 附件，将实际下载地址和摘要填入清单。
3. 用户在「设置 → 插件 → 插件商店 → 社区清单地址」保存清单的 HTTPS 地址，即可发现并安装插件。也可在「已安装 → 安装插件」直接选择 ZIP 或粘贴下载链接。

```sh
zip -r ../meeting-timer.zip manifest.json index.html assets/
atlas widget install ../meeting-timer.zip --plugins-dir "$(mktemp -d)"
shasum -a 256 ../meeting-timer.zip
```

公开清单示例（将示例地址替换为实际地址，并添加 `sha256` 字段，其值为上一步生成的 64 位十六进制摘要）：

```json
{
  "schemaVersion": 1,
  "updatedAt": "2026-12-02",
  "plugins": [{
    "id": "meeting-timer",
    "name": "议题计时器",
    "version": "1.0.0",
    "author": "示例作者",
    "summary": "在议题卡片上倒计时并记录评分。",
    "icon": "timer",
    "tags": ["会议", "评审"],
    "downloadUrl": "https://example.org/releases/meeting-timer.zip",
    "homepage": "https://example.org/plugins/meeting-timer",
    "capabilities": ["inline", "sheet", "workspace"]
  }]
}
```

清单中的 `id`、`version` 必须与包内 manifest 一致。升级时发布新的版本号，更新下载地址、摘要和 `updatedAt`。能力标签可用 `inline`（原位）、`sheet`（独立窗口）、`workspace`（工作台）和 `command`（命令）。`homepage`、`sha256` 可省略。单包上限为 50 MiB，展开后最多 200 MiB、8192 项，清单最多 1 MiB。内置精选可离线安装。

内置会议评审计时器可从左栏直接计时和打分。要把结论记到某张卡片，在「已安装」复制计时器片段，粘贴到该卡片，然后从卡片或绑定该卡片的工作台点击「记到画板」。

## 5. 本地命令插件环境变量（`⌘K`）

命令插件执行时，Living Atlas 自动注入：
- `LIVING_ATLAS_WORKSPACE_ID`：当前图谱 ID
- `LIVING_ATLAS_WORKSPACE_DIR`：当前图谱本地路径
- `LIVING_ATLAS_CANVAS_ID`：当前画板 ID
- `LIVING_ATLAS_SELECTED_CARDS`：当前选中卡片 ID（逗号分隔）
- `LIVING_ATLAS_ATLAS_CLI`：可直接调用的 `atlas` CLI 路径

向 `stdout` 输出 `{"message": "提示文案"}`（或普通文本）即可在画布底部展示轻提示。
