import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { boardTagInventory, formatBoardTagsMarkdown } from '../board-filter.js';
import { offlineShare } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

const tags = (...names) => names.map(name => ({ name }));
function paletteUI(nodes) {
  const dialog = nodes['command-palette'];
  const input = dialog.querySelector('input');
  return {
    dialog,
    open() {
      document.fire('keydown', { key: 'k', ctrlKey: true });
      assert.equal(dialog.open, true);
    },
    rows(query = '') {
      input.value = query;
      input.fire('input');
      return dialog.descendants('palette-result');
    },
  };
}

test('the palette omits Copy Board Tags for a board with only private or blank tags', async () => {
  const { nodes } = await studio('zh', ({ cards }) => {
    cards[0].tags = [...tags('  ', 'Internal:layout', '__meta'), { name: 'hidden', internal: true }];
  });
  const palette = paletteUI(nodes);
  palette.open();
  assert.ok(palette.rows().every(row => !row.textContent.includes('复制画板标签清单')));
  assert.equal(palette.rows('复制画板标签清单').length, 0);
  assert.equal(palette.rows('#').length, 0);
  document.fire('keydown', { key: 'Escape' });
});

test('tag search spotlights matching cards and Copy Board Tags uses the plain-HTTP clipboard fallback', async () => {
  const { nodes, writes } = await studio('en', ({ canvas, cards }) => {
    canvas.title = ' Field\n notes ';
    cards[0].tags = tags('已定稿', 'Combat', '战斗', 'Line\n break');
    cards[0].reader_state.tags = [...cards[0].tags, ...tags('todo', '待确认', 'Final', 'Combat')];
    cards[1].tags = tags(' Combat ', '已砍项', 'risk');
  });
  const palette = paletteUI(nodes);
  palette.open();
  assert.ok(!palette.rows().some(row => row.children[0].textContent.startsWith('#')));
  for (const [query, name, hit, count] of [
    ['#combat', 'Combat', 'Combat', 'Tag · 2'], ['#omba', 'Combat', 'omba', 'Tag · 2'], ['战斗', '战斗', '战斗', 'Tag · 1'],
  ]) {
    const [row] = palette.rows(query);
    assert.equal(row.children[0].textContent, '#' + name);
    assert.deepEqual(row.descendants('search-hit').map(mark => mark.textContent), [hit]);
    assert.equal(row.children[1].textContent, count);
    row.click();
    assert.equal(palette.dialog.open, false);
    const active = nodes.filters.querySelector('[data-preset="tag:' + name + '"]');
    assert.equal(active.getAttribute('aria-pressed'), 'true');
    assert.equal(document.activeElement, active);
    assert.deepEqual(nodes.world.descendants('spotlight-match').map(card => card.dataset.cardId),
      count === 'Tag · 1' ? ['Map'] : ['Map', 'Margin']);
    palette.open();
  }

  const expected = '# Board Tags — Field notes\n\nTagged cards: 2 · Unique custom tags: 3\n\n' +
    '## Statuses\n\n- pending: 1\n- final: 1\n- risk: 1\n- cut: 1\n\n' +
    '## Custom Tags\n\n- #Combat (2)\n- #Line break (1)\n- #战斗 (1)\n';
  assert.equal(navigator.clipboard, undefined);
  let allowed = false;
  const copies = [];
  document.execCommand = command => {
    const source = document.activeElement;
    copies.push([command, source.value.slice(source.selectionStart, source.selectionEnd)]);
    assert.ok(source.readOnly);
    return allowed;
  };
  const copy = () => palette.rows('Copy Board Tags')[0].click();
  copy();
  await tick();
  assert.equal(palette.dialog.open, false);
  assert.ok(nodes.sheet.open);
  assert.equal(nodes.sheet.querySelector('textarea'), document.activeElement);
  allowed = true;
  palette.open();
  copy();
  await tick();
  assert.deepEqual(copies, [['copy', expected], ['copy', expected]]);
  assert.equal(nodes.sheet.open, false);
  assert.deepEqual(writes, []);
});

test('a status-only board copies the latest saved status through the Clipboard API', async () => {
  const { nodes } = await studio('zh-CN', ({ cards }) => {
    cards[0].reader_state.tags = cards[0].tags = tags('待定');
  });
  let save;
  const fetchBoard = globalThis.fetch;
  globalThis.fetch = (url, options) => url === '/api/tags' ? new Promise(resolve => { save = resolve; }) : fetchBoard(url, options);
  nodes.world.descendants('tag').find(chip => chip.textContent === '待定').click();
  const palette = paletteUI(nodes);
  palette.open();
  const [row] = palette.rows('复制画板标签清单');
  save(Response.json({ tags: tags('已定稿'), layout_revision: 1 }));
  await tick();
  const copies = [];
  navigator.clipboard = { writeText: async text => copies.push(text) };
  row.click();
  await tick();
  assert.deepEqual(copies, ['# Board Tags — Board\n\nTagged cards: 1 · Unique custom tags: 0\n\n## Statuses\n\n- final: 1\n']);
  assert.equal(palette.dialog.open, false);
});

test('Markdown omits empty sections and follows CLI name ordering independent of card order', () => {
  function markdown(cards) {
    return formatBoardTagsMarkdown(boardTagInventory({ cards }));
  }
  assert.equal(markdown([{ tags: tags('Todo', '待定') }]),
    '# Board Tags — Untitled\n\nTagged cards: 1 · Unique custom tags: 0\n\n## Statuses\n\n- pending: 1\n');
  const cards = ['\u{10000}', '\uE000', 'alpha', 'Alpha'].map(name => ({ tags: tags(name) }));
  const expected = '# Board Tags — Untitled\n\nTagged cards: 4 · Unique custom tags: 4\n\n' +
    '## Custom Tags\n\n- #Alpha (1)\n- #alpha (1)\n- #\uE000 (1)\n- #\u{10000} (1)\n';
  assert.equal(markdown(cards), expected);
  assert.equal(markdown(cards.reverse()), expected);
});

test('offline locate closes the reader and focuses and centers its current page by button, g or G', () => {
  const { nodes, document, eligible, other, motion, frames } = offlineShare();
  const { dialog, '#world': world, '#viewport': viewport, '#reader-locate': locate } = nodes;
  function key(key, fields = {}, target = dialog) {
    let prevented = false;
    document.listeners.keydown({ key, target, preventDefault() { prevented = true; }, ...fields });
    return prevented;
  }
  assert.equal(key('g'), false);
  eligible.click();
  for (const flag of ['ctrlKey', 'metaKey', 'altKey', 'shiftKey', 'repeat', 'isComposing', 'defaultPrevented']) {
    assert.equal(key('G', { [flag]: true }), false);
  }
  for (const field of ['input', 'textarea', 'select']) {
    assert.equal(key('g', {}, { closest: selector => selector.includes(field) }), false);
  }
  assert.equal(key('g', {}, { isContentEditable: true }), false);
  assert.equal(key('g', { keyCode: 229 }), false);
  const lightbox = { open: true };
  document.querySelectorAll = selector => selector === 'dialog[open]' ? [dialog, lightbox].filter(node => node.open) : [];
  assert.equal(key('g'), false);
  assert.ok(dialog.open);
  lightbox.open = false;
  function centered(card) {
    assert.equal(dialog.open, false);
    assert.equal(document.activeElement, card);
    assert.equal(card.attributes['data-located'], '');
    const [, x, y, scale] = world.style.transform.match(/translate3d\(([-.\d]+)px, ([-.\d]+)px, 0\) scale\(([.\d]+)\)/);
    assert.equal(Number(x) + (card.offsetLeft + card.offsetWidth / 2) * scale, viewport.clientWidth / 2);
    assert.equal(Number(y) + (card.offsetTop + card.offsetHeight / 2) * scale, viewport.clientHeight / 2);
  }
  nodes['#reader-next'].click();
  locate.click();
  centered(other);
  for (const shortcut of ['g', 'G']) {
    other.click();
    nodes['#reader-prev'].click();
    nodes['#fit'].click();
    const start = world.style.transform;
    motion.matches = false;
    assert.ok(key(shortcut));
    assert.equal(frames.length, 1);
    frames.shift()(150);
    assert.notEqual(world.style.transform, start);
    frames.shift()(300);
    centered(eligible);
    motion.matches = true;
  }
});

test('offline reader locate has a touch-sized target and stays out of print', () => {
  const css = readFileSync(new URL('../../crates/atlas-core/src/board_share/style.css', import.meta.url), 'utf8');
  const touch = css.split('@media (pointer:coarse),(max-width:760px)')[1].split('\n}')[0];
  assert.match(touch, /#reader-locate[^{]*\{[^}]*min-height:44px[^}]*min-width:44px/);
  assert.match(css.split('@media print')[1], /#reader-locate[^{]*\{\s*display:none/);
});
