import { element } from './dom.js';
import { filters, isCustomTag, matchesFilter, words } from './logic.js';

function spotlightOptions(board) {
  const counts = new Map();
  for (const card of board.cards ?? []) {
    const names = new Set((card.tags ?? []).filter(isCustomTag).map(tag => tag.name));
    for (const name of names) counts.set(name, (counts.get(name) ?? 0) + 1);
  }
  const tags = [...counts.keys()].sort((a, b) => counts.get(b) - counts.get(a) ||
    a.localeCompare(b, 'en') || (a < b ? -1 : Number(a > b)));
  return { tags, regions: board.regions ?? [] };
}

// A mark on a region applies to its direct members, just like the Annotated preset.
// Stickers and resolved marks count only for Annotated.
export function spotlightCards(board, { status = 'all', region, tag, needsReview = false } = {}, options = spotlightOptions(board)) {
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
    if (tag && !card.tags?.some(item => item?.name === tag && !item.internal)) continue;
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

export function renderSpotlightControls(strip, filter, spotlight, locale, change, showPresets = true) {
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
    strip.append(matchCount(spotlight, copy, change));
  }
  if (showPresets) {
    for (const tag of options.tags) {
      const active = tag === filter.tag;
      pill('tag:' + tag, '#' + tag, active, { ...filter, tag: active ? undefined : tag }, 'pill spotlight-tag');
    }
  }
}

function matchCount(spotlight, copy, change) {
  const badge = element('span', 'filter-match-count');
  const count = element('span', '', spotlight.matched + ' / ' + spotlight.total);
  count.setAttribute('role', 'status');
  count.setAttribute('aria-label', copy.filterMatches.replace('{matched}', spotlight.matched).replace('{total}', spotlight.total));
  const clear = element('button', 'filter-clear', '×');
  clear.type = 'button';
  clear.title = copy.clearFilters;
  clear.setAttribute('aria-label', copy.clearFilters);
  clear.addEventListener('click', () => change({}, 'all'));
  badge.append(count, clear);
  return badge;
}
