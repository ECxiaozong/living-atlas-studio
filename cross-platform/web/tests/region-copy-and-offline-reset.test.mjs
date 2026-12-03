import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { formatRegionMarkdown } from '../board-outline.js';
import { words } from '../logic.js';
import { offlineShare } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

test('region Markdown uses direct cards in top, left, and ID order and preserves body indentation', () => {
  const direct = { parent_region_id: 'ridge', x: 0, y: 1 };
  const board = {
    regions: [
      { id: 'ridge', title: ' North\n ridge # ', x: 0, y: 0 },
      { id: 'nested', title: 'Nested', x: 1, y: 0, parent_region_id: 'ridge' },
      { id: 'empty', title: 'Empty', x: 2, y: 0 },
    ],
    cards: [
      { ...direct, id: 'last', x: 9, title: 'Legacy', display_markdown: '*One more card*' },
      { ...direct, id: 'b', title: '\n ', markdown: ' \t\n' },
      { ...direct, id: 'a', title: ' Plain\n <Title> ', markdown: '\r\n    code\r\n\r\nSecond line  \r\n  \r\n',
        saved_markdown: 'Earlier body', tags: [{ name: '待定' }, { name: 'Field\n notes' },
          { name: 'internal:private' }, { name: 'private', internal: true }, { name: '  ' }] },
      { ...direct, id: 'upper', y: 0, x: 100, title: 'First', saved_markdown: 'Saved body' },
      { ...direct, id: 'nested-card', parent_region_id: 'nested', title: 'Nested card' },
      { ...direct, id: 'loose', parent_region_id: null, title: 'Loose card' },
    ],
  };
  const snapshot = structuredClone(board);
  const expected = [
    '# North ridge \\#', '## First', 'Saved body', '## Plain \\<Title\\>', '**Tags:** 待定, Field notes',
    '    code\n\nSecond line  ', `## ${words.en.untitled}`, '## Legacy', '*One more card*',
  ].join('\n\n') + '\n';
  assert.equal(formatRegionMarkdown(board, 'ridge'), expected);
  assert.equal(formatRegionMarkdown({ ...board, cards: [...board.cards].reverse() }, 'ridge'), expected);
  assert.equal(formatRegionMarkdown(board, 'empty'), '');
  assert.equal(formatRegionMarkdown(board, 'missing'), '');
  assert.deepEqual(board, snapshot);
});

function addRegionContent(board) {
  const [map, margin] = board.cards;
  map.markdown = '## North\n\nMap **notes**';
  map.tags = [{ name: '待定', color: 'ochre' }, { name: 'Field work', color: 'teal' }];
  margin.markdown = 'Margin notes';
  margin.y = -1;
}

const regionMarkdown = locale => [
  '# East', '## Margin', 'Margin notes', '## Map', `**${words[locale].regionMarkdownTags}:** 待定, Field work`,
  '## North\n\nMap **notes**',
].join('\n\n') + '\n';

function openOutline() {
  document.body.querySelector('.outline-toggle').click();
}

for (const [locale, label, confirmation] of [
  ['en', 'Copy region Markdown', 'Copied'], ['zh', '复制分区 Markdown', '已复制'],
]) {
  test(`Studio region copy is localized and keeps header layout fixed in ${locale}`, async ctx => {
    const { nodes } = await studio(locale, addRegionContent);
    openOutline();
    const { drawer, notice, sheet } = nodes;
    const groups = drawer.descendants('outline-head');
    assert.deepEqual(groups.map(head => head.descendants('outline-region-copy').length), [0, 1, 0, 0]);
    assert.equal(groups[0].querySelector('.outline-tour').disabled, false);
    assert.equal(groups[1].children.at(-2).className, 'outline-spotlight');
    const input = drawer.querySelector('.outline-filter');
    input.value = 'Map';
    input.fire('input');
    assert.equal(drawer.descendants('outline-card').length, 1);
    const button = drawer.querySelector('.outline-region-copy');
    assert.equal(button.tag, 'button');
    assert.equal(button.type, 'button');
    assert.equal(button.title, label);
    assert.equal(button.getAttribute('aria-label'), label);
    const header = button.parent;
    const controls = [...header.children];
    const glyph = button.textContent;
    const writes = [];
    navigator.clipboard = { writeText: async value => writes.push(value) };
    ctx.mock.method(globalThis, 'fetch', () => assert.fail('Region copy used the network'));
    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    button.focus();
    button.click();
    button.click();
    await tick();
    assert.deepEqual(writes, [regionMarkdown(locale)]);
    assert.equal(notice.textContent, confirmation);
    assert.equal(notice.hidden, false);
    assert.equal(document.activeElement, button);
    assert.deepEqual(header.children, controls);
    assert.equal(button.textContent, glyph);
    assert.ok(!sheet.open);
    ctx.mock.timers.tick(4200);
    assert.equal(notice.hidden, true);
  });
}

test('plain HTTP leaves region Markdown selected and confirms only a successful copy', async ctx => {
  const { nodes, copy } = await studio('en', addRegionContent);
  const { drawer, notice, sheet } = nodes;
  openOutline();
  assert.equal(location.protocol, 'http:');
  assert.equal(navigator.clipboard, undefined);
  const button = drawer.querySelector('.outline-region-copy');
  const commands = [];
  let allowed = false;
  document.execCommand = command => { commands.push(command); return allowed; };
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  button.click();
  await tick();
  assert.equal(sheet.open, true);
  assert.equal(sheet.querySelector('h2').textContent, copy.copyRegionMarkdown);
  const source = sheet.querySelector('.note-copy-source');
  assert.equal(source.tag, 'textarea');
  assert.equal(source.readOnly, true);
  assert.equal(source.parent.textContent, copy.copyMarkdownManually);
  assert.equal(source.value, regionMarkdown('en'));
  assert.equal(document.activeElement, source);
  assert.deepEqual([source.selectionStart, source.selectionEnd], [0, source.value.length]);
  assert.notEqual(notice.textContent, copy.summaryCopied);
  sheet.close();
  allowed = true;
  button.click();
  await tick();
  assert.deepEqual(commands, ['copy', 'copy']);
  assert.equal(sheet.open, false);
  assert.equal(sheet.querySelector('textarea'), undefined);
  assert.equal(notice.textContent, copy.summaryCopied);
});

test('copy reads the live position of a card while its move is saving', async ctx => {
  const { nodes } = await studio('en', addRegionContent);
  openOutline();
  let finishMove;
  ctx.mock.method(globalThis, 'fetch', (url, options) => {
    assert.equal(url, '/api/cards/move');
    const { x, y } = JSON.parse(options.body);
    return new Promise(resolve => { finishMove = () => resolve(Response.json({ x, y })); });
  });
  const button = nodes.drawer.querySelector('.outline-region-copy');
  const move = nodes.world.descendants('card-move').find(handle => handle.dataset.placementId === 'Margin');
  assert.ok(move.fire('keydown', { key: 'ArrowDown', shiftKey: true }).defaultPrevented);
  assert.equal(nodes.drawer.querySelector('.outline-region-copy'), button);
  const writes = [];
  navigator.clipboard = { writeText: async value => writes.push(value) };
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  button.click();
  await tick();
  assert.deepEqual(writes, [[
    '# East', '## Map', '**Tags:** 待定, Field work', '## North\n\nMap **notes**', '## Margin', 'Margin notes',
  ].join('\n\n') + '\n']);
  finishMove();
  await tick();
});

test('clipboard denial falls back only while the originating region control is current', async () => {
  const { nodes } = await studio('en', addRegionContent);
  openOutline();
  let deny;
  navigator.clipboard = { writeText: () => new Promise((_, reject) => { deny = reject; }) };
  nodes.drawer.querySelector('.outline-region-copy').click();
  const input = nodes.drawer.querySelector('.outline-filter');
  input.value = 'Missing';
  input.fire('input');
  deny(new Error('Denied'));
  await tick();
  assert.ok(!nodes.sheet.open);
  assert.equal(nodes.sheet.querySelector('textarea'), undefined);
  assert.notEqual(nodes.notice.textContent, words.en.summaryCopied);
});

function shareWithFilters() {
  const share = offlineShare([['pending', 'Other subject', 'Unrelated text', 'atlas-card-3', 30, 420]]);
  const { nodes, document } = share;
  const search = nodes['#card-search'];
  search.value = '';
  function query(text) {
    search.value = text;
    search.oninput();
  }
  function key(key, fields = {}) {
    let prevented = false;
    document.listeners.keydown({ key, target: nodes.output, preventDefault: () => { prevented = true; }, ...fields });
    return prevented;
  }
  return { ...share, search, key, query };
}

function assertCleared({ all, pending, cards, nodes, search }) {
  assert.equal(all.attributes['aria-pressed'], 'true');
  assert.equal(pending.attributes['aria-pressed'], 'false');
  assert.equal(nodes['#status-count'].textContent, all.dataset.matchLabel);
  assert.equal(nodes['#status-count'].hidden, false);
  assert.equal(search.value, '');
  assert.equal(nodes['#search-results'].hidden, true);
  assert.equal(nodes['#search-list'].childElementCount, 0);
  assert.equal(nodes['#search-count'].textContent, '');
  assert.equal(nodes.nav.hidden, false);
  assert.equal(nodes['#frame-matches'].hidden, true);
  for (const card of cards) {
    assert.equal(card.matches('.status-dim, .search-dim, .status-match, .search-match'), false);
  }
}

test('offline R clears status and search together and restores the catalog and all cards', () => {
  const share = shareWithFilters();
  const { cards, nodes, key, pending, query } = share;
  pending.click();
  query('Atlas');
  assert.equal(nodes['#search-list'].childElementCount, 2);
  assert.equal(nodes['#frame-matches'].hidden, false);
  assert.equal(cards[1].classList['status-dim'], true);
  assert.equal(cards[2].classList['search-dim'], true);
  assert.equal(key('R'), true);
  assertCleared(share);
  assert.equal(key('r'), false);
});

test('offline r resets either filter alone and leaves inactive whitespace alone', () => {
  const share = shareWithFilters();
  const { key, pending, query, search } = share;
  assert.equal(key('r'), false);
  query(' \t ');
  assert.equal(key('R'), false);
  assert.equal(search.value, ' \t ');
  pending.click();
  assert.equal(key('r'), true);
  assertCleared(share);
  query('unrelated');
  assert.equal(key('r'), true);
  assertCleared(share);
});

test('offline reset defers to dialogs, editable targets, modifiers, and composition', () => {
  const share = shareWithFilters();
  const { document, key, nodes, pending, query, search } = share;
  pending.click();
  query('Atlas');
  const stillFiltered = () => {
    assert.equal(pending.attributes['aria-pressed'], 'true');
    assert.equal(search.value, 'Atlas');
    assert.equal(nodes['#search-list'].childElementCount, 2);
    assert.equal(nodes['#frame-matches'].hidden, false);
  };
  for (const flag of ['ctrlKey', 'metaKey', 'altKey', 'shiftKey', 'isComposing', 'defaultPrevented']) {
    assert.equal(key('R', { [flag]: true }), false, flag);
    stillFiltered();
  }
  assert.equal(key('r', { keyCode: 229 }), false);
  assert.equal(key('r', { target: search }), false);
  assert.equal(key('r', { target: { isContentEditable: true } }), false);
  for (const selector of ['input', 'textarea', 'select', '[contenteditable]']) {
    const editable = { closest: selectors => selectors.split(', ').includes(selector) ? {} : null };
    assert.equal(key('r', { target: editable }), false, selector);
    stillFiltered();
  }
  for (const dialog of [nodes['#shortcuts-help'], nodes['#card-reader']]) {
    dialog.open = true;
    assert.equal(key('r'), false);
    stillFiltered();
    dialog.open = false;
  }
  const select = document.querySelector;
  document.querySelector = selector => selector === 'dialog[open]' ? { open: true } : select(selector);
  assert.equal(key('r'), false);
  stillFiltered();
  document.querySelector = select;
  assert.equal(key('r'), true);
  assertCleared(share);
});

test('shortcuts help lists the bilingual R action and the region control has tokenized touch styling', () => {
  const source = path => readFileSync(new URL(path, import.meta.url), 'utf8');
  const template = source('../../crates/atlas-core/src/export_html.rs');
  const help = template.match(/<dialog id="shortcuts-help"[^>]*>([\s\S]*?)<\/dialog>/)?.[1] ?? '';
  assert.match(help, /<dt><kbd>R<\/kbd><\/dt><dd>清除筛选 \/ <span lang="en">Clear filters<\/span><\/dd>/);
  const css = source('../studio.css');
  assert.match(css, /\.outline-region-copy\s*\{[^}]*border: 1px solid var\(--hairline\)/);
  assert.match(css, /@media \(pointer: coarse\), \(max-width: 839px\) \{[^]*?\.outline-region-copy \{ min-width: 44px; \}/);
});
