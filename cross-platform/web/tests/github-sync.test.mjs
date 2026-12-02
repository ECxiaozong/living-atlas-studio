import test from 'node:test';
import assert from 'node:assert/strict';
import { createGitHubSync, normalizeRepository, readConfig, saveConfig } from '../github-sync.js';

const id = '00000000-0000-4000-8000-000000000001';
const prefix = 'workspaces/' + id + '/';
const config = { repository:'sample/notes',branch:'main',exportMarkdownBoards:true };
const assetHash = 'ab'.repeat(32);
const assetPath = 'assets/ab/' + assetHash;
const credential = 'test-only';

function fixture() {
  const records = new Map();
  const storage = { getItem:key => records.get(key), setItem:(key,value) => records.set(key,value) };
  const requests = [], calls = [], commits = new Map(), trees = new Map(), blobs = new Map(), files = new Map();
  let head = null, seq = 0, hasAsset = false, racing = false;
  const next = () => String(++seq).padStart(40,'0');
  const saveBlob = value => { const sha = next(); blobs.set(sha,value); return sha; };
  const response = (data,status=200) => ({ ok:status >= 200 && status < 300,status,json:async () => data });
  function publish(entries) {
    const tree = next(); trees.set(tree,entries);
    head = next(); commits.set(head,{tree:{sha:tree}}); return head;
  }
  function entries() { return trees.get(commits.get(head).tree.sha); }
  function remote() { return JSON.parse(atob(blobs.get(entries().get(prefix+'sync-manifest.json')))); }
  function changeRemote(update) {
    const m = remote(); update(m);
    const entriesCopy = new Map(entries());
    entriesCopy.set(prefix+'sync-manifest.json',saveBlob(btoa(JSON.stringify(m))));
    publish(entriesCopy);
  }
  async function fetchImpl(url,options) {
    assert.equal(new URL(url).origin,'https://api.github.com');
    assert.equal(options.headers.Authorization,'Bearer ' + credential);
    assert.equal(options.headers['X-GitHub-Api-Version'],'2022-11-28');
    const route = new URL(url).pathname.replace(/^\/repos\/sample\/notes/,'');
    const method = options.method;
    const data = options.body && JSON.parse(options.body);
    requests.push({route,method,data});
    if (route === '/user/repos') return response({full_name:'sample/notes',default_branch:'main'});
    if (route === '') return response({default_branch:'main'});
    if (route === '/git/ref/heads/main') return head ? response({object:{sha:head}}) : response({},409);
    if (route === '/contents/README.md') {
      assert.equal(head,null);
      return response({commit:{sha:publish(new Map([['README.md',saveBlob(data.content)]]))}});
    }
    if (route === '/git/blobs') return response({sha:saveBlob(data.content)});
    if (route.startsWith('/git/blobs/')) return response({encoding:'base64',content:blobs.get(route.split('/').at(-1))});
    if (route === '/git/trees') {
      const tree = new Map(trees.get(data.base_tree));
      for (const row of data.tree) {
        if (row.sha === null) assert.ok(tree.delete(row.path));
        else tree.set(row.path,row.sha);
      }
      const sha=next(); trees.set(sha,tree); return response({sha});
    }
    if (route.startsWith('/git/trees/')) {
      const tree=trees.get(route.split('/').at(-1));
      return response({tree:[...tree].map(([path,sha]) => ({path,sha,type:'blob',mode:'100644'}))});
    }
    if (route === '/git/commits') {
      assert.deepEqual(data.parents,[head]);
      const sha=next(); commits.set(sha,{tree:{sha:data.tree}}); return response({sha});
    }
    if (route.startsWith('/git/commits/')) return response(commits.get(route.split('/').at(-1)));
    if (route === '/git/refs/heads/main') {
      assert.equal(data.force,false);
      if (racing) {
        changeRemote(m => { m.database.sha256 = '7'.repeat(64); });
        return response({},422);
      }
      head=data.sha; return response({});
    }
    assert.fail(route);
  }
  const local = { stage_id:'push-stage',workspace_id:id,title:'Sample',db_sha256:'1'.repeat(64),db_bytes:100,
    gzip_sha256:'2'.repeat(64),gzip_bytes:786435,assets:[{path:assetPath,sha256:assetHash,bytes:5,media_type:'text/plain'}],
    boards:[{id:'canvas',title:'Board',file:'boards/01-board.md'}] };
  async function nativeInvoke(command,args = {}) {
    calls.push({command,args});
    switch (command) {
      case 'atlas_github_prepare_push': return JSON.stringify({...local,boards:args.exportMarkdown ? local.boards : []});
      case 'atlas_github_read_staged': return args.path === 'workspace.sqlite.gz' ? 'YWJj'.repeat(261145) : btoa('asset');
      case 'atlas_github_stage_cleanup': return true;
      case 'atlas_github_pull_begin': files.clear(); return 'pull-stage';
      case 'atlas_github_has_asset': return hasAsset;
      case 'atlas_github_pull_write': {
        const chunk = Buffer.from(args.chunkBase64,'base64');
        assert.ok(args.chunkBase64.length <= 512 * 1024);
        if (args.append) assert.ok(files.has(args.relPath));
        files.set(args.relPath, Buffer.concat([...(args.append ? [files.get(args.relPath)] : []),chunk]));
        return true;
      }
      case 'atlas_github_pull_apply':
        assert.ok(files.has('workspace.sqlite.gz'));
        local.db_sha256='a'.repeat(64);
        return JSON.stringify({workspace_id:id,title:local.title,local_sha256:local.db_sha256});
      default: assert.fail(command);
    }
  }
  const client=createGitHubSync({ fetchImpl,nativeInvoke,storage });
  return { client,records,storage,local,requests,calls,files,entries,remote,changeRemote,
    setHasAsset:() => { hasAsset=true; },
    raceAtPublish:() => { racing=true; },
    sync:(mode='smart',cfg=config) => client.syncActiveWorkspace(cfg,credential,mode) };
}

test('repository forms normalize and credentials stay out of the stored config', () => {
  for (const raw of ['sample/notes','https://github.com/sample/notes.git','git@github.com:sample/notes.git']) {
    assert.equal(normalizeRepository(raw),'sample/notes');
  }
  for (const raw of ['../notes','https://not-github.com/sample/notes','sample/..','sample/a/b']) assert.throws(() => normalizeRepository(raw));
  const f=fixture();
  saveConfig(f.storage,{...config,token:credential});
  assert.deepEqual(readConfig(f.storage),config);
  assert.ok(![...f.records.values()].join().includes(credential));
});

test('empty repository bootstrap, private creation, single ref update, asset deduplication and stale board pruning', async () => {
  const f=fixture();
  await f.client.createPrivateRepository('notes',credential);
  assert.deepEqual(f.requests[0].data,{name:'notes',private:true,auto_init:true});
  await f.client.verifyConnection(config,credential);
  assert.equal((await f.sync()).status,'pushed');
  assert.equal(f.requests.filter(r => r.route === '/contents/README.md').length,1);
  const manifest=f.remote();
  assert.deepEqual(Object.keys(manifest).sort(),['assets','boards','database','device_name','format_version','producer_app_version','schema_version','synced_at','title','workspace_id'].sort());
  assert.equal(manifest.device_name,'Android');
  assert.ok(f.entries().has(prefix + 'boards/01-board.md'));
  assert.equal((await f.sync()).status,'unchanged');
  f.local.db_sha256='3'.repeat(64);
  assert.equal((await f.sync('smart',{...config,exportMarkdownBoards:false})).status,'pushed');
  assert.equal(f.calls.filter(c => c.args.kind === 'asset').length,1);
  assert.equal(f.requests.filter(r => r.method === 'PATCH').length,2);
  assert.ok(!f.entries().has(prefix + 'boards/01-board.md'));
  assert.ok(f.entries().has('README.md'));
  assert.ok(f.entries().has(prefix + assetPath));
  assert.ok(![...f.records.values()].join().includes(credential));
});

test('a three-way conflict leaves both versions intact until explicit resolution', async () => {
  const f=fixture();
  await f.sync();
  f.changeRemote(m => {m.database.sha256='4'.repeat(64);});
  f.local.db_sha256='5'.repeat(64);
  const result=await f.sync();
  assert.equal(result.status,'conflict');
  assert.equal(result.remote.database.sha256,'4'.repeat(64));
  assert.ok(result.commitSHA);
  assert.equal(f.requests.filter(r => r.method === 'PATCH').length,1);
  assert.ok(!f.calls.some(c => c.command === 'atlas_github_pull_begin'));
  assert.equal((await f.sync('forcePush')).status,'pushed');
  assert.equal(f.remote().database.sha256,'5'.repeat(64));
});

test('remote-only change pulls pinned blobs in chunks, reuses a local asset and establishes a new cursor', async () => {
  const f=fixture();
  await f.sync();
  f.changeRemote(m => {m.database.sha256='6'.repeat(64);});
  f.setHasAsset();
  assert.equal((await f.sync()).status,'pulled');
  assert.ok(f.files.get('workspace.sqlite.gz').length > 512*1024);
  assert.ok(!f.files.has(assetPath));
  const apply=f.calls.find(c => c.command === 'atlas_github_pull_apply');
  assert.equal(apply.args.mode,'replace_active');
  assert.equal(apply.args.expectedLocalSha256,'1'.repeat(64));
  assert.equal((await f.sync()).status,'unchanged');
});

test('remote list and pull as copy download assets independently of the active workspace', async () => {
  const f=fixture();
  assert.deepEqual(await f.client.listRemoteWorkspaces(config,credential),[]);
  await f.sync();
  assert.deepEqual(await f.client.listRemoteWorkspaces(config,credential),[f.remote()]);
  f.setHasAsset();
  const result=await f.client.pullRemoteWorkspace(id,config,credential,true);
  assert.equal(result.status,'pulled');
  assert.equal(f.files.get(assetPath).toString(),'asset');
  const apply=f.calls.find(c => c.command === 'atlas_github_pull_apply');
  assert.equal(apply.args.mode,'new_workspace');
  assert.equal(apply.args.assignNewId,true);
  assert.equal(f.calls.at(-1).command,'atlas_github_stage_cleanup');
});

test('oversized new assets leave the branch untouched and release the native stage', async () => {
  const f=fixture();
  f.local.assets[0].bytes=45*1024*1024+1;
  await assert.rejects(f.sync(),/largeAsset/);
  assert.ok(!f.requests.some(r => r.method === 'PATCH'));
  assert.equal(f.calls.at(-1).command,'atlas_github_stage_cleanup');
});


test('a branch advance during publication preserves the concurrent commit and the previous cursor', async () => {
  const f = fixture();
  await f.sync();
  const cursor = f.storage.getItem('github-sync-cursor.' + id);
  f.local.db_sha256 = '9'.repeat(64);
  f.raceAtPublish();
  const result = await f.sync();
  assert.equal(result.status, 'conflict');
  assert.equal(result.remote.database.sha256, '7'.repeat(64));
  assert.equal(f.remote().database.sha256, result.remote.database.sha256);
  assert.equal(f.storage.getItem('github-sync-cursor.' + id), cursor);
});
