import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { paletteEntries, paletteResults } from '../palette.js';
import { words } from '../logic.js';
import { studio } from './studio-fixture.mjs';

function press(key, target, flags = {}) {
  const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...flags });
  Object.defineProperty(event, 'target', { value: target });
  document.dispatchEvent(event);
  return event;
}

function wireDialogs() {
  document.querySelector = selector => selector === 'dialog[open]'
    ? document.body.querySelectorAll('dialog').find(dialog => dialog.open)
    : document.body.querySelector(selector);
}

for (const [locale, region, tag, shortcut] of [
  ['en', 'Region', 'Tag', 'Switch Review & Health tabs'],
  ['zh', '区域', '标签', '切换评审与体检标签页'],
]) {
  test('palette renders and refreshes direct region and current-board tag counts in ' + locale, async ctx => {
    let board;
    const { nodes, copy } = await studio(locale, scene => {
      board = scene;
      const tags = (...names) => names.map(name => ({ name }));
      scene.cards[0].reader_state.tags = tags('Notes', 'Notes', 'Internal:layout', 'pending');
      scene.cards[1].tags = tags(' Notes ');
      scene.cards[2].tags = [{ name: 'Notes', internal: true }];
      scene.canvases.push({ id: 'archive', title: 'Archive' });
    });
    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    const regionHit = (id, title, count, canvas_id = 'board') => ({
      kind: 'region', target_id: id, canvas_id, title, count, score: 300,
    });
    let hits = [
      regionHit('Parent', 'Parent Notes', 0),
      regionHit('East', 'East Notes', 2),
      regionHit('other', 'Archived Notes', 3, 'archive'),
    ];
    let finishReload;
    const fetchStudio = globalThis.fetch;
    globalThis.fetch = (path, options) => {
      if (path.startsWith('/api/search?')) return Response.json(hits);
      if (path === '/api/board?canvas=board') return new Promise(resolve => { finishReload = resolve; });
      return fetchStudio(path, options);
    };
    const dialog = nodes['command-palette'];
    const input = dialog.querySelector('input');
    async function search() {
      press('k', nodes.viewport, { ctrlKey: true });
      assert.equal(dialog.open, true);
      input.value = '#notes';
      input.fire('input');
      ctx.mock.timers.tick(130);
      await tick();
    }
    function metadata() {
      return dialog.descendants('palette-result').map(row => {
        assert.deepEqual(row.children.map(child => child.tag), ['strong', 'small']);
        return row.children.map(child => child.textContent);
      });
    }
    const initial = [
      ['#Notes', tag + ' · 2'], ['Parent Notes', region + ' · 0'],
      ['East Notes', region + ' · 2'], ['Archived Notes', region + ' · 3'],
    ];
    await search();
    assert.deepEqual(metadata(), initial);
    press('Escape', input);

    nodes['header-actions'].querySelector('[aria-label="' + copy.refresh + '"]').click();
    await tick();
    await search();
    assert.deepEqual(metadata(), initial);
    dialog.descendants('palette-result')[1].scrollIntoView = () => {};
    press('ArrowDown', input);
    assert.equal(dialog.descendants('palette-result')[1].getAttribute('aria-selected'), 'true');

    // Move one card to the parent and remove the other while the palette is open.
    board.cards[0].parent_region_id = 'Parent';
    board.cards.splice(1, 1);
    hits = [regionHit('Parent', 'Parent Notes', 1), regionHit('East', 'East Notes', 0), hits[2]];
    finishReload(Response.json(board));
    await tick();
    ctx.mock.timers.tick(130);
    await tick();
    assert.deepEqual(metadata(), [
      ['#Notes', tag + ' · 1'], ['Parent Notes', region + ' · 1'],
      ['East Notes', region + ' · 0'], ['Archived Notes', region + ' · 3'],
    ]);
    assert.equal(dialog.descendants('palette-result')[1].getAttribute('aria-selected'), 'true');
    press('Escape', input);
  });

  test('Review & Health number keys respect focus, overlays and canvas zoom in ' + locale, async () => {
    const frames = [];
    const { nodes, copy } = await studio(locale, (board, nodes) => {
      wireDialogs();
      globalThis.requestAnimationFrame = draw => frames.push(draw);
      const media = globalThis.matchMedia;
      globalThis.matchMedia = query => Object.assign(media(query), { matches: query.includes('reduced-motion') });
      Object.assign(nodes.viewport, { clientWidth: 800, clientHeight: 600 });
      board.canvas.camera = { x: 0, y: 0, zoom: 0.5 };
    });
    const flushFrames = () => {
      while (frames.length) frames.shift()(performance.now());
    };
    flushFrames();
    const zoom = nodes['camera-controls'].querySelector('.zoom-value');
    const fetchStudio = globalThis.fetch;
    globalThis.fetch = (path, options) => path.startsWith('/api/doctor?')
      ? Response.json({ status_counts: { total: 3 }, pending_and_risk_cards: [],
        unresolved_marks: [], sketch_annotations: [], findings: [] })
      : fetchStudio(path, options);
    const viewport = nodes.viewport;
    const toggle = () => press('R', viewport, { ctrlKey: true, shiftKey: true });
    assert.equal(zoom.textContent, '50%');
    assert.equal(press('2', viewport).defaultPrevented, false);
    assert.equal(press('3', viewport).defaultPrevented, false);
    assert.equal(toggle().defaultPrevented, true);
    await tick();

    const tabs = nodes.drawer.querySelector('.review-tabs').children;
    assert.deepEqual(tabs.map(tab => tab.textContent), [copy.decisions, copy.reviewTab, copy.health]);
    assert.deepEqual(tabs.map(tab => tab.getAttribute('aria-keyshortcuts')), ['1', '2', '3']);
    const active = () => tabs.find(tab => tab.getAttribute('aria-pressed') === 'true');
    const panel = nodes.drawer.querySelector('.review-panel');
    for (const [key, expected] of [['2', copy.noMarks], ['3', copy.boardHealthy], ['1', copy.noDecisions]]) {
      const event = press(key, viewport);
      assert.equal(event.defaultPrevented, true);
      assert.equal(event.cancelBubble, true);
      assert.equal(active(), tabs[Number(key) - 1]);
      assert.equal(document.activeElement, active());
      assert.ok(panel.textContent.includes(expected));
      flushFrames();
      assert.equal(zoom.textContent, '50%');
    }

    function ignored(key, target = viewport, flags) {
      const event = press(key, target, flags);
      assert.equal(event.defaultPrevented, false);
      assert.equal(event.cancelBubble, false);
      assert.equal(active(), tabs[0]);
      assert.equal(zoom.textContent, '50%');
    }
    const editable = document.createElement('div');
    editable.setAttribute('contenteditable', '');
    const child = document.createElement('span');
    editable.append(child);
    for (const target of [...['input', 'textarea', 'select'].map(tag => document.createElement(tag)),
      editable, child, { isContentEditable: true }]) ignored('2', target);
    for (const flags of [{ ctrlKey: true }, { metaKey: true }, { altKey: true }, { shiftKey: true },
      { isComposing: true }, { keyCode: 229 }]) ignored('2', viewport, flags);
    assert.equal(press('3', viewport, { repeat: true }).defaultPrevented, true);
    assert.equal(active(), tabs[0]);

    const palette = nodes['command-palette'];
    press('k', viewport, { ctrlKey: true });
    assert.equal(palette.open, true);
    ignored('2', palette.querySelector('button'));
    press('Escape', palette.querySelector('input'));

    press('?', viewport);
    assert.equal(nodes.sheet.open, true);
    const row = nodes.sheet.descendants('shortcut-row').find(row => row.children[0].textContent === shortcut);
    assert.deepEqual(row.descendants('shortcut-kbd').map(key => key.textContent), ['1', '2', '3']);
    ignored('3', nodes.sheet.querySelector('button'));
    nodes.sheet.close();

    const dialog = document.createElement('dialog');
    document.body.append(dialog);
    for (const overlay of [dialog, document.body.querySelector('.image-lightbox')]) {
      overlay.showModal();
      ignored('3', overlay);
      overlay.close();
    }
    assert.equal(toggle().defaultPrevented, true);
    assert.equal(nodes.drawer.hidden, true);
    assert.equal(press('2', viewport).defaultPrevented, false);
    assert.equal(press('3', viewport).defaultPrevented, false);
    assert.equal(press('1', viewport).defaultPrevented, true);
    flushFrames();
    assert.equal(zoom.textContent, '100%');
  });
}

test('palette entries and hits with omitted counts still have localized labels', () => {
  for (const labels of [words.en, words.zh]) {
    const entries = paletteEntries({ tags: [['Notes']], titles: labels });
    const hit = { kind: 'region', target_id: 'notes', title: 'Notes', canvas_title: 'Board', score: 300 };
    assert.deepEqual(paletteResults(entries, [hit], 'notes', labels).map(entry => entry.label),
      [labels.tag, labels.region + ' · Board']);
  }
});
