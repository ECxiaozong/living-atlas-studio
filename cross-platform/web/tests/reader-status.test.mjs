import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import { customCardTags, readerStatusAction, renderReaderStatusStrip, submitCardBatch } from '../board-edits.js';
import { words } from '../logic.js';
import { setup } from './editor-dom.mjs';

const cardWith = (layout_revision, ...names) => ({
  id: 'card-a', layout_revision, tags: names.map(name => ({ name })),
});

test('custom tags retain their order and the reader creates a tag row only while tags are present', () => {
  setup();
  const reserved = ['待定', '待确认', '未定稿', '已定稿', '已确认', '风险', '砍项'];
  let card = cardWith(1, ...reserved);
  const strip = renderReaderStatusStrip({ locale: 'en', getCard: () => card, isPending: () => false });
  const pills = () => strip.root.descendants('reader-tag-pill');
  assert.deepEqual(pills(), []);
  assert.deepEqual(strip.root.descendants('reader-custom-tags'), []);
  card = cardWith(2, 'Field notes', ...reserved, '<study>', '核心');
  const expected = [card.tags[0], ...card.tags.slice(-2)];
  assert.deepEqual(customCardTags(card), expected);
  strip.refresh();
  assert.deepEqual(pills().map(pill => pill.textContent), expected.map(tag => tag.name));
  assert.ok(pills().every(pill => pill.tag === 'button' && pill.type === 'button' && !pill.children.length));
  card = cardWith(3, '风险');
  strip.refresh();
  assert.deepEqual(pills(), []);
  assert.deepEqual(strip.root.descendants('reader-custom-tags'), []);
});

test('reader maps every stored lifecycle spelling back to the exact tag to remove', () => {
  for (const [canonical, names] of [
    ['待定', ['待定', '待确认', '未定稿']], ['已定稿', ['已定稿', '已确认']], ['砍项', ['砍项']],
  ]) {
    for (const name of names) {
      const card = cardWith(1, '核心', name, '风险');
      assert.deepEqual(readerStatusAction(card, canonical), { remove_status: name });
      assert.deepEqual(readerStatusAction(card, '风险'), { remove_status: '风险' });
      assert.deepEqual(readerStatusAction(cardWith(1, '核心'), canonical), { status: canonical });
    }
  }
});

for (const [transport, locale, labels] of [
  ['http', 'en', ['Pending', 'Risk', 'Final', 'Cut']],
  ['tauri', 'zh', ['待定', '风险', '已定稿', '砍项']],
]) {
  test(`reader sets and clears statuses with revisions over ${transport}, then recovers in place from a conflict`, async t => {
    setup();
    globalThis.location = { protocol: transport === 'tauri' ? 'tauri:' : 'http:' };
    let card = cardWith(7, '待确认', '核心');
    const replies = [
      [200, { cards: [cardWith(8, '待确认', '核心', '风险')] }],
      [200, { cards: [cardWith(9, '待确认', '核心')] }],
      [409, { error: 'Revision conflict' }],
      [200, { cards: [cardWith(11, '已确认', '核心')] }],
      [200, { cards: [cardWith(12, '核心')] }],
    ];
    const updates = [];
    if (transport === 'http') {
      t.mock.method(globalThis, 'fetch', async (path, options) => {
        if (options.method) {
          assert.equal(path, '/api/cards/batch-update');
          assert.equal(options.method, 'POST');
          assert.equal(options.headers['X-Living-Atlas'], '1');
          updates.push(JSON.parse(options.body).updates);
        } else assert.equal(path, '/api/board?canvas=board');
        const [status, body] = replies.shift();
        return { ok: status === 200, status, json: async () => body };
      });
    } else {
      window.__atlasCommandKey = 'reader-window';
      window.__TAURI__ = { core: { invoke: async (command, args, options) => {
        assert.equal(options.headers['X-Atlas-Window'], 'reader-window');
        if (command === 'atlas_request') {
          assert.equal(args.method, 'GET');
          assert.equal(args.path, '/api/board?canvas=board');
        } else {
          assert.equal(command, 'atlas_batch_update_cards');
          updates.push(JSON.parse(args.body).updates);
        }
        const [status, body] = replies.shift();
        return { status, body: JSON.stringify(body) };
      } } };
    }
    const { request, boardPath } = await import(`../transport.js?reader-${transport}`);
    const { root } = renderReaderStatusStrip({
      locale, getCard: () => card, isPending: () => false,
      save: async (current, action) => { [card] = (await submitCardBatch(request, [current], action)).cards; },
      reload: async () => { [card] = (await request(boardPath('board'))).cards; },
    });
    document.body.append(root);
    assert.equal(root.className, 'reader-status-strip');
    assert.equal(root.getAttribute('aria-label'), words[locale].status);
    const chips = root.descendants('status-chip');
    assert.deepEqual(chips.map(chip => chip.textContent), labels);
    assert.ok(chips.every(chip => chip.type === 'button' && chip.children[0].getAttribute('aria-hidden') === 'true'));
    const pressed = () => chips.map(chip => chip.getAttribute('aria-pressed') === 'true');
    assert.deepEqual(pressed(), [true, false, false, false]);
    const [, risk, final, cut] = chips;
    risk.fire('click');
    risk.fire('click');
    assert.ok(chips.every(chip => chip.getAttribute('aria-disabled') === 'true'));
    await settle();
    assert.deepEqual(pressed(), [true, true, false, false]);
    risk.fire('click');
    await settle();
    assert.deepEqual(pressed(), [true, false, false, false]);

    t.mock.timers.enable({ apis: ['setTimeout'] });
    cut.focus();
    cut.fire('click');
    await settle();
    const message = root.descendants('reader-status-message')[0];
    assert.equal(message.getAttribute('role'), 'status');
    assert.equal(message.textContent, words[locale].readerStatusConflict);
    assert.deepEqual(pressed(), [false, false, true, false]);
    assert.equal(document.activeElement, cut);
    assert.equal(root.descendants('status-chip')[3], cut);
    assert.ok(chips.every(chip => chip.getAttribute('aria-disabled') === 'false'));
    t.mock.timers.tick(4200);
    assert.equal(message.textContent, '');
    final.fire('click');
    await settle();
    assert.deepEqual(pressed(), [false, false, false, false]);
    assert.deepEqual(updates, [
      [{ id: card.id, layout_revision: 7, status: '风险' }],
      [{ id: card.id, layout_revision: 8, remove_status: '风险' }],
      [{ id: card.id, layout_revision: 9, status: '砍项' }],
      [{ id: card.id, layout_revision: 11, remove_status: '已确认' }],
    ]);
    assert.equal(replies.length, 0);
  });
}
