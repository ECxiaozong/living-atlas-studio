import { inlineJumps, cardsByRegion, regionTour, resolveJump, returnStack } from './atlas-jump.js';
import { renderConflictSummary } from './sync-conflict.js';
import * as github from './github-sync.js';
import { boardEditingCommands, fullBoardMarkdownCommand, quickActionCommands, shortcutsCommand, handleBoardShortcut, paletteEntries, paletteWords } from './palette.js';
import { createPalette } from './command-palette.js';
import { handleShortcutsKey, renderShortcutsSheet } from './shortcuts-sheet.js';
import { attachWikiLinkAutocomplete } from './wikilink-autocomplete.js';
import { openQuickCaptureSheet } from './quick-capture.js';
import { copyText, field, formMessage } from './dom.js';
import { applyCardSpotlight, boardTagInventory, formatBoardTagsMarkdown, renderSpotlightControls, spotlightCards } from './board-filter.js';
import { buildBoardOutline, clearOutlineCollapseState, formatOutlineMarkdown, renderBoardOutline } from './board-outline.js';
import { bindReaderFocus, createReaderSwipeController, readerLocation, readerReadingSequence, renderReaderPager } from './reader-pager.js';
import { clearReaderToc, renderReaderToc } from './reader-toc.js';
import { cardReadingParts, createLiveReadingMeta, createReadingMeta, createReaderProgressTracker } from './reader-stats.js';
import { cardLinks, linkWords } from './card-links.js';
import { addTextSticker, deleteTextSticker, editableStatuses, renderReaderStatusStrip, screenToWorld, submitCardBatch, toggleCardSelection } from './board-edits.js';
import { createMinimap } from './minimap.js';
import { createLanShare, lanShareWords } from './lan-share.js';
import {
  applyTag, cardCopyText, envelope, failureType, handleSystemBack, isCustomTag, isSingleCodePayload,
  languageFor, lifecycle, markKinds, readLocalPreference, readerScaleKey, readerScales, saveReaderScale, spotlightStatus, statuses,
  tagLabel, trimTagName, widgetMessage, words,
} from './logic.js';
import { element, imageElement, inline, markdown } from './markdown.js';
import { cameraController, edgeLayer, enableCardDrag, regionTourButton, setBounds, sketchLayer, tourIndex, tourStops } from './canvas.js';
import { closeTheater, stopOtherAudio, theaterOpen } from './media-cards.js';
import { bindBoardLightbox, createLightbox } from './lightbox.js';
import { appearanceKey, appearances, hostTheme, postWidget, pushWidgetTheme } from './theme.js';
import { appendExchange, askPupu, chatEndpoint, modelMessages, providerKey, readProvider } from './pupu.js';
import { createWorkbenches, sidebarPlugins } from './workbench.js';
import { appendExportCopyActions, bindCardNoteCopy, bindExport, cardWikiLinkButton, exportChoices, markdownPath } from './export-menu.js';
import { historyDrawer } from './history.js';
import { copyPaletteReview, reviewHub } from './review-hub.js';
import { templatePicker } from './templates.js';
import { android, assetUrl, boardPath, download, native, nativeCommand, request, widgetUrl } from './transport.js';

const locale = languageFor(readLocalPreference('atlas-language') || navigator.language);
const t = words[locale];
const searchText = paletteWords[locale];
const linkText = linkWords[locale];
const shareText = android ? { ...lanShareWords[locale], title: t.lanMobile, wifi: t.lanNetwork, startFailed: t.lanStartFailed } : lanShareWords[locale];
const canShareOnLan = !native || android || !/iPhone|iPad/i.test(navigator.userAgent);
const setLanShare = async enabled => JSON.parse(await nativeCommand('atlas_lan_share', { enabled }));
const openLanShare = createLanShare({
  text: shareText, openSheet,
  load: native ? () => setLanShare(null) : () => request('/api/lan-share'),
  toggle: native ? setLanShare : undefined,
});
document.documentElement.lang = locale === 'zh' ? 'zh-Hans' : 'en';
const nodes = Object.fromEntries(['rail', 'nav-items', 'workspace-title', 'header-actions', 'boards', 'board', 'filters',
  'viewport', 'world', 'board-message', 'camera-controls', 'drawer', 'page', 'sheet', 'notice']
  .map(id => [id, document.getElementById(id)]));
const workbench = element('section', 'page workbench');
workbench.hidden = true;
nodes.page.after(workbench);
const workbenches = createWorkbenches(mountWorkbench, session => session.panel.remove(),
  (session, visible) => { session.panel.hidden = !visible; });
const outlineButton = button(t.outline, toggleOutline, 'pill outline-toggle');
outlineButton.setAttribute('aria-controls', 'drawer');
outlineButton.setAttribute('aria-keyshortcuts', 'Meta+Shift+O Control+Shift+O');
nodes.boards.after(outlineButton);
const tools = nodes['camera-controls'];
const zoomText = button('', () => {
  if (!scene) return;
  if (Math.abs(camera.get().zoom - 1) < 0.01) fit();
  else zoomControls.actualSize();
}, 'button zoom-value');
zoomText.title = t.toggleZoomFit;
zoomText.setAttribute('aria-label', t.toggleZoomFit);
let minimap;
let sketchMode = '';
let sketchInk = 'ink';
const jumps = returnStack();
const camera = cameraController(nodes.viewport, nodes.world, value => {
  zoomText.textContent = Math.round(value * 100) + '%';
  minimap?.paint();
}, {
  mode: () => sketchMode, ink: () => sketchInk,
  add: (points, ink, strokeWidth) => editSketches([{ points, ink, strokeWidth }], 'POST'),
  erase: ids => editSketches(ids.map(id => ({ id })), 'DELETE'),
}, {
  enabled: () => Boolean(currentCanvas() && page === 'board' && !tour && !placingSticker && !nodes.sheet.open),
  fit: () => fit(true),
  sticky: point => openSticky(point),
});
minimap = createMinimap({ view: nodes.viewport, camera, text: t.minimap });
const batchBar = element('div', 'batch-bar');
batchBar.setAttribute('role', 'group');
batchBar.setAttribute('aria-label', t.batchActions);
batchBar.hidden = true;
const spotHint = element('p', 'sticker-placement', t.stickerPlacement);
spotHint.setAttribute('role', 'status');
spotHint.hidden = true;
const captureButton = icon('+', t.quickCapture, openCapture);
captureButton.className = 'quick-capture-fab';
captureButton.setAttribute('aria-haspopup', 'dialog');
captureButton.setAttribute('aria-keyshortcuts', 'N');
const captureDock = element('div', 'capture-dock');
captureDock.hidden = true;
captureDock.append(captureButton, minimap.root);
nodes.board.append(captureDock);
nodes.viewport.append(batchBar, spotHint);
let refreshOpenReader;
const readerToc = document.getElementById('reader-toc');
const readerProgress = document.getElementById('reader-progress');
const readerBackToTop = document.getElementById('reader-back-to-top');
readerBackToTop.setAttribute('aria-label', t.backToTop);
readerBackToTop.setAttribute('aria-keyshortcuts', 'T');
let progressTracker;
const readerLocate = document.getElementById('reader-locate');
readerLocate.textContent = t.readerLocate;
readerLocate.addEventListener('click', () => {
  const reader = nodes.sheet.querySelector('.card-reader');
  if (nodes.sheet.open && reader) locateBoardItem(reader.dataset.cardId);
});
const readerFocus = document.getElementById('reader-focus');
const syncReaderFocus = bindReaderFocus(nodes.sheet, readerFocus, t, () => progressTracker?.update());
let readerScaleStep = readerScales.indexOf(Number(readLocalPreference(readerScaleKey)));
if (readerScaleStep === -1) readerScaleStep = readerScales.indexOf(1);
let detachReaderSwipe;
let previousReaderHash;
let selectedCards = new Set();
let placingSticker = false;
const cameras = new Map();
const captureRegions = new Map();
const pendingCards = new Set();
const recentCardIds = new Map();
let scene = null;
let page = 'board';
let drawer = '';
let historyPanel;
let reviewPanel;
let reviewScene;
let filter = {};
let markFilter = 'all';
let focusId = '';
let thread = null;
let pupuHistory = false;
let pupuDraft = '';
let pupuError = '';
let pupuBusy = false;
let pupuWaiting = false;
const pupuSaves = new Map();
let workspaceEpoch = 0;
let tour = null;
let syncConflict = null;
let syncing = false;
let hasSyncToken = false;
const narrowHeader = matchMedia('(max-width: 839px)');
narrowHeader.addEventListener('change', () => render());
const systemAppearance = matchMedia('(prefers-color-scheme: dark)');
let appearance = readLocalPreference(appearanceKey) || 'light';
if (!appearances.includes(appearance)) appearance = 'light';
let theme;
let plugins = [];
let currentWidget = null;
let workspaceReady = !native;
let loadSequence = 0;
let boardLoad;
let noticeTimeout;
let navPending = false;

function button(text, fn, className = 'button') {
  const control = element('button', className, text);
  control.type = 'button';
  if (fn) control.addEventListener('click', fn);
  return control;
}

function icon(glyph, name, fn) {
  const control = button(glyph, fn, 'button icon');
  control.setAttribute('aria-label', name);
  control.title = name;
  return control;
}

function cardCopyButton(card, host, iconOnly = false) {
  const payload = cardCopyText(card);
  if (!payload) return;
  const label = isSingleCodePayload(cardReadingParts(card)[1] ?? card.body) ? t.copyCardCode : t.copyCard;
  const control = button('', null, iconOnly ? 'button icon card-copy-btn' : 'button reader-copy-btn');
  control.dataset.cardId = card.id;
  control.setAttribute('aria-live', 'polite');
  const isCurrent = () => (iconOnly || host.open) && document.body.contains(control);

  function showCopied(copied) {
    const name = copied ? t.copiedCard : label;
    control.classList.toggle('copied', copied);
    if (copied) control.dataset.copied = 'true';
    else delete control.dataset.copied;
    control.textContent = iconOnly ? (copied ? '✓' : '⧉') : name;
    control.setAttribute('aria-label', name);
    control.title = name;
  }
  showCopied(false);

  let pending = false;
  let resetTimer;
  let manual;
  function clearManual() {
    const field = manual;
    manual = undefined;
    field?.remove();
  }
  control.addEventListener('click', async event => {
    event.stopPropagation();
    if (pending) return;
    pending = true;
    clearTimeout(resetTimer);
    showCopied(false);
    clearManual();
    try {
      const copied = await copyText(payload, () => {
        if (!isCurrent()) return;
        manual = element('label', 'card-copy-manual', t.copyCardFailed);
        const source = element('textarea');
        source.readOnly = true;
        source.rows = 2;
        source.value = payload;
        source.addEventListener('blur', clearManual, { once: true });
        source.addEventListener('keydown', event => {
          if (event.key !== 'Escape') return;
          event.preventDefault();
          event.stopPropagation();
          control.focus({ preventScroll: true });
          clearManual();
        });
        manual.append(source);
        host.append(manual);
        return source;
      });
      if (!copied || !isCurrent()) return;
      const restoreFocus = manual?.contains(document.activeElement);
      clearManual();
      if (restoreFocus) control.focus({ preventScroll: true });
      showCopied(true);
      resetTimer = setTimeout(() => showCopied(false), 1500);
    } finally {
      pending = false;
    }
  });
  return control;
}

function pressed(control, selected) { control.setAttribute('aria-pressed', String(selected)); return control; }

function hint(message) {
  clearTimeout(noticeTimeout);
  nodes.notice.textContent = message;
  nodes.notice.hidden = !message;
  noticeTimeout = setTimeout(() => { nodes.notice.hidden = true; }, 4200);
}

function title(item) { return item?.title || t.untitled; }

function currentCanvas() { return scene?.canvas?.id; }
function applyAppearance() {
  theme = hostTheme(appearance, systemAppearance.matches);
  const root = document.documentElement;
  root.dataset.theme = theme.appearance;
  for (const [property, value] of Object.entries({
    '--paper': theme.canvasBg, '--surface': theme.surfaceBg, '--ink': theme.ink,
    '--accent': theme.accent, '--brass': theme.brass,
  })) root.style.setProperty(property, value);
  for (const select of document.querySelectorAll('.appearance-select')) select.value = appearance;
  pushWidgetTheme(currentWidget?.mount.contentWindow, currentWidget?.binding, theme, currentWidget?.context);
  workbenches.theme(theme);
}

function setAppearance(value) {
  appearance = value;
  localStorage.setItem(appearanceKey, appearance);
  applyAppearance();
}

function appearanceSelect() {
  const select = element('select', 'button appearance-select');
  select.setAttribute('aria-label', t.appearance);
  for (const mode of appearances) {
    const option = element('option', '', t[mode]);
    option.value = mode;
    select.append(option);
  }
  select.value = appearance;
  select.addEventListener('change', () => setAppearance(select.value));
  return select;
}

function nav(target) {
  if (tour) exitTour();
  if (target === 'board' && page === 'board') drawer = '';
  page = target;
  if (target !== 'board') {
    drawer = '';
    setSketchMode('');
    setStickerPlacement(false);
  }
  render();
}

function rememberCamera() {
  if (currentCanvas()) cameras.set(currentCanvas(), camera.get());
}

function fit(animate = false) {
  if (!scene) return;
  const items = [...(scene.regions ?? []), ...(scene.cards ?? []), ...(scene.sketch_annotations ?? [])];
  camera.fit(items, animate === true, scene.sketches);
}

const zoomControls = {
  actualSize() {
    const card = selectedCards.size === 1 && scene.cards.find(item => selectedCards.has(item.id));
    camera.actualSize(card);
  },
  zoomIn: () => camera.zoom(1.2),
  zoomOut: () => camera.zoom(1 / 1.2),
};

function boardMessage(message) {
  nodes['board-message'].textContent = message;
  nodes['board-message'].hidden = !message;
}

async function load(id, { reset = false, fallback = false, animate = false } = {}) {
  const seq = ++loadSequence;
  boardLoad = { id };
  if (!scene) boardMessage(t.loading);
  try {
    const fresh = await request(boardPath(id)).catch(error => {
      if (fallback && id && error.status === 404) return request(boardPath());
      throw error;
    });
    if (seq !== loadSequence) return;
    const previous = currentCanvas();
    if (previous !== fresh.canvas?.id || reset) {
      camera.cancelTouch();
      closeTheater();
      if (tour) exitTour();
      if (!reset) rememberCamera();
      else {
        cameras.clear();
        pupuSaves.clear();
      }
      jumps.clear();
      setSketchMode('');
      filter = {};
      markFilter = 'all';
      focusId = '';
      selectedCards.clear();
      setStickerPlacement(false);
      resetPupu();
    }
    scene = fresh;
    render();
    palette.refreshBoard();
    if (tour) {
      const stops = tour.regionId ? regionTour(scene, tour.regionId) : tourStops(scene);
      if (stops.length) {
        const index = tourIndex(tour.index, 0, stops.length);
        if (stops[index].id !== tour.stops[tour.index].id) pauseTour();
        tour.stops = stops;
        tour.index = index;
        showTourStop();
      } else exitTour();
    }
    if (previous !== currentCanvas() || reset || animate) {
      requestAnimationFrame(() => {
        if (seq !== loadSequence) return;
        if (animate) { fit(true); return; }
        const stored = cameras.get(currentCanvas()) ?? scene.canvas?.camera;
        if (stored?.zoom && Number.isFinite(stored.x) && Number.isFinite(stored.y)) camera.set({ x: stored.x, y: stored.y, zoom: stored.zoom });
        else fit();
      });
    }
  } catch (error) {
    if (seq !== loadSequence) return;
    boardMessage(t.connectionError);
    if (!scene) {
      nodes['board-message'].append(' ', button(t.retry, () => load(id)));
    } else hint(error.status === 404 ? t.noBoards : t.connectionError);
  } finally {
    if (seq === loadSequence) boardLoad = undefined;
  }
}

async function fetchPlugins() {
  plugins = await request('/api/plugins').catch(() => []);
  workbenches.reconcile(plugins);
}

function refreshCurrentBoard(canvas, epoch) {
  if (epoch === workspaceEpoch && currentCanvas() === canvas && (!boardLoad || boardLoad.id === canvas)) {
    return load(canvas);
  }
}

function navButton(label, glyph, action, selected) {
  const control = button('', action, 'nav-button');
  const picture = element('span', 'nav-icon', glyph);
  picture.setAttribute('aria-hidden', 'true');
  control.append(picture, label);
  if (selected) control.setAttribute('aria-current', 'page');
  return control;
}

function openWorkbench(plugin) {
  const cached = workbenches.cached(plugin.id);
  const card = cached ? cached.card : scene?.cards?.find(card => card.widget?.plugin_id === plugin.id);
  launchWidget(plugin, card, 'workspace');
}

function switchCanvas(id) {
  if (tour) exitTour();
  page = 'board';
  if (id !== currentCanvas()) return load(id);
  render();
}

function openPupu(toggle = false) {
  if (tour) exitTour();
  drawer = toggle && page === 'board' && drawer === 'pupu' ? '' : 'pupu';
  page = 'board';
  render();
}

function render() {
  if (page !== 'board' && sketchMode) setSketchMode('');
  nodes['workspace-title'].textContent = scene?.workspace?.title || 'Living Atlas';
  const navItems = { board: '▧', marks: '⌁', plugins: '◇', settings: '⚙' };
  if (page !== 'workbench') workbenches.leave();
  else if (!workbenches.active) page = 'plugins';
  nodes['nav-items'].replaceChildren(
    ...Object.entries(navItems).map(([key, glyph]) => navButton(t[key], glyph, () => nav(key), page === key)),
    ...sidebarPlugins(plugins).map(plugin => navButton(
      plugin.widget.sidebar.label || plugin.name, '◇', () => openWorkbench(plugin),
      workbenches.active?.plugin.id === plugin.id,
    )),
  );
  nodes.rail.setAttribute('aria-label', t.workspace);
  nodes.viewport.setAttribute('aria-label', t.board);
  nodes.boards.setAttribute('aria-label', t.board);
  nodes.filters.setAttribute('aria-label', t.status);
  const header = nodes['header-actions'];
  header.replaceChildren();
  const compact = narrowHeader.matches;
  const more = element('details', 'header-more');
  const trigger = element('summary', 'button', '···');
  trigger.setAttribute('aria-label', t.more);
  trigger.title = t.more;
  const options = element('div', 'header-options');
  more.append(trigger, options);
  const secondary = compact ? options : header;
  secondary.append(appearanceSelect());
  const search = compact ? icon('⌕', searchText.search, () => palette.open()) : button(searchText.search, () => palette.open());
  search.setAttribute('aria-haspopup', 'dialog');
  search.setAttribute('aria-keyshortcuts', 'Meta+K Control+K');
  search.title = searchText.search + ' · ' + (/Mac|iPhone|iPad/.test(navigator.platform) ? '⌘K' : 'Ctrl+K');
  header.prepend(search);
  if (workspaceReady && scene) {
    if (page === 'board' && native) mountQuickSync(header);
    header.append(icon('↻', t.refresh, async () => { await fetchPlugins(); await load(currentCanvas()); }));
    const pupu = pressed(button(t.pupu, () => openPupu(true)), drawer === 'pupu');
    const history = pressed(button(t.history, openHistory), drawer === 'history');
    history.setAttribute('aria-controls', 'drawer');
    const review = pressed(button(t.reviewHealth, toggleReviews), drawer === 'reviews');
    review.setAttribute('aria-controls', 'drawer');
    review.setAttribute('aria-keyshortcuts', 'Meta+Shift+R Control+Shift+R');
    review.dataset.reviewToggle = '';
    secondary.append(review, history);
    header.append(pupu);
    secondary.append(exportMenu());
    if (canShareOnLan) {
      const share = button(shareText.title, openLanShare);
      share.setAttribute('aria-haspopup', 'dialog');
      secondary.append(share);
    }
    const create = button(t.fromTemplate, openTemplates);
    create.setAttribute('aria-haspopup', 'dialog');
    secondary.append(create);
  }
  if (compact) {
    options.append(shortcutsButton());
    header.append(more);
    options.addEventListener('click', event => {
      const action = event.target.closest('button');
      if (action && !action.classList.contains('export-copy')) more.open = false;
    });
  }
  outlineButton.hidden = page !== 'board' || !currentCanvas();
  pressed(outlineButton, drawer === 'outline');
  nodes.boards.replaceChildren(...(scene?.canvases ?? []).map(tab => {
    const control = button(title(tab), () => switchCanvas(tab.id), 'tab');
    control.setAttribute('role', 'tab');
    control.setAttribute('aria-selected', String(tab.id === currentCanvas()));
    return control;
  }));
  if (page !== 'board') stopOtherAudio(null);
  nodes.board.hidden = page !== 'board';
  nodes.drawer.hidden = page !== 'board' || !drawer;
  const showWidget = page === 'workbench';
  workbench.hidden = !showWidget;
  nodes.page.hidden = page === 'board' || showWidget;
  document.body.classList.toggle('tour-active', Boolean(tour));
  if (page === 'board') renderBoard();
  if (!nodes.drawer.hidden) renderDrawer();
  if (nodes.drawer.hidden || drawer !== 'reviews') {
    reviewPanel = undefined;
    reviewScene = undefined;
  }
  if (!nodes.page.hidden) renderPage();
}

document.addEventListener('click', event => {
  const more = document.querySelector('.header-more[open]');
  if (more && !more.contains(event.target)) more.open = false;
});
document.addEventListener('keydown', event => {
  const more = document.querySelector('.header-more[open]');
  if (more && event.key === 'Escape') { more.open = false; more.querySelector('summary').focus(); }
});

function focusSpotlightControl(key) {
  const control = nodes.filters.querySelector('[data-preset="' + CSS.escape(key) + '"]')
    ?? nodes.filters.querySelector('[data-preset="all"]') ?? nodes.filters.querySelector('button');
  control?.focus();
}

function spotlightBoardTag(name) {
  const tag = trimTagName(name);
  closeSheet();
  filter = { ...filter, tag };
  if (sketchMode) setSketchMode('');
  if (page !== 'board') nav('board');
  else if (tour) exitTour();
  else renderBoard();
  focusSpotlightControl('tag:' + tag);
}

function renderBoard() {
  refreshOpenReader?.();
  nodes.filters.replaceChildren();
  for (const audio of nodes.world.querySelectorAll('audio')) audio.pause();
  nodes.world.replaceChildren();
  tools.hidden = !scene?.canvas;
  captureDock.hidden = !workspaceReady || !scene?.canvas;
  updateReturn();
  minimap.setScene(scene);
  renderBatchBar();
  if (!scene) { boardMessage(workspaceReady ? t.loading : t.noWorkspace); return; }
  if (!scene.canvas) { boardMessage(t.noBoards); return; }
  boardMessage(!(scene.cards.length || scene.regions.length || scene.sketches.length) ? t.noCards : '');
  tourButton.disabled = !tourStops(scene).length;
  const sticker = pressed(button(t.newSticker, () => setStickerPlacement(!placingSticker)), placingSticker);
  sticker.dataset.stickerTool = '';
  if (sketchMode) {
    nodes.filters.append(pressed(button(t.pen, () => chooseSketchTool('pen')), sketchMode === 'pen'));
    for (const ink of ['ink', 'red', 'ocean', 'brass']) {
      const dot = pressed(icon('', t['ink_' + ink], () => {
        sketchInk = ink;
        chooseSketchTool('pen');
      }), sketchMode === 'pen' && sketchInk === ink);
      dot.classList.add('ink-dot');
      dot.dataset.ink = ink;
      nodes.filters.append(dot);
    }
    nodes.filters.append(pressed(button(t.eraser, () => chooseSketchTool('eraser')), sketchMode === 'eraser'),
      button(t.done, () => chooseSketchTool('')));
  } else nodes.filters.append(button(t.newSticky, () => openSticky()), sticker,
    button(t.sketch, () => chooseSketchTool('pen'), 'button sketch-toggle'));
  const spotlight = spotlightCards(scene, tour ? {} : filter);
  const controls = element('div', 'spotlight-controls');
  nodes.filters.append(controls);
  function frameMatches(matching) {
    camera.frameItems(scene.cards.filter(card => matching.has(card.id)), true);
  }
  function changeFilter(next, key) {
    filter = next;
    const updated = spotlightCards(scene, tour ? {} : filter, spotlight.options);
    for (const box of nodes.world.querySelectorAll('.card')) applyCardSpotlight(box, updated);
    for (const tag of nodes.world.querySelectorAll('[data-filter-tag]')) {
      pressed(tag, tag.dataset.filterTag === filter.tag);
    }
    const edges = edgeLayer(scene.cards, scene.edges, updated.matching);
    edgePlane.replaceWith(edges);
    edgePlane = edges;
    renderSpotlightControls(controls, filter, updated, locale, changeFilter, !sketchMode, frameMatches);
    focusSpotlightControl(key);
  }
  renderSpotlightControls(controls, filter, spotlight, locale, changeFilter, !sketchMode, frameMatches);
  const { reviewCounts } = spotlight;
  const fragment = document.createDocumentFragment();
  const members = cardsByRegion(scene);
  scene.regions.forEach((region, index) => {
    const box = element('section', 'region' + (focusId === region.id ? ' focused' : ''));
    box.dataset.regionId = region.id;
    setBounds(box, region);
    const header = element('header');
    header.append(element('span', 'region-badge', String(index + 1)), element('h2', '', region.title ?? t.ungrouped));
    if (!tour && members.has(region.id)) header.append(regionTourButton(t.regionTour, () => startTour(region.id)));
    const count = reviewCounts.get(region.id);
    if (count) header.append(reviewButton(count, () => openReviewTarget(region)));
    fragment.append(box);
    box.append(header);
    header.addEventListener('dblclick', () => openReviewTarget(region));
    header.append(icon('+', t.add, () => openMarkForm(region)));
  });
  let edgePlane = edgeLayer(scene.cards, scene.edges, spotlight.matching);
  fragment.append(edgePlane);

  for (const card of scene.cards) {
    const box = element('article', 'card' + (focusId === card.id ? ' focused' : ''));
    box.dataset.cardId = card.id;
    applyCardSpotlight(box, spotlight);
    box.classList.toggle('selected', selectedCards.has(card.id));
    box.dataset.presentation = card.reader_state.presentation ?? '';
    box.dataset.role = card.reader_state.role ?? '';
    setBounds(box, card);
    const head = element('div', 'card-head');
    const heading = button(title(card), () => openReader(card), 'card-title');
    heading.title = t.read;
    if ([...inlineJumps(title(card))].length) {
      const titleRow = element('div', 'linked-card-title');
      const label = element('span');
      inline(label, title(card), t.assetUnavailable);
      titleRow.append(label, icon('↗', t.read, () => openReader(card)));
      head.append(titleRow);
    } else head.append(heading);
    const actions = element('div', 'card-head-actions');
    const copy = cardCopyButton(card, box, true);
    if (copy) actions.append(copy);
    if (!tour) {
      const move = icon('⠿', t.move, null);
      move.classList.add('card-move');
      move.dataset.placementId = card.id;
      enableCardDrag(move, box, card, camera, position => moveCard(card, position),
        () => !tour && !placingSticker && !pendingCards.has(card.id) && scene?.cards.includes(card),
        minimap.previewCard);
      actions.append(move);
    }
    const count = reviewCounts.get(card.id);
    if (count) actions.append(reviewButton(count, () => openReviewTarget(card)));
    if (actions.childNodes.length) head.append(actions);
    box.append(head);
    const tags = element('div', 'card-tags');
    for (const tag of card.tags) {
      if (typeof tag?.name !== 'string' || tag.internal) continue;
      if (Object.hasOwn(lifecycle, tag.name)) {
        const index = statuses.findIndex(item => lifecycle[item.name] === lifecycle[tag.name]);
        const next = statuses[(index + 1) % statuses.length];
        const toggle = button(tagLabel(tag, locale), () => saveStatus(card, next), 'tag ' + tag.color);
        toggle.title = t.status + ' · ' + tagLabel(next, locale);
        toggle.disabled = pendingCards.has(card.id);
        tags.append(toggle);
      } else if (isCustomTag(tag) || spotlightStatus(tag.name)) {
        const name = trimTagName(tag.name);
        const toggle = button(tagLabel(tag, locale), () => changeFilter({
          ...filter, tag: filter.tag === name ? undefined : name,
        }, 'tag:' + name), 'tag ' + tag.color);
        toggle.dataset.filterTag = name;
        tags.append(pressed(toggle, filter.tag === name));
      }
    }
    box.append(tags);
    const body = element('div', 'card-body');
    cardContents(body, card, false);
    for (const holder of body.querySelectorAll('[data-image-asset]')) {
      holder.tabIndex = 0;
      holder.setAttribute('aria-haspopup', 'dialog');
      holder.setAttribute('aria-keyshortcuts', 'Enter');
      const image = holder.querySelector('img');
      if (image) image.draggable = false;
    }
    box.append(body);
    if (card.widget) {
      const footer = element('div', 'card-footer');
      const plugin = plugins.find(p => p.id === card.widget.plugin_id);
      const action = card.widget.action || plugin?.widget.actionLabel || t.openPlugin;
      footer.append(button(action, () => openWidgetForCard(card, plugin)));
      box.append(footer);
    }
    fragment.append(box);
  }
  fragment.append(...sketchLayer(scene.sketches, focusId, tour ? undefined : openStickerActions, sketchMode === 'eraser'));
  nodes.world.append(fragment);
  camera.restorePreview();
}

function renderBatchBar() {
  const cards = scene?.cards?.filter(card => selectedCards.has(card.id)) ?? [];
  batchBar.hidden = Boolean(tour || sketchMode) || cards.length === 0;
  if (batchBar.hidden) { batchBar.replaceChildren(); return; }
  const count = element('output', 'batch-count', t.selectedCards.replace('{count}', cards.length));
  const status = element('select', 'button');
  status.setAttribute('aria-label', t.status);
  const placeholder = element('option', '', t.status);
  placeholder.value = '';
  placeholder.disabled = true;
  status.append(placeholder, ...editableStatuses.map(tag => {
    const option = element('option', '', tagLabel(tag, locale));
    option.value = tag.name;
    return option;
  }));
  status.value = '';
  status.disabled = cards.some(card => pendingCards.has(card.id));
  status.addEventListener('change', () => saveCardBatch(cards, { status: status.value }));
  const controls = [
    ['left', t.alignLeft, 2], ['top', t.alignTop, 2], ['distribute', t.distributeCards, 3],
  ].map(([layout, label, minimum]) => {
    const control = button(label, () => saveCardBatch(cards, { layout }));
    control.disabled = status.disabled || cards.length < minimum;
    return control;
  });
  batchBar.replaceChildren(count, status, ...controls, button(t.clearSelection, clearCardSelection));
}

function clearCardSelection() {
  if (!selectedCards.size) return;
  selectedCards.clear();
  for (const box of nodes.world.querySelectorAll('.card.selected')) box.classList.remove('selected');
  renderBatchBar();
}

async function saveCardBatch(cards, action) {
  const originalScene = scene;
  try {
    const saved = await updateCardBatch(cards, action);
    if (saved?.changed && scene === originalScene) hint(t.batchSaved);
  } catch (error) {
    if (scene === originalScene) hint(error.status === 409 ? t.conflict : t.saveError);
  }
}

async function updateCardBatch(cards, action) {
  if (cards.some(card => pendingCards.has(card.id)) || !cards.every(card => scene?.cards.includes(card))) return;
  for (const card of cards) pendingCards.add(card.id);
  const originalScene = scene;
  const epoch = workspaceEpoch;
  renderBatchBar();
  try {
    const saved = await submitCardBatch(request, cards, action);
    if (saved) for (const card of cards) {
      const next = saved.cards.find(item => item.id === card.id);
      if (next) Object.assign(card, next);
    }
    if (saved && scene !== originalScene) await refreshCurrentBoard(originalScene.canvas.id, epoch);
    return saved;
  } finally {
    for (const card of cards) pendingCards.delete(card.id);
    if (page === 'board' && epoch === workspaceEpoch && currentCanvas() === originalScene.canvas.id) {
      renderBoard();
      if (drawer === 'outline') renderDrawer();
      if (drawer === 'reviews') { reviewScene = undefined; renderDrawer(); }
    }
  }
}

function setSketchMode(mode) {
  camera.cancelTouch();
  camera.cancelStroke();
  sketchMode = mode;
  nodes.viewport.dataset.sketchMode = mode;
  if (mode) setStickerPlacement(false);
}

function chooseSketchTool(mode) {
  setSketchMode(mode);
  renderBoard();
}

async function editSketches(edits, method) {
  const canvas = currentCanvas(), epoch = workspaceEpoch;
  try {
    for (const edit of edits) {
      if (workspaceEpoch !== epoch || currentCanvas() !== canvas) break;
      await request('/api/sketches', { canvas_id: canvas, ...edit }, method);
    }
  } catch { hint(t.saveError); }
  if (workspaceEpoch === epoch && currentCanvas() === canvas) await load(canvas);
}

const returnPill = button('← ' + t.jumpBack, returnToSource, 'button');
returnPill.id = 'jump-return-pill';
returnPill.hidden = true;
nodes.viewport.append(returnPill);
function updateReturn() {
  returnPill.hidden = !jumps.peek() || Boolean(tour || sketchMode);
  returnPill.title = jumps.peek()?.label || t.jumpBack;
}
function returnToSource() {
  const previous = jumps.pop();
  if (previous) camera.moveTo(previous, true);
  updateReturn();
}
document.addEventListener('click', event => {
  const pill = event.target.closest('.atlas-jump-pill');
  if (!pill || !scene || sketchMode) return;
  const target = resolveJump(scene, pill.dataset.atlasTarget);
  if (!target) { hint(t.jumpMissing); return; }
  if (pill.closest('.card-reader-sheet') && scene.cards.includes(target)) {
    openReader(target);
    return;
  }
  if (tour) exitTour();
  const sourceId = pill.closest('[data-card-id]')?.dataset.cardId;
  jumps.push(camera.get(), title(scene.cards.find(c => c.id === sourceId) || scene.canvas));
  closeSheet();
  page = 'board';
  drawer = '';
  filter = {};
  render();
  camera.focus(target, true);
  const box = nodes.world.querySelector('[data-card-id="' + CSS.escape(target.id) + '"], [data-region-id="' + CSS.escape(target.id) + '"]');
  box?.classList.add('jump-focus');
  nodes.viewport.focus({ preventScroll: true });
});
document.addEventListener('keydown', event => {
  if (page !== 'board' || returnPill.hidden || theaterOpen() || lightbox.isOpen || palette.isOpen || nodes.sheet.open ||
      event.target.closest('input,textarea,[contenteditable]')) return;
  if ((event.metaKey && event.key === '[') || (event.altKey && event.key === 'ArrowLeft')) {
    event.preventDefault();
    returnToSource();
  }
});
function setStickerPlacement(active) {
  if (active && sketchMode) chooseSketchTool('');
  placingSticker = active && Boolean(currentCanvas()) && page === 'board' && !tour;
  spotHint.hidden = !placingSticker;
  nodes.viewport.classList.toggle('placing-sticker', placingSticker);
  const control = nodes.filters.querySelector('[data-sticker-tool]');
  if (control) pressed(control, placingSticker);
  if (placingSticker) nodes.viewport.focus({ preventScroll: true });
}

function stickerPoint(event) {
  const viewport = nodes.viewport.getBoundingClientRect();
  return screenToWorld({ x: event.clientX - viewport.left, y: event.clientY - viewport.top }, camera.get());
}

function openTextSticker(point) {
  const canvasId = currentCanvas();
  const epoch = workspaceEpoch;
  if (!canvasId) return;
  setStickerPlacement(false);
  const form = element('form', 'sheet-body form');
  const input = element('textarea');
  input.rows = 3;
  input.required = true;
  const submit = button(t.addSticker, null, 'button primary');
  submit.type = 'submit';
  form.append(field(t.stickerText, input), submit);
  const message = formMessage(form, '');
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (!input.value.trim()) { input.focus(); return; }
    if (submit.disabled) return;
    submit.disabled = true;
    try {
      const sticker = await addTextSticker(request, canvasId, input.value, point);
      if (nodes.sheet.contains(form)) closeSheet();
      if (epoch === workspaceEpoch && canvasId === currentCanvas()) {
        focusId = sticker.id;
        await load(canvasId);
      }
    } catch { message.textContent = t.saveError; submit.disabled = false; }
  });
  openSheet(t.newSticker, form);
  input.focus();
}

function openStickerActions(sticker) {
  const canvasId = currentCanvas();
  const epoch = workspaceEpoch;
  if (!canvasId) return;
  const body = element('div', 'sheet-body form');
  const remove = button(t.deleteSticker, async () => {
    remove.disabled = true;
    try {
      await deleteTextSticker(request, canvasId, sticker.id);
      if (nodes.sheet.contains(body)) closeSheet();
      if (epoch === workspaceEpoch && canvasId === currentCanvas()) {
        if (focusId === sticker.id) focusId = '';
        await load(canvasId);
      }
    } catch { message.textContent = t.saveError; remove.disabled = false; }
  });
  body.append(element('p', 'sticker-contents', sticker.text), remove);
  const message = formMessage(body, '');
  openSheet(t.stickerText, body);
}

nodes.viewport.addEventListener('click', event => {
  if (!currentCanvas() || tour || event.target.closest('.batch-bar, .card-copy-btn, .card-copy-manual')) return;
  if (placingSticker && event.detail) {
    event.preventDefault();
    event.stopPropagation();
    openTextSticker(stickerPoint(event));
    return;
  }
  const box = event.target.closest('.card');
  if (event.shiftKey && box) {
    event.preventDefault();
    event.stopPropagation();
    selectedCards = toggleCardSelection(selectedCards, box.dataset.cardId);
    box.classList.toggle('selected', selectedCards.has(box.dataset.cardId));
    renderBatchBar();
  } else if (!event.target.closest('.card, .sketch-text, button, a')) clearCardSelection();
}, true);

nodes.viewport.addEventListener('contextmenu', event => {
  if (!currentCanvas() || tour || sketchMode || event.target.closest('.sketch-text, .card, .batch-bar, button, a')) return;
  event.preventDefault();
  if (event.pointerType !== 'touch' && !event.sourceCapabilities?.firesTouchEvents) openTextSticker(stickerPoint(event));
});

function cardContents(container, card, full) {
  const renderPart = (source, refs) => full
    ? markdown(source, t.assetUnavailable, refs, 0, { copyCode: copyText, labels: t })
    : markdown(source, t.assetUnavailable, refs);
  const image = card.reader_state.image_asset ||
    (card.reader_state.presentation === 'image_card' ? card.original_asset_sha256 : null);
  if (image) container.append(imageElement(image, title(card), t.assetUnavailable));
  const [question, body, ocr] = cardReadingParts(card);
  if (full && question) container.append(renderPart(question));
  if (body) {
    const source = full ? body : body.slice(0, 18000);
    container.append(renderPart(source, card.image_refs ?? {}));
  }
  if (full && ocr) container.append(renderPart(ocr));
  if (full && card.original_asset_sha256) {
    const link = element('a', 'button', t.download);
    link.href = assetUrl(card.original_asset_sha256);
    link.download = card.document_kind === 'pdf' ? 'document.pdf' : 'attachment';
    container.append(link);
  }
  if (full) return [question, body, ocr].join('\n\n');
}

function reviewButton(count, fn) {
  const control = button(String(count), fn, 'review-count');
  control.setAttribute('aria-label', t.unresolved + ' · ' + count);
  return control;
}

function setReaderLocation(cardId) {
  if (cardId && previousReaderHash === undefined) {
    previousReaderHash = readerLocation(location.hash) ? '' : location.hash;
  }
  if (previousReaderHash === undefined) return;
  const hash = cardId ? '#' + new URLSearchParams({ reader: cardId, canvas: currentCanvas() }) : previousReaderHash;
  if (!cardId) previousReaderHash = undefined;
  if (location.hash !== hash) history.replaceState(history.state, '', location.href.split('#')[0] + hash);
}

let detachWikiLinks;
let dismissSheet = closeSheet;
function clearSheetEditor() {
  dismissSheet = closeSheet;
  refreshOpenReader = undefined;
  detachReaderSwipe?.();
  detachReaderSwipe = undefined;
  progressTracker?.destroy();
  progressTracker = undefined;
  clearReaderToc(readerToc);
  readerToc.remove();
  nodes.sheet.onkeydown = null;
  detachWikiLinks?.();
  detachWikiLinks = undefined;
}

function openSheet(label, body, { widget = false, readerId, readingMeta, readerActions, onCancel } = {}) {
  pauseTour();
  clearSheetEditor();
  dismissSheet = onCancel ?? closeSheet;
  setReaderLocation(readerId);
  if (currentWidget?.presentation === 'sheet') closeWidget();
  camera.cancelStroke();
  camera.cancelTouch();
  stopOtherAudio(null);
  const heading = element('header', 'sheet-head');
  const name = element('h2', '', label);
  name.id = 'sheet-label';
  if (readingMeta || readerActions) {
    const headerText = element('div', 'reader-header-text');
    headerText.append(name);
    if (readingMeta) headerText.append(readingMeta);
    heading.append(headerText);
  } else heading.append(name);
  if (widget) heading.append(appearanceSelect());
  const close = icon('×', onCancel ? t.cancel : t.close, dismissSheet);
  if (readerActions) {
    readerActions.append(close);
    heading.append(readerActions);
  } else heading.append(close);
  nodes.sheet.classList.remove('template-sheet', 'card-reader-sheet', 'focus-mode');
  nodes.sheet.classList.toggle('widget', widget);
  nodes.sheet.setAttribute('aria-labelledby', name.id);
  nodes.sheet.replaceChildren(heading, body);
  if (!nodes.sheet.open) nodes.sheet.showModal();
  return name;
}

function openShortcuts() { openSheet(t.shortcuts, renderShortcutsSheet(t)); }

function shortcutsButton() {
  const control = icon('?', t.shortcuts, openShortcuts);
  control.setAttribute('aria-haspopup', 'dialog');
  control.setAttribute('aria-keyshortcuts', '?');
  return control;
}

function closeSheet() { if (nodes.sheet.open) nodes.sheet.close(); }
nodes.sheet.addEventListener('cancel', event => {
  if (dismissSheet === closeSheet || event.defaultPrevented) return;
  event.preventDefault();
  dismissSheet();
});
nodes.sheet.addEventListener('close', () => {
  if (nodes.sheet.open) return;
  clearSheetEditor();
  setReaderLocation();
  if (currentWidget?.presentation === 'sheet') closeWidget();
  for (const audio of nodes.sheet.querySelectorAll('audio')) audio.pause();
  nodes.sheet.replaceChildren();
});

async function moveCard(card, position) {
  const focused = document.activeElement?.dataset.placementId === card.id;
  const original = { x: card.x, y: card.y };
  const originalScene = scene;
  pendingCards.add(card.id);
  Object.assign(card, position);
  renderBoard();
  if (focused) focusMoveHandle(card);
  try {
    const saved = await request('/api/cards/move', { id: card.id, ...position, layout_revision: card.layout_revision });
    Object.assign(card, saved);
  } catch (error) {
    Object.assign(card, original);
    hint(error.status === 409 ? t.conflict : t.saveError);
  } finally {
    pendingCards.delete(card.id);
    if (page === 'board' && scene === originalScene) {
      const keepFocus = focused && document.activeElement?.dataset.placementId === card.id;
      renderBoard();
      if (drawer === 'outline') renderDrawer();
      if (keepFocus) focusMoveHandle(card);
    }
  }
}

function focusMoveHandle(card) {
  nodes.world.querySelector(`[data-placement-id="${CSS.escape(card.id)}"]`)?.focus({ preventScroll: true });
}

function openCapture() {
  const canvas = currentCanvas();
  const epoch = workspaceEpoch;
  if (!canvas) return;
  if (tour) exitTour();
  setStickerPlacement(false);
  const viewportCenter = screenToWorld({ x: nodes.viewport.clientWidth / 2, y: nodes.viewport.clientHeight / 2 }, camera.get());
  detachWikiLinks = openQuickCaptureSheet({
    board: scene, viewportCenter, copy: t, openSheet, onClose: closeSheet, rememberedRegions: captureRegions,
    onSubmit: async payload => {
      const card = await request('/api/cards/create', payload);
      if (canvas !== currentCanvas() || epoch !== workspaceEpoch) return;
      filter = {};
      focusId = card.id;
      await load(canvas);
      if (focusId === card.id && currentCanvas() === canvas) camera.focus(card, true);
    },
  });
}

function openSticky(point) {
  const canvasId = currentCanvas();
  if (!canvasId) return;
  const form = element('form', 'sheet-body form');
  const name = element('input');
  name.required = true;
  name.maxLength = 240;
  const body = element('textarea');
  body.maxLength = 262144;
  const submit = button(t.create, null, 'button primary');
  submit.type = 'submit';
  form.append(field(t.title, name), field(t.body, body), submit);
  const status = formMessage(form, '');
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (!name.value.trim()) { name.focus(); return; }
    submit.disabled = true;
    const { x, y, zoom } = camera.get();
    try {
      const card = await request('/api/cards/create', { canvas_id: canvasId, title: name.value, body: body.value,
        x: point?.x ?? (nodes.viewport.clientWidth / 2 - x) / zoom - 127,
        y: point?.y ?? (nodes.viewport.clientHeight / 2 - y) / zoom - 68 });
      if (nodes.sheet.contains(form)) closeSheet();
      if (canvasId === currentCanvas()) {
        filter = {};
        focusId = card.id;
        await load(canvasId);
      }
    } catch { status.textContent = t.saveError; submit.disabled = false; }
  });
  openSheet(t.newSticky, form);
}

function startTour(regionId) {
  regionId = typeof regionId === 'string' ? regionId : null;
  const stops = regionId ? regionTour(scene, regionId) : tourStops(scene);
  if (!stops.length || tour) return;
  setStickerPlacement(false);
  setSketchMode('');
  tour = { stops, regionId, index: 0, camera: camera.get(), drawer };
  drawer = '';
  render();
  showTourStop();
  tourExit.focus({ preventScroll: true });
}

function exitTour() {
  if (!tour) return;
  pauseTour();
  const saved = tour;
  tour = null;
  drawer = saved.drawer;
  tourControls.hidden = true;
  camera.set(saved.camera);
  render();
  tourButton.focus({ preventScroll: true });
}

function showTourStop() {
  const { stops, index } = tour;
  const stop = stops[index];
  tourControls.hidden = false;
  tourPrevious.disabled = index === 0;
  tourNext.disabled = index === stops.length - 1;
  if (tourNext.disabled) pauseTour();
  else renderTourAutoplay();
  tourText.textContent = t.tourPosition.replace('{stop}', index + 1).replace('{total}', stops.length) + ' · ' + title(stop);
  camera.focus(stop, true);
}

function renderTourAutoplay() {
  const playing = tour.timer != null;
  const label = playing ? t.tourPause : t.tourAutoplay;
  tourAutoplay.hidden = tour.stops.length < 2;
  tourAutoplay.disabled = tour.index === tour.stops.length - 1;
  pressed(tourAutoplay, playing);
  tourAutoplay.setAttribute('aria-label', label);
  tourAutoplay.title = label;
}

function pauseTour() {
  if (!tour) return;
  clearInterval(tour.timer);
  tour.timer = undefined;
  renderTourAutoplay();
}

function isModalOpen() {
  return nodes.sheet.open || palette.isOpen || theaterOpen() || lightbox.isOpen || document.querySelector('dialog[open]');
}

function toggleTourAutoplay() {
  if (!tour || tourAutoplay.disabled || isModalOpen()) return;
  if (tour.timer != null) { pauseTour(); return; }
  tour.timer = setInterval(() => {
    if (isModalOpen()) pauseTour();
    else stepTour(1, true);
  }, 5000);
  renderTourAutoplay();
}

function stepTour(change, automatic = false) {
  if (!automatic) pauseTour();
  const next = tourIndex(tour.index, change, tour.stops.length);
  if (tour.index === next) return;
  tour.index = next;
  showTourStop();
}

function openCardEditor(card) {
  const revision = card.content_revision;
  const epoch = workspaceEpoch;
  const canvas = currentCanvas();
  const form = element('form', 'sheet-body form');
  const name = element('input');
  name.value = card.title ?? '';
  name.required = true;
  name.maxLength = 240;
  const body = element('textarea');
  body.rows = 10;
  body.value = card.saved_markdown;
  const save = button(t.saveCard, null, 'button primary');
  save.type = 'submit';
  save.setAttribute('aria-keyshortcuts', 'Meta+Enter Control+Enter');
  body.addEventListener('keydown', event => {
    if (event.key !== 'Enter' || !(event.metaKey || event.ctrlKey) || event.shiftKey || event.altKey ||
        event.defaultPrevented || event.isComposing || event.keyCode === 229) return;
    event.preventDefault();
    if (!save.disabled && !event.repeat) form.requestSubmit(save);
  });
  form.append(field(t.title, name), field(t.body, body), save);
  const status = formMessage(form, '');
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (save.disabled) return;
    if (!name.value.trim()) { name.focus(); return; }
    save.disabled = name.readOnly = body.readOnly = true;
    try {
      const saved = await request('/api/cards/content', { id: card.id, title: name.value,
        body_markdown: body.value, expected_revision: revision });
      if (epoch !== workspaceEpoch || currentCanvas() !== canvas) return;
      await load(canvas);
      if (epoch === workspaceEpoch && nodes.sheet.open && nodes.sheet.contains(form)) openReader(saved);
    } catch (error) {
      status.textContent = error.status === 409 ? t.conflict : t.saveError;
      save.disabled = name.readOnly = body.readOnly = false;
      if (error.status === 409 && epoch === workspaceEpoch && currentCanvas() === canvas) await load(canvas);
    }
  });
  openSheet(t.editCard, form, {
    readerId: card.id, readingMeta: createLiveReadingMeta(body, locale),
    onCancel: () => {
      const current = epoch === workspaceEpoch && currentCanvas() === canvas && scene.cards.find(item => item.id === card.id);
      if (current && !save.disabled) openReader(current);
      else closeSheet();
    },
  });
  detachWikiLinks = attachWikiLinkAutocomplete(body, () => currentCanvas() === canvas ? scene : null, t);
  body.focus();
}

function readerFontActions(body) {
  const actions = element('div', 'reader-header-actions');
  const smaller = button('A−', () => step(-1, smaller, larger), 'reader-font-dec');
  const larger = button('A+', () => step(1, larger, smaller), 'reader-font-inc');
  for (const [control, label] of [[smaller, t.readerSmallerText], [larger, t.readerLargerText]]) {
    control.setAttribute('aria-label', label);
    control.title = label;
  }
  function apply() {
    body.style.setProperty('--reader-font-scale', String(readerScales[readerScaleStep]));
    smaller.disabled = readerScaleStep === 0;
    larger.disabled = readerScaleStep === readerScales.length - 1;
  }
  function step(offset, control, other) {
    if (control.disabled) return;
    const hadFocus = document.activeElement === control;
    readerScaleStep += offset;
    apply();
    if (hadFocus && control.disabled) other.focus({ preventScroll: true });
    saveReaderScale(readerScales[readerScaleStep]);
    progressTracker?.update();
  }
  apply();
  actions.append(smaller, larger);
  return actions;
}

function openReader(card) {
  const body = element('div', 'reader-content');
  const toolbar = element('div', 'reader-toolbar');
  toolbar.append(button(t.add, () => openMarkForm(card)));
  let edit;
  if (card.content_id && card.draft == null) {
    edit = button(t.editCard, () => openCardEditor(card));
    edit.setAttribute('aria-keyshortcuts', 'E');
    toolbar.append(edit);
  }
  const copyNote = button(t.copyObsidian);
  copyNote.setAttribute('aria-keyshortcuts', 'C');
  const feedback = element('div', 'note-copy-feedback');
  const linkFeedback = element('div', 'note-copy-feedback card-wikilink-feedback');
  bindCardNoteCopy(copyNote, feedback, card.id, t, request);
  toolbar.append(copyNote, cardWikiLinkButton(card, scene, linkFeedback, t), readerLocate, readerFocus);
  if (card.widget) toolbar.append(button(t.openPlugin, () => openWidgetForCard(card, plugins.find(p => p.id === card.widget.plugin_id))));
  const epoch = workspaceEpoch;
  const canvas = currentCanvas();
  const refreshReaderBoard = () => refreshCurrentBoard(canvas, epoch);
  const strip = renderReaderStatusStrip({
    locale,
    getCard: () => epoch === workspaceEpoch && currentCanvas() === canvas && scene?.cards.find(item => item.id === card.id),
    isPending: id => pendingCards.has(id),
    save: (current, action) => updateCardBatch([current], action),
    reload: refreshReaderBoard,
    closeReader: closeSheet,
    spotlightTag: spotlightBoardTag,
  });
  body.append(strip.root, toolbar, feedback, linkFeedback);
  const content = element('div');
  const readingMeta = createReadingMeta(cardContents(content, card, true), locale);
  body.append(content);
  const layout = element('div', 'sheet-body card-reader');
  const isCurrent = () => epoch === workspaceEpoch && canvas === currentCanvas() &&
    nodes.sheet.open && nodes.sheet.contains(layout);
  let pager;
  let editingLink = false;
  const links = cardLinks({
    cardId: card.id, cardTitle: card.title, request, text: linkText,
    labels: { ...t, searchLoading: searchText.loading, searchFailed: searchText.failed,
      invalidLink: locale === 'zh' ? '请选择两张内容不同且已保存的卡片。' : 'Choose two saved cards with different content.' },
    locate: (id, canvasId) => {
      drawer = '';
      filter = {};
      return locate(id, canvasId, true);
    },
    onChange: refreshReaderBoard,
    isCurrent,
    onEditingChange: editing => {
      editingLink = editing;
      pager?.setEditing(editing);
      if (isCurrent()) progressTracker?.setEditing(editing);
    },
  });
  toolbar.append(button(linkText.title, () => {
    links.root.scrollIntoView({ block: 'start' });
    links.root.focus({ preventScroll: true });
  }, 'button reader-links-shortcut'));
  layout.dataset.cardId = card.id;
  layout.append(body, links.root);
  const readerActions = readerFontActions(body);
  const copy = cardCopyButton(card, nodes.sheet);
  if (copy) readerActions.prepend(copy);
  const heading = openSheet(title(card), layout, { readerId: card.id, readingMeta, readerActions });
  if (canvas) {
    const recent = recentCardIds.get(canvas) ?? [];
    recentCardIds.set(canvas, [card.id, ...recent.filter(id => id !== card.id)].slice(0, 5));
  }
  layout.before(readerProgress);
  layout.after(readerBackToTop);
  content.before(readerToc);
  if ([...inlineJumps(title(card))].length) {
    heading.replaceChildren();
    heading.dataset.cardId = card.id;
    inline(heading, title(card), t.assetUnavailable);
  }
  heading.tabIndex = -1;
  heading.focus({ preventScroll: true });
  nodes.sheet.classList.add('card-reader-sheet');
  syncReaderFocus();
  let pagerScene;
  refreshOpenReader = () => {
    strip.refresh();
    if (pagerScene === scene) return;
    pagerScene = scene;
    const hadFocus = pager?.root.contains(document.activeElement);
    pager?.root.remove();
    pager = renderReaderPager(isCurrent() ? readerReadingSequence(scene, card.id) : null, {
      copy: t,
      onNavigate: adjacent => { if (isCurrent() && !editingLink) openReader(adjacent); },
    });
    if (pager) {
      pager.setEditing(editingLink);
      nodes.sheet.append(pager.root);
    }
    if (hadFocus) heading.focus({ preventScroll: true });
  };
  refreshOpenReader();
  layout.scrollTop = 0;
  renderReaderToc(readerToc, content, t.readerToc, layout);
  progressTracker = createReaderProgressTracker(layout, readerProgress, readerBackToTop);
  detachReaderSwipe = createReaderSwipeController(layout, {
    isEditing: () => editingLink || !isCurrent(),
    onNavigate: direction => pager?.turnPage(direction),
  });
  nodes.sheet.onkeydown = event => {
    const key = event.key.toLowerCase();
    if (!['g', 'e', 't', 'c'].includes(key)) return pager?.handleKey(event);
    if (key === 'e' && (!edit || editingLink)) return;
    if (!isCurrent() || event.defaultPrevented || event.repeat || event.isComposing || event.keyCode === 229 ||
        event.ctrlKey || event.metaKey || event.altKey || event.target.isContentEditable ||
        event.target.closest('input, textarea, select, [contenteditable]')) return;
    if (key === 't' || key === 'c') {
      if (editingLink || event.shiftKey || palette.isOpen || lightbox.isOpen || theaterOpen() ||
          [...document.querySelectorAll('dialog[open]')].some(dialog => dialog !== nodes.sheet)) return;
      if (key === 't' ? !(layout.scrollTop > 0) : copyNote.disabled) return;
      event.preventDefault();
      if (key === 't') progressTracker.scrollToTop();
      else copyNote.click();
      return;
    }
    event.preventDefault();
    (key === 'e' ? edit : readerLocate).click();
  };
  void links.load();
}

async function saveStatus(card, tag) {
  if (pendingCards.has(card.id)) return false;
  pendingCards.add(card.id);
  const previous = card.tags;
  card.tags = applyTag(card.tags, tag);
  reviewPanel?.updateStatuses(scene.cards);
  renderBoard();
  try {
    const saved = await request('/api/tags', { id: card.id, status: tag.name, layout_revision: card.layout_revision });
    card.tags = saved.tags;
    card.reader_state.tags = saved.tags;
    card.layout_revision = saved.layout_revision;
    return true;
  } catch (error) {
    card.tags = previous;
    hint(error.status === 409 ? t.conflict : t.saveError);
    return false;
  } finally {
    pendingCards.delete(card.id);
    if (page === 'board') {
      renderBoard();
      if (scene) reviewPanel?.updateStatuses(scene.cards);
      if (drawer === 'outline') renderDrawer();
    }
  }
}

function openReviewTarget(item, markId) {
  const body = element('div', 'sheet-body');
  const marks = scene.marks.filter(mark => mark.target_id === item.id && (!markId || mark.id === markId));
  const stickers = markId ? [] : scene.sketch_annotations.filter(sticker => sticker.target_card_id === item.id);
  body.append(button(t.add, () => openMarkForm(item), 'button primary'));
  body.append(reviewsContent(marks, stickers, false));
  openSheet(title(item), body);
}

function openMarkForm(item) {
  const body = element('div', 'sheet-body');
  const form = element('form', 'form');
  const kind = element('select');
  for (const key of markKinds) { const option = element('option', '', t[key]); option.value = key; kind.append(option); }
  const note = element('textarea');
  note.required = true;
  note.maxLength = 8192;
  const submit = button(t.add, null, 'button primary');
  submit.type = 'submit';
  form.append(field(t.kind, kind), field(t.note, note), submit);
  const error = formMessage(form, '');
  form.addEventListener('submit', async event => {
    event.preventDefault();
    submit.disabled = true;
    try {
      await request('/api/marks', { target_id: item.id, kind: kind.value, note: note.value });
      closeSheet();
      await load(currentCanvas());
    } catch { error.textContent = t.saveError; submit.disabled = false; }
  });
  body.append(form);
  openSheet(t.add + ' · ' + title(item), body);
}

function openResolve(mark) {
  const body = element('div', 'sheet-body');
  const form = element('form', 'form');
  const text = element('textarea');
  text.maxLength = 8192;
  text.value = mark.resolution || '';
  const submit = button(t.resolve, null, 'button primary');
  submit.type = 'submit';
  form.append(field(t.resolution, text), submit);
  const error = formMessage(form, '');
  form.addEventListener('submit', async event => {
    event.preventDefault();
    submit.disabled = true;
    try {
      await request('/api/marks/resolve', { id: mark.id, resolution: text.value });
      closeSheet();
      await load(currentCanvas());
    } catch { error.textContent = t.saveError; submit.disabled = false; }
  });
  body.append(form);
  openSheet(t.resolve + ' · ' + mark.target_title, body);
}

async function locate(id, canvasId, animate = false, { readCard = false } = {}) {
  closeSheet();
  if (tour) exitTour();
  page = 'board';
  if (canvasId && canvasId !== currentCanvas()) {
    await load(canvasId);
    if (canvasId !== currentCanvas()) return;
  }
  focusId = id;
  render();
  const item = [...(scene?.cards ?? []), ...(scene?.regions ?? []), ...(scene?.sketch_annotations ?? [])].find(entry => entry.id === id);
  if (item) {
    if (animate) nodes.viewport.focus({ preventScroll: true });
    const canvas = currentCanvas();
    requestAnimationFrame(() => {
      if (canvas === currentCanvas() && focusId === id) camera.focus(item, animate);
    });
    if (readCard && scene.cards.includes(item)) openReader(item);
  }
  return item;
}

function reviewsContent(marks, stickers, controls) {
  const root = element('div');
  if (!marks.length && !stickers.length) {
    root.append(element('p', 'empty', t.noMarks));
    return root;
  }
  if (controls && marks.length) {
    const switches = element('div', 'list-tabs');
    ['all', 'unresolved', 'resolved'].forEach(key => switches.append(pressed(button(t[key], () => { markFilter = key; render(); }, 'pill'), key === markFilter)));
    root.append(switches);
  }
  const visible = marks.filter(mark => !controls || markFilter === 'all' || mark.resolved === (markFilter === 'resolved'));
  if (marks.length) root.append(element('h3', '', t.reviews));
  const list = element('div', 'list');
  for (const mark of visible) {
    const row = element('article', 'record');
    row.append(element('strong', '', mark.target_title), element('span', 'tag ' + (mark.resolved ? 'sage' : 'terracotta'),
      t[mark.kind] + ' · ' + t[mark.resolved ? 'resolved' : 'unresolved']), element('p', '', mark.note));
    if (mark.resolution) row.append(element('p', '', mark.resolution));
    row.append(button(t.focus, () => locate(mark.target_id, mark.canvas_id)));
    if (!mark.resolved) row.append(button(t.resolve, () => openResolve(mark)));
    list.append(row);
  }
  root.append(list);
  if (stickers.length) {
    root.append(element('h3', '', t.stickers));
    const list = element('div', 'list');
    for (const sticker of stickers) {
      const row = element('article', 'record');
      row.append(element('p', '', sticker.text), element('small', '', [sticker.target_card_title || sticker.region_title,
        `(${sticker.x}, ${sticker.y})`].filter(Boolean).join(' · ')));
      row.append(element('br'), button(t.focus, () => locate(sticker.id, currentCanvas())));
      list.append(row);
    }
    root.append(list);
  }
  return root;
}

function openHistory(toggle = true) {
  if (toggle !== false && drawer === 'history' && page === 'board') drawer = '';
  else {
    if (tour) exitTour();
    page = 'board';
    drawer = 'history';
    const epoch = workspaceEpoch;
    const isCurrent = () => epoch === workspaceEpoch;
    historyPanel = historyDrawer({
      request, button, t, locale, isCurrent,
      locate: (id, canvas) => {
        if (!isCurrent() || drawer !== 'history' || canvas !== currentCanvas()) return;
        drawer = '';
        filter = {};
        void locate(id, canvas, true);
      },
      refreshBoard: () => isCurrent() && load(currentCanvas(), { fallback: true }),
    });
  }
  render();
}

function openTemplates() {
  const epoch = workspaceEpoch;
  const form = templatePicker({
    request, button, t, locale, isCurrent: () => epoch === workspaceEpoch,
    created: async (id, picker) => {
      if (epoch !== workspaceEpoch) return;
      if (nodes.sheet.contains(picker)) closeSheet();
      if (tour) exitTour();
      page = 'board';
      drawer = '';
      await load(id, { animate: true });
    },
  });
  openSheet(t.fromTemplate, form);
  nodes.sheet.classList.add('template-sheet');
}

function toggleReviews(toggle = true) {
  const closing = toggle !== false && page === 'board' && drawer === 'reviews';
  if (tour) exitTour();
  drawer = closing ? '' : 'reviews';
  page = 'board';
  render();
  if (drawer === 'reviews') reviewPanel.root.querySelector('button')?.focus();
  else nodes['header-actions'].querySelector(narrowHeader.matches ? '.header-more summary' : '[data-review-toggle]')?.focus();
}

async function locateReview(id, canvas) {
  if (matchMedia('(max-width: 839px)').matches) drawer = '';
  await locate(id, canvas, true);
}

async function openReviewAnchor(mark) {
  await locateReview(mark.target_id, mark.canvas_id);
  const card = scene?.cards.find(card => card.id === mark.target_id);
  const plugin = plugins.find(plugin => plugin.id === card?.widget?.plugin_id);
  if (plugin) launchWidget(plugin, card, 'sheet', mark.anchor);
  else hint(t.missingPlugin);
}

function toggleOutline() {
  if (tour) exitTour();
  drawer = drawer === 'outline' ? '' : 'outline';
  render();
  if (drawer) nodes.drawer.querySelector(narrowHeader.matches ? '.drawer-head button' : '.outline-filter')?.focus();
  else outlineButton.focus();
}

function locateBoardItem(id, options) {
  filter = {};
  if (narrowHeader.matches) drawer = '';
  void locate(id, currentCanvas(), true, options);
}

function renderDrawer() {
  const head = element('header', 'drawer-head');
  const titles = { history: t.history, pupu: t.pupu, outline: t.outline, reviews: t.reviewHealth };
  head.append(element('h2', '', titles[drawer]),
    icon('×', t.close, () => {
      if (drawer === 'reviews') toggleReviews();
      else if (drawer === 'outline') toggleOutline();
      else { drawer = ''; render(); }
    }));
  if (drawer === 'outline') {
    const previous = nodes.drawer.querySelector('.board-outline');
    const input = previous?.querySelector('input');
    const toggle = previous?.querySelector('.outline-review-toggle');
    const sameCanvas = previous?.dataset.canvasId === currentCanvas();
    const board = scene;
    const panel = renderBoardOutline(board, {
      copy: t, activeId: focusId, onJumpRegion: locateBoardItem,
      onJumpCard: id => locateBoardItem(id, { readCard: true }),
      onStartRegionTour: startTour, initialFilter: sameCanvas ? input?.value : '',
      onSpotlightRegion: region => {
        drawer = '';
        filter = { region };
        if (sketchMode) setSketchMode('');
        render();
        focusSpotlightControl('region');
      },
      onCopyRegion: (markdown, trigger) => copyBoardMarkdown(
        () => scene === board && (!boardLoad || boardLoad.id === board?.canvas?.id) &&
          drawer === 'outline' && !nodes.drawer.hidden && nodes.drawer.contains(trigger),
        markdown, t.copyRegionMarkdown, t.copyMarkdownManually, trigger),
      onlyOpenReviews: sameCanvas && toggle?.getAttribute('aria-pressed') === 'true',
    });
    panel.dataset.canvasId = currentCanvas();
    const typing = input && input === document.activeElement;
    const toggleFocused = toggle && toggle === document.activeElement;
    nodes.drawer.replaceChildren(head, panel);
    if (typing) panel.querySelector('input').focus({ preventScroll: true });
    if (toggleFocused) (panel.querySelector('.outline-review-toggle') ?? panel.querySelector('input')).focus({ preventScroll: true });
    return;
  }
  if (drawer === 'history') {
    historyPanel.setBoard(scene);
    nodes.drawer.replaceChildren(head, historyPanel.root);
    return;
  }
  if (drawer === 'reviews') {
    reviewPanel ??= reviewHub({
      t, locale, button, request, locate: locateReview, boardTitle: () => scene?.canvas?.title,
      onSpotlightStatus: status => {
        drawer = '';
        filter = { status };
        if (sketchMode) setSketchMode('');
        render();
        focusSpotlightControl(status);
      },
      isCurrentCanvas: id => id === currentCanvas() && (!boardLoad || boardLoad.id === id),
      openAnchor: openReviewAnchor,
      hasAnchor: mark => scene?.cards.some(card => card.id === mark.target_id && card.widget),
      finalize: (item, tag) => {
        const card = scene?.cards.find(card => card.id === item.id);
        return card && saveStatus(card, tag);
      },
      refreshBoard: id => page === 'board' && currentCanvas() === id && load(id),
    });
    if (nodes.drawer.lastChild !== reviewPanel.root) nodes.drawer.replaceChildren(head, reviewPanel.root);
    if (reviewScene !== scene) {
      reviewScene = scene;
      reviewPanel.setBoard(scene);
      void reviewPanel.refresh(currentCanvas());
    }
    return;
  }
  const switches = element('div', 'drawer-switch');
  switches.append(pressed(button(t.pupu, () => { drawer = 'pupu'; render(); }, 'pill'), drawer === 'pupu'),
    button(t.reviewHealth, toggleReviews, 'pill'));
  nodes.drawer.replaceChildren(head, switches);
  renderPupu();
}

function resetPupu(history = false) {
  pupuHistory = history;
  thread = null;
  pupuDraft = '';
  pupuError = '';
}

function threadPath(canvas, id) {
  return `/api/thread?canvas=${encodeURIComponent(canvas)}&id=${encodeURIComponent(id)}`;
}

function refreshPupu() {
  if (page === 'board' && drawer === 'pupu') renderDrawer();
}

function renderPupu() {
  const pending = pupuSaves.get(currentCanvas());
  const threads = scene?.pupu_threads ?? [];
  const options = element('div', 'list-tabs');
  const history = pressed(button(t.thread, () => { resetPupu(!pupuHistory); renderDrawer(); }), pupuHistory);
  const fresh = button(t.newThread, () => { resetPupu(); renderDrawer(); });
  const settings = button(t.providerSettings, openProviderSettings);
  history.disabled = fresh.disabled = Boolean(pupuBusy || pending);
  options.append(history, fresh, settings);
  nodes.drawer.append(options);
  if (pupuHistory && !thread && !pending) {
    const list = element('div', 'thread-list');
    for (const summary of threads) {
      const control = button(summary.title || t.untitled, () => selectThread(summary));
      control.disabled = pupuBusy;
      list.append(control);
    }
    nodes.drawer.append(threads.length ? list : element('p', 'empty', t.noThreads));
  }
  const record = pending?.record ?? thread?.record;
  if (record) {
    const list = element('div', 'list pupu-messages');
    for (const message of record.messages ?? []) {
      const bubble = element('article', 'record');
      bubble.append(element('strong', '', message.user ? t.you : t.pupu), markdown(message.text, t.assetUnavailable));
      list.append(bubble);
    }
    nodes.drawer.append(list);
    if (thread && !pending) {
      const remove = button(t.deleteThread, confirmThreadDeletion);
      remove.disabled = pupuBusy;
      nodes.drawer.append(remove);
    }
  }
  const provider = readProvider(localStorage);
  if (!pending && (!provider.baseUrl || !provider.model || (pupuHistory && !thread?.record.summary))) {
    if (pupuError) nodes.drawer.append(element('p', 'form-message', pupuError));
    return;
  }
  const form = element('form', 'form pupu-compose');
  const question = element('textarea');
  question.required = !pending;
  question.maxLength = 8192;
  question.rows = 3;
  question.value = pupuDraft;
  question.disabled = Boolean(pupuBusy || pending);
  question.addEventListener('input', () => { pupuDraft = question.value; });
  const submit = button(pending ? t.retrySave : t.send, null, 'button primary');
  submit.type = 'submit';
  submit.disabled = pupuBusy;
  if (!pending) form.append(field(t.questionLabel, question));
  form.append(submit);
  formMessage(form, pupuError || (pupuWaiting ? t.answerPending : ''));
  form.addEventListener('submit', event => {
    event.preventDefault();
    sendPupu(pending ? null : question.value.trim(), provider);
  });
  nodes.drawer.append(form);
}

async function selectThread(summary) {
  if (pupuBusy) return;
  const canvas = currentCanvas();
  const epoch = workspaceEpoch;
  pupuBusy = true;
  pupuError = '';
  refreshPupu();
  try {
    const record = await request(threadPath(canvas, summary.id));
    if (epoch === workspaceEpoch && currentCanvas() === canvas) thread = { id: summary.id, record };
  } catch { pupuError = t.connectionError; }
  finally { pupuBusy = false; refreshPupu(); }
}

function confirmThreadDeletion() {
  const selected = thread;
  const canvas = currentCanvas();
  const epoch = workspaceEpoch;
  const body = element('div', 'sheet-body');
  const remove = button(t.deleteThread, async () => {
    remove.disabled = true;
    pupuBusy = true;
    try {
      const index = await request('/api/thread', { canvas_id: canvas, id: selected.id }, 'DELETE');
      if (epoch === workspaceEpoch && canvas === currentCanvas()) {
        scene.pupu_threads = index;
        resetPupu(true);
      }
      closeSheet();
    } catch { hint(t.saveError); remove.disabled = false; }
    finally { pupuBusy = false; refreshPupu(); }
  }, 'button primary');
  body.append(element('p', '', t.deleteThreadNotice), remove);
  openSheet(t.confirmThread, body);
}

function openProviderSettings() {
  const provider = readProvider(localStorage);
  const form = element('form', 'sheet-body form');
  const endpoint = element('input');
  endpoint.type = 'url';
  endpoint.placeholder = 'https://api.openai.com/v1';
  endpoint.required = true;
  endpoint.value = provider.baseUrl ?? '';
  const key = element('input');
  key.type = 'password';
  key.autocomplete = 'off';
  key.value = provider.apiKey ?? '';
  const model = element('input');
  model.required = true;
  model.value = provider.model ?? '';
  const save = button(t.saveSettings, null, 'button primary');
  save.type = 'submit';
  form.append(field(t.baseUrl, endpoint), field('API Key', key), field(t.model, model),
    element('p', 'form-message', t.providerScope), save);
  const status = formMessage(form, '');
  form.addEventListener('submit', event => {
    event.preventDefault();
    if (!model.value.trim()) { model.focus(); return; }
    try { chatEndpoint(endpoint.value); }
    catch { status.textContent = t.invalidProvider; return; }
    localStorage.setItem(providerKey, JSON.stringify({ baseUrl: endpoint.value.trim(), apiKey: key.value.trim(), model: model.value.trim() }));
    closeSheet();
    refreshPupu();
  });
  openSheet(t.providerSettings, form);
}

async function sendPupu(question, provider) {
  const canvas = currentCanvas();
  const epoch = workspaceEpoch;
  const prior = thread?.record;
  const inView = () => epoch === workspaceEpoch && canvas === currentCanvas();
  let pending = pupuSaves.get(canvas);
  if (pupuBusy || (!pending && !question)) return;

  pupuError = '';
  pupuBusy = true;
  try {
    if (!pending) {
      pupuWaiting = true;
      refreshPupu();
      const reply = await askPupu(provider, modelMessages(scene, prior?.messages ?? [], question));
      if (epoch !== workspaceEpoch) return;
      pending = { record: appendExchange(prior, question, reply), expected: prior?.summary?.updatedAt };
      pupuSaves.set(canvas, pending);
    }
    pupuWaiting = false;
    const { record, expected } = pending;
    const index = await request('/api/thread', { canvas_id: canvas, expected_updated_at: expected, thread: record });
    pupuSaves.delete(canvas);
    if (inView()) {
      scene.pupu_threads = index;
      thread = { id: record.summary.id, record };
      pupuDraft = '';
    }
  } catch (error) {
    if (error.status === 409) pupuSaves.delete(canvas);
    const message = error.status === 409 ? t.threadConflict
      : Object.hasOwn(t, error.message) ? t[error.message] : t.saveError;
    if (inView()) pupuError = message;
    else hint(message);
  } finally {
    pupuWaiting = false;
    pupuBusy = false;
    refreshPupu();
  }
}

function renderPage() {
  nodes.page.replaceChildren(element('h2', '', t[page]));
  if (page === 'marks') {
    nodes.page.append(reviewsContent(scene?.marks ?? [], scene?.sketch_annotations ?? [], true));
  } else if (page === 'plugins') {
    renderPlugins();
  } else if (page === 'settings') {
    renderSettings();
  }
}

function renderPlugins() {
  if (native && workspaceReady) nodes.page.append(archiveInput(t.pluginArchive, true));
  if (!plugins.length) { nodes.page.append(element('p', 'empty', t.noPlugins)); return; }
  const list = element('div', 'list');
  for (const plugin of plugins) {
    const row = element('div', 'plugin-option');
    row.append(element('strong', '', plugin.widget.sidebar?.label || plugin.name));
    const cards = scene?.cards?.filter(card => card.widget?.plugin_id === plugin.id) ?? [];
    if (cards.length > 1) {
      const select = element('select', 'button');
      select.setAttribute('aria-label', t.selectCard);
      cards.forEach(card => { const option = element('option', '', title(card)); option.value = card.id; select.append(option); });
      row.append(select, button(t.openPlugin, () => launchWidget(plugin, cards.find(card => card.id === select.value),
        plugin.widget.sidebar?.supported ? 'workspace' : 'sheet')));
    } else if (cards.length || plugin.widget.sidebar?.supported) {
      row.append(button(t.openPlugin, () => launchWidget(plugin, cards[0], plugin.widget.sidebar?.supported ? 'workspace' : 'sheet')));
    }
    list.append(row);
  }
  nodes.page.append(list);
}

function openWidgetForCard(card, plugin) {
  if (!plugin) { hint(t.missingPlugin); return; }
  launchWidget(plugin, card, 'sheet');
}

function widgetSession(plugin, card, presentation) {
  const mount = element('iframe', 'widget-frame');
  mount.title = card?.widget.title || plugin.name;
  mount.setAttribute('sandbox', 'allow-scripts');
  mount.setAttribute('referrerpolicy', 'no-referrer');
  mount.src = widgetUrl(plugin);
  return { mount, plugin, card, presentation, binding: '', queue: Promise.resolve() };
}

function mountWorkbench(plugin, card) {
  const session = widgetSession(plugin, card, 'workspace');
  const panel = element('section', 'workbench-panel');
  const head = element('header', 'section-head');
  head.append(element('h2', '', session.mount.title), icon('×', t.close, () => {
    workbenches.close();
    nav('board');
  }));
  panel.append(head, session.mount);
  workbench.append(panel);
  return { ...session, panel };
}

function launchWidget(plugin, card, presentation, anchor) {
  if (presentation === 'workspace') {
    if (tour) exitTour();
    if (sidebarPlugins([plugin]).length === 0) return;
    workbenches.open(plugin, card);
    page = 'workbench';
    drawer = '';
  } else {
    const session = widgetSession(plugin, card, presentation);
    const body = element('div', 'sheet-body');
    body.append(session.mount);
    openSheet(session.mount.title, body, { widget: true });
    session.anchor = anchor;
    currentWidget = session;
  }
  render();
}

function closeWidget() {
  currentWidget?.mount.remove();
  currentWidget = null;
}

function widgetIsMounted(session) {
  return session === currentWidget || workbenches.owns(session);
}

window.addEventListener('message', event => {
  const session = currentWidget?.mount.contentWindow === event.source && currentWidget
    || workbenches.receive(event.source);
  if (!session) return;
  const message = widgetMessage(event, session.mount.contentWindow);
  if (!message) return;
  session.queue = session.queue.then(() => routeWidget(session, message)).catch(() => {});
});

async function routeWidget(session, message) {
  if (!widgetIsMounted(session)) return;
  const replyToWidget = reply => postWidget(session.mount.contentWindow, session.binding, reply);
  try {
    const result = await request(`/api/plugins/${encodeURIComponent(session.plugin.id)}/message`, {
      cardId: session.card?.id || '', presentation: session.presentation, binding: session.binding, message,
    });
    if (!widgetIsMounted(session)) return;
    if (result.type === 'init') {
      session.binding = result._atlasBinding;
      delete result._atlasBinding;
      result.hostTheme = theme;
      session.context = result;
    }
    if (result.type === 'notify') { if (result.message) hint(result.message); return; }
    replyToWidget(result);
    if (result.type === 'init' && session.anchor) {
      replyToWidget(envelope('focusTarget', { match: session.anchor, cardId: session.card.id }));
      session.anchor = undefined;
    }
    if (result.type === 'focusTarget' && result.cardId) {
      if (session.presentation === 'sheet') closeSheet();
      await locate(result.cardId, result.canvasId);
    } else if (['saved', 'markResolved', 'markCreated'].includes(result.type)) {
      await load(currentCanvas());
      if (!widgetIsMounted(session) || !session.card) return;
      const next = await request(`/api/plugins/${encodeURIComponent(session.plugin.id)}/message`, {
        cardId: session.card.id, presentation: session.presentation, message: envelope('ready'),
      });
      if (widgetIsMounted(session) && next._atlasBinding === session.binding) {
        const { cardId, params, marks } = next;
        session.context = { ...session.context, cardId, params, marks };
        pushWidgetTheme(session.mount.contentWindow, session.binding, theme, session.context);
      }
    }
  } catch {
    if (message.type === 'ready') hint(t.widgetLoadError);
    else if (failureType[message.type]) {
      replyToWidget(envelope(failureType[message.type], { ok: false, message: t.saveError, markId: message.markId }));
    }
  }
}

function exportMenu() {
  const canvas = currentCanvas();
  const epoch = workspaceEpoch;
  const menu = element('details', 'export-menu');
  const trigger = element('summary', 'button', t.exportMenu);
  const choices = element('div', 'export-options');
  for (const choice of exportChoices(t, canvas)) {
    const action = bindExport(choice, {
      request, save: saveDownload, publishVault: native && (() => nativeCommand('export_obsidian_vault', { publishFile: true })),
      close: () => { menu.open = false; }, fail: () => hint(t.exportError),
    });
    choices.append(button(choice.label, action));
  }
  appendExportCopyActions(choices, {
    copy: t, request,
    isCurrent: () => menu.open && document.body.contains(menu) && !menu.closest('details:not([open]), [hidden]') &&
      epoch === workspaceEpoch && canvas === currentCanvas() && (!boardLoad || boardLoad.id === canvas),
  });
  menu.append(trigger, choices);
  return menu;
}

function settingsCard(title) {
  const card = element('section', 'settings-card');
  card.append(element('h3', '', title));
  return card;
}

function confirmSetting(label, action, accept) {
  const body = element('div', 'sheet-body settings-actions');
  body.append(button(t.cancel, closeSheet), button(accept, () => { closeSheet(); action(); }, 'button primary'));
  openSheet(label, body);
}

function settingsAction(status, task, fallback) {
  return async () => {
    if (navPending || pupuBusy) return;
    navPending = true;
    status.textContent = t.working;
    try { status.textContent = await task() || ''; }
    catch (err) {
      status.textContent = settingsError(err, fallback);
    } finally { navPending = false; }
  };
}

function settingsError(error, fallback) {
  return error?.status ? t.githubHttp.replace('{status}', error.status) :
    (Object.hasOwn(t, error?.message ?? error) ? t[error.message ?? error] : fallback);
}

async function finishPull(result) {
  if (result.dir?.startsWith('workspaces/')) await openManagedWorkspace();
  else { ++workspaceEpoch; await openedWorkspace(); }
  hint(result.backup_path ? t.backupSaved.replace('{path}', result.backup_path) : t.pulled);
}

function mountQuickSync(header) {
  const config = github.readConfig(localStorage);
  if (!config.repository || !hasSyncToken || !workspaceReady) return;
  const control = icon('☁', syncConflict ? t.reviewSyncConflict : t.syncNow, async () => {
    if (navPending || syncing || pupuBusy) return;
    if (syncConflict) { openSyncConflict(); return; }
    syncing = navPending = true;
    const epoch = workspaceEpoch;
    control.disabled = true;
    control.classList.add('sync-busy');
    try {
      const token = await nativeCommand('atlas_github_token_get');
      if (!token) throw new Error('tokenRequired');
      const result = await github.syncActiveWorkspace(config, token, 'smart');
      if (epoch !== workspaceEpoch) return;
      const latest = github.readConfig(localStorage);
      if (result.status === 'conflict' && (config.repository !== latest.repository || config.branch !== latest.branch)) return;
      if (result.status === 'conflict') { syncConflict = result; openSyncConflict(); }
      else if (result.status === 'pulled') await finishPull(result);
      else hint(t[result.status]);
    } catch (err) { hint(settingsError(err, t.syncFailure)); }
    finally {
      syncing = navPending = false;
      const active = header.querySelector('.quick-sync');
      active?.classList.remove('sync-busy');
      if (active) active.disabled = false;
    }
  });
  function openSyncConflict() {
    nav('settings');
    document.getElementById('github-sync-settings')?.scrollIntoView({ block: 'start' });
  }
  control.classList.add('quick-sync');
  control.classList.toggle('sync-busy', syncing);
  control.classList.toggle('sync-conflict', Boolean(syncConflict));
  control.disabled = syncing;
  header.append(control);
}

function cloudSettings() {
  const card = settingsCard(t.cloudSync);
  card.id = 'github-sync-settings';
  const config = github.readConfig(localStorage);
  const token = element('input');
  token.type = 'password';
  token.autocomplete = 'off';
  token.spellcheck = false;
  token.disabled = true;
  const status = element('p', 'form-message');
  status.setAttribute('role', 'status');
  nativeCommand('atlas_github_token_get').then(value => { token.value = value; hasSyncToken = Boolean(value); token.disabled = false; })
    .catch(() => { status.textContent = t.syncFailure; });
  let savingToken = Promise.resolve();
  const persistToken = () => {
    const value = token.value.trim();
    savingToken = savingToken.catch(() => {}).then(() => nativeCommand('atlas_github_token_set', { token: value }));
    return savingToken.then(() => {
      hasSyncToken = Boolean(value);
      if (page === 'board') {
        const header = nodes['header-actions'];
        header.querySelector('.quick-sync')?.remove();
        mountQuickSync(header);
      }
    });
  };
  token.addEventListener('change', () => persistToken().then(() => { status.textContent = t.tokenSaved; })
    .catch(() => { status.textContent = t.syncFailure; }));
  const reveal = button(t.showToken, () => {
    token.type = token.type === 'password' ? 'text' : 'password';
    reveal.textContent = token.type === 'text' ? t.hideToken : t.showToken;
  });
  const clear = button(t.clearToken, settingsAction(status, async () => {
    if (token.disabled) return '';
    token.value = ''; token.type = 'password'; reveal.textContent = t.showToken;
    await persistToken(); return t.tokenCleared;
  }, t.syncFailure));
  const link = element('a', '', t.getToken);
  link.href = 'https://github.com/settings/personal-access-tokens/new';
  link.target = '_blank'; link.rel = 'noopener noreferrer';
  if (android) link.addEventListener('click', event => {
    event.preventDefault();
    nativeCommand('atlas_github_open_token_page').catch(() => { status.textContent = t.openTokenError; });
  });
  const credentials = element('div','settings-actions');
  credentials.append(reveal, clear, link);
  const repository = element('input'); repository.value = config.repository; repository.placeholder = 'owner/repo';
  const branch = element('input'); branch.value = config.branch;
  const markdown = element('input'); markdown.type = 'checkbox'; markdown.checked = config.exportMarkdownBoards;
  const checkbox = element('label','settings-check');
  checkbox.append(markdown, t.includeMd);
  const conflict = element('div','settings-conflict sync-conflict-box');
  const remoteList = element('div','settings-list');
  function settings() {
    return { repository:repository.value.trim(), branch:branch.value.trim() || 'main', exportMarkdownBoards:markdown.checked };
  }
  for (const input of [repository,branch,markdown]) input.addEventListener('input', () => {
    github.saveConfig(localStorage,settings()); syncConflict = null; conflict.replaceChildren(); remoteList.replaceChildren();
  });
  const progress = (phase,path) => { status.textContent = t[phase] + ' · ' + path; };
  const run = task => settingsAction(status, async () => {
    if (!token.value.trim()) throw new Error('tokenRequired');
    await savingToken;
    return task(settings(),token.value.trim());
  }, t.syncFailure);
  function showConflict() {
    conflict.replaceChildren();
    const remote = syncConflict?.remote;
    if (!syncConflict) return;
    const message = element('p', '', t.syncConflict);
    conflict.append(message, renderConflictSummary(syncConflict, t), pushButton(t.preferLocal));
    if (remote) conflict.append(pullButton(t.preferRemote), button(t.keepBoth, run(async (cfg,pat) => {
      await finishPull(await github.pullRemoteWorkspace(remote.workspace_id,cfg,pat,true,progress));
    })));
  }
  const sync = mode => run(async (cfg,pat) => {
    const result = await github.syncActiveWorkspace(cfg,pat,mode,progress);
    syncConflict = result.status === 'conflict' ? result : null;
    showConflict();
    if (result.status === 'pulled') await finishPull(result);
    return result.status === 'conflict' ? '' : t[result.status];
  });
  const pushButton = label => button(label, () => confirmSetting(t.confirmPush,sync('forcePush'),label));
  const pullButton = label => button(label, () => confirmSetting(t.confirmPull,sync('forcePull'),label));
  const actions = element('div','settings-actions');
  actions.append(button(t.verifyGitHub,run(async (cfg,pat) => { await github.verifyConnection(cfg,pat); return t.connected; })),
    button(t.createPrivate,run(async (cfg,pat) => {
      const name = cfg.repository.includes('/') ? github.normalizeRepository(cfg.repository).split('/')[1] : cfg.repository;
      const repo = await github.createPrivateRepository(name,pat);
      repository.value = repo.full_name; branch.value = repo.default_branch || 'main';
      github.saveConfig(localStorage,settings()); syncConflict = null; conflict.replaceChildren(); remoteList.replaceChildren();
      return t.repoCreated;
    })));
  if (workspaceReady) actions.append(button(t.syncNow,sync('smart'),'button primary'),pushButton(t.push),pullButton(t.pull));
  const listButton = button(t.loadRemote,run(async (cfg,pat) => {
    const rows = await github.listRemoteWorkspaces(cfg,pat);
    remoteList.replaceChildren();
    for (const row of rows) {
      const item = element('div','settings-item');
      item.append(element('strong','',row.title), button(t.pullOpen,run(async () => {
        const local = JSON.parse(await nativeCommand('atlas_list_workspaces'));
        const copy = local.some(w => w.workspace_id === row.workspace_id);
        await finishPull(await github.pullRemoteWorkspace(row.workspace_id,cfg,pat,copy,progress));
      })));
      remoteList.append(item);
    }
    if (!rows.length) remoteList.append(element('p','',t.noRemote));
  }));
  showConflict();
  card.append(field(t.ghToken,token),credentials,field(t.ghRepo,repository),field(t.ghBranch,branch),
    checkbox,actions,conflict,status,element('h4','',t.remoteList),listButton,remoteList);
  return card;
}

function localSettings(panel) {
  const list = element('div','settings-list');
  const status = element('p','form-message');
  status.setAttribute('role','status');
  const run = task => settingsAction(status,task,t.localFailure);
  async function refreshList() {
    const rows = JSON.parse(await nativeCommand('atlas_list_workspaces'));
    list.replaceChildren();
    for (const row of rows) {
      const item = element('div','settings-item');
      item.append(element('strong','',row.title));
      if (row.active) item.append(element('span','',t.currentWorkspace));
      else item.append(button(t.switchWorkspace,run(async () => {
        await nativeCommand('atlas_switch_workspace',{dir:row.dir}); await openManagedWorkspace();
      })));
      item.append(button(t.deleteWorkspace,() => confirmSetting(t.deletePrompt.replace('{title}',row.title),run(async () => {
        await nativeCommand('atlas_delete_workspace',{dir:row.dir});
        if (row.active) {
          localStorage.removeItem('workspace-dir'); ++workspaceEpoch; ++loadSequence;
          recentCardIds.clear();
          workspaceReady = false; scene = null; plugins = []; drawer = ''; resetPupu(); workbenches.clear(); render();
        } else await refreshList();
      }), t.deleteWorkspace)));
      list.append(item);
    }
    if (!rows.length) list.append(element('p','',t.noLocal));
  }
  refreshList().catch(() => { status.textContent = t.localFailure; });
  const form = element('form','form');
  const title = element('input'); title.required = true; title.maxLength = 240;
  const template = element('select');
  for (const [value,label] of [['',t.blankBoard],['meeting-review',t.meetingTemplate]]) {
    const option = element('option','',label); option.value = value; template.append(option);
  }
  const submit = button(t.newWorkspace,null,'button primary'); submit.type = 'submit';
  form.append(field(t.localTitle,title),field(t.template,template),submit);
  form.addEventListener('submit',event => {
    event.preventDefault();
    run(async () => {
      await nativeCommand('atlas_create_workspace',{title:title.value.trim(),template:template.value,lang:locale});
      await openManagedWorkspace();
    })();
  });
  panel.append(list,form,status);
}

async function openManagedWorkspace() {
  ++workspaceEpoch;
  localStorage.removeItem('workspace-dir');
  await openedWorkspace();
}

function renderSettings() {
  if (native) nodes.page.append(cloudSettings());
  const panel = settingsCard(t.localWorkspaces);
  if (native) localSettings(panel);
  if (native && !android) {
    const form = element('form', 'form');
    const path = element('input');
    path.type = 'text';
    path.required = true;
    path.value = localStorage.getItem('workspace-dir') ?? '';
    const submit = button(t.openWorkspace, null, 'button primary');
    submit.type = 'submit';
    form.append(field(t.workspacePath, path), submit);
    const error = formMessage(form, '');
    form.addEventListener('submit', async event => {
      event.preventDefault();
      submit.disabled = true;
      try {
        if (pupuBusy || navPending) return;
        ++workspaceEpoch;
        await nativeCommand('atlas_open', { directory: path.value });
        localStorage.setItem('workspace-dir', path.value);
        await openedWorkspace();
      } catch { error.textContent = t.openError; }
      finally { submit.disabled = false; }
    });
    panel.append(form);
  }
  if (native) panel.append(archiveInput(t.chooseArchive, false));
  if (workspaceReady) {
    panel.append(exportMenu());
    if (native) panel.append(button(t.archive, async event => {
      const control = event.currentTarget;
      if (navPending) return;
      navPending = control.disabled = true;
      hint(t.nativeExporting);
      try {
        const path = await nativeCommand('atlas_export_archive');
        hint(path ? (android ? t.exported : path) : '');
      }
      catch { hint(t.exportError); }
      finally { navPending = control.disabled = false; }
    }));
  }
  const display = settingsCard(t.displayLanguage);
  const language = element('select');
  for (const [value,label] of [['zh',t.chineseLanguage],['en',t.englishLanguage]]) {
    const option = element('option','',label); option.value = value; language.append(option);
  }
  language.value = locale;
  language.addEventListener('change', () => { localStorage.setItem('atlas-language',language.value); location.reload(); });
  display.append(field(t.appearance,appearanceSelect()),field(t.interfaceLanguage,language));
  display.append(shortcutsButton());
  nodes.page.append(panel,display);
}

async function openedWorkspace() {
  clearOutlineCollapseState();
  captureRegions.clear();
  recentCardIds.clear();
  workspaceReady = true;
  palette.dismiss();
  closeSheet();
  closeWidget();
  workbenches.clear();
  syncConflict = null;
  scene = null; drawer = ''; ++loadSequence;
  await fetchPlugins();
  page = 'board';
  await load(undefined, { reset: true });
}

async function saveDownload(content, mime, filename) {
  if (native) await nativeCommand('atlas_export_text', { filename, content });
  else download(content, mime, filename);
}

function archiveInput(label, plugin) {
  const input = element('input');
  input.type = 'file';
  input.accept = plugin ? '.zip,application/zip' : '.zip,.latlas,application/zip';
  input.hidden = true;
  const group = element('span');
  const choose = button(label, () => input.click());
  group.append(input, choose);
  input.addEventListener('change', async () => {
    const file = input.files[0];
    if (!file || navPending || (!plugin && pupuBusy)) { input.value = ''; return; }
    navPending = choose.disabled = true;
    hint(t.nativeImporting);
    try {
      await nativeCommand('atlas_import_begin');
      for (let lo = 0; lo < file.size; lo += 512 * 1024) {
        const bytes = new Uint8Array(await file.slice(lo, lo + 512 * 1024).arrayBuffer());
        let string = '';
        for (let i = 0; i < bytes.length; i += 8192) string += String.fromCharCode(...bytes.subarray(i, i + 8192));
        await nativeCommand('atlas_import_chunk', { chunk: btoa(string) });
      }
      if (!plugin) ++workspaceEpoch;
      await nativeCommand('atlas_import_commit', { plugin });
      hint('');
      if (plugin) { await fetchPlugins(); render(); }
      else { localStorage.removeItem('workspace-dir'); await openedWorkspace(); }
    } catch { hint(plugin ? t.pluginInstallError : t.importError); }
    finally { navPending = choose.disabled = false; input.value = ''; }
  });
  return group;
}

const lightbox = createLightbox(t);
bindBoardLightbox(nodes.world, lightbox, {
  enabled: () => page === 'board' && !placingSticker && !nodes.sheet.open && !palette.isOpen,
  fallbackFocus: nodes.viewport,
  fallbackTitle: t.untitled,
});

async function copyBoardMarkdown(isCurrent, markdown, title, manualLabel, trigger) {
  if (!isCurrent()) return;
  let manual;
  const copied = await copyText(markdown, () => {
    if (!isCurrent() || (trigger && nodes.sheet.open)) return;
    trigger?.focus({ preventScroll: true });
    manual = element('div', 'sheet-body');
    const source = element('textarea', 'note-copy-source');
    source.readOnly = true;
    source.value = markdown;
    manual.append(field(manualLabel, source));
    openSheet(title, manual);
    return source;
  });
  if (copied && isCurrent()) {
    if (manual && nodes.sheet.contains(manual)) closeSheet();
    hint(t.summaryCopied);
  }
}

function paletteCommands(tags) {
  const canvas = currentCanvas();
  const board = scene;
  const epoch = workspaceEpoch;
  const boardTitle = scene?.canvas?.title;
  const isCurrent = () => scene === board && epoch === workspaceEpoch && (!boardLoad || boardLoad.id === canvas);
  const copyFullBoard = async () => {
    if (!isCurrent()) return;
    try {
      const markdown = await request(markdownPath);
      await copyBoardMarkdown(isCurrent, markdown, t.copyFullBoardMarkdown, t.copyMarkdownManually);
    } catch {
      if (isCurrent()) hint(t.exportError);
    }
  };
  const showBoard = () => {
    closeSheet();
    if (page !== 'board') nav('board');
    if (tour) exitTour();
  };
  const openReviews = () => {
    closeSheet();
    toggleReviews(false);
    return reviewPanel;
  };
  const copyReview = brief => copyPaletteReview({
    brief, canvas, boardTitle, t, request, openReviews, hint,
    isCurrent: () => epoch === workspaceEpoch && canvas === currentCanvas() && (!boardLoad || boardLoad.id === canvas),
  });
  const nextTheme = theme.appearance === 'light' ? 'dark' : 'light';
  const quickActions = quickActionCommands(t, {
    nextAppearance: searchText.theme.replace('{theme}', t[nextTheme]),
    toggleAppearance: () => setAppearance(nextTheme),
    board: canvas && {
      openReviews,
      fit: () => {
        showBoard();
        fit();
      },
      actualSize: () => {
        showBoard();
        zoomControls.actualSize();
      },
      toggleMinimap: () => {
        showBoard();
        minimap.toggle();
      },
      copyOutline: () => copyBoardMarkdown(isCurrent, formatOutlineMarkdown(buildBoardOutline(board), { boardTitle, t }),
        t.boardOutline, t.copyOutlineManually),
      copyTags: tags.tagged ? () => {
        const current = boardTagInventory(board);
        if (current.tagged) return copyBoardMarkdown(isCurrent, formatBoardTagsMarkdown(current), t.copyBoardTags, t.copyTagsManually);
      } : null,
      copyReviewSummary: () => copyReview(false),
      copyActionBrief: () => copyReview(true),
    },
  });
  if (!workspaceReady || !scene) return quickActions;
  return [
    ...(canvas ? [fullBoardMarkdownCommand(t, copyFullBoard), ...boardEditingCommands(t)] : []),
    shortcutsCommand(t),
    { id: 'template', title: t.fromTemplate },
    ...(!tour && tourStops(scene).length ? [{ id: 'tour', title: t.tour }] : []),
    ...(currentCanvas() ? [
      { id: 'history', title: t.history },
      { id: 'pupu', title: t.pupu },
    ] : []),
    ...(canShareOnLan ? [{ id: 'lan-share', title: shareText.title }] : []),
    ...quickActions,
  ];
}

const paletteLabels = { ...t, command: searchText.command, card: searchText.card, review_mark: t.reviews, sticker: t.stickers };
const palette = createPalette({
  dialog: document.getElementById('command-palette'), text: searchText,
  request: path => workspaceReady && scene ? request(path) : [],
  labels: paletteLabels,
  entries: () => {
    const tags = boardTagInventory(scene);
    return paletteEntries({
      canvases: scene?.canvases, activeCanvasId: currentCanvas(), plugins,
      commands: paletteCommands(tags), tags: tags.custom, titles: paletteLabels,
    });
  },
  recentCards: () => {
    const canvas = currentCanvas();
    const ids = recentCardIds.get(canvas);
    if (!ids?.length) return [];
    const cardsById = new Map(scene.cards.map(card => [card.id, card]));
    const liveIds = ids.filter(id => cardsById.has(id));
    recentCardIds.set(canvas, liveIds);
    return liveIds.map(id => {
      const card = cardsById.get(id);
      const region = scene.regions.find(region => region.id === card.parent_region_id);
      return { key: 'recent:' + id, type: 'recent', id, title: title(card), label: region?.title || searchText.card };
    });
  },
  enabled: () => !lightbox.isOpen && !theaterOpen(),
  actions: {
    recent: id => {
      drawer = '';
      filter = {};
      return locate(id, currentCanvas(), true, { readCard: true });
    },
    tag: spotlightBoardTag,
    canvas: id => { closeSheet(); return switchCanvas(id); },
    plugin: id => {
      const plugin = sidebarPlugins(plugins).find(plugin => plugin.id === id);
      if (plugin) { closeSheet(); openWorkbench(plugin); }
    },
    command: id => {
      closeSheet();
      if (page !== 'board' && ['quick-capture', 'outline', 'sticky', 'sticker', 'tour'].includes(id)) nav('board');
      if (tour && (id === 'sticky' || id === 'sticker')) exitTour();
      return {
        'quick-capture': openCapture, shortcuts: openShortcuts, outline: toggleOutline,
        sticky: openSticky, sticker: () => setStickerPlacement(true), template: openTemplates, tour: startTour,
        history: () => openHistory(false), pupu: openPupu,
        'lan-share': openLanShare,
      }[id]();
    },
    hit: async hit => {
      if (tour) exitTour();
      drawer = '';
      filter = {};
      const item = await locate(hit.target_id, hit.canvas_id, true, { readCard: hit.kind === 'card' });
      if (item && hit.kind === 'review_mark') openReviewTarget(item, hit.item_id);
    },
  },
});

window.addEventListener('atlas-system-back', event => {
  const more = nodes['header-actions'].querySelector('.header-more[open]');
  handleSystemBack(event, { theater: theaterOpen(), lightbox: lightbox.isOpen, palette: palette.isOpen, sheet: nodes.sheet.open,
    drawer: page === 'board' && drawer, more, sketch: sketchMode, tour, page }, {
    theater: closeTheater, lightbox: lightbox.close, palette: palette.dismiss, sheet: dismissSheet,
    drawer: () => { drawer = ''; render(); }, more: () => { more.open = false; },
    sketch: () => chooseSketchTool(''), tour: exitTour, page: () => nav('board'),
  });
});

const tourButton = icon('▷', t.tour, startTour);
const tourControls = element('div', 'tour-controls');
const tourPrevious = icon('←', t.previousStop, () => stepTour(-1));
const tourNext = icon('→', t.nextStop, () => stepTour(1));
const tourAutoplay = icon('', t.tourAutoplay, toggleTourAutoplay);
tourAutoplay.classList.add('tour-autoplay');
tourAutoplay.setAttribute('aria-pressed', 'false');
tourAutoplay.setAttribute('aria-keyshortcuts', 'Space');
tourAutoplay.hidden = true;
const tourExit = button('Esc', exitTour);
tourExit.setAttribute('aria-label', t.tourExit);
tourExit.title = t.tourExit;
const tourText = element('output', 'tour-position');
tourControls.append(tourPrevious, tourText, tourNext, tourAutoplay, tourExit);
tourControls.hidden = true;
nodes.board.append(tourControls);
document.addEventListener('focusin', () => {
  if (tour?.timer != null && isModalOpen()) pauseTour();
});
document.addEventListener('keydown', event => {
  if (!tour || event.defaultPrevented || event.isComposing || event.keyCode === 229 ||
      event.altKey || event.ctrlKey || event.metaKey || isModalOpen()) return;
  if (event.key === ' ') {
    if (event.shiftKey || tourAutoplay.hidden || tourAutoplay.disabled || event.target.isContentEditable ||
        event.target.closest?.('input, textarea, select, [contenteditable], .card-copy-btn')) return;
    event.preventDefault();
    event.stopPropagation();
    if (!event.repeat) toggleTourAutoplay();
    return;
  }
  if (!['ArrowLeft', 'ArrowRight', 'Escape'].includes(event.key)) return;
  event.preventDefault();
  event.stopPropagation();
  if (event.key === 'Escape') exitTour();
  else stepTour(event.key === 'ArrowRight' ? 1 : -1);
}, true);
document.addEventListener('keydown', event => {
  if (isModalOpen()) return;
  handleShortcutsKey(event, openShortcuts);
  if (!currentCanvas() || page !== 'board' || event.defaultPrevented) return;
  if (drawer === 'reviews' && reviewPanel?.handleTabShortcut(event)) return;
  const captureAvailable = !tour && !captureDock.hidden && !captureButton.hidden && !captureButton.disabled;
  if (handleBoardShortcut(event, captureAvailable ? openCapture : undefined,
    toggleOutline, toggleReviews, fit, !drawer && !tour && zoomControls)) return;
  if (tour || event.defaultPrevented || event.isComposing || event.keyCode === 229 ||
      event.altKey || event.ctrlKey || event.metaKey || event.target.isContentEditable ||
      event.target.closest?.('input, select, textarea, [contenteditable]')) return;
  const key = event.key.toLowerCase();
  if (event.key === '/') {
    event.preventDefault();
    if (!event.repeat) palette.open();
  } else if (!event.shiftKey && (key === 'f' || key === 'r')) {
    const control = nodes.filters.querySelector(key === 'f' ? '.filter-frame' : '.filter-clear');
    if (!control || control.hidden || control.disabled) return;
    event.preventDefault();
    control.click();
  } else if (key === 'm' && !event.repeat) {
    event.preventDefault();
    minimap.toggle();
  } else if (event.key === 'Enter' && placingSticker && event.target === nodes.viewport) {
    event.preventDefault();
    openTextSticker(screenToWorld({ x: nodes.viewport.clientWidth / 2, y: nodes.viewport.clientHeight / 2 }, camera.get()));
  } else if (event.key === 'Escape' && placingSticker) setStickerPlacement(false);
  else if (event.key === 'Escape') clearCardSelection();
});
systemAppearance.addEventListener('change', () => { if (appearance === 'system') applyAppearance(); });
applyAppearance();

tools.append(icon('−', t.zoomOut, zoomControls.zoomOut), zoomText,
  icon('+', t.zoomIn, zoomControls.zoomIn), icon('⊡', t.fit, fit), tourButton);
window.addEventListener('resize', () => { if (!cameras.size && currentCanvas() && camera.get().zoom < 0.08) fit(); });

async function start() {
  if (native) {
    try {
      const directory = readLocalPreference('workspace-dir');
      workspaceReady = directory && !android ? await nativeCommand('atlas_open', { directory }) : await nativeCommand('atlas_open_recent');
    } catch { workspaceReady = false; }
    if (github.readConfig({ getItem: readLocalPreference }).repository) {
      hasSyncToken = Boolean(await nativeCommand('atlas_github_token_get').catch(() => ''));
    }
    if (!workspaceReady) page = 'settings';
  }
  render();
  if (workspaceReady) {
    await fetchPlugins();
    const route = readerLocation(location.hash);
    await load(route?.canvasId, { fallback: true });
    if (route && scene && !nodes.sheet.open && page === 'board') {
      const card = currentCanvas() === route.canvasId && scene.cards.find(item => item.id === route.cardId);
      if (card) openReader(card);
      else history.replaceState(history.state, '', location.href.split('#')[0]);
    }
  }
}
start();
