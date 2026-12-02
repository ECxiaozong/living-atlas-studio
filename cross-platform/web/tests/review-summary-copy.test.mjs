import assert from 'node:assert/strict';
import test from 'node:test';
import { element } from '../dom.js';
import { words } from '../logic.js';
import { formatReviewSummaryMarkdown, reviewHub } from '../review-hub.js';
import { Element, makeDocument } from './editor-dom.mjs';

const empty = {
  status_counts: { total: 0 }, pending_and_risk_cards: [], unresolved_marks: [], sketch_annotations: [], findings: [],
};
const populated = {
  title: 'Field notes',
  status_counts: { total: 5, 已定稿: 2, 待定: 1, 风险: 1, 砍项: 1 },
  pending_and_risk_cards: [
    { title: 'Proof', region_title: 'Evidence', status: '待定' },
    { title: 'Delivery', status: '风险' },
  ],
  unresolved_marks: [{ note: 'Check timing.\r\n\n  Ask again.', target_title: 'Delivery', kind: 'todo' }],
  sketch_annotations: [
    { text: 'Second\nreading', target_card_title: 'Proof' },
    { text: 'Group note', region_title: 'Evidence' },
    { text: 'Loose note' },
  ],
  findings: [
    { kind: 'missing_widget_file', title: 'Source', file: 'scan.pdf' },
    { kind: 'empty_region', detail: 'Appendix\nA' },
  ],
};

test('an empty healthy report has a localized tally and an explanation in each section', () => {
  assert.equal(formatReviewSummaryMarkdown(empty, { t: words.zh }),
    `# ${words.zh.untitled}

共 0 张卡片 · 已定稿 0 · 待定 0 · 风险 0 · 砍项 0

## 待拍板

没有待拍板的卡片。

## 评审批注

没有未解决的批注或手绘贴纸。

## 健康体检

画板结构健康
`);
});

test('a populated report falls back to its title and keeps each decision, review and finding on one line', () => {
  assert.equal(formatReviewSummaryMarkdown(populated, { boardTitle: '', t: words.en }), `# Field notes

Cards (5) · Final 2 · Pending 1 · Risk 1 · Cut 1

## Decisions

- Proof · Evidence · Pending
- Delivery · Risk

## Reviews

- Check timing. Ask again. · Delivery · Needs changes
- Second reading · Proof
- Group note · Evidence
- Loose note

## Health

- Source · Bound file missing · scan.pdf
- Empty region · Appendix A
`);
});

class ReviewElement extends Element {
  constructor(tag) {
    super(tag);
    this.dataset = {};
    this.style.setProperty = (key, value) => { this.style[key] = value; };
  }
  get isConnected() { return Boolean(this.closest('document')); }
  prepend(node) { node.parent = this; this.childNodes.unshift(node); }
  select() { this.setSelectionRange(0, this.value.length); }
}

function setup(ctx, request, clipboard) {
  globalThis.document = makeDocument(ReviewElement);
  const originalNavigator = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { clipboard } });
  ctx.after(() => {
    if (originalNavigator) Object.defineProperty(globalThis, 'navigator', originalNavigator);
    else delete globalThis.navigator;
  });
  let title;
  const hub = reviewHub({
    t: words.en, request, boardTitle: () => title,
    button(label, action, className) {
      const control = element('button', className, label);
      control.addEventListener('click', action);
      return control;
    },
  });
  document.append(hub.root);
  const [button] = hub.root.descendants('review-copy');
  const click = async () => {
    button.fire('click');
    await new Promise(resolve => setImmediate(resolve));
  };
  return { ...hub, button, click, setTitle: value => { title = value; } };
}

test('copy is disabled until loaded, uses the current board title, and clears confirmation', async ctx => {
  const writes = [];
  let respond;
  const ui = setup(ctx, () => new Promise(resolve => { respond = resolve; }), {
    writeText: text => { writes.push(text); },
  });
  assert.equal(ui.button.disabled, true);
  const loading = ui.refresh('field');
  await ui.click();
  assert.deepEqual(writes, []);
  respond(populated);
  await loading;
  assert.equal(ui.button.disabled, false);
  const boardTitle = 'December review';
  ui.setTitle(boardTitle);
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  await ui.click();
  assert.deepEqual(writes, [formatReviewSummaryMarkdown(populated, { boardTitle, t: words.en })]);
  assert.match(writes[0], /^# December review\n/);
  assert.equal(ui.button.textContent, 'Copied');
  ctx.mock.timers.tick(2000);
  assert.equal(ui.button.textContent, 'Copy Summary');
});

test('a failed refresh disables copying an earlier report', async ctx => {
  let fail = false;
  const writes = [];
  const ui = setup(ctx, async () => {
    if (fail) throw Error('Unavailable');
    return empty;
  }, { writeText: text => writes.push(text) });
  await ui.refresh('field');
  fail = true;
  await ui.refresh('field');
  assert.equal(ui.button.disabled, true);
  await ui.click();
  assert.deepEqual(writes, []);
});

for (const [scenario, clipboard] of [
  ['plain HTTP', undefined],
  ['denied clipboard', { writeText: async () => { throw Error('Denied'); } }],
]) {
  test(scenario + ' selects the multiline summary inside the panel for automatic or manual copy', async ctx => {
    const ui = setup(ctx, async () => populated, clipboard);
    await ui.refresh('field');
    const expected = formatReviewSummaryMarkdown(populated, { t: words.en });
    const [panel] = ui.root.descendants('review-panel');
    let allowed = false;
    let attempts = 0;
    document.execCommand = command => {
      attempts++;
      const [source] = panel.descendants('note-copy-source');
      assert.equal(command, 'copy');
      assert.equal(source.tag, 'textarea');
      assert.equal(source.readOnly, true);
      assert.equal(source.value, expected);
      assert.equal(document.activeElement, source);
      assert.deepEqual([source.selectionStart, source.selectionEnd], [0, expected.length]);
      return allowed;
    };
    await ui.click();
    assert.equal(panel.descendants('review-copy-manual')[0].textContent, words.en.copySummaryManually);
    assert.equal(ui.button.textContent, 'Copy Summary');
    allowed = true;
    await ui.click();
    assert.equal(attempts, 2);
    assert.equal(panel.descendants('note-copy-source').length, 0);
    assert.equal(document.activeElement, ui.button);
    assert.equal(ui.button.textContent, 'Copied');
  });
}
