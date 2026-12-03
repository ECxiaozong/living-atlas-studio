import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { element } from '../dom.js';
import { words } from '../logic.js';
import { formatReviewSummaryMarkdown, reviewHub } from '../review-hub.js';
import { Element, makeDocument } from './editor-dom.mjs';
import { studio } from './studio-fixture.mjs';

// The in-memory DOM has no native event bubbling. Deliver the same event to both listeners.
function dispatch(type, target, fields, listeners) {
  const event = Object.assign(new Event(type, { cancelable: true }), fields);
  Object.defineProperty(event, 'target', { value: target });
  for (const listener of listeners) listener.dispatchEvent(event);
  return event.defaultPrevented;
}

for (const locale of ['en', 'zh']) {
  test('board zoom keys, camera buttons, palette and help agree in ' + locale, async () => {
    let frameId = 0;
    const frames = new Map();
    const flush = () => {
      while (frames.size) {
        const [id, draw] = frames.entries().next().value;
        frames.delete(id);
        draw(performance.now() + 1000);
      }
    };
    const reduced = locale === 'zh';
    const { nodes, copy } = await studio(locale, (board, nodes) => {
      globalThis.requestAnimationFrame = fn => { frames.set(++frameId, fn); return frameId; };
      globalThis.cancelAnimationFrame = id => frames.delete(id);
      const media = globalThis.matchMedia;
      globalThis.matchMedia = query => Object.assign(media(query), { matches: reduced && query.includes('reduced-motion') });
      document.querySelector = selector => selector === 'dialog[open]'
        ? document.body.querySelectorAll('dialog').find(node => node.open) : document.body.querySelector(selector);
      Object.assign(nodes.viewport, { clientWidth: 800, clientHeight: 600 });
      board.canvas.camera = { x: 50, y: -25, zoom: 0.5 };
      Object.assign(board.cards[0], { x: -70, y: 520, width: 200, height: 100, display_width: 240, display_height: 120 });
    });
    flush();
    const { viewport, world, sheet } = nodes;
    const controls = nodes['camera-controls'];
    const output = controls.querySelector('.zoom-value');
    const key = (key, flags = {}, target = viewport) =>
      dispatch('keydown', target, { key, ...flags }, [target, document]);
    function clickZoom(label) {
      controls.children.find(node => node.title === label).click();
      flush();
    }
    assert.equal(output.textContent, '50%');
    assert.ok(key('1'));
    if (reduced) {
      // The first repaint must already be at the destination.
      const [id, draw] = frames.entries().next().value;
      frames.delete(id);
      draw(performance.now());
      assert.equal(output.textContent, '100%');
    }
    flush();
    const centered = 'translate3d(-300px,-350px,0) scale(1)';
    assert.equal(world.style.transform, centered);
    for (const plus of ['+', '=']) {
      assert.ok(key(plus, { shiftKey: plus === '+' }));
      flush();
      const zoomed = world.style.transform;
      assert.equal(output.textContent, '120%');
      clickZoom(copy.zoomOut);
      assert.equal(world.style.transform, centered);
      clickZoom(copy.zoomIn);
      assert.equal(world.style.transform, zoomed);
      assert.ok(key('-'));
      flush();
      assert.equal(world.style.transform, centered);
    }

    const editable = document.createElement('div');
    editable.setAttribute('contenteditable', '');
    const child = document.createElement('span');
    editable.append(child);
    for (const binding of ['1', '+', '=', '-']) {
      for (const tag of ['input', 'textarea', 'select']) assert.equal(key(binding, {}, document.createElement(tag)), false);
      assert.equal(key(binding, {}, child), false);
      for (const guard of [{ isComposing: true }, { keyCode: 229 }, { ctrlKey: true }, { metaKey: true }, { altKey: true }]) {
        assert.equal(key(binding, guard), false);
      }
    }
    const ignored = () => {
      for (const binding of ['1', '+', '=', '-']) assert.equal(key(binding), false);
      flush();
      assert.equal(world.style.transform, centered);
    };
    const outline = document.body.querySelector('.outline-toggle');
    outline.click();
    assert.equal(nodes.drawer.hidden, false);
    ignored();
    outline.click();
    assert.ok(key('?'));
    assert.ok(sheet.open);
    ignored();
    const rows = sheet.descendants('shortcut-row').map(row => row.children.map(node => node.textContent));
    const action = locale === 'en' ? 'Actual Size (100%)' : '实际大小 100%';
    assert.ok(rows.some(([label, badges]) => label === (locale === 'en' ? 'Actual size (100%)' : action) && badges === '1'));
    assert.ok(rows.some(([label, badges]) => label === (locale === 'en' ? 'Zoom in / out' : '放大 / 缩小') && badges === '+-'));
    sheet.close();
    const card = world.querySelector('.card');
    dispatch('click', card, { shiftKey: true }, [viewport]);
    assert.ok(card.classList.contains('selected'));
    assert.ok(key('1'));
    flush();
    const cardCentered = 'translate3d(350px,-280px,0) scale(1)';
    assert.equal(world.style.transform, cardCentered);
    clickZoom(copy.zoomOut);
    nodes['nav-items'].children[1].click();
    for (const binding of ['1', '+', '=', '-']) assert.equal(key(binding), false);
    key('k', { ctrlKey: true });
    const palette = nodes['command-palette'];
    const input = palette.querySelector('input');
    input.value = action;
    input.fire('input');
    const result = palette.querySelector('.palette-result');
    assert.equal(result.children[0].textContent, action);
    assert.match(result.children[1].textContent, /1$/);
    result.click();
    flush();
    assert.equal(palette.open, false);
    assert.equal(nodes.board.hidden, false);
    assert.equal(world.style.transform, cardCentered);
  });
}

class ReviewElement extends Element {
  dataset = {};
  style = { setProperty() {} };
  get isConnected() { return Boolean(this.closest('document')); }
}

for (const locale of ['en', 'zh']) {
  test('Reviews filters mixed marks only and preserves clipboard exports in ' + locale, async ctx => {
    globalThis.document = makeDocument(ReviewElement);
    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    const copied = [];
    Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { clipboard: { writeText: text => copied.push(text) } } });
    const t = words[locale];
    const open = { id: 'open', target_title: 'North', kind: 'todo', note: 'Check the legend' };
    const question = { id: 'question', target_title: 'West', kind: 'question', note: 'Confirm the scale', resolved: false };
    const resolved = { id: 'done', target_title: 'South', kind: 'todo', note: '<b>Updated legend</b>', resolved: true };
    const sticker = { text: 'Margin note' };
    const brief = '# Actions\n\n- Check the legend\n';
    const report = { title: 'Field notes', status_counts: { total: 0 }, pending_and_risk_cards: [], findings: [],
      sketch_annotations: [sticker], unresolved_marks: [] };
    const hub = reviewHub({ t, locale, request(path) {
      if (path === '/api/export?action_items_only=1') return brief;
      assert.match(path, /^\/api\/doctor\?canvas=/);
      return report;
    }, button(label, action, style) {
      const control = element('button', style, label);
      control.addEventListener('click', action);
      return control;
    } });
    document.append(hub.root);
    const find = name => hub.root.descendants(name);
    const read = async (marks, id = 'board') => {
      report.unresolved_marks = marks.filter(mark => !mark.resolved);
      hub.setBoard({ canvas: { id }, cards: [], regions: [], marks });
      await hub.refresh(id);
    };
    const tab = find('review-tabs')[0].children[1];
    const rows = () => find('review-row').map(row => row.children[0].children[0].textContent);
    await read([]);
    tab.fire('click');
    for (const marks of [[], [open], [resolved]]) {
      await read(marks);
      assert.equal(find('review-state-filter').length, 0);
      assert.deepEqual(rows(), [...marks.map(mark => mark.target_title), sticker.text]);
    }
    await read([open, resolved, question]);
    const [filter] = find('review-state-filter');
    assert.equal(filter.getAttribute('role'), 'group');
    assert.deepEqual(filter.children.map(node => node.textContent), locale === 'en'
      ? ['All 3', 'Open 2', 'Resolved 1'] : ['全部 3', '待解决 2', '已解决 1']);
    const check = (index, marks) => {
      assert.deepEqual(filter.children.map(node => node.getAttribute('aria-pressed')), [0, 1, 2].map(i => String(i === index)));
      assert.deepEqual(rows(), [...marks.map(mark => mark.target_title), sticker.text]);
      assert.equal(find('review-row').some(row => row.children.some(child => child.textContent === t.resolve)), marks.includes(open));
    };
    check(0, [open, resolved, question]);
    for (const [index, marks] of [[1, [open, question]], [2, [resolved]], [0, [open, resolved, question]]]) {
      filter.children[index].fire('click');
      check(index, marks);
    }
    filter.children[2].fire('click');
    assert.ok(find('review-row')[0].textContent.includes(resolved.note));
    for (const action of ['review-copy', 'review-brief-copy']) {
      find(action)[0].fire('click');
      await tick();
      check(2, [resolved]);
    }
    assert.deepEqual(copied, [formatReviewSummaryMarkdown(report, { t }), brief]);
    assert.ok(copied[0].includes(open.note));
    assert.ok(!copied[0].includes(resolved.note));
    await read([open, resolved], 'next-board');
    assert.equal(find('review-state-filter')[0].children[0].getAttribute('aria-pressed'), 'true');
    await read([resolved], 'next-board');
    assert.equal(find('review-state-filter').length, 0);
    assert.deepEqual(rows(), [resolved.target_title, sticker.text]);
  });
}
