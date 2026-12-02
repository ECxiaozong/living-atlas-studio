/* Injected at document start. This is a classic script for legacy plugin entry pages. */
(() => {
  'use strict';
  const protocol = 'atlas-widget-v1';
  const hostTypes = new Set(['init', 'contextChanged', 'saved', 'markCreated', 'markResolved', 'focusTarget']);
  const callbacks = new Set();
  let binding = '';
  let context = null;

  function send(payload) {
    if (window.parent === window || !payload || payload.protocol !== protocol) return;
    window.parent.postMessage({ atlasWidget: { ...payload, _atlasBinding: binding } }, '*');
  }
  function onMessage(fn) {
    if (typeof fn !== 'function') throw new TypeError('Expected a message callback');
    callbacks.add(fn);
    return () => callbacks.delete(fn);
  }
  function dispatch(payload, nextBinding) {
    if (!payload || payload.protocol !== protocol || !hostTypes.has(payload.type)) return;
    if (payload.type === 'init' || payload.type === 'contextChanged') {
      context = payload.type === 'init' ? payload : { ...context, ...payload };
      if (typeof nextBinding === 'string') binding = nextBinding;
    }
    for (const callback of [...callbacks]) {
      try { callback(payload); } catch (error) { console.error(error); }
    }
    window.postMessage(payload, '*');
  }
  window.addEventListener('message', event => {
    if (event.source !== window.parent || window.parent === window) return;
    if (event.data?.atlasHost) dispatch(event.data.atlasHost, event.data.binding);
  });
  const emit = (type, fields = {}) => send({ ...fields, protocol, type });
  Object.defineProperty(window, 'LivingAtlasWidget', {
    value: Object.freeze({
      version: protocol, send, onMessage,
      get hostTheme() { return context?.hostTheme ?? null; },
      init(fn) {
        if (typeof fn !== 'function') return context;
        if (context) fn(context);
        return onMessage(message => { if (message.type === 'init' || message.type === 'contextChanged') fn(message); });
      },
      ready: () => emit('ready'),
      save: payload => emit('save', payload),
      createMark: payload => emit('createMark', payload),
      resolveMark: (markId, resolution) => emit('resolveMark', typeof markId === 'object' ? markId : { markId, resolution }),
      focusTarget: match => emit('focusTarget', { match }),
      __dispatchFromHost: dispatch,
    }),
  });
})();
