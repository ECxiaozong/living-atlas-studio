import assert from 'node:assert/strict';
import test from 'node:test';
import { clearOutlineCollapseState, renderBoardOutline } from '../board-outline.js';
import { words } from '../logic.js';
import { bindReaderFocus } from '../reader-pager.js';
import { renderShortcutsSheet } from '../shortcuts-sheet.js';
import { Element, setup } from './editor-dom.mjs';

function reader(copy = words.en) {
  const sheet = new Element('dialog');
  sheet.open = true;
  const classes = new Set(['card-reader-sheet']);
  sheet.classList = {
    contains: name => classes.has(name),
    toggle: (name, active) => active ? classes.add(name) : classes.delete(name),
  };
  const button = new Element('button');
  sheet.append(button);
  let updates = 0;
  const sync = bindReaderFocus(sheet, button, copy, () => updates++);
  sync();
  function key(key, target = sheet, fields = {}) {
    const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...fields });
    // EventTarget has no DOM bubbling. Deliver the original target to the dialog listener.
    Object.defineProperty(event, 'target', { value: target });
    sheet.dispatchEvent(event);
    return event.defaultPrevented;
  }
  return { sheet, button, classes, sync, key, updates: () => updates };
}

test('Focus button, F and the localized shortcuts sheet describe the same session setting', () => {
  for (const [copy, label, exit] of [[words.en, 'Focus', 'Exit Focus'], [words.zh, '专注阅读', '退出专注阅读']]) {
    const { button, classes, sync, key, updates } = reader(copy);
    function state(active) {
      assert.equal(classes.has('focus-mode'), active);
      assert.equal(button.getAttribute('aria-pressed'), String(active));
      assert.equal(button.textContent, label);
      assert.equal(button.title, active ? exit : label);
    }
    state(false);
    button.fire('click');
    state(true);
    classes.delete('focus-mode');
    sync(); // Reopen the reader or page to the next card.
    state(true);
    assert.ok(key('f'));
    state(false);
    assert.ok(key('F', button, { shiftKey: true }));
    state(true);
    assert.equal(updates(), 3);
    const rows = renderShortcutsSheet(copy).descendants('shortcut-row');
    assert.deepEqual(rows.find(row => row.children[0].textContent === copy.shortcutReaderFocus)
      .descendants('shortcut-kbd').map(kbd => kbd.textContent), ['F']);
  }
});

test('F leaves text editing, IME, modified keys, other sheets and closed readers alone', () => {
  const { button, sheet, classes, key, updates } = reader();
  for (const fields of [{ isComposing: true }, { keyCode: 229 }, { ctrlKey: true }, { metaKey: true },
    { altKey: true }, { repeat: true }]) {
    assert.equal(key('F', button, fields), false);
  }
  class Target extends Element {
    closest(selector) {
      if (selector.split(', ').includes(this.tag) ||
          (selector.includes('[contenteditable]') && this.attributes.has('contenteditable'))) return this;
      return this.parent?.closest(selector);
    }
  }
  for (const tag of ['input', 'textarea', 'select']) assert.equal(key('f', new Target(tag)), false);
  const editable = new Target('div');
  editable.setAttribute('contenteditable', '');
  const span = new Target('span');
  editable.append(span);
  assert.equal(key('f', span), false);
  assert.equal(key(']', button), false);
  classes.delete('card-reader-sheet'); // The Markdown editor uses the same dialog.
  assert.equal(key('f', button), false);
  classes.add('card-reader-sheet');
  sheet.open = false;
  assert.equal(key('f', button), false);
  assert.equal(updates(), 0);
  assert.equal(button.getAttribute('aria-pressed'), 'false');
});

const board = {
  canvas: { id: 'field' },
  regions: [{ id: 'a', title: 'East' }, { id: 'b', title: 'West' }],
  cards: [{ id: 'one', title: 'Footpath', parent_region_id: 'a' },
    { id: 'two', title: 'Summit', parent_region_id: 'b' }, { id: 'three', title: 'Loose' }],
  marks: [{ target_id: 'one' }, { target_id: 'a' }],
};

function outline(boardData = board, options = {}) {
  const root = renderBoardOutline(boardData, options);
  const find = name => root.descendants(name);
  return {
    find,
    expanded: () => find('outline-disclosure').map(button => button.getAttribute('aria-expanded')),
    visibleCards: () => find('outline-members').filter(members => !members.hidden)
      .flatMap(members => members.descendants('outline-card').map(card => card.textContent)),
    search: query => {
      const [input] = find('outline-filter');
      input.value = query;
      input.fire('input');
    },
  };
}

test.beforeEach(() => { setup(); clearOutlineCollapseState(); });

test('a disclosure hides only its own members and preserves header actions, counts and focus', () => {
  const visits = [];
  const { find, expanded, visibleCards } = outline(board, {
    onJumpRegion: id => visits.push(['jump', id]), onStartRegionTour: id => visits.push(['tour', id]),
  });
  const [control] = find('outline-disclosure');
  const [members] = find('outline-members');
  const [head] = find('outline-head');
  assert.equal(control.getAttribute('aria-controls'), members.id);
  control.focus();
  control.fire('click');
  assert.deepEqual(expanded(), ['false', 'true']);
  assert.equal(control.textContent, '▸');
  assert.equal(control.getAttribute('aria-label'), 'Expand region · East');
  assert.equal(members.hidden, true);
  assert.deepEqual(visibleCards(), ['Summit', 'Loose']);
  assert.equal(document.activeElement, control);
  assert.equal(head.descendants('outline-title')[0].textContent, 'East');
  assert.equal(head.descendants('outline-count')[0].textContent, '1');
  assert.equal(head.descendants('outline-review-count')[0].getAttribute('aria-label'), '2 open reviews');
  head.descendants('outline-region')[0].fire('click');
  head.descendants('outline-tour')[0].fire('click');
  assert.deepEqual(visits, [['jump', 'a'], ['tour', 'a']]);
  control.fire('click');
  assert.equal(control.textContent, '▾');
  assert.equal(control.getAttribute('aria-expanded'), 'true');
  assert.equal(members.hidden, false);
});

test('bulk actions count only regions, handle mixed states and leave ungrouped cards visible', () => {
  for (const regions of [[], board.regions.slice(0, 1)]) {
    assert.equal(outline({ ...board, regions }).find('outline-bulk').length, 0);
  }
  for (const [copy, collapse, expand] of [[words.en, 'Collapse all', 'Expand all'], [words.zh, '全部收起', '全部展开']]) {
    const { find, expanded, visibleCards } = outline(board, { copy });
    const [bulk] = find('outline-bulk');
    find('outline-disclosure')[1].fire('click');
    assert.equal(bulk.hidden, false);
    assert.equal(bulk.textContent, collapse);
    bulk.fire('click');
    assert.deepEqual(expanded(), ['false', 'false']);
    assert.deepEqual(visibleCards(), ['Loose']);
    assert.equal(bulk.textContent, expand);
    bulk.fire('click');
    assert.deepEqual(expanded(), ['true', 'true']);
    assert.equal(bulk.textContent, collapse);
    find('outline-disclosure').forEach(button => button.fire('click'));
    assert.equal(bulk.textContent, expand);
    bulk.fire('click');
  }
});

test('search and open reviews reveal matches until the last filter clears', () => {
  const { find, expanded, search, visibleCards } = outline();
  find('outline-disclosure')[0].fire('click');
  const [reviews] = find('outline-review-toggle');
  const [bulk] = find('outline-bulk');
  function forced() {
    assert.deepEqual(expanded(), ['true']);
    assert.equal(find('outline-disclosure')[0].disabled, true);
    assert.equal(bulk.hidden, true);
    assert.deepEqual(visibleCards(), ['Footpath']);
  }
  search('foot');
  forced();
  reviews.fire('click');
  search(' ');
  forced();
  search('EAST');
  reviews.fire('click');
  forced();
  search('absent');
  assert.deepEqual(visibleCards(), []);
  search(' ');
  assert.deepEqual(expanded(), ['false', 'true']);
  assert.equal(find('outline-disclosure')[0].disabled, false);
  assert.equal(bulk.hidden, false);
});

test('board refresh and switching boards restore independent sets of collapsed region IDs', () => {
  outline().find('outline-disclosure')[0].fire('click');
  const other = outline({ ...board, canvas: { id: 'second' } });
  assert.deepEqual(other.expanded(), ['true', 'true']);
  other.find('outline-disclosure')[1].fire('click');
  const refreshed = structuredClone(board);
  const filtered = outline(refreshed, { onlyOpenReviews: true });
  assert.deepEqual(filtered.expanded(), ['true']);
  filtered.find('outline-review-toggle')[0].fire('click');
  assert.deepEqual(filtered.expanded(), ['false', 'true']);
  assert.deepEqual(outline({ ...board, canvas: { id: 'second' } }).expanded(), ['true', 'false']);
  clearOutlineCollapseState();
  assert.deepEqual(outline().expanded(), ['true', 'true']);
});
