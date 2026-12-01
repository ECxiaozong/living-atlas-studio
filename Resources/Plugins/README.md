# Living Atlas 扩展与插件开发指南

Living Atlas 提供两种零侵入扩展方式：**标准 MCP Server（`atlas mcp`）** 与 **本地命令插件（`~/.living-atlas/plugins/`）**。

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

## 2. 本地命令插件（自动出现在 `⌘K` 命令面板）

在 `~/.living-atlas/plugins/<你的插件目录>/` 下放入 `manifest.json` 和可执行脚本（Python / Shell / Node / 编译二进制均可）：

```json
{
  "id": "my-custom-tool",
  "name": "我的自定义画板插件",
  "description": "一句话说明插件用途",
  "command": "run.py",
  "args": [],
  "icon": "puzzlepiece.extension",
  "keywords": "custom 插件",
  "timeoutSeconds": 15
}
```

### 运行时自动注入的环境变量
- `LIVING_ATLAS_WORKSPACE_ID`：当前图谱 ID
- `LIVING_ATLAS_WORKSPACE_DIR`：当前图谱本地路径
- `LIVING_ATLAS_CANVAS_ID`：当前画板 ID
- `LIVING_ATLAS_SELECTED_CARDS`：当前选中卡片 ID（逗号分隔）
- `LIVING_ATLAS_ATLAS_CLI`：可直接调用的 `atlas` CLI 路径

### 返回结果
插件向 `stdout` 输出 `{"message": "提示文案"}`（或普通文本），Living Atlas 会在画布底部以轻提示展示结果；插件脚本可直接调用 `$LIVING_ATLAS_ATLAS_CLI` 对画板执行读写、排版、快照与导出。
