import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { offlineShare, shareScript } from './offline-share.mjs';
import { shortcutGroups } from '../shortcuts-sheet.js';
import { studio } from './studio-fixture.mjs';

function keyEvent(key, target, flags = {}) {
  const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...flags });
  Object.defineProperty(event, 'target', { value: target });
  return event;
}

const typingTargets = () => {
  const editable = document.createElement('div');
  editable.setAttribute('contenteditable', 'plaintext-only');
  const child = document.createElement('span');
  editable.append(child);
  return [...['input', 'textarea', 'select'].map(tag => document.createElement(tag)), child];
};
const ignoredKeys = [
  { ctrlKey: true }, { metaKey: true }, { altKey: true }, { shiftKey: true },
  { isComposing: true }, { keyCode: 229 },
];

for (const [locale, modifier, groupTitle, topLabel] of [
  ['en', 'metaKey', 'Recently opened', 'Back to reader top'],
  ['zh', 'ctrlKey', '最近打开', '回到阅读顶部'],
]) {
  test('Studio palette shows and opens live per-board recents in ' + locale, async () => {
    const other = { id: 'other', title: 'Other board' };
    const literalTitle = '<b>Margin notes</b>';
    let board;
    const { nodes } = await studio(locale, scene => {
      board = scene;
      scene.canvases.push(other);
      for (const [i, title] of ['Atlas', 'Index', literalTitle].entries()) {
        scene.cards.push({ ...scene.cards[2], id: title, title, x: i + 3 });
      }
    });
    const { world, sheet, boards, drawer } = nodes;
    const palette = nodes['command-palette'];
    const input = palette.querySelector('input');
    const group = () => palette.querySelector('.palette-group');
    const recentRows = () => group()?.descendants('palette-result') ?? [];
    const titles = () => recentRows().map(row => row.children[0].textContent);
    const readerId = () => sheet.querySelector('.card-reader')?.dataset.cardId;
    function togglePalette() {
      const event = keyEvent('k', document.activeElement, { [modifier]: true });
      document.dispatchEvent(event);
      assert.ok(event.defaultPrevented);
    }
    function type(query) {
      input.value = query;
      input.fire('input');
    }
    function openCard(title) {
      world.descendants('card-title').find(card => card.textContent === title).click();
      assert.equal(readerId(), title);
    }
    function enter() {
      const event = keyEvent('Enter', input);
      document.dispatchEvent(event);
      assert.ok(event.defaultPrevented);
      assert.equal(palette.open, false);
    }
    let resolveSearch;
    const onSearch = new Promise(resolve => { resolveSearch = resolve; });
    const otherBoard = { ...board, canvas: other, cards: [board.cards.find(card => card.id === 'Loose')] };
    const fetchStudio = globalThis.fetch;
    globalThis.fetch = (path, options) => {
      if (path.startsWith('/api/board')) {
        return Response.json(path.endsWith('canvas=other') ? otherBoard : board);
      }
      if (path.startsWith('/api/search?')) {
        resolveSearch();
        return Response.json([{ kind: 'card', title: 'Index', target_id: 'Index',
          canvas_id: 'board', canvas_title: 'Board', score: 900 }]);
      }
      return fetchStudio(path, options);
    };
    function switchBoard(title) {
      boards.children.find(tab => tab.textContent === title).click();
      return tick();
    }

    togglePalette();
    assert.equal(group(), undefined);
    type('   ');
    assert.equal(group(), undefined);
    togglePalette();

    openCard('Map');
    window.getSelection = () => ({ isCollapsed: true });
    const pager = keyEvent(']', document.activeElement);
    sheet.onkeydown(pager);
    assert.ok(pager.defaultPrevented);
    assert.equal(readerId(), 'Margin');
    sheet.close();
    document.body.querySelector('.outline-toggle').click();
    drawer.descendants('outline-card').find(row => row.textContent.includes('Loose')).click();
    assert.equal(readerId(), 'Loose');
    sheet.close();

    togglePalette();
    assert.deepEqual(titles(), ['Loose', 'Margin', 'Map']);
    assert.equal(recentRows()[1].children[1].textContent, 'East');
    assert.equal(group().querySelector('.palette-group-heading').textContent, groupTitle);
    assert.equal(group().getAttribute('role'), 'group');
    type('Index');
    assert.equal(group(), undefined);
    await onSearch;
    await tick();
    assert.equal(group(), undefined);
    enter();
    assert.ok(sheet.open);
    assert.equal(readerId(), 'Index');
    sheet.close();

    openCard('Atlas');
    openCard(literalTitle);
    openCard('Margin');
    sheet.close();
    togglePalette();
    assert.deepEqual(titles(), ['Margin', literalTitle, 'Atlas', 'Index', 'Loose']);
    assert.equal(recentRows()[1].children[0].children.length, 0);
    assert.equal(input.getAttribute('aria-activedescendant'), recentRows()[0].id);
    assert.equal(palette.descendants('palette-result').filter(row => row.children[0].textContent === 'Margin').length, 1);
    type('   ');
    assert.deepEqual(titles(), ['Margin', literalTitle, 'Atlas', 'Index', 'Loose']);
    recentRows()[3].click();
    assert.equal(palette.open, false);
    assert.equal(readerId(), 'Index');
    togglePalette();
    assert.deepEqual(titles(), ['Index', 'Margin', literalTitle, 'Atlas', 'Loose']);
    enter();
    assert.ok(sheet.open);
    assert.equal(readerId(), 'Index');
    assert.equal(document.activeElement, sheet.querySelector('h2'));
    sheet.close();

    await switchBoard(other.title);
    togglePalette();
    assert.equal(group(), undefined); // The same live ID has no reading history on this board.
    togglePalette();
    openCard('Loose');
    sheet.close();
    togglePalette();
    assert.deepEqual(titles(), ['Loose']);
    togglePalette();

    const previousCards = board.cards;
    board.cards = previousCards.filter(card => !['Index', 'Loose'].includes(card.id));
    const loading = switchBoard(board.canvas.title);
    togglePalette();
    await loading;
    assert.deepEqual(titles(), ['Margin', literalTitle, 'Atlas']);
    togglePalette();

    await switchBoard(other.title);
    board.cards = [];
    await switchBoard(board.canvas.title);
    togglePalette();
    assert.equal(group(), undefined);
    togglePalette();
    await switchBoard(other.title);
    board.cards = previousCards;
    await switchBoard(board.canvas.title);
    togglePalette();
    assert.equal(group(), undefined); // Cards pruned during earlier renders stay absent until opened.
  });

  test('Studio reader T respects typing, editing, overlays and motion in ' + locale, async () => {
    const { nodes, copy } = await studio(locale);
    const { world, sheet } = nodes;
    const top = nodes['reader-back-to-top'];
    function press(key, flags, target = sheet) {
      const event = keyEvent(key, target, flags);
      sheet.onkeydown?.(event);
      return event.defaultPrevented;
    }
    assert.equal(top.getAttribute('aria-keyshortcuts'), 'T');
    assert.deepEqual(shortcutGroups(copy)[2].rows.find(([, key]) => key === 'T'), [topLabel, 'T']);
    assert.equal(press('t'), false);
    world.querySelector('.card-title').click();
    const reader = sheet.querySelector('.card-reader');
    const moves = [];
    reader.scrollTo = options => { moves.push(options); reader.scrollTop = options.top; };
    for (const [key, reduced, behavior] of [['t', false, 'smooth'], ['T', true, 'auto']]) {
      globalThis.matchMedia = query => ({ matches: reduced && query === '(prefers-reduced-motion: reduce)' });
      reader.scrollTop = 1;
      reader.fire('scroll');
      assert.equal(top.hidden, true);
      assert.ok(press(key));
      assert.equal(reader.scrollTop, 0);
      assert.deepEqual(moves.at(-1), { top: 0, behavior });
      assert.equal(press(key), false);
    }
    reader.scrollTop = 25;
    for (const flags of ignoredKeys) assert.equal(press('t', flags), false);
    for (const target of typingTargets()) assert.equal(press('T', {}, target), false);
    const overlay = document.createElement('dialog');
    overlay.open = true;
    const queryAll = document.querySelectorAll.bind(document);
    document.querySelectorAll = selector => selector === 'dialog[open]' ? [sheet, overlay] : queryAll(selector);
    assert.equal(press('t'), false);
    document.querySelectorAll = queryAll;
    document.dispatchEvent(keyEvent('k', sheet, { [modifier]: true }));
    assert.ok(nodes['command-palette'].open);
    assert.equal(press('t'), false);
    document.dispatchEvent(keyEvent('Escape', sheet));
    const addLink = sheet.querySelector('.card-links').querySelector('[aria-controls="card-link-form"]');
    addLink.click();
    assert.equal(press('t'), false);
    addLink.click();
    assert.equal(reader.scrollTop, 25);
    assert.equal(moves.length, 2);
    sheet.querySelectorAll('button').find(button => button.textContent === copy.editCard).click();
    assert.ok(sheet.querySelector('textarea'));
    assert.equal(press('t'), false);
    sheet.fire('cancel');
    sheet.close();
    assert.equal(press('t'), false);
  });
}

test('offline reader T scrolls only the open reader and honors text entry and motion', () => {
  const { nodes, document, motion, eligible } = offlineShare();
  const reader = nodes['#card-reader'];
  const moves = [];
  reader.scrollTo = options => { moves.push({ ...options }); reader.scrollTop = options.top; };
  function press(key, flags, target = reader) {
    const event = keyEvent(key, target, flags);
    document.listeners.keydown(event);
    return event.defaultPrevented;
  }
  reader.scrollTop = 25;
  assert.equal(press('t'), false);
  eligible.click();
  for (const [key, reduced, behavior] of [['t', false, 'smooth'], ['T', true, 'auto']]) {
    motion.matches = reduced;
    reader.scrollTop = 1;
    reader.listeners.scroll();
    assert.equal(nodes['#reader-top'].hidden, true);
    assert.ok(press(key));
    assert.equal(reader.scrollTop, 0);
    assert.deepEqual(moves.at(-1), { top: 0, behavior });
    assert.equal(press(key), false);
  }
  reader.scrollTop = 25;
  for (const flags of ignoredKeys) assert.equal(press('t', flags), false);
  for (const selector of ['input', 'textarea', 'select', '[contenteditable]', '[contenteditable]:not([contenteditable="false"])']) {
    assert.equal(press('T', {}, { closest: selectors => selectors.split(', ').includes(selector) }), false);
  }
  assert.equal(press('t', {}, { isContentEditable: true, closest: () => null }), false);
  document.querySelectorAll = selector => selector === 'dialog[open]' ? [reader, { open: true }] : [];
  assert.equal(press('T'), false);
  assert.equal(reader.scrollTop, 25);
  reader.close();
  assert.equal(press('t'), false);
  assert.equal(moves.length, 2);
});

test('offline export declares the reader and its T shortcut without HTML injection APIs', () => {
  const template = readFileSync(new URL('../../crates/atlas-core/src/export_html.rs', import.meta.url), 'utf8');
  assert.match(template, /<dialog id="card-reader">[\s\S]*?<button id="reader-top"[^>]*aria-keyshortcuts="T"/);
  assert.doesNotMatch(shareScript, /innerHTML/);
});
