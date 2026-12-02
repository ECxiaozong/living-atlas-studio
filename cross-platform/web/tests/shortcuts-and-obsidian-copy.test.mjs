import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as tick } from 'node:timers/promises';
import { Element, setup } from './editor-dom.mjs';
import { handleSystemBack, words } from '../logic.js';
import { dispatchPalette, handleBoardShortcut, paletteEntries, paletteResults, paletteWords, shortcutsCommand } from '../palette.js';
import { handleShortcutsKey, renderShortcutsSheet, shortcutGroups } from '../shortcuts-sheet.js';
import { bindCardNoteCopy } from '../export-menu.js';

test('the question mark opens help outside editors and leaves text entry and composition alone', () => {
  let opens = 0;
  function press(tag, flags = {}) {
    const target = { closest: selector => selector.split(', ').includes(tag), isContentEditable: false };
    const event = { key: '?', shiftKey: true, target, preventDefault() { this.defaultPrevented = true; }, ...flags };
    handleShortcutsKey(event, () => opens++);
    return Boolean(event.defaultPrevented);
  }
  for (const tag of ['input', 'textarea', 'select']) assert.equal(press(tag), false);
  assert.equal(press('span', { target: { isContentEditable: true } }), false);
  for (const flags of [{ isComposing: true }, { keyCode: 229 }, { ctrlKey: true }, { metaKey: true }, { altKey: true }, { key: '/' }]) {
    assert.equal(press('button', flags), false);
  }
  assert.ok(press('button'));
  assert.ok(press('button', { repeat: true }));
  assert.equal(opens, 1);
});

test('Review Hub and Fit All accept only their board shortcuts outside text entry and composition', () => {
  const actions = [];
  function press(key, flags = {}, target = {}) {
    const event = { key, target, preventDefault() { this.defaultPrevented = true; }, ...flags };
    handleBoardShortcut(event, assert.fail, assert.fail, () => actions.push('review'), () => actions.push('fit'));
    return Boolean(event.defaultPrevented);
  }
  const chord = { shiftKey: true, metaKey: true };
  assert.ok(press('R', chord));
  assert.ok(press('r', { shiftKey: true, ctrlKey: true }));
  assert.ok(press('0'));
  for (const [key, flags] of [['R', chord], ['0', {}]]) {
    for (const guard of [{ isComposing: true }, { keyCode: 229 }, { altKey: true }]) {
      assert.equal(press(key, { ...flags, ...guard }), false);
    }
    for (const tag of ['input', 'select', 'textarea', '[contenteditable]:not([contenteditable="false"])']) {
      assert.equal(press(key, flags, { closest: selector => selector.split(', ').includes(tag) }), false);
    }
    assert.equal(press(key, flags, { isContentEditable: true }), false);
    press(key, { ...flags, defaultPrevented: true });
    press(key, { ...flags, repeat: true });
  }
  for (const flags of [{}, { metaKey: true }, { ctrlKey: true }, { shiftKey: true }, { ...chord, ctrlKey: true }]) {
    assert.equal(press('r', flags), false);
  }
  for (const flags of [{ ctrlKey: true }, { metaKey: true }, { shiftKey: true }, chord]) {
    assert.equal(press('0', flags), false);
  }
  assert.deepEqual(actions, ['review', 'review', 'fit']);
});

test('localized palette commands open four reference groups and Android Back closes the sheet first', () => {
  setup();
  for (const [locale, query, titles] of [
    ['zh', '快捷键与手势', ['画布导航', '创作与链接', '演示与审阅', '同步与导出']],
    ['en', 'Shortcuts & Gestures', ['Canvas Navigation', 'Capture & Links', 'Tour & Review', 'Sync & Export']],
  ]) {
    const copy = words[locale];
    const groups = shortcutGroups(copy);
    assert.deepEqual(groups.map(g => g.title), titles);
    assert.deepEqual(groups[0].rows.find(([action]) => action === copy.shortcutFitActual),
      [copy.shortcutFitActual, '0', copy.shortcutDoubleTap]);
    assert.ok(groups[2].rows.find(([action]) => action === copy.reviewHealth).includes('Shift+Mod+R'));
    const entries = paletteEntries({ commands: [shortcutsCommand(copy)], titles: paletteWords[locale] });
    const [entry] = paletteResults(entries, [], query, copy);
    assert.equal(entry.title, query);
    const sheet = new Element('dialog');
    dispatchPalette(entry, { command(id) {
      assert.equal(id, 'shortcuts');
      sheet.replaceChildren(renderShortcutsSheet(copy));
      sheet.open = true;
    } });
    assert.equal(sheet.descendants('shortcut-group').length, 4);
    assert.equal(sheet.descendants('shortcut-row').length, 18);
    const badges = sheet.descendants('shortcut-kbd').map(node => node.textContent);
    for (const key of ['Shift+Mod+O', 'Mod+K', 'Esc', 'Mod+Enter', 'N', 'Mod+Shift+N', '[[', '▶', '←', '→']) {
      assert.ok(badges.includes(key), key);
    }
    const back = new Event('atlas-system-back', { cancelable: true });
    handleSystemBack(back, { sheet: sheet.open, drawer: 'outline', page: 'board' }, {
      sheet: () => { sheet.open = false; },
      drawer: () => assert.fail('Back reached the drawer behind the sheet'),
    });
    assert.ok(back.defaultPrevented);
    assert.equal(sheet.open, false);
  }
});

const markdown = '---\ntitle: "Sample"\n---\n\n[[Journal]]\n\n> [!note]\n> Compare\n';
const id = 'sample/蓝 &?';
const path = '/api/cards/obsidian?id=' + encodeURIComponent(id);

async function reader({ invoke, clipboard, fetch, copy = words.en }) {
  setup();
  globalThis.location = { protocol: invoke ? 'tauri:' : 'http:' };
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { userAgent: 'Test', clipboard } });
  if (invoke) {
    window.__TAURI__ = { core: { invoke } };
    window.__atlasCommandKey = 'test-window';
  }
  globalThis.fetch = fetch;
  const { request } = await import('../transport.js?' + (invoke ? 'native' : 'http'));
  document.createElement = tag => {
    const node = new Element(tag);
    if (tag === 'textarea') node.select = () => node.setSelectionRange(0, node.value.length);
    return node;
  };
  const button = new Element('button');
  button.isConnected = true;
  const feedback = new Element('div');
  const dialog = new Element('dialog');
  dialog.open = true;
  dialog.append(button, feedback);
  document.body.append(dialog);
  bindCardNoteCopy(button, feedback, id, copy, request);
  return { button, feedback, dialog, click: async () => { button.fire('click'); await tick(); } };
}

test('HTTP copy preserves the complete Markdown, and a failed request leaves the clipboard alone', async () => {
  const copied = [];
  let missing = false;
  const ui = await reader({
    clipboard: { writeText: async text => copied.push(text) },
    fetch: async (url, options) => {
      assert.equal(url, path);
      assert.equal(options.method ?? 'GET', 'GET');
      return missing ? Response.json({ error: 'Card not found' }, { status: 404 }) : new Response(markdown);
    },
  });
  await ui.click();
  assert.deepEqual(copied, [markdown]);
  assert.equal(ui.feedback.children[0].textContent, words.en.copiedObsidian);
  missing = true;
  await ui.click();
  assert.equal(ui.feedback.children[0].textContent, words.en.noteExportError);
  assert.deepEqual(copied, [markdown]);
  assert.equal(ui.button.disabled, false);
});

test('native copy uses the window-authorized Tauri command and treats its body as text', async () => {
  const copied = [];
  const calls = [];
  const ui = await reader({ copy: words.zh, clipboard: { writeText: text => copied.push(text) },
    invoke(command, args, options) {
      calls.push([command, args, options]);
      return { status: 200, body: markdown };
    },
  });
  await ui.click();
  assert.deepEqual(calls, [['export_card_obsidian', { query: path.slice(path.indexOf('?') + 1) },
    { headers: { 'X-Atlas-Window': 'test-window' } }]]);
  assert.deepEqual(copied, [markdown]);
  assert.equal(ui.feedback.children[0].textContent, words.zh.copiedObsidian);
});

test('plain HTTP and denied clipboard writes select multiline Markdown inside the reader', async () => {
  for (const clipboard of [undefined, { writeText: async () => { throw Error('Denied'); } }]) {
    const ui = await reader({ clipboard, fetch: async () => new Response(markdown) });
    let allowed = true;
    document.execCommand = command => {
      assert.equal(command, 'copy');
      const input = ui.feedback.children[1];
      assert.equal(document.activeElement, input);
      assert.equal(input.value.slice(input.selectionStart, input.selectionEnd), markdown);
      return allowed;
    };
    await ui.click();
    assert.equal(ui.feedback.children.length, 1);
    assert.equal(ui.feedback.children[0].textContent, words.en.copiedObsidian);
    assert.equal(document.activeElement, ui.button);
    allowed = false;
    await ui.click();
    assert.equal(ui.feedback.children[0].textContent, words.en.copyNoteManually);
    assert.equal(document.activeElement, ui.feedback.children[1]);
  }
});

test('closing a reader while its note is loading cancels the pending clipboard write', async () => {
  let respond;
  const copied = [];
  const ui = await reader({ clipboard: { writeText: text => copied.push(text) },
    fetch: () => new Promise(resolve => { respond = resolve; }) });
  ui.button.fire('click');
  ui.dialog.open = false;
  respond(new Response(markdown));
  await tick();
  assert.deepEqual(copied, []);
});
