import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { offlineShare } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

const markdown = '# 画板\n\n<script>literal</script>\n\n```js\n  code();\n```\n';

for (const [locale, modifier, label] of [
  ['en', 'metaKey', 'Copy Full Board Markdown'], ['zh', 'ctrlKey', '复制完整画板 Markdown'],
]) {
  test('Full Markdown from the palette in ' + locale, async t => {
    const other = { id: 'other', title: 'Other' };
    let board;
    const { nodes, copy } = await studio(locale, scene => {
      board = scene;
      scene.canvases.push(other);
    });
    const { notice, sheet } = nodes;
    const palette = nodes['command-palette'];
    function copyWithKeyboard() {
      document.fire('keydown', { key: 'k', [modifier]: true });
      assert.ok(palette.open);
      const selected = palette.querySelector('[aria-selected="true"]');
      assert.equal(selected.children[0].textContent, label);
      const enter = Object.assign(new Event('keydown', { cancelable: true }), { key: 'Enter' });
      Object.defineProperty(enter, 'target', { value: palette.querySelector('input') });
      document.dispatchEvent(enter);
      assert.equal(palette.open, false);
    }
    const requests = [];
    const writes = [];
    globalThis.fetch = async path => {
      requests.push(path);
      return new Response(markdown);
    };

    await t.test('two keystrokes copy the exact export and confirm in the active language', async () => {
      navigator.clipboard = { writeText: value => writes.push(value) };
      copyWithKeyboard();
      await tick();
      assert.deepEqual(requests, ['/api/export']);
      assert.deepEqual(writes, [markdown]);
      assert.equal(notice.textContent, copy.summaryCopied);
      assert.equal(notice.hidden, false);
    });

    await t.test('plain HTTP selects the complete text when both clipboard methods fail', async () => {
      assert.equal(location.protocol, 'http:');
      navigator.clipboard = locale === 'en' ? undefined : { writeText: async () => { throw Error('Denied'); } };
      const commands = [];
      document.execCommand = cmd => { commands.push(cmd); return false; };
      copyWithKeyboard();
      await tick();
      assert.deepEqual(commands, ['copy']);
      assert.ok(sheet.open);
      assert.equal(sheet.querySelector('h2').textContent, label);
      assert.ok(sheet.textContent.includes(copy.copyMarkdownManually));
      const source = sheet.querySelector('textarea');
      assert.ok(source.readOnly);
      assert.equal(document.activeElement, source);
      assert.equal(source.value.slice(source.selectionStart, source.selectionEnd), markdown);
      sheet.close();
    });

    await t.test('export errors show localized feedback', async () => {
      globalThis.fetch = async () => new Response('', { status: 500 });
      copyWithKeyboard();
      await tick();
      assert.equal(notice.textContent, copy.exportError);
      assert.equal(sheet.open, false);
    });

    await t.test('switching boards discards a late export or clipboard denial', async () => {
      const pending = Promise.withResolvers();
      const loading = Promise.withResolvers();
      const delayExport = locale === 'en';
      let attempts = 0;
      navigator.clipboard = { writeText() { attempts++; return delayExport ? undefined : pending.promise; } };
      globalThis.fetch = path => path === '/api/export'
        ? (delayExport ? pending.promise : new Response(markdown)) : loading.promise;
      copyWithKeyboard();
      await tick();
      assert.equal(attempts, delayExport ? 0 : 1);
      nodes.boards.children.find(node => node.textContent === other.title).click();
      const priorNotice = notice.textContent;
      if (delayExport) pending.resolve(new Response(markdown));
      else pending.reject(Error('Denied during navigation'));
      await tick();
      assert.equal(attempts, delayExport ? 0 : 1);
      assert.equal(sheet.open, false);
      assert.equal(notice.textContent, priorNotice);
      loading.resolve(Response.json({ ...board, canvas: other }));
      await tick();
      assert.equal(nodes.boards.querySelector('[aria-selected="true"]').textContent, other.title);
    });
  });
}

for (const [language, label] of [['en', 'Back to top'], ['zh-CN', '回到顶部']]) {
  test('offline reader scroll, motion, paging and close in ' + language, () => {
    const { nodes, document, eligible, motion } = offlineShare([], language);
    const { dialog, '#reader-top': top } = nodes;
    const scroll = position => { dialog.scrollTop = position; dialog.listeners.scroll(); };
    const moves = [];
    dialog.scrollTo = options => { moves.push({ ...options }); scroll(options.top); };
    eligible.click();
    assert.ok(top.hidden);
    assert.equal(top.attributes['aria-label'], label);
    assert.equal(top.title, label);
    for (motion.matches of [false, true]) {
      scroll(480);
      assert.equal(top.hidden, false);
      scroll(479);
      assert.ok(top.hidden);
      scroll(900);
      top.click();
      assert.ok(top.hidden);
    }
    assert.deepEqual(moves, [{ top: 0, behavior: 'smooth' }, { top: 0, behavior: 'auto' }]);
    for (const key of [']', '[']) {
      scroll(600);
      document.listeners.keydown({ key, target: dialog, preventDefault() {} });
      assert.equal(dialog.scrollTop, 0);
      assert.ok(top.hidden);
    }
    scroll(600);
    nodes['#close'].click();
    assert.ok(top.hidden);
    scroll(800);
    assert.ok(top.hidden);
    eligible.click();
    assert.ok(top.hidden);
    assert.equal(dialog.scrollTop, 0);
  });
}

test('export embeds a hidden circular reader button and both readers suppress it in print', () => {
  const read = path => readFileSync(new URL(path, import.meta.url), 'utf8');
  const template = read('../../crates/atlas-core/src/export_html.rs').split('<dialog id="card-reader">')[1].split('</dialog>')[0];
  assert.match(template, /<button id="reader-top" type="button" hidden[^>]*>↑<\/button>/);
  const css = read('../../crates/atlas-core/src/board_share/style.css');
  const style = css.match(/#reader-top\s*\{([^}]+)\}/)[1];
  for (const property of ['position:sticky', 'width:44px', 'height:44px', 'border-radius:50%',
    'border:1px solid var(--line)', 'background:var(--paper)', 'color:var(--ink)']) {
    assert.ok(style.includes(property), property);
  }
  assert.match(css.split('@media print')[1], /#reader-top\b[^{}]*\{\s*display:\s*none/);
  assert.match(read('../studio.css').split('@media print')[1], /\.reader-back-to-top\s*\{\s*display:\s*none/);
});
