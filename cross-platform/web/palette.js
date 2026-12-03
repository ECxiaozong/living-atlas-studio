import { element, highlightQueryText } from './dom.js';
import { words } from './logic.js';
import { sidebarPlugins } from './workbench.js';

export const paletteWords = {
  zh: { search: '搜索', scope: '搜索画板、内容或指令', command: '指令', card: '卡片',
    noResults: '没有匹配结果。', loading: '正在搜索…', failed: '没能搜索图谱。', theme: '切换外观为{theme}' },
  en: { search: 'Search', scope: 'Search boards, content, or commands', command: 'Command', card: 'Card',
    noResults: 'No matches.', loading: 'Searching…', failed: 'Could not search the workspace.', theme: 'Switch appearance to {theme}' },
};

export function shortcutsCommand(copy) {
  return { id: 'shortcuts', title: copy.shortcuts };
}

export function quickActionCommands(copy, { nextAppearance, toggleAppearance, board }) {
  return [
    { id: 'theme', title: copy.toggleAppearance, detail: nextAppearance, run: toggleAppearance },
    ...(board ? [
      { id: 'review', title: copy.openReviewHealth, detail: 'Shift+Mod+R', run: board.openReviews },
      { id: 'fit', title: copy.fitBoard, detail: '0', run: board.fit },
      { id: 'actual-size', title: copy.actualSize, detail: '1', run: board.actualSize },
      { id: 'minimap', title: copy.toggleMinimap, detail: 'M', run: board.toggleMinimap },
      { id: 'copy-outline', title: copy.copyBoardOutline, detail: 'Markdown', run: board.copyOutline },
      ...(board.copyTags ? [{ id: 'copy-tags', title: copy.copyBoardTags, detail: 'Markdown', run: board.copyTags }] : []),
      { id: 'copy-review-summary', title: copy.copyReviewSummary, detail: 'Markdown', run: board.copyReviewSummary },
      { id: 'copy-action-brief', title: copy.copyActionBrief, detail: 'Markdown', run: board.copyActionBrief },
    ] : []),
  ];
}

export function boardEditingCommands(copy) {
  return [
    { id: 'quick-capture', title: copy.quickCapture }, { id: 'outline', title: copy.boardOutline },
    { id: 'sticky', title: copy.newSticky }, { id: 'sticker', title: copy.newSticker },
  ];
}

export function handleBoardShortcut(event, openCapture, toggleOutline, toggleReviews, fit, zoomControls) {
  if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.altKey) return false;
  const mod = event.metaKey || event.ctrlKey;
  const key = event.key.toLowerCase();
  const typing = event.target.isContentEditable ||
    event.target.closest?.('input, select, textarea, [contenteditable]:not([contenteditable="false"])');
  let action;
  if (mod && event.shiftKey && key === 'o') action = toggleOutline;
  if (!typing && mod && !(event.metaKey && event.ctrlKey) && event.shiftKey && key === 'r') action = toggleReviews;
  if (!typing && !mod && !event.shiftKey && key === '0') action = fit;
  if (zoomControls && !typing && !mod && !event.target.closest?.('[contenteditable]')) {
    if (key === '1') action = zoomControls.actualSize;
    if (key === '+' || key === '=') action = zoomControls.zoomIn;
    if (key === '-') action = zoomControls.zoomOut;
  }
  if (key === 'n' && ((mod && event.shiftKey) || (!mod && !event.shiftKey && !typing))) action = openCapture;
  if (!action) return false;
  event.preventDefault();
  if (!event.repeat) action();
  return true;
}

export function searchPath(query, cardsOnly = false) {
  return '/api/search?' + new URLSearchParams({ q: query, limit: '30', ...(cardsOnly ? { kind: 'card' } : {}) });
}

export function highlighted(text, ranges = []) {
  const line = element('span', 'search-snippet');
  const chars = Array.from(text);
  let previous = 0;
  for (const [start, end] of ranges) {
    line.append(chars.slice(previous, start).join(''), element('mark', 'search-hit', chars.slice(start, end).join('')));
    previous = end;
  }
  line.append(chars.slice(previous).join(''));
  return line;
}

export function paletteEntries({ canvases = [], activeCanvasId, plugins = [], commands = [], tags = [], titles }) {
  const destinations = canvases.length > 1 ? canvases.filter(canvas => canvas.id !== activeCanvasId) : [];
  const switchLabel = titles.switchBoard ?? words.en.switchBoard;
  const alternateLabel = switchLabel === words.zh.switchBoard ? words.en.switchBoard : words.zh.switchBoard;
  return [
    ...commands.map(({ id, title, detail, run }) => ({
      key: 'command:' + id, type: 'command', id, title, label: [titles.command, detail].filter(Boolean).join(' · '), run,
    })),
    ...destinations.map(({ id, title }) => ({
      key: 'canvas:' + id, type: 'canvas', id, title: title || titles.untitled, label: switchLabel, aliases: [alternateLabel],
    })),
    ...Array.from(tags, ([name, count]) => ({
      key: 'tag:' + name, type: 'tag', id: name, title: '#' + name,
      label: (count === 1 ? titles.outlineCard : titles.outlineCards).replace('{n}', count),
    })),
    ...sidebarPlugins(plugins).map(plugin => ({ key: 'plugin:' + plugin.id, type: 'plugin', id: plugin.id,
      title: plugin.widget.sidebar.label || plugin.name, label: titles.plugins, aliases: [plugin.name] })),
  ];
}

function localScore(entry, query) {
  const normalize = text => text.normalize('NFKC').toLowerCase();
  if (entry.type === 'tag') {
    const tag = normalize(entry.id);
    const term = query.replace(/^#/, '');
    if (tag === term) return 630;
    if (tag.startsWith(term)) return 530;
    return tag.includes(term) ? 250 : 0;
  }
  const name = normalize(entry.title);
  if (name === query) return 630;
  if (name.startsWith(query)) return 530;
  const keywords = [entry.title, entry.label, ...(entry.aliases ?? [])].map(normalize).join(' ');
  return query.split(/\s+/u).every(term => keywords.includes(term)) ? 250 : 0;
}

export function paletteResults(entries, hits, query, labels) {
  const terms = query.trim().normalize('NFKC').toLowerCase();
  if (!terms) return entries.filter(entry => entry.type !== 'tag');
  return [
    ...entries.map(entry => ({ ...entry, score: localScore(entry, terms) })).filter(entry => entry.score),
    ...hits.map(hit => ({
      key: JSON.stringify([hit.kind, hit.canvas_id, hit.item_id ?? hit.target_id]), type: 'hit', hit,
      title: hit.title || labels.untitled, label: [labels[hit.kind], hit.canvas_title].filter(Boolean).join(' · '),
      score: hit.score,
    })),
  ].sort((a, b) => b.score - a.score);
}

export function dispatchPalette(entry, actions) {
  if (entry.run) return entry.run();
  return actions[entry.type](entry.type === 'hit' ? entry.hit : entry.id);
}

export function createPalette({ dialog, text, labels, entries, request, actions, enabled = () => true, delay = 130 }) {
  const input = element('input');
  input.type = 'search';
  input.maxLength = 256;
  input.autocomplete = 'off';
  input.spellcheck = false;
  input.placeholder = text.scope;
  input.setAttribute('aria-label', text.scope);
  input.setAttribute('role', 'combobox');
  input.setAttribute('aria-expanded', 'true');
  input.setAttribute('aria-autocomplete', 'list');
  const list = element('div', 'palette-results');
  list.id = 'palette-results';
  list.setAttribute('role', 'listbox');
  list.setAttribute('aria-label', text.search);
  input.setAttribute('aria-controls', list.id);
  const status = element('p', 'palette-status');
  status.setAttribute('role', 'status');
  status.hidden = true;
  const close = element('button', 'button icon', '×');
  close.type = 'button';
  close.setAttribute('aria-label', labels.close);
  close.addEventListener('click', dismiss);
  const header = element('div', 'palette-header');
  header.append(input, close);
  dialog.setAttribute('aria-label', text.search);
  dialog.append(header, list, status);

  let current = [];
  let rows = [];
  let index = 0;
  let sequence = 0;
  let timer;
  let opener;

  function select(next, scroll = false) {
    index = next;
    rows.forEach((row, i) => row.setAttribute('aria-selected', String(i === index)));
    if (rows[index]) {
      input.setAttribute('aria-activedescendant', rows[index].id);
      if (scroll) rows[index].scrollIntoView({ block: 'nearest' });
    } else input.removeAttribute('aria-activedescendant');
  }

  function execute(entry) {
    if (!entry) return;
    dismiss();
    return dispatchPalette(entry, actions);
  }

  function show(hits = [], message = '', preserve = false) {
    const previous = preserve ? current[index]?.key : '';
    current = paletteResults(entries(), hits, input.value, labels);
    rows = current.map((entry, i) => {
      const row = element('button', 'palette-result');
      row.type = 'button';
      row.id = 'palette-option-' + i;
      row.tabIndex = -1;
      row.setAttribute('role', 'option');
      const title = element('strong');
      const query = entry.type === 'tag' ? input.value.trim().replace(/^#(?=.)/u, '') : input.value;
      title.append(highlightQueryText(entry.title, query));
      const label = element('small');
      let detail = entry.label ?? '';
      if (entry.type === 'canvas' && entry.aliases?.length) {
        // Show the matching action in the other language only when it explains the result.
        const [alias] = entry.aliases;
        const terms = query.toLowerCase().match(/\S+/gu) ?? [];
        if (terms.some(term => alias.toLowerCase().includes(term) && !detail.toLowerCase().includes(term))) detail = alias;
      }
      label.append(highlightQueryText(detail, input.value));
      row.append(title, label);
      if (entry.hit?.snippet) {
        const snippet = element('span', 'search-snippet');
        snippet.append(highlightQueryText(entry.hit.snippet, input.value));
        row.append(snippet);
      }
      row.addEventListener('click', () => execute(entry));
      return row;
    });
    list.replaceChildren(...rows);
    select(Math.max(0, current.findIndex(entry => entry.key === previous)));
    status.textContent = message || (current.length ? '' : text.noResults);
    status.hidden = !status.textContent;
  }

  function refresh() {
    clearTimeout(timer);
    const version = ++sequence;
    const query = input.value.trim();
    show([], query ? text.loading : '');
    if (!query) return;
    timer = setTimeout(async () => {
      try {
        const hits = await request(searchPath(query));
        if (dialog.open && sequence === version) show(hits, '', true);
      } catch {
        if (dialog.open && sequence === version) show([], text.failed, true);
      }
    }, delay);
  }

  function open() {
    if (dialog.open || !enabled()) return;
    opener = document.activeElement;
    input.value = '';
    dialog.showModal();
    refresh();
    input.focus();
  }

  function dismiss() {
    if (!dialog.open) return;
    clearTimeout(timer);
    ++sequence;
    dialog.close();
    opener?.focus({ preventScroll: true });
  }

  input.addEventListener('input', event => { if (!event.isComposing) refresh(); });
  input.addEventListener('compositionend', refresh);
  dialog.addEventListener('cancel', event => { event.preventDefault(); dismiss(); });
  document.addEventListener('keydown', event => {
    if (event.isComposing || event.keyCode === 229) return;
    if ((event.metaKey || event.ctrlKey) && !event.altKey && !event.shiftKey && event.key.toLowerCase() === 'k') {
      if (!enabled()) return;
      event.preventDefault();
      event.stopPropagation();
      if (!event.repeat) {
        if (dialog.open) dismiss();
        else open();
      }
      return;
    }
    if (!dialog.open) return;
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      dismiss();
    } else if (event.target === input) {
      if (event.key === 'ArrowUp' || event.key === 'ArrowDown') {
        event.preventDefault();
        const delta = event.key === 'ArrowUp' ? -1 : 1;
        if (current.length) select((index + delta + current.length) % current.length, true);
      } else if (event.key === 'Enter') {
        event.preventDefault();
        return execute(current[index]);
      }
    }
  }, true);
  return { open, dismiss, get isOpen() { return dialog.open; } };
}
