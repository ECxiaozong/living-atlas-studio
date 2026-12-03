(() => {
  const $ = s => document.querySelector(s);
  const viewport = $('#viewport'), world = $('#world'), sidebar = $('aside');
  const cards = Array.from(world.querySelectorAll('article'));
  let x = 0, y = 0, scale = 1, pointer, dragged = false;
  let flight = 0;
  function paint() {
    world.style.transform = `translate3d(${x}px, ${y}px, 0) scale(${scale})`;
    $('output').textContent = Math.round(scale * 100) + '%';
  }
  function stopFlight() { cancelAnimationFrame(flight); flight = 0; }
  function fly(left, top, width, height, max = 1.5, padding = 26) {
    stopFlight();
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
  function fit() { fly(0, 0, world.offsetWidth, world.offsetHeight, 1); }
  function zoom(factor, px, py) {
    zoomTo(scale * factor, px, py);
  }
  function zoomTo(target, px, py) {
    stopFlight();
    const next = Math.min(24, Math.max(Math.min(.015, viewport.clientWidth/world.offsetWidth/2), target));
    x = px - (px-x) * next/scale; y = py - (py-y) * next/scale;
    scale = next; paint();
  }
  $('#fit').onclick = fit;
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
    fly(left, top, right - left, bottom - top, 1, 48);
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
    } else { x -= e.shiftKey ? e.deltaY : e.deltaX; y -= e.shiftKey ? 0 : e.deltaY; paint(); }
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
    if (e.button !== 0) return;
    pointer = {x:e.clientX,y:e.clientY,originX:x,originY:y}; dragged = false;
  };
  viewport.onpointermove = e => {
    if (!pointer) return;
    const dx = e.clientX-pointer.x, dy = e.clientY-pointer.y;
    if (!dragged && Math.hypot(dx,dy) < 4) return;
    dragged = true; viewport.setPointerCapture(e.pointerId); viewport.classList.add('dragging');
    stopFlight(); x = pointer.originX+dx; y = pointer.originY+dy; paint();
  };
  const release = () => { pointer = null; viewport.classList.remove('dragging'); };
  window.addEventListener('pointerup',release); window.addEventListener('pointercancel',release);
  const dialog = $('#card-reader'), body = $('#reader-body'), toc = $('#reader-toc');
  const pager = $('#reader-pager'), previous = $('#reader-prev'), next = $('#reader-next');
  const topBtn = $('#reader-top');
  dialog.addEventListener('scroll', () => { topBtn.hidden = dialog.scrollTop < 480; });
  topBtn.onclick = () => dialog.scrollTo({
    top: 0, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth'
  });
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
  function updateHeadings() {
    const headings = [...body.querySelectorAll('h1, h2, h3')].filter(h => h.textContent.trim());
    toc.replaceChildren();
    toc.hidden = headings.length < 3;
    if (toc.hidden) return;
    for (const heading of headings) {
      const pill = document.createElement('button');
      pill.type = 'button';
      pill.className = 'reader-toc-pill';
      pill.textContent = heading.textContent.trim();
      pill.onclick = () => {
        toc.querySelector('[aria-current]')?.removeAttribute('aria-current');
        pill.setAttribute('aria-current', 'location');
        heading.scrollIntoView({block:'start', behavior:matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth'});
      };
      toc.append(pill);
    }
    toc.scrollLeft = 0;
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
    topBtn.hidden = true;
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
  });
  $('#close').onclick = () => dialog.close();
  dialog.onclick = e => { if (e.target === dialog) dialog.close(); };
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
  document.addEventListener('keydown', e => {
    if (e.defaultPrevented || e.isComposing || e.keyCode === 229 ||
        e.ctrlKey || e.metaKey || e.altKey) return;
    if (document.querySelector('dialog[open]:not(#card-reader), [aria-modal="true"]:not(dialog):not([hidden])') ||
        (window.CSS?.supports('selector(:popover-open)') && document.querySelector(':popover-open'))) return;
    if (dialog.open) {
      if (e.target.isContentEditable || e.target.closest?.('input, textarea, select') ||
          document.activeElement.matches('input, textarea, select')) return;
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
    if (e.target.isContentEditable || e.target.closest?.('input, textarea, select') ||
        document.activeElement?.isContentEditable || document.activeElement?.matches('input, textarea, select')) return;
    if (e.key === '/') {
      e.preventDefault();
      if (sidebar.hidden) $('#menu').click();
      search.focus();
    } else if (e.key === '0') {
      e.preventDefault();
      fit();
    } else if (!e.shiftKey && ['1', '+', '=', '-'].includes(e.key)) {
      e.preventDefault();
      const target = e.key === '1' ? 1 : e.key === '-' ? scale / 1.2 : scale * 1.2;
      zoomTo(target, viewport.clientWidth / 2, viewport.clientHeight / 2);
    }
  });
  fit(); window.addEventListener('resize',fit);
})();
