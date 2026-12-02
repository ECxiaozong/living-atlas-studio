import assert from 'node:assert/strict';
import test from 'node:test';
import { element } from '../dom.js';
import { words } from '../logic.js';
import { copyPaletteReview, formatReviewSummaryMarkdown, reviewHub } from '../review-hub.js';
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
  const [briefButton] = hub.root.descendants('review-brief-copy');
  const click = async (control = button) => {
    control.fire('click');
    await new Promise(resolve => setImmediate(resolve));
  };
  return { ...hub, button, briefButton, click, setTitle: value => { title = value; } };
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

const briefPath = '/api/export?action_items_only=1';
const briefMarkdown = '# 会议行动清单\n\n- Revisit **材料**\n- <draft>\n';

for (const brief of [false, true]) {
  test('palette copies the ' + (brief ? 'workspace brief' : 'canvas summary') + ' or selects it in Review Hub', async ctx => {
    const paths = [], writes = [], hints = [];
    let opened = 0;
    const clipboard = { writeText: async text => writes.push(text) };
    const request = async path => { paths.push(path); return brief ? briefMarkdown : populated; };
    const hub = setup(ctx, request, clipboard);
    const options = { brief, canvas: 'field/一', boardTitle: 'Review board', t: words.en, request,
      isCurrent: () => true, openReviews: () => { opened++; return hub; }, hint: text => hints.push(text) };
    const markdown = brief ? briefMarkdown : formatReviewSummaryMarkdown(populated, options);
    const path = brief ? briefPath : '/api/doctor?canvas=field%2F%E4%B8%80';
    await copyPaletteReview(options);
    assert.deepEqual(paths, [path]);
    assert.deepEqual(writes, [markdown]);
    assert.deepEqual(hints, ['Copied']);
    assert.equal(opened, 0);

    clipboard.writeText = async () => { throw Error('Denied'); };
    document.execCommand = () => false;
    await copyPaletteReview(options);
    assert.deepEqual(paths, [path, path]);
    assert.equal(opened, 1);
    const [source] = hub.root.descendants('note-copy-source');
    assert.equal(source.value, markdown);
    assert.equal(document.activeElement, source);
    assert.deepEqual([source.selectionStart, source.selectionEnd], [0, markdown.length]);
    assert.deepEqual(hints, ['Copied']);
  });
}

test('a palette copy discards results when the user changes boards during the request', async ctx => {
  const writes = [], hints = [];
  let current = true;
  let opened = false;
  setup(ctx, () => populated, { writeText: text => writes.push(text) });
  await copyPaletteReview({
    brief: false, canvas: 'old', t: words.en, isCurrent: () => current,
    request: async () => { current = false; return populated; },
    openReviews: () => { opened = true; }, hint: text => hints.push(text),
  });
  assert.deepEqual(writes, []);
  assert.deepEqual(hints, []);
  assert.equal(opened, false);
});

test('Copy Action Brief requests the workspace export and copies its exact Markdown', async ctx => {
  const paths = [];
  const writes = [];
  const ui = setup(ctx, async path => {
    paths.push(path);
    return path === briefPath ? briefMarkdown : populated;
  }, { writeText: text => writes.push(text) });
  await ui.refresh('field');
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  await ui.click(ui.briefButton);
  assert.deepEqual(paths, ['/api/doctor?canvas=field', briefPath]);
  assert.deepEqual(writes, [briefMarkdown]);
  assert.equal(ui.briefButton.textContent, 'Copied');
  assert.equal(ui.button.textContent, 'Copy Summary');
  ctx.mock.timers.tick(1600);
  assert.equal(ui.briefButton.textContent, 'Copy Action Brief');
});

for (const [scenario, clipboard] of [
  ['plain HTTP', undefined],
  ['denied clipboard', { writeText: async () => { throw Error('Denied'); } }],
]) {
  test(scenario + ' leaves the action brief selected for manual copy', async ctx => {
    const ui = setup(ctx, async path => path === briefPath ? briefMarkdown : empty, clipboard);
    await ui.refresh('field');
    document.execCommand = () => false;
    await ui.click(ui.briefButton);
    const [manual] = ui.root.descendants('review-copy-manual');
    assert.equal(manual.textContent, words.en.copyBriefManually);
    const [source] = manual.descendants('note-copy-source');
    assert.equal(source.tag, 'textarea');
    assert.equal(source.readOnly, true);
    assert.equal(source.value, briefMarkdown);
    assert.equal(document.activeElement, source);
    assert.deepEqual([source.selectionStart, source.selectionEnd], [0, briefMarkdown.length]);
    assert.equal(ui.briefButton.textContent, 'Copy Action Brief');
  });
}

test('a failed brief export shows a localized message and allows retry', async ctx => {
  let attempts = 0;
  const writes = [];
  const ui = setup(ctx, async path => {
    if (path !== briefPath) return empty;
    if (++attempts === 1) throw Error('Unavailable');
    return briefMarkdown;
  }, { writeText: text => writes.push(text) });
  await ui.refresh('field');
  await ui.click(ui.briefButton);
  const [feedback] = ui.root.descendants('form-message');
  assert.equal(feedback.hidden, false);
  assert.equal(feedback.textContent, words.en.briefCopyError);
  assert.equal(ui.briefButton.disabled, false);
  assert.deepEqual(writes, []);
  await ui.click(ui.briefButton);
  assert.equal(feedback.hidden, true);
  assert.deepEqual(writes, [briefMarkdown]);
});

test('loading the health report preserves a selected brief until the board changes', async ctx => {
  let finishReport;
  const ui = setup(ctx, path => path === briefPath ? Promise.resolve(briefMarkdown) :
    new Promise(resolve => { finishReport = resolve; }));
  const loading = ui.refresh('field');
  document.execCommand = () => false;
  await ui.click(ui.briefButton);
  const [source] = ui.root.descendants('note-copy-source');
  finishReport(populated);
  await loading;
  assert.equal(ui.root.descendants('note-copy-source')[0], source);
  assert.equal(document.activeElement, source);
  const next = ui.refresh('next');
  assert.equal(ui.root.descendants('note-copy-source').length, 0);
  finishReport(empty);
  await next;
});

for (const stage of ['export', 'clipboard denial']) {
  test('switching boards during ' + stage + ' discards stale brief results', async ctx => {
    let finish;
    const writes = [];
    const ui = setup(ctx, async path => {
      if (path !== briefPath) return empty;
      if (stage === 'export') await new Promise(resolve => { finish = resolve; });
      return briefMarkdown;
    }, { writeText: async text => {
      writes.push(text);
      if (stage === 'clipboard denial') await new Promise((_, reject) => { finish = reject; });
    } });
    await ui.refresh('field');
    await ui.click(ui.briefButton);
    assert.equal(ui.briefButton.disabled, true);
    await ui.refresh('next');
    finish();
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(writes, stage === 'export' ? [] : [briefMarkdown]);
    assert.equal(ui.root.descendants('note-copy-source').length, 0);
    assert.equal(ui.root.descendants('form-message')[0].hidden, true);
    assert.equal(ui.briefButton.disabled, false);
    assert.equal(ui.briefButton.textContent, 'Copy Action Brief');
  });
}
