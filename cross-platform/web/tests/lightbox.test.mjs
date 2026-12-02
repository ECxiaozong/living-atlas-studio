import test from 'node:test';
import assert from 'node:assert/strict';

globalThis.window = {};
globalThis.location = { protocol: 'http:' };
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Studio test' }, configurable: true });
globalThis.ResizeObserver = class { observe() {} };

const { bindBoardLightbox, clampPan, clampZoom, createLightbox, fitScale, imageIndex, toggleActualSize, zoomImage } =
  await import('../lightbox.js');
const { words } = await import('../logic.js');
const { element, imageElement, markdown } = await import('../markdown.js');
const image = { width: 1600, height: 1200 };
const viewport = { width: 800, height: 600 };
const fitted = { scale: 0.5, x: 0, y: 0, mode: 'fit' };
const actual = { scale: 1, x: 0, y: 0, mode: 'actual' };

test('manual zoom is clamped and keeps the point under the cursor or pinch midpoint', () => {
  assert.equal(clampZoom(0.1), 0.25);
  assert.equal(clampZoom(12), 8);
  assert.equal(clampZoom(2), 2);
  assert.equal(zoomImage(fitted, 0.001, image, viewport).scale, 0.25);
  assert.equal(zoomImage(fitted, 100, image, viewport).scale, 8);
  const anchor = { x: 100, y: -50 };
  assert.deepEqual(zoomImage(fitted, 2, image, viewport, anchor), { scale: 1, x: -100, y: 50, mode: 'custom' });
  assert.deepEqual(zoomImage(fitted, 2, image, viewport, anchor, { x: 125, y: -25 }),
    { scale: 1, x: -75, y: 75, mode: 'custom' });
  const large = { width: 8000, height: 6000 };
  const smallFit = { ...fitted, scale: fitScale(large, viewport) };
  assert.equal(smallFit.scale, 0.1);
  assert.equal(zoomImage(smallFit, 0.5, large, viewport).scale, 0.1);
  assert.equal(zoomImage(smallFit, 2, large, viewport).scale, 0.25);
});

test('double-click alternates fitted and actual size and clears the pan', () => {
  assert.equal(fitScale(image, viewport), 0.5);
  assert.equal(fitScale({ width: 80, height: 60 }, viewport), 1);
  assert.deepEqual(toggleActualSize(fitted, image, viewport), actual);
  assert.deepEqual(toggleActualSize({ ...actual, x: 100 }, image, viewport), fitted);
  assert.deepEqual(toggleActualSize({ ...actual, mode: 'custom', scale: 2 }, image, viewport), fitted);
});

test('drag stays inside each overflow boundary and centers a fitting axis', () => {
  assert.deepEqual(clampPan({ ...actual, x: 500, y: -400 }, image, viewport),
    { ...actual, x: 400, y: -300 });
  assert.deepEqual(clampPan({ ...actual, x: -500, y: 400 }, image, viewport),
    { ...actual, x: -400, y: 300 });
  assert.deepEqual(clampPan({ ...actual, x: 150, y: 100 }, { width: 600, height: 960 }, viewport),
    { ...actual, x: 0, y: 100 });
});

test('gallery navigation stops at either end and handles zero or one image', () => {
  assert.equal(imageIndex(0, -1, 3), 0);
  assert.equal(imageIndex(0, 1, 3), 1);
  assert.equal(imageIndex(2, 1, 3), 2);
  assert.equal(imageIndex(0, 1, 1), 0);
  assert.equal(imageIndex(0, 1, 0), -1);
});

class Element {
  children = [];
  attributes = new Map();
  listeners = [];
  captures = new Set();
  classList = new SetLike();
  dataset = {};
  style = {};
  className = '';
  textContent = '';
  clientWidth = viewport.width;
  clientHeight = viewport.height;
  naturalWidth = image.width;
  naturalHeight = image.height;
  open = false;
  constructor(tag) { this.tag = tag; }
  get isConnected() { return this === document.body || Boolean(this.parent?.isConnected); }
  append(...children) {
    for (const child of children) {
      if (!(child instanceof Element)) continue;
      child.remove();
      child.parent = this;
      this.children.push(child);
    }
  }
  remove() {
    if (!this.parent) return;
    this.parent.children = this.parent.children.filter(child => child !== this);
    this.parent = null;
  }
  replaceChildren(...children) {
    for (const child of [...this.children]) child.remove();
    this.append(...children);
  }
  setAttribute(name, value) { this.attributes.set(name, value); }
  getAttribute(name) { return this.attributes.get(name); }
  matches(selector) {
    if (selector.startsWith('.')) return this.className.split(' ').includes(selector.slice(1));
    if (selector === '[data-image-asset]') return Object.hasOwn(this.dataset, 'imageAsset');
    return this.tag === selector;
  }
  closest(selectors) {
    return selectors.split(', ').some(selector => this.matches(selector)) ? this : this.parent?.closest(selectors);
  }
  querySelectorAll(selector) {
    return this.children.flatMap(child => [
      ...(child.matches(selector) ? [child] : []), ...child.querySelectorAll(selector),
    ]);
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0]; }
  addEventListener(type, handler, options) { this.listeners.push({ type, handler, capture: options === true }); }
  fire(type, fields = {}, bubbles = true) {
    const event = {
      type, target: this, ...fields,
      preventDefault() { this.defaultPrevented = true; },
      stopPropagation() { this.stopped = true; },
    };
    const path = [this];
    if (bubbles) for (let node = this.parent; node; node = node.parent) path.push(node);
    for (const nodes of [[...path].reverse(), path]) {
      const capture = nodes !== path;
      for (const node of nodes) {
        for (const listener of node.listeners) {
          if (listener.type === type && listener.capture === capture) listener.handler(event);
        }
        if (event.stopped) return event;
      }
    }
    return event;
  }
  focus(options) { document.activeElement = this; this.focusOptions = options; }
  showModal() { this.open = true; }
  close() { this.open = false; }
  getBoundingClientRect() { return { ...viewport, left: 0, top: 0 }; }
  setPointerCapture(id) { this.captures.add(id); }
  hasPointerCapture(id) { return this.captures.has(id); }
  releasePointerCapture(id) { this.captures.delete(id); }
}

class SetLike extends Set {
  remove(value) { this.delete(value); }
  toggle(value, on) { if (on) this.add(value); else this.delete(value); }
}

function setupBoard() {
  globalThis.document = { body: new Element('body'), createElement: tag => new Element(tag) };
  const board = element('div');
  const fallbackFocus = element('div');
  document.body.append(fallbackFocus);
  fallbackFocus.append(board);
  const card = element('article', 'card');
  card.dataset.presentation = 'image_card';
  const heading = element('button', 'card-title', 'Chart');
  const firstAsset = 'a'.repeat(64);
  const secondAsset = 'b'.repeat(64);
  const first = imageElement(firstAsset, 'Chart', 'Unavailable');
  card.append(heading, first);
  const notes = element('article', 'card');
  notes.append(markdown('![Detail](data/figure.png)', 'Unavailable', { 'data/figure.png': secondAsset }));
  board.append(card, notes);
  const viewer = createLightbox(words.en);
  bindBoardLightbox(board, viewer, { enabled: () => true, fallbackFocus, fallbackTitle: 'Untitled' });
  const dialog = document.body.querySelector('dialog');
  return { board, card, heading, first, firstAsset, secondAsset, notes, dialog, fallbackFocus, viewer };
}

test('board double-click opens the original and gallery; Esc, Space and backdrop restore the opener', () => {
  const { board, card, heading, first, firstAsset, secondAsset, notes, dialog, fallbackFocus, viewer } = setupBoard();
  const stage = dialog.querySelector('.lightbox-stage');
  const title = dialog.querySelector('.lightbox-title');
  const buttons = dialog.querySelectorAll('button');
  const [close, previous, next] = buttons;
  heading.fire('dblclick');
  notes.fire('dblclick');
  assert.equal(viewer.isOpen, false);
  assert.equal(card.fire('dblclick').defaultPrevented, true);
  assert.equal(viewer.isOpen, true);
  assert.equal(document.activeElement, close);
  const original = stage.querySelector('img');
  assert.equal(original.src, '/api/assets/' + firstAsset);
  original.fire('load', {}, false);
  assert.equal(title.textContent, 'Chart');
  assert.equal(dialog.querySelector('.lightbox-dimensions').textContent, '1600 × 1200 px');
  assert.equal(previous.getAttribute('aria-disabled'), 'true');
  previous.fire('click');
  assert.equal(stage.querySelector('img'), original);
  close.fire('keydown', { key: 'ArrowRight' });
  const second = stage.querySelector('img');
  assert.equal(second.src, '/api/assets/' + secondAsset);
  assert.equal(title.textContent, 'Detail');
  assert.equal(next.getAttribute('aria-disabled'), 'true');
  next.fire('click');
  original.fire('load', {}, false);
  assert.equal(stage.querySelector('img'), second);
  assert.equal(dialog.querySelector('.lightbox-dimensions').textContent, '');
  assert.equal(close.fire('keydown', { key: 'Escape' }).defaultPrevented, true);
  assert.equal(viewer.isOpen, false);
  assert.equal(document.activeElement, first);
  assert.deepEqual(first.focusOptions, { preventScroll: true });

  const embedded = notes.querySelector('[data-image-asset]');
  embedded.querySelector('img').fire('dblclick');
  assert.equal(title.textContent, 'Detail');
  stage.fire('click');
  assert.equal(viewer.isOpen, false);
  assert.equal(document.activeElement, embedded);

  embedded.fire('keydown', { key: 'Enter' });
  assert.equal(viewer.isOpen, true);
  board.replaceChildren();
  close.fire('keydown', { key: ' ' });
  assert.equal(viewer.isOpen, false);
  assert.equal(document.activeElement, fallbackFocus);
});

test('viewer routes double-click, mouse drag, wheel and touch pinch to the overlay', () => {
  const { card, dialog, viewer } = setupBoard();
  card.fire('dblclick');
  const stage = dialog.querySelector('.lightbox-stage');
  const zoom = dialog.querySelector('.lightbox-zoom');
  const photo = stage.querySelector('img');
  photo.fire('load', {}, false);
  assert.equal(zoom.textContent, '50%');
  photo.fire('dblclick');
  assert.equal(zoom.textContent, '100%');
  const pointer = (target, type, pointerId, clientX, clientY, pointerType = 'mouse') =>
    target.fire(type, { pointerId, pointerType, clientX, clientY, button: 0 });
  pointer(photo, 'pointerdown', 1, 400, 300);
  pointer(stage, 'pointermove', 1, 850, 700);
  assert.equal(photo.style.transform, 'translate(-50%, -50%) translate(400px, 300px) scale(1)');
  pointer(stage, 'pointerup', 1, 850, 700);
  stage.fire('click');
  assert.equal(viewer.isOpen, true);
  pointer(photo, 'pointerdown', 1, 400, 300);
  pointer(photo, 'pointerup', 1, 400, 300);
  photo.fire('dblclick');
  assert.equal(zoom.textContent, '50%');
  stage.fire('wheel', { clientX: 400, clientY: 300, deltaMode: 0, deltaY: -5000 });
  assert.equal(zoom.textContent, '800%');
  const fit = dialog.querySelectorAll('button').find(button => button.textContent === 'Fit');
  fit.fire('click');
  pointer(photo, 'pointerdown', 2, 350, 300, 'touch');
  pointer(photo, 'pointerdown', 3, 450, 300, 'touch');
  pointer(stage, 'pointermove', 3, 550, 300, 'touch');
  assert.equal(zoom.textContent, '100%');
  pointer(stage, 'pointerup', 3, 550, 300, 'touch');
  pointer(stage, 'pointerup', 2, 350, 300, 'touch');
  pointer(stage, 'pointerdown', 4, 20, 20);
  stage.fire('click');
  assert.equal(viewer.isOpen, false);
});
