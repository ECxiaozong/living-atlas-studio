import assert from 'node:assert/strict';
import test from 'node:test';
import { renderShortcutsSheet } from '../shortcuts-sheet.js';
import { studio } from './studio-fixture.mjs';

for (const locale of ['en', 'zh']) {
  test('locating the card reached by WikiLink and pager in ' + locale, async () => {
    const { nodes, copy } = await studio(locale, ({ cards }, nodes) => {
      // Start on a loose card, follow its link into East, then page to the distant card.
      cards[2].display_markdown = '[[Map]]';
      Object.assign(cards[1], { x: 2000, y: 1000, width: 200, height: 100 });
      Object.assign(nodes.viewport, { clientWidth: 800, clientHeight: 600 });
    });
    const { world, sheet, viewport } = nodes;
    const open = id => world.descendants('card-title').find(el => el.textContent === id).click();
    function key(key, fields = {}, target = sheet) {
      const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...fields });
      Object.defineProperty(event, 'target', { value: target });
      sheet.onkeydown?.(event);
      return event.defaultPrevented;
    }
    open('Loose');
    const link = sheet.querySelector('.atlas-jump-pill');
    const click = new Event('click');
    Object.defineProperty(click, 'target', { value: link });
    document.dispatchEvent(click);
    assert.equal(sheet.querySelector('.card-reader').dataset.cardId, 'Map');
    window.getSelection = () => ({ isCollapsed: true });
    assert.ok(key(']'));
    assert.equal(sheet.querySelector('.card-reader').dataset.cardId, 'Margin');
    const locate = nodes['reader-locate'];
    assert.ok(sheet.querySelector('.reader-toolbar').contains(locate));
    assert.equal(locate.textContent, locale === 'en' ? 'Locate on board' : '定位到画板');

    for (const tag of ['input', 'textarea', 'select']) {
      assert.equal(key('g', {}, document.createElement(tag)), false);
    }
    const editable = document.createElement('div');
    editable.setAttribute('contenteditable', 'plaintext-only');
    const span = document.createElement('span');
    editable.append(span);
    assert.equal(key('G', {}, span), false);
    for (const flag of ['ctrlKey', 'metaKey', 'altKey', 'isComposing', 'repeat']) {
      assert.equal(key('g', { [flag]: true }), false);
    }
    assert.equal(key('G', { keyCode: 229 }), false);
    assert.equal(sheet.open, true);

    const frames = [];
    globalThis.requestAnimationFrame = fn => frames.push(fn);
    globalThis.matchMedia = query => ({ matches: query === '(prefers-reduced-motion: reduce)' });
    if (locale === 'en') locate.click();
    else assert.ok(key('G', { shiftKey: true }));
    assert.equal(sheet.open, false);
    assert.equal(document.activeElement, viewport);
    assert.deepEqual(world.descendants('focused').map(card => card.dataset.cardId), ['Margin']);
    while (frames.length) frames.shift()();
    const transform = world.style.transform.match(/translate3d\(([^,]+)px,([^,]+)px,0\) scale\(([^)]+)\)/);
    const [x, y, zoom] = transform.slice(1).map(Number);
    assert.equal(x + (2000 + 100) * zoom, viewport.clientWidth / 2);
    assert.equal(y + (1000 + 50) * zoom, viewport.clientHeight / 2);

    open('Loose');
    sheet.querySelectorAll('button').find(el => el.textContent === copy.editCard).click();
    assert.equal(key('g'), false);
    assert.ok(sheet.open && sheet.querySelector('textarea'));
    sheet.fire('cancel');
    assert.ok(key('g')); // Also works without a pager.
    assert.equal(sheet.open, false);
    assert.equal(world.querySelector('.focused').dataset.cardId, 'Loose');

    const row = renderShortcutsSheet(copy).descendants('shortcut-row')
      .find(row => row.querySelector('kbd').textContent === 'G');
    assert.equal(row.querySelector('dt').textContent, locale === 'en' ? 'Locate card on board' : '定位到画板');
  });
}
