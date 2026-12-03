import test from 'node:test';
import assert from 'node:assert/strict';
import { words } from '../logic.js';

class Element {
  constructor(tag) {
    this.tag = tag;
    this.children = [];
    this.listeners = new Map();
    this.attributes = new Map();
    this.value = '';
    this.textContent = '';
    this.disabled = false;
  }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  setAttribute(name, value) { this.attributes.set(name, value); }
  addEventListener(name, fn) { this.listeners.set(name, fn); }
  async fire(name) {
    if (!this.disabled) await this.listeners.get(name)?.({ preventDefault() {} });
  }
  all(predicate) {
    return this.children.flatMap(child => [
      ...(predicate(child) ? [child] : []),
      ...child.all(predicate),
    ]);
  }
  querySelectorAll(tag) { return this.all(child => child.tag === tag); }
  get text() { return [this.textContent, ...this.children.map(child => child.text)].join(' '); }
}

globalThis.window = {};
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Studio test' }, configurable: true });
globalThis.location = { protocol: 'http:' };
globalThis.document = { createElement: tag => new Element(tag) };
const { historyDrawer } = await import('../history.js');
const { templatePicker } = await import('../templates.js');

function button(text, action, className) {
  const result = new Element('button');
  result.textContent = text;
  result.className = className;
  if (action) result.addEventListener('click', action);
  return result;
}

const flush = () => new Promise(resolve => setImmediate(resolve));
const buttons = (root, text) => root.all(node => node.tag === 'button' && node.textContent === text);

const batch = { id: 'b/中', summary: 'Sync board', applied_at: '2026-12-02T14:30:00Z', status: 'applied', can_rollback: true };
const diff = {
  addedCards: [],
  removedCards: [{ id: 'removed', canvasID: 'canvas', title: 'Removed card', canLocate: false }],
  modifiedCards: [{
    card: { id: 'card', canvasID: 'canvas', title: 'Revised card', canLocate: true },
    title: { before: 'Before', after: 'Revised card' },
    statusTags: { before: [], after: [{ name: '风险', color: 'terracotta' }] },
    movement: { before: { x: 1, y: 2 }, after: { x: 3, y: 4 } },
    body: { addedCount: 1, removedCount: 1, lines: [
      { kind: 'removed', number: 1, text: 'old' },
      { kind: 'added', number: 1, text: '<script>new</script>' },
    ] },
  }],
  addedRegions: [], removedRegions: [], renamedRegions: [],
  addedEdges: [], removedEdges: [],
};

test('history drawer renders diffs, locates visible cards and requires confirmation before rollback', async () => {
  const t = words.en;
  const calls = [];
  let rolledBack = false;
  const { root, setBoard } = historyDrawer({
    t, button, locale: 'en', isCurrent: () => true,
    locate: (...args) => calls.push(args), refreshBoard: async () => calls.push('refresh'),
    request: async (path, body) => {
      calls.push([path, body]);
      if (path === '/api/batches') {
        return { batches: [rolledBack ? { ...batch, status: 'rolled_back', can_rollback: false } : batch] };
      }
      if (path === '/api/diff?batch=b%2F%E4%B8%AD') return diff;
      assert.equal(path, '/api/batches/rollback');
      assert.deepEqual(body, { batch_id: batch.id });
      rolledBack = true;
    },
  });
  setBoard({ canvas: { id: 'canvas' }, cards: [{ id: 'card' }], regions: [] });
  await flush();
  assert.match(root.text, /Sync board/);
  const toggle = () => root.all(node => node.className === 'history-toggle')[0];
  await toggle().fire('click');
  assert.equal(toggle().attributes.get('aria-expanded'), 'true');
  assert.match(root.text, /Edited cards.*Before → Revised card/);
  assert.match(root.text, /Risk/);
  assert.match(root.text, /\(1\.0, 2\.0\) → \(3\.0, 4\.0\)/);
  assert.match(root.text, /<script>new<\/script>/);
  assert.equal(root.querySelectorAll('script').length, 0);
  assert.match(root.text, /Removed card/);
  assert.equal(buttons(root, 'Removed card').length, 0);
  await buttons(root, 'Revised card')[0].fire('click');
  assert.ok(calls.some(entry => Array.isArray(entry) && entry.join() === 'card,canvas'));
  await buttons(root, t.rollback)[0].fire('click');
  assert.match(root.text, /Roll back this change\?/);
  assert.equal(rolledBack, false);
  await buttons(root, t.cancel)[0].fire('click');
  assert.equal(rolledBack, false);
  await buttons(root, t.rollback)[0].fire('click');
  await buttons(root, t.rollback)[0].fire('click');
  assert.ok(calls.includes('refresh'));
  assert.match(root.text, /Rolled back/);
  await toggle().fire('click');
  assert.equal(buttons(root, t.rollback).length, 0);
});

test('rollback conflict leaves the diff visible and does not refresh the canvas', async () => {
  const t = words.zh;
  const { root } = historyDrawer({
    t, button, locale: 'zh', isCurrent: () => true,
    locate: () => {}, refreshBoard: () => assert.fail('no changes were applied'),
    request: async path => {
      if (path === '/api/batches') return { batches: [batch] };
      if (path.startsWith('/api/diff?')) return diff;
      throw Object.assign(new Error(), { status: 409 });
    },
  });
  await flush();
  await root.all(node => node.className === 'history-toggle')[0].fire('click');
  await buttons(root, t.rollback)[0].fire('click');
  await buttons(root, t.rollback)[0].fire('click');
  assert.ok(root.text.includes(t.rollbackConflict));
  assert.match(root.text, /Revised card/);
});

test('template picker loads its gallery and creates the selected template in the requested language', async () => {
  const t = words.en;
  const calls = [];
  const templates = [
    { id: 'system-design', title: { en: 'System Design', zh: '系统设计' }, description: { en: 'Architecture', zh: '架构' } },
    { id: 'product-spec', title: { en: 'Product Spec', zh: '产品规格' }, description: { en: 'Scope', zh: '范围' } },
  ];
  const picker = templatePicker({
    t, button, locale: 'en', isCurrent: () => true,
    request: async (...args) => {
      calls.push(args);
      return args[0] === '/api/templates' ? { templates } : { canvas_id: 'new-canvas' };
    },
    created: async id => calls.push(['focus', id]),
  });
  await flush();
  assert.match(picker.text, /System Design.*Architecture.*Product Spec/);
  assert.equal(buttons(picker, t.createBoard)[0].disabled, true);
  const options = picker.all(node => node.type === 'radio');
  assert.deepEqual(options.map(option => option.value), ['system-design', 'product-spec']);
  options[1].checked = true;
  await options[1].fire('change');
  const title = picker.all(node => node.name === 'title')[0];
  assert.equal(title.value, 'Product Spec');
  const language = picker.all(node => node.name === 'language')[0];
  language.value = 'zh';
  await language.fire('change');
  assert.equal(title.value, '产品规格');
  title.value = 'Release scope';
  await picker.fire('submit');
  assert.deepEqual(calls, [
    ['/api/templates'],
    ['/api/boards/create', { template: 'product-spec', title: 'Release scope', lang: 'zh' }],
    ['focus', 'new-canvas'],
  ]);
  await picker.fire('submit');
  assert.equal(calls.length, 3);
});

test('history and template requests use authorized Tauri commands', async () => {
  const calls = [];
  globalThis.window = {
    __atlasCommandKey: 'atlas-window',
    __TAURI__: { core: { invoke: async (...args) => {
      calls.push(args);
      return { status: 200, body: '{}' };
    } } },
  };
  try {
    const { request } = await import('../transport.js?phase4-native');
    await request('/api/batches?limit=12');
    await request('/api/diff?since=b%20id&board=board');
    await request('/api/batches/rollback', { batch_id: 'old' });
    await request('/api/templates');
    await request('/api/boards/create', { template: 'system-design', title: 'Review', lang: 'en' });
    assert.deepEqual(calls.map(([command]) => command), [
      'atlas_list_batches', 'atlas_board_diff', 'atlas_rollback_batch',
      'atlas_list_templates', 'atlas_create_board_from_template',
    ]);
    assert.deepEqual(calls[0][1], { limit: 12 });
    assert.deepEqual(calls[1][1], { query: 'since=b%20id&board=board' });
    assert.deepEqual(JSON.parse(calls[2][1].body), { batch_id: 'old' });
    assert.ok(calls.every(([, , options]) => options.headers['X-Atlas-Window'] === 'atlas-window'));
  } finally { globalThis.window = {}; }
});
