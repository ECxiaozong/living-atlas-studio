import assert from 'node:assert/strict';
import test from 'node:test';
import { element } from '../dom.js';
import { formatBoardDiffMarkdown, historyDrawer } from '../history.js';
import { words } from '../logic.js';
import { Element, makeDocument } from './editor-dom.mjs';

const empty = {
  addedCards: [], modifiedCards: [], removedCards: [], addedRegions: [], renamedRegions: [],
  removedRegions: [], addedEdges: [], removedEdges: [],
};
const batch = { id: 'review', summary: 'Review\r\n  changes', can_rollback: true };
const populated = {
  addedCards: [{ title: 'New\u2028 card' }], removedCards: [{ title: 'Draft' }],
  modifiedCards: [{
    card: { title: 'Evidence' }, title: { before: 'Early\r\n draft', after: 'Evidence' },
    movement: { before: { x: 2, y: 4 }, after: { x: 6, y: 8 } },
    statusTags: { before: [], after: [{ name: '风险' }] }, region: { before: null, after: 'r' },
    body: { addedCount: 3, removedCount: 2, lines: [] },
  }],
  addedRegions: [{ id: 'r', title: 'Field\n notes' }],
  renamedRegions: [{ id: 's', title: { before: 'Sources', after: 'Reviewed sources' } }],
  removedRegions: [{ id: 't', title: 'Archive' }],
  addedEdges: [{ fromTitle: 'Evidence', label: 'supports', toTitle: 'Claim', explanation: 'Two\n readings' }],
  removedEdges: [{ fromTitle: 'Draft', label: 'compares', toTitle: 'Proof' }],
};
const summary = (diff, entry = batch) => formatBoardDiffMarkdown(diff, { batch: entry, locale: 'en', t: words.en });

test('an empty diff has a localized title, zero counts and no empty sections', () => {
  assert.equal(formatBoardDiffMarkdown({ ...empty, batch: { summary: '  ' } }, { locale: 'zh', t: words.zh }),
    '# ' + words.zh.untitled + '\n\n新增卡片 0 · 修改卡片 0 · 移除卡片 0 · 大区变更 0 · 连线变更 0\n\n' + words.zh.noDiff + '\n');
});

test('Markdown preserves every change group and keeps each edited card on a single line', () => {
  assert.equal(summary(populated), `# Review changes

Added cards 1 · Edited cards 1 · Removed cards 1 · Region changes 3 · Connection changes 2

## Added cards

- New card

## Edited cards

- Evidence · Title · Early draft → Evidence · Status · No tags → Risk · Position · (2.0, 4.0) → (6.0, 8.0) · Region · Ungrouped → Field notes · Body: 3 lines added, 2 removed

## Removed cards

- Draft

## Added regions

- Field notes

## Renamed regions

- Sources → Reviewed sources

## Removed regions

- Archive

## Added connections

- Evidence · supports · Claim · Two readings

## Removed connections

- Draft · compares · Proof
`);
});

class HistoryElement extends Element {
  dataset = {};
  get isConnected() { return Boolean(this.closest('document')); }
  select() { this.setSelectionRange(0, this.value.length); }
}

const flush = () => new Promise(resolve => setImmediate(resolve));

async function setup(ctx, clipboard) {
  const navigator = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { clipboard } });
  ctx.after(() => {
    if (navigator) Object.defineProperty(globalThis, 'navigator', navigator);
    else delete globalThis.navigator;
  });
  globalThis.document = makeDocument(HistoryElement);
  const other = { id: 'other', summary: 'Other batch' };
  const { root } = historyDrawer({
    t: words.en, locale: 'en', isCurrent: () => true,
    button(label, action, className = 'button') {
      const control = element('button', className, label);
      control.addEventListener('click', action);
      return control;
    },
    request: async path => {
      if (path === '/api/batches') return { batches: [batch, other] };
      if (path === '/api/diff?batch=review') return populated;
      assert.equal(path, '/api/diff?batch=other');
      return empty;
    },
  });
  document.append(root);
  await flush();
  async function toggle(index) {
    root.descendants('history-toggle')[index].fire('click');
    assert.equal(root.descendants('history-copy').length, 0);
    await flush();
  }
  await toggle(0);
  const control = root.descendants('history-copy')[0];
  async function copy() { control.fire('click'); await flush(); }
  return { root, control, copy, toggle };
}

test('copy writes the displayed summary and briefly confirms in the same action bar', async ctx => {
  const writes = [];
  const ui = await setup(ctx, { writeText: async text => writes.push(text) });
  const [actions] = ui.root.descendants('history-actions');
  assert.deepEqual(actions.children.map(control => control.textContent), ['Copy Change Summary', 'Roll back changes']);
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  await ui.copy();
  assert.deepEqual(writes, [summary(populated)]);
  assert.equal(ui.control.textContent, 'Copied');
  ctx.mock.timers.tick(2000);
  assert.equal(ui.control.textContent, 'Copy Change Summary');
});

for (const [name, clipboard] of [
  ['plain HTTP', undefined],
  ['denied clipboard', { writeText: async () => { throw Error('Denied'); } }],
]) {
  test(name + ' offers the selected Markdown for manual copy and can retry', async ctx => {
    const ui = await setup(ctx, clipboard);
    const expected = summary(populated);
    let allowed = false;
    const attempts = [];
    document.execCommand = command => { attempts.push(command); return allowed; };
    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    await ui.copy();
    const [source] = ui.root.descendants('history-detail')[0].descendants('note-copy-source');
    assert.equal(source.tag, 'textarea');
    assert.equal(source.readOnly, true);
    assert.equal(source.value, expected);
    assert.equal(source, document.activeElement);
    assert.deepEqual([source.selectionStart, source.selectionEnd], [0, expected.length]);
    assert.equal(ui.control.textContent, 'Copy Change Summary');
    allowed = true;
    await ui.copy();
    assert.deepEqual(attempts, ['copy', 'copy']);
    assert.equal(ui.root.descendants('note-copy-source').length, 0);
    assert.equal(ui.control.textContent, 'Copied');
    assert.equal(document.activeElement, ui.control);
  });
}

for (const next of ['collapse', 'switch']) {
  for (const outcome of ['success', 'denial']) {
    test(next + ' ignores late clipboard ' + outcome, async ctx => {
      let settle;
      const ui = await setup(ctx, { writeText: () => new Promise((resolve, reject) => {
        settle = outcome === 'success' ? resolve : () => reject(Error('Denied'));
      }) });
      await ui.copy();
      assert.equal(ui.control.disabled, true);
      await ui.toggle(next === 'switch' ? 1 : 0);
      let fallbackAttempts = 0;
      document.execCommand = () => { fallbackAttempts++; return false; };
      settle();
      await flush();
      assert.equal(fallbackAttempts, 0);
      assert.equal(ui.control.textContent, 'Copy Change Summary');
      assert.equal(ui.root.descendants('note-copy-source').length, 0);
      const active = ui.root.descendants('history-copy');
      assert.equal(active.length, next === 'switch' ? 1 : 0);
      if (active.length) {
        assert.equal(active[0].textContent, 'Copy Change Summary');
        assert.equal(active[0].disabled, false);
      }
    });
  }
}
