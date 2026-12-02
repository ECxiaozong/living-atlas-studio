import { pushWidgetTheme } from './theme.js';

export function sidebarPlugins(plugins) {
  return plugins.filter(plugin => plugin.enabled !== false && plugin.widget?.sidebar?.supported === true);
}

export function createWorkbenches(mount, unmount, show) {
  const sessions = new Map();
  let active = null;
  const keyFor = (plugin, card) => JSON.stringify([plugin.id, card?.id ?? '']);
  function remove(session) {
    if (active === session) active = null;
    sessions.delete(keyFor(session.plugin, session.card));
    unmount(session);
  }
  function leave() {
    if (!active) return;
    if (active.plugin.widget.sidebar.keepAlive === false) remove(active);
    else { show(active, false); active = null; }
  }
  return {
    get active() { return active; },
    open(plugin, card) {
      const key = keyFor(plugin, card);
      if (active && sessions.get(key) === active) return active;
      leave();
      let session = sessions.get(key);
      if (!session) {
        session = mount(plugin, card);
        sessions.set(key, session);
      }
      active = session;
      show(session, true);
      return session;
    },
    leave,
    cached(pluginId) { return [...sessions.values()].find(session => session.plugin.id === pluginId); },
    close() { if (active) remove(active); },
    clear() { for (const session of sessions.values()) remove(session); },
    reconcile(plugins) {
      const enabled = new Map(sidebarPlugins(plugins).map(plugin => [plugin.id, plugin]));
      for (const session of sessions.values()) {
        const plugin = enabled.get(session.plugin.id);
        if (!plugin || plugin.widget.entry !== session.plugin.widget.entry) remove(session);
        else session.plugin = plugin;
      }
    },
    owns(session) { return sessions.get(keyFor(session.plugin, session.card)) === session; },
    receive(source) { return [...sessions.values()].find(session => session.mount.contentWindow === source); },
    theme(theme) {
      for (const session of sessions.values()) pushWidgetTheme(session.mount.contentWindow, session.binding, theme, session.context);
    },
  };
}
