import { element } from './dom.js';
import { filters, matchesFilter, publicTagName, spotlightStatus, words } from './logic.js';

// Older placements can have several lifecycle tags. The CLI inventories the stored
// tags before the board's display layer reduces them to one lifecycle chip.
function storedTags(card) {
  return Array.isArray(card.reader_state?.tags) ? card.reader_state.tags : card.tags ?? [];
}

export function boardTagInventory(board) {
  const custom = new Map(), statuses = new Map();
  let tagged = 0;
  for (const card of board?.cards ?? []) {
    const seen = new Set();
    for (const tag of storedTags(card)) {
      const name = publicTagName(tag);
      if (!name) continue;
      const status = spotlightStatus(name);
      const key = status ?? name;
      if (seen.has(key)) continue;
      seen.add(key);
      const counts = status ? statuses : custom;
      counts.set(key, (counts.get(key) ?? 0) + 1);
    }
    if (seen.size) tagged++;
  }
  return { title: board?.canvas?.title ?? '', tagged, statuses, custom };
}

export function rankedCustomTags(board) {
  const { custom } = boardTagInventory(board);
  return [...custom.keys()].sort((a, b) => custom.get(b) - custom.get(a) ||
    a.localeCompare(b, 'en') || (a < b ? -1 : Number(a > b)));
}

// Rust strings sort by UTF-8 bytes, equivalent to Unicode scalar order.
function compareNames(a, b) {
  for (let i = 0; i < Math.min(a.length, b.length); i++) {
    const order = a.codePointAt(i) - b.codePointAt(i);
    if (order) return order;
  }
  return a.length - b.length;
}

export function formatBoardTagsMarkdown({ title, tagged, statuses, custom }) {
  const line = text => text.split(/\p{White_Space}+/u).filter(Boolean).join(' ');
  const lines = ['# Board Tags — ' + (line(title) || 'Untitled'), '',
    `Tagged cards: ${tagged} · Unique custom tags: ${custom.size}`];
  if (statuses.size) {
    lines.push('', '## Statuses', '');
    for (const key of ['pending', 'final', 'risk', 'cut']) {
      if (statuses.has(key)) lines.push(`- ${key}: ${statuses.get(key)}`);
    }
  }
  if (custom.size) {
    lines.push('', '## Custom Tags', '');
    const sorted = [...custom].sort(([a, n], [b, m]) => m - n ||
      compareNames(a.toLowerCase(), b.toLowerCase()) || compareNames(a, b));
    for (const [name, count] of sorted) lines.push(`- #${line(name)} (${count})`);
  }
  if (!tagged) lines.push('', 'No tags on this board.');
  return lines.join('\n') + '\n';
}

// A mark on a region applies to its direct members, just like the Annotated preset.
// Stickers and resolved marks count only for Annotated.
export function spotlightCards(board, { status = 'all', region, tag, needsReview = false } = {},
  options = { tags: rankedCustomTags(board), regions: board.regions ?? [] }) {
  const reviewCounts = new Map();
  const marks = board.marks ?? [];
  for (const mark of marks) {
    if (!mark.resolved) reviewCounts.set(mark.target_id, (reviewCounts.get(mark.target_id) ?? 0) + 1);
  }
  const cards = board.cards ?? [];
  const matching = new Set();
  for (const card of cards) {
    if (region && card.parent_region_id !== region) continue;
    if (needsReview && !reviewCounts.has(card.id) && !reviewCounts.has(card.parent_region_id)) continue;
    if (tag && !storedTags(card).some(item => publicTagName(item) === tag)) continue;
    if (matchesFilter(card, status, marks, board.sketch_annotations ?? [])) matching.add(card.id);
  }
  return { active: Boolean(status !== 'all' || region || tag || needsReview), matching,
    matched: matching.size, total: cards.length, reviewCounts, options };
}

export function applyCardSpotlight(box, spotlight) {
  const match = spotlight.matching.has(box.dataset.cardId);
  box.classList.toggle('spotlight-match', spotlight.active && match);
  box.classList.toggle('dim', spotlight.active && !match);
}

export function renderSpotlightControls(strip, filter, spotlight, locale, change, showPresets = true, frameMatches) {
  const copy = words[locale];
  const { options } = spotlight;
  strip.replaceChildren();
  function pill(key, label, selected, next, className = 'pill') {
    const node = element('button', className, label);
    node.type = 'button';
    node.setAttribute('data-preset', key);
    node.setAttribute('aria-pressed', String(selected));
    node.addEventListener('click', () => change(next, key));
    strip.append(node);
  }

  if (showPresets) {
    for (const key of filters) {
      if (key === 'all') pill(key, copy.all, !spotlight.active, {});
      else pill(key, copy[key], key === filter.status, { ...filter, status: key });
    }
    if (spotlight.reviewCounts.size) {
      pill('needsReview', copy.needsReview, Boolean(filter.needsReview), { ...filter, needsReview: !filter.needsReview });
    }
    if (options.regions.length) {
      const select = element('select', 'pill spotlight-region');
      select.setAttribute('data-preset', 'region');
      select.setAttribute('aria-label', copy.region);
      const all = element('option', '', copy.allRegions);
      all.value = '';
      select.append(all);
      for (const region of options.regions) {
        const option = element('option', '', region.title || copy.untitled);
        option.value = region.id;
        select.append(option);
      }
      select.value = filter.region ?? '';
      select.addEventListener('change', () => change({ ...filter, region: select.value || undefined }, 'region'));
      strip.append(select);
    }
  }
  if (spotlight.active) {
    strip.append(matchCount(spotlight, copy, change, frameMatches));
  }
  if (showPresets) {
    for (const tag of options.tags) {
      const active = tag === filter.tag;
      pill('tag:' + tag, '#' + tag, active, { ...filter, tag: active ? undefined : tag }, 'pill spotlight-tag');
    }
  }
}

function matchCount(spotlight, copy, change, frameMatches) {
  const badge = element('span', 'filter-match-count');
  const count = element('span', '', spotlight.matched + ' / ' + spotlight.total);
  count.setAttribute('role', 'status');
  count.setAttribute('aria-label', copy.filterMatches.replace('{matched}', spotlight.matched).replace('{total}', spotlight.total));
  const clear = element('button', 'filter-clear', '×');
  clear.type = 'button';
  clear.title = copy.clearFilters;
  clear.setAttribute('aria-label', copy.clearFilters);
  clear.setAttribute('aria-keyshortcuts', 'R');
  clear.addEventListener('click', () => change({}, 'all'));
  badge.append(count);
  if (spotlight.matched && frameMatches) {
    const frame = element('button', 'filter-frame', copy.frameMatches);
    frame.type = 'button';
    frame.setAttribute('aria-keyshortcuts', 'F');
    frame.addEventListener('click', () => frameMatches(spotlight.matching));
    badge.append(frame);
  }
  badge.append(clear);
  return badge;
}
