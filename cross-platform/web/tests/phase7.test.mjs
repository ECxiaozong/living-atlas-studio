import test from 'node:test';
import assert from 'node:assert/strict';

globalThis.window = {};
globalThis.location = { protocol: 'http:' };
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Studio test' }, configurable: true });

const { createMinimap, minimapTransform, worldToMinimap, minimapToWorld, minimapViewport, cameraFromMinimap } =
  await import('../minimap.js');
const { addTextSticker, cardBatchUpdates, deleteTextSticker, screenToWorld, submitCardBatch, toggleCardSelection } =
  await import('../board-edits.js');
const { sketchLayer } = await import('../canvas.js');
const { request } = await import('../transport.js');

const near = (actual, expected) => assert.ok(Math.abs(actual - expected) < 1e-9, `${actual} ≠ ${expected}`);
const nearPoint = (actual, expected) => {
  near(actual.x, expected.x);
  near(actual.y, expected.y);
};

test('minimap preserves aspect ratio and round-trips negative world coordinates', () => {
  const transform = minimapTransform({ x: -400, y: -120, width: 800, height: 300 }, { width: 220, height: 140 }, 10);
  assert.equal(transform.scale, 0.25);
  assert.deepEqual(worldToMinimap({ x: 0, y: 30 }, transform), { x: 110, y: 70 });
  assert.deepEqual(worldToMinimap({ x: -400, y: -120 }, transform), { x: 10, y: 32.5 });
  const world = { x: -131.75, y: 49.125 };
  nearPoint(minimapToWorld(worldToMinimap(world, transform), transform), world);
});

test('minimap drag retains the pointer offset and moves the camera at its existing zoom', () => {
  const transform = minimapTransform({ x: -700, y: -250, width: 1600, height: 730 }, { width: 220, height: 138 });
  const viewport = { width: 900, height: 610 };
  const camera = { x: 22, y: -73, zoom: 1.75 };
  const rect = minimapViewport(camera, viewport, transform);
  const center = { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 };
  const offset = { x: 4, y: -7 };
  const start = { x: center.x + offset.x, y: center.y + offset.y };
  nearPoint(cameraFromMinimap(start, offset, transform, viewport, camera.zoom), camera);
  const next = cameraFromMinimap({ x: start.x - 28, y: start.y + 19 }, offset, transform, viewport, camera.zoom);
  assert.equal(next.zoom, camera.zoom);
  near(next.x, camera.x + 28 / transform.scale * camera.zoom);
  near(next.y, camera.y - 19 / transform.scale * camera.zoom);
});

class Element {
  children = [];
  attributes = new Map();
  listeners = new Map();
  style = {};
  hidden = false;
  constructor(tag) { this.tag = tag; }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  toggleAttribute(name, active) {
    if (active) this.attributes.set(name, '');
    else this.attributes.delete(name);
  }
  addEventListener(name, handler) { this.listeners.set(name, handler); }
  fire(name, options = {}) {
    const event = { target: this, preventDefault() { this.defaultPrevented = true; }, ...options };
    this.listeners.get(name)?.(event);
    return event;
  }
  focus() {}
  setPointerCapture(id) { this.pointer = id; }
  hasPointerCapture(id) { return this.pointer === id; }
  releasePointerCapture() { this.pointer = undefined; }
  getBoundingClientRect() { return { left: 10, top: 20, width: 110, height: 69 }; }
}

function setupDocument() {
  globalThis.document = { createElement: tag => new Element(tag), createElementNS: (_, tag) => new Element(tag) };
}

test('minimap renders regions and status colors, centers on click, and follows pointer capture', () => {
  setupDocument();
  let media;
  globalThis.matchMedia = () => ({ matches: true, addEventListener: (_, fn) => { media = fn; } });
  globalThis.ResizeObserver = class { observe() {} };
  const calls = [];
  const pose = { x: 0, y: 0, zoom: 1 };
  const camera = { get: () => pose, moveTo: (next, animate) => { calls.push({ next, animate }); Object.assign(pose, next); } };
  const minimap = createMinimap({ view: { clientWidth: 400, clientHeight: 300 }, camera, text: 'Minimap' });
  const [map, toggle] = minimap.root.children;
  minimap.setScene({ canvas: { id: 'board' }, regions: [{ x: 0, y: 0, width: 900, height: 700 }],
    cards: [{ id: 'card', x: 600, y: 300, width: 200, height: 90, tags: [{ name: '风险' }] }] });
  assert.equal(toggle.attributes.get('aria-expanded'), 'false');
  assert.equal(map.attributes.has('hidden'), true);
  media({ matches: false });
  assert.equal(toggle.attributes.get('aria-expanded'), 'true');
  const [items, outline] = map.children;
  assert.deepEqual(items.children.map(shape => shape.attributes.get('class')), ['minimap-region', 'minimap-card']);
  assert.equal(items.children[1].attributes.get('data-status'), 'risk');
  minimap.previewCard({ id: 'card', x: 700, y: 310, width: 200, height: 90 });
  assert.equal(items.children[1].attributes.get('x'), '700');

  const pointer = (name, x, y) => map.fire(name, { pointerId: 1, button: 0, clientX: 10 + x / 2, clientY: 20 + y / 2 });
  const x = Number(outline.attributes.get('x')) + 5;
  const y = Number(outline.attributes.get('y')) + 5;
  pointer('pointerdown', x, y);
  assert.equal(map.hasPointerCapture(1), true);
  pointer('pointermove', x + 18, y + 11);
  assert.equal(calls.at(-1).animate, false);
  assert.ok(calls.at(-1).next.x < 0 && calls.at(-1).next.y < 0);
  pointer('pointerup', x + 18, y + 11);
  assert.equal(map.hasPointerCapture(1), false);

  pointer('pointerdown', 160, 92);
  pointer('pointerup', 160, 92);
  assert.equal(calls.at(-1).animate, true);
  toggle.fire('click');
  assert.equal(map.attributes.has('hidden'), true);
});

const cards = [
  { id: 'last', x: 295, y: 24, width: 65, layout_revision: 6 },
  { id: 'first', x: -40, y: 60, width: 20, display_width: 100, layout_revision: 2 },
  { id: 'middle', x: 90, y: -5, width: 60, layout_revision: 4 },
];

test('card selection toggles each placement and layout uses the outer edges and rendered widths', () => {
  const first = toggleCardSelection(new Set(), 'first');
  const both = toggleCardSelection(first, 'last');
  assert.deepEqual([...first], ['first']);
  assert.deepEqual([...both], ['first', 'last']);
  assert.deepEqual([...toggleCardSelection(both, 'first')], ['last']);
  assert.deepEqual(cardBatchUpdates(cards, { layout: 'left' }), cards.map(card => ({
    id: card.id, layout_revision: card.layout_revision, x: -40,
  })));
  assert.deepEqual(cardBatchUpdates(cards, { layout: 'top' }).map(update => update.y), [-5, -5, -5]);
  const distributed = cardBatchUpdates(cards, { layout: 'distribute' });
  assert.deepEqual(distributed.map(update => [update.id, update.x]), [['first', -40], ['middle', 147.5], ['last', 295]]);
  near(distributed[1].x - (distributed[0].x + 100), distributed[2].x - (distributed[1].x + 60));
  const overlap = cards.map((card, index) => ({ ...card, x: index }));
  assert.deepEqual(cardBatchUpdates(overlap, { layout: 'distribute' }).map(update => update.x), [0, 65, 165]);
  assert.deepEqual(cardBatchUpdates(cards.slice(0, 2), { layout: 'distribute' }), []);
});

test('batch UI submits a single request for the selection and carries optimistic revisions', async () => {
  const calls = [];
  const saved = { batch_id: 'batch', cards };
  const send = async (...args) => { calls.push(args); return saved; };
  assert.equal(await submitCardBatch(send, cards, { status: '风险' }), saved);
  assert.deepEqual(calls, [['/api/cards/batch-update', { updates: cards.map(card => ({
    id: card.id, layout_revision: card.layout_revision, status: '风险',
  })) }]]);
  await submitCardBatch(send, cards.slice(0, 1), { layout: 'left' });
  assert.equal(calls.length, 1);
});

test('sticker creation sends zoom-correct coordinates and rendered stickers can be opened and deleted', async () => {
  setupDocument();
  const text = '校对\nCheck <em>this</em>';
  const point = screenToWorld({ x: 55, y: 110 }, { x: 75, y: 3, zoom: 2 });
  assert.deepEqual(point, { x: -10, y: 53.5 });
  const sticker = { id: 'sticker', kind: 'text', text, points: [point], fontSize: 17 };
  const calls = [];
  const send = async (...args) => { calls.push(args); return sticker; };
  assert.equal(addTextSticker(send, 'board', ' \n ', point), undefined);
  assert.equal(await addTextSticker(send, 'board', '   ' + text + ' ', point), sticker);

  const opened = [];
  const [, layer] = sketchLayer([sticker], sticker.id, entry => opened.push(entry));
  const [label] = layer.children;
  assert.equal(label.tag, 'button');
  assert.equal(label.textContent, text);
  assert.equal(label.attributes.get('aria-haspopup'), 'dialog');
  assert.deepEqual([label.style.left, label.style.top], ['-10px', '53.5px']);
  label.fire('click');
  assert.deepEqual(opened, [sticker]);
  assert.equal(label.fire('contextmenu').defaultPrevented, true);
  assert.equal(opened.at(-1), sticker);
  await deleteTextSticker(send, 'board', opened[0].id);
  assert.deepEqual(calls, [
    ['/api/sketches/sticker', { canvas_id: 'board', text, x: -10, y: 53.5 }],
    ['/api/sketches/sticker', { canvas_id: 'board', id: 'sticker' }, 'DELETE'],
  ]);
});

test('Web transport uses protected write methods for batches and sticker removal', async () => {
  const calls = [];
  globalThis.fetch = async (path, init) => {
    calls.push([path, init.method, init.headers['X-Living-Atlas'], JSON.parse(init.body)]);
    return { ok: true, json: async () => ({ changed: true }) };
  };
  await submitCardBatch(request, cards, { layout: 'top' });
  await addTextSticker(request, 'target', 'Review', { x: 1, y: 2 });
  await deleteTextSticker(request, 'target', 'sticker');
  assert.deepEqual(calls.map(([path, method, secret]) => [path, method, secret]), [
    ['/api/cards/batch-update', 'POST', '1'], ['/api/sketches/sticker', 'POST', '1'],
    ['/api/sketches/sticker', 'DELETE', '1'],
  ]);
  assert.deepEqual(calls[2][3], { canvas_id: 'target', id: 'sticker' });
});

test('Tauri transport invokes the three registered write commands', async () => {
  const calls = [];
  window.__atlasCommandKey = 'test-window';
  window.__TAURI__ = { core: { invoke: async (command, args, options) => {
    calls.push([command, JSON.parse(args.body), options.headers['X-Atlas-Window']]);
    return { status: 200, body: '{"changed":true}' };
  } } };
  try {
    const { request: nativeRequest } = await import('../transport.js?phase7-native');
    await submitCardBatch(nativeRequest, cards, { layout: 'left' });
    await addTextSticker(nativeRequest, 'target', 'Review', { x: 1, y: 2 });
    await deleteTextSticker(nativeRequest, 'target', 'sticker');
    assert.deepEqual(calls.map(([command]) => command), [
      'atlas_batch_update_cards', 'atlas_add_sticker', 'atlas_delete_sticker',
    ]);
    assert.ok(calls.every(([, , key]) => key === 'test-window'));
    assert.deepEqual(calls[2][1], { canvas_id: 'target', id: 'sticker' });
  } finally {
    delete window.__TAURI__;
    delete window.__atlasCommandKey;
  }
});
