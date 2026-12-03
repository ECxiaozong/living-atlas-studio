import { element } from './dom.js';

// Each row names the action, then lists its keys, gesture or menu location.
export function shortcutGroups(copy) {
  return [
    { title: copy.shortcutNavigation, rows: [
      [copy.shortcutPan, copy.shortcutDrag], [copy.zoom, copy.shortcutPinch, 'Mod+' + copy.shortcutWheel],
      [copy.fitBoard, '0'], [copy.shortcutActualSize, '1'], [copy.shortcutZoomSteps, '+', '-'],
      [copy.shortcutSpotlightFrame, 'F'], [copy.shortcutSpotlightClear, 'R'],
      [copy.shortcutFitActual, copy.shortcutDoubleTap], [copy.boardOutline, 'Shift+Mod+O'],
      [copy.shortcutOutlineTree, '←', '→'],
      [copy.toggleMinimap, 'M'],
      [copy.shortcutPalette, 'Mod+K', '/'], [copy.shortcutDismiss, 'Esc', copy.shortcutAndroidBack],
    ] },
    { title: copy.shortcutCapture, rows: [
      [copy.shortcutNewCapture, 'N'], [copy.newSticky, copy.shortcutLongPress],
      [copy.shortcutWiki, '[['], [copy.shortcutSaveCapture, 'Mod+Enter'], [copy.shortcutSaveEdits, 'Mod+Enter'],
      [copy.shortcutPressure, copy.pen],
    ] },
    { title: copy.shortcutReview, rows: [
      [copy.regionTour, '▶'], [copy.shortcutTourStops, '←', '→'], [copy.shortcutTourAutoplay, 'Space'],
      [copy.reviewHealth, 'Shift+Mod+R'], [copy.shortcutReviewTabs, '1', '2', '3'],
      [copy.shortcutReaderPaging, '[', ']'], [copy.shortcutReaderFocus, 'F'],
      [copy.shortcutReaderLocate, 'G'], [copy.shortcutReaderTop, 'T'], [copy.shortcutReaderEdit, 'E'],
      [copy.shortcutReaderCopy, 'C'], [copy.shortcuts, '?'],
    ] },
    { title: copy.shortcutSync, rows: [
      [copy.cloudSync, copy.shortcutAppSettings], [copy.shortcutVault, copy.exportMenu], [copy.exportHtml, copy.exportMenu],
      [copy.shortcutPhone, copy.shortcutBoardHeader],
    ] },
  ];
}

export function renderShortcutsSheet(copy) {
  const body = element('div', 'sheet-body');
  const grid = element('div', 'shortcuts-grid');
  for (const { title, rows } of shortcutGroups(copy)) {
    const group = element('section', 'shortcut-group');
    const list = element('dl');
    for (const [action, ...bindings] of rows) {
      const row = element('div', 'shortcut-row');
      const keys = element('dd', 'shortcut-bindings');
      keys.append(...bindings.map(binding => element('kbd', 'shortcut-kbd', binding)));
      row.append(element('dt', '', action), keys);
      list.append(row);
    }
    group.append(element('h3', '', title), list);
    grid.append(group);
  }
  body.append(grid, element('p', 'shortcut-modifier', copy.shortcutModifier));
  return body;
}

export function handleShortcutsKey(event, open) {
  if (event.key !== '?' || event.defaultPrevented || event.isComposing || event.keyCode === 229 ||
      event.ctrlKey || event.metaKey || event.altKey || event.target.isContentEditable ||
      event.target.closest?.('input, textarea, select, [contenteditable]:not([contenteditable="false"])')) return;
  event.preventDefault();
  if (!event.repeat) open();
}
