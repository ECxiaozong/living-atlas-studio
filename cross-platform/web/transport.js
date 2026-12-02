const shell = window.__TAURI__?.core;
export const native = Boolean(shell);
export const android = /Android/i.test(navigator.userAgent);
const mutations = {
  'POST /api/boards/create': 'atlas_create_board_from_template',
  'POST /api/batches/rollback': 'atlas_rollback_batch',
  'POST /api/cards/move': 'atlas_move_card',
  'POST /api/cards/batch-update': 'atlas_batch_update_cards',
  'POST /api/sketches': 'atlas_add_sketch',
  'DELETE /api/sketches': 'atlas_delete_sketch',
  'POST /api/sketches/sticker': 'atlas_add_sticker',
  'DELETE /api/sketches/sticker': 'atlas_delete_sticker',
  'POST /api/cards/content': 'atlas_update_card_content',
  'POST /api/cards/create': 'atlas_create_sticky_note',
  'POST /api/thread': 'atlas_save_pupu_thread',
  'DELETE /api/thread': 'atlas_delete_pupu_thread',
  'POST /api/links': 'connect_cards',
  'DELETE /api/links': 'disconnect_card_link',
};
const nativeResources = location.protocol === 'tauri:' ? 'atlas-files://localhost' : 'https://atlas-files.localhost';

export function nativeCommand(command, args = {}) {
  return shell.invoke(command, args, { headers: { 'X-Atlas-Window': window.__atlasCommandKey } });
}

/** @param {string} path @param {object} [body] @param {string} [method] */
export async function request(path, body, method = body === undefined ? 'GET' : 'POST') {
  const textExport = method === 'GET' && ['/api/export', '/api/cards/obsidian'].includes(path.split('?')[0]);
  const vaultExport = method === 'GET' && path === '/api/export/obsidian';
  if (native && vaultExport) return nativeCommand('export_obsidian_vault');
  if (native) {
    const command = mutations[method + ' ' + path];
    const encoded = JSON.stringify(body ?? null);
    const [route, query = ''] = path.split('?');
    const read = method === 'GET' && {
      '/api/templates': ['atlas_list_templates', {}],
      '/api/batches': ['atlas_list_batches', { limit: Number(new URLSearchParams(query).get('limit') ?? 50) }],
      '/api/cards/obsidian': ['export_card_obsidian', { query }],
      '/api/search': ['search_workspace', { query }],
      '/api/links': ['list_card_links', { query }],
      '/api/doctor': ['board_doctor', { query }],
      '/api/diff': ['atlas_board_diff', { query }],
    }[route];
    const reply = await (command ? nativeCommand(command, { body: encoded })
      : read ? nativeCommand(...read)
      : nativeCommand('atlas_request', { method, path, body: encoded }));
    if (reply.status !== 200) {
      const error = new Error(reply.body);
      error.status = reply.status;
      throw error;
    }
    return textExport ? reply.body : JSON.parse(reply.body);
  }
  const options = method === 'GET' ? {} : {
    method,
    headers: { 'Content-Type': 'application/json', 'X-Living-Atlas': '1' },
    body: JSON.stringify(body),
  };
  const response = await fetch(path, options);
  if (!response.ok) {
    const payload = await response.json().catch(() => ({}));
    const error = new Error(payload.error || response.statusText);
    error.status = response.status;
    throw error;
  }
  if (vaultExport) return response.blob();
  return textExport ? response.text() : response.json();
}

export function resource(path) { return native ? nativeResources + path : path; }
export function boardPath(id) { return id ? '/api/board?canvas=' + encodeURIComponent(id) : '/api/board'; }
export function assetUrl(key) { return resource('/api/assets/' + encodeURIComponent(key)); }
export function widgetUrl(plugin) {
  return resource('/api/plugins/' + encodeURIComponent(plugin.id) + '/files/' + plugin.widget.entry.split('/').map(encodeURIComponent).join('/'));
}

export function download(text, type, basename) {
  const blob = text instanceof Blob ? text : new Blob([text], { type });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = basename;
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}
