import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { words } from '../logic.js';
import { formatDecisionsMarkdown } from '../review-hub.js';
import { offlineShare, shareScript } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

const scaleKey = 'living-atlas:share-reader-scale';
const scaleProperty = '--reader-font-scale';
const read = path => readFileSync(new URL(path, import.meta.url), 'utf8');

function shareReader(storage) {
  const share = offlineShare([], 'en', undefined, { storage });
  return {
    ...share,
    smaller: share.nodes['#reader-font-dec'],
    larger: share.nodes['#reader-font-inc'],
    assertScale(value, atMinimum = false, atMaximum = false) {
      assert.equal(share.nodes.dialog.style[scaleProperty], value);
      assert.equal(this.smaller.disabled, atMinimum);
      assert.equal(this.larger.disabled, atMaximum);
    },
  };
}

test('offline reader steps through three sizes, keeps focus at the bounds and restores the saved size', () => {
  const settings = new Map([['living-atlas:reader-scale', '1.12']]);
  const writes = [];
  const storage = {
    getItem: key => settings.get(key) ?? null,
    setItem(key, value) { writes.push([key, value]); settings.set(key, value); },
  };
  const reader = shareReader(storage);
  const { eligible, nodes, smaller, larger, document } = reader;
  eligible.click();
  reader.assertScale('1');
  smaller.focus();
  smaller.click();
  reader.assertScale('0.92', true);
  assert.equal(document.activeElement, larger);
  smaller.click();
  nodes['#reader-next'].click();
  assert.equal(nodes['#reader-body'].textContent, 'ATLAS references');
  reader.assertScale('0.92', true);
  larger.click();
  reader.assertScale('1');
  larger.click();
  reader.assertScale('1.12', false, true);
  assert.equal(document.activeElement, smaller);
  larger.click();
  assert.deepEqual(writes, [[scaleKey, '0.92'], [scaleKey, '1'], [scaleKey, '1.12']]);

  nodes.dialog.close();
  eligible.click();
  reader.assertScale('1.12', false, true);
  const reopened = shareReader(storage);
  reopened.assertScale('1.12', false, true);
  reopened.smaller.click();
  reopened.smaller.click();
  shareReader(storage).assertScale('0.92', true);
});

test('offline scale defaults on invalid or inaccessible storage and still changes in memory', () => {
  for (const invalid of [null, '', 'not a size', 'NaN', 'Infinity', '1.01', '1.12px', '0']) {
    shareReader({ getItem: () => invalid }).assertScale('1');
  }
  const blocked = () => { throw new DOMException('Storage unavailable', 'SecurityError'); };
  for (const storage of [undefined, { getItem: blocked, setItem: blocked }]) {
    const reader = shareReader(storage);
    reader.assertScale('1');
    reader.larger.click();
    reader.assertScale('1.12', false, true);
    reader.smaller.click();
    reader.assertScale('1');
  }
  const readOnly = shareReader({ getItem: () => '0.92', setItem: blocked });
  readOnly.assertScale('0.92', true);
  readOnly.larger.click();
  readOnly.assertScale('1');
});

test('offline font controls have bilingual labels, semantic styling, touch targets and print suppression', () => {
  const template = read('../../crates/atlas-core/src/export_html.rs');
  const toolbar = template.split('<dialog id="card-reader"><div class="reader-toolbar">\n')[1].split('</div>')[0];
  assert.match(toolbar, /^<button id="reader-font-dec" type="button" aria-label="减小字号 \/ Smaller text" title="减小字号 \/ Smaller text">A−<\/button>\n<button id="reader-font-inc" type="button" aria-label="增大字号 \/ Larger text" title="增大字号 \/ Larger text">A\+<\/button>\n<button id="reader-locate"/);
  const css = read('../../crates/atlas-core/src/board_share/style.css');
  assert.match(css, /#reader-body\s*\{[^}]*var\(--reader-font-scale,\s*1\)\)\/1\.75/);
  assert.match(css, /#reader-header[^{}]*\{[^}]*var\(--reader-font-scale,\s*1\)/);
  assert.match(css, /#reader-body code\{font-size:\.85em;line-height:inherit/);
  const buttonStyle = css.match(/:is\(#reader-font-dec,#reader-font-inc\)\s*\{([^}]+)\}/)[1];
  assert.match(buttonStyle, /border:1px solid var\(--field-line\)/);
  assert.match(buttonStyle, /background:var\(--paper\);color:var\(--muted\)/);
  assert.match(buttonStyle, /font-variant-numeric:tabular-nums/);
  assert.match(css, /@media \(pointer:coarse\),\(max-width:760px\)\{[^]*?#reader-font-dec,#reader-font-inc,[^{]*\{min-height:44px;min-width:44px/);
  assert.match(css.split('@media print')[1], /#reader-font-dec,#reader-font-inc\{display:none\}/);
  assert.doesNotMatch(template + shareScript, /\binnerHTML\b/);
});

const empty = {
  status_counts: { total: 3, '已定稿': 2, '砍项': 1 },
  pending_and_risk_cards: [],
  unresolved_marks: [{ note: 'Review only' }],
  sketch_annotations: [{ text: 'Sticker only' }],
  findings: [{ title: 'Health only' }],
};
const risk = { id: 'Loose', status: '风险', title: 'Loose\n \t[edge] <b>&', region_title: 'Region only' };
const pending = { id: 'Map', status: '待定', title: 'Confirm *map*' };

test('decisions Markdown is deterministic, safely flattens titles and copies only the rendered buckets', () => {
  const report = { ...empty, pending_and_risk_cards: [risk, pending,
    { status: '待定', title: '1. Plan\n- Later' }, { status: '待定', title: '---' },
    { status: '风险', title: ' \n ' },
  ] };
  const boardTitle = ' Field\n & [Notes] <draft> ';
  const expected = [
    '# Field &amp; \\[Notes\\] &lt;draft&gt; — Decisions (5)', '',
    '## Pending', '', '- Confirm \\*map\\*', '- 1\\. Plan - Later', '- \\---', '',
    '## Risk', '', '- Loose \\[edge\\] &lt;b&gt;&amp;', '- Untitled', '',
  ].join('\n');
  assert.equal(formatDecisionsMarkdown(boardTitle, report, words.en), expected);
  assert.equal(formatDecisionsMarkdown(boardTitle, structuredClone(report), words.en), expected);
  assert.equal(formatDecisionsMarkdown(' ', { title: '边界\n笔记', pending_and_risk_cards: [risk] }, words.zh),
    '# 边界 笔记 — 决策清单（1）\n\n## 风险\n\n- Loose \\[edge\\] &lt;b&gt;&amp;\n');
  assert.equal(formatDecisionsMarkdown('', { pending_and_risk_cards: [pending] }, words.en),
    '# Untitled — Decisions (1)\n\n## Pending\n\n- Confirm \\*map\\*\n');
  assert.equal(formatDecisionsMarkdown(boardTitle, empty, words.en), '');
  assert.equal(formatDecisionsMarkdown(boardTitle, undefined, words.en), '');
});

for (const [locale, action, confirmation, heading, status] of [
  ['en', 'Copy decisions', 'Copied', 'Decisions (1)', 'Risk'],
  ['zh', '复制决策清单', '已复制', '决策清单（1）', '风险'],
]) {
  test('Studio copies live decisions and keeps the Markdown selected on plain HTTP in ' + locale, async ctx => {
    const flagged = { id: 'field', title: 'Field Board' };
    let board;
    const { nodes, copy } = await studio(locale, scene => {
      scene.canvases.push(flagged);
      board = scene;
    });
    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    const fetchStudio = globalThis.fetch;
    let finishReport;
    globalThis.fetch = (path, options) => {
      if (path === '/api/board?canvas=field') return Response.json({ ...board, canvas: flagged });
      if (path === '/api/doctor?canvas=field') return new Promise(resolve => { finishReport = resolve; });
      if (path === '/api/doctor?canvas=board') return Response.json(empty);
      return fetchStudio(path, options);
    };
    const writes = [];
    navigator.clipboard = { writeText: text => writes.push(text) };
    const open = Object.assign(new Event('keydown', { cancelable: true }), { key: 'R', ctrlKey: true, shiftKey: true });
    Object.defineProperty(open, 'target', { value: nodes.viewport });
    document.dispatchEvent(open);
    await tick();

    const hub = nodes.drawer.querySelector('.review-hub');
    hub.isConnected = true;
    const control = hub.querySelector('.review-copy-decisions');
    const click = async () => { control.click(); await tick(); };
    const selectTab = label => hub.querySelector('.review-tabs').children.find(button => button.textContent === label).click();
    assert.equal(control.tag, 'button');
    assert.equal(control.type, 'button');
    assert.equal(control.getAttribute('aria-live'), 'polite');
    assert.equal(control.textContent, action);
    assert.equal(control.hidden, true);
    await click();
    assert.deepEqual(writes, []);

    nodes.boards.children[1].click();
    await tick();
    assert.equal(control.hidden, true);
    finishReport(Response.json({ ...empty, pending_and_risk_cards: [risk] }));
    await tick();
    assert.equal(control.hidden, false);
    assert.deepEqual(hub.descendants('review-locate').map(row => row.textContent), [risk.title]);
    for (const tab of [copy.reviewTab, copy.health]) {
      selectTab(tab);
      assert.equal(control.hidden, true);
      await click();
    }
    assert.deepEqual(writes, []);
    selectTab(copy.decisions);
    assert.equal(control.hidden, false);

    const expected = `# Field Board — ${heading}\n\n## ${status}\n\n- Loose \\[edge\\] &lt;b&gt;&amp;\n`;
    await click();
    assert.deepEqual(writes, [expected]);
    assert.equal(control.textContent, confirmation);
    assert.equal(hub.querySelector('.review-copy-decisions'), control);
    assert.equal(control.hidden, false);
    ctx.mock.timers.tick(1600);
    assert.equal(control.textContent, action);

    location.href = 'http://192.0.2.1/';
    navigator.clipboard = locale === 'en' ? undefined : { writeText: async () => { throw new Error('Denied'); } };
    const legacyCalls = [];
    let legacyCopyWorks = false;
    document.execCommand = command => {
      legacyCalls.push(command);
      const source = hub.querySelector('textarea');
      assert.equal(source.readOnly, true);
      assert.equal(document.activeElement, source);
      assert.equal(source.value.slice(source.selectionStart, source.selectionEnd), expected);
      return legacyCopyWorks;
    };
    await click();
    assert.equal(hub.querySelector('textarea').parent.textContent, copy.copyMarkdownManually);
    assert.equal(control.textContent, action);
    legacyCopyWorks = true;
    await click();
    assert.deepEqual(legacyCalls, ['copy', 'copy']);
    assert.equal(hub.querySelector('textarea'), undefined);
    assert.equal(document.activeElement, control);
    assert.equal(control.textContent, confirmation);

    nodes.boards.children[0].click();
    await tick();
    assert.equal(control.hidden, true);
    assert.equal(control.textContent, action);
    assert.deepEqual(writes, [expected]);
  });
}

test('the Decisions button shares the fixed checklist width and hairline with 44px touch sizing', () => {
  const css = read('../studio.css');
  assert.match(css, /\.review-copy-decisions, \.review-copy-open, \.review-copy-health\s*\{[^}]*inline-size: min\(11em, 100%\); white-space: nowrap;/);
  assert.match(css, /\.review-copy-decisions, [^{]*\.review-copy-health\s*\{[^}]*border: 1px solid var\(--hairline\)/);
  assert.match(css, /@media \(pointer: coarse\), \(max-width: 839px\)\s*\{[^]*?\.review-toolbar \.button,[^{]*\{ min-height: 44px; \}\s*\.review-copy-decisions\s*\{ min-width: 44px; \}/);
});
