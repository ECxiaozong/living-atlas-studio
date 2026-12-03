import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { words } from '../logic.js';
import { formatHealthChecklistMarkdown } from '../review-hub.js';
import { studio } from './studio-fixture.mjs';

function press(key, target, flags = {}) {
  const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...flags });
  Object.defineProperty(event, 'target', { value: target });
  document.dispatchEvent(event);
  return event.defaultPrevented;
}

function wireStudioDialogs() {
  document.querySelector = selector => selector === 'dialog[open]'
    ? document.body.querySelectorAll('dialog').find(dialog => dialog.open)
    : document.body.querySelector(selector);
}

test('Studio slash and Mod+K open the same focused, empty palette', async () => {
  const { nodes } = await studio('en', wireStudioDialogs);
  const palette = nodes['command-palette'];
  const input = palette.querySelector('input');
  nodes.viewport.focus();
  for (const [key, flags] of [['k', { metaKey: true }], ['/', {}], ['k', { ctrlKey: true }]]) {
    input.value = 'Previous search';
    assert.equal(press(key, nodes.viewport, flags), true);
    assert.equal(palette.open, true);
    assert.equal(document.activeElement, input);
    assert.equal(input.value, '');
    input.value = 'Current search';
    assert.equal(press('/', input), false);
    assert.equal(palette.open, true);
    assert.equal(input.value, 'Current search');
    assert.equal(press('Escape', input), true);
    assert.equal(palette.open, false);
    assert.equal(document.activeElement, nodes.viewport);
  }
});

test('Studio slash yields to editors, modifiers, composition, overlays and tours', async () => {
  const { nodes, copy } = await studio('en', wireStudioDialogs);
  const palette = nodes['command-palette'];
  const { viewport, sheet, world } = nodes;
  function ignored(target = viewport, flags) {
    assert.equal(press('/', target, flags), false);
    assert.equal(Boolean(palette.open), false);
  }
  const editable = document.createElement('div');
  editable.setAttribute('contenteditable', '');
  const child = document.createElement('span');
  editable.append(child);
  for (const target of [...['input', 'textarea', 'select'].map(tag => document.createElement(tag)), child]) ignored(target);
  for (const flags of [{ ctrlKey: true }, { metaKey: true }, { altKey: true }, { isComposing: true }, { keyCode: 229 }]) {
    ignored(viewport, flags);
  }
  assert.equal(press('/', viewport, { repeat: true }), true);
  assert.equal(Boolean(palette.open), false);
  assert.equal(press('?', viewport), true);
  assert.equal(sheet.open, true);
  ignored();
  sheet.close();
  world.querySelector('.card-title').click();
  assert.equal(sheet.classList.contains('card-reader-sheet'), true);
  ignored();
  sheet.close();

  const dialog = document.createElement('dialog');
  document.body.append(dialog);
  for (const overlay of [dialog, document.body.querySelector('.image-lightbox')]) {
    overlay.showModal();
    ignored();
    overlay.close();
  }
  world.querySelector('.region-tour').click();
  assert.equal(nodes.board.querySelector('.tour-controls').hidden, false);
  ignored();
  assert.equal(press('Escape', viewport), true);

  nodes['nav-items'].children.find(node => node.textContent.includes(copy.settings)).click();
  assert.equal(nodes.page.hidden, false);
  ignored();
});

test('the rendered Studio Shortcuts sheet lists slash alongside Mod+K in both languages', async () => {
  for (const locale of ['en', 'zh']) {
    const { nodes, copy } = await studio(locale, wireStudioDialogs);
    assert.equal(press('?', nodes.viewport), true);
    const row = nodes.sheet.descendants('shortcut-row').find(item => item.children[0].textContent === copy.shortcutPalette);
    assert.deepEqual(row.descendants('shortcut-kbd').map(key => key.textContent), ['Mod+K', '/']);
  }
});

const findings = [
  { kind: 'ungrouped_card', title: ' Loose\r\n[edge] ' },
  { kind: 'missing_widget_plugin', title: 'Map', plugin_id: 'tool_box' },
  { kind: 'missing_widget_file', title: 'Map', file: 'notes/<missing>.pdf', plugin_id: 'tool_box' },
  { kind: 'empty_region', title: 'Empty *region*' },
  { kind: 'overlapping_cards', title: 'Map', related_card_title: 'Other\t`card`' },
  { kind: 'orphaned_mark', note: ' Check\n- [ ] & <img src=x> ' },
  { kind: 'duplicate_title', title: 'Repeat', detail: '  Found\u2028twice  ' },
];

test('health Markdown includes only findings, preserving report order and escaping literal content', () => {
  const report = {
    title: 'Fallback board', findings,
    status_counts: { total: 4 }, pending_and_risk_cards: [{ title: 'Decision' }],
    unresolved_marks: [{ note: 'Review' }], sketch_annotations: [{ text: 'Sticker' }],
  };
  const title = ' Field\r\n & <Plan> \\ [v2] ';
  const expected = [
    '# Field &amp; &lt;Plan&gt; \\\\ \\[v2\\] — Health Findings (7)', '',
    '- [ ] [Ungrouped card] Loose \\[edge\\]',
    '- [ ] [Bound plugin unavailable] Map · tool\\_box',
    '- [ ] [Bound file missing] Map · notes/&lt;missing&gt;.pdf',
    '- [ ] [Empty region] Empty \\*region\\*',
    '- [ ] [Overlapping cards] Map · Other \\`card\\`',
    '- [ ] [Review target deleted] Check - \\[ \\] &amp; &lt;img src=x&gt;',
    '- [ ] [duplicate\\_title] Repeat · Found twice', '',
  ].join('\n');
  assert.equal(formatHealthChecklistMarkdown(title, report, words.en), expected);
  assert.equal(formatHealthChecklistMarkdown(title, structuredClone(report), words.en), expected);
  assert.equal(formatHealthChecklistMarkdown(' ', { ...report, findings: [findings[0]] }, words.zh),
    '# Fallback board — 画板体检（1）\n\n- [ ] [卡片未分组] Loose \\[edge\\]\n');
  assert.equal(formatHealthChecklistMarkdown('', { findings: [{ kind: 'empty_region' }] }, words.zh),
    '# 未命名内容 — 画板体检（1）\n\n- [ ] [空大区] 未命名内容\n');
  assert.equal(formatHealthChecklistMarkdown(title, { ...report, findings: [] }, words.en), '');
  assert.equal(formatHealthChecklistMarkdown(title, undefined, words.en), '');
});

for (const [locale, action, confirmation, heading, item] of [
  ['en', 'Copy health checklist', 'Copied', 'Health Findings (1)', 'Ungrouped card'],
  ['zh', '复制体检清单', '已复制', '画板体检（1）', '卡片未分组'],
]) {
  test('Studio Health copies only the current board’s findings and falls back to manual selection in ' + locale, async ctx => {
    let board;
    const flagged = { id: 'needs review', title: 'Field Board' };
    const { nodes, copy } = await studio(locale, scene => {
      scene.canvases.push(flagged);
      board = scene;
    });
    ctx.mock.timers.enable({ apis: ['setTimeout'] });
    const fetchStudio = globalThis.fetch;
    let loadFindings;
    globalThis.fetch = async (path, options) => {
      if (path === '/api/board?canvas=needs%20review') return Response.json({ ...board, canvas: flagged });
      if (path.startsWith('/api/doctor?')) {
        const result = path === '/api/doctor?canvas=needs%20review'
          ? await new Promise(resolve => { loadFindings = resolve; }) : [];
        return Response.json({ status_counts: { total: 3 }, pending_and_risk_cards: [],
          unresolved_marks: [{ note: 'Review' }], sketch_annotations: [{ text: 'Sticker' }], findings: result });
      }
      return fetchStudio(path, options);
    };
    const expected = `# Field Board — ${heading}\n\n- [ ] [${item}] Loose \\[edge\\]\n`;
    const writes = [];
    navigator.clipboard = { writeText: text => writes.push(text) };
    assert.equal(press('R', nodes.viewport, { ctrlKey: true, shiftKey: true }), true);
    await tick();

    const panel = nodes.drawer.querySelector('.review-hub');
    panel.isConnected = true;
    const control = panel.querySelector('.review-copy-health');
    const selectTab = label => panel.querySelector('.review-tabs').children.find(button => button.textContent === label).click();
    const click = async () => { control.click(); await tick(); };
    assert.equal(control.type, 'button');
    assert.equal(control.getAttribute('aria-live'), 'polite');
    assert.equal(control.textContent, action);
    assert.equal(control.hidden, true);
    selectTab(copy.health);
    assert.equal(control.hidden, true);
    await click();
    assert.deepEqual(writes, []);

    nodes.boards.children[1].click();
    await tick();
    assert.equal(control.hidden, true);
    loadFindings([findings[0]]);
    await tick();
    assert.equal(control.hidden, false);
    selectTab(copy.reviewTab);
    assert.equal(control.hidden, true);
    selectTab(copy.health);
    assert.equal(control.hidden, false);

    await click();
    assert.deepEqual(writes, [expected]);
    assert.equal(control.textContent, confirmation);
    assert.equal(panel.querySelector('.review-copy-health'), control);
    assert.equal(control.hidden, false);
    ctx.mock.timers.tick(1600);
    assert.equal(control.textContent, action);

    navigator.clipboard = locale === 'en' ? undefined : { writeText: () => Promise.reject(Error('Denied')) };
    let automaticCopyAllowed = false;
    document.execCommand = command => {
      assert.equal(command, 'copy');
      const source = panel.querySelector('textarea');
      assert.equal(source.readOnly, true);
      assert.equal(document.activeElement, source);
      assert.equal(source.value.slice(source.selectionStart, source.selectionEnd), expected);
      return automaticCopyAllowed;
    };
    await click();
    assert.equal(panel.querySelector('textarea').parent.textContent, copy.copyMarkdownManually);
    assert.equal(control.textContent, action);
    automaticCopyAllowed = true;
    await click();
    assert.equal(panel.querySelector('textarea'), undefined);
    assert.equal(document.activeElement, control);
    assert.equal(control.textContent, confirmation);

    nodes.boards.children[0].click();
    await tick();
    assert.equal(control.hidden, true);
    assert.equal(control.textContent, action);
    assert.deepEqual(writes, [expected]);
  });
}

test('the Health button shares the review checklist hairline, fixed width and touch sizing', () => {
  const css = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');
  assert.match(css, /\.review-copy-open, \.review-copy-health\s*\{\s*inline-size: min\(11em, 100%\); white-space: nowrap;/);
  assert.match(css, /\.review-copy, \.review-brief-copy, \.review-copy-open, \.review-copy-health\s*\{[^}]*border: 1px solid var\(--hairline\)/);
  assert.match(css, /@media \(pointer: coarse\), \(max-width: 839px\)\s*\{[^]*?\.review-toolbar \.button,[^{]*\{ min-height: 44px;/);
});
