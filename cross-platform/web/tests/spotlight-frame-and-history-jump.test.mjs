import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { studio } from './studio-fixture.mjs';

function cameraFrames(reduced) {
  let serial = 0;
  const frames = new Map();
  globalThis.requestAnimationFrame = fn => { frames.set(++serial, fn); return serial; };
  globalThis.cancelAnimationFrame = id => frames.delete(id);
  const media = globalThis.matchMedia;
  globalThis.matchMedia = query => Object.assign(media(query), {
    matches: reduced && query === '(prefers-reduced-motion: reduce)',
  });
  return (time = performance.now() + 1000) => {
    // Run one browser repaint. Callers can distinguish a glide from an immediate fit.
    for (const [id, fn] of [...frames]) if (frames.delete(id)) fn(time);
  };
}

function expectPose(nodes, centerX, centerY, scale) {
  const pose = nodes.world.style.transform.match(/^translate3d\(([^,]+)px,([^,]+)px,0\) scale\(([^)]+)\)$/);
  assert.ok(pose, nodes.world.style.transform);
  const [x, y, zoom] = pose.slice(1).map(Number);
  assert.ok(Math.abs(zoom - scale) < 1e-8, 'zoom ' + zoom);
  assert.ok(Math.abs(x + centerX * zoom - nodes.viewport.clientWidth / 2) < 1e-8, 'horizontal center');
  assert.ok(Math.abs(y + centerY * zoom - nodes.viewport.clientHeight / 2) < 1e-8, 'vertical center');
}

const otherCanvas = { id: 'other', title: 'Other' };
const historicalTitle = '<em>Field notes</em>';
const changes = {
  addedCards: [
    { id: 'Map', title: historicalTitle, canvasID: 'board', canLocate: true },
    { id: 'Elsewhere', title: 'Other card', canvasID: 'other', canLocate: true },
    { id: 'Missing', title: 'Gone since addition', canvasID: 'board', canLocate: true },
  ],
  modifiedCards: [
    { card: { id: 'Margin', title: 'Earlier title', canvasID: 'board', canLocate: true } },
    { card: { id: 'Loose', title: 'Replaced content', canvasID: 'board', canLocate: false } },
  ],
  removedCards: [{ id: 'Map', title: 'Removed card', canvasID: 'board', canLocate: true }],
  addedRegions: [
    { id: 'East', title: 'East region', canvasID: 'board' },
    { id: 'Empty', title: 'Region on another canvas', canvasID: 'other' },
  ],
  renamedRegions: [
    { id: 'Parent', title: { before: 'First', after: 'Second' }, canvasID: 'board' },
    { id: 'Map', title: { before: 'Old', after: 'Missing region' }, canvasID: 'board' },
  ],
  removedRegions: [{ id: 'East', title: 'Removed region', canvasID: 'board' }],
  addedEdges: [{ id: 'Map', fromTitle: 'Source', label: 'to', toTitle: 'Target' }], removedEdges: [],
};

for (const locale of ['en', 'zh']) {
  test('board navigation in ' + locale, async t => {
    const reduced = locale === 'zh';
    let paint, otherBoard;
    const { nodes, copy } = await studio(locale, (board, nodes) => {
      paint = cameraFrames(reduced);
      Object.assign(nodes.viewport, { clientWidth: 800, clientHeight: 600 });
      board.canvas.camera = { x: 0, y: 0, zoom: .25 };
      board.canvases.push(otherCanvas);
      for (const region of board.regions) Object.assign(region, { x: 2000, y: 400, width: 600, height: 400 });
      Object.assign(board.cards[0], { x: -200, y: -50, width: 20, height: 10, display_width: 200, display_height: 100 });
      Object.assign(board.cards[1], { x: 1100, y: 250, width: 160, height: 200 });
      Object.assign(board.cards[2], { x: 8000, y: -9000, width: 30, height: 30 });
      board.cards[0].tags = [{ name: 'Notes' }];
      board.marks.push({ target_id: 'Map', resolved: false });
      otherBoard = { ...board, canvas: otherCanvas, regions: [board.regions[2]],
        cards: [{ ...board.cards[0], id: 'Elsewhere' }] };
    });
    paint();
    paint();
    await t.test('Spotlight frames only matching placements, with padding and capped zoom', () => {
      const frame = () => nodes.filters.querySelector('.filter-frame');
      const clear = () => nodes.filters.querySelector('.filter-clear');
      const preset = key => nodes.filters.querySelector('[data-preset="' + key + '"]');
      assert.equal(frame(), undefined);
      preset('risk').click();
      assert.equal(frame(), undefined);
      assert.ok(clear());
      clear().click();
      const region = preset('region');
      region.value = 'East';
      region.fire('change');
      assert.equal(frame().textContent, locale === 'zh' ? '居中匹配' : 'Frame matches');
      assert.equal(frame().parent, clear().parent);
      frame().click();
      const multiZoom = (800 - 70) / 1460;
      paint(performance.now());
      if (!reduced) {
        assert.notEqual(nodes['camera-controls'].querySelector('.zoom-value').textContent, '50%');
        paint();
      }
      expectPose(nodes, 530, 200, multiZoom);
      preset('needsReview').click();
      preset('tag:Notes').click();
      frame().click();
      paint(reduced ? performance.now() : performance.now() + 1000);
      expectPose(nodes, -100, 0, 1);
      assert.equal(frame().parent.children[0].textContent, '1 / 3');
      clear().click();
      assert.equal(frame(), undefined);
    });

    const originalFetch = globalThis.fetch;
    globalThis.fetch = async (path, options) => {
      if (path === '/api/batches') return Response.json({ batches: [{ id: 'revision', summary: 'Revision' }] });
      if (path === '/api/diff?batch=revision') return Response.json(changes);
      if (path === '/api/board?canvas=other') return Response.json(otherBoard);
      return originalFetch(path, options);
    };
    async function expand() {
      nodes['header-actions'].querySelectorAll('button').find(node => node.textContent === copy.history).click();
      await tick();
      nodes.drawer.querySelector('.history-toggle').click();
      await tick();
    }
    const jumps = () => nodes.drawer.descendants('history-jump');
    await t.test('only live added or edited titles jump, close History and focus the canvas', async () => {
      const destinations = [
        [historicalTitle, 'Map', -100, 0, 1.15], ['Earlier title', 'Margin', 1180, 350, 1.15],
        ['East region', 'East', 2300, 600, 1.15], ['First → Second', 'Parent', 2300, 600, 1.15],
      ];
      for (const [title, id, x, y, zoom] of destinations) {
        await expand();
        assert.deepEqual(jumps().map(node => node.textContent), destinations.map(([label]) => label));
        const titles = nodes.drawer.descendants('diff-row').map(row => row.children[0]);
        assert.deepEqual(titles.filter(node => node.tag === 'p').map(node => node.textContent), [
          'Other card', 'Gone since addition', 'Replaced content', 'Removed card', 'Region on another canvas',
          'Old → Missing region', 'Removed region', 'Source · to · Target',
        ]);
        const control = jumps().find(node => node.textContent === title);
        assert.equal(control.tag, 'button');
        assert.equal(control.children.length, 0);
        control.click();
        assert.equal(nodes.drawer.hidden, true);
        assert.equal(document.activeElement, nodes.viewport);
        const focused = nodes.world.descendants('focused');
        assert.deepEqual(focused.map(node => node.dataset.cardId ?? node.dataset.regionId), [id]);
        paint();
        paint();
        expectPose(nodes, x, y, zoom);
      }
    });
    await t.test('switching boards updates an expanded batch without reopening it', async () => {
      await expand();
      nodes.boards.children.find(node => node.textContent === otherCanvas.title).click();
      await tick();
      assert.equal(nodes.drawer.hidden, false);
      assert.deepEqual(jumps().map(node => node.textContent), ['Other card', 'Region on another canvas']);
    });
  });
}
