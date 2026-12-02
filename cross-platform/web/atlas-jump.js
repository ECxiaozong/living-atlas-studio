// A Markdown code span closes only on a backtick run of the same length.
export function codeSpanEnd(text, afterOpening, ticks) {
  const runs = /`+/g;
  runs.lastIndex = afterOpening;
  let match;
  while ((match = runs.exec(text))) {
    if (match[0] === ticks) return runs.lastIndex;
  }
}

// Keep Markdown rendering and tour extraction on the same inline token stream.
export function* inlineTokens(text) {
  const tokens = /(?<ticks>`+)|\[\[(?<wiki>[^\[\]\n]+)\]\]|(?<image>!?)\[(?<label>[^\[\]\n]*)\]\((?<url>[^)\n]+)\)|\*\*(?<strong>[^*]+)\*\*|\*(?<em>[^*]+)\*|~~(?<s>[^~]+)~~|(?<br> {2,}\n)/g;
  let offset = 0, match;
  while ((match = tokens.exec(text))) {
    if (match.index > offset) yield { kind: 'text', value: text.slice(offset, match.index) };
    const { ticks, wiki, image, label, url, strong, em, s, br } = match.groups;
    if (ticks) {
      const end = codeSpanEnd(text, tokens.lastIndex, ticks);
      if (end !== undefined) {
        yield { kind: 'code', value: text.slice(tokens.lastIndex, end - ticks.length) };
        tokens.lastIndex = end;
      } else yield { kind: 'text', value: ticks };
    } else if (wiki !== undefined || (!image && url?.startsWith('#atlas:'))) {
      const divider = wiki?.indexOf('|') ?? -1;
      const target = (wiki === undefined ? url.slice(7) : divider < 0 ? wiki : wiki.slice(0, divider)).trim();
      const alias = wiki === undefined ? label : divider < 0 ? target : wiki.slice(divider + 1);
      if (target) yield { kind: 'jump', target, value: alias.trim() || target };
      else yield { kind: 'text', value: match[0] };
    } else if (url) yield { kind: image ? 'image' : 'link', target: url, value: label };
    else if (br) yield { kind: 'br' };
    else yield { kind: strong ? 'strong' : em ? 'em' : 's', value: strong ?? em ?? s };
    offset = tokens.lastIndex;
  }
  if (offset < text.length) yield { kind: 'text', value: text.slice(offset) };
}

export function* inlineJumps(text) {
  for (const token of inlineTokens(text)) {
    if (token.kind === 'jump') yield { target: token.target, label: token.value };
    else if (['strong', 'em', 's'].includes(token.kind)) yield* inlineJumps(token.value);
  }
}

function* markdownJumps(source) {
  let fence;
  const paragraph = [];
  for (const raw of (source || '').split(/\r?\n/)) {
    const line = raw.replace(/^(?:\s*> ?)+/, '');
    const marker = line.match(/^ {0,3}(`{3,}|~{3,})(.*)$/);
    if (fence) {
      if (marker?.[1].startsWith(fence) && !marker[2].trim()) fence = null;
    } else if (marker || !line.trim()) {
      yield* inlineJumps(paragraph.join('\n'));
      paragraph.length = 0;
      fence = marker?.[1];
    } else paragraph.push(line.replaceAll('\\|', '|'));
  }
  yield* inlineJumps(paragraph.join('\n'));
}

const normalized = text => (text || '').trim().replace(/\s+/g, ' ').toLowerCase();

// Full-width punctuation stays readable without starting a link, path, alias or heading.
export function wikiLinkTitle(title) {
  return (title || '').replace(/\s+/gu, ' ').trim()
    .replace(/[[\]|#^/\\]/gu, char => String.fromCharCode(char.charCodeAt(0) + 0xfee0));
}

export function resolveJump(scene, query) {
  const id = query.trim();
  if (!id || !scene) return;
  const { regions, cards } = scene;
  const key = normalized(id);
  const exact = regions.find(r => r.id === id) || cards.find(c => c.id === id || c.placement_id === id)
    || regions.find(r => normalized(r.title) === key) || cards.find(c => normalized(c.title) === key);
  if (exact) return exact;
  const wikiCard = cards.find(card => wikiLinkTitle(card.title).toLowerCase() === key
    || wikiLinkTitle(card.id).toLowerCase() === key);
  if (wikiCard) return wikiCard;
  for (const items of [regions, cards]) {
    const matches = items.filter(item => normalized(item.title).includes(key));
    if (matches.length === 1) return matches[0];
  }
}

export function cardsByRegion(scene) {
  const parents = new Map(scene.regions.map(r => [r.id, r.parent_region_id]));
  const members = new Map();
  for (const card of scene.cards) {
    const seen = new Set();
    for (let id = card.parent_region_id; id && !seen.has(id); id = parents.get(id)) {
      if (!members.has(id)) members.set(id, []);
      members.get(id).push(card);
      seen.add(id);
    }
  }
  return members;
}

export function regionTour(scene, id) {
  const region = scene.regions.find(item => item.id === id);
  if (!region) return [];
  const members = (cardsByRegion(scene).get(id) || []).sort((a, b) =>
    a.y - b.y || a.x - b.x || (a.id < b.id ? -1 : Number(a.id > b.id)));
  const targets = new Set();
  for (const card of members) {
    for (const { target } of markdownJumps([card.title, card.display_markdown].join('\n'))) {
      const stop = resolveJump(scene, target);
      if (stop) targets.add(stop);
    }
  }
  if (!targets.size) return members;
  targets.delete(region);
  return [region, ...targets];
}

export function returnStack() {
  const entries = [];
  return {
    push(camera, label) {
      entries.push({ x: camera.x, y: camera.y, zoom: camera.zoom, label });
      if (entries.length > 20) entries.shift();
    },
    pop: () => entries.pop(),
    peek: () => entries.at(-1),
    clear: () => { entries.length = 0; },
  };
}
