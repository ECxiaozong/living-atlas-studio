import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { sidebarPlugins, createWorkbenches } from '../workbench.js';
import { hostTheme } from '../theme.js';
import { widgetMessage, words } from '../logic.js';
import { exportChoices, bindExport } from '../export-menu.js';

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

test('offline share switches palettes, dims non-matches and flies to the clicked review target', () => {
  const node = (fields = {}) => ({
    listeners: {}, attributes: {}, dataset: {}, style: {}, hidden: false,
    classList: { toggle(key, value) { this[key] = value; } },
    setAttribute(key, value) { this.attributes[key] = value; },
    removeAttribute(key) { delete this.attributes[key]; },
    addEventListener(type, fn) { this.listeners[type] = fn; },
    ...fields,
  });
  const eligible = node({ dataset: { status: 'pending core' }, offsetLeft: 200, offsetTop: 350, offsetWidth: 300, offsetHeight: 150 });
  const other = node({ dataset: { status: 'risk' } });
  const all = node({ dataset: { filter: 'all', matchLabel: '2 张卡片' } });
  const pending = node({ dataset: { filter: 'pending', matchLabel: '1 张卡片' } });
  const nodes = Object.fromEntries(['aside', 'output', '#fit', '#menu', '#status-count', '#annotations',
    '#show-resolved', '#close', '#search', 'dialog'].map(key => [key, node()]));
  Object.assign(nodes, {
    '#viewport': node({ clientWidth: 800, clientHeight: 600 }),
    '#world': node({ offsetWidth: 1000, offsetHeight: 1000, querySelectorAll: () => [eligible, other], querySelector: () => null }),
    '#theme-toggle': node({ dataset: { darkLabel: '切换到暖夜深色', lightLabel: '切换到暖羊皮纸' } }),
    '#status-filters': node({ querySelectorAll: () => [all, pending] }),
  });
  const root = node();
  const context = {
    document: node({ querySelector: key => nodes[key], querySelectorAll: () => [],
      documentElement: root, hidden: false, getElementById: id => id === 'atlas-card-1' ? eligible : null }),
    location: { hash: '' },
    window: node(), performance: { now: () => 0 }, cancelAnimationFrame: () => {},
    matchMedia: () => ({ matches: true }), requestAnimationFrame: () => assert.fail('reduced motion'),
  };
  runInNewContext(readFileSync(new URL('../../crates/atlas-core/src/board_share/view.js', import.meta.url), 'utf8'), context);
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
  context.document.listeners.click({ target: { closest: () => link }, preventDefault: () => { prevented = true; } });
  assert.equal(prevented, true);
  assert.notEqual(nodes['#world'].style.transform, prior);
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
