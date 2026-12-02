import { cardsByRegion } from './atlas-jump.js';
import { element } from './dom.js';
import { matchesFilter, words } from './logic.js';

export function readingOrder(a, b) {
  return a.y - b.y || a.x - b.x || (a.id < b.id ? -1 : Number(a.id > b.id));
}

export function buildBoardOutline(board) {
  const regions = [...(board?.regions ?? [])].sort(readingOrder);
  const cards = [...(board?.cards ?? [])].sort(readingOrder);
  const open = new Map();
  for (const mark of board?.marks ?? []) {
    if (!mark.resolved) open.set(mark.target_id, (open.get(mark.target_id) ?? 0) + 1);
  }
  // An outline row has one home. A region tour can also visit nested regions' cards.
  const tourMembers = cardsByRegion({ regions, cards });
  const groups = regions.map(region => ({
    region, cards: [], cardCount: 0, openReviewCount: open.get(region.id) ?? 0,
    hasTour: tourMembers.has(region.id),
  }));
  const byId = new Map(groups.map(group => [group.region.id, group]));
  const loose = { region: null, cards: [], cardCount: 0, openReviewCount: 0 };
  for (const card of cards) {
    const group = byId.get(card.parent_region_id) ?? loose;
    group.cards.push(card);
    group.cardCount++;
    group.openReviewCount += open.get(card.id) ?? 0;
  }
  return { groups, loose };
}

function action(label, className, run) {
  const button = element('button', className, label);
  button.type = 'button';
  button.addEventListener('click', run);
  return button;
}

const statusColors = { risk: 'terracotta', final: 'sage', pending: 'brass', cut: 'muted', core: 'brass' };

export function renderBoardOutline(board, { copy = words.en, activeId, onJumpRegion, onJumpCard, onStartRegionTour,
  initialFilter = '' }) {
  const { groups, loose } = buildBoardOutline(board);
  const root = element('div', 'board-outline');
  const input = element('input', 'outline-filter');
  input.type = 'search';
  input.value = initialFilter;
  input.placeholder = copy.filterOutline;
  input.setAttribute('aria-label', copy.filterOutline);
  const list = element('div', 'outline-list');
  root.append(input, list);

  function render() {
    const key = input.value.trim().toLowerCase();
    list.replaceChildren();
    for (const group of loose.cardCount ? [...groups, loose] : groups) {
      const { region, cardCount, openReviewCount } = group;
      const title = region ? region.title || copy.untitled : copy.ungrouped;
      const groupMatches = title.toLowerCase().includes(key);
      const cards = groupMatches ? group.cards : group.cards.filter(card =>
        (card.title || copy.untitled).toLowerCase().includes(key));
      if (!groupMatches && !cards.length) continue;

      const section = element('section', 'outline-group');
      const header = element('div', 'outline-head');
      const heading = element('h3');
      const label = region ? action('', 'outline-region', () => onJumpRegion(region.id)) : element('span', 'outline-region');
      label.append(element('span', 'outline-title', title));
      if (region && activeId === region.id) label.setAttribute('aria-current', 'location');
      const count = element('span', 'outline-count', cardCount);
      count.setAttribute('aria-label', copy.cardTotal.replace('{total}', cardCount));
      label.append(count);
      if (openReviewCount) {
        const dot = element('span', 'outline-dot terracotta');
        dot.setAttribute('role', 'img');
        dot.setAttribute('aria-label', copy.unresolved + ' · ' + openReviewCount);
        dot.title = copy.unresolved + ' · ' + openReviewCount;
        label.append(dot);
      }
      heading.append(label);
      header.append(heading);
      if (region) {
        const tour = action('▶', 'outline-tour', () => onStartRegionTour(region.id));
        tour.setAttribute('aria-label', copy.regionTour + ' · ' + title);
        tour.title = copy.regionTour;
        tour.disabled = !group.hasTour;
        header.append(tour);
      }
      section.append(header);
      for (const card of cards) {
        const row = action('', 'outline-card', () => onJumpCard(card.id));
        const status = Object.keys(statusColors).find(key => matchesFilter(card, key, [], []));
        const dot = element('span', 'outline-dot ' + (statusColors[status] ?? 'muted'));
        dot.setAttribute('role', 'img');
        dot.setAttribute('aria-label', copy[status ?? 'noStatus']);
        dot.title = copy[status ?? 'noStatus'];
        row.append(dot, element('span', 'outline-title', card.title || copy.untitled));
        if (card.id === activeId) row.setAttribute('aria-current', 'location');
        section.append(row);
      }
      list.append(section);
    }
    if (!list.children.length) list.append(element('p', 'empty', key ? copy.noOutlineMatches : copy.noCards));
  }
  input.addEventListener('input', render);
  render();
  return root;
}
