import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { applyCardSpotlight, renderSpotlightControls, spotlightCards } from '../board-filter.js';
import { Element, setup } from './editor-dom.mjs';

function scene() {
  return {
    cards: [
      { id: 'a', tags: [{ name: '核心' }, { name: '待确认' }] },
      { id: 'b', parent_region_id: 'r', tags: [{ name: '已确认' }] },
      { id: 'c', parent_region_id: 'nested', tags: [{ name: '核心' }] },
      { id: 'd' },
    ],
    marks: [
      { target_id: 'a', resolved: false }, { target_id: 'a', resolved: false },
      { target_id: 'r', resolved: false }, { target_id: 'c', resolved: true },
    ],
    sketch_annotations: [{ target_card_id: 'd' }],
  };
}

test('review spotlight counts placements once and intersects direct regions, status aliases and tags', () => {
  const board = scene();
  const before = structuredClone(board);
  for (const [filter, ids] of [
    [{}, ['a', 'b', 'c', 'd']],
    [{ needsReview: true }, ['a', 'b']],
    [{ status: 'annotated' }, ['a', 'b', 'c', 'd']],
    [{ tag: '核心' }, ['a', 'c']],
    [{ status: 'final', needsReview: true }, ['b']],
    [{ status: 'pending', tag: '核心', needsReview: true }, ['a']],
    [{ status: 'cut', tag: '核心', needsReview: true }, []],
  ]) {
    const result = spotlightCards(board, filter);
    assert.deepEqual([...result.matching], ids);
    assert.equal(result.matched, ids.length);
    assert.equal(result.total, 4);
  }
  assert.deepEqual(board, before);
});

function stripFor(board, locale, initial = {}, showPresets = true) {
  setup();
  const strip = new Element('div');
  const boxes = board.cards.map(card => {
    const box = new Element('article');
    box.dataset = { cardId: card.id };
    const classes = new Set();
    box.classList = {
      toggle: (name, enabled) => enabled ? classes.add(name) : classes.delete(name),
      contains: name => classes.has(name),
    };
    return box;
  });
  const render = (filter = initial) => {
    const result = spotlightCards(board, filter);
    boxes.forEach(box => applyCardSpotlight(box, result));
    renderSpotlightControls(strip, filter, result, locale, render, showPresets);
  };
  render();
  return {
    boxes, render, badge: () => strip.descendants('filter-match-count')[0],
    clear: () => strip.descendants('filter-clear')[0],
    pill: key => strip.children.find(node => node.getAttribute('data-preset') === key),
  };
}

test('review and status controls update the counter and card states, and one clear resets all three filters', () => {
  const board = scene();
  const ui = stripFor(board, 'en', { tag: '核心' });
  const count = () => ui.badge().children[0];
  assert.equal(count().textContent, '2 / 4');
  assert.equal(ui.pill('tag:核心').textContent, '#核心');
  assert.equal(ui.pill('needsReview').textContent, 'Needs Review');
  ui.pill('needsReview').fire('click');
  ui.pill('pending').fire('click');
  assert.equal(ui.pill('needsReview').getAttribute('aria-pressed'), 'true');
  assert.equal(count().textContent, '1 / 4');
  assert.equal(count().getAttribute('aria-label'), '1 of 4 cards match');
  assert.deepEqual(ui.boxes.map(box => box.classList.contains('spotlight-match')), [true, false, false, false]);
  assert.deepEqual(ui.boxes.map(box => box.classList.contains('dim')), [false, true, true, true]);
  ui.pill('cut').fire('click');
  assert.equal(count().textContent, '0 / 4');
  assert.equal(ui.clear().textContent, '×');
  assert.equal(ui.clear().getAttribute('aria-label'), 'Clear filters');
  ui.clear().fire('click');
  assert.equal(ui.badge(), undefined);
  assert.equal(ui.pill('tag:核心').getAttribute('aria-pressed'), 'false');
  assert.equal(ui.pill('all').getAttribute('aria-pressed'), 'true');
  assert.equal(ui.pill('needsReview').getAttribute('aria-pressed'), 'false');
  assert.ok(ui.boxes.every(box => !box.classList.contains('dim') && !box.classList.contains('spotlight-match')));
});

test('review availability follows current marks, including a refreshed board with zero matches', () => {
  const board = scene();
  const ui = stripFor(board, 'zh');
  assert.equal(ui.badge(), undefined);
  assert.equal(ui.pill('needsReview').textContent, '有待审阅');
  board.marks.forEach(mark => { mark.resolved = true; });
  ui.render({ needsReview: true });
  assert.equal(ui.pill('needsReview'), undefined);
  assert.equal(ui.badge().children[0].textContent, '0 / 4');
  assert.equal(ui.clear().getAttribute('aria-label'), '清除筛选');
  ui.clear().fire('click');
  assert.equal(ui.badge(), undefined);
  const empty = stripFor({ cards: [] }, 'en', { status: 'pending' }, false);
  assert.equal(empty.badge().children[0].textContent, '0 / 0');
  empty.clear().fire('click');
  assert.equal(empty.badge(), undefined);
});

test('spotlight styles keep dimmed cards interactive and use theme tokens for the capsule and border', () => {
  const css = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');
  assert.match(css, /\.card\.dim\s*\{\s*opacity:\s*0\.24;\s*\}/);
  assert.match(css, /\.card\.spotlight-match\s*\{\s*border-color:\s*var\(--brass\)/);
  const badge = css.match(/\.filter-match-count\s*\{([^}]+)\}/)[1];
  for (const style of ['background: var(--brass-soft)', 'color: var(--ink)',
    'border: 1px solid color-mix(in srgb, var(--brass) 38%, transparent)', 'border-radius: 999px',
    'font: 500 12px/1.3 var(--sans)', 'font-variant-numeric: tabular-nums', 'padding: 3px 9px']) {
    assert.ok(badge.includes(style), style);
  }
  assert.match(css, /\.filters\s*\{[^}]*flex-wrap: nowrap;[^}]*overflow-x: auto;/);
});
