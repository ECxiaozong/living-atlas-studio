# Living Atlas · 更新记录 / Changelog

## v0.30.0

| 功能 | 简体中文 | English |
| --- | --- | --- |
| 媒体 / Media | 视频、音频、网页及本地 HTML 卡片可在媒体剧场展开。`kind: file` 支持内置全窗口 PDF 阅读。原图灯箱可播放 GIF、APNG、动态 WebP，并支持触控板双指平移。 | Open video, audio, web pages, and local HTML in Media Theater. Read PDF file cards (`kind: file`) in the full-window PDF theater. The full-resolution lightbox supports animated GIF, APNG, and WebP with two-finger trackpad panning. |
| 字体 / Type | 内置霞鹜文楷与 Excalifont，搭配中文和手绘拉丁字母、数字，许可证均为 SIL OFL-1.1。 | Bundled LXGW WenKai Lite and Excalifont pair Chinese text with hand-drawn Latin letters and digits under SIL OFL-1.1. |
| 导航 / Navigation | 输入 `[[` 补全区域或卡片。通过 `[[WikiLinks]]` 或 `#atlas:` 胶囊跳转，用 ⌘[ 逐步返回。点击 ▶ 或按 ⇧⌘P 开始区域巡览演示。 | Type `[[` for live region and card suggestions. Follow `[[WikiLinks]]` and `#atlas:` jump capsules, then press ⌘[ to step back. Start Region Tour Slides with ▶ or ⇧⌘P. |
| 数位笔 / Stylus | 支持真实压感笔迹、笔尾自动擦除与笔尖悬停预览。 | Native macOS tablet input supports pressure ribbons, automatic tail erasing, and hover nib previews. |
| 同步 / Sync | 首款官方插件 `atlas-github-sync` 使用钥匙串保存 PAT，以原子提交发布 gzip 快照、去重附件和可读的 `boards/*.md`。三方比较检测冲突，拉取前保存 `.latlas` 备份。支持顶栏同步、⌘K 立即同步和后台自动同步。 | The first official plugin, `atlas-github-sync`, keeps its PAT in Keychain and atomically publishes gzip snapshots, deduplicated assets, and readable `boards/*.md`. Three-way conflict checks and pre-pull `.latlas` backups protect local edits. Sync from the top bar, from ⌘K, or automatically in the background. |
| Android | 跨平台配套客户端提供 v0.30.0 `arm64-v8a` APK，与 Mac 兼容 GitHub 云同步。 | The cross-platform companion ships an Android v0.30.0 `arm64-v8a` APK with Mac-compatible GitHub Cloud Sync. |
