import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { words } from '../logic.js';
import { createReaderSwipeController, renderReaderPager } from '../reader-pager.js';
import { clearReaderToc, collectReaderHeadings, renderReaderToc } from '../reader-toc.js';
import { Element, makeDocument } from './editor-dom.mjs';

class ReaderElement extends Element {
  dataset = {};
  get ownerDocument() { return document; }
  get tagName() { return this.tag.toUpperCase(); }
  get parentElement() { return this.parent; }
  contains(node) { return node === this || this.children.some(child => child.contains(node)); }
  closest(selector) { return selector.split(', ').includes(this.tag) ? this : this.parent?.closest(selector); }
  querySelectorAll(selector) {
    return this.children.flatMap(child => {
      const matches = selector === '[id]' ? child.id : selector.split(', ').includes(child.tag);
      return [...(matches ? [child] : []), ...child.querySelectorAll(selector)];
    });
  }
  getElementById(id) { return this.querySelectorAll('[id]').find(el => el.id === id); }
  click() { if (!this.disabled) this.fire('click'); }
  scrollIntoView(options) { this.scrollOptions = options; }
  set innerHTML(value) { assert.fail('HTML assignment: ' + value); }
}

function setup() {
  globalThis.document = makeDocument(ReaderElement);
  globalThis.window = { getSelection: () => '' };
}

setup();
globalThis.location = { protocol: 'http:' };
const { markdown } = await import('../markdown.js');

const create = tag => document.createElement(tag);

test('short cards clear a previously visible TOC for zero, one or two non-empty headings', () => {
  setup();
  const nav = create('nav');
  const scrollContainer = Object.assign(create('div'), { scrollTop: 0 });
  for (const count of [0, 1, 2]) {
    renderReaderToc(nav, markdown('# One\n## Two\n### Three', '', {}, 0), words.en.readerToc, scrollContainer);
    assert.equal(nav.hidden, false);
    const body = create('article');
    body.append(markdown(['# One', '## Two'].slice(0, count).join('\n') + '\n#### Four', '', {}, 0));
    const empty = create('h3');
    empty.textContent = '  ';
    body.append(empty);
    renderReaderToc(nav, body, words.en.readerToc, scrollContainer);
    assert.equal(nav.hidden, true);
    assert.deepEqual(nav.children, []);
    assert.ok(!empty.id);
  }
});

test('reader headings preserve levels, DOM order, existing IDs and repeated labels', () => {
  setup();
  const outside = create('div');
  outside.id = 'reader-heading-1';
  document.append(outside);
  const source = '# Same\n## Nested\n> ### Same\n#### Deeper';
  const body = markdown(source, '', {}, 0);
  const elements = body.querySelectorAll('h1, h2, h3');
  elements[2].id = 'reader-heading-2';
  const expected = [
    { id: 'reader-heading-3', level: 1, text: 'Same', element: elements[0] },
    { id: 'reader-heading-4', level: 2, text: 'Nested', element: elements[1] },
    { id: 'reader-heading-2', level: 3, text: 'Same', element: elements[2] },
  ];
  assert.deepEqual(collectReaderHeadings(body), expected);
  assert.deepEqual(collectReaderHeadings(body), expected);
  assert.equal(markdown(source, '').children[0].tag, 'h3');
});

test('localized pills jump immediately, move aria-current and reset for editing and saving', () => {
  setup();
  const nav = create('nav');
  const scrollContainer = Object.assign(create('div'), { scrollTop: 0 });
  const body = markdown('# <img onerror=alert(1)>\n## Middle\n### End', '', {}, 0);
  for (const [copy, label] of [[words.en, 'Contents'], [words.zh, '目录']]) {
    renderReaderToc(nav, body, copy.readerToc, scrollContainer);
    assert.equal(nav.getAttribute('aria-label'), label);
    const headings = collectReaderHeadings(body);
    assert.equal(nav.children.length, 3);
    nav.children.forEach((pill, i) => {
      assert.equal(pill.tag, 'button');
      assert.equal(pill.type, 'button');
      assert.equal(pill.className, 'reader-toc-pill');
      assert.equal(pill.dataset.level, String(i + 1));
      assert.equal(pill.textContent, headings[i].text);
      assert.equal(pill.getAttribute('aria-controls'), headings[i].id);
      assert.equal(pill.children.length, 0);
      pill.click();
      assert.deepEqual(headings[i].element.scrollOptions, { behavior: 'instant', block: 'start' });
      assert.deepEqual(nav.children.filter(p => p.getAttribute('aria-current') === 'location'), [pill]);
    });
    clearReaderToc(nav);
    assert.equal(nav.hidden, true);
    assert.deepEqual(nav.children, []);
  }
  renderReaderToc(nav, markdown('# New\n## Saved\n### Card', '', {}, 0), words.en.readerToc, scrollContainer);
  assert.deepEqual(nav.children.map(p => p.textContent), ['New', 'Saved', 'Card']);
  assert.deepEqual(nav.children.map(pill => pill.getAttribute('aria-current')), ['location', undefined, undefined]);
  const source = readFileSync(new URL('../reader-toc.js', import.meta.url), 'utf8');
  assert.doesNotMatch(source, /innerHTML/);
});

function swipeFixture() {
  setup();
  const root = create('div');
  const paragraph = create('p');
  root.append(paragraph);
  document.append(root);
  let editing = false;
  const visits = [];
  const stop = createReaderSwipeController(root, {
    isEditing: () => editing,
    onNavigate: direction => pager.turnPage(direction),
  });
  const pager = renderReaderPager({ items: ['a', 'b', 'c'], index: 1, prev: 'a', next: 'c' },
    { copy: words.en, onNavigate: card => visits.push(card) });
  const finger = (clientX, clientY, identifier = 7) => ({ clientX, clientY, identifier });
  function send(name, target, touches, changedTouches = []) {
    const event = Object.assign(new Event(name), { touches, changedTouches });
    Object.defineProperty(event, 'target', { value: target });
    document.dispatchEvent(event);
  }
  const start = (target = paragraph) => send('touchstart', target, [finger(100, 100)]);
  const end = (dx, dy, id = 7) => send('touchend', paragraph, [], [finger(100 + dx, 100 + dy, id)]);
  function swipe(dx, dy, target) { start(target); end(dx, dy); }
  return { visits, start, end, swipe, send, finger, root, paragraph, stop, setEditing(value) { editing = value; } };
}

test('a decisive single-finger swipe turns the existing pager once and respects distance and angle', () => {
  const f = swipeFixture();
  f.swipe(-64, 0);
  f.end(-100, 0);
  f.swipe(96, -64);
  f.swipe(63, 0);
  f.swipe(96, 65);
  f.swipe(-10, 190);
  assert.deepEqual(f.visits, ['c', 'a']);
  f.stop();
  f.swipe(-120, 0);
  assert.deepEqual(f.visits, ['c', 'a']);
});

test('a second finger, a cancelled touch or a different finger ending discards the gesture', () => {
  const f = swipeFixture();
  const pair = [f.finger(100, 100), f.finger(90, 100, 8)];
  for (const event of ['touchstart', 'touchmove']) {
    f.start();
    f.send(event, document.body, pair);
    f.send('touchend', document.body, pair.slice(0, 1), pair.slice(1));
    f.end(-120, 0);
  }
  f.send('touchstart', f.root, pair);
  f.end(-120, 0);
  f.start();
  f.send('touchcancel', f.paragraph, []);
  f.end(120, 0);
  f.start();
  f.end(120, 0, 8);
  assert.deepEqual(f.visits, []);
  f.swipe(-90, 0);
  assert.deepEqual(f.visits, ['c']);
});

test('editing and selection at either endpoint prevent paging', () => {
  const f = swipeFixture();
  for (const block of [value => f.setEditing(value), value => { window.getSelection = () => value ? 'selected' : ''; }]) {
    block(true);
    f.start();
    block(false);
    f.end(100, 0);
    f.start();
    block(true);
    f.end(100, 0);
    block(false);
  }
  assert.deepEqual(f.visits, []);
});

test('swipes starting in controls or overflow ancestors leave those interactions alone', () => {
  const f = swipeFixture();
  for (const tag of ['input', 'textarea', 'select', 'button']) {
    const control = create(tag);
    f.root.append(control);
    f.swipe(-100, 0, control);
  }
  for (const [tag, style] of [['pre', ''], ['table', ''], ['nav', 'reader-toc'], ['div', 'media-gallery']]) {
    const scroller = create(tag);
    scroller.className = style;
    scroller.scrollWidth = 205;
    scroller.clientWidth = 200;
    const child = create('span');
    scroller.append(child);
    f.root.append(scroller);
    f.swipe(-100, 0, child);
  }
  f.swipe(-100, 0, document.body);
  assert.deepEqual(f.visits, []);
  f.paragraph.clientWidth = 200;
  f.paragraph.scrollWidth = 204;
  f.swipe(-100, 0);
  assert.deepEqual(f.visits, ['c']);
});
