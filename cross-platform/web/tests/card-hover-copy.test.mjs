import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import { cardCopyText, isSingleCodePayload } from '../logic.js';
import { studio } from './studio-fixture.mjs';

const code = '\n  printf "<sample>&"  \n';
const bash = '```bash\n' + code + '\n````';
const prompt = 'Describe two examples.\nKeep the original wording.';
const fencedPrompt = '~~~prompt\n' + prompt + '\n~~~';

test('smart copy unwraps only a single fenced block or balanced inline span', () => {
  const multiple = [bash, fencedPrompt].join('\n\n');
  const mixed = 'Example:\n\n' + bash;
  const wrongFence = '~~~~text\nexample\n~~~';
  const wrongMarker = '```text\nexample\n~~~';
  const indentedClosing = '```text\nexample\n    ```';
  const quoted = '> ```text\n> example\n> ```';
  const multipleSpans = '`a` and `b`';
  const cases = [
    [' \n' + bash + '\t', code, true],
    [fencedPrompt, prompt, true],
    ['```text\r\n  a  \r\n\r\n```', '  a  \r\n', true],
    ['````text\n```\ninner\n```\n````', '```\ninner\n```', true],
    ['```\n```', '', true],
    [' `a < b` ', 'a < b', true],
    ['`` `a` ``', '`a`', true],
    ['`  padded  `', ' padded ', true],
    ['`   `', '   ', true],
    ['  a **note**  ', 'a **note**', false],
    ['`open only', '`open only', false],
    [multiple, multiple, false],
    [mixed, mixed, false],
    [wrongFence, wrongFence, false],
    [wrongMarker, wrongMarker, false],
    [indentedClosing, indentedClosing, false],
    [quoted, quoted, false],
    [multipleSpans, multipleSpans, false],
  ];
  for (const [body, expected, single] of cases) {
    assert.equal(cardCopyText({ body }), expected, body);
    assert.equal(isSingleCodePayload(body), single, body);
  }
});

test('copy uses the clean display body and falls back to OCR, title, or empty text', () => {
  const metadata = '```atlas-widget\nplugin: sample-tool\n```';
  assert.equal(cardCopyText({ saved_markdown: metadata + '\n' + bash, display_markdown: bash }), code);
  assert.equal(cardCopyText({ saved_markdown: metadata, display_markdown: '', ocr: '  Image text \n', title: 'Heading' }), 'Image text');
  assert.equal(cardCopyText({ body: ' \n', ocr: '  ', title: '\t Heading  ' }), 'Heading');
  assert.equal(cardCopyText({}), '');
  assert.equal(isSingleCodePayload(undefined), false);
});

function dispatchAt(node, type, target, fields) {
  const event = Object.assign(new Event(type, { cancelable: true, bubbles: true }), fields);
  Object.defineProperty(event, 'target', { value: target });
  node.dispatchEvent(event);
  return event;
}

test('canvas copy reserves a header action, copies the prompt once, and confirms for 1500ms', async t => {
  const { nodes } = await studio('en', ({ cards, marks }) => {
    cards[0].display_markdown = fencedPrompt;
    marks.push({ target_id: cards[0].id, resolved: false });
    Object.assign(cards[2], { display_markdown: '', title: '' });
  });
  const { world, viewport, sheet } = nodes;
  const [copy, prose] = world.descendants('card-copy-btn');
  assert.equal(world.descendants('card-copy-btn').length, 2);
  assert.equal(world.descendants('code-copy-btn').length, 0);
  assert.equal(copy.tag, 'button');
  assert.equal(copy.type, 'button');
  assert.equal(copy.dataset.cardId, 'Map');
  assert.equal(copy.title, 'Copy code');
  assert.equal(copy.getAttribute('aria-label'), 'Copy code');
  assert.equal(copy.getAttribute('aria-live'), 'polite');
  assert.equal(prose.title, 'Copy content');
  assert.equal(copy.closest('.card-head').querySelector('.card-title').textContent, 'Map');
  assert.deepEqual(copy.parent.children.map(child => child.className.split(' ').at(-1)),
    ['card-copy-btn', 'card-move', 'review-count']);

  const writes = [];
  const { promise, resolve } = Promise.withResolvers();
  navigator.clipboard = { writeText: value => { writes.push(value); return promise; } };
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const click = { shiftKey: true, detail: 1 };
  assert.equal(dispatchAt(viewport, 'click', copy, click).defaultPrevented, false);
  assert.equal(copy.closest('.card').classList.contains('selected'), false);
  assert.equal(copy.fire('click', click).cancelBubble, true);
  copy.click();
  assert.deepEqual(writes, [prompt]);
  assert.ok(!sheet.open);
  assert.equal(copy.dataset.copied, undefined);

  resolve();
  await settle();
  assert.ok(copy.classList.contains('copied'));
  assert.equal(copy.dataset.copied, 'true');
  assert.equal(copy.getAttribute('aria-label'), 'Copied');
  assert.equal(copy.title, 'Copied');
  assert.equal(copy.textContent, '✓');
  t.mock.timers.tick(1499);
  assert.equal(copy.title, 'Copied');
  t.mock.timers.tick(1);
  assert.equal(copy.dataset.copied, undefined);
  assert.ok(!copy.classList.contains('copied'));
  assert.equal(copy.getAttribute('aria-label'), 'Copy code');
  assert.equal(copy.textContent, '⧉');
});

test('mouse and touch presses on copy never join a canvas pan', async () => {
  const { nodes: { world, viewport } } = await studio('en');
  const copy = world.querySelector('.card-copy-btn');
  const captures = new Set();
  viewport.setPointerCapture = id => captures.add(id);
  viewport.hasPointerCapture = id => captures.has(id);
  const pointer = (type, target, pointerType, pointerId, clientX) => {
    dispatchAt(viewport, type, target, { pointerType, pointerId, clientX, clientY: 10, button: 0 });
  };
  for (const [pointerType, id] of [['mouse', 1], ['touch', 2]]) {
    pointer('pointerdown', copy, pointerType, id, 20);
    pointer('pointermove', viewport, pointerType, id, 75);
    assert.ok(!viewport.classList.contains('dragging'));
    assert.ok(!captures.has(id));
  }
  pointer('pointerdown', copy.closest('.card'), 'touch', 3, 20);
  pointer('pointermove', viewport, 'touch', 3, 75);
  assert.ok(viewport.classList.contains('dragging'));
  assert.ok(captures.has(3));
});

test('denied canvas clipboard leaves a selected, dismissible manual copy on HTTP', async t => {
  const { nodes: { world, sheet } } = await studio('zh', ({ cards }) => { cards[0].display_markdown = bash; });
  const copy = world.querySelector('.card-copy-btn');
  const card = copy.closest('.card');
  assert.equal(copy.title, '复制代码块');
  assert.equal(location.protocol, 'http:');
  const copies = [];
  let allowed = false;
  navigator.clipboard = { writeText: async () => { throw new Error('Clipboard denied'); } };
  document.execCommand = command => {
    assert.equal(command, 'copy');
    const source = document.activeElement;
    assert.ok(card.contains(source) && source.readOnly);
    copies.push(source.value.slice(source.selectionStart, source.selectionEnd));
    return allowed;
  };
  t.mock.timers.enable({ apis: ['setTimeout'] });

  copy.click();
  await settle();
  const manual = card.querySelector('.card-copy-manual');
  assert.equal(manual.textContent, '请手动复制');
  assert.equal(manual.querySelector('textarea'), document.activeElement);
  assert.equal(copy.dataset.copied, undefined);
  assert.ok(!sheet.open);
  assert.ok(document.activeElement.fire('keydown', { key: 'Escape' }).defaultPrevented);
  assert.equal(card.querySelector('textarea'), undefined);
  assert.equal(document.activeElement, copy);

  allowed = true;
  delete navigator.clipboard;
  copy.click();
  await settle();
  assert.deepEqual(copies, [code, code]);
  assert.equal(card.querySelector('textarea'), undefined);
  assert.equal(document.activeElement, copy);
  assert.equal(copy.title, '已复制');
  t.mock.timers.tick(1500);
  assert.equal(copy.title, '复制代码块');
});

test('reader header copies the same payload and resets between attempts', async t => {
  const { nodes: { world, sheet } } = await studio('en', ({ cards }) => { cards[0].display_markdown = bash; });
  world.querySelector('.card-title').click();
  const copy = sheet.querySelector('.reader-copy-btn');
  assert.ok(copy.closest('.reader-header-actions'));
  assert.equal(copy.getAttribute('aria-live'), 'polite');
  assert.equal(copy.textContent, 'Copy code');
  assert.equal(sheet.descendants('code-copy-btn').length, 1);
  let allowed = false;
  const copies = [];
  document.execCommand = () => {
    const source = document.activeElement;
    assert.ok(sheet.contains(source) && source.readOnly);
    copies.push(source.value.slice(source.selectionStart, source.selectionEnd));
    return allowed;
  };
  t.mock.timers.enable({ apis: ['setTimeout'] });
  copy.click();
  await settle();
  assert.equal(sheet.querySelector('.card-copy-manual').querySelector('textarea'), document.activeElement);
  assert.equal(copy.textContent, 'Copy code');
  allowed = true;
  copy.click();
  copy.click();
  await settle();
  assert.deepEqual(copies, [code, code]);
  assert.equal(sheet.querySelector('.card-copy-manual'), undefined);
  assert.equal(copy.textContent, 'Copied');
  t.mock.timers.tick(1500);
  assert.equal(copy.textContent, 'Copy code');
  assert.ok(sheet.open);
});

test('copy controls reveal on hover and focus, size for touch, and stay off the printed page', () => {
  const css = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');
  const hover = css.match(/@media \(hover: hover\) and \(pointer: fine\) \{(?:[^{}]|\{[^{}]*\})*\}/g).join('\n');
  assert.match(hover, /\.card-copy-btn \{ opacity: 0; pointer-events: none; \}/);
  for (const state of ['hover', 'focus-within', 'focus-visible', 'copied', 'selected']) {
    assert.ok(hover.includes(state), state);
  }
  assert.match(hover, /\.card:hover \.card-copy-btn[^{}]*\{ opacity: 1; pointer-events: auto; \}/);
  assert.match(hover, /\.code-block-wrap:hover \.code-copy-btn/);
  const touch = css.match(/@media \(pointer: coarse\), \(max-width: 839px\) \{(?:[^{}]|\{[^{}]*\})*\}/g).join('\n');
  assert.match(touch, /\.card-copy-btn, \.reader-copy-btn \{ min-width: 44px; min-height: 44px; \}/);
  assert.match(css, /\.reader-copy-btn \{ min-inline-size: 9em; white-space: nowrap; \}/);
  const print = css.match(/@media print \{(?:[^{}]|\{[^{}]*\})*\}/)[0];
  assert.match(print, /\.card-copy-btn, \.reader-copy-btn, \.card-copy-manual \{ display: none; \}/);
});
