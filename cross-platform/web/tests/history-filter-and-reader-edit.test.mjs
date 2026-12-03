import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { element } from '../dom.js';
import { formatBoardDiffMarkdown, historyDrawer, renderBoardDiff } from '../history.js';
import { words } from '../logic.js';
import { renderShortcutsSheet } from '../shortcuts-sheet.js';
import { Element, makeDocument } from './editor-dom.mjs';
import { studio } from './studio-fixture.mjs';

const empty = {
  addedCards: [], modifiedCards: [], removedCards: [], addedRegions: [], renamedRegions: [],
  removedRegions: [], addedEdges: [], removedEdges: [],
};
const added = {
  addedCards: [{ title: 'North' }, { title: 'South' }], addedRegions: [{ title: 'Field' }],
  addedEdges: [{ fromTitle: 'North', label: 'supports', toTitle: 'South' }],
};
const edited = {
  modifiedCards: [{ card: { title: 'Map' }, body: { addedCount: 5, removedCount: 2, lines: [] } }],
  renamedRegions: [{ title: { before: 'Ridge', after: 'Range' } }],
};
const removed = {
  removedCards: [{ title: 'Draft' }], removedRegions: [{ title: 'Archive' }],
  removedEdges: [{ fromTitle: 'Draft', label: 'supports', toTitle: 'Map' }],
};
function button(label, action, className) {
  const control = element('button', className, label);
  control.addEventListener('click', action);
  return control;
}

test('the diff filter needs two change kinds, even when one kind spans multiple sections', () => {
  globalThis.document = makeDocument();
  const render = changes => renderBoardDiff({ ...empty, ...changes }, { locale: 'en', t: words.en, button });
  for (const changes of [{}, added, edited, removed]) {
    const diff = render(changes);
    assert.equal(diff.descendants('history-diff-filter').length, 0);
    assert.equal(diff.descendants('diff-list').length, Object.keys(changes).length);
    if (!Object.keys(changes).length) assert.equal(diff.textContent, words.en.noDiff);
  }
  for (const [changes, labels] of [
    [{ ...added, ...edited }, ['All 6', 'Added 4', 'Edited 2']],
    [{ ...added, ...removed }, ['All 7', 'Added 4', 'Removed 3']],
    [{ ...edited, ...removed }, ['All 5', 'Edited 2', 'Removed 3']],
  ]) {
    const [bar] = render(changes).descendants('history-diff-filter');
    assert.deepEqual(bar.children.map(node => node.textContent), labels);
  }
});

for (const locale of ['en', 'zh']) {
  test('filtering a batch keeps all change kinds in the copied summary in ' + locale, async ctx => {
    class HistoryElement extends Element {
      get isConnected() { return Boolean(this.closest('document')); }
    }
    globalThis.document = makeDocument(HistoryElement);
    const writes = [];
    const t = words[locale];
    const diff = { ...added, ...edited, ...removed };
    const batch = { id: 'revision', summary: 'Board revision' };
    const { root } = historyDrawer({ button, locale, t, isCurrent: () => true,
      request: async path => path === '/api/batches' ? { batches: [batch] } : diff,
    });
    document.append(root);
    await tick();
    root.descendants('history-toggle')[0].fire('click');
    await tick();

    const [bar] = root.descendants('history-diff-filter');
    const controls = bar.children;
    assert.equal(bar.getAttribute('role'), 'group');
    assert.deepEqual(controls.map(node => node.textContent), locale === 'en'
      ? ['All 9', 'Added 4', 'Edited 2', 'Removed 3'] : ['全部 9', '新增 4', '修改 2', '移除 3']);
    const sections = root.descendants('board-diff')[0].children.filter(node => node.tag === 'section');
    const all = [t.addedCards, t.modifiedCards, t.removedCards, t.addedRegions, t.renamedRegions, t.removedRegions, t.addedEdges, t.removedEdges];
    function check(index, headings) {
      assert.deepEqual(controls.map(node => node.getAttribute('aria-pressed')), controls.map((_, i) => String(i === index)));
      assert.deepEqual(sections.filter(node => !node.hidden).map(node => node.children[0].textContent.split(' · ')[0]), headings);
    }
    check(0, all);
    controls[1].fire('click');
    check(1, [t.addedCards, t.addedRegions, t.addedEdges]);
    controls[2].fire('click');
    check(2, [t.modifiedCards, t.renamedRegions]);
    controls[3].fire('click');
    check(3, [t.removedCards, t.removedRegions, t.removedEdges]);

    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    const navigatorDescriptor = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
    Object.defineProperty(globalThis, 'navigator', { configurable: true, value: {
      clipboard: { writeText: text => writes.push(text) },
    } });
    ctx.after(() => Object.defineProperty(globalThis, 'navigator', navigatorDescriptor));
    root.descendants('history-copy')[0].fire('click');
    await tick();
    assert.deepEqual(writes, [formatBoardDiffMarkdown(diff, { batch, locale, t })]);
    assert.equal(root.descendants('history-copy')[0].textContent, t.summaryCopied);
    check(3, [t.removedCards, t.removedRegions, t.removedEdges]);
    controls[0].fire('click');
    check(0, all);
  });

  test('reader quick edit respects text entry, editability and keyboard composition in ' + locale, async () => {
    const { nodes: { world, sheet }, copy, writes } = await studio(locale, ({ cards }) => {
      cards[1].content_id = null;
      cards[2].draft = 'Unsaved draft';
    });
    const open = title => world.descendants('card-title').find(node => node.textContent === title).click();
    function press(key, fields = {}, target = document.activeElement) {
      const event = { key, target, ...fields, preventDefault() { this.defaultPrevented = true; } };
      sheet.onkeydown?.(event);
      return Boolean(event.defaultPrevented);
    }
    for (const title of ['Margin', 'Loose']) {
      open(title);
      assert.equal(press('e'), false);
      assert.equal(sheet.querySelector('.card-reader').dataset.cardId, title);
      sheet.close();
    }
    open('Map');
    for (const flag of ['ctrlKey', 'metaKey', 'altKey', 'isComposing', 'repeat']) {
      assert.equal(press('e', { [flag]: true }), false);
    }
    assert.equal(press('E', { keyCode: 229 }), false);
    press('E', { defaultPrevented: true });
    const editable = document.createElement('div');
    editable.setAttribute('contenteditable', '');
    const child = document.createElement('span');
    editable.append(child);
    for (const target of [child, ...['input', 'textarea', 'select'].map(tag => document.createElement(tag))]) {
      target.focus();
      assert.equal(press('e'), false);
    }
    const linksButton = sheet.querySelector('.card-links').children.find(node => node.tag === 'button');
    linksButton.click();
    assert.equal(press('e', {}, linksButton), false);
    linksButton.click();
    const edit = sheet.querySelector('[aria-keyshortcuts="E"]');
    edit.focus();
    const key = locale === 'en' ? 'e' : 'E';
    assert.equal(press(key, { shiftKey: key === 'E' }), true);
    const editor = sheet.querySelector('textarea');
    assert.equal(document.activeElement, editor);
    assert.equal(editor.value, 'Field notes');
    editor.value += ' in progress';
    assert.equal(press('e'), false);
    assert.equal(sheet.querySelector('textarea'), editor);
    assert.equal(editor.value, 'Field notes in progress');
    assert.deepEqual(writes, []);
    sheet.fire('cancel');
    assert.equal(sheet.querySelector('.card-reader').dataset.cardId, 'Map');

    const row = renderShortcutsSheet(copy).descendants('shortcut-row').find(node => node.querySelector('kbd').textContent === 'E');
    assert.equal(row.querySelector('dt').textContent, locale === 'en' ? 'Edit current card' : '编辑当前卡片');
  });
}
