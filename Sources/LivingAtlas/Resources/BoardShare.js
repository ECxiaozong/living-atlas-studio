(() => {
  const $ = s => document.querySelector(s);
  const viewport = $('#viewport'), world = $('#world'), sidebar = $('aside');
  const zoomReadout = $('output');
  const cards = Array.from(world.querySelectorAll('article'));
  let x = 0, y = 0, scale = 1, pointer, dragged = false;
  let flight = 0, fitted = false;
  function paint() {
    world.style.transform = `translate3d(${x}px, ${y}px, 0) scale(${scale})`;
    const label = fitted ? zoomReadout.dataset.fitLabel : Math.round(scale * 100) + '%';
    if (zoomReadout.textContent !== label) zoomReadout.textContent = label;
  }
  function stopFlight() { cancelAnimationFrame(flight); flight = 0; }
  function fly(left, top, width, height, {max = 1.5, padding = 26, fitBoard = false} = {}) {
    stopFlight();
    fitted = fitBoard;
    const availableWidth = Math.max(1, viewport.clientWidth - 2 * padding);
    const availableHeight = Math.max(1, viewport.clientHeight - 2 * padding);
    const target = Math.min(max, availableWidth / width, availableHeight / height);
    const endX = (viewport.clientWidth - width * target) / 2 - left * target;
    const endY = (viewport.clientHeight - height * target) / 2 - top * target;
    const start = performance.now(), startX = x, startY = y, startScale = scale;
    const animate = !document.hidden && !matchMedia('(prefers-reduced-motion: reduce)').matches;
    function frame(time) {
      const t = animate ? Math.min(1, Math.max(0, (time - start) / 300)) : 1;
      const eased = 1 - (1-t)**3;
      x = startX + (endX-startX)*eased; y = startY + (endY-startY)*eased;
      scale = startScale + (target-startScale)*eased; paint();
      if (t < 1) flight = requestAnimationFrame(frame);
    }
    frame(start);
  }
  function focus(el) { fly(el.offsetLeft, el.offsetTop, el.offsetWidth, el.offsetHeight); }
  function fit() { fly(0, 0, world.offsetWidth, world.offsetHeight, {max:1, fitBoard:true}); }
  function zoom(factor, px, py) {
    zoomTo(scale * factor, px, py);
  }
  function zoomTo(target, px, py) {
    stopFlight();
    fitted = false;
    const next = Math.min(24, Math.max(Math.min(.015, viewport.clientWidth/world.offsetWidth/2), target));
    x = px - (px-x) * next/scale; y = py - (py-y) * next/scale;
    scale = next; paint();
  }
  const tour = $('#lecture-tour');
  if (tour) {
    const stops = $('#lecture-stops'), prev = $('#lecture-prev'), next = $('#lecture-next');
    const notes = $('#lecture-notes'), note = $('#lecture-note');
    for (const event of ['wheel', 'pointerdown', 'touchstart']) tour.addEventListener(event, e => e.stopPropagation());
    function visit(index) {
      if (index < 1 || index >= stops.length) return;
      stops.selectedIndex = index;
      const data = stops.options[index].dataset;
      prev.disabled = index === 1;
      next.disabled = index === stops.length - 1;
      note.textContent = data.note;
      note.hidden = !data.note || notes.getAttribute('aria-pressed') !== 'true';
      note.scrollTop = 0;
      fly(+data.x, +data.y, +data.width, +data.height, {padding: Math.min(72, viewport.clientHeight / 5)});
    }
    stops.onchange = () => visit(stops.selectedIndex);
    prev.onclick = () => visit(stops.selectedIndex - 1);
    next.onclick = () => visit(stops.selectedIndex + 1);
    notes.onclick = () => {
      notes.setAttribute('aria-pressed', String(notes.getAttribute('aria-pressed') !== 'true'));
      visit(stops.selectedIndex || 1);
    };
  }
  $('#fit').onclick = fit;
  const clozeStudy = $('#cloze-study');
  const clozeBaseLabel = clozeStudy ? clozeStudy.textContent.trim() : '';
  function updateClozeProgress() {
    if (!clozeStudy) return;
    if (!document.documentElement.classList.contains('cloze-study')) {
      clozeStudy.textContent = clozeBaseLabel;
      clozeStudy.classList.remove('cloze-complete');
      return;
    }
    const scope = dialog.open && body.querySelector('mark.atlas-cloze') ? body : world;
    const all = scope.querySelectorAll('mark.atlas-cloze');
    const revealed = scope.querySelectorAll('mark.atlas-cloze.revealed').length;
    clozeStudy.textContent = all.length ? `${clozeBaseLabel} · ${revealed}/${all.length}` : clozeBaseLabel;
    clozeStudy.classList.toggle('cloze-complete', all.length > 0 && revealed === all.length);
  }
  function toggleClozeStudy() {
    if (!clozeStudy) return;
    const next = document.documentElement.classList.toggle('cloze-study');
    clozeStudy.setAttribute('aria-pressed', String(next));
    if (next) document.querySelectorAll('mark.atlas-cloze.revealed').forEach(el => el.classList.remove('revealed'));
    updateClozeProgress();
  }
  if (clozeStudy) {
    clozeStudy.onclick = toggleClozeStudy;
    document.addEventListener('click', e => {
      if (!document.documentElement.classList.contains('cloze-study')) return;
      const cloze = e.target.closest('mark.atlas-cloze');
      if (!cloze) return;
      e.preventDefault();
      e.stopPropagation();
      cloze.classList.toggle('revealed');
      updateClozeProgress();
    }, true);
  }
  zoomReadout.onclick = () => {
    // Fit can itself land at 100% on a small board.
    if (!fitted && Math.abs(scale - 1) < .01) fit();
    else zoomTo(1, viewport.clientWidth / 2, viewport.clientHeight / 2);
  };
  const frameMatches = $('#frame-matches'), search = $('#search'), results = $('#results');
  let statusFilter = 'all';
  const isMatch = card => !card.matches('.status-dim, .search-dim');
  function updateMatchingControls() {
    const filtered = statusFilter !== 'all' || search.value.trim() !== '';
    frameMatches.hidden = !filtered || !cards.some(isMatch);
    if (dialog.open) refreshOrder(currentCard);
  }
  frameMatches.onclick = () => {
    if (frameMatches.hidden) return;
    let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
    for (const card of cards.filter(isMatch)) {
      const {offsetLeft, offsetTop, offsetWidth, offsetHeight} = card;
      left = Math.min(left, offsetLeft);
      top = Math.min(top, offsetTop);
      right = Math.max(right, offsetLeft + offsetWidth);
      bottom = Math.max(bottom, offsetTop + offsetHeight);
    }
    fly(left, top, right - left, bottom - top, {max:1, padding:48});
  };
  const phonePreview = document.documentElement.classList.contains('phone-preview');
  if (phonePreview && matchMedia('(max-width: 640px)').matches) {
    sidebar.hidden = true;
    $('#menu').setAttribute('aria-expanded', 'false');
  }
  $('#menu').onclick = () => {
    sidebar.hidden = !sidebar.hidden;
    $('#menu').setAttribute('aria-expanded', String(!sidebar.hidden));
  };
  sidebar.querySelectorAll('button[data-group]').forEach(b => b.onclick = () => focus(document.getElementById(b.dataset.group)));
  const filters = [...$('#status-filters').querySelectorAll('button')];
  filters.forEach(button => button.onclick = () => {
    statusFilter = button.dataset.filter;
    const filtered = statusFilter !== 'all';
    for (const filter of filters) filter.setAttribute('aria-pressed', String(filter === button));
    for (const card of cards) {
      const matches = card.dataset.status.split(' ').includes(statusFilter);
      card.classList.toggle('status-dim', filtered && !matches);
      card.classList.toggle('status-match', filtered && matches);
    }
    $('#status-count').textContent = button.dataset.matchLabel;
    if (search.value.trim()) updateSearch();
    else updateMatchingControls();
  });
  $('#annotations')?.addEventListener('click', e => {
    const button = e.target.closest('button');
    if (!button) return;
    const {target, x, y, width, height} = button.dataset;
    if (target) focus(document.getElementById(target));
    else fly(Number(x), Number(y), Math.max(1, Number(width)), Math.max(1, Number(height)));
  });
  $('#theme-toggle').onclick = e => {
    const root = document.documentElement, button = e.currentTarget;
    const dark = root.dataset.theme !== 'dark';
    if (dark) root.dataset.theme = 'dark';
    else delete root.dataset.theme;
    const label = dark ? button.dataset.lightLabel : button.dataset.darkLabel;
    button.setAttribute('aria-label', label);
    button.title = label;
  };
  viewport.addEventListener('wheel', e => {
    e.preventDefault(); stopFlight();
    const box = viewport.getBoundingClientRect();
    if (e.ctrlKey || e.metaKey || e.deltaMode !== 0 || (!e.deltaX && Math.abs(e.deltaY) >= 45 && Number.isInteger(e.deltaY))) {
      zoom(Math.exp(-Math.sign(e.deltaY) * Math.min(.4, Math.abs(e.deltaY) * (e.deltaMode ? .06 : .008))), e.clientX-box.left, e.clientY-box.top);
    } else { fitted = false; x -= e.shiftKey ? e.deltaY : e.deltaX; y -= e.shiftKey ? 0 : e.deltaY; paint(); }
  }, {passive:false});
  let gestureScale = 1;
  viewport.addEventListener('gesturestart', e => { e.preventDefault(); gestureScale = e.scale; });
  viewport.addEventListener('gesturechange', e => {
    e.preventDefault();
    const b = viewport.getBoundingClientRect();
    zoom(e.scale/gestureScale, e.clientX-b.left, e.clientY-b.top); gestureScale=e.scale;
  });
  // Safari provides gesturechange. Other phone browsers expose the two touch positions.
  if (phonePreview && !('GestureEvent' in window)) {
    let lastDistance = 0;
    function distance(touches) {
      return Math.hypot(touches[1].clientX - touches[0].clientX, touches[1].clientY - touches[0].clientY);
    }
    viewport.addEventListener('touchstart', e => {
      if (e.touches.length !== 2) return;
      pointer = null;
      dragged = true;
      lastDistance = distance(e.touches);
    }, {passive:true});
    viewport.addEventListener('touchmove', e => {
      if (e.touches.length !== 2 || !lastDistance) return;
      const [a, b] = e.touches, box = viewport.getBoundingClientRect(), next = distance(e.touches);
      if (!next) return;
      zoom(next / lastDistance, (a.clientX + b.clientX) / 2 - box.left, (a.clientY + b.clientY) / 2 - box.top);
      lastDistance = next;
    }, {passive:true});
  }
  viewport.onpointerdown = e => {
    if (e.button !== 0 || e.target.closest('output')) return;
    pointer = {x:e.clientX,y:e.clientY,originX:x,originY:y}; dragged = false;
  };
  viewport.onpointermove = e => {
    if (!pointer) return;
    const dx = e.clientX-pointer.x, dy = e.clientY-pointer.y;
    if (!dragged && Math.hypot(dx,dy) < 4) return;
    dragged = true; viewport.setPointerCapture(e.pointerId); viewport.classList.add('dragging');
    stopFlight(); fitted = false; x = pointer.originX+dx; y = pointer.originY+dy; paint();
  };
  const release = () => { pointer = null; viewport.classList.remove('dragging'); };
  window.addEventListener('pointerup',release); window.addEventListener('pointercancel',release);
  const dialog = $('#card-reader'), body = $('#reader-body'), toc = $('#reader-toc');
  const pager = $('#reader-pager'), previous = $('#reader-prev'), next = $('#reader-next');
  const topBtn = $('#reader-top');
  const reduceMotion = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
  let headings = [], pills = [], activeHeading = -1, jumpTop = null, returningToTop = null;
  dialog.addEventListener('scroll', () => {
    if (!dialog.open) return;
    const top = dialog.scrollTop;
    topBtn.hidden = top < 480;
    if (top === jumpTop) return;
    jumpTop = null;
    // Keep the first pill selected through the smooth return. A reversal resumes the scroll spy.
    if (returningToTop !== null && top > 8 && top <= returningToTop) {
      returningToTop = top;
      return;
    }
    returningToTop = null;
    updateActiveHeading();
  });
  for (const input of ['wheel', 'touchmove', 'pointerdown', 'keydown']) {
    dialog.addEventListener(input, () => { returningToTop = null; });
  }
  function scrollReaderToTop() {
    jumpTop = null;
    const instant = reduceMotion();
    returningToTop = !instant && !toc.hidden && dialog.scrollTop > 8 ? dialog.scrollTop : null;
    dialog.scrollTo({top: 0, behavior: instant ? 'instant' : 'smooth'});
    setActiveHeading(0);
  }
  topBtn.onclick = scrollReaderToTop;
  let currentCard, readingOrder = [];
  function refreshOrder(card) {
    const visible = cards.filter(isMatch);
    readingOrder = visible.length <= 1 || visible.includes(card) ? visible : cards;
    const index = readingOrder.indexOf(card);
    pager.hidden = readingOrder.length <= 1;
    previous.disabled = pager.hidden || index === 0;
    next.disabled = pager.hidden || index === readingOrder.length - 1;
    const region = card.dataset.region;
    $('#reader-position').textContent = pager.hidden ? '' :
      (index + 1) + ' / ' + readingOrder.length + (region ? ' · ' + region : '');
  }
  const readingMeta = $('#reader-reading-meta');
  function updateReadingMeta() {
    // Read the open dialog so adjacent headings, paragraphs and table cells keep their word boundaries.
    const text = body.innerText.normalize('NFC');
    const cjk = (text.match(/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}ー]/gu) || []).length;
    const words = (text.match(/[\p{Script=Latin}\p{Nd}]+(?:['’][\p{Script=Latin}\p{Nd}]+)*/gu) || []).length;
    const count = cjk + words;
    readingMeta.hidden = count === 0;
    if (readingMeta.hidden) {
      readingMeta.textContent = '';
      return;
    }
    const minutes = Math.ceil(cjk / 300 + words / 220);
    const lang = /^zh(?:-|$)/i.test(navigator.language || document.documentElement.lang) ? 'zh' : 'en';
    const format = $('#reader').dataset[lang + (count === 1 ? 'Single' : 'Multiple')];
    readingMeta.lang = lang;
    readingMeta.textContent = format.replace('{count}', count).replace('{minutes}', minutes);
  }
  function resetHeadings() {
    headings = [];
    pills = [];
    activeHeading = -1;
    jumpTop = null;
    returningToTop = null;
    toc.scrollLeft = 0;
    toc.replaceChildren();
    toc.hidden = true;
  }
  function setActiveHeading(index) {
    if (toc.hidden || index === activeHeading) return;
    pills[activeHeading]?.removeAttribute('aria-current');
    activeHeading = index;
    const pill = pills[index];
    pill.setAttribute('aria-current', 'location');

    // Scroll the horizontal strip only. Scrolling the pill into view would also move the reader.
    const bounds = pill.getBoundingClientRect();
    const left = toc.getBoundingClientRect().left + toc.clientLeft;
    const right = left + toc.clientWidth;
    const offset = bounds.left < left ? bounds.left - left : Math.max(0, bounds.right - right);
    toc.scrollBy({left: offset, behavior: offset && !reduceMotion() ? 'smooth' : 'instant'});
  }
  function updateActiveHeading() {
    if (toc.hidden) return;
    let index = 0;
    if (dialog.scrollTop > 8) {
      const threshold = dialog.getBoundingClientRect().top + 56;
      for (let i = headings.length - 1; i > 0; i--) {
        if (headings[i].getBoundingClientRect().top <= threshold) {
          index = i;
          break;
        }
      }
    }
    setActiveHeading(index);
  }
  function updateHeadings() {
    resetHeadings();
    headings = [...body.querySelectorAll('h1, h2, h3')].filter(h => h.textContent.trim());
    toc.hidden = headings.length < 3;
    if (toc.hidden) return;
    pills = headings.map((heading, index) => {
      const pill = document.createElement('button');
      pill.type = 'button';
      pill.className = 'reader-toc-pill';
      pill.textContent = heading.textContent.trim();
      pill.onclick = () => {
        returningToTop = null;
        const margin = parseFloat(getComputedStyle(heading).scrollMarginTop) || 0;
        const offset = heading.getBoundingClientRect().top - dialog.getBoundingClientRect().top;
        dialog.scrollTo({top: dialog.scrollTop + offset - dialog.clientTop - margin, behavior: 'instant'});
        // WebKit may clamp the jump, leaving the clicked heading below the tracking threshold.
        jumpTop = dialog.scrollTop;
        setActiveHeading(index);
      };
      toc.append(pill);
      return pill;
    });
  }
  async function copyCode(text) {
    if (navigator.clipboard?.writeText) {
      try { await navigator.clipboard.writeText(text); return true; }
      catch { /* A file or an insecure origin may require the selection-based copy path. */ }
    }
    const field = document.createElement('textarea');
    field.className = 'code-copy-field';
    field.value = text;
    field.readOnly = true;
    const previousFocus = document.activeElement;
    dialog.append(field);
    try {
      field.focus({preventScroll:true});
      field.select();
      return document.execCommand('copy');
    } finally {
      field.remove();
      previousFocus?.focus({preventScroll:true});
    }
  }
  function enhanceCodeBlocks() {
    for (const code of body.querySelectorAll('pre > code')) {
      const pre = code.parentElement;
      const wrap = document.createElement('div');
      wrap.className = 'code-block-wrap';
      const header = document.createElement('div');
      header.className = 'code-block-header';
      const language = [...code.classList].find(name => name.startsWith('language-'));
      if (language) {
        const label = document.createElement('span');
        label.textContent = language.slice('language-'.length);
        header.append(label);
      }
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'code-copy-btn';
      button.textContent = body.dataset.copy;
      button.setAttribute('aria-live', 'polite');
      let reset;
      button.onclick = async () => {
        if (await copyCode(code.textContent)) {
          clearTimeout(reset);
          button.textContent = body.dataset.copied;
          reset = setTimeout(() => { button.textContent = body.dataset.copy; }, 1600);
        }
      };
      header.append(button);
      pre.replaceWith(wrap);
      wrap.append(header, pre);
    }
  }
  function read(card) {
    currentCard?.classList.remove('active');
    currentCard = card;
    card.classList.add('active');
    const meta = $('#reader-meta');
    meta.replaceChildren();
    body.replaceChildren();
    for (const child of card.children) {
      const parent = child.matches('.card-head, .stamps-wrap') ? meta : body;
      parent.append(child.cloneNode(true));
    }
    meta.querySelector('h3').id = 'reader-title';
    updateHeadings();
    refreshOrder(card);
    if (!dialog.open) dialog.showModal();
    updateReadingMeta();
    enhanceCodeBlocks();
    dialog.scrollTop = 0;
    toc.scrollLeft = 0;
    topBtn.hidden = true;
    updateActiveHeading();
  }
  function step(offset) {
    const card = readingOrder[readingOrder.indexOf(currentCard) + offset];
    if (!pager.hidden && card) read(card);
  }
  previous.onclick = () => step(-1);
  next.onclick = () => step(1);
  cards.forEach(card=>{
    card.onclick=e=>{ if (!dragged && !e.target.closest('a')) read(card); };
    card.onkeydown=e=>{ if (e.key==='Enter' && e.target === card && !e.isComposing && e.keyCode !== 229) read(card); };
  });
  function locateOnBoard(target) {
    if (dialog.open) dialog.close();
    focus(target);
    target.focus({preventScroll: true});
  }
  $('#reader-locate').onclick = () => locateOnBoard(currentCard);
  document.addEventListener('click', e => {
    const link = e.target.closest('a.atlas-jump[href^="#"]');
    if (!link) return;
    const target = document.getElementById(decodeURIComponent(link.getAttribute('href').slice(1)));
    if (!target) return;
    e.preventDefault();
    if (dragged && world.contains(link) && e.detail !== 0) return;
    locateOnBoard(target);
  });
  dialog.addEventListener('close', () => {
    if (dialog.open) return;
    topBtn.hidden = true;
    readingMeta.hidden = true;
    readingMeta.textContent = '';
    resetHeadings();
  });
  $('#close').onclick = () => dialog.close();
  dialog.onclick = e => { if (e.target === dialog) dialog.close(); };
  const shortcutsHelp = $('#shortcuts-help');
  function toggleShortcuts() {
    if (shortcutsHelp.open) shortcutsHelp.close();
    else shortcutsHelp.showModal();
  }
  $('#shortcuts-btn').onclick = toggleShortcuts;
  $('#shortcuts-close').onclick = () => shortcutsHelp.close();
  shortcutsHelp.onclick = e => {
    if (e.target !== shortcutsHelp) return;
    const rect = shortcutsHelp.getBoundingClientRect();
    if (e.clientX < rect.left || e.clientX >= rect.right ||
        e.clientY < rect.top || e.clientY >= rect.bottom) shortcutsHelp.close();
  };
  const searchIndex = cards.map(card => ({
    card, title: card.querySelector('h3').textContent, text: card.innerText
  }));

  function highlightTitle(button, title, patterns) {
    const hits = patterns.flatMap(pattern => Array.from(title.matchAll(pattern),
      match => [match.index, match.index + match[0].length]));
    hits.sort((a, b) => a[0] - b[0]);
    let end = 0;
    for (const [start, stop] of hits) {
      if (stop <= end) continue;
      if (start < end) {
        button.lastChild.append(document.createTextNode(title.slice(end, stop)));
      } else {
        button.append(document.createTextNode(title.slice(end, start)));
        const mark = document.createElement('mark');
        mark.className = 'search-hit';
        mark.textContent = title.slice(start, stop);
        button.append(mark);
      }
      end = stop;
    }
    button.append(document.createTextNode(title.slice(end)));
  }

  function updateSearch() {
    const words = search.value.match(/\S+/g) || [];
    const patterns = [...new Set(words)].map(word => new RegExp(word.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu'));
    const searching = patterns.length > 0;
    const buttons = document.createDocumentFragment();
    sidebar.querySelector('nav').hidden = searching;
    for (const {card, title, text} of searchIndex) {
      const matches = searching && patterns.every(pattern => text.search(pattern) !== -1);
      card.classList.toggle('search-match', matches);
      card.classList.toggle('search-dim', searching && !matches);
      if (!matches || card.classList.contains('status-dim')) continue;
      const button = document.createElement('button');
      highlightTitle(button, title, patterns);
      button.onclick = () => { focus(card); read(card); };
      buttons.append(button);
    }
    results.replaceChildren(buttons);
    updateMatchingControls();
  }
  search.oninput = updateSearch;
  const isEditing = element => element?.closest?.('input, textarea, select, [contenteditable]');
  document.addEventListener('keydown', e => {
    if (e.defaultPrevented || e.isComposing || e.keyCode === 229 ||
        e.ctrlKey || e.metaKey || e.altKey) return;
    if (document.querySelector('dialog[open]:not(#card-reader, #shortcuts-help), [aria-modal="true"]:not(dialog):not([hidden])') ||
        (window.CSS?.supports('selector(:popover-open)') && document.querySelector(':popover-open'))) return;
    const editing = isEditing(e.target) || isEditing(document.activeElement);
    if (e.key === '?' && !editing) {
      e.preventDefault();
      if (!e.repeat) toggleShortcuts();
      return;
    }
    if (shortcutsHelp.open) {
      if (e.key === 'Escape') {
        e.preventDefault();
        shortcutsHelp.close();
      }
      return;
    }
    if (dialog.open) {
      if (editing) return;
      if (!e.shiftKey && (e.key === 'c' || e.key === 'C') && clozeStudy) {
        e.preventDefault();
        toggleClozeStudy();
        return;
      }
      if (!e.shiftKey && (e.key === 't' || e.key === 'T')) {
        e.preventDefault();
        scrollReaderToTop();
        return;
      }
      if (e.key === 'g' || e.key === 'G') {
        e.preventDefault();
        locateOnBoard(currentCard);
        return;
      }
      if (pager.hidden || !['[', ']'].includes(e.key)) return;
      e.preventDefault();
      step(e.key === '[' ? -1 : 1);
      return;
    }
    if (e.target === zoomReadout && !e.shiftKey && ['Enter', ' '].includes(e.key)) {
      e.preventDefault();
      if (!e.repeat) zoomReadout.click();
      return;
    }
    if (e.target === search) {
      if (e.key === 'Enter') {
        e.preventDefault();
        results.firstElementChild?.click();
      } else if (e.key === 'Escape') {
        e.preventDefault();
        if (search.value) { search.value = ''; updateSearch(); }
        else search.blur();
      }
      return;
    }
    if (editing) return;
    if (!e.shiftKey && (e.key === 'f' || e.key === 'F') && !frameMatches.hidden) {
      e.preventDefault();
      frameMatches.onclick();
    } else if (!e.shiftKey && (e.key === 'r' || e.key === 'R') &&
        (statusFilter !== 'all' || search.value.trim() !== '')) {
      e.preventDefault();
      search.value = '';
      $('#status-filters [data-filter="all"]').click();
      updateSearch();
    } else if (e.key === '/') {
      e.preventDefault();
      if (sidebar.hidden) $('#menu').click();
      search.focus();
    } else if (!e.shiftKey && (e.key === 'c' || e.key === 'C') && clozeStudy) {
      e.preventDefault();
      toggleClozeStudy();
    } else if (e.key === '0') {
      e.preventDefault();
      fit();
    } else if (e.key === '+' || (!e.shiftKey && ['1', '=', '-'].includes(e.key))) {
      e.preventDefault();
      const target = e.key === '1' ? 1 : e.key === '-' ? scale / 1.2 : scale * 1.2;
      zoomTo(target, viewport.clientWidth / 2, viewport.clientHeight / 2);
    }
  });
  fit(); window.addEventListener('resize',fit);
})();
