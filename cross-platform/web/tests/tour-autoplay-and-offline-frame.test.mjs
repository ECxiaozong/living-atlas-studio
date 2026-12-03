import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { offlineShare, shareScript } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

function send(type, target, fields = {}) {
  const event = Object.assign(new Event(type, { cancelable: true }), fields);
  Object.defineProperty(event, 'target', { value: target });
  document.dispatchEvent(event);
  return event.defaultPrevented;
}

function startRegionTour(world, id) {
  world.descendants('region').find(region => region.dataset.regionId === id).querySelector('.region-tour').click();
}

test('Region Tour playback follows its stop order and yields to navigation and dialogs', async t => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  const other = { id: 'other', title: 'Other board' };
  let otherBoard;
  const { nodes, copy } = await studio('en', (board, nodes) => {
    Object.assign(nodes.viewport, { clientWidth: 800, clientHeight: 600 });
    board.canvases.push(other);
    board.cards[2].parent_region_id = 'East';
    board.cards.push({ ...board.cards[0], id: 'Notes', title: 'Notes', parent_region_id: null,
      saved_markdown: '[[Margin]]', display_markdown: '[[Margin]]' });
    otherBoard = { ...board, canvas: other, cards: [], regions: [] };
  });
  const hud = nodes.board.querySelector('.tour-controls');
  const toggle = hud.querySelector('.tour-autoplay');
  const position = () => hud.querySelector('.tour-position').textContent;
  const control = label => hud.children.find(node => node.getAttribute('aria-label') === label);
  const start = () => startRegionTour(nodes.world, 'East');
  const key = (key, fields, target = nodes.viewport) => send('keydown', target, { key, ...fields });
  const advance = ms => t.mock.timers.tick(ms);
  function expectPlayback(playing) {
    assert.equal(toggle.getAttribute('aria-pressed'), String(playing));
    assert.equal(toggle.getAttribute('aria-label'), playing ? 'Pause tour' : 'Auto-play');
    assert.equal(toggle.title, toggle.getAttribute('aria-label'));
  }

  assert.equal(hud.hidden, true);
  assert.equal(key(' '), false);
  start();
  assert.equal(hud.hidden, false);
  assert.equal(toggle.hidden, false);
  assert.equal(toggle.tag, 'button');
  assert.equal(toggle.type, 'button');
  assert.equal(toggle.getAttribute('aria-keyshortcuts'), 'Space');
  expectPlayback(false);
  assert.equal(position(), 'Stop 1/3 · Map');

  await t.test('the HUD and Space toggle one timer and pause at the final stop', () => {
    toggle.click();
    expectPlayback(true);
    advance(4999);
    assert.equal(position(), 'Stop 1/3 · Map');
    advance(1);
    assert.equal(position(), 'Stop 2/3 · Margin');
    toggle.click();
    expectPlayback(false);
    advance(5000);
    assert.equal(position(), 'Stop 2/3 · Margin');
    assert.equal(key(' ', {}, toggle), true);
    assert.equal(key(' ', { repeat: true }, toggle), true);
    expectPlayback(true);
    advance(5000);
    assert.equal(position(), 'Stop 3/3 · Loose');
    expectPlayback(false);
    assert.equal(toggle.disabled, true);
    advance(5000);
    assert.equal(position(), 'Stop 3/3 · Loose');
  });

  await t.test('manual steps cancel playback from both keyboard and HUD', () => {
    key('ArrowLeft');
    assert.equal(key(' '), true);
    expectPlayback(true);
    control(copy.previousStop).click();
    expectPlayback(false);
    advance(5000);
    assert.equal(position(), 'Stop 1/3 · Map');
    assert.equal(key(' '), true);
    assert.equal(key('ArrowRight'), true);
    expectPlayback(false);
    advance(5000);
    assert.equal(position(), 'Stop 2/3 · Margin');
  });

  await t.test('Space respects text entry, modifier keys and IME composition', () => {
    for (const tag of ['input', 'textarea', 'select']) assert.equal(key(' ', {}, document.createElement(tag)), false);
    const editor = document.createElement('div');
    const child = document.createElement('span');
    editor.setAttribute('contenteditable', '');
    editor.append(child);
    assert.equal(key(' ', {}, child), false);
    for (const flags of [{ shiftKey: true }, { metaKey: true }, { ctrlKey: true }, { altKey: true },
      { isComposing: true }, { keyCode: 229 }]) assert.equal(key(' ', flags), false);
    expectPlayback(false);
    assert.equal(key(' '), true);
    expectPlayback(true);
    assert.equal(key(' '), true);
    expectPlayback(false);
  });

  await t.test('opening Shortcuts, the reader or the palette pauses until explicitly resumed', () => {
    toggle.click();
    assert.equal(key('?', { shiftKey: true }), true);
    assert.equal(nodes.sheet.open, true);
    expectPlayback(false);
    const row = nodes.sheet.descendants('shortcut-row').find(row => row.querySelector('kbd').textContent === 'Space');
    assert.equal(row.children[0].textContent, 'Play/pause tour');
    assert.equal(key(' '), false);
    nodes.sheet.close();
    advance(5000);
    assert.equal(position(), 'Stop 2/3 · Margin');

    toggle.click();
    nodes.world.querySelector('.card-title').click();
    assert.equal(nodes.sheet.classList.contains('card-reader-sheet'), true);
    expectPlayback(false);
    assert.equal(key(' '), false);
    nodes.sheet.close();

    const palette = nodes['command-palette'];
    palette.showModal = function () {
      this.open = true;
      // A native modal moves focus inside when it opens.
      send('focusin', this);
    };
    toggle.click();
    assert.equal(key('k', { ctrlKey: true }), true);
    assert.equal(palette.open, true);
    expectPlayback(false);
    assert.equal(key(' '), false);
    key('Escape');
    advance(5000);
    assert.equal(position(), 'Stop 2/3 · Margin');
  });

  await t.test('exit, card jumps and board switches leave no running timer', async () => {
    toggle.click();
    control(copy.tourExit).click();
    assert.equal(hud.hidden, true);
    expectPlayback(false);
    start();
    advance(5000);
    assert.equal(position(), 'Stop 1/3 · Map');

    toggle.click();
    send('click', nodes.world.querySelector('.atlas-jump-pill'));
    assert.equal(hud.hidden, true);
    expectPlayback(false);
    assert.equal(nodes.viewport.children.find(node => node.id === 'jump-return-pill').hidden, false);
    assert.equal(document.activeElement, nodes.viewport);

    start();
    toggle.click();
    const fetch = globalThis.fetch;
    globalThis.fetch = (url, options) => url === '/api/board?canvas=other' ? Response.json(otherBoard) : fetch(url, options);
    nodes.boards.children.find(node => node.textContent === other.title).click();
    assert.equal(hud.hidden, true);
    expectPlayback(false);
    await tick();
    advance(5000);
    assert.equal(hud.hidden, true);
    assert.equal(nodes.world.descendants('card').length, 0);
  });
});

test('a one-stop tour hides autoplay and a multi-stop tour localizes it in Chinese', async t => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  const { nodes } = await studio('zh', board => {
    board.cards[2].parent_region_id = 'Empty';
  });
  const hud = nodes.board.querySelector('.tour-controls');
  const toggle = hud.querySelector('.tour-autoplay');
  const tour = id => startRegionTour(nodes.world, id);
  tour('Empty');
  assert.equal(hud.hidden, false);
  assert.equal(toggle.hidden, true);
  assert.equal(send('keydown', nodes.viewport, { key: ' ' }), false);
  send('keydown', nodes.viewport, { key: 'Escape' });
  tour('East');
  assert.equal(toggle.hidden, false);
  assert.equal(toggle.getAttribute('aria-label'), '自动演示');
  assert.equal(toggle.title, '自动演示');
  toggle.click();
  assert.equal(toggle.getAttribute('aria-label'), '暂停演示');
  assert.equal(toggle.title, '暂停演示');
  send('keydown', nodes.viewport, { key: '?' });
  const row = nodes.sheet.descendants('shortcut-row').find(row => row.querySelector('kbd').textContent === 'Space');
  assert.equal(row.children[0].textContent, '自动播放/暂停导览');
});

test('Offline HTML Share offers framing only for the current status and search matches', () => {
  const { nodes, all, pending, cut } = offlineShare([], 'zh-Hans');
  const frame = nodes['#frame-matches'];
  const search = nodes['#card-search'];
  const query = value => { search.value = value; search.oninput(); };
  assert.equal(frame.textContent, '居中匹配');
  assert.equal(frame.hidden, true);
  pending.click();
  assert.equal(frame.hidden, false);
  query('references');
  assert.equal(frame.hidden, true, 'disjoint status and search matches');
  all.click();
  assert.equal(frame.hidden, false, 'search alone matches');
  query('missing');
  assert.equal(frame.hidden, true);
  query('  \n ');
  assert.equal(frame.hidden, true);
  cut.click();
  assert.equal(frame.hidden, true, 'status alone has no matches');
  pending.click();
  query('C++ Atlas');
  assert.equal(frame.hidden, false, 'both filters match');
  nodes['#card-search'].value = '';
  search.oninput();
  assert.equal(frame.hidden, false, 'status remains active');
  all.click();
  assert.equal(frame.hidden, true);
});

test('Offline HTML Share frames matching articles with padding at up to 100% zoom', () => {
  const { nodes, pending, all, motion, frames } = offlineShare([
    ['pending', 'Second field', 'Atlas overview', 'atlas-card-3', 1200, 650],
    ['core', 'Distant non-match', 'Other notes', 'atlas-card-4', 5200, 7100],
  ]);
  const frame = nodes['#frame-matches'];
  const search = nodes['#card-search'];
  const pose = () => nodes['#world'].style.transform.match(/translate3d\(([^,]+)px, ([^,]+)px, 0\) scale\(([^)]+)\)/).slice(1).map(Number);
  const expectPose = (centerX, centerY, scale) => {
    const [x, y, zoom] = pose();
    assert.ok(Math.abs(zoom - scale) < 1e-8);
    assert.ok(Math.abs(x + centerX * zoom - 400) < 1e-8);
    assert.ok(Math.abs(y + centerY * zoom - 300) < 1e-8);
  };
  assert.equal(frame.textContent, 'Frame matches');
  pending.click();
  frame.click();
  expectPose(850, 575, (800 - 52) / 1300);
  search.value = 'Atlas overview';
  search.oninput();
  frame.click();
  expectPose(1350, 725, 1);
  assert.equal(nodes.output.textContent, '100%');
  assert.equal(frames.length, 0, 'reduced motion frames immediately');
  all.click();
  search.value = 'Atlas';
  search.oninput();
  motion.matches = false;
  frame.click();
  expectPose(1350, 725, 1);
  assert.equal(frames.length, 1);
  frames.shift()(300);
  expectPose(760, 575, (800 - 52) / 1480);
});

test('the offline frame button ships hidden, uses hairlines and touch sizing, and stays out of print', () => {
  const source = readFileSync(new URL('../../crates/atlas-core/src/export_html.rs', import.meta.url), 'utf8');
  const css = readFileSync(new URL('../../crates/atlas-core/src/board_share/style.css', import.meta.url), 'utf8');
  assert.match(source, /<header class="bar">[\s\S]*?<button id="frame-matches" type="button"[^>]*\shidden>居中匹配<\/button>[\s\S]*?<\/header>/);
  assert.match(css, /#frame-matches\{[^}]*border-color:var\(--bar-edge\)/);
  assert.match(css, /@media \(pointer:coarse\),\(max-width:760px\)\{\s*(?:[^{}]+\{[^}]*\}\s*)*?#frame-matches\{min-height:44px;min-width:44px\}/);
  assert.match(css.split('@media print')[1], /#frame-matches[^{}]*\{display:none\}/);
  assert.doesNotMatch(shareScript, /innerHTML/);
});
