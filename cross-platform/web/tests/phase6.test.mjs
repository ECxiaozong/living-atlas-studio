import test from 'node:test';
import assert from 'node:assert/strict';
import { Element as TestElement, makeDocument } from './editor-dom.mjs';

class Element extends TestElement {
  listeners = new Map();
  hidden = false;
  open = false;
  addEventListener(name, handler) {
    this.listeners.set(name, [...(this.listeners.get(name) ?? []), handler]);
  }
  async fire(name, options = {}) {
    const event = { target: this, preventDefault() { this.defaultPrevented = true; }, stopPropagation() {}, ...options };
    for (const handler of this.listeners.get(name) ?? []) await handler(event);
    return event;
  }
  focus() { document.activeElement = this; }
  showModal() { this.open = true; }
  close() { this.open = false; }
  scrollIntoView() { this.scrolled = true; }
  all(tag) {
    return this.children.flatMap(child => child instanceof Element ? [
      ...(child.tag === tag ? [child] : []), ...child.all(tag),
    ] : []);
  }
}

globalThis.window = {};
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Studio test' }, configurable: true });
globalThis.location = { protocol: 'http:' };

const { createPalette } = await import('../command-palette.js');
const { paletteEntries, paletteResults, paletteWords, quickActionCommands } = await import('../palette.js');
const { cardLinks, linkWords } = await import('../card-links.js');
const { words } = await import('../logic.js');

function setupDocument() {
  globalThis.document = makeDocument(Element);
}

const t = paletteWords.en;
const labels = { ...words.en, command: t.command, card: t.card, sticker: words.en.stickers, review_mark: words.en.reviews };
const canvases = [{ id: 'a', title: 'Main board' }, { id: 'b', title: 'Quantum notes' }];
const plugins = [
  { id: 'timer', name: 'Meeting Timer', widget: { sidebar: { supported: true, label: 'Timer workbench' } } },
  { id: 'disabled', name: 'Disabled timer', enabled: false, widget: { sidebar: { supported: true } } },
  { id: 'inline', name: 'Inline timer', widget: { sidebar: { supported: false } } },
];
const commands = [{ id: 'sticky', title: 'New sticky note' }, { id: 'theme', title: 'Switch to dark' }];
const entries = () => paletteEntries({ canvases, plugins, commands, titles: labels });
const remote = [
  { kind: 'card', target_id: 'card', canvas_id: 'b', canvas_title: 'Quantum notes', title: 'Measure QUANTUM',
    snippet: '🧪Quantum 量子 <script> & quantum', score: 402 },
  { kind: 'review_mark', item_id: 'mark1', target_id: 'card', canvas_id: 'b', canvas_title: 'Quantum notes',
    title: 'Review measure', snippet: 'Quantum example', highlights: [[0, 7]], score: 101 },
];

const key = (target, key, modifiers = {}) => document.fire('keydown', { key, target, ...modifiers });
const tick = () => new Promise(resolve => setTimeout(resolve, 0));

test('localized quick actions highlight queries, expose shortcuts and dispatch the selected action once', async () => {
  for (const [locale, queries] of [
    ['en', ['Toggle Appearance', 'Open Review & Health', 'Fit Board', 'Toggle Minimap', 'Copy Board Outline', 'Copy Review Summary', 'Copy Action Brief']],
    ['zh', ['切换明暗外观', '打开评审与健康', '适应全图', '切换小地图', '复制画板大纲', '复制评审摘要', '复制行动纪要']],
  ]) {
    setupDocument();
    const copy = words[locale];
    const text = paletteWords[locale];
    const dialog = new Element('dialog');
    const calls = [];
    const board = {
      openReviews: () => calls.push('review'), fit: () => calls.push('fit'), copyOutline: () => calls.push('outline'),
      toggleMinimap: () => calls.push('minimap'),
      copyReviewSummary: () => calls.push('summary'), copyActionBrief: () => calls.push('brief'),
    };
    const options = { nextAppearance: copy.dark, toggleAppearance: () => calls.push('theme') };
    assert.deepEqual(quickActionCommands(copy, options).map(command => command.id), ['theme']);
    const palette = createPalette({ dialog, text, labels: copy, request: async () => [], actions: {},
      entries: () => paletteEntries({ commands: quickActionCommands(copy, { ...options, board }), titles: text }),
    });
    const [input] = dialog.all('input');
    for (const [i, query] of queries.entries()) {
      palette.open();
      input.value = query;
      await input.fire('input');
      const [row] = dialog.descendants('palette-result');
      const [title, detail] = row.children;
      assert.equal(title.textContent, query);
      assert.equal(title.descendants('search-hit').map(hit => hit.textContent).join(' '), query);
      assert.ok(detail.textContent.includes([copy.dark, 'Shift+Mod+R', '0', 'M'][i] ?? 'Markdown'));
      await key(input, 'Enter');
      assert.equal(dialog.open, false);
    }
    assert.deepEqual(calls, ['theme', 'review', 'fit', 'minimap', 'outline', 'summary', 'brief']);
  }
});

test('palette filters and ranks commands, boards, enabled workbenches and Rust hits', () => {
  assert.deepEqual(paletteResults(entries(), [], 'timer', labels).map(entry => entry.id), ['timer']);
  assert.deepEqual(paletteResults(entries(), [], 'workbench timer', labels).map(entry => entry.id), ['timer']);
  assert.deepEqual(paletteResults(entries(), [], 'qUaNtUm', labels).map(entry => entry.id), ['b']);
  const ranked = paletteResults(entries(), remote, 'quantum', labels);
  assert.deepEqual(ranked.map(entry => entry.type), ['canvas', 'hit', 'hit']);
  assert.equal(ranked[1].hit.target_id, 'card');
  assert.equal(ranked[2].hit.item_id, 'mark1');
  assert.deepEqual(paletteResults(entries(), [], 'new sticky', labels).map(entry => entry.id), ['sticky']);
});

test('palette captures both shortcuts, navigates with arrows and dispatches commands, canvases, plugins, and hits', async () => {
  setupDocument();
  const dialog = new Element('dialog');
  const opener = new Element('button');
  opener.focus();
  const calls = [];
  const requests = [];
  const palette = createPalette({ dialog, text: t, labels, entries, delay: 0,
    request: async path => {
      requests.push(path);
      return new URL(path, 'http://localhost').searchParams.get('q') === 'quantum' ? remote : [];
    },
    actions: Object.fromEntries(['command', 'canvas', 'plugin', 'hit'].map(type => [type, id => calls.push([type, id])])),
  });
  const [input] = dialog.all('input');
  const [list] = dialog.all('div').filter(element => element.id === 'palette-results');
  const chosen = () => list.children.find(row => row.attributes.get('aria-selected') === 'true');
  const query = async text => {
    input.value = text;
    await input.fire('input');
    await tick();
  };

  assert.equal((await key(opener, 'k', { metaKey: true })).defaultPrevented, true);
  assert.equal(document.activeElement, input);
  await key(input, 'ArrowDown');
  assert.equal(chosen().children[0].textContent, 'Switch to dark');
  await key(input, 'ArrowUp');
  await key(input, 'Enter', { isComposing: true });
  assert.equal(palette.isOpen, true);
  await key(input, 'Enter');
  assert.deepEqual(calls.shift(), ['command', 'sticky']);
  assert.equal(document.activeElement, opener);

  await key(opener, 'K', { ctrlKey: true });
  await query('quantum');
  assert.equal(chosen().children[0].textContent, 'Quantum notes');
  const hits = node => node.all('mark').map(mark => [mark.className, mark.textContent]);
  assert.deepEqual(list.all('strong').map(hits), [[['search-hit', 'Quantum']], [['search-hit', 'QUANTUM']], []]);
  assert.deepEqual(hits(list.all('small')[1]), [['search-hit', 'Quantum']]);
  const [snippet] = list.all('span').filter(node => node.className === 'search-snippet');
  assert.equal(snippet.textContent, remote[0].snippet);
  assert.deepEqual(hits(snippet), [['search-hit', 'Quantum'], ['search-hit', 'quantum']]);
  assert.equal(list.all('script').length, 0);
  await key(input, 'Enter');
  assert.deepEqual(calls.shift(), ['canvas', 'b']);

  palette.open();
  await query('timer');
  await key(input, 'Enter');
  assert.deepEqual(calls.shift(), ['plugin', 'timer']);

  palette.open();
  await query('quantum');
  await key(input, 'ArrowDown');
  assert.equal(chosen().scrolled, true);
  await key(input, 'ArrowDown');
  await key(input, 'Enter');
  assert.deepEqual(calls.shift(), ['hit', remote[1]]);

  palette.open();
  await key(input, 'Escape');
  assert.equal(palette.isOpen, false);
  assert.equal(document.activeElement, opener);
  assert.deepEqual(requests.map(path => new URL(path, 'http://localhost').searchParams.get('q')), ['quantum', 'timer', 'quantum']);
  assert.deepEqual(calls, []);
});

test('a late search response cannot replace results for a newer query', async () => {
  setupDocument();
  const dialog = new Element('dialog');
  const responses = new Map();
  const pending = new Map();
  const requested = query => new Promise(resolve => pending.set(query, resolve));
  const first = requested('quantum');
  const second = requested('timer');
  const palette = createPalette({ dialog, text: t, labels, entries, delay: 0, actions: {},
    request: path => new Promise(resolve => {
      const query = new URL(path, 'http://localhost').searchParams.get('q');
      responses.set(query, resolve);
      pending.get(query)?.();
    }),
  });
  palette.open();
  const [input] = dialog.all('input');
  input.value = 'quantum';
  await input.fire('input');
  await first;
  input.value = 'timer';
  await input.fire('input');
  await second;
  responses.get('timer')([]);
  responses.get('quantum')(remote);
  await tick();
  const selected = dialog.all('button').find(row => row.attributes.get('aria-selected') === 'true');
  assert.equal(selected.children[0].textContent, 'Timer workbench');
  assert.deepEqual(dialog.all('mark').map(mark => mark.textContent), ['Timer']);
});

test('card link sidebar renders outgoing and backlinks and uses real request shapes for jump, add and remove', async () => {
  setupDocument();
  const text = linkWords.zh;
  const a = { id: 'a', canvas_id: 'board-1', canvas_title: '起点', title: '源卡片' };
  const b = { id: 'b', canvas_id: 'board-2', canvas_title: '二号画板', title: '出向卡片' };
  const c = { id: 'c', canvas_id: 'board-3', canvas_title: '三号画板', title: '入向卡片' };
  const d = { id: 'd', canvas_id: 'board-4', canvas_title: '四号画板', title: '量子材料' };
  let links = [
    { id: 'out', from: a, to: b, kind: 'supports', explanation: '支持理由' },
    { id: 'in', from: c, to: a, kind: 'related_to' },
  ];
  const calls = [];
  const find = (root, tag, label) => root.all(tag).find(node => node.childNodes[0]?.textContent === label);
  const panel = cardLinks({ cardId: a.id, text, labels: { ...words.zh, searchLoading: t.loading, searchFailed: t.failed },
    delay: 0, isCurrent: () => true,
    locate: (...args) => calls.push(['locate', ...args]),
    onChange: () => calls.push(['refresh board']),
    request: async (path, body, method) => {
      calls.push([path, body, method]);
      if (path.startsWith('/api/links?')) return links;
      if (path.startsWith('/api/search?')) return [a, d].map(card => ({ ...card, target_id: card.id }));
      if (method === 'DELETE') links = links.filter(link => link.id !== body.id);
      else links.push({ id: 'new', from: a, to: d, kind: body.kind, explanation: body.explanation });
      return { changed: true };
    },
  });
  await panel.load();
  const groups = panel.root.all('section');
  assert.deepEqual(groups.map(group => group.children[0].textContent), [text.outgoing + ' · 1', text.incoming + ' · 1']);
  await find(groups[0], 'button', b.title).fire('click');
  await find(groups[1], 'button', c.title).fire('click');

  await find(panel.root, 'button', text.add).fire('click');
  const [input, reason] = panel.root.all('input');
  input.value = '量子';
  await input.fire('input');
  await tick();
  assert.equal(find(panel.root, 'button', a.title), undefined);
  await find(panel.root, 'button', d.title).fire('click');
  const [kind] = panel.root.all('select');
  kind.value = 'supports';
  reason.value = '对照实验';
  await panel.root.all('form')[0].fire('submit');
  assert.ok(find(panel.root.all('section')[0], 'button', d.title));
  await find(panel.root.all('section')[1], 'button', text.remove).fire('click');
  assert.equal(find(panel.root, 'button', c.title), undefined);

  const search = new URL(calls.find(([path]) => path.startsWith('/api/search?'))[0], 'http://localhost');
  assert.equal(search.searchParams.get('q'), '量子');
  assert.equal(search.searchParams.get('kind'), 'card');
  assert.deepEqual(calls.filter(([path]) => !path.includes('?')), [
    ['locate', 'b', 'board-2'], ['locate', 'c', 'board-3'],
    ['/api/links', { from_id: 'a', to_id: 'd', kind: 'supports', explanation: '对照实验' }, undefined],
    ['refresh board'], ['/api/links', { id: 'in' }, 'DELETE'], ['refresh board'],
  ]);
});

test('search and link operations call the window-authorized Tauri commands', async () => {
  const invokes = [];
  window.__atlasCommandKey = 'trusted-window';
  window.__TAURI__ = { core: { invoke: async (...args) => {
    invokes.push(args);
    return { status: 200, body: '[]' };
  } } };
  const { request } = await import('../transport.js?phase6-native');
  await request('/api/search?q=Quantum+%E9%87%8F%E5%AD%90&limit=30&kind=card');
  await request('/api/links?card_id=card%2Fa');
  await request('/api/links', { from_id: 'a', to_id: 'b' });
  await request('/api/links', { id: 'relation' }, 'DELETE');
  const guard = { headers: { 'X-Atlas-Window': 'trusted-window' } };
  assert.deepEqual(invokes, [
    ['search_workspace', { query: 'q=Quantum+%E9%87%8F%E5%AD%90&limit=30&kind=card' }, guard],
    ['list_card_links', { query: 'card_id=card%2Fa' }, guard],
    ['connect_cards', { body: '{"from_id":"a","to_id":"b"}' }, guard],
    ['disconnect_card_link', { body: '{"id":"relation"}' }, guard],
  ]);
});
