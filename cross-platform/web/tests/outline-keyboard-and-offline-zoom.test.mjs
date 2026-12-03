import assert from 'node:assert/strict';
import test from 'node:test';
import { renderBoardOutline } from '../board-outline.js';
import { Element, makeDocument } from './editor-dom.mjs';
import { offlineShare } from './offline-share.mjs';

class OutlineElement extends Element {
  click() { this.fire('click'); }
  scrollIntoView(options) { this.scrolled = options; }
}

function outline() {
  globalThis.document = makeDocument(OutlineElement);
  const visits = [];
  const root = renderBoardOutline({
    regions: [{ id: 'east', title: 'East' }, { id: 'west', title: 'West' }, { id: 'z', title: 'Empty' }],
    cards: [{ id: 'map', title: 'Map', parent_region_id: 'east' },
      { id: 'path', title: 'Path', parent_region_id: 'west' }, { id: 'loose', title: 'Loose' }],
    marks: [{ target_id: 'path' }],
  }, {
    onJumpRegion: id => visits.push(['region', id]), onJumpCard: id => visits.push(['card', id]),
    onStartRegionTour: id => visits.push(['tour', id]),
  });
  const find = name => root.descendants('outline-' + name);
  const [input] = find('filter');
  input.focus();
  function key(key, flags = {}) {
    const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...flags });
    // The fixture has no bubbling. Preserve the focused control as the event target.
    Object.defineProperty(event, 'target', { value: document.activeElement });
    root.dispatchEvent(event);
    return event.defaultPrevented;
  }
  function selected() {
    const rows = [...find('region'), ...find('card')].filter(row => row.getAttribute('data-selected') === 'true');
    assert.ok(rows.length <= 1);
    assert.equal(input.getAttribute('aria-activedescendant'), rows[0]?.id);
    return rows[0]?.descendants('outline-title')[0].textContent;
  }
  function query(value) {
    input.value = value;
    input.fire('input');
  }
  return { find, key, query, selected, visits, input };
}

test('Outline arrows wrap through visible rows, skipping folded children and the ungrouped caption', () => {
  const { find, key, selected, input } = outline();
  find('disclosure')[0].click();
  assert.equal(selected(), 'East');
  for (const [direction, titles] of [
    ['ArrowDown', ['West', 'Path', 'Empty', 'Loose', 'East']],
    ['ArrowUp', ['Loose', 'Empty', 'Path', 'West', 'East']],
  ]) {
    for (const title of titles) {
      assert.ok(key(direction));
      assert.equal(selected(), title);
    }
  }
  assert.deepEqual(find('region')[0].scrolled, { block: 'nearest' });
  assert.equal(document.activeElement, input);
});

test('Outline Enter jumps to the selected item and Mod+Enter tours its region when available', () => {
  const { find, key, selected, visits } = outline();
  assert.ok(key('Enter'));
  assert.ok(key('Enter', { metaKey: true }));
  key('ArrowDown');
  assert.ok(key('Enter'));
  assert.ok(key('Enter', { ctrlKey: true }));
  assert.deepEqual(visits, [['region', 'east'], ['tour', 'east'], ['card', 'map'], ['tour', 'east']]);
  const empty = find('region')[2];
  empty.focus();
  assert.ok(key('Enter', { ctrlKey: true }));
  key('ArrowDown');
  assert.equal(selected(), 'Loose');
  assert.equal(document.activeElement, find('card').at(-1));
  assert.ok(key('Enter', { metaKey: true }));
  assert.equal(visits.length, 4);
});

test('Outline resets selection after folding or filtering and leaves IME and control activation alone', () => {
  const { find, key, query, selected, visits } = outline();
  key('ArrowDown');
  find('disclosure')[0].click();
  assert.equal(selected(), 'East');
  find('bulk')[0].click();
  find('bulk')[0].click();
  assert.equal(selected(), 'East');
  find('review-toggle')[0].click();
  assert.equal(selected(), 'West');
  key('ArrowDown');
  assert.equal(selected(), 'Path');
  query('absent');
  assert.equal(selected(), undefined);
  for (const binding of ['ArrowDown', 'ArrowUp', 'Enter']) assert.equal(key(binding), false);
  query('path');
  assert.equal(selected(), 'West');
  for (const guard of [{ isComposing: true }, { keyCode: 229 }]) {
    for (const binding of ['ArrowDown', 'ArrowUp', 'Enter']) assert.equal(key(binding, guard), false);
    assert.equal(key('Enter', { ...guard, ctrlKey: true }), false);
  }
  assert.equal(selected(), 'West');
  find('review-toggle')[0].focus();
  assert.equal(key('Enter'), false);
  assert.deepEqual(visits, []);
});

function shareZoom() {
  const { nodes, document, eligible } = offlineShare();
  const viewport = nodes['#viewport'];
  function key(key, flags = {}, target = document.activeElement ?? viewport) {
    let prevented = false;
    document.listeners.keydown({ key, target, preventDefault() { prevented = true; }, ...flags });
    return prevented;
  }
  return { nodes, document, eligible, key };
}

test('offline zoom uses 100% and reciprocal steps around the current viewport center, with clamping', () => {
  const { nodes, eligible, key } = shareZoom();
  const world = nodes['#world'];
  eligible.click();
  nodes['#reader-locate'].click(); // Begin off-center, at a non-unit scale.
  const centerX = eligible.offsetLeft + eligible.offsetWidth / 2;
  const centerY = eligible.offsetTop + eligible.offsetHeight / 2;
  function centered(expected) {
    const [, x, y, scale] = world.style.transform.match(/translate3d\(([-.\d]+)px, ([-.\d]+)px, 0\) scale\(([.\d]+)\)/);
    assert.equal(Number(scale), expected);
    assert.ok(Math.abs(Number(x) + expected * centerX - nodes['#viewport'].clientWidth / 2) < 1e-8);
    assert.ok(Math.abs(Number(y) + expected * centerY - nodes['#viewport'].clientHeight / 2) < 1e-8);
    assert.equal(nodes.output.textContent, Math.round(expected * 100) + '%');
  }
  assert.ok(key('1'));
  centered(1);
  for (const plus of ['+', '=']) {
    assert.ok(key(plus, { shiftKey: plus === '+' }));
    centered(1.2);
    assert.ok(key('-'));
    centered(1);
  }
  for (let i = 0; i < 30; i++) key('+');
  centered(24);
  for (let i = 0; i < 50; i++) key('-');
  centered(0.015);
  key('1');
  centered(1);
});

test('offline zoom leaves dialogs, search, editable fields, modifiers and IME alone', () => {
  const { nodes, document, eligible, key } = shareZoom();
  const start = nodes['#world'].style.transform;
  function ignored(flags, target) {
    for (const binding of ['1', '+', '=', '-']) {
      assert.equal(key(binding, flags, target), false);
      assert.equal(nodes['#world'].style.transform, start);
    }
  }
  eligible.click();
  ignored();
  nodes.dialog.close();
  const query = document.querySelector;
  const lightbox = { open: true };
  document.querySelector = selector => selector === 'dialog[open]' && lightbox.open ? lightbox : query(selector);
  ignored();
  lightbox.open = false;
  nodes['#card-search'].focus();
  ignored();
  nodes['#card-search'].blur();
  for (const field of ['input', 'textarea', 'select', '[contenteditable]']) {
    ignored({}, { closest: selectors => selectors.split(', ').includes(field) });
  }
  for (const flag of ['metaKey', 'ctrlKey', 'altKey', 'isComposing']) ignored({ [flag]: true });
  ignored({ keyCode: 229 });
  assert.ok(key('1'));
});
