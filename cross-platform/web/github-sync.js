// Git objects are read by immutable SHA. Only the final fast-forward ref update publishes a snapshot.
const API = 'https://api.github.com';
const CONFIG = 'github-sync-config.v1';
const uuid = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;
const digest = /^[a-f0-9]{64}$/;
const maxAsset = 45 * 1024 * 1024;
const manifestFile = 'sync-manifest.json';
const boardFile = /^boards\/[^/\\]+\.md$/;

export function normalizeRepository(raw) {
  const name = String(raw ?? '').trim().replace(/^https:\/\/github\.com\//i, '')
    .replace(/^git@github\.com:/i, '').replace(/\/$/, '').replace(/\.git$/i, '');
  if (!/^[\w-]+\/[\w.-]+$/.test(name) || /\/(?:\.|\.\.)$/.test(name)) throw new Error('invalidRepository');
  return name;
}

function readJSON(storage, key) {
  try { return JSON.parse(storage.getItem(key)); } catch { return null; }
}
function configFields(value = {}) {
  return { repository: String(value.repository ?? '').trim(), branch: String(value.branch ?? '').trim() || 'main',
    exportMarkdownBoards: value.exportMarkdownBoards !== false };
}
export function readConfig(storage) { return configFields(readJSON(storage, CONFIG) ?? {}); }
export function saveConfig(storage, config) { storage.setItem(CONFIG, JSON.stringify(configFields(config))); }
function cursorKey(id) { return 'github-sync-cursor.' + id; }

function encodeText(value) {
  const bytes = new TextEncoder().encode(value);
  let text = '';
  for (let i = 0; i < bytes.length; i += 8192) text += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return btoa(text);
}
function decodeText(base64) {
  return new TextDecoder().decode(Uint8Array.from(atob(base64), c => c.charCodeAt(0)));
}
function validateManifest(m, id) {
  const d = m?.database;
  if (!uuid.test(id) || m?.workspace_id !== id || m.format_version !== '1.0' || m.schema_version !== 1 ||
      d?.path !== 'workspace.sqlite.gz' || !digest.test(d.sha256) || !digest.test(d.gzip_sha256) ||
      ![d.bytes, d.gzip_bytes].every(n => Number.isSafeInteger(n) && n > 0 && n <= 2 ** 31) ||
      ![m.title, m.device_name, m.producer_app_version].every(v => typeof v === 'string') ||
      !m.synced_at?.endsWith('Z') || !Number.isFinite(Date.parse(m.synced_at)) ||
      !Array.isArray(m.assets) || (m.boards != null && !Array.isArray(m.boards)) ||
      (m.boards ?? []).some(b => !b || typeof b !== 'object' || Array.isArray(b) ||
        (b.file != null && (typeof b.file !== 'string' || !boardFile.test(b.file))) ||
        [b.title, b.id].some(value => value != null && typeof value !== 'string')) ||
      m.assets.some(a => !digest.test(a?.sha256) || a.path !== 'assets/' + a.sha256.slice(0, 2) + '/' + a.sha256 ||
        !Number.isSafeInteger(a.bytes) || a.bytes < 0)) throw new Error('invalidManifest');
  return { ...m, boards: m.boards ?? [] };
}

function filenameTitle(file) {
  return file?.slice('boards/'.length, -3).replace(/^\d+-/, '') || '';
}

// Prefer stable IDs. A filename or title can identify older snapshots without IDs.
export function conflictDiffSummary(localBoards, remote, entries, prefix) {
  const local = localBoards ?? [];
  const inventory = remote?.boards ?? [];
  const boardName = board => board.title || filenameTitle(board.file);
  const nameKey = name => (name ?? '').normalize('NFC').toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '');
  let remoteBoards = inventory;
  if (remote && !inventory.some(board => board.file || board.title)) {
    const files = [];
    for (const path of entries.keys()) {
      const file = path.slice(prefix.length);
      if (path.startsWith(prefix) && boardFile.test(file)) files.push({ file });
    }
    // Only pair a filename with an unidentified row when the association is unambiguous.
    // Tree order has no relationship to manifest order.
    if (inventory.length === 1 && files.length === 1) remoteBoards = [{ ...inventory[0], ...files[0] }];
    else if (!inventory.some(board => board.id) && files.length >= inventory.length) remoteBoards = files;
  }
  const used = new Set();
  const shared = new Set();
  // Resolve all exact IDs first so a fallback match cannot consume an identified board.
  const byId = new Map(remoteBoards.filter(board => board.id).map(board => [board.id, board]));
  for (const board of local) {
    const other = byId.get(board.id);
    if (other && !used.has(other)) { shared.add(board); used.add(other); }
  }
  for (const board of local) {
    if (shared.has(board)) continue;
    const name = nameKey(boardName(board));
    const other = remoteBoards.find(row => !used.has(row) && (!board.id || !row.id) && (
      (board.file && board.file === row.file) || (name && name === nameKey(boardName(row)))
    ));
    if (other) { shared.add(board); used.add(other); }
  }
  const count = remote?.board_count;
  const remoteBoardCount = !remote ? 0 : Number.isSafeInteger(count) && count >= remoteBoards.length
    ? count : remoteBoards.length || null;
  const comparable = remoteBoardCount === remoteBoards.length &&
    remoteBoards.every(board => board.id || board.title || board.file);
  return {
    localOnlyBoards: comparable ? local.filter(board => !shared.has(board)).map(boardName).filter(Boolean) : [],
    remoteOnlyBoards: remoteBoards.filter(board => !used.has(board)).map(boardName).filter(Boolean),
    sharedBoardCount: comparable ? shared.size : null,
    localBoardCount: local.length, remoteBoardCount,
  };
}

async function invokeNative(command, args) {
  const { nativeCommand } = await import('./transport.js');
  return nativeCommand(command, args);
}

export function createGitHubSync({ fetchImpl = globalThis.fetch, nativeInvoke = invokeNative, storage = globalThis.localStorage } = {}) {
  async function api(path, token, method = 'GET', data) {
    const response = await fetchImpl(API + path, { method, redirect: 'error', credentials: 'omit',
      headers: { Accept: 'application/vnd.github+json', Authorization: 'Bearer ' + token.trim(),
        'X-GitHub-Api-Version': '2022-11-28', ...(data === undefined ? {} : { 'Content-Type': 'application/json' }) },
      ...(data === undefined ? {} : { body: JSON.stringify(data) }) });
    if (!response.ok) throw Object.assign(new Error('githubHttp'), { status: response.status });
    return response.json();
  }
  function client(config, token) {
    const repository = normalizeRepository(config.repository);
    const branch = config.branch?.trim() || 'main';
    const parts = branch.split('/');
    if (parts.some(p => !p || p.startsWith('.') || p.endsWith('.lock')) || /[\s~^:?*\[\\]/.test(branch) ||
        branch.includes('..') || branch.includes('@{') || branch.endsWith('.')) throw new Error('invalidBranch');
    const call = (path, method, body) => api('/repos/' + repository + path, token, method, body);
    return { call, branch, ref: 'heads/' + parts.map(encodeURIComponent).join('/'), repository };
  }
  async function emptyRepository(c, err) {
    if (err.status === 409) return true;
    if (err.status !== 404) return false;
    // Distinguish an unborn HEAD from a typo in a populated repository's branch.
    const branches = await c.call('/branches?per_page=1');
    return Array.isArray(branches) && branches.length === 0;
  }
  async function verifyConnection(config, token) {
    const c = client(config, token);
    const repo = await c.call('');
    try { await c.call('/git/ref/' + c.ref); } catch (err) { if (!await emptyRepository(c, err)) throw err; }
    return repo;
  }
  function createPrivateRepository(name, token) {
    if (!/^[\w.-]+$/.test(name) || /^\.{1,2}$/.test(name)) throw new Error('invalidRepository');
    return api('/user/repos', token, 'POST', { name, private: true, auto_init: true });
  }
  async function head(c, bootstrap = false) {
    let ref;
    try { ref = await c.call('/git/ref/' + c.ref); }
    catch (err) {
      if (!await emptyRepository(c, err)) throw err;
      if (!bootstrap) return { entries: new Map(), commitSHA: null };
      const repo = await c.call('');
      const first = await c.call('/contents/README.md', 'PUT', {
        message: 'Initialize Living Atlas repository', content: encodeText('# Living Atlas\n') });
      if (repo.default_branch !== c.branch) {
        await c.call('/git/refs', 'POST', { ref: 'refs/heads/' + c.branch, sha: first.commit.sha });
      }
      ref = await c.call('/git/ref/' + c.ref);
    }
    const commitSHA = ref.object.sha;
    const commit = await c.call('/git/commits/' + commitSHA);
    const tree = await c.call('/git/trees/' + commit.tree.sha + '?recursive=1');
    if (tree.truncated) throw new Error('incompleteTree');
    return { commitSHA, treeSHA: commit.tree.sha, entries: new Map(tree.tree.filter(e => e.type === 'blob' && e.mode !== '120000').map(e => [e.path, e])) };
  }
  async function blob(c, entry) {
    if (!entry) throw new Error('missingBlob');
    const data = await c.call('/git/blobs/' + entry.sha);
    if (data.encoding !== 'base64' || typeof data.content !== 'string') throw new Error('invalidBlob');
    return data.content.replace(/\s/g, '');
  }
  async function manifest(c, h, id) {
    if (!uuid.test(id)) throw new Error('invalidManifest');
    const entry = h.entries.get('workspaces/' + id + '/' + manifestFile);
    return entry ? validateManifest(JSON.parse(decodeText(await blob(c, entry))), id) : null;
  }
  async function listRemoteWorkspaces(config, token) {
    const c = client(config, token);
    const h = await head(c);
    const result = [];
    for (const path of h.entries.keys()) {
      const [folder, id, file, ...rest] = path.split('/');
      if (folder === 'workspaces' && uuid.test(id) && file === manifestFile && !rest.length) result.push(await manifest(c, h, id));
    }
    return result.sort((a,b) => a.title.localeCompare(b.title));
  }
  function remember(c, id, localHash, remoteHash, commitSHA, markdown) {
    storage.setItem(cursorKey(id), JSON.stringify({ repository: c.repository.toLowerCase(), branch: c.branch,
      localHash, remoteHash, commitSHA, markdown }));
  }
  async function pull(c, h, remote, mode, assignNewID, expected, onProgress) {
    if (!remote) throw new Error('remoteMissing');
    const stageId = await nativeInvoke('atlas_github_pull_begin');
    try {
      const id = remote.workspace_id;
      const prefix = 'workspaces/' + id + '/';
      for (const file of [remote.database, ...remote.assets]) {
        if (mode === 'replace_active' && file !== remote.database &&
            await nativeInvoke('atlas_github_has_asset', { workspaceId: id, path: file.path, bytes: file.bytes })) continue;
        onProgress?.('downloading', file.path);
        const base64 = await blob(c, h.entries.get(prefix + file.path));
        // Each slice is independently decodable and under the 512 KiB IPC budget.
        const stride = 512 * 1024;
        for (let i = 0; i < base64.length || i === 0; i += stride) {
          await nativeInvoke('atlas_github_pull_write', { stageId, relPath: file.path, chunkBase64: base64.slice(i, i + stride), append: i !== 0 });
        }
      }
      const result = JSON.parse(await nativeInvoke('atlas_github_pull_apply', { stageId, manifestJson: JSON.stringify(remote),
        mode, assignNewId: assignNewID, expectedLocalSha256: expected ?? null }));
      if (!assignNewID) remember(c, id, result.local_sha256, remote.database.sha256, h.commitSHA, undefined);
      return { status: 'pulled', ...result };
    } finally { await nativeInvoke('atlas_github_stage_cleanup', { stageId }); }
  }
  async function pullRemoteWorkspace(workspaceID, config, token, assignNewID = false, onProgress) {
    const c = client(config, token);
    const h = await head(c);
    return pull(c, h, await manifest(c, h, workspaceID), 'new_workspace', assignNewID, null, onProgress);
  }
  async function syncActiveWorkspace(config, token, mode = 'smart', onProgress) {
    if (!['smart', 'forcePush', 'forcePull'].includes(mode)) throw new Error('invalidMode');
    const c = client(config, token);
    const markdown = config.exportMarkdownBoards !== false;
    const local = JSON.parse(await nativeInvoke('atlas_github_prepare_push', { exportMarkdown: mode !== 'forcePull' && markdown }));
    try {
      const id = local.workspace_id;
      const prefix = 'workspaces/' + id + '/';
      const h = await head(c, mode !== 'forcePull');
      const remote = await manifest(c, h, id);
      const conflict = (head, manifest) => ({
        status: 'conflict', remote: manifest, commitSHA: head.commitSHA,
        diffSummary: conflictDiffSummary(local.board_inventory ?? local.boards, manifest, head.entries, prefix),
      });
      const saved = readJSON(storage, cursorKey(id));
      const cursor = saved?.repository === c.repository.toLowerCase() && saved.branch === c.branch ? saved : null;
      if (mode === 'forcePull') return await pull(c,h,remote,'replace_active',false,local.db_sha256,onProgress);
      if (mode === 'smart') {
        const same = remote?.database.sha256 === local.db_sha256;
        const localChanged = cursor?.localHash !== local.db_sha256;
        const remoteChanged = cursor?.remoteHash !== remote?.database.sha256;
        if (!same && (remote || cursor) && localChanged && remoteChanged) return conflict(h, remote);
        if (!same && cursor && remoteChanged) {
          if (!remote) return conflict(h, remote);
          return await pull(c,h,remote,'replace_active',false,local.db_sha256,onProgress);
        }
        const exportsMatch = local.boards.length === remote?.boards.length && local.boards.every((b,i) => b.file === remote.boards[i].file);
        if (remote && (same || !localChanged && !remoteChanged) && exportsMatch) {
          remember(c,id,local.db_sha256,remote.database.sha256,h.commitSHA,markdown);
          return { status:'unchanged',commitSHA:h.commitSHA };
        }
      }
      const tree = [];
      async function upload(path, content) {
        const { sha } = await c.call('/git/blobs','POST',{ content,encoding:'base64' });
        tree.push({ path,mode:'100644',type:'blob',sha });
      }
      const write = async (kind,path) => {
        onProgress?.('uploading',path);
        await upload(prefix + path, await nativeInvoke('atlas_github_read_staged',{ stageId:local.stage_id,kind,path }));
      };
      for (const asset of local.assets) {
        if (h.entries.has(prefix + asset.path)) continue;
        if (asset.bytes > maxAsset) throw new Error('largeAsset');
        await write('asset',asset.path);
      }
      await write('stage','workspace.sqlite.gz');
      const keep = new Set();
      for (const board of local.boards) {
        keep.add(prefix + board.file);
        await write('stage',board.file);
      }
      for (const path of h.entries.keys()) {
        if (path.startsWith(prefix + 'boards/') && path.endsWith('.md') && !keep.has(path))
          tree.push({path,mode:'100644',type:'blob',sha:null});
      }
      const next = { format_version:'1.0',schema_version:1,workspace_id:id,title:local.title,device_name:'Android',
        synced_at:new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),producer_app_version:'0.30.0',
        database:{path:'workspace.sqlite.gz',sha256:local.db_sha256,gzip_sha256:local.gzip_sha256,bytes:local.db_bytes,gzip_bytes:local.gzip_bytes},
        assets:local.assets,boards:local.boards, ...(!local.boards.length && { board_count:local.board_inventory?.length }) };
      await upload(prefix + manifestFile,encodeText(JSON.stringify(next,null,2)));
      if (!h.entries.has('README.md')) await upload('README.md',encodeText('# Living Atlas\n'));
      const created = await c.call('/git/trees','POST',{ base_tree:h.treeSHA,tree });
      const commit = await c.call('/git/commits','POST',{ message:'Sync Living Atlas workspace', tree:created.sha,parents:[h.commitSHA] });
      try { await c.call('/git/refs/' + c.ref,'PATCH',{ sha:commit.sha,force:false }); }
      catch (err) {
        if (![409,422].includes(err.status)) throw err;
        const latest = await head(c);
        if (latest.commitSHA === h.commitSHA) throw err;
        return conflict(latest, await manifest(c, latest, id));
      }
      remember(c,id,local.db_sha256,local.db_sha256,commit.sha,markdown);
      return {status:'pushed',commitSHA:commit.sha};
    } finally { await nativeInvoke('atlas_github_stage_cleanup',{ stageId:local.stage_id }); }
  }
  return { verifyConnection,createPrivateRepository,listRemoteWorkspaces,syncActiveWorkspace,pullRemoteWorkspace };
}

export const { verifyConnection, createPrivateRepository, listRemoteWorkspaces,
  syncActiveWorkspace, pullRemoteWorkspace } = createGitHubSync();
