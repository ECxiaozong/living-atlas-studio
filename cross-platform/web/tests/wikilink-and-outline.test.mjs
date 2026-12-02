import test from 'node:test';
import { Element, setup } from './editor-dom.mjs';
import assert from 'node:assert/strict';
import { words } from '../logic.js';
import { applyWikiLinkInsertion, attachWikiLinkAutocomplete, findWikiLinkQuery, rankWikiLinkCandidates } from '../wikilink-autocomplete.js';
import { buildBoardOutline, filterBoardOutline, renderBoardOutline } from '../board-outline.js';

const board = {
  regions: [
    { id: 'east', title: 'Eastern ridge', x: 40, y: 10, parent_region_id: 'north' },
    { id: 'north', title: 'North', x: 0, y: 0 },
    { id: 'west', title: 'West', x: 0, y: 10 },
  ],
  cards: [
    { id: 'edge', title: 'Northern edge', x: 10, y: 4, parent_region_id: 'east', tags: [{ name: '待确认' }] },
    { id: 'peak', title: '山峰', x: 0, y: 4, parent_region_id: 'east', tags: [{ name: '已确认' }] },
    { id: 'loose', title: 'Facing North', x: 0, y: 0 },
    { id: 'orphan', title: 'Footpath', x: 1, y: 1, parent_region_id: 'gone', tags: [{ name: '风险' }] },
  ],
  marks: [
    { target_id: 'west', resolved: false }, { target_id: 'edge', resolved: false },
    { target_id: 'edge', resolved: false }, { target_id: 'east', resolved: false },
    { target_id: 'peak', resolved: true }, { target_id: 'loose', resolved: false },
    { target_id: 'gone', resolved: false },
  ],
};

test('detects only a live same-line opener at the UTF-16 caret', () => {
  for (const [before, after, expected] of [
    ['[[', '', ''], ['See [[North', ' later', 'North'], ['⛰️ 链接[[山', ']]。', '山'],
    ['[[old]] then [[new', '', 'new'], ['[[old\n[[山', '', '山'], ['\\\\[[pair', '', 'pair'],
    ['[', '[', null], ['[[x]]', '', null], ['[[x]] words', '', null], ['\\[[literal', '', null],
    ['[[old]] \\[[new', '', null], ['[[x\nnext', '', null], ['[[x\rnext', '', null],
  ]) {
    const result = findWikiLinkQuery(before + after, before.length);
    assert.deepEqual(result, expected === null ? null : { start: before.lastIndexOf('[['), query: expected }, before);
  }
});

test('ranks all titles before capping eight, preserves ties and localizes kind stamps', () => {
  const noisy = Array.from({ length: 12 }, (_, i) => ({ title: 'Far north ' + i, id: 'r' + i }));
  const ranked = rankWikiLinkCandidates({ ...board, regions: [...noisy, ...board.regions] }, 'nOrTh');
  assert.deepEqual(ranked.map(item => item.id), ['north', 'edge', 'r0', 'r1', 'r2', 'r3', 'r4', 'r5']);
  assert.deepEqual(ranked[0], { id: 'north', title: 'North', kind: 'region', subtitle: 'Region' });
  assert.equal(ranked[1].subtitle, 'Card');
  assert.deepEqual(rankWikiLinkCandidates(board, '峰', words.zh), [
    { id: 'peak', title: '山峰', kind: 'card', subtitle: '卡片' },
  ]);
  assert.equal(rankWikiLinkCandidates(board, '', words.zh)[0].subtitle, '区域');
  assert.deepEqual(rankWikiLinkCandidates(null, ''), []);
  assert.deepEqual(rankWikiLinkCandidates(board, 'absent'), []);
});

test('inserts at the caret, reuses closing brackets, and preserves surrounding prose', () => {
  const candidate = { title: '山峰🌄' };
  for (const tail of [' after', ']] after']) {
    const before = '🗺 [[山';
    const result = applyWikiLinkInsertion(before + tail, before.length, candidate);
    assert.deepEqual(result, { text: '🗺 [[山峰🌄]] after', caret: '🗺 [[山峰🌄]]'.length });
  }
  assert.deepEqual(applyWikiLinkInsertion('closed [[x]]', 12, candidate), { text: 'closed [[x]]', caret: 12 });
});

function editor() {
  setup();
  const dialog = new Element('dialog');
  const input = new Element('textarea');
  document.body.append(dialog);
  dialog.append(input);
  input.value = '';
  input.setSelectionRange(0, 0);
  const detach = attachWikiLinkAutocomplete(input, () => board, words.en);
  input.focus();
  const type = (value, caret = value.length) => {
    input.value = value;
    input.setSelectionRange(caret, caret);
    input.fire('input');
  };
  const key = (key, other) => input.fire('keydown', { key, ...other });
  return { dialog, input, detach, type, key, popup: dialog.descendants('wikilink-popover')[0] };
}

test('keyboard selection wraps, Enter and Tab insert, and Escape dismisses only the popup', () => {
  const { input, popup, type, key, detach } = editor();
  type('See [[n]]!', 7);
  const rows = popup.descendants('wikilink-row');
  assert.equal(rows[0].getAttribute('aria-selected'), 'true');
  assert.ok(key('ArrowDown').defaultPrevented);
  assert.equal(rows[1].getAttribute('aria-selected'), 'true');
  assert.equal(input.getAttribute('aria-activedescendant'), rows[1].id);
  assert.ok(key('Enter').defaultPrevented);
  assert.equal(input.value, 'See [[Northern edge]]!');
  assert.equal(input.selectionStart, input.value.length - 1);
  assert.ok(popup.hidden);
  type('[[n');
  key('ArrowUp');
  assert.ok(key('Tab').defaultPrevented);
  assert.equal(input.value, '[[Facing North]]');
  type('[[峰');
  assert.ok(key('Escape').defaultPrevented);
  input.fire('selectionchange');
  assert.ok(popup.hidden);
  assert.equal(key('Enter').defaultPrevented, false);
  assert.equal(input.value, '[[峰');
  type('[[no match');
  assert.equal(key('Tab').defaultPrevented, false);
  detach();
});

test('pointer tap keeps editor focus, inserts once, and fits a narrow visual viewport', () => {
  const { input, popup, detach, dialog, type } = editor();
  window.visualViewport = { width: 240, height: 300, offsetLeft: 18, offsetTop: 10 };
  type('[[山');
  assert.equal(popup.style.left, '32px');
  assert.ok(parseFloat(popup.style.left) + popup.offsetWidth <= 258);
  const [row] = popup.descendants('wikilink-row');
  assert.ok(row.fire('pointerdown', { pointerType: 'touch' }).defaultPrevented);
  let edits = 0;
  input.addEventListener('input', () => edits++);
  row.fire('click');
  assert.equal(input.value, '[[山峰]]');
  assert.equal(input.selectionEnd, input.value.length);
  assert.equal(document.activeElement, input);
  assert.equal(edits, 1);
  type('[[');
  popup.descendants('wikilink-row')[0].fire('click');
  assert.equal(input.value, '[[Eastern ridge]]');
  detach();
  type('[[');
  assert.equal(dialog.descendants('wikilink-popover').length, 0);
  assert.equal(input.getAttribute('aria-controls'), undefined);
});

test('composition, selection and blur defer to native editing', () => {
  const { input, popup, type, key, detach } = editor();
  type('[[');
  input.fire('compositionstart');
  type('[[山');
  assert.ok(popup.hidden);
  assert.equal(key('Enter', { isComposing: true }).defaultPrevented, false);
  input.fire('compositionend');
  assert.equal(popup.hidden, false);
  input.setSelectionRange(0, 3);
  input.fire('selectionchange');
  assert.ok(popup.hidden);
  input.setSelectionRange(3, 3);
  input.fire('selectionchange');
  assert.equal(popup.hidden, false);
  input.fire('blur');
  assert.ok(popup.hidden);
  detach();
});

test('outline sorts regions and direct members, groups loose cards, counts only open reviews', () => {
  const snapshot = structuredClone(board);
  const { groups, loose } = buildBoardOutline(board);
  assert.deepEqual(groups.map(({ region, cards, cardCount, openReviewCount, hasTour }) =>
    [region.id, cards.map(c => c.id), cardCount, openReviewCount, hasTour]), [
    ['north', [], 0, 0, true], ['west', [], 0, 1, false], ['east', ['peak', 'edge'], 2, 3, true],
  ]);
  assert.deepEqual(loose.cards.map(c => c.id), ['loose', 'orphan']);
  assert.equal(loose.cardCount, 2);
  assert.equal(loose.openReviewCount, 1);
  assert.deepEqual(board, snapshot);
  assert.equal(buildBoardOutline(null).loose.cardCount, 0);
});

test('outline filters region and card titles in place and routes each action to its own ID', () => {
  setup();
  const visits = [];
  const root = renderBoardOutline(board, { copy: words.zh, activeId: 'peak',
    onJumpRegion: id => visits.push(['region', id]), onJumpCard: id => visits.push(['card', id]),
    onStartRegionTour: id => visits.push(['tour', id]),
  });
  const find = name => root.descendants(name);
  assert.deepEqual(find('outline-count').map(node => Number(node.textContent)), [0, 0, 2, 2]);
  assert.equal(find('outline-tour')[1].disabled, true);
  const input = find('outline-filter')[0];
  const filter = value => { input.value = value; input.fire('input'); };
  filter('EAST');
  assert.equal(find('outline-group').length, 1);
  assert.deepEqual(find('outline-region')[0].descendants('search-hit').map(mark => mark.textContent), ['East']);
  assert.equal(find('search-hit').length, 1);
  assert.equal(find('outline-card').length, 2);
  assert.equal(find('outline-card')[0].getAttribute('aria-current'), 'location');
  assert.deepEqual(find('outline-dot').map(node => node.className), [
    'outline-dot terracotta', 'outline-dot sage', 'outline-dot brass',
  ]);
  find('outline-region')[0].fire('click');
  find('outline-tour')[0].fire('click');
  filter('峰');
  assert.deepEqual(find('outline-title').map(node => node.textContent), ['Eastern ridge', '山峰']);
  assert.deepEqual(find('outline-card')[0].descendants('search-hit').map(mark => [mark.tag, mark.textContent]), [['mark', '峰']]);
  find('outline-card')[0].fire('click');
  filter('FOOT');
  assert.deepEqual(find('outline-title').map(node => node.textContent), ['未分组', 'Footpath']);
  assert.equal(find('outline-tour').length, 0);
  find('outline-card')[0].fire('click');
  assert.deepEqual(visits, [['region', 'east'], ['tour', 'east'], ['card', 'peak'], ['card', 'orphan']]);
  filter('absent');
  assert.equal(find('empty')[0].textContent, words.zh.noOutlineMatches);
  filter('');
  assert.equal(find('outline-group').length, 4);
  assert.equal(find('search-hit').length, 0);
});

test('review filtering keeps marked regions and direct card matches in reading order', () => {
  const outline = buildBoardOutline(board);
  const original = structuredClone(outline);
  const rows = (query, onlyOpenReviews = true) =>
    filterBoardOutline(outline, { query, onlyOpenReviews, copy: words.zh })
      .map(group => [group.region?.id ?? null, group.cards.map(card => card.id)]);
  assert.deepEqual(rows(''), [['west', []], ['east', ['edge']], [null, ['loose']]]);
  assert.deepEqual(rows(' EaST '), [['east', ['edge']]]);
  assert.deepEqual(rows('NORTH'), [['east', ['edge']], [null, ['loose']]]);
  assert.deepEqual(rows('未分组'), [[null, ['loose']]]);
  assert.deepEqual(rows('峰'), []);
  assert.deepEqual(rows('峰', false), [['east', ['peak']]]);
  assert.deepEqual(outline, original);
});

test('review toggle shows the board total and combines with the current search in either order', () => {
  setup();
  const root = renderBoardOutline(board, { copy: words.en });
  const [controls] = root.descendants('outline-controls');
  const [input, toggle] = controls.children;
  const titles = () => root.descendants('outline-title').map(node => node.textContent);
  assert.equal(toggle.type, 'button');
  assert.equal(toggle.textContent, 'Open Reviews5');
  assert.equal(toggle.getAttribute('aria-pressed'), 'false');
  assert.equal(Number(toggle.descendants('outline-review-total')[0].textContent), 5);
  input.value = 'Eastern';
  input.fire('input');
  toggle.fire('click');
  assert.equal(toggle.getAttribute('aria-pressed'), 'true');
  assert.deepEqual(titles(), ['Eastern ridge', 'Northern edge']);
  input.value = 'Footpath';
  input.fire('input');
  assert.equal(root.descendants('empty')[0].textContent, words.en.noOutlineMatches);
  assert.equal(Number(toggle.descendants('outline-review-total')[0].textContent), 5);
  toggle.fire('click');
  assert.equal(toggle.getAttribute('aria-pressed'), 'false');
  assert.deepEqual(titles(), [words.en.ungrouped, 'Footpath']);
});

for (const [locale, counts, reviews, empty] of [
  ['zh', '3 个区域 · 4 张卡片', '5 条待审阅', '0 个区域 · 0 张卡片'],
  ['en', '3 regions · 4 cards', '5 open reviews', '0 regions · 0 cards'],
]) {
  test(`outline caption in ${locale} retains whole-board totals while filtering`, () => {
    setup();
    const options = { copy: words[locale] };
    const root = renderBoardOutline(board, options);
    const [caption, controls] = root.children;
    assert.equal(caption.className, 'outline-totals');
    assert.equal(controls.className, 'outline-controls');
    const [input, toggle] = controls.children;
    assert.equal(caption.textContent, counts + ' · ' + reviews);
    input.value = 'absent';
    input.fire('input');
    toggle.fire('click');
    assert.equal(root.descendants('outline-card').length, 0);
    assert.equal(caption.textContent, counts + ' · ' + reviews);

    const resolved = board.marks.map(mark => ({ ...mark, resolved: true }));
    assert.equal(renderBoardOutline({ ...board, marks: resolved }, options).children[0].textContent, counts);
    assert.equal(renderBoardOutline({}, options).children[0].textContent, empty);
    const single = { regions: [board.regions[0]], cards: [board.cards[0]], marks: [board.marks[1]] };
    assert.equal(renderBoardOutline(single, options).children[0].textContent, locale === 'en'
      ? '1 region · 1 card · 1 open review' : '1 个区域 · 1 张卡片 · 1 条待审阅');
  });
}

test('re-render restores the active toggle only while the board has open reviews', () => {
  setup();
  const options = { copy: words.zh, onlyOpenReviews: true, initialFilter: 'East' };
  const root = renderBoardOutline(board, options);
  const [toggle] = root.descendants('outline-review-toggle');
  assert.equal(toggle.textContent, '有待审阅5');
  assert.equal(toggle.getAttribute('aria-pressed'), 'true');
  assert.equal(root.descendants('outline-card').length, 1);
  for (const marks of [[], [{ target_id: 'edge', resolved: true }]]) {
    const cleared = renderBoardOutline({ ...board, marks }, options);
    assert.equal(cleared.descendants('outline-review-toggle').length, 0);
    assert.equal(cleared.descendants('outline-card').length, 2);
  }
});
