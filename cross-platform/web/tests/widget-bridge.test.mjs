import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

test('legacy send/onMessage and convenience methods use the same initialized protocol', () => {
  const outgoing = [];
  const globalMessages = [];
  let receive;
  const parent = { postMessage: message => outgoing.push(message.atlasWidget) };
  const window = {
    parent,
    addEventListener: (kind, listener) => { assert.equal(kind, 'message'); receive = listener; },
    postMessage: message => globalMessages.push(message),
  };
  runInNewContext(readFileSync(new URL('../widget-bridge.js', import.meta.url), 'utf8'), { window, console });
  const bridge = window.LivingAtlasWidget;
  const updates = [];
  const unsubscribe = bridge.onMessage(message => updates.push(message.type));
  bridge.ready();
  assert.equal(outgoing[0].type, 'ready');
  const init = { protocol: 'atlas-widget-v1', type: 'init', hostTheme: { canvasBg: '#F7F3E8' }, params: { mode: 'edit' } };
  receive({ source: {}, data: { atlasHost: init, binding: 'wrong' } });
  assert.equal(bridge.hostTheme, null);
  receive({ source: parent, data: { atlasHost: init, binding: 'binding-v1' } });
  assert.equal(bridge.init().params.mode, 'edit');
  assert.equal(bridge.hostTheme.canvasBg, '#F7F3E8');
  bridge.send({ protocol: bridge.version, type: 'save', content: { rooms: [] } });
  bridge.createMark({ kind: 'risk', text: 'Check', anchor: { room: 'a', x: 10 } });
  bridge.resolveMark('m1', 'Checked');
  bridge.focusTarget({ room: 'a' });
  assert.deepEqual(outgoing.slice(1).map(msg => msg.type), ['save', 'createMark', 'resolveMark', 'focusTarget']);
  assert.ok(outgoing.slice(1).every(msg => msg._atlasBinding === 'binding-v1'));
  assert.equal(outgoing[3].markId, 'm1');
  unsubscribe();
  receive({ source: parent, data: { atlasHost: { protocol: bridge.version, type: 'saved', ok: true } } });
  assert.deepEqual(updates, ['init']);
  assert.deepEqual(globalMessages.map(msg => msg.type), ['init', 'saved']);
});

test('Warm Obsidian is pushed immediately to the mounted widget via contextChanged', async () => {
  const { hostTheme, pushWidgetTheme } = await import('../theme.js');
  const parent = {};
  let receive;
  const window = { parent, addEventListener: (_, listener) => { receive = listener; }, postMessage() {} };
  const frame = { postMessage: (data, target) => {
    assert.equal(target, '*');
    receive({ source: parent, data });
  } };
  runInNewContext(readFileSync(new URL('../widget-bridge.js', import.meta.url), 'utf8'), { window, console });
  const bridge = window.LivingAtlasWidget;
  const initial = { protocol: bridge.version, type: 'init', cardId: 'one', params: { scope: 'review' }, hostTheme: hostTheme('light', true) };
  const updates = [];
  bridge.onMessage(message => updates.push(message));
  pushWidgetTheme(frame, '', hostTheme('dark', false));
  assert.equal(updates.length, 0);
  frame.postMessage({ atlasHost: initial, binding: 'bound' }, '*');
  assert.equal(bridge.hostTheme.appearance, 'light');
  assert.equal(bridge.hostTheme.canvasBg, '#F7F3E8');
  const dark = hostTheme('system', true);
  pushWidgetTheme(frame, 'bound', dark, initial);
  assert.deepEqual(bridge.hostTheme, {
    appearance: 'dark', canvasBg: '#171B1F', surfaceBg: '#20262C', ink: '#ECE6DA',
    accent: '#8BB8D4', brass: '#D4B27D', fontFamily: dark.fontFamily,
  });
  assert.equal(updates[1].type, 'contextChanged');
  assert.equal(updates[1].cardId, 'one');
  assert.equal(bridge.init().params.scope, 'review');
  pushWidgetTheme(frame, 'bound', hostTheme('system', false), initial);
  assert.equal(bridge.hostTheme.appearance, 'light');
  assert.equal(hostTheme('dark', false).appearance, 'dark');
});
