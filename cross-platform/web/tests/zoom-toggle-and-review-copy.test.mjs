import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { offlineShare } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

function keyEvent(key, target, flags = {}) {
  const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...flags });
  Object.defineProperty(event, 'target', { value: target });
  return event;
}

function wireStudioDialogs() {
  const openDialogs = () => document.body.querySelectorAll('dialog').filter(dialog => dialog.open);
  document.querySelector = selector => selector === 'dialog[open]' ? openDialogs()[0] : document.body.querySelector(selector);
  document.querySelectorAll = selector => selector === 'dialog[open]' ? openDialogs() : document.body.querySelectorAll(selector);
}

for (const [locale, label, initialZoom] of [
  ['en', 'Toggle 100% and fit', 0.5],
  ['zh', '切换 100% 与全图', 0.997],
]) {
  test('Studio zoom button shares fit and centered actual size with the keyboard in ' + locale, async () => {
    let frameId = 0;
    const frames = new Map();
    function flushFrames() {
      while (frames.size) {
        const [id, draw] = frames.entries().next().value;
        frames.delete(id);
        draw(performance.now() + 1000);
      }
    }
    const { nodes } = await studio(locale, (board, nodes) => {
      wireStudioDialogs();
      globalThis.requestAnimationFrame = draw => { frames.set(++frameId, draw); return frameId; };
      globalThis.cancelAnimationFrame = id => frames.delete(id);
      const media = globalThis.matchMedia;
      globalThis.matchMedia = query => Object.assign(media(query), { matches: query.includes('reduced-motion') });
      Object.assign(nodes.viewport, { clientWidth: 800, clientHeight: 600 });
      board.canvas.camera = { x: 50, y: -25, zoom: initialZoom };
      Object.assign(board.cards[0], { x: -600, y: 520, width: 240, height: 120 });
    });
    flushFrames();
    const { viewport, world } = nodes;
    const zoom = nodes['camera-controls'].querySelector('.zoom-value');
    assert.equal(zoom.tag, 'button');
    assert.equal(zoom.type, 'button');
    assert.equal(zoom.title, label);
    assert.equal(zoom.getAttribute('aria-label'), label);
    function press(key) {
      const event = keyEvent(key, viewport);
      document.dispatchEvent(event);
      assert.ok(event.defaultPrevented);
      flushFrames();
    }
    function clickZoom() {
      zoom.click();
      flushFrames();
    }

    if (initialZoom < 0.99) {
      assert.equal(zoom.textContent, '50%');
      clickZoom();
      assert.equal(zoom.textContent, '100%');
      assert.equal(world.style.transform, 'translate3d(-300px,-350px,0) scale(1)');
    } else {
      assert.equal(zoom.textContent, '100%'); // Near 100% still takes the fit branch.
    }
    clickZoom();
    assert.notEqual(zoom.textContent, '100%');
    const fitTransform = world.style.transform;
    press('0');
    assert.equal(world.style.transform, fitTransform);
    press('1');
    const actualTransform = world.style.transform;
    assert.equal(zoom.textContent, '100%');
    clickZoom();
    assert.equal(world.style.transform, fitTransform);
    clickZoom();
    assert.equal(world.style.transform, actualTransform);
  });

  test('Offline HTML zoom readout toggles by click, Enter and Space in ' + locale, () => {
    const { nodes, document } = offlineShare([], locale);
    const zoom = nodes.output, world = nodes['#world'], viewport = nodes['#viewport'];
    assert.equal(zoom.title, label);
    assert.equal(zoom.attributes['aria-label'], label);
    const fitTransform = world.style.transform;
    const fitLabel = zoom.textContent;
    function press(key, flags, target = zoom) {
      const event = keyEvent(key, target, flags);
      document.listeners.keydown(event);
      return event.defaultPrevented;
    }
    assert.equal(fitLabel, '55%');
    assert.ok(press('1'));
    const actualTransform = world.style.transform;
    zoom.click();
    assert.equal(world.style.transform, fitTransform);
    zoom.click();
    assert.equal(zoom.textContent, '100%');
    assert.equal(world.style.transform, actualTransform);
    assert.ok(press('Enter'));
    assert.equal(zoom.textContent, fitLabel);
    assert.equal(press(' ', {}, viewport), false);
    assert.ok(press(' '));
    assert.equal(world.style.transform, actualTransform);
    assert.ok(press(' ', { repeat: true }));
    assert.equal(world.style.transform, actualTransform);
    assert.equal(press('Enter', { isComposing: true }), false);
    assert.equal(press('Enter', { ctrlKey: true }), false);
    assert.equal(world.style.transform, actualTransform);

    viewport.getBoundingClientRect = () => ({ left: 0, top: 0 });
    viewport.listeners.wheel({ preventDefault() {}, ctrlKey: true, clientX: 400, clientY: 300,
      deltaY: -Math.log(0.995) / 0.008, deltaMode: 0 });
    assert.notEqual(world.style.transform, actualTransform);
    zoom.click();
    assert.equal(world.style.transform, fitTransform);
  });
}

test('the exported zoom control is focusable, touch-sized and hidden in print', () => {
  const rust = readFileSync(new URL('../../crates/atlas-core/src/export_html.rs', import.meta.url), 'utf8');
  const css = readFileSync(new URL('../../crates/atlas-core/src/board_share/style.css', import.meta.url), 'utf8');
  const studioCss = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');
  assert.match(rust, /<output role="button" tabindex="0" title="[^"]+" aria-label="[^"]+"><\/output>/);
  assert.match(css, /output:hover\s*\{background:var\(--hover\)\}/);
  assert.match(css, /@media \(pointer:coarse\),\(max-width:760px\)\{[^]*?\soutput\{min-height:44px;min-width:44px\}/);
  assert.match(css.split('@media print')[1], /\boutput\b[^{}]*\{display:none\}/);
  assert.match(studioCss, /\.camera-controls \.zoom-value \{[^}]*min-height: 44px/);
});

for (const [locale, shortcutLabel] of [['en', 'Copy card Markdown'], ['zh', '复制当前卡片 Markdown']]) {
  test('Studio reader C copies the exact button export and honors keyboard guards in ' + locale, async () => {
    const { nodes, copy } = await studio(locale, wireStudioDialogs);
    const { sheet, world } = nodes;
    const markdown = '---\ntitle: "Map"\n---\n\n# Field notes\n\n  [[Margin]]\n\n<script>literal</script>\n';
    const writes = [], requests = [];
    const fetchStudio = globalThis.fetch;
    globalThis.fetch = async (path, options) => {
      if (path !== '/api/cards/obsidian?id=Map') return fetchStudio(path, options);
      requests.push(path);
      return new Response(markdown);
    };
    navigator.clipboard = { writeText: text => writes.push(text) };
    function press(key, flags, target = sheet.querySelector('h2') ?? sheet) {
      const event = keyEvent(key, target, flags);
      sheet.onkeydown?.(event);
      return event.defaultPrevented;
    }
    const open = () => world.querySelector('.card-title').click();

    assert.equal(press('c'), false);
    const help = keyEvent('?', world);
    document.dispatchEvent(help);
    const shortcuts = sheet.descendants('shortcut-row').map(row => row.children.map(cell => cell.textContent));
    assert.ok(shortcuts.some(([label, binding]) => label === shortcutLabel && binding === 'C'));
    assert.equal(press('c'), false);
    sheet.close();
    open();
    const copyButton = sheet.querySelectorAll('button').find(button => button.textContent === copy.copyObsidian);
    copyButton.isConnected = true; // The in-memory element does not implement this DOM getter.
    const feedback = sheet.querySelector('.note-copy-feedback');
    assert.equal(copyButton.getAttribute('aria-keyshortcuts'), 'C');

    for (const flags of [{ ctrlKey: true }, { metaKey: true }, { altKey: true }, { shiftKey: true },
      { isComposing: true }, { keyCode: 229 }, { repeat: true }]) {
      assert.equal(press('C', flags), false);
    }
    const editable = document.createElement('div');
    editable.setAttribute('contenteditable', '');
    const child = document.createElement('span');
    editable.append(child);
    for (const target of [...['input', 'textarea', 'select'].map(tag => document.createElement(tag)), child]) {
      assert.equal(press('c', {}, target), false);
    }
    const overlay = document.createElement('dialog');
    document.body.append(overlay);
    overlay.showModal();
    assert.equal(press('c'), false);
    overlay.close();
    const addLink = sheet.querySelector('.card-links').querySelector('[aria-controls="card-link-form"]');
    addLink.click();
    assert.equal(press('c'), false);
    addLink.click();
    assert.deepEqual(requests, []);

    copyButton.click();
    await tick();
    assert.equal(feedback.textContent, copy.copiedObsidian);
    for (const key of ['c', 'C']) {
      assert.ok(press(key));
      await tick();
      assert.equal(feedback.textContent, copy.copiedObsidian);
    }
    assert.deepEqual(writes, [markdown, markdown, markdown]);
    assert.equal(requests.length, 3);

    delete navigator.clipboard;
    document.execCommand = () => false;
    assert.ok(press('c'));
    await tick();
    const source = feedback.querySelector('textarea');
    assert.equal(source.value.slice(source.selectionStart, source.selectionEnd), markdown);
    assert.equal(document.activeElement, source);
    assert.ok(feedback.textContent.includes(copy.copyNoteManually));
    assert.equal(press('c', {}, source), false);
    sheet.querySelectorAll('button').find(button => button.textContent === copy.editCard).click();
    assert.ok(sheet.querySelector('textarea'));
    assert.equal(press('c'), false);
    sheet.close();
    assert.equal(press('c'), false);
    assert.equal(requests.length, 4);
  });
}

for (const [locale, action, heading, confirmation] of [
  ['en', 'Copy open reviews', 'Open Reviews (2)', 'Copied'],
  ['zh', '复制待解决清单', '待解决批注（2）', '已复制'],
]) {
  test('Review Hub copies only the current board’s open marks and confirms in ' + locale, async ctx => {
    let board;
    const completed = { id: 'done', title: 'Completed board' };
    const current = { id: 'current', title: ' Field\r\n <Plan> ' };
    const { nodes, copy } = await studio(locale, scene => {
      wireStudioDialogs();
      scene.canvases.push(completed, current);
      board = scene;
    });
    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    const resolved = { id: 'done', target_id: 'Map', target_title: 'Map', kind: 'todo', note: 'Private resolved text', resolved: true };
    const reviews = [
      { id: 'north', target_id: 'Map', target_title: 'North\t[edge]', kind: 'todo',
        note: 'Check\n\n- [ ] drift & <img src=x>', resolved: false },
      resolved,
      { id: 'south', target_id: 'Margin', target_title: 'South', kind: 'risk', note: 'Confirm the scale' },
    ];
    const expected = [
      '# Field &lt;Plan&gt; — ' + heading, '',
      '- [ ] [North \\[edge\\]] Check - \\[ \\] drift &amp; &lt;img src=x&gt;',
      '- [ ] [South] Confirm the scale', '',
    ].join('\n');
    const writes = [];
    navigator.clipboard = { writeText: text => writes.push(text) };
    const fetchStudio = globalThis.fetch;
    globalThis.fetch = (path, options) => {
      if (path === '/api/marks/resolve') {
        const { id } = JSON.parse(options.body);
        reviews.find(mark => mark.id === id).resolved = true;
        return Response.json({});
      }
      if (path === '/api/board?canvas=done') return Response.json({ ...board, canvas: completed, marks: [resolved] });
      if (path === '/api/board?canvas=current') return Response.json({ ...board, canvas: current, marks: reviews });
      if (path.startsWith('/api/doctor?')) return Response.json({
        status_counts: { total: 3 }, pending_and_risk_cards: [], findings: [],
        unresolved_marks: [], sketch_annotations: [{ text: 'A sticker is separate from reviews' }],
      });
      return fetchStudio(path, options);
    };
    const show = keyEvent('R', nodes.viewport, { shiftKey: true, ctrlKey: true });
    document.dispatchEvent(show);
    assert.ok(show.defaultPrevented);
    await tick();
    const panel = nodes.drawer.querySelector('.review-hub');
    panel.isConnected = true;
    const control = panel.querySelector('.review-copy-open');
    const switchDetails = () => panel.querySelector('.review-tabs').children[1].click();
    async function selectBoard(index) {
      nodes.boards.children[index].click();
      await tick();
    }
    async function click() {
      control.click();
      await tick();
    }
    assert.equal(control.type, 'button');
    assert.equal(control.textContent, action);
    assert.equal(control.hidden, true);
    await click();
    assert.deepEqual(writes, []);
    await selectBoard(1);
    assert.equal(control.hidden, true);
    await selectBoard(2);
    assert.equal(control.hidden, false);
    assert.equal(control.getAttribute('aria-live'), 'polite');
    switchDetails();
    panel.querySelector('.review-state-filter').children[2].click();
    await click();
    assert.deepEqual(writes, [expected]);
    assert.equal(control.textContent, confirmation);
    assert.equal(control.hidden, false);
    assert.equal(panel.querySelector('.review-copy-open'), control);
    assert.equal(panel.querySelector('textarea'), undefined);
    ctx.mock.timers.tick(1600);
    assert.equal(control.textContent, action);

    navigator.clipboard = locale === 'en' ? undefined : { writeText: () => Promise.reject(Error('Denied')) };
    document.execCommand = () => false;
    await click();
    const input = panel.querySelector('textarea');
    assert.equal(input.readOnly, true);
    assert.equal(input.value.slice(input.selectionStart, input.selectionEnd), expected);
    assert.equal(input.parent.textContent, copy.copyMarkdownManually);
    assert.equal(document.activeElement, input);
    assert.equal(control.textContent, action);
    const fallbackCalls = [];
    document.execCommand = command => { fallbackCalls.push(command); return true; };
    await click();
    assert.deepEqual(fallbackCalls, ['copy']);
    assert.equal(panel.querySelector('textarea'), undefined);
    assert.equal(document.activeElement, control);
    assert.equal(control.textContent, confirmation);

    panel.querySelector('.review-state-filter').children[1].click();
    panel.querySelectorAll('button').find(button => button.dataset.reviewAction === 'resolve:north').click();
    await tick();
    assert.equal(reviews.filter(mark => mark.resolved !== true).length, 1);
    assert.equal(control.hidden, false);
    navigator.clipboard = { writeText: text => writes.push(text) };
    await click();
    const singleHeading = heading.replace('2', '1');
    assert.equal(writes.at(-1), '# Field &lt;Plan&gt; — ' + singleHeading + '\n\n- [ ] [South] Confirm the scale\n');
    await selectBoard(0);
    assert.equal(control.hidden, true);
    assert.equal(control.textContent, action);
  });
}
