import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { buildBoardOutline } from '../board-outline.js';
import { cardLinks, linkWords } from '../card-links.js';
import { words } from '../logic.js';
import { readerLocation, readerReadingSequence, renderReaderPager } from '../reader-pager.js';
import { Element, makeDocument } from './editor-dom.mjs';

const board = {
  regions: [{ id: 'field', title: 'Field <notes>' }, { id: 'nest', parent_region_id: 'field' }],
  cards: [
    { id: 'last', x: 0, y: 10, parent_region_id: 'field' },
    { id: 'loose', x: 20, y: 0 },
    { id: 'b', x: 5, y: 0, parent_region_id: 'field' },
    { id: 'only', x: 1, y: 1, parent_region_id: 'nest' },
    { id: 'orphan', x: 10, y: 0, parent_region_id: 'missing' },
    { id: 'a', x: 5, y: 0, parent_region_id: 'field' },
  ],
};

test('paging follows the immediate outline group, including coordinate ties and missing parents', () => {
  const original = structuredClone(board);
  const { groups, loose } = buildBoardOutline(board);
  const regional = readerReadingSequence(board, 'b');
  assert.deepEqual(regional.items.map(card => card.id), ['a', 'b', 'last']);
  assert.deepEqual(regional.items.map(card => card.id), groups[0].cards.map(card => card.id));
  assert.deepEqual([regional.index, regional.prev.id, regional.next.id, regional.scopeTitle],
    [1, 'a', 'last', 'Field <notes>']);
  const ungrouped = readerReadingSequence(board, 'orphan');
  assert.deepEqual(ungrouped.items.map(card => card.id), loose.cards.map(card => card.id));
  assert.deepEqual([ungrouped.index, ungrouped.prev, ungrouped.next.id, ungrouped.scopeTitle], [0, null, 'loose', '']);
  for (const id of ['only', 'unknown']) assert.equal(readerReadingSequence(board, id), null);
  assert.equal(readerReadingSequence(null, 'a'), null);
  assert.deepEqual(board, original);
});

class PagerElement extends Element {
  click() { if (!this.disabled) this.fire('click'); }
  closest(selectors) {
    return selectors.split(', ').includes(this.tag) ? this : this.parent?.closest(selectors);
  }
}

function mount(id, copy = words.en) {
  globalThis.document = makeDocument(PagerElement);
  globalThis.window = { getSelection: () => ({ isCollapsed: true }) };
  const visits = [];
  const pager = renderReaderPager(readerReadingSequence(board, id), { copy, onNavigate: card => visits.push(card.id) });
  return { pager, visits };
}

test('the bilingual footer renders captions as text, reports boundaries and opens both neighbors', () => {
  for (const [id, copy, label, atStart, atEnd, expected] of [
    ['a', words.en, '1 / 3 · Field <notes>', true, false, ['b']],
    ['b', words.zh, '2 / 3 · Field <notes>', false, false, ['a', 'last']],
    ['last', words.en, '3 / 3 · Field <notes>', false, true, ['b']],
    ['loose', words.zh, '2 / 2', false, true, ['orphan']],
  ]) {
    const { pager, visits } = mount(id, copy);
    const [prev, caption, next] = pager.root.children;
    assert.equal(pager.root.tag, 'footer');
    assert.equal(pager.root.className, 'reader-pager');
    assert.equal(caption.textContent, label);
    assert.equal(caption.children.length, 0);
    assert.equal(prev.textContent, copy.readerPrevious);
    assert.equal(next.textContent, copy.readerNext);
    assert.equal(prev.disabled, atStart);
    assert.equal(next.disabled, atEnd);
    prev.click();
    next.click();
    assert.deepEqual(visits, expected);
  }
  assert.equal(mount('only').pager, null);
  const source = readFileSync(new URL('../reader-pager.js', import.meta.url), 'utf8');
  assert.ok(!source.includes('inner' + 'HTML'));
});

test('brackets respect typing, selection, modifiers, boundaries and active editors', () => {
  const { pager, visits } = mount('b');
  function key(key, target = pager.root, fields = {}) {
    target.addEventListener('keydown', event => pager.handleKey(event), { once: true });
    return target.fire('keydown', { key, ...fields }).defaultPrevented;
  }
  for (const tag of ['input', 'textarea', 'select']) assert.equal(key(']', document.createElement(tag)), false);
  assert.equal(key(']', Object.assign(document.createElement('span'), { isContentEditable: true })), false);
  for (const field of ['isComposing', 'repeat', 'metaKey', 'ctrlKey', 'altKey', 'shiftKey']) {
    assert.equal(key(']', pager.root, { [field]: true }), false);
  }
  window.getSelection = () => ({ isCollapsed: false });
  assert.equal(key(']'), false);
  window.getSelection = () => ({ isCollapsed: true });
  pager.setEditing(true);
  assert.equal(key(']'), false);
  for (const button of pager.root.descendants('button')) {
    assert.equal(button.disabled, true);
    button.click();
  }
  assert.deepEqual(visits, []);
  pager.setEditing(false);
  assert.equal(key('['), true);
  assert.equal(key(']'), true);
  assert.deepEqual(visits, ['a', 'last']);
  const first = mount('a').pager;
  first.root.addEventListener('keydown', first.handleKey);
  assert.equal(first.root.fire('keydown', { key: '[' }).defaultPrevented, false);
});

test('the link editor keeps its draft when focus moves to the pager', () => {
  const { pager, visits } = mount('b');
  const links = cardLinks({ cardId: 'b', text: linkWords.en, labels: words.en, onEditingChange: pager.setEditing });
  const toggle = links.root.children.find(child => child.getAttribute('aria-controls') === 'card-link-form');
  toggle.click();
  const input = document.activeElement;
  input.value = 'Unfinished link';
  pager.root.focus();
  pager.root.addEventListener('keydown', pager.handleKey);
  assert.equal(pager.root.fire('keydown', { key: ']' }).defaultPrevented, false);
  const next = pager.root.children.at(-1);
  next.click();
  assert.deepEqual(visits, []);
  assert.equal(input.value, 'Unfinished link');
  toggle.click();
  next.click();
  assert.deepEqual(visits, ['last']);
});

test('reader fragments decode placement and canvas IDs without claiming other anchors', () => {
  assert.deepEqual(readerLocation('#reader=card%2F%E5%B1%B1&canvas=field%26notes'),
    { cardId: 'card/山', canvasId: 'field&notes' });
  assert.equal(readerLocation('#section'), null);
  assert.equal(readerLocation(''), null);
});
