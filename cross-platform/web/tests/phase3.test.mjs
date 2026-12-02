import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { sidebarPlugins, createWorkbenches } from '../workbench.js';
import { hostTheme } from '../theme.js';
import { widgetMessage, words } from '../logic.js';
import { exportChoices, bindExport } from '../export-menu.js';
import { Element, makeDocument } from './editor-dom.mjs';

const plugin = (id, sidebar, enabled = true) => ({ id, enabled, widget: { entry: 'index.html', sidebar } });

test('enabled sidebar plugins register independent workspaces and keep their frames and theme across navigation', () => {
  const persistent = plugin('atlas-meeting-timer', { supported: true, keepAlive: true });
  const ephemeral = plugin('ephemeral', { supported: true, keepAlive: false });
  const disabled = plugin('disabled', { supported: true }, false);
  const sheetOnly = plugin('sheet', { supported: false });
  assert.deepEqual(sidebarPlugins([persistent, disabled, sheetOnly, ephemeral]), [persistent, ephemeral]);
  const removed = [];
  const mounts = [];
  const manager = createWorkbenches((plugin, card) => {
    const received = [];
    const contentWindow = { postMessage: (data, target) => received.push([data, target]) };
    const session = { plugin, card, mount: { contentWindow }, presentation: 'workspace', binding: plugin.id,
      context: { presentation: 'workspace', params: {} }, received, remaining: 300 };
    mounts.push(session);
    return session;
  }, session => removed.push(session), (session, shown) => { session.visible = shown; });
  const first = manager.open(persistent);
  first.remaining = 119;
  assert.equal(first.presentation, 'workspace');
  manager.leave();
  assert.equal(manager.active, null);
  assert.equal(first.visible, false);
  const dark = hostTheme('dark', false);
  manager.theme(dark);
  const [[packet, origin]] = first.received;
  assert.equal(origin, '*');
  assert.equal(packet.atlasHost.type, 'contextChanged');
  assert.equal(packet.atlasHost.hostTheme.appearance, 'dark');
  assert.equal(packet.atlasHost.presentation, 'workspace');
  const next = manager.open(ephemeral);
  assert.equal(next.visible, true);
  assert.equal(manager.open(persistent), first);
  assert.equal(first.visible, true);
  assert.equal(first.remaining, 119);
  assert.deepEqual(removed, [next]);
  assert.equal(mounts.length, 2);
  assert.equal(manager.receive(first.mount.contentWindow), first);
  assert.equal(widgetMessage({ source: {}, data: { protocol: 'atlas-widget-v1', type: 'ready' } }, first.mount.contentWindow), null);
  manager.reconcile([{ ...persistent, enabled: false }]);
  assert.equal(manager.active, null);
  assert.equal(manager.owns(first), false);
});

test('export menu requests the selected canvas as HTML while keeping both Markdown actions', async () => {
  const choices = exportChoices(words.zh, 'review & notes');
  assert.deepEqual(choices.map(({ filename }) => filename), ['living-atlas.html', 'living-atlas.md', 'living-atlas-obsidian-vault.zip', 'meeting-action-brief.md']);
  const operations = [];
  await bindExport(choices[0], {
    close: () => operations.push('close'),
    request: async path => { operations.push(path); return '<!doctype html>'; },
    save: async (...args) => operations.push(args),
    fail: () => assert.fail('export should succeed'),
  })();
  assert.deepEqual(operations, ['close', '/api/export?format=html&canvas=review%20%26%20notes',
    ['<!doctype html>', 'text/html;charset=utf-8', 'living-atlas.html']]);
  const failures = [];
  await bindExport(choices[0], {
    close: () => {},
    request: async () => { throw new Error('offline'); },
    save: () => assert.fail('export should stop after a failed request'),
    fail: () => failures.push(true),
  })();
  assert.deepEqual(failures, [true]);
});

const shareScript = readFileSync(new URL('../../crates/atlas-core/src/board_share/view.js', import.meta.url), 'utf8');

test('offline pager uses both export palettes, tabular digits and touch-sized buttons', () => {
  const css = readFileSync(new URL('../../crates/atlas-core/src/board_share/style.css', import.meta.url), 'utf8');
  const palettes = [':root', ':root[data-theme="dark"]'].map(selector => css.split(selector + '{')[1].split('}')[0]);
  const pagerRules = [...css.matchAll(/#reader-(?:pager|pos)[^{]*\{([^}]+)\}/g)].map(match => match[1]);
  for (const rule of pagerRules) {
    for (const [, token] of rule.matchAll(/(?:^|;)\s*(?:color|background|border(?:-top|-color)?):([^;}]+)/g)) {
      const color = token.match(/var\((--[\w-]+)\)$/);
      assert.ok(color, token);
      assert.ok(palettes.every(palette => palette.includes(color[1] + ':')), color[1]);
    }
  }
  assert.match(css, /#reader-pos\s*\{[^}]*font-variant-numeric:\s*tabular-nums/);
  assert.match(css, /@media\s*\(pointer:\s*coarse\),\s*\(max-width:\s*760px\)\s*\{\s*#reader-pager button\s*\{[^}]*min-height:\s*44px/);
});

function offlineShare(extraCards = []) {
  const node = (fields = {}) => ({
    listeners: {}, attributes: {}, dataset: {}, style: {}, hidden: false,
    classList: {
      toggle(key, value) { this[key] = value; },
      add(key) { this[key] = true; },
      remove(key) { delete this[key]; },
    },
    setAttribute(key, value) { this.attributes[key] = value; },
    removeAttribute(key) { delete this.attributes[key]; },
    addEventListener(type, fn) { this.listeners[type] = fn; },
    click() { if (!this.disabled) this.onclick({ target: this }); },
    focus() { document.activeElement = this; },
    blur() { document.activeElement = null; },
    closest() { return null; },
    ...fields,
  });
  const card = (status, title, body, id, x, y) => node({
    id, dataset: { status }, querySelector: () => ({ textContent: title }),
    children: [{ matches: () => false, innerText: body, cloneNode: () => body }],
    matches(selectors) { return selectors.split(', ').some(s => this.classList[s.slice(1)]); },
    style: { left: x + 'px', top: y + 'px' },
    offsetLeft: x, offsetTop: y, offsetWidth: 300, offsetHeight: 150,
  });
  const eligible = card('pending core', '<b>C++ Atlas</b>', '纸面设计', 'atlas-card-1', 200, 350);
  const other = card('risk', 'Notes', 'ATLAS references', 'atlas-card-2', 20, 400);
  const cards = [eligible, other, ...extraCards.map(args => card(...args))];
  const region = node({ querySelector: () => ({ textContent: 'Field <notes>' }) });
  const all = node({ dataset: { filter: 'all', matchLabel: '2 张卡片' } });
  const pending = node({ dataset: { filter: 'pending', matchLabel: '1 张卡片' } });
  const nodes = Object.fromEntries(['aside', 'output', '#fit', '#menu', '#status-count', '#annotations',
    '#show-resolved', '#close', '#card-search', '#search-results', 'nav',
    '#reader-prev', '#reader-next', '#reader-pos', '#reader-pager'].map(key => [key, node()]));
  Object.assign(nodes, {
    dialog: node({
      showModal() { assert.ok(!this.open); this.open = true; },
      close() { this.open = false; this.listeners.close(); },
    }),
    '#reader': Object.assign(new Element('div'), {
      querySelectorAll(selectors) {
        return this.children.filter(child => selectors.split(', ').includes(child.tag));
      },
    }),
    '#reader-toc': new Element('nav'),
    '#viewport': node({ clientWidth: 800, clientHeight: 600 }),
    '#world': node({ offsetWidth: 1000, offsetHeight: 1000, querySelectorAll: () => cards,
      querySelector: () => cards.find(c => 'data-located' in c.attributes) }),
    '#theme-toggle': node({ dataset: { darkLabel: '切换到暖夜深色', lightLabel: '切换到暖羊皮纸' } }),
    '#status-filters': node({ querySelectorAll: () => [all, pending] }),
    '#search-count': node({ dataset: { one: '1 match', many: '{n} matches', empty: 'No matching cards' } }),
    '#search-list': new Element('div'),
  });
  Object.defineProperties(nodes['#search-list'], {
    childElementCount: { get() { return this.children.length; } },
    firstElementChild: { get() { return this.children[0]; } },
  });
  const root = node();
  const document = node({ ...makeDocument(), createElement: tag => Object.assign(new Element(tag), { dataset: {}, click() { this.onclick(); } }),
    querySelector: key => key === 'article.active' ? cards.find(c => c.classList.active) : nodes[key], querySelectorAll: () => [],
    documentElement: root, hidden: false,
    getElementById: id => id === 'atlas-region-field' ? region : cards.find(c => c.id === id) });
  const motion = { matches: true };
  const context = {
    document,
    location: { hash: '' },
    window: node({ getSelection: () => ({ isCollapsed: true }) }), performance: { now: () => 0 }, cancelAnimationFrame: () => {},
    matchMedia: () => motion, requestAnimationFrame: () => assert.fail('reduced motion'),
  };
  runInNewContext(shareScript, context);
  return { nodes, document, window: context.window, cards, region, eligible, other, all, pending, root, motion };
}

test('offline heading pills follow the current body, respect reduced motion and omit the card title', () => {
  const { nodes, eligible, other, motion } = offlineShare();
  const jumps = [];
  function heading(tag, label, title = false) {
    return { cloneNode() {
      const el = new Element(tag);
      el.tagName = tag.toUpperCase();
      el.textContent = label;
      el.closest = selector => title && selector === '.card-head';
      el.scrollIntoView = ({ behavior, block }) => jumps.push([label, behavior, block]);
      return el;
    } };
  }
  const short = [heading('h3', 'Card title', true), heading('h1', 'One'), heading('h2', 'Two'),
    heading('h2', '  '), heading('h4', 'Aside')];
  eligible.children = short;
  other.children = [...short, heading('h3', '<Three>')];
  const toc = nodes['#reader-toc'];
  eligible.click();
  assert.equal(toc.hidden, true);
  assert.equal(toc.children.length, 0);
  nodes['#reader-next'].click();
  assert.equal(toc.hidden, false);
  assert.deepEqual(toc.children.map(p => [p.tag, p.className, p.dataset.level, p.textContent, p.children.length]), [
    ['button', 'reader-toc-pill', '1', 'One', 0], ['button', 'reader-toc-pill', '2', 'Two', 0],
    ['button', 'reader-toc-pill', '3', '<Three>', 0],
  ]);
  const [first, , third] = toc.children;
  first.click();
  assert.equal(first.getAttribute('aria-current'), 'location');
  motion.matches = false;
  third.click();
  assert.equal(first.getAttribute('aria-current'), undefined);
  assert.equal(third.getAttribute('aria-current'), 'location');
  assert.deepEqual(jumps, [['One', 'auto', 'start'], ['<Three>', 'smooth', 'start']]);
  motion.matches = true;
  nodes['#reader-prev'].click();
  assert.equal(toc.hidden, true);
  assert.equal(toc.children.length, 0);
  nodes['#reader-next'].click();
  assert.ok(toc.children.every(p => !p.getAttribute('aria-current')));
  nodes.dialog.close();
  assert.equal(toc.hidden, true);
  assert.equal(toc.children.length, 0);
  assert.ok(!shareScript.includes('inner' + 'HTML'));
});

test('offline reader buttons and brackets page in place in regional reading order', () => {
  const { cards, nodes, document, window, region } = offlineShare([
    ['pending', 'First', 'Opening', 'atlas-card-0', 200, 350],
    ['pending', 'Loose', 'Outside the region', 'atlas-card-3', 300, 350],
  ]);
  const [middle, last, first] = cards;
  middle.dataset.region = last.dataset.region = 'field';
  first.closest = selector => selector === '.region' ? region : null;
  const { dialog, '#reader-pager': pager, '#reader-prev': prev, '#reader-next': next } = nodes;
  const key = (key, target = dialog, fields = {}) => {
    let prevented = false;
    document.listeners.keydown({ key, target, preventDefault() { prevented = true; }, ...fields });
    return prevented;
  };
  function expectPage(card, page, start, end) {
    assert.equal(dialog.open, true);
    assert.equal(pager.hidden, false);
    assert.equal(nodes['#reader'].textContent, card.children[0].innerText);
    assert.equal(nodes['#reader-pos'].textContent, page + ' / 3 · Field <notes>');
    assert.equal(document.querySelector('article.active'), card);
    assert.equal(prev.disabled, start);
    assert.equal(next.disabled, end);
  }
  middle.click();
  expectPage(middle, 2, false, false);
  next.click();
  expectPage(last, 3, false, true);
  assert.equal(last.attributes['data-located'], '');
  assert.equal(key(']'), false);
  prev.click();
  expectPage(middle, 2, false, false);
  assert.equal(key('['), true);
  expectPage(first, 1, true, false);
  assert.equal(key('['), false);
  for (const flag of ['repeat', 'isComposing', 'shiftKey', 'ctrlKey', 'metaKey', 'altKey']) {
    assert.equal(key(']', dialog, { [flag]: true }), false);
  }
  assert.equal(key(']', { closest: selector => selector.includes('textarea') }), false);
  assert.equal(key(']', { isContentEditable: true }), false);
  window.getSelection = () => ({ isCollapsed: false });
  assert.equal(key(']'), false);
  expectPage(first, 1, true, false);
  window.getSelection = () => ({ isCollapsed: true });
  assert.equal(key(']'), true);
  expectPage(middle, 2, false, false);
  assert.equal(middle.attributes['data-located'], '');
  assert.equal(first.attributes['data-located'], undefined);
  nodes['#close'].click();
  assert.equal(nodes['#reader'].textContent, '');
  assert.equal(key(']'), false);
  assert.ok(!shareScript.includes('inner' + 'HTML'));
});

test('offline reader snapshots visible cards on open and hides the pager for standalone reads', () => {
  const { cards, nodes, pending } = offlineShare([
    ['pending', 'Field', 'Atlas paper', 'atlas-card-3', 5, 350],
    ['pending', 'Other', 'Canvas', 'atlas-card-4', 8, 350],
  ]);
  const [loose, statusDim, first, searchDim] = cards;
  first.dataset.region = 'field';
  pending.click();
  const search = nodes['#card-search'];
  search.value = 'Atlas';
  search.oninput();
  assert.ok(searchDim.classList['search-dim']);
  assert.ok(statusDim.classList['status-dim']);
  loose.click();
  assert.equal(nodes['#reader-pos'].textContent, '2 / 2');
  nodes['#reader-prev'].click();
  assert.equal(nodes['#reader'].textContent, 'Atlas paper');
  nodes.dialog.close();
  first.click();
  assert.ok(nodes['#reader-pager'].hidden);
  nodes.dialog.close();
  statusDim.click();
  assert.ok(nodes['#reader-pager'].hidden);
  assert.ok(nodes['#reader-prev'].disabled && nodes['#reader-next'].disabled);
});

test('offline share switches palettes, dims non-matches and flies to the clicked review target', () => {
  const { nodes, document, eligible, other, all, pending, root } = offlineShare();
  pending.onclick();
  assert.equal(eligible.classList['status-match'], true);
  assert.equal(other.classList['status-dim'], true);
  assert.equal(nodes['#status-count'].textContent, '1 张卡片');
  all.onclick();
  assert.equal(other.classList['status-dim'], false);
  const theme = nodes['#theme-toggle'];
  theme.onclick({ currentTarget: theme });
  assert.equal(root.dataset.theme, 'dark');
  assert.equal(theme.attributes['aria-label'], theme.dataset.lightLabel);
  theme.onclick({ currentTarget: theme });
  assert.equal(root.dataset.theme, undefined);
  const prior = nodes['#world'].style.transform;
  nodes['#annotations'].listeners.click({ target: { closest: () => ({ dataset: { target: 'atlas-card-1' } }) } });
  assert.notEqual(nodes['#world'].style.transform, prior);
  assert.equal(eligible.attributes['data-located'], '');
  nodes['#fit'].onclick();
  const link = { hash: '#atlas-card-1' };
  let prevented = false;
  document.listeners.click({ target: { closest: () => link }, preventDefault: () => { prevented = true; } });
  assert.equal(prevented, true);
  assert.notEqual(nodes['#world'].style.transform, prior);
});

test('offline quick-find highlights literal terms and locates cards while preserving status filters and native keys', () => {
  const { nodes, document, eligible, other, pending } = offlineShare();
  const search = nodes['#card-search'], list = nodes['#search-list'], count = nodes['#search-count'];
  const key = (key, target, modifiers = {}) => {
    let prevented = false;
    document.listeners.keydown({ key, target, preventDefault() { prevented = true; }, ...modifiers });
    return prevented;
  };
  const query = value => { search.value = value; search.oninput(); };
  nodes['#menu'].click();
  assert.equal(key('/', eligible), true);
  assert.equal(document.activeElement, search);
  assert.equal(nodes['#menu'].attributes['aria-expanded'], 'true');
  pending.click();
  query('AtLa');
  assert.equal(count.textContent, '2 matches');
  list.children[1].click();
  assert.equal(document.activeElement, other);
  assert.equal(other.attributes['data-located'], '');
  assert.equal(other.classList['status-dim'], true);
  assert.equal(other.classList['search-match'], true);
  const located = nodes['#world'].style.transform;
  assert.equal(key('0', other), true);
  assert.notEqual(nodes['#world'].style.transform, located);

  search.focus();
  query(' 面设   c++ ');
  assert.equal(nodes['#search-results'].hidden, false);
  assert.equal(count.textContent, '1 match');
  const [result] = list.children;
  assert.equal(result.textContent, '<b>C++ Atlas</b>');
  assert.deepEqual(result.children.map(el => [el.tag, el.className, el.textContent]), [['mark', 'search-hit', 'C++']]);
  assert.equal(other.classList['search-dim'], true);
  assert.equal(key('Enter', search, { isComposing: true }), false);
  assert.equal(key('Enter', search), true);
  assert.equal(document.activeElement, eligible);
  search.focus();
  query('absent');
  assert.equal(list.children.length, 0);
  assert.equal(count.textContent, 'No matching cards');
  nodes.dialog.open = true;
  assert.equal(key('Escape', search), false);
  nodes.dialog.open = false;
  assert.equal(key('Escape', search), true);
  assert.equal(search.value, '');
  assert.equal(nodes['#search-results'].hidden, true);
  assert.equal(nodes.nav.hidden, false);
  assert.equal(other.classList['search-dim'], false);
  assert.equal(eligible.classList['search-match'], false);
  assert.equal(other.classList['status-dim'], true);
  assert.equal(key('0', search), false);
  assert.equal(key('Escape', search), true);
  assert.equal(document.activeElement, null);
  assert.equal(key('/', { isContentEditable: true }), false);
  assert.equal(key('0', eligible, { ctrlKey: true }), false);
});

test('Obsidian exports the full workspace as a binary ZIP in both languages and uses native publishing when available', async () => {
  const blob = new Blob([Uint8Array.from([80, 75, 0, 255])], { type: 'application/zip' });
  for (const [locale, label] of [['en', 'Export Obsidian Vault (.zip)'], ['zh', '导出 Obsidian 知识库 (.zip)']]) {
    const choice = exportChoices(words[locale], 'one canvas').find(item => item.label === label);
    const saved = [];
    await bindExport(choice, {
      close() {}, fail: assert.fail,
      request(path) { assert.equal(path, '/api/export/obsidian'); return blob; },
      save(...args) { saved.push(args); },
    })();
    assert.deepEqual(saved, [[blob, 'application/zip', 'living-atlas-obsidian-vault.zip']]);
    let published = 0;
    await bindExport(choice, { request: assert.fail, save: assert.fail, fail: assert.fail,
      close() {}, publishVault() { published++; } })();
    assert.equal(published, 1);
  }
});

test('the ZIP transport preserves binary bytes in HTTP and authorized Tauri requests', async t => {
  const bytes = Uint8Array.from([0x50, 0x4b, 0xff, 0, 0x80]);
  globalThis.window = {};
  globalThis.location = new URL('https://tauri.localhost');
  const path = '/api/export/obsidian';
  t.mock.method(globalThis, 'fetch', async url => {
    assert.equal(url, path);
    return new Response(bytes, { headers: { 'Content-Type': 'application/zip' } });
  });
  const http = await import('../transport.js?http-export-test');
  assert.deepEqual(new Uint8Array(await (await http.request(path)).arrayBuffer()), bytes);
  globalThis.window = {
    __atlasCommandKey: 'test-window',
    __TAURI__: { core: { invoke: async (command, args, options) => {
      assert.equal(command, 'export_obsidian_vault');
      assert.deepEqual(args, {});
      assert.equal(options.headers['X-Atlas-Window'], 'test-window');
      return bytes.buffer;
    } } },
  };
  const shell = await import('../transport.js?native-export-test');
  assert.deepEqual(new Uint8Array(await shell.request(path)), bytes);
});
