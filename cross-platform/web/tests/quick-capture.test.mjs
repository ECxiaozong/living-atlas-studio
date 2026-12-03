import test from 'node:test';
import assert from 'node:assert/strict';
import { buildQuickCapturePayload, computeCapturePlacement, openQuickCaptureSheet } from '../quick-capture.js';
import { boardEditingCommands, handleBoardShortcut, paletteEntries, paletteResults, paletteWords } from '../palette.js';
import { backLayer, words } from '../logic.js';
import { Element, setup } from './editor-dom.mjs';

const center = { x: -500, y: 300 };
const region = { id: 'ridge', title: 'Ridge', x: 40, y: 50, width: 800, height: 450 };
const board = { canvas: { id: 'board' }, regions: [region], cards: [] };
const overlaps = (a, b) => a.x < b.x + (b.display_width ?? b.width) && a.x + 254 > b.x &&
  a.y < b.y + (b.display_height ?? b.height) && a.y + 136 > b.y;

test('free canvas starts centered and avoids regions, rendered card bounds and text stickers', () => {
  const empty = { regions: [], cards: [], sketch_annotations: [] };
  const first = computeCapturePlacement(empty, center, null);
  assert.deepEqual(first, { x: -627, y: 232, region_id: null });
  const obstacles = [
    { ...first, width: 2, height: 2, display_width: 420, display_height: 360 },
    { x: -590, y: 130, width: 160, height: 70 }, { x: -950, y: 200, width: 275, height: 200 },
  ];
  const crowded = { cards: [obstacles[0]], regions: [obstacles[1]], sketch_annotations: [obstacles[2]] };
  const result = computeCapturePlacement(crowded, center, null);
  assert.ok(obstacles.every(item => !overlaps(result, item)));
  assert.ok(Math.hypot(first.x - result.x, first.y - result.y) < 400);
  assert.equal(result.region_id, null);
});

test('region capture finds an interior slot among children and cards, including an exact fit', () => {
  const child = { id: 'child', parent_region_id: region.id, x: 40, y: 50, width: 470, height: 400 };
  const card = { x: 516, y: 48, width: 260, height: 140 };
  const scene = { regions: [region, child], cards: [card] };
  const snapshot = structuredClone(scene);
  const pos = computeCapturePlacement(scene, center, region.id);
  assert.ok(pos.x >= region.x && pos.y >= region.y);
  assert.ok(pos.x + 254 <= region.x + region.width && pos.y + 136 <= region.y + region.height);
  assert.ok(!overlaps(pos, child) && !overlaps(pos, card));
  assert.equal(pos.region_id, region.id);
  assert.deepEqual(scene, snapshot);
  const strip = { ...region, x: 0, y: 0, width: 508, height: 136 };
  const half = { x: 0, y: 0, width: 254, height: 136 };
  const tight = { regions: [strip], cards: [half] };
  assert.deepEqual(computeCapturePlacement(tight, center, region.id), { x: 254, y: 0, region_id: region.id });
  tight.cards.push({ ...half, x: 254 });
  assert.throws(() => computeCapturePlacement(tight, center, region.id), RangeError);
  assert.throws(() => computeCapturePlacement(tight, center, 'absent'), RangeError);
});

test('create payload derives a concise Unicode title, keeps Markdown indentation, and accepts title-only notes', () => {
  const placement = { x: 1, y: -2, region_id: 'ridge' };
  const build = args => buildQuickCapturePayload({ canvasId: board.canvas.id, placement, ...args });
  assert.deepEqual(build({ title: '  ', body: '\n## First line\r\n\nSecond line  ', presentation: 'sticky_note' }), {
    canvas_id: 'board', title: 'First line', body: '## First line\r\n\nSecond line', presentation: 'sticky_note',
    region_id: 'ridge', x: 1, y: -2,
  });
  assert.equal(build({ body: '\n    code\n' }).body, '    code');
  assert.equal(build({ body: '🌱'.repeat(90) }).title, '🌱'.repeat(63) + '…');
  assert.equal(build({ title: '  Draft  ' }).title, 'Draft');
  assert.equal(build({ title: 'Draft', body: null, regionId: null }).region_id, null);
  assert.equal(build({ title: null, body: 'Draft' }).presentation, 'standard');
  assert.throws(() => build({ title: 'A'.repeat(241) }), RangeError);
  assert.throws(() => build({ body: 'A\0B' }), RangeError);
  assert.throws(() => build({ title: 'Draft', placement: { x: Infinity, y: 0 } }), RangeError);
  assert.throws(() => build({ title: ' ', body: '\n\t' }), /title or body/);
});

function capture(onSubmit, scene = board, rememberedRegions = new Map(), copy = words.en) {
  setup();
  const dialog = new Element('dialog');
  const detach = openQuickCaptureSheet({
    board: scene, viewportCenter: center, copy, onSubmit, rememberedRegions,
    openSheet(label, form) {
      assert.equal(label, copy.quickCapture);
      dialog.append(form);
      dialog.open = true;
    },
    onClose() { dialog.open = false; detach(); },
  });
  const [form, popup] = dialog.children;
  const [kinds, regionField, titleField, bodyField, statusField, , save, status] = form.children;
  const pills = statusField.descendants('status-chip');
  const [input] = bodyField.children;
  // Bubble keydown from the editor unless its autocomplete consumed the key.
  const key = (key, fields = {}) => {
    const event = input.fire('keydown', { key, ...fields });
    return event.defaultPrevented ? event : form.fire('keydown', { key, ...fields });
  };
  const type = value => {
    input.value = value;
    input.setSelectionRange(value.length, value.length);
    input.fire('input');
  };
  return { dialog, popup, kinds, pills, region: regionField.children[0], title: titleField.children[0], save, status, input, key, type };
}

test('initial status pills switch, clear, and submit only the selected canonical name', async () => {
  for (const [copy, labels] of [[words.zh, ['待定', '已定稿', '风险', '砍项']], [words.en, ['Pending', 'Final', 'Risk', 'Cut']]]) {
    for (const selected of [0, 1, 2, 3, null]) {
      const calls = [];
      const ui = capture(payload => calls.push(payload), board, new Map(), copy);
      const active = () => ui.pills.filter(pill => pill.getAttribute('aria-pressed') === 'true');
      assert.deepEqual(ui.pills.map(pill => pill.textContent), labels);
      assert.deepEqual(active(), []);
      ui.pills[2].fire('click');
      ui.pills[2].fire('click');
      assert.deepEqual(active(), []);
      if (selected !== null) {
        ui.pills[(selected + 1) % 4].fire('click');
        ui.pills[selected].fire('click');
        assert.deepEqual(active(), [ui.pills[selected]]);
      }
      ui.type('Field note');
      ui.key('Enter', { ctrlKey: true });
      await Promise.resolve();
      assert.equal(calls.length, 1);
      assert.equal(Object.hasOwn(calls[0], 'status'), selected !== null);
      if (selected !== null) assert.equal(calls[0].status, ['待定', '已定稿', '风险', '砍项'][selected]);
    }
  }
});

test('a session remembers each board’s region and discards a removed or cleared choice', () => {
  const memory = new Map();
  const open = (scene = board) => capture(() => {}, scene, memory);
  const choose = (ui, value) => {
    ui.region.value = value;
    ui.region.fire('change');
    ui.key('Escape');
  };
  choose(open(), region.id);
  const other = { ...board, canvas: { id: 'other' } };
  assert.equal(open(other).region.value, '');
  assert.equal(open().region.value, region.id);
  choose(open(other), region.id);
  assert.equal(open({ ...board, regions: [] }).region.value, '');
  assert.equal(open().region.value, '');
  assert.equal(open(other).region.value, region.id);
  choose(open(other), '');
  assert.equal(open(other).region.value, '');
});

test('the mounted editor completes [[ links and Escape dismisses suggestions before closing the sheet', () => {
  const ui = capture(() => assert.fail('unexpected submit'));
  assert.equal(document.activeElement, ui.input);
  ui.type('See [[Ri');
  assert.equal(ui.popup.hidden, false);
  ui.key('Enter');
  assert.equal(ui.input.value, 'See [[Ridge]]');
  ui.type('[[');
  ui.key('Escape');
  assert.ok(ui.popup.hidden && ui.dialog.open);
  ui.key('Escape');
  assert.equal(ui.dialog.open, false);
  assert.equal(ui.input.getAttribute('aria-controls'), undefined);
});

for (const modifier of ['ctrlKey', 'metaKey']) {
  test(modifier + '+Enter submits the selected kind and region once, including with open suggestions', async () => {
    const calls = [];
    const scene = { ...board, regions: [region, { ...region, id: 'hill', title: 'Hill', y: -600 }] };
    const ui = capture(async payload => { calls.push(payload); }, scene);
    assert.deepEqual(ui.region.children.map(row => row.textContent), ['Free Canvas', 'Hill', 'Ridge']);
    assert.equal(ui.kinds.children[0].getAttribute('aria-pressed'), 'true');
    ui.kinds.children[1].fire('click');
    assert.equal(ui.kinds.children[0].getAttribute('aria-pressed'), 'false');
    ui.region.value = 'ridge';
    ui.type('A thought\n[[');
    ui.key('Enter', { [modifier]: true, isComposing: true });
    assert.equal(calls.length, 0);
    assert.ok(ui.key('Enter', { [modifier]: true }).defaultPrevented);
    ui.key('Enter', { [modifier]: true });
    await Promise.resolve();
    assert.deepEqual(calls, [{
      canvas_id: 'board', title: 'A thought', body: 'A thought\n[[', presentation: 'sticky_note',
      region_id: 'ridge', x: region.x + 16, y: region.y + 48,
    }]);
    assert.equal(ui.dialog.open, false);
  });
}

test('empty input, full regions and failed writes retain the draft for retry', async () => {
  let attempts = 0;
  const ui = capture(async () => { if (!attempts++) throw new Error('Write failed'); },
    { ...board, regions: [{ ...region, width: 150 }] });
  const submit = () => ui.key('Enter', { ctrlKey: true });
  submit();
  assert.equal(ui.status.textContent, words.en.captureEmpty);
  ui.title.value = 'A thought';
  ui.region.value = 'ridge';
  submit();
  assert.equal(ui.status.textContent, words.en.captureFull);
  assert.equal(attempts, 0);
  ui.region.value = '';
  submit();
  await Promise.resolve();
  assert.equal(ui.status.textContent, words.en.saveError);
  assert.ok(ui.dialog.open && !ui.save.disabled);
  assert.equal(ui.title.value, 'A thought');
  submit();
  await Promise.resolve();
  assert.equal(ui.dialog.open, false);
});

test('Shift+Mod+O toggles the outline even with its filter focused, and plain N respects editing', () => {
  let outline = false;
  let captures = 0;
  const shortcut = (key, typing, fields = {}) => {
    const event = { key, target: { closest: () => typing }, preventDefault() { this.defaultPrevented = true; }, ...fields };
    handleBoardShortcut(event, () => captures++, () => { outline = !outline; });
    return Boolean(event.defaultPrevented);
  };
  for (const modifier of ['metaKey', 'ctrlKey']) {
    const chord = { [modifier]: true, shiftKey: true };
    assert.ok(shortcut('O', false, chord));
    assert.ok(outline);
    shortcut('O', true, { ...chord, repeat: true });
    assert.ok(outline);
    assert.ok(shortcut('O', true, chord));
    assert.equal(outline, false);
    assert.equal(shortcut('N', false, chord), false);
  }
  assert.ok(shortcut('n', false));
  assert.equal(shortcut('n', true), false);
  assert.equal(shortcut('n', false, { isComposing: true }), false);
  assert.equal(shortcut('n', false, { ctrlKey: true }), false);
  assert.equal(captures, 1);
});

test('the palette finds both board commands by their exact localized names', () => {
  for (const [locale, capture, outline] of [['zh', '速记卡片', '画板大纲'], ['en', 'Quick Capture', 'Board Outline']]) {
    const copy = words[locale];
    const entries = paletteEntries({ commands: boardEditingCommands(copy), titles: paletteWords[locale] });
    for (const [query, id] of [[capture, 'quick-capture'], [outline, 'outline']]) {
      const [entry] = paletteResults(entries, [], query, copy);
      assert.deepEqual([entry.type, entry.id, entry.title], ['command', id, query]);
    }
  }
});

test('Android Back prioritizes the shared capture sheet above the outline drawer', () => {
  const ui = capture(() => {});
  assert.equal(backLayer({ sheet: ui.dialog.open, drawer: 'outline', page: 'board' }), 'sheet');
});
