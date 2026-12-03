import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { studio } from './studio-fixture.mjs';

const full = '# Board\n\n<script>literal text</script>\n\n- [[Map]]\n';
const brief = '## 会议\n\n- [ ] Review **tomorrow**\n';
const exportsByPath = new Map([['/api/export', full], ['/api/export?action_items_only=1', brief]]);

for (const locale of ['en', 'zh']) {
  test('Wave 41 Studio controls in ' + locale, async t => {
    const other = { id: 'other', title: 'Other' };
    let board;
    const { nodes, copy } = await studio(locale, scene => {
      board = scene;
      board.canvases.push(other);
      if (locale === 'zh') {
        globalThis.matchMedia = query => Object.assign(new EventTarget(), { matches: query === '(max-width: 839px)' });
      }
    });
    const header = nodes['header-actions'];
    const more = header.querySelector('.header-more');
    if (more) more.open = true;
    const menu = header.querySelector('.export-menu');
    menu.open = true;
    const actions = menu.descendants('export-copy');
    const status = menu.querySelector('.export-copy-status');
    const requests = [];
    const writes = [];
    const studioFetch = globalThis.fetch;
    globalThis.fetch = (path, options) => {
      if (!exportsByPath.has(path)) return studioFetch(path, options);
      requests.push(path);
      return Promise.resolve(new Response(exportsByPath.get(path)));
    };

    await t.test('both exports copy verbatim and briefly confirm inside the open menu', async ctx => {
      ctx.mock.timers.enable({ apis: ['setTimeout'] });
      navigator.clipboard = { writeText: text => writes.push(text) };
      assert.deepEqual(actions.map(action => action.textContent), locale === 'en'
        ? ['Copy Full Board Markdown', 'Copy Meeting Action Brief'] : ['复制完整画板 Markdown', '复制会议行动简报']);
      for (const action of actions) {
        action.click();
        if (more) {
          // The fixture does not bubble events to the compact header's delegated listener.
          const click = new Event('click');
          Object.defineProperty(click, 'target', { value: action });
          more.querySelector('.header-options').dispatchEvent(click);
          assert.equal(more.open, true);
        }
        await tick();
        assert.equal(status.textContent, locale === 'en' ? 'Copied' : '已复制');
        assert.equal(menu.open, true);
        ctx.mock.timers.tick(2000);
        assert.equal(status.textContent, '');
      }
      assert.deepEqual(requests, [...exportsByPath.keys()]);
      assert.deepEqual(writes, [full, brief]);
    });

    await t.test('unavailable and denied clipboard writes leave exact Markdown selected for manual copy', async () => {
      navigator.clipboard = locale === 'en' ? undefined : { writeText: () => Promise.reject(Error('Denied')) };
      document.execCommand = () => false;
      for (const [index, markdown] of [full, brief].entries()) {
        actions[index].click();
        await tick();
        const input = menu.querySelector('textarea');
        assert.ok(input.readOnly);
        assert.equal(input.getAttribute('aria-label'), actions[index].textContent);
        assert.equal(document.activeElement, input);
        assert.equal(input.value.slice(input.selectionStart, input.selectionEnd), markdown);
        assert.equal(status.textContent, copy.copyMarkdownManually);
        assert.equal(menu.querySelectorAll('textarea').length, 1);
      }
      document.execCommand = command => command === 'copy';
      actions[0].click();
      await tick();
      assert.equal(menu.querySelector('textarea'), undefined);
      assert.equal(document.activeElement, actions[0]);
      assert.equal(status.textContent, copy.summaryCopied);
    });

    await t.test('a later copy supersedes a pending export and reports fetch errors in the menu', async () => {
      const pending = Promise.withResolvers();
      globalThis.fetch = path => path === '/api/export' ? pending.promise : Promise.resolve(new Response(brief));
      navigator.clipboard = { writeText: text => writes.push(text) };
      actions[0].click();
      actions[1].click();
      await tick();
      pending.resolve(new Response(full));
      await tick();
      assert.deepEqual(writes, [full, brief, brief]);
      globalThis.fetch = async () => new Response('', { status: 500 });
      actions[0].click();
      await tick();
      assert.equal(status.textContent, copy.exportError);
      assert.deepEqual(writes, [full, brief, brief]);
    });

    await t.test('reader resets on paging, editing and close and follows the current motion preference', async () => {
      globalThis.fetch = studioFetch;
      const { sheet, world } = nodes;
      const top = nodes['reader-back-to-top'];
      let reduced = false;
      globalThis.matchMedia = query => ({ matches: query === '(prefers-reduced-motion: reduce)' && reduced });
      window.getSelection = () => ({ isCollapsed: true });
      world.descendants('card-title').find(node => node.textContent === 'Map').click();
      const layout = () => sheet.querySelector('.card-reader');
      function scroll(node, position) {
        Object.assign(node, { scrollTop: position, clientHeight: 500, scrollHeight: 1800 });
        node.fire('scroll');
      }
      function key(key) {
        sheet.onkeydown({ key, target: sheet, preventDefault() {} });
      }
      assert.ok(sheet.contains(top));
      assert.equal(top.getAttribute('aria-label'), locale === 'en' ? 'Back to top' : '回到顶部');
      assert.ok(top.hidden);
      const first = layout();
      const moves = [];
      first.scrollTo = options => { moves.push(options); scroll(first, options.top); };
      for (reduced of [false, true]) {
        scroll(first, 479);
        assert.ok(top.hidden);
        scroll(first, 480);
        assert.equal(top.hidden, false);
        top.click();
        assert.ok(top.hidden);
      }
      assert.deepEqual(moves, [{ top: 0, behavior: 'smooth' }, { top: 0, behavior: 'auto' }]);

      scroll(first, 700);
      const linkEdit = sheet.querySelector('.card-links').children.find(child => child.tag === 'button');
      linkEdit.click();
      scroll(first, 800);
      assert.ok(top.hidden);
      linkEdit.click();
      assert.equal(top.hidden, false);
      for (const [shortcut, id] of [[']', 'Margin'], ['[', 'Map']]) {
        const previous = layout();
        key(shortcut);
        assert.equal(layout().dataset.cardId, id);
        scroll(previous, 900);
        assert.ok(top.hidden);
        scroll(layout(), 600);
        assert.equal(top.hidden, false);
      }
      key('e');
      assert.ok(sheet.querySelector('textarea'));
      assert.ok(top.hidden);
      sheet.fire('cancel');
      assert.ok(top.hidden);
      const last = layout();
      scroll(last, 480);
      assert.equal(top.hidden, false);
      sheet.close();
      scroll(last, 800);
      assert.ok(top.hidden);
    });

    await t.test('switching boards cancels a pending export or a delayed clipboard fallback', async () => {
      const pending = Promise.withResolvers();
      const loadingBoard = Promise.withResolvers();
      globalThis.fetch = async path => path.startsWith('/api/board') ? loadingBoard.promise :
        locale === 'en' ? pending.promise : new Response(brief);
      const before = writes.length;
      let attempted = false;
      navigator.clipboard = { writeText(text) {
        attempted = true;
        if (locale === 'zh') return pending.promise;
        writes.push(text);
      } };
      actions[locale === 'en' ? 0 : 1].click();
      await tick();
      assert.equal(attempted, locale === 'zh');
      nodes.boards.children.find(node => node.textContent === other.title).click();
      if (locale === 'en') {
        // The old header is still mounted while the destination is loading.
        pending.resolve(new Response(full));
        await tick();
        assert.equal(attempted, false);
      }
      loadingBoard.resolve(Response.json({ ...board, canvas: other }));
      await tick();
      if (locale === 'zh') pending.reject(Error('Denied after navigation'));
      await tick();
      assert.equal(writes.length, before);
      assert.equal(status.textContent, '');
      assert.equal(menu.querySelector('textarea'), undefined);
      assert.equal(nodes['header-actions'].querySelector('.export-copy-status').textContent, '');
    });
  });
}
