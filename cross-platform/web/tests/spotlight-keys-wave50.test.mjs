import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { offlineShare } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

const flags = [{ ctrlKey: true }, { metaKey: true }, { altKey: true }, { shiftKey: true },
  { isComposing: true }, { keyCode: 229 }];
const editables = ['input', 'textarea', 'select'];

async function studioSpotlight(locale = 'en') {
  let serial = 0;
  const frames = new Map();
  const { nodes } = await studio(locale, (board, nodes) => {
    globalThis.requestAnimationFrame = fn => { frames.set(++serial, fn); return serial; };
    globalThis.cancelAnimationFrame = id => frames.delete(id);
    document.querySelector = selector => selector === 'dialog[open]'
      ? document.body.querySelectorAll('dialog').find(node => node.open) : document.body.querySelector(selector);
    Object.assign(nodes.viewport, { clientWidth: 800, clientHeight: 600 });
    board.canvas.camera = { x: 20, y: 30, zoom: 0.5 };
    Object.assign(board.cards[0], { x: 200, y: 350, width: 300, height: 150,
      tags: [{ name: 'pending' }, { name: 'Notes' }] });
    Object.assign(board.cards[1], { x: 600, y: 400, width: 100, height: 120 });
    Object.assign(board.cards[2], { x: 4000, y: 4000, width: 300, height: 150 });
    board.marks.push({ target_id: 'Map', resolved: false });
  });
  function pose() {
    while (frames.size) {
      const [id, draw] = frames.entries().next().value;
      frames.delete(id);
      draw(performance.now() + 1000);
    }
    return nodes.world.style.transform;
  }
  function key(key, fields = {}, target = nodes.viewport) {
    const event = Object.assign(new Event('keydown', { cancelable: true }), fields, { key });
    Object.defineProperty(event, 'target', { value: target });
    // The fixture does not bubble key events from the reader to the document.
    if (nodes.sheet.contains(target)) nodes.sheet.dispatchEvent(event);
    document.dispatchEvent(event);
    return event.defaultPrevented;
  }
  const preset = name => nodes.filters.querySelector(`[data-preset="${name}"]`);
  function chooseRegion(id) {
    const select = preset('region');
    select.value = id;
    select.fire('change');
  }
  return { nodes, key, pose, preset, chooseRegion,
    frame: () => nodes.filters.querySelector('.filter-frame'),
    clear: () => nodes.filters.querySelector('.filter-clear') };
}

test('Studio F frames all matches like its button and R resets every Spotlight condition', async () => {
  const { nodes, key, pose, preset, chooseRegion, frame, clear } = await studioSpotlight();
  const initial = pose();
  for (const binding of ['f', 'F', 'r', 'R']) assert.equal(key(binding), false, binding);
  assert.equal(pose(), initial);

  preset('risk').click();
  assert.equal(clear().parent.children[0].textContent, '0 / 3');
  assert.equal(frame(), undefined);
  assert.equal(key('F'), false);
  assert.equal(pose(), initial);
  assert.equal(key('r'), true);
  assert.equal(clear(), undefined);

  chooseRegion('East');
  assert.equal(frame().getAttribute('aria-keyshortcuts'), 'F');
  assert.equal(clear().getAttribute('aria-keyshortcuts'), 'R');
  for (const property of ['hidden', 'disabled']) {
    frame()[property] = true;
    assert.equal(key('f'), false, property);
    assert.equal(pose(), initial);
    frame()[property] = false;
  }
  assert.equal(key('f'), true);
  assert.equal(pose(), 'translate3d(-50px,-135px,0) scale(1)');

  preset('pending').click();
  preset('tag:Notes').click();
  preset('needsReview').click();
  assert.equal(frame().parent.children[0].textContent, '1 / 3');
  assert.equal(key('F'), true);
  const framed = pose();
  assert.equal(framed, 'translate3d(50px,-125px,0) scale(1)');
  key('+');
  assert.notEqual(pose(), framed);
  frame().click();
  assert.equal(pose(), framed);
  assert.equal(key('R'), true);
  assert.equal(clear(), undefined);
  assert.equal(frame(), undefined);
  assert.equal(preset('all').getAttribute('aria-pressed'), 'true');
  assert.equal(preset('region').value, '');
  for (const name of ['pending', 'tag:Notes', 'needsReview']) {
    assert.equal(preset(name).getAttribute('aria-pressed'), 'false');
  }
  assert.equal(nodes.world.descendants('dim').length, 0);
  assert.equal(nodes.world.descendants('spotlight-match').length, 0);
  assert.equal(document.activeElement, preset('all'));
  assert.equal(pose(), framed);

  for (const name of ['region', 'pending', 'tag:Notes', 'needsReview']) {
    if (name === 'region') chooseRegion('East');
    else preset(name).click();
    assert.equal(key('r'), true, name);
    assert.equal(clear(), undefined);
  }
});

test('Studio leaves modal, tour, text entry and IME keys alone and keeps Reader Focus Mode', async () => {
  const { nodes, key, pose, preset, frame } = await studioSpotlight();
  const { sheet, world, board } = nodes;
  preset('pending').click();
  function ignored(fields, target) {
    const before = pose();
    const button = frame();
    for (const binding of ['F', 'R']) assert.equal(key(binding, fields, target), false, binding);
    assert.equal(pose(), before);
    assert.equal(frame(), button);
  }
  for (const fields of flags) ignored(fields);
  const editable = document.createElement('div');
  editable.setAttribute('contenteditable', '');
  const child = document.createElement('span');
  editable.append(child);
  for (const target of [child, ...editables.map(tag => document.createElement(tag))]) ignored({}, target);

  assert.equal(key('?'), true);
  assert.equal(sheet.open, true);
  ignored({}, sheet);
  sheet.close();
  const lightbox = document.body.querySelector('.image-lightbox');
  lightbox.showModal();
  ignored({}, lightbox);
  lightbox.close();

  world.descendants('card-title').find(card => card.textContent === 'Map').click();
  assert.equal(sheet.open, true);
  const focus = nodes['reader-focus'];
  const before = pose();
  assert.equal(focus.getAttribute('aria-pressed'), 'false');
  assert.equal(key('f', {}, focus), true);
  assert.equal(sheet.classList.contains('focus-mode'), true);
  assert.equal(focus.getAttribute('aria-pressed'), 'true');
  assert.equal(key('F', {}, focus), true);
  assert.equal(focus.getAttribute('aria-pressed'), 'false');
  assert.equal(key('R', {}, focus), false);
  ignored({}, nodes.viewport);
  assert.equal(pose(), before);
  sheet.close();

  world.descendants('region').find(region => region.dataset.regionId === 'East').querySelector('.region-tour').click();
  const tour = board.querySelector('.tour-controls');
  assert.equal(tour.hidden, false);
  ignored({}, tour);
  assert.equal(key('Escape'), true);
  assert.equal(tour.hidden, true);
  assert.equal(preset('pending').getAttribute('aria-pressed'), 'true');
  assert.equal(key('F'), true);
  assert.equal(key('R'), true);
});

for (const [locale, frame, clear, focus] of [
  ['en', 'Frame spotlight matches', 'Clear spotlight filters', 'Card Reader focus'],
  ['zh', '聚焦时居中匹配', '清除画板聚焦', '卡片阅读器 · 专注阅读'],
]) {
  test('Studio shortcuts sheet lists the board and Reader actions in ' + locale, async () => {
    const { nodes, key } = await studioSpotlight(locale);
    assert.equal(key('?'), true);
    const groups = nodes.sheet.descendants('shortcut-group');
    const rows = group => group.descendants('shortcut-row').map(row => row.children.map(cell => cell.textContent));
    assert.deepEqual(rows(groups[0]).filter(([, key]) => key === 'F' || key === 'R'), [[frame, 'F'], [clear, 'R']]);
    assert.deepEqual(rows(groups[2]).filter(([, key]) => key === 'F'), [[focus, 'F']]);
  });
}

function shareKey(document, target) {
  return (key, fields = {}) => {
    let prevented = false;
    document.listeners.keydown({ key, target, preventDefault() { prevented = true; }, ...fields });
    return prevented;
  };
}

test('Offline HTML Share F frames visible matches just like its button and skips empty filters', () => {
  const { document, nodes, pending } = offlineShare([['pending', 'Other sketch', '', 'atlas-card-3', 540, 100]]);
  const frame = nodes['#frame-matches'];
  const key = shareKey(document, nodes['#viewport']);
  const pose = () => nodes['#world'].style.transform;
  const initial = pose();
  assert.equal(frame.hidden, true);
  assert.equal(key('F'), false);
  assert.equal(pose(), initial);

  pending.click();
  assert.equal(frame.hidden, false);
  assert.equal(key('f'), true);
  assert.equal(pose(), 'translate3d(-120px, 0px, 0) scale(1)');
  const search = nodes['#card-search'];
  search.value = 'Atlas';
  search.oninput();
  assert.equal(key('F'), true);
  const framed = pose();
  assert.equal(framed, 'translate3d(50px, -125px, 0) scale(1)');
  key('+');
  assert.notEqual(pose(), framed);
  frame.click();
  assert.equal(pose(), framed);
  search.value = 'no matching cards';
  search.oninput();
  assert.equal(frame.hidden, true);
  assert.equal(key('f'), false);
  assert.equal(pose(), framed);
});

test('Offline HTML Share F yields to dialogs, text entry, modifiers and IME composition', () => {
  const { nodes, document, eligible, pending } = offlineShare();
  const key = shareKey(document, nodes['#viewport']);
  pending.click();
  const initial = nodes['#world'].style.transform;
  for (const fields of [...flags, { defaultPrevented: true }]) assert.equal(key('F', fields), false);
  for (const selector of [...editables, '[contenteditable]']) {
    const target = { closest: selectors => selectors.split(', ').includes(selector) };
    assert.equal(key('f', { target }), false, selector);
  }
  assert.equal(key('f', { target: { isContentEditable: true } }), false);
  assert.equal(key('f', { target: nodes['#card-search'] }), false);
  nodes['#shortcuts-btn'].click();
  assert.equal(nodes['#shortcuts-help'].open, true);
  assert.equal(key('F'), false);
  nodes['#shortcuts-close'].click();
  eligible.click();
  assert.equal(nodes.dialog.open, true);
  assert.equal(key('f'), false);
  nodes.dialog.close();
  const select = document.querySelector;
  document.querySelector = selector => selector === 'dialog[open]' ? { open: true } : select(selector);
  assert.equal(key('F'), false);
  assert.equal(nodes['#world'].style.transform, initial);
  document.querySelector = select;
  assert.equal(key('f'), true);
});

test('Offline HTML export declares the F binding and lists it in bilingual help', () => {
  const template = readFileSync(new URL('../../crates/atlas-core/src/export_html.rs', import.meta.url), 'utf8');
  assert.match(template, /<button id="frame-matches"[^>]*aria-keyshortcuts="F"/);
  const help = template.match(/<dialog id="shortcuts-help"[^>]*>([\s\S]*?)<\/dialog>/)?.[1] ?? '';
  assert.match(help, /<dt><kbd>F<\/kbd><\/dt><dd>居中匹配 \/ <span lang="en">Frame matches<\/span><\/dd>/);
});
