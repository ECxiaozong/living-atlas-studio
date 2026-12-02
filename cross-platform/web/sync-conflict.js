import { element } from './dom.js';

function column(label, count, titles, copy) {
  const section = element('section', 'conflict-diff-col');
  const heading = element('h5', 'conflict-diff-heading', label);
  heading.append(element('span', 'conflict-diff-count', count ?? '—'));
  section.append(heading);
  if (titles.length) {
    section.append(element('span', 'conflict-diff-caption', copy.onlyHere));
    const list = element('ul');
    for (const title of titles.slice(0, 5)) list.append(element('li', '', title));
    section.append(list);
    if (titles.length > 5) section.append(element('span', 'conflict-diff-more', '+' + (titles.length - 5)));
  }
  return section;
}

export function renderConflictSummary({ diffSummary, commitSHA }, copy) {
  const block = element('div', 'conflict-diff-summary');
  const footer = element('div', 'conflict-diff-meta');
  if (diffSummary) {
    const grid = element('div', 'conflict-diff-grid');
    grid.append(column(copy.localBoards, diffSummary.localBoardCount, diffSummary.localOnlyBoards, copy),
      column(copy.cloudBoards, diffSummary.remoteBoardCount, diffSummary.remoteOnlyBoards, copy));
    block.append(grid);
    footer.append(diffSummary.sharedBoardCount == null ? copy.boardListUnavailable
      : copy.sharedBoards.replace('{count}', String(diffSummary.sharedBoardCount)));
  }
  if (commitSHA) {
    const sha = element('code', 'commit-sha', commitSHA.slice(0, 7));
    sha.title = commitSHA;
    footer.append(sha);
  }
  block.append(footer);
  return block;
}
