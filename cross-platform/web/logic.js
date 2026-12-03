// @ts-check

/** @typedef {import('./contracts.js').Tag} Tag */
/** @typedef {import('./contracts.js').ReviewTarget} ReviewTarget */
/** @typedef {import('./contracts.js').ReviewMark} ReviewMark */
/** @typedef {import('./contracts.js').SketchAnnotation} SketchAnnotation */
/** @typedef {import('./contracts.js').CameraPose} CameraPose */
export const lifecycle = Object.freeze({
  待定: 'pending', 未定稿: 'pending', 待确认: 'pending',
  已定稿: 'final', 已确认: 'final', 砍项: 'cut',
});
export const statuses = [
  { name: '待定', color: 'ochre' }, { name: '已定稿', color: 'sage' }, { name: '砍项', color: 'plum' },
];
export const filters = ['all', 'pending', 'risk', 'final', 'core', 'cut', 'annotated'];
export const markKinds = ['question', 'risk', 'todo', 'approved'];

/** @param {string} body */
function singleCodePayload(body) {
  const opening = body.match(/^(`{3,}|~{3,})([^\r\n]*)\r?\n/);
  if (opening && (opening[1][0] === '~' || !opening[2].includes('`'))) {
    const fence = opening[1];
    const closing = /^ {0,3}(`{3,}|~{3,})[ \t]*(?=\r?$)/gm;
    closing.lastIndex = opening[0].length;
    for (let match; (match = closing.exec(body));) {
      if (!match[1].startsWith(fence)) continue;
      if (closing.lastIndex === body.length) {
        return body.slice(opening[0].length, match.index).replace(/\r?\n$/, '');
      }
      break;
    }
    return;
  }

  if (!body.startsWith('`') || !body.endsWith('`')) return;
  const delimiter = body.match(/^`+/)?.[0];
  if (!delimiter) return;
  for (const run of body.slice(delimiter.length).matchAll(/`+/g)) {
    if (run[0] !== delimiter) continue;
    const end = delimiter.length + run.index;
    if (end + delimiter.length !== body.length) return;
    const content = body.slice(delimiter.length, end);
    return content.startsWith(' ') && content.endsWith(' ') && /[^ ]/.test(content)
      ? content.slice(1, -1) : content;
  }
}

/** @param {string | null | undefined} body */
export function isSingleCodePayload(body) {
  return singleCodePayload(body?.trim() ?? '') !== undefined;
}

/** @param {{display_markdown?: string | null, saved_markdown?: string | null, body?: string | null,
 * ocr?: string | null, title?: string | null}} card */
export function cardCopyText(card) {
  // Studio's display Markdown excludes widget metadata from the saved source.
  const body = (card.display_markdown ?? card.saved_markdown ?? card.body ?? '').trim();
  return body ? singleCodePayload(body) ?? body : card.ocr?.trim() || card.title?.trim() || '';
}

export const lifecycleStatusKeys = Object.freeze(['pending', 'final', 'risk', 'cut']);

/** @param {string} name */
export function trimTagName(name) {
  return name.replace(/^\p{White_Space}+|\p{White_Space}+$/gu, '');
}

/** @param {string} name */
export function spotlightStatus(name) {
  const key = trimTagName(name).replace(/[A-Z]/g, letter => letter.toLowerCase());
  if (key === '风险') return 'risk';
  if (key === 'todo') return 'pending';
  if (key === '已砍项') return 'cut';
  if (lifecycleStatusKeys.includes(key)) return key;
  if (Object.hasOwn(lifecycle, key)) return lifecycle[/** @type {keyof typeof lifecycle} */ (key)];
}

/** @param {{name: string, internal?: boolean}} tag */
export function publicTagName(tag) {
  if (typeof tag?.name !== 'string' || tag.internal === true) return '';
  const name = trimTagName(tag.name);
  return /^(?:__|internal:)/i.test(name) ? '' : name;
}

/** @param {{name: string, internal?: boolean}} tag */
export function isCustomTag(tag) {
  const name = publicTagName(tag);
  return Boolean(name && !spotlightStatus(name));
}

/** @param {Tag[]} tags @param {Tag} tag */
export function applyTag(tags, tag) {
  if (!Object.hasOwn(lifecycle, tag.name)) {
    return tags.some(item => item.name === tag.name) ? [...tags] : [...tags, tag];
  }
  const next = [];
  let inserted = false;
  for (const item of tags) {
    if (!Object.hasOwn(lifecycle, item.name)) next.push(item);
    else if (!inserted) {
      next.push(tag);
      inserted = true;
    }
  }
  if (!inserted) next.push(tag);
  return next;
}

/** @param {ReviewTarget} card
 * @param {string} filter @param {Pick<ReviewMark,'target_id'>[]} marks @param {Pick<SketchAnnotation,'target_card_id'>[]} stickers */
export function matchesFilter(card, filter, marks, stickers) {
  if (filter === 'all') return true;
  if (filter === 'annotated') {
    return marks.some(m => m.target_id === card.id || m.target_id === card.parent_region_id)
      || stickers.some(s => s.target_card_id === card.id);
  }
  return (card.tags || []).some(({ name }) => {
    if (filter === 'core') return ['核心', '核心机制', 'P0'].includes(name);
    return typeof name === 'string' && spotlightStatus(name) === filter;
  });
}

/** @param {{ page: string } & Record<string, unknown>} state */
export function backLayer(state) {
  return ['theater', 'lightbox', 'palette', 'sheet', 'drawer', 'more', 'sketch', 'tour'].find(key => state[key])
    || (state.page !== 'board' ? 'page' : null);
}

/** @param {Event} event @param {Parameters<typeof backLayer>[0]} state @param {Record<string, () => void>} dismiss */
export function handleSystemBack(event, state, dismiss) {
  const layer = backLayer(state);
  if (!layer) return;
  event.preventDefault();
  dismiss[layer]();
}

export const readerScaleKey = 'living-atlas:reader-scale';
export const readerScales = Object.freeze([0.92, 1.0, 1.12]);

/** @param {string} key */
export function readLocalPreference(key) {
  try { return globalThis.localStorage?.getItem(key) ?? null; }
  catch { return null; }
}

/** @param {number} scale */
export function saveReaderScale(scale) {
  try { globalThis.localStorage?.setItem(readerScaleKey, String(scale)); }
  catch { /* The current reading session still keeps the chosen size. */ }
}

export const STRINGS = {
  zh: {
    shortcuts: '快捷键与手势',
    recentlyOpened: '最近打开', shortcutReaderTop: '回到阅读顶部',
    shortcutNavigation: '画布导航', shortcutCapture: '创作与链接', shortcutReview: '演示与审阅', shortcutSync: '同步与导出',
    shortcutPan: '平移画布', shortcutDrag: '拖动或滚动', shortcutPinch: '双指捏合', shortcutWheel: '滚轮', shortcutFitActual: '适应画布 ↔ 100%',
    actualSize: '实际大小 100%', shortcutActualSize: '实际大小 100%', shortcutZoomSteps: '放大 / 缩小', reviewOpen: '待解决',
    shortcutReviewTabs: '切换评审与体检标签页',
    shortcutSpotlightFrame: '聚焦时居中匹配', shortcutSpotlightClear: '清除画板聚焦',
    shortcutDoubleTap: '双击空白处（触屏）', shortcutPalette: '命令面板', shortcutDismiss: '关闭弹窗', shortcutAndroidBack: 'Android 返回',
    shortcutNewCapture: '新建速记卡片', shortcutLongPress: '长按画布空白处', shortcutWiki: '补全卡片或区域链接', shortcutSaveCapture: '保存速记',
    shortcutReaderPaging: '阅读器翻页', shortcutReaderFocus: '卡片阅读器 · 专注阅读', shortcutSaveEdits: '保存卡片编辑',
    shortcutPressure: '用压感笔绘制', shortcutTourStops: '上一站 / 下一站', shortcutTourAutoplay: '自动播放/暂停导览', shortcutBoardHeader: '画板顶栏或「更多」',
    shortcutAppSettings: '应用内设置', shortcutVault: 'Obsidian 知识库 (.zip)', shortcutPhone: '手机局域网二维码',
    shortcutModifier: 'Mod 在 Windows 和 Android 上是 Ctrl，在 Mac 和 iPad 上是 ⌘。',
    copyObsidian: '复制为 Obsidian 笔记', copiedObsidian: '笔记已复制。', copyNoteManually: '请手动复制选中的笔记。',
    copyWikiLink: '复制 [[链接]]', copiedWikiLink: '已复制 [[链接]]', copyLinkManually: '请手动复制选中的链接。',
    copyCardLinks: '复制关联清单', cardLinksMarkdown: '关联卡片', linksTo: '指向', referencedBy: '被引用',
    copyCode: '复制代码', copiedCode: '已复制', switchBoard: '切换画板',
    copyCard: '复制内容', copyCardCode: '复制代码块', copiedCard: '已复制', copyCardFailed: '请手动复制',
    copyFullBoardMarkdown: '复制完整画板 Markdown', copyMeetingBrief: '复制会议行动简报',
    copyMarkdownManually: '请手动复制选中的 Markdown。', backToTop: '回到顶部',
    toggleAppearance: '切换明暗外观', openReviewHealth: '打开评审与健康', fitBoard: '适应全图', copyBoardOutline: '复制画板大纲',
    noteExportError: '没能读取这张笔记。', obsidianNote: 'Obsidian 笔记',
    quickCapture: '速记卡片', boardOutline: '画板大纲', captureKind: '形式', stickyNote: '便签', freeCanvas: '自由画布',
    captureStatus: '初始状态（可选）',
    captureTags: '标签（逗号分隔，可选）',
    captureTitleHint: '可留空，默认使用正文首行', captureEmpty: '请输入标题或正文。',
    captureFull: '区域内没有足够空间，请选择其他区域或自由画布。',
    outline: '大纲', filterOutline: '筛选区域或卡片', openReviews: '有待审阅', noOutlineMatches: '没有匹配的区域或卡片。',
    outlineHints: '↑↓ 选择 · ←→ 收起/展开 · ↵ 跳转 · ⌘↩/Ctrl+↵ 导览',
    shortcutOutlineTree: '大纲中收起/展开区域',
    outlineRegion: '{n} 个区域', outlineRegions: '{n} 个区域', outlineCard: '{n} 张卡片', outlineCards: '{n} 张卡片',
    outlineReview: '{n} 条待审阅', outlineReviews: '{n} 条待审阅',
    copyOutline: '复制大纲', copyOutlineManually: '请手动复制选中的大纲。',
    copyRegionMarkdown: '复制分区 Markdown', regionMarkdownTags: '标签',
    copyBoardTags: '复制画板标签清单', copyTagsManually: '请手动复制选中的标签清单。',
    outlineQuery: '筛选「{query}」', outlineOnlyOpen: '仅含待审阅项',
    collapseAll: '全部收起', expandAll: '全部展开', collapseRegion: '收起区域', expandRegion: '展开区域',
    readerLocate: '定位到画板', shortcutReaderLocate: '定位到画板',
    shortcutReaderEdit: '编辑当前卡片', shortcutReaderCopy: '复制当前卡片 Markdown',
    readerFocus: '专注阅读', exitReaderFocus: '退出专注阅读',
    readerSmallerText: '减小字号', readerLargerText: '增大字号',
    readerPrevious: '← 上一张', readerNext: '下一张 →', readerToc: '目录',
    readerUnit: '{n} 字 · 约 {minutes} 分钟', readerUnits: '{n} 字 · 约 {minutes} 分钟',
    readerStatusConflict: '卡片已有更新，请核对状态后重试。',
    region: '区域', card: '卡片', tag: '标签', wikiSuggestions: '链接目标',
    editCard: '编辑卡片', saveCard: '保存', mediaPlay: '播放', mediaPause: '暂停', mediaOpen: '打开', desktopFile: '桌面本地文件', mediaAsset: '工作区附件', mediaUnavailable: '媒体来源不可用', playbackError: '媒体未能播放。',
    jumpBack: '返回', jumpMissing: '画板上没有找到唯一匹配的目标。', regionTour: '导览此区域',
    sketch: '手绘', pen: '画笔', eraser: '橡皮擦', ink_ink: '墨色', ink_red: '陶红', ink_ocean: '海蓝', ink_brass: '黄铜',
    reviewSyncConflict: '处理同步冲突', addedStroke: '添加手绘笔迹', erasedSketch: '擦除手绘',
    missingAsset: '图谱中有缺失的附件，无法生成完整的同步副本。',
    openTokenError: '无法打开系统浏览器。',
    checksumMismatch: '同步文件校验失败。请重新拉取完整副本。',
    syncWorkspaceChanged: '本机图谱在同步期间有更改。请重新同步。',
    syncStopSharing: '请先关闭局域网分享，再拉取云端版本。',
    more: '更多',
    cloudSync: 'GitHub 云同步',
    localWorkspaces: '本地图谱管理',
    displayLanguage: '外观与语言',
    interfaceLanguage: '界面语言',
    localTitle: '图谱名称',
    newWorkspace: '新建本地图谱',
    blankBoard: '空白图谱',
    meetingTemplate: '会议评审',
    deleteWorkspace: '删除',
    deletePrompt: '永久删除本机的“{title}”？',
    switchWorkspace: '切换',
    currentWorkspace: '当前图谱',
    noLocal: '本机还没有保存的图谱。',
    ghToken: '个人访问令牌',
    showToken: '显示令牌',
    hideToken: '隐藏令牌',
    clearToken: '清除令牌',
    getToken: '获取 GitHub 令牌',
    ghRepo: '仓库',
    ghBranch: '分支',
    verifyGitHub: '测试连接',
    createPrivate: '新建私有仓库',
    syncNow: '立即同步',
    push: '推送',
    pull: '拉取',
    keepBoth: '保留两份',
    preferLocal: '推送本机版本',
    preferRemote: '采用云端版本',
    confirmPush: '用本机版本更新云端图谱？',
    confirmPull: '备份当前图谱并用云端版本替换？',
    syncConflict: '本机和云端都有更改。请选择保留的版本。',
    localBoards: '本机画板', cloudBoards: '云端画板', onlyHere: '仅此版本',
    sharedBoards: '共有 {count} 个画板', boardListUnavailable: '云端画板清单不完整',
    remoteList: '云端图谱',
    loadRemote: '读取云端列表',
    pullOpen: '拉取并打开',
    noRemote: '此分支还没有图谱。',
    includeMd: '附带导出画板 Markdown',
    working: '正在处理…',
    connected: '已连接到仓库。',
    repoCreated: '已创建私有仓库。',
    pushed: '已推送到云端。',
    pulled: '已打开云端版本。',
    unchanged: '图谱已是最新版本。',
    uploading: '正在上传',
    downloading: '正在下载',
    tokenRequired: '请输入 GitHub 令牌。',
    invalidRepository: '请输入有效的仓库名称或 GitHub 地址。',
    invalidBranch: '请输入有效的分支名称。',
    invalidManifest: '云端图谱清单格式不正确。',
    invalidBlob: '云端文件格式不正确。',
    missingBlob: '云端缺少图谱文件。',
    largeAsset: '单个待上传附件超过 45 MiB，推送已停止。',
    remoteMissing: '此分支没有当前图谱的云端版本。',
    incompleteTree: '仓库文件列表不完整，已停止同步。',
    githubHttp: 'GitHub 请求失败（HTTP {status}）。',
    syncFailure: '同步未完成。请检查网络、令牌权限及图谱文件后重试。',
    localFailure: '本机图谱操作未完成。',
    backupSaved: '备份已保存到 {path}',
    lanMobile: '局域网分享',
    lanNetwork: '让两台设备连接同一 Wi-Fi，再扫码或打开链接。',
    lanStartFailed: '无法开启分享，请检查设备的局域网连接。',
    tokenSaved: '已保存令牌。',
    tokenCleared: '已清除令牌。',
    englishLanguage: '英语',
    chineseLanguage: '中文',
    history: '历史记录', noHistory: '还没有变更记录。', loadingHistory: '正在读取记录…', historyError: '没能读取记录。',
    loadingDiff: '正在读取变更…', diffError: '没能读取这次变更。', noDiff: '这次没有卡片、大区或连线变更。',
    copyChangeSummary: '复制变更摘要', copyChangeSummaryManually: '请手动复制选中的变更摘要。',
    regionChanges: '大区变更', connectionChanges: '连线变更',
    rolledBack: '已回滚', rollback: '回滚这次变更', cancel: '取消', confirmRollback: '回滚这次变更？',
    rollbackImpact: '将撤销这条记录中的变更。若有关联内容在之后被修改，图谱会保留现状。',
    rollbackConflict: '这次变更无法回滚。重新打开记录可查看当前状态。', rollbackError: '没能回滚这次变更。',
    addedCards: '新增卡片', modifiedCards: '修改卡片', removedCards: '移除卡片',
    changeKind: '变更类型', added: '新增', edited: '修改', removed: '移除',
    addedRegions: '新增大区', renamedRegions: '大区改名', removedRegions: '移除大区', addedEdges: '新增连线', removedEdges: '移除连线',
    group: '大区', statusTags: '状态', noStatusTags: '无标签', position: '位置', bodyLineCounts: '正文新增 {added} 行，移除 {removed} 行',
    fromTemplate: '从模板新建画板', createBoard: '创建画板', boardTitle: '画板名称', template: '模板', templateLanguage: '内容语言',
    loadingTemplates: '正在读取模板…', templateError: '没能读取模板。', creatingBoard: '正在创建画板…', createBoardError: '没建成画板，检查名称后再试。',
    reviewHealth: '评审与体检', decisions: '待拍板', reviewTab: '批注与贴纸', health: '健康体检',
    copySummary: '复制评审摘要', copyReviewSummary: '复制评审摘要', summaryCopied: '已复制', copySummaryManually: '请手动复制选中的评审摘要。',
    copyActionBrief: '复制行动纪要', copyBriefManually: '请手动复制选中的行动纪要。',
    copyOpenReviews: '复制待解决清单', openReviewsHeading: '待解决批注（{n}）',
    openReviewsCopyError: '无法复制待解决清单。',
    copyDecisions: '复制决策清单', decisionsHeading: '决策清单（{n}）', decisionsCopyError: '没能复制决策清单。',
    copyHealthChecklist: '复制体检清单', healthChecklistHeading: '画板体检（{n}）',
    healthChecklistCopyError: '没能复制体检清单。',
    briefCopyError: '没能复制行动纪要。', summaryCopyError: '没能复制评审摘要。',
    boardAtAGlance: '画板概览', noStatus: '无状态', cardTotal: '共 {total} 张卡片', finalizeCard: '定稿',
    noDecisions: '没有待拍板的卡片。', noOpenReviews: '没有未解决的批注或手绘贴纸。',
    boardHealthy: '画板结构健康', doctorError: '没能读取画板体检报告。', openAnchor: '打开插件锚点',
    overlapping_cards: '卡片重叠',
    empty_region: '空大区',
    ungrouped_card: '卡片未分组',
    missing_widget_plugin: '绑定的插件不可用',
    missing_widget_file: '找不到绑定文件',
    orphaned_mark: '批注的目标已删除',
    board: '画板', marks: '批注与贴纸', plugins: '插件工作台', settings: '设置',
    pupu: '噗噗 AI', reviews: '评审批注', stickers: '手绘贴纸', openReview: '添加批注',
    all: '全部', pending: '待定', risk: '风险', final: '已定稿', core: '核心', cut: '砍项', annotated: '有批注',
    needsReview: '有待审阅', clearFilters: '清除筛选', frameMatches: '居中匹配', filterMatches: '匹配 {matched} 张，共 {total} 张卡片',
    allRegions: '全部区域', spotlightTag: '在画板上筛选标签 #{tag}', spotlightRegion: '聚光灯筛选此大区',
    question: '待确认', todo: '待修改', approved: '已定稿', unresolved: '未解决', resolved: '已解决',
    workspace: '图谱', workspacePath: '图谱文件夹路径', openWorkspace: '打开图谱',
    chooseArchive: '导入图谱压缩包 (.latlas / .zip)', export: '导出 Markdown', archive: '导出图谱', refresh: '刷新',
    nativeImporting: '正在导入图谱…', nativeExporting: '正在打包图谱…', noWorkspace: '打开图谱后即可查看画板。',
    openError: '打不开图谱，请检查文件夹中是否有 workspace.sqlite。', loading: '正在读取画板…',
    connectionError: '没能读取画板。', saveError: '没保存成功。', conflict: '卡片已被修改。刷新后再试。',
    retry: '重试', noBoards: '这个图谱没有画板。', noCards: '这张画板是空的。',
    noMarks: '这张画板还没有批注或贴纸。', noPlugins: '没有已安装的画板插件。',
    noThreads: '这张画板还没有保存的会话。', ungrouped: '未分组', untitled: '未命名内容',
    close: '关闭', fit: '适应画板', zoomIn: '放大', zoomOut: '缩小', zoom: '缩放',
    toggleZoomFit: '切换 100% 与全图',
    lightboxFit: '适应', actualImageSize: '实际尺寸', previousImage: '上一张', nextImage: '下一张',
    loadingImage: '正在加载图片…', imageUnavailable: '打不开这张图片。',
    read: '精读卡片', reading: '精读', status: '更改状态', focus: '定位', openPlugin: '打开插件',
    missingPlugin: '插件未安装。', widgetLoadError: '打不开插件，请检查安装目录。',
    note: '批注内容', kind: '批注类型', resolution: '处理结论', resolve: '解决批注',
    add: '添加批注', thread: '保存的会话', you: '你', download: '下载', assetUnavailable: '找不到附件',
    importError: '导入失败。请选择包含 workspace.sqlite 的 ZIP 或 .latlas 文件。',
    exportError: '没能导出文件。', exported: '已导出图谱', pluginArchive: '安装插件压缩包',
    appearance: '外观', light: '暖羊皮纸', dark: '暖夜深色', system: '跟随系统',
    exportMenu: '导出', exportHtml: '离线 HTML', exportObsidian: '导出 Obsidian 知识库 (.zip)', pluginInstallError: '没能安装插件。请检查压缩包和插件清单。', actionBrief: '会议行动清单', newSticky: '新建便利贴', title: '标题', body: '正文',
    create: '创建便利贴', move: '移动卡片', tour: '开始巡演', tourExit: '退出巡演', previousStop: '上一站', nextStop: '下一站',
    tourPosition: '第 {stop}/{total} 站', tourAutoplay: '自动演示', tourPause: '暂停演示',
    providerSettings: '模型设置', providerScope: '发送时，问题、近期对话和画板大纲会发给所选模型服务。',
    baseUrl: 'Base URL', model: '模型', saveSettings: '保存设置', send: '发送', questionLabel: '问题', newThread: '新建会话',
    deleteThread: '删除会话', confirmThread: '删除此会话？', deleteThreadNotice: '会话将从图谱中移除，无法恢复。',
    answerPending: '等待模型回复…', threadConflict: '会话已在其他窗口更新。请重新打开会话。',
    retrySave: '重试保存', invalidProvider: '请输入 HTTPS 服务地址或本机模型地址。',
    providerConnection: '连不上模型服务，请检查 Base URL 和服务的跨域设置。',
    providerKey: '模型服务拒绝访问，请检查 API Key。',
    providerLimit: '模型服务限制了请求频率，请稍后再试。',
    providerModel: '找不到模型或对话接口，请检查模型名称和 Base URL。',
    providerReply: '模型服务未返回可用回复。',
    minimap: '小地图', toggleMinimap: '切换小地图', batchActions: '批量编辑卡片', selectedCards: '已选 {count} 张', clearSelection: '清除选中',
    alignLeft: '左对齐', alignTop: '顶对齐', distributeCards: '水平分布', batchSaved: '已更新所选卡片',
    newSticker: '添加文字贴纸', stickerText: '文字贴纸', stickerPlacement: '选择贴纸位置，或按 Enter 放在中央',
    addSticker: '添加贴纸', deleteSticker: '删除贴纸',
    selectCard: '选择卡片', done: '完成', citation: '引用',
  },
  en: {
    shortcuts: 'Shortcuts & Gestures',
    recentlyOpened: 'Recently opened', shortcutReaderTop: 'Back to reader top',
    shortcutNavigation: 'Canvas Navigation', shortcutCapture: 'Capture & Links', shortcutReview: 'Tour & Review', shortcutSync: 'Sync & Export',
    shortcutPan: 'Pan canvas', shortcutDrag: 'Drag or scroll', shortcutPinch: 'Pinch', shortcutWheel: 'wheel', shortcutFitActual: 'Fit ↔ 100%',
    actualSize: 'Actual Size (100%)', shortcutActualSize: 'Actual size (100%)', shortcutZoomSteps: 'Zoom in / out', reviewOpen: 'Open',
    shortcutReviewTabs: 'Switch Review & Health tabs',
    shortcutSpotlightFrame: 'Frame spotlight matches', shortcutSpotlightClear: 'Clear spotlight filters',
    shortcutDoubleTap: 'Double-tap empty canvas', shortcutPalette: 'Command Palette', shortcutDismiss: 'Close dialog', shortcutAndroidBack: 'Android Back',
    shortcutNewCapture: 'New quick-capture card', shortcutLongPress: 'Long-press empty canvas',
    shortcutWiki: 'Complete a WikiLink', shortcutSaveCapture: 'Save Quick Capture',
    shortcutReaderPaging: 'Reader prev / next', shortcutReaderFocus: 'Card Reader focus', shortcutSaveEdits: 'Save card edits',
    shortcutPressure: 'Draw with stylus pressure', shortcutTourStops: 'Previous / next stop', shortcutTourAutoplay: 'Play/pause tour', shortcutBoardHeader: 'Board header or More',
    shortcutAppSettings: 'App settings', shortcutVault: 'Obsidian Vault (.zip)', shortcutPhone: 'Phone LAN QR',
    shortcutModifier: 'Mod is Ctrl on Windows and Android, and ⌘ on Mac and iPad.',
    copyObsidian: 'Copy as Obsidian Note', copiedObsidian: 'Note copied.', copyNoteManually: 'Copy the selected note manually.',
    copyWikiLink: 'Copy [[Link]]', copiedWikiLink: 'Copied [[Link]]', copyLinkManually: 'Copy the selected link manually.',
    copyCardLinks: 'Copy links', cardLinksMarkdown: 'Links', linksTo: 'Links to', referencedBy: 'Referenced by',
    copyCode: 'Copy code', copiedCode: 'Copied', switchBoard: 'Switch board',
    copyCard: 'Copy content', copyCardCode: 'Copy code', copiedCard: 'Copied', copyCardFailed: 'Copy manually',
    copyFullBoardMarkdown: 'Copy Full Board Markdown', copyMeetingBrief: 'Copy Meeting Action Brief',
    copyMarkdownManually: 'Copy the selected Markdown manually.', backToTop: 'Back to top',
    toggleAppearance: 'Toggle Appearance', openReviewHealth: 'Open Review & Health', fitBoard: 'Fit Board', copyBoardOutline: 'Copy Board Outline',
    noteExportError: 'Could not read this note.', obsidianNote: 'Obsidian note',
    quickCapture: 'Quick Capture', boardOutline: 'Board Outline', captureKind: 'Presentation', stickyNote: 'Sticky Note', freeCanvas: 'Free Canvas',
    captureStatus: 'Initial status (optional)',
    captureTags: 'Tags (comma-separated, optional)',
    captureTitleHint: 'Leave blank to use the first line', captureEmpty: 'Enter a title or some text.',
    captureFull: 'There’s no room in this region. Choose another region or Free Canvas.',
    outline: 'Outline', filterOutline: 'Filter regions or cards', openReviews: 'Open Reviews', noOutlineMatches: 'No matching regions or cards.',
    outlineHints: '↑↓ Select · ←→ Collapse/expand · ↵ Jump · Mod+↵ Tour',
    shortcutOutlineTree: 'Collapse/expand outline regions',
    outlineRegion: '{n} region', outlineRegions: '{n} regions', outlineCard: '{n} card', outlineCards: '{n} cards',
    outlineReview: '{n} open review', outlineReviews: '{n} open reviews',
    copyOutline: 'Copy Outline', copyOutlineManually: 'Copy the selected outline manually.',
    copyRegionMarkdown: 'Copy region Markdown', regionMarkdownTags: 'Tags',
    copyBoardTags: 'Copy Board Tags', copyTagsManually: 'Copy the selected tag list manually.',
    outlineQuery: 'Filter “{query}”', outlineOnlyOpen: 'Open reviews only',
    collapseAll: 'Collapse all', expandAll: 'Expand all', collapseRegion: 'Collapse region', expandRegion: 'Expand region',
    readerLocate: 'Locate on board', shortcutReaderLocate: 'Locate card on board',
    shortcutReaderEdit: 'Edit current card', shortcutReaderCopy: 'Copy card Markdown',
    readerFocus: 'Focus', exitReaderFocus: 'Exit Focus',
    readerSmallerText: 'Smaller text', readerLargerText: 'Larger text',
    readerPrevious: '← Previous', readerNext: 'Next →', readerToc: 'Contents',
    readerUnit: '{n} word · ~{minutes} min', readerUnits: '{n} words · ~{minutes} min',
    readerStatusConflict: 'The card changed. Check its status and try again.',
    region: 'Region', card: 'Card', tag: 'Tag', wikiSuggestions: 'Link destinations',
    editCard: 'Edit Card', saveCard: 'Save', mediaPlay: 'Play', mediaPause: 'Pause', mediaOpen: 'Open', desktopFile: 'Desktop file', mediaAsset: 'Workspace asset', mediaUnavailable: 'Media source unavailable', playbackError: 'Could not play this media.',
    jumpBack: 'Back', jumpMissing: 'No unique destination on this board.', regionTour: 'Tour this region',
    sketch: 'Draw', pen: 'Pen', eraser: 'Eraser', ink_ink: 'Ink', ink_red: 'Terracotta', ink_ocean: 'Ocean', ink_brass: 'Brass',
    reviewSyncConflict: 'Resolve sync conflict', addedStroke: 'Added a freehand stroke', erasedSketch: 'Erased a sketch',
    missingAsset: 'An asset is missing. A complete sync copy could not be created.',
    openTokenError: 'Could not open the system browser.',
    checksumMismatch: 'A sync file failed verification. Download the cloud copy again.',
    syncWorkspaceChanged: 'The local workspace changed during sync. Sync again.',
    syncStopSharing: 'Stop LAN sharing before pulling the cloud version.',
    more: 'More',
    cloudSync: 'GitHub cloud sync',
    localWorkspaces: 'Local workspaces',
    displayLanguage: 'Appearance and language',
    interfaceLanguage: 'Interface language',
    localTitle: 'Workspace name',
    newWorkspace: 'Create local workspace',
    blankBoard: 'Empty workspace',
    meetingTemplate: 'Meeting review',
    deleteWorkspace: 'Delete',
    deletePrompt: 'Permanently delete “{title}” from this device?',
    switchWorkspace: 'Switch',
    currentWorkspace: 'Current workspace',
    noLocal: 'No saved workspaces on this device.',
    ghToken: 'Personal access token',
    showToken: 'Show token',
    hideToken: 'Hide token',
    clearToken: 'Clear token',
    getToken: 'Get a GitHub token',
    ghRepo: 'Repository',
    ghBranch: 'Branch',
    verifyGitHub: 'Test connection',
    createPrivate: 'Create private repository',
    syncNow: 'Sync now',
    push: 'Push',
    pull: 'Pull',
    keepBoth: 'Keep both',
    preferLocal: 'Push local version',
    preferRemote: 'Use cloud version',
    confirmPush: 'Update the cloud workspace with this device’s version?',
    confirmPull: 'Back up this workspace and replace it with the cloud version?',
    syncConflict: 'Both versions changed. Choose which to keep.',
    localBoards: 'Local boards', cloudBoards: 'Cloud boards', onlyHere: 'Only in this version',
    sharedBoards: 'Shared boards · {count}', boardListUnavailable: 'Cloud board list incomplete',
    remoteList: 'Cloud workspaces',
    loadRemote: 'Load cloud workspaces',
    pullOpen: 'Download and open',
    noRemote: 'This branch has no workspaces.',
    includeMd: 'Include board Markdown',
    working: 'Working…',
    connected: 'Connected to repository.',
    repoCreated: 'Private repository created.',
    pushed: 'Pushed to GitHub.',
    pulled: 'Opened cloud version.',
    unchanged: 'Workspace is up to date.',
    uploading: 'Uploading',
    downloading: 'Downloading',
    tokenRequired: 'Enter a GitHub token.',
    invalidRepository: 'Enter a valid repository name or GitHub URL.',
    invalidBranch: 'Enter a valid branch name.',
    invalidManifest: 'The cloud workspace manifest is invalid.',
    invalidBlob: 'Invalid cloud file.',
    missingBlob: 'A cloud workspace file is missing.',
    largeAsset: 'An asset exceeds the 45 MiB upload limit. Push stopped.',
    remoteMissing: 'This workspace has no cloud version on this branch.',
    incompleteTree: 'GitHub returned an incomplete file list. Sync stopped.',
    githubHttp: 'GitHub request failed (HTTP {status}).',
    syncFailure: 'Sync did not finish. Check the network, token permissions and workspace files.',
    localFailure: 'The local workspace operation did not finish.',
    backupSaved: 'Backup saved to {path}',
    lanMobile: 'LAN sharing',
    lanNetwork: 'Connect both devices to the same Wi-Fi, then scan the code or open the link.',
    lanStartFailed: 'Could not start sharing. Check the local network connection.',
    tokenSaved: 'Token saved.',
    tokenCleared: 'Token cleared.',
    englishLanguage: 'English',
    chineseLanguage: 'Chinese',
    history: 'History', noHistory: 'No changes yet.', loadingHistory: 'Reading history…', historyError: 'Could not load history.',
    loadingDiff: 'Reading changes…', diffError: 'Could not load this change.', noDiff: 'This batch has no card, region, or connection changes.',
    copyChangeSummary: 'Copy Change Summary', copyChangeSummaryManually: 'Copy the selected change summary manually.',
    regionChanges: 'Region changes', connectionChanges: 'Connection changes',
    rolledBack: 'Rolled back', rollback: 'Roll back changes', cancel: 'Cancel', confirmRollback: 'Roll back this change?',
    rollbackImpact: 'This reverts the changes in this entry. If later edits affect the same content, the workspace will stay as it is.',
    rollbackConflict: 'This change could not be rolled back. Reopen History to see the current state.', rollbackError: 'Could not roll back this change.',
    addedCards: 'Added cards', modifiedCards: 'Edited cards', removedCards: 'Removed cards',
    changeKind: 'Change kind', added: 'Added', edited: 'Edited', removed: 'Removed',
    addedRegions: 'Added regions', renamedRegions: 'Renamed regions', removedRegions: 'Removed regions', addedEdges: 'Added connections', removedEdges: 'Removed connections',
    group: 'Region', statusTags: 'Status', noStatusTags: 'No tags', position: 'Position', bodyLineCounts: 'Body: {added} lines added, {removed} removed',
    fromTemplate: 'New board from template', createBoard: 'Create board', boardTitle: 'Board name', template: 'Template', templateLanguage: 'Content language',
    loadingTemplates: 'Reading templates…', templateError: 'Could not load templates.', creatingBoard: 'Creating board…', createBoardError: 'Could not create the board. Check the name and try again.',
    reviewHealth: 'Review & Health', decisions: 'Decisions', reviewTab: 'Reviews', health: 'Health',
    copySummary: 'Copy Summary', copyReviewSummary: 'Copy Review Summary', summaryCopied: 'Copied', copySummaryManually: 'Copy the selected summary manually.',
    copyActionBrief: 'Copy Action Brief', copyBriefManually: 'Copy the selected action brief manually.',
    copyOpenReviews: 'Copy open reviews', openReviewsHeading: 'Open Reviews ({n})',
    openReviewsCopyError: 'Couldn’t copy open reviews.',
    copyDecisions: 'Copy decisions', decisionsHeading: 'Decisions ({n})', decisionsCopyError: 'Couldn’t copy decisions.',
    copyHealthChecklist: 'Copy health checklist', healthChecklistHeading: 'Health Findings ({n})',
    healthChecklistCopyError: 'Couldn’t copy the health checklist.',
    briefCopyError: 'Could not copy the action brief.', summaryCopyError: 'Could not copy the review summary.',
    boardAtAGlance: 'Board at a glance', noStatus: 'No status', cardTotal: 'Cards ({total})', finalizeCard: 'Finalize',
    noDecisions: 'No cards need a decision.', noOpenReviews: 'No open reviews or sketch stickers.',
    boardHealthy: 'Board structure is healthy', doctorError: 'Could not load the board health report.', openAnchor: 'Open plugin anchor',
    overlapping_cards: 'Overlapping cards',
    empty_region: 'Empty region',
    ungrouped_card: 'Ungrouped card',
    missing_widget_plugin: 'Bound plugin unavailable',
    missing_widget_file: 'Bound file missing',
    orphaned_mark: 'Review target deleted',
    board: 'Board', marks: 'Reviews & stickers', plugins: 'Plugin workbench', settings: 'Settings',
    pupu: 'Pupu AI', reviews: 'Reviews', stickers: 'Sketch stickers', openReview: 'Add review',
    all: 'All', pending: 'Pending', risk: 'Risk', final: 'Final', core: 'Core', cut: 'Cut', annotated: 'Annotated',
    needsReview: 'Needs Review', clearFilters: 'Clear filters', frameMatches: 'Frame matches', filterMatches: '{matched} of {total} cards match',
    allRegions: 'All regions', spotlightTag: 'Spotlight cards tagged #{tag}', spotlightRegion: 'Spotlight this region',
    question: 'Needs review', todo: 'Needs changes', approved: 'Approved', unresolved: 'Open', resolved: 'Resolved',
    workspace: 'Workspace', workspacePath: 'Workspace folder path', openWorkspace: 'Open workspace',
    chooseArchive: 'Import workspace archive (.latlas / .zip)', export: 'Export Markdown', archive: 'Export workspace', refresh: 'Refresh',
    nativeImporting: 'Importing workspace…', nativeExporting: 'Packing workspace…', noWorkspace: 'Open a workspace to view its boards.',
    openError: 'Could not open the workspace. Check that the folder contains workspace.sqlite.', loading: 'Loading board…',
    connectionError: 'Could not load the board.', saveError: 'Could not save.', conflict: 'The card changed. Refresh and try again.',
    retry: 'Retry', noBoards: 'This workspace has no boards.', noCards: 'This board is empty.',
    noMarks: 'This board has no reviews or stickers.', noPlugins: 'No board plugins are installed.',
    noThreads: 'This board has no saved conversations.', ungrouped: 'Ungrouped', untitled: 'Untitled',
    close: 'Close', fit: 'Fit board', zoomIn: 'Zoom in', zoomOut: 'Zoom out', zoom: 'Zoom',
    toggleZoomFit: 'Toggle 100% and fit',
    lightboxFit: 'Fit', actualImageSize: 'Actual size', previousImage: 'Previous image', nextImage: 'Next image',
    loadingImage: 'Loading image…', imageUnavailable: 'Could not open this image.',
    read: 'Read card', reading: 'Reader', status: 'Change status', focus: 'Locate', openPlugin: 'Open plugin',
    missingPlugin: 'Plugin is not installed.', widgetLoadError: 'Could not open the plugin. Check its installation folder.',
    note: 'Review note', kind: 'Review type', resolution: 'Resolution', resolve: 'Resolve review',
    add: 'Add review', thread: 'Saved conversations', you: 'You', download: 'Download', assetUnavailable: 'Attachment unavailable',
    importError: 'Import failed. Choose a ZIP or .latlas file containing workspace.sqlite.',
    exportError: 'Could not export the file.', exported: 'Workspace exported', pluginArchive: 'Install plugin archive',
    appearance: 'Appearance', light: 'Warm Parchment', dark: 'Warm Obsidian', system: 'Follow system',
    exportMenu: 'Export', exportHtml: 'Offline HTML', exportObsidian: 'Export Obsidian Vault (.zip)', pluginInstallError: 'Could not install the plugin. Check the ZIP and its manifest.', actionBrief: 'Meeting Action Brief', newSticky: 'New sticky note', title: 'Title', body: 'Body',
    create: 'Create note', move: 'Move card', tour: 'Start tour', tourExit: 'Exit tour', previousStop: 'Previous stop', nextStop: 'Next stop',
    tourPosition: 'Stop {stop}/{total}', tourAutoplay: 'Auto-play', tourPause: 'Pause tour',
    providerSettings: 'Model settings', providerScope: 'Sending shares your question, recent conversation, and board outline with the model provider.',
    baseUrl: 'Base URL', model: 'Model', saveSettings: 'Save settings', send: 'Send', questionLabel: 'Question', newThread: 'New conversation',
    deleteThread: 'Delete conversation', confirmThread: 'Delete this conversation?', deleteThreadNotice: 'This permanently removes the conversation from the workspace.',
    answerPending: 'Waiting for the model…', threadConflict: 'The conversation changed in another window. Reopen it to continue.',
    retrySave: 'Retry save', invalidProvider: 'Enter an HTTPS address or a local model address.',
    providerConnection: 'Could not reach the model. Check the Base URL and the provider’s cross-origin settings.',
    providerKey: 'The service denied access. Check the API Key.',
    providerLimit: 'The model service is rate limiting requests. Try again shortly.',
    providerModel: 'Could not find the model or chat endpoint. Check the model and Base URL.',
    providerReply: 'The model service did not return a usable reply.',
    minimap: 'Minimap', toggleMinimap: 'Toggle Minimap', batchActions: 'Edit selected cards', selectedCards: '{count} selected', clearSelection: 'Clear selection',
    alignLeft: 'Align left', alignTop: 'Align top', distributeCards: 'Distribute horizontally', batchSaved: 'Updated selected cards',
    newSticker: 'Add text sticker', stickerText: 'Text sticker', stickerPlacement: 'Choose a spot or press Enter to place in the center',
    addSticker: 'Add sticker', deleteSticker: 'Delete sticker',
    selectCard: 'Select card', done: 'Done', citation: 'Reference',
  },
};
export const words = STRINGS;

/** @param {string} language */
export function languageFor(language) { return /^zh(?:-|$)/i.test(language) ? 'zh' : 'en'; }

/** @param {Tag} tag @param {'zh'|'en'} locale */
export function tagLabel(tag, locale) {
  if (locale === 'zh') return tag.name;
  const key = lifecycle[/** @type {keyof typeof lifecycle} */ (tag.name)];
  if (key && Object.hasOwn(lifecycle, tag.name)) return words.en[key];
  if (tag.name === '风险') return words.en.risk;
  if (tag.name === '核心') return words.en.core;
  if (tag.name === '核心机制') return 'Core mechanic';
  return tag.name;
}

/** @param {string[][]} rows @param {number} contentWidth */
export function tableWidths(rows, contentWidth) {
  const count = Math.max(1, ...rows.map(row => row.length));
  if (count === 1) return [Math.max(1, contentWidth)];
  const total = Math.max(count * 44, contentWidth);
  const weights = Array(count).fill(4);
  rows.forEach((row, index) => row.forEach((cell, column) => {
    const glyphs = [...cell.replace(/\*\*|`/g, '').trim()];
    const length = glyphs.reduce((sum, char) => sum + ((char.codePointAt(0) ?? 0) < 128 ? 0.55 : 1), 0);
    weights[column] = Math.max(weights[column], length * (index === 0 ? 1.05 : 1));
  }));
  const softened = weights.map(weight => Math.min(weight, 72) ** 0.72);
  const min = Math.min(Math.max(68, total * 0.085), total / count);
  const weightSum = softened.reduce((a, b) => a + b, 0);
  const widths = softened.map(weight => Math.max(min, total * weight / weightSum));
  const allocated = widths.reduce((a, b) => a + b, 0);
  return widths.map(width => width * total / allocated);
}

export const PROTOCOL = 'atlas-widget-v1';
export const widgetTypes = Object.freeze(['ready', 'save', 'createMark', 'resolveMark', 'focusTarget', 'roomChanged', 'notify']);
export const failureType = Object.freeze({ save: 'saved', createMark: 'markCreated', resolveMark: 'markResolved' });

/** @param {MessageEvent} event @param {Window|null} expectedFrame */
export function widgetMessage(event, expectedFrame) {
  if (!expectedFrame || event.source !== expectedFrame || event.origin !== 'null') return null;
  const data = event.data?.atlasWidget;
  return data?.protocol === PROTOCOL && widgetTypes.includes(data.type) ? data : null;
}

/** @param {string} type @param {Record<string, unknown>} [fields] */
export function envelope(type, fields = {}) { return { ...fields, protocol: PROTOCOL, type }; }

/** @param {CameraPose} camera @param {number} scale @param {number} x @param {number} y */
export function zoomAt(camera, scale, x, y) {
  const zoom = Math.min(2.5, Math.max(0.08, camera.zoom * scale));
  const ratio = zoom / camera.zoom;
  return { x: x - (x - camera.x) * ratio, y: y - (y - camera.y) * ratio, zoom };
}
