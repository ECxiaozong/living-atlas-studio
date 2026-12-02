import test from 'node:test';
import assert from 'node:assert/strict';
import { applyTag, words } from '../logic.js';
globalThis.window = {};
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Studio test' }, configurable: true });
globalThis.location = { protocol: 'http:' };
const { cameraController, pinchCamera } = await import('../canvas.js');
const { reviewHub } = await import('../review-hub.js');

const worldPoint = (camera, x, y) => ({ x: (x - camera.x) / camera.zoom, y: (y - camera.y) / camera.zoom });

test('pinch keeps the midpoint anchored during scale and translation', () => {
  const pose = { x: 20, y: -48, zoom: 0.75 };
  const transformed = pinchCamera(pose, { x: 30, y: 50 }, { x: 70, y: 50 }, { x: 10, y: 24 }, { x: 130, y: 24 });
  assert.equal(transformed.zoom, 2.25);
  assert.deepEqual(worldPoint(transformed, 70, 24), worldPoint(pose, 50, 50));
});

test('pinch clamps zoom while preserving the anchor and handles coincident contacts', () => {
  const a = { x: -50, y: 10 };
  const b = { x: 50, y: 10 };
  const pose = { x: 0, y: 10, zoom: 1 };
  const far = pinchCamera(pose, a, b, { x: -900, y: -30 }, { x: 1100, y: -30 });
  assert.equal(far.zoom, 2.5);
  assert.deepEqual(worldPoint(far, 100, -30), { x: 0, y: 0 });
  const near = pinchCamera(pose, a, b, { x: 4, y: 12 }, { x: 5, y: 12 });
  assert.equal(near.zoom, 0.08);
  assert.deepEqual(worldPoint(near, 4.5, 12), { x: 0, y: 0 });
  assert.deepEqual(pinchCamera(pose, a, a, a, b), { x: 50, y: 10, zoom: 1 });
});

class Element {
  constructor(tag) {
    this.tag = tag;
    this.children = [];
    this.listeners = new Map();
    this.attributes = new Map();
    this.style = new Map();
    this.style.setProperty = this.style.set.bind(this.style);
    this.dataset = {};
    this.textContent = '';
    this.disabled = false;
    this.hidden = false;
    this.classList = { add() {}, remove() {} };
    this.captures = new Set();
  }
  get firstChild() { return this.children[0]; }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  setAttribute(name, value) { this.attributes.set(name, value); }
  addEventListener(name, fn) { this.listeners.set(name, fn); }
  async fire(name, event = {}) {
    if (!this.disabled) await this.listeners.get(name)?.(event);
  }
  querySelectorAll(tag) {
    return this.children.flatMap(child => [
      ...(child.tag === tag ? [child] : []), ...child.querySelectorAll(tag),
    ]);
  }
  get text() { return this.hidden ? '' : [this.textContent, ...this.children.map(child => child.text)].join(' '); }
  getBoundingClientRect() { return { left: 10, top: 20 }; }
  setPointerCapture(id) { this.captures.add(id); }
  hasPointerCapture(id) { return this.captures.has(id); }
}

globalThis.document = { createElement: tag => new Element(tag) };
function button(text, action, className) {
  const control = new Element('button');
  control.textContent = text;
  control.className = className;
  if (action) control.addEventListener('click', action);
  return control;
}

test('pointer gestures transition from pan to pinch and back with no release jump', async () => {
  const view = new Element('div');
  const world = new Element('div');
  globalThis.window = new Element('window');
  globalThis.requestAnimationFrame = () => 1;
  globalThis.cancelAnimationFrame = () => {};
  const controller = cameraController(view, world, () => {});
  const target = { closest: () => null };
  const touch = (pointerId, clientX, clientY) => ({ pointerId, clientX, clientY, target, button: 0, pointerType: 'touch' });
  await view.fire('pointerdown', touch(1, 40, 50));
  await view.fire('pointermove', touch(1, 60, 50));
  assert.deepEqual(controller.get(), { x: 44, y: 28, zoom: 0.85 });
  await view.fire('pointerdown', touch(2, 100, 50));
  await view.fire('pointerdown', touch(3, 250, 65));
  await view.fire('pointermove', touch(3, 125, 45));
  assert.equal(controller.get().zoom, 0.85);
  const initial = controller.get();
  await view.fire('pointermove', touch(2, 140, 60));
  const afterPinch = controller.get();
  assert.equal(afterPinch.zoom, 0.85 * Math.hypot(80, 10) / 40);
  assert.deepEqual(afterPinch, pinchCamera(initial, { x: 90, y: 30 }, { x: 50, y: 30 }, { x: 130, y: 40 }, { x: 50, y: 30 }));
  await window.fire('pointerup', { pointerId: 2 });
  await view.fire('pointermove', touch(1, 65, 57));
  assert.deepEqual(controller.get(), { x: afterPinch.x + 5, y: afterPinch.y + 7, zoom: afterPinch.zoom });
  await window.fire('pointercancel', { pointerId: 1 });
  await view.fire('pointermove', touch(1, 40, 30));
  assert.equal(controller.get().x, afterPinch.x + 5);
});

test('review hub locates decisions, reviews, stickers and findings, and writes the two review actions', async () => {
  const t = words.zh;
  const card = { id: 'a', title: 'Reader protocol', region_title: 'Integration', status: '待定',
    tags: [{ name: '待定', color: 'ochre' }, { name: '核心', color: 'ocean' }] };
  const mark = { id: 'm', target_id: 'a', target_title: 'Reader protocol', canvas_id: 'a/b', note: 'Check timeouts',
    kind: 'question', anchor: { x: '12' } };
  const report = {
    status_counts: { total: 3, 核心: 1, 已定稿: 0, 待定: 1, 风险: 0, 砍项: 1, 无状态: 1 },
    pending_and_risk_cards: [card], unresolved_marks: [mark],
    sketch_annotations: [
      { id: 's', text: 'Sketch note', target_card_id: 'b', target_card_title: 'Storage' },
      { id: 'free', text: 'Free note' },
    ],
    findings: [
      { kind: 'overlapping_cards', title: 'Reader protocol', target_id: 'a', target_kind: 'card', related_card_id: 'b', related_card_title: 'Storage' },
      { kind: 'empty_region', title: 'Empty group', target_id: 'r', target_kind: 'region' },
      { kind: 'orphaned_mark', title: 'Deleted', target_id: 'deleted', note: 'Old review' },
    ],
  };
  const calls = [];
  const hub = reviewHub({
    t, button,
    locate: (...args) => calls.push(['locate', ...args]),
    openAnchor: item => calls.push(['anchor', item.anchor]),
    finalize: async (item, tag) => {
      calls.push(['finalize', item.id, tag.name]);
      card.tags = applyTag(item.tags, tag);
      report.pending_and_risk_cards = [];
      report.status_counts.待定 = 0;
      report.status_counts.已定稿 = 1;
      return true;
    },
    refreshBoard: async id => calls.push(['refresh', id]),
    request: async (path, body) => {
      calls.push([path, body]);
      if (path === '/api/doctor?canvas=a%2Fb') return structuredClone(report);
      assert.equal(path, '/api/marks/resolve');
      assert.deepEqual(body, { id: 'm' });
      report.unresolved_marks = [];
    },
  });
  const find = title => hub.root.querySelectorAll('button').find(control => control.textContent === title);
  const click = title => find(title).fire('click');
  await hub.refresh('a/b');
  assert.match(hub.root.text, /共 3 张卡片/);
  assert.match(hub.root.text, /Reader protocol.*Integration/);
  await click('Reader protocol');
  await click(t.finalizeCard);
  assert.deepEqual(card.tags.map(tag => tag.name), ['已定稿', '核心']);
  assert.match(hub.root.text, /没有待拍板/);

  await click(t.reviewTab);
  assert.match(hub.root.text, /Check timeouts.*Sketch note/);
  await click('Reader protocol');
  await click(t.openAnchor);
  await click('Sketch note');
  await click('Free note');
  await click(t.resolve);
  assert.doesNotMatch(hub.root.text, /Check timeouts/);
  assert.ok(calls.some(call => call[0] === '/api/marks/resolve'));

  await click(t.health);
  assert.match(hub.root.text, /卡片重叠.*空大区.*批注的目标已删除/);
  assert.equal(find('Deleted'), undefined);
  await click('Storage');
  await click('Empty group');
  assert.deepEqual(calls.filter(call => call[0] === 'locate'), [
    ['locate', 'a', 'a/b'], ['locate', 'a', 'a/b'], ['locate', 'b', 'a/b'], ['locate', 'free', 'a/b'],
    ['locate', 'b', 'a/b'], ['locate', 'r', 'a/b'],
  ]);
  assert.ok(calls.some(call => call[0] === 'anchor' && call[1].x === '12'));
  report.findings = [];
  await hub.refresh('a/b');
  assert.match(hub.root.text, /画板结构健康/);
});

test('review drawer reads the report through the authorized Tauri command', async () => {
  const calls = [];
  globalThis.window = {
    __atlasCommandKey: 'atlas-window',
    __TAURI__: { core: { invoke: async (...args) => { calls.push(args); return { status: 200, body: '{"findings":[]}' }; } } },
  };
  Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Android Studio test' }, configurable: true });
  globalThis.location = { protocol: 'https:' };
  const { request } = await import('../transport.js?phase5-native');
  assert.deepEqual(await request('/api/doctor?canvas=a%2Fb'), { findings: [] });
  assert.deepEqual(calls, [['board_doctor', { query: 'canvas=a%2Fb' }, { headers: { 'X-Atlas-Window': 'atlas-window' } }]]);
});
