import test from 'node:test';
import assert from 'node:assert/strict';
import { appendExchange, askPupu, boardOutline, chatEndpoint, modelMessages } from '../pupu.js';

// Canvas rendering imports the transport, which selects the desktop shell at startup.
globalThis.window = {};
globalThis.location = { protocol: 'http:' };
const { enableCardDrag, tourIndex, tourStops } = await import('../canvas.js');

test('tour follows visual order, prefers valid custom stops, and stops at both ends', () => {
  const region = (id, x, y, parent_region_id) => ({ id, title: id, x, y, parent_region_id });
  const a = region('a', 30, 0);
  const b = region('b', -30, 0);
  const c = region('c', -200, 100);
  const nested = region('nested', 0, -100, 'b');
  const card = { id: 'card', x: 0, y: 0, reader_state: {} };
  const child = { id: 'child', x: 0, y: -30, reader_state: { board_parent: 'card' } };
  const scene = { regions: [c, nested, a, b], cards: [card, child] };
  assert.deepEqual(tourStops(scene), [b, a, c]);
  assert.deepEqual(tourStops({ ...scene, regions: [] }), [card]);
  const tour = { stops: [{ regionID: 'c', title: 'Review' }, 'missing', 'b', 'b', { id: 'card' }] };
  assert.deepEqual(tourStops({ ...scene, tour }), [{ ...c, title: 'Review' }, b, card]);
  assert.deepEqual(tourStops({ ...scene, tour: ['missing'] }), [b, a, c]);
  assert.equal(tourIndex(0, -1, 3), 0);
  assert.equal(tourIndex(1, 1, 3), 2);
  assert.equal(tourIndex(2, 1, 3), 2);
  assert.equal(tourIndex(0, 1, 0), -1);
});

test('drag converts screen motion to world coordinates and cancellation restores the card', () => {
  const events = new Map();
  const handle = { addEventListener: (type, fn) => events.set(type, fn), setPointerCapture() {} };
  const box = { style: {}, classList: { add() {}, remove() {} } };
  const card = { x: 20, y: -15, width: 254, height: 136 };
  const commits = [];
  enableCardDrag(handle, box, card, { get: () => ({ zoom: 0.5 }) }, value => commits.push(value), () => true);
  const pointer = (type, x, y) => events.get(type)({
    type, button: 0, isPrimary: true, pointerId: 7, clientX: x, clientY: y, stopPropagation() {},
  });
  pointer('pointerdown', 80, 40);
  pointer('pointermove', 90, 64);
  assert.equal(box.style.left, '40px');
  pointer('pointercancel', 90, 64);
  assert.equal(box.style.left, '20px');
  assert.deepEqual(commits, []);
  pointer('pointerdown', 80, 40);
  pointer('pointermove', 90, 64);
  pointer('pointerup', 90, 64);
  assert.deepEqual(commits, [{ x: 40, y: 33 }]);
});

test('Pupu sends bounded board titles and statuses, recent turns, and the current question', async () => {
  const scene = {
    canvas: { title: 'Design review' },
    regions: [{ id: 'interaction', title: ' Interaction\n review ' }],
    cards: [{ id: 'a', title: ' Navigation\n flow ', parent_region_id: 'interaction',
      tags: [{ name: '风险' }], markdown: 'Do not send this card body' },
      { id: 'b', title: 'Unsorted note', parent_region_id: 'removed' }],
  };
  const outline = boardOutline(scene);
  assert.equal(outline, 'Design review\n## Interaction review\n- Navigation flow [风险]\n## 未分组 / Ungrouped\n- Unsorted note');
  assert.ok(boardOutline(scene, 30).length <= 30);
  const oversized = { ...scene, cards: Array.from({ length: 100 }, () => ({ title: '长'.repeat(200), parent_region_id: 'interaction' })) };
  assert.ok(boardOutline(oversized).length <= 6000);
  const messages = modelMessages(scene, [{ user: true, text: 'First question' }, { user: false, text: 'Prior answer' }], 'What is still open?');
  assert.ok(messages[0].content.includes(outline));
  assert.ok(!messages[0].content.includes('Do not send this card body'));
  assert.deepEqual(messages.slice(1), [
    { role: 'user', content: 'First question' }, { role: 'assistant', content: 'Prior answer' },
    { role: 'user', content: 'What is still open?' },
  ]);
  const provider = { baseUrl: 'https://model.example/v1/', apiKey: 'local-test-key', model: 'test-model' };
  const reply = await askPupu(provider, messages, async (endpoint, request) => {
    assert.equal(endpoint, 'https://model.example/v1/chat/completions');
    assert.equal(request.headers.Authorization, 'Bearer local-test-key');
    assert.equal(request.redirect, 'error');
    assert.deepEqual(JSON.parse(request.body), { model: 'test-model', messages, stream: false });
    return { ok: true, json: async () => ({ choices: [{ message: { content: 'Review navigation.' } }] }) };
  });
  assert.equal(reply, 'Review navigation.');
  assert.equal(chatEndpoint('http://127.0.0.1:11434/v1/chat/completions'), 'http://127.0.0.1:11434/v1/chat/completions');
  assert.throws(() => chatEndpoint('http://model.example/v1'));
  assert.throws(() => chatEndpoint('https://login:password@model.example/v1'));
  await assert.rejects(askPupu(provider, messages, async () => ({ status: 401 })), /providerKey/);
});

test('Pupu appends Foundation-compatible message and conversation records', () => {
  let nextId = 0;
  const id = () => `00000000-0000-4000-8000-${String(++nextId).padStart(12, '0')}`;
  const first = appendExchange(null, '审阅导航？下一问', '先确认返回路径。', Date.UTC(2001, 0, 1) + 1250, id);
  assert.deepEqual(first.summary, { id: '00000000-0000-4000-8000-000000000003', title: '审阅导航？', updatedAt: 1.25, messageCount: 2 });
  assert.deepEqual(first.conversation.history, [
    { user: { _0: '审阅导航？下一问' } },
    { assistant: { _0: '先确认返回路径。', _1: [], reasoning: '' } },
  ]);
  assert.deepEqual(first.messages[1], {
    id: '00000000-0000-4000-8000-000000000002', createdAt: 1.25, user: false,
    text: '先确认返回路径。', modelTurn: true, sources: [], applied: false, appliedCount: 0,
    localExport: false, preparing: false, steps: [], usage: [],
  });
  first.conversation.outline = { rows: [{ id: 'native', line: 'Native outline', fingerprint: 'x' }] };
  const second = appendExchange(first, '如何处理？', '留下评审批注。', Date.UTC(2001, 0, 1) + 1800, id);
  assert.equal(second.summary.id, first.summary.id);
  assert.equal(second.summary.messageCount, 4);
  assert.deepEqual(second.messages.slice(0, 2), first.messages);
  assert.deepEqual(second.conversation.history.slice(0, 2), first.conversation.history);
  assert.deepEqual(second.conversation.outline, first.conversation.outline);
});

test('native card and conversation mutations use their Tauri commands and exports parse as Markdown', async () => {
  const invocations = [];
  globalThis.window = {
    __atlasCommandKey: 'main-window',
    __TAURI__: { core: { async invoke(command, args, options) {
      invocations.push({ command, args, options });
      return { status: 200, body: args.path?.startsWith('/api/export') ? '# Brief' : '[]' };
    } } },
  };
  try {
    const { request } = await import('../transport.js?tauri-test');
    await request('/api/cards/move', { id: 'card', x: 4, y: 5 });
    await request('/api/cards/create', { title: 'Note' });
    await request('/api/thread', { canvas_id: 'a', thread: {} });
    await request('/api/thread', { canvas_id: 'a', id: 'saved' }, 'DELETE');
    assert.equal(await request('/api/export?action_items_only=1'), '# Brief');
    assert.deepEqual(invocations.map(entry => entry.command), [
      'atlas_move_card', 'atlas_create_sticky_note', 'atlas_save_pupu_thread', 'atlas_delete_pupu_thread', 'atlas_request',
    ]);
    assert.ok(invocations.every(entry => entry.options.headers['X-Atlas-Window'] === 'main-window'));
  } finally { globalThis.window = {}; }
});
