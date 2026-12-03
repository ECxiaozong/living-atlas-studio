import assert from 'node:assert/strict';
import test from 'node:test';
import { Element } from './editor-dom.mjs';
import { offlineShare, shareScript } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

function expectActive(toc, index) {
  assert.ok(toc.children[index], 'expected an active TOC pill');
  assert.deepEqual(toc.children.map(pill => pill.getAttribute('aria-current')),
    toc.children.map((_, i) => i === index ? 'location' : undefined));
}

function studioKey(key, target, flags = {}, sheet) {
  const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...flags });
  Object.defineProperty(event, 'target', { value: target });
  // The in-memory DOM does not run event property handlers or bubble.
  if (sheet?.contains(target)) sheet.onkeydown?.(event);
  document.dispatchEvent(event);
  return event.defaultPrevented;
}

test('Studio TOC tracks the threshold quietly and keeps pills visible without moving the reader', async () => {
  const { nodes } = await studio('en', board => {
    for (const card of board.cards.slice(0, 2)) {
      card.display_markdown = card.saved_markdown = `# ${card.title} start\n## Middle\n### End`;
    }
  });
  window.getSelection = () => ({ isCollapsed: true });
  const { sheet, world, 'reader-toc': toc, 'reader-back-to-top': top } = nodes;
  world.descendants('card-title').find(card => card.textContent === 'Map').click();
  expectActive(toc, 0);
  const reader = sheet.querySelector('.card-reader');
  const headings = reader.querySelectorAll('h1, h2, h3');
  const offsets = [100, 250, 650];
  const rect = { top: 100, bottom: 500 };
  reader.getBoundingClientRect = () => rect;
  headings.forEach((heading, i) => {
    heading.getBoundingClientRect = () => ({ top: rect.top + offsets[i] - reader.scrollTop });
  });
  const [first, second, third] = toc.children;
  const pillMoves = [];
  second.getBoundingClientRect = () => ({ top: 110, bottom: 146, left: 110, right: 180 });
  second.scrollIntoView = options => pillMoves.push(options);
  toc.scrollLeft = 0;
  toc.getBoundingClientRect = () => ({ left: 10, right: 110 });
  third.getBoundingClientRect = () => ({ top: -60, bottom: -24, left: 140, right: 180 });
  third.scrollIntoView = () => assert.fail('an offscreen strip must not pull the reader up');
  function scroll(scrollTop) {
    Object.assign(reader, { scrollTop, clientHeight: 400, scrollHeight: 1200 });
    reader.fire('scroll');
  }
  reader.scrollTo = options => scroll(options.top);

  scroll(193);
  expectActive(toc, 0);
  scroll(194);
  expectActive(toc, 1);
  let writes = 0;
  for (const method of ['setAttribute', 'removeAttribute']) {
    const original = second[method].bind(second);
    second[method] = (...args) => { writes++; original(...args); };
  }
  scroll(210);
  assert.equal(writes, 0);
  assert.deepEqual(pillMoves, [{ block: 'nearest', inline: 'nearest' }]);
  scroll(594);
  expectActive(toc, 2);
  assert.equal(toc.scrollLeft, 70);
  assert.equal(reader.scrollTop, 594);
  assert.equal(top.hidden, false);
  top.click();
  expectActive(toc, 0);
  assert.equal(top.hidden, true);

  // The last heading can land below the threshold if there is little content after it.
  headings[2].scrollIntoView = options => {
    assert.deepEqual(options, { behavior: 'instant', block: 'start' });
    assert.equal(third.getAttribute('aria-current'), 'location');
    reader.scrollTop = 500;
  };
  third.click();
  scroll(500);
  expectActive(toc, 2);
  scroll(499);
  expectActive(toc, 1);
  assert.equal(studioKey('T', sheet, {}, sheet), true);
  expectActive(toc, 0);

  offsets[1] = 63;
  scroll(9);
  expectActive(toc, 1);
  scroll(8);
  expectActive(toc, 0);

  assert.equal(studioKey(']', sheet, {}, sheet), true);
  assert.equal(toc.children[0].textContent, 'Margin start');
  expectActive(toc, 0);
  headings[2].getBoundingClientRect = () => assert.fail('the old card still handles scroll');
  scroll(700);
  assert.equal(first.getAttribute('aria-current'), 'location');
  expectActive(toc, 0);

  const nextReader = sheet.querySelector('.card-reader');
  nextReader.querySelectorAll('h3')[0].getBoundingClientRect = () => assert.fail('the closed reader still handles scroll');
  sheet.close();
  nextReader.scrollTop = 700;
  nextReader.fire('scroll');
  assert.equal(toc.hidden, true);
  assert.deepEqual(toc.children, []);
});

test('Offline HTML Share tracks scrolling, jumps safely, resets with T and Back to Top, and releases old headings', () => {
  const { nodes, document, eligible, other } = offlineShare();
  const { '#card-reader': dialog, '#reader-toc': toc, '#reader-top': top, '#reader-body': body } = nodes;
  const jumps = [];
  function headings(labels) {
    return labels.map(([tag, label, offset]) => ({
      matches: () => false,
      cloneNode() {
        return Object.assign(new Element(tag), {
          tagName: tag.toUpperCase(),
          textContent: label,
          getBoundingClientRect: () => ({ top: 50 + offset - dialog.scrollTop }),
          scrollIntoView(options) {
            jumps.push({ ...options });
            assert.equal(toc.children.find(pill => pill.textContent === label).getAttribute('aria-current'), 'location');
            dialog.scrollTop = Math.min(550, offset - 12);
          },
        });
      },
    }));
  }
  eligible.children = headings([['h1', 'Start', 138], ['h2', '  ', 240], ['h2', 'Middle', 290], ['h3', '<End>', 690]]);
  other.children = headings([['h1', 'Other', 138], ['h2', 'Middle', 290], ['h3', 'End', 690]]);
  function scroll(position) {
    dialog.scrollTop = position;
    dialog.listeners.scroll();
  }
  dialog.scrollTo = options => scroll(options.top);

  eligible.click();
  expectActive(toc, 0);
  assert.deepEqual(toc.children.map(pill => pill.textContent), ['Start', 'Middle', '<End>']);
  assert.equal(toc.children[2].children.length, 0);
  scroll(233);
  expectActive(toc, 0);
  scroll(234);
  expectActive(toc, 1);
  scroll(634);
  expectActive(toc, 2);
  assert.equal(top.hidden, false);
  let prevented = false;
  document.listeners.keydown({ key: 'T', target: dialog, preventDefault: () => { prevented = true; } });
  assert.ok(prevented);
  expectActive(toc, 0);
  scroll(634);
  top.click();
  expectActive(toc, 0);
  assert.equal(top.hidden, true);

  toc.children[2].click();
  assert.deepEqual(jumps, [{ behavior: 'instant', block: 'start' }]);
  scroll(550);
  expectActive(toc, 2);
  scroll(549);
  expectActive(toc, 1);

  for (const heading of body.children) {
    heading.getBoundingClientRect = () => assert.fail('the old offline card still handles scroll');
  }
  const scrollListener = dialog.listeners.scroll;
  nodes['#reader-next'].click();
  assert.equal(dialog.scrollTop, 0);
  assert.equal(toc.children[0].textContent, 'Other');
  expectActive(toc, 0);
  scroll(234);
  expectActive(toc, 1);

  for (const heading of body.children) {
    heading.getBoundingClientRect = () => assert.fail('the closed offline reader still handles scroll');
  }
  dialog.close();
  scroll(634);
  assert.equal(dialog.listeners.scroll, scrollListener);
  assert.equal(toc.hidden, true);
  assert.deepEqual(toc.children, []);
  assert.doesNotMatch(shareScript, /\binnerHTML\b/);
});

test('Canvas N uses the Quick-Capture sheet and focuses the same field as the button', async () => {
  const { nodes } = await studio('en');
  const { board, sheet, viewport } = nodes;
  const trigger = board.querySelector('.quick-capture-fab');
  assert.equal(trigger.getAttribute('aria-keyshortcuts'), 'N');
  trigger.click();
  const body = sheet.querySelector('textarea');
  assert.equal(document.activeElement, body);
  sheet.close();
  for (const key of ['n', 'N']) {
    assert.equal(studioKey(key, viewport), true);
    const form = sheet.querySelector('.quick-capture-form');
    const field = form.querySelector('textarea');
    assert.equal(document.activeElement, field);
    field.value = 'A draft';
    assert.equal(studioKey(key, viewport, {}, sheet), false);
    assert.equal(sheet.querySelector('.quick-capture-form'), form);
    assert.equal(field.value, 'A draft');
    sheet.close();
  }
});

test('Canvas N yields to editors, modifiers, composition, overlays, tours and an unavailable trigger', async () => {
  const { nodes } = await studio('en', () => {
    document.querySelector = selector => selector === 'dialog[open]'
      ? document.body.querySelectorAll('dialog').find(dialog => dialog.open) : document.body.querySelector(selector);
  });
  const { board, sheet, viewport, world } = nodes;
  const trigger = board.querySelector('.quick-capture-fab');
  const press = (flags = {}, target = viewport) => studioKey('N', target, flags, sheet);
  for (const flags of [
    { ctrlKey: true }, { metaKey: true }, { altKey: true }, { shiftKey: true },
    { ctrlKey: true, shiftKey: true }, { metaKey: true, shiftKey: true },
    { isComposing: true }, { keyCode: 229 },
  ]) {
    assert.equal(press(flags), false, JSON.stringify(flags));
    assert.ok(!sheet.open);
  }
  for (const tag of ['input', 'textarea', 'select']) assert.equal(press({}, document.createElement(tag)), false);
  const editable = document.createElement('div');
  const child = document.createElement('span');
  editable.append(child);
  for (const value of ['', 'false']) {
    editable.setAttribute('contenteditable', value);
    assert.equal(press({}, child), false);
  }

  assert.equal(studioKey('?', viewport), true);
  const row = sheet.descendants('shortcut-row').find(row => row.children[0].textContent === 'New quick-capture card');
  assert.deepEqual(row.descendants('shortcut-kbd').map(key => key.textContent), ['N']);
  assert.equal(press({}, sheet), false);
  assert.ok(sheet.contains(row));
  sheet.close();

  world.descendants('card-title').find(card => card.textContent === 'Map').click();
  assert.equal(press({}, sheet), false);
  assert.ok(sheet.querySelector('.card-reader'));
  sheet.close();
  for (const modal of [nodes['command-palette'], document.body.querySelector('.image-lightbox'), document.createElement('dialog')]) {
    if (!modal.parent) document.body.append(modal);
    modal.showModal();
    assert.equal(press(), false);
    assert.ok(!sheet.open);
    modal.close();
  }
  world.querySelector('.region-tour').click();
  assert.equal(press(), false);
  assert.equal(board.querySelector('.tour-controls').hidden, false);
  assert.ok(!sheet.open);
  assert.equal(studioKey('Escape', viewport), true);

  for (const property of ['hidden', 'disabled']) {
    trigger[property] = true;
    assert.equal(press(), false);
    assert.ok(!sheet.open);
    trigger[property] = false;
  }
  trigger.parent.hidden = true;
  assert.equal(press(), false);
  assert.ok(!sheet.open);
});

test('Canvas N is a no-op without an active board', async () => {
  const { nodes } = await studio('en', board => {
    board.canvas = null;
    board.canvases = [];
  });
  assert.equal(nodes.board.querySelector('.capture-dock').hidden, true);
  assert.equal(studioKey('n', nodes.viewport), false);
  assert.ok(!nodes.sheet.open);
});
