(() => {
  const $ = s => document.querySelector(s);
  const viewport = $('#viewport'), world = $('#world'), sidebar = $('aside');
  const cards = Array.from(world.querySelectorAll('article'));
  const zh = /^zh(?:-|$)/i.test(navigator.language || document.documentElement.lang);
  const zoomReadout = $('output');
  let x = 0, y = 0, scale = 1, pointer, dragged = false;
  let flight = 0;
  function paint() {
    world.style.transform = `translate3d(${x}px, ${y}px, 0) scale(${scale})`;
    zoomReadout.textContent = Math.round(scale * 100) + '%';
  }
  function stopFlight() { cancelAnimationFrame(flight); flight = 0; }
  function fly(left, top, width, height, max = 1.5) {
    stopFlight();
    const target = Math.min(max, Math.max(1, viewport.clientWidth - 52) / Math.max(1, width), Math.max(1, viewport.clientHeight - 52) / Math.max(1, height));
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
  function focus(el) {
    if (!el) return;
    world.querySelector('[data-located]')?.removeAttribute('data-located');
    el.setAttribute('data-located', '');
    fly(el.offsetLeft, el.offsetTop, el.offsetWidth, el.offsetHeight);
  }
  function fit() { fly(0, 0, world.offsetWidth, world.offsetHeight, 1); }
  function zoomTo(target, px, py) {
    stopFlight();
    const next = Math.min(24, Math.max(Math.min(.015, viewport.clientWidth/world.offsetWidth/2), target));
    x = px - (px-x) * next/scale; y = py - (py-y) * next/scale;
    scale = next; paint();
  }
  function zoomAtCenter(target) { zoomTo(target, viewport.clientWidth / 2, viewport.clientHeight / 2); }
  zoomReadout.lang = zh ? 'zh' : 'en';
  zoomReadout.title = zh ? '切换 100% 与全图' : 'Toggle 100% and fit';
  zoomReadout.setAttribute('aria-label', zoomReadout.title);
  zoomReadout.onclick = () => {
    if (Math.abs(scale - 1) < 0.01) fit();
    else zoomAtCenter(1);
  };
  $('#fit').onclick = fit;
  $('#menu').onclick = () => {
    sidebar.hidden = !sidebar.hidden;
    $('#menu').setAttribute('aria-expanded', String(!sidebar.hidden));
  };
  document.querySelectorAll('nav button').forEach(b => b.onclick = () => focus(document.getElementById(b.dataset.group)));
  const frameMatches = $('#frame-matches');
  frameMatches.lang = zh ? 'zh' : 'en';
  frameMatches.textContent = zh ? '居中匹配' : 'Frame matches';
  let status = 'all', searchActive = false, matchingCards = [];
  function updateFrameMatches() {
    matchingCards = status !== 'all' || searchActive
      ? cards.filter(card => !card.hidden && !card.matches('.status-dim, .search-dim')) : [];
    frameMatches.hidden = matchingCards.length === 0;
  }
  frameMatches.onclick = () => {
    if (!matchingCards.length) return;
    let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
    for (const card of matchingCards) {
      left = Math.min(left, card.offsetLeft);
      top = Math.min(top, card.offsetTop);
      right = Math.max(right, card.offsetLeft + card.offsetWidth);
      bottom = Math.max(bottom, card.offsetTop + card.offsetHeight);
    }
    fly(left, top, right - left, bottom - top, 1);
  };
  const filters = [...$('#status-filters').querySelectorAll('button')];
  const allFilter = filters.find(button => button.dataset.filter === 'all');
  function setStatusFilter(button) {
    status = button.dataset.filter;
    const filtered = status !== 'all';
    for (const filter of filters) filter.setAttribute('aria-pressed', String(filter === button));
    for (const card of cards) {
      const matches = card.dataset.status.split(' ').includes(status);
      card.classList.toggle('status-dim', filtered && !matches);
      card.classList.toggle('status-match', filtered && matches);
    }
    $('#status-count').textContent = button.dataset.matchLabel;
    updateFrameMatches();
  }
  filters.forEach(button => button.onclick = () => setStatusFilter(button));
  $('#annotations')?.addEventListener('click', e => {
    const button = e.target.closest('button');
    if (!button) return;
    const {target, x, y, width, height} = button.dataset;
    if (target) focus(document.getElementById(target));
    else fly(Number(x), Number(y), Math.max(1, Number(width)), Math.max(1, Number(height)));
  });
  $('#show-resolved')?.addEventListener('change', e => {
    for (const mark of document.querySelectorAll('#review-marks [data-resolved="true"]')) mark.hidden = !e.target.checked;
  });
  const annotations = $('#annotations');
  let restoreCollapsed = false;
  window.addEventListener('beforeprint', () => {
    if (annotations && !annotations.open) {
      annotations.open = true;
      restoreCollapsed = true;
    }
  });
  window.addEventListener('afterprint', () => {
    if (restoreCollapsed) annotations.open = false;
    restoreCollapsed = false;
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
      zoomTo(scale * Math.exp(-Math.sign(e.deltaY) * Math.min(.4, Math.abs(e.deltaY) * (e.deltaMode ? .06 : .008))), e.clientX-box.left, e.clientY-box.top);
    } else { x -= e.shiftKey ? e.deltaY : e.deltaX; y -= e.shiftKey ? 0 : e.deltaY; paint(); }
  }, {passive:false});
  let gestureScale = 1;
  viewport.addEventListener('gesturestart', e => { e.preventDefault(); gestureScale = e.scale; });
  viewport.addEventListener('gesturechange', e => {
    e.preventDefault();
    const b = viewport.getBoundingClientRect();
    zoomTo(scale * e.scale/gestureScale, e.clientX-b.left, e.clientY-b.top); gestureScale=e.scale;
  });
  viewport.onpointerdown = e => {
    if (e.button !== 0 || e.target === zoomReadout || e.target.closest('a, video, audio')) return;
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
  const dialog = $('#card-reader'), readerHeader = $('#reader-header'), readerBody = $('#reader-body'), pager = $('#reader-pager');
  const smaller = $('#reader-font-dec'), larger = $('#reader-font-inc');
  const scaleKey = 'living-atlas:share-reader-scale';
  const readerScales = [0.92, 1, 1.12];
  let readerScaleStep = 1;
  try {
    const savedStep = readerScales.indexOf(Number(localStorage.getItem(scaleKey)));
    if (savedStep !== -1) readerScaleStep = savedStep;
  } catch {
    // Local files can run without access to storage.
  }
  function applyReaderScale() {
    dialog.style.setProperty('--reader-font-scale', String(readerScales[readerScaleStep]));
    smaller.disabled = readerScaleStep === 0;
    larger.disabled = readerScaleStep === readerScales.length - 1;
  }
  function stepReaderScale(offset, control, other) {
    if (control.disabled) return;
    const hadFocus = document.activeElement === control;
    readerScaleStep += offset;
    applyReaderScale();
    if (hadFocus && control.disabled) other.focus({ preventScroll: true });
    try {
      localStorage.setItem(scaleKey, String(readerScales[readerScaleStep]));
    } catch {
      // Keep the selected size for this page even if saving fails.
    }
  }
  smaller.onclick = () => stepReaderScale(-1, smaller, larger);
  larger.onclick = () => stepReaderScale(1, larger, smaller);
  applyReaderScale();
  const readingMeta = $('#reader-reading-meta');
  const readerTop = $('#reader-top');
  readerTop.lang = zh ? 'zh' : 'en';
  readerTop.title = zh ? '回到顶部' : 'Back to top';
  readerTop.setAttribute('aria-label', readerTop.title);
  let updateActiveHeading;
  dialog.addEventListener('scroll', () => {
    readerTop.hidden = !dialog.open || dialog.scrollTop < 480;
    if (dialog.open) updateActiveHeading?.();
  }, { passive: true });
  function scrollReaderToTop() {
    const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
    dialog.scrollTo({ top: 0, behavior: reducedMotion ? 'auto' : 'smooth' });
  }
  readerTop.onclick = scrollReaderToTop;
  const toc = $('#reader-toc');
  const previous = $('#reader-prev'), next = $('#reader-next'), position = $('#reader-pos');
  let pages = [], pageIndex = 0, regionTitle = '';
  function regionOf(card) {
    return (card.dataset.region && document.getElementById('atlas-region-' + card.dataset.region)) || card.closest('.region');
  }
  // The export positions cards in board coordinates. Match the outline's top, left, ID order.
  const readingOrder = [...cards].sort((a, b) => parseFloat(a.style.top) - parseFloat(b.style.top) ||
    parseFloat(a.style.left) - parseFloat(b.style.left) || (a.id < b.id ? -1 : Number(a.id > b.id)));
  function clearToc() {
    updateActiveHeading = undefined;
    toc.replaceChildren();
    toc.hidden = true;
  }
  function updateHeadings() {
    const headings = [...readerBody.querySelectorAll('h1, h2, h3')].filter(heading => heading.textContent.trim());
    if (headings.length < 3) return;
    toc.hidden = false;
    let active = -1;
    let jumpTop;
    function setActive(index) {
      if (index === active) return;
      toc.children[active]?.removeAttribute('aria-current');
      active = index;
      const pill = toc.children[index];
      pill.setAttribute('aria-current', 'location');
      const { top, bottom, left, right } = pill.getBoundingClientRect();
      const viewport = dialog.getBoundingClientRect();
      if (top >= viewport.top && bottom <= viewport.bottom) {
        pill.scrollIntoView?.({ block: 'nearest', inline: 'nearest' });
      } else {
        // Scroll the strip horizontally even when it has scrolled out of the reader.
        const strip = toc.getBoundingClientRect();
        const offset = left < strip.left ? left - strip.left : Math.max(0, right - strip.right);
        if (offset) toc.scrollLeft += offset;
      }
    }
    for (const [index, heading] of headings.entries()) {
      heading.id = 'reader-heading-' + (index + 1);
      const pill = document.createElement('button');
      pill.type = 'button';
      pill.className = 'reader-toc-pill';
      pill.dataset.level = heading.tagName.slice(1);
      pill.textContent = heading.textContent.trim();
      pill.setAttribute('aria-controls', heading.id);
      pill.onclick = () => {
        setActive(index);
        heading.scrollIntoView({ behavior: 'instant', block: 'start' });
        jumpTop = dialog.scrollTop;
      };
      toc.append(pill);
    }
    updateActiveHeading = () => {
      const { scrollTop } = dialog;
      // A clicked heading can land short of the threshold at the end of the reader.
      if (scrollTop === jumpTop) return;
      jumpTop = undefined;
      let index = 0;
      if (scrollTop > 8) {
        const threshold = dialog.getBoundingClientRect().top + 56;
        for (let i = headings.length - 1; i > 0; i--) {
          if (headings[i].getBoundingClientRect().top <= threshold) {
            index = i;
            break;
          }
        }
      }
      setActive(index);
    };
    updateActiveHeading();
  }
  async function copyCode(code, button) {
    const pre = code.parentElement;
    const wrap = pre.parentElement;
    wrap.querySelector('textarea')?.remove();
    const raw = code.textContent;
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(raw);
        return true;
      }
    } catch {
      // A webview can expose the clipboard and still deny the write.
    }
    if (!dialog.open || !readerBody.contains(wrap)) return false;
    const input = document.createElement('textarea');
    input.readOnly = true;
    input.setAttribute('aria-label', button.textContent);
    input.value = raw;
    pre.before(input);
    input.focus({ preventScroll: true });
    input.select();
    try {
      if (!document.execCommand('copy')) return false;
    } catch {
      return false; // Leave the text selected for manual copying.
    }
    input.remove();
    button.focus({ preventScroll: true });
    return true;
  }
  function enhanceCodeBlocks(zh) {
    const label = zh ? '复制代码' : 'Copy code';
    for (const code of readerBody.querySelectorAll('pre > code')) {
      const pre = code.parentElement;
      const wrap = document.createElement('div');
      wrap.className = 'code-block-wrap';
      const header = document.createElement('div');
      header.className = 'code-block-header';
      const language = code.dataset.lang || code.className.match(/(?:^|\s)language-(\S+)/)?.[1];
      if (language) {
        const name = document.createElement('span');
        name.textContent = language;
        header.append(name);
      }
      const button = document.createElement('button');
      button.className = 'code-copy-btn';
      button.type = 'button';
      button.lang = zh ? 'zh' : 'en';
      button.setAttribute('aria-live', 'polite');
      button.textContent = label;
      header.append(button);
      pre.replaceWith(wrap);
      wrap.append(header, pre);

      let timer, pending = false;
      button.onclick = async () => {
        if (pending) return;
        pending = true;
        clearTimeout(timer);
        button.textContent = label;
        try {
          if (!await copyCode(code, button)) return;
          button.textContent = zh ? '已复制' : 'Copied';
          timer = setTimeout(() => { button.textContent = label; }, 1500);
        } finally {
          pending = false;
        }
      };
    }
  }
  function showPage(card) {
    clearToc();
    document.querySelector('article.active')?.classList.remove('active');
    card.classList.add('active');
    readerHeader.replaceChildren();
    readerBody.replaceChildren();
    for (const child of card.children) {
      const target = child.matches('.card-head, .stamps-wrap') ? readerHeader : readerBody;
      target.append((child.tagName === 'TEMPLATE' ? child.content : child).cloneNode(true));
    }
    // Read after showModal so paragraphs, lists and table cells retain their visible word boundaries.
    const text = readerBody.innerText.normalize('NFC');
    const cjk = (text.match(/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}ー]/gu) || []).length;
    const latin = (text.match(/[\p{Script=Latin}\p{Nd}]+(?:['’][\p{Script=Latin}\p{Nd}]+)*/gu) || []).length;
    const units = cjk + latin;
    const minutes = Math.ceil(cjk / 300 + latin / 220);
    readingMeta.lang = zh ? 'zh' : 'en';
    readingMeta.hidden = !units;
    readingMeta.textContent = !units ? '' : zh ? `${units} 字 · 约 ${minutes} 分钟` :
      `${units} ${units === 1 ? 'word' : 'words'} · ~${minutes} min`;
    enhanceCodeBlocks(zh);
    pager.hidden = pages.length <= 1;
    previous.disabled = pageIndex === 0;
    next.disabled = pageIndex === pages.length - 1;
    position.textContent = pager.hidden ? '' : [`${pageIndex + 1} / ${pages.length}`, regionTitle].filter(Boolean).join(' · ');
    dialog.scrollTop = 0;
    updateHeadings();
    readerTop.hidden = true;
  }
  function read(card) {
    const region = regionOf(card);
    regionTitle = region?.querySelector('header')?.textContent || '';
    pages = readingOrder.filter(item => !item.hidden && !item.matches('.status-dim, .search-dim') &&
      (!region || regionOf(item) === region));
    pageIndex = pages.indexOf(card);
    if (pageIndex < 0) {
      pages = [card];
      pageIndex = 0;
    }
    dialog.showModal();
    showPage(card);
  }
  function turnPage(step) {
    const card = pages[pageIndex + step];
    if (!dialog.open || !card) return;
    pageIndex += step;
    focus(card);
    showPage(card);
  }
  previous.onclick = () => turnPage(-1);
  next.onclick = () => turnPage(1);
  const locate = $('#reader-locate');
  locate.onclick = () => {
    const card = pages[pageIndex];
    if (!dialog.open || !card) return;
    dialog.close();
    focus(card);
    card.focus({ preventScroll: true });
  };
  cards.forEach(card=>{
    card.onclick=e=>{ if (!dragged && !e.target.closest('a, video, audio')) read(card); };
    card.onkeydown=e=>{ if (e.key==='Enter' && e.target === card) read(card); };
  });
  dialog.addEventListener('close', () => {
    if (dialog.open) return;
    clearToc();
    readerTop.hidden = true;
    readerHeader.replaceChildren();
    readerBody.replaceChildren();
    readingMeta.textContent = '';
    readingMeta.hidden = true;
  });
  document.addEventListener('play', e => {
    if (e.target.matches('audio, video')) document.querySelectorAll('audio, video').forEach(player => {
      if (player !== e.target && !player.paused) player.pause();
    });
  }, true);
  $('#close').onclick = () => dialog.close();
  dialog.onclick = e => { if (e.target === dialog) dialog.close(); };
  const shortcutsHelp = $('#shortcuts-help');
  function toggleShortcuts() {
    if (shortcutsHelp.open) shortcutsHelp.close();
    else shortcutsHelp.showModal();
  }
  $('#shortcuts-btn').onclick = toggleShortcuts;
  $('#shortcuts-close').onclick = () => shortcutsHelp.close();
  shortcutsHelp.onclick = event => {
    if (event.target !== shortcutsHelp) return;
    const { left, right, top, bottom } = shortcutsHelp.getBoundingClientRect();
    if (event.clientX < left || event.clientX >= right || event.clientY < top || event.clientY >= bottom) {
      shortcutsHelp.close();
    }
  };
  const search = $('#card-search'), results = $('#search-results');
  const count = $('#search-count'), list = $('#search-list');
  const index = cards.map(card => {
    const heading = card.querySelector('h3');
    const title = heading.textContent.trim() || heading.querySelector('img')?.alt || '未命名卡片 / Untitled card';
    const body = Array.from(card.children)
      .filter(child => !child.matches('.card-head, .stamps-wrap'))
      .map(child => child.innerText);
    return { card, title, text: [title, ...body].join('\n') };
  });

  function appendTitle(button, title, pattern) {
    let end = 0;
    for (const match of title.matchAll(pattern)) {
      if (end < match.index) button.append(document.createTextNode(title.slice(end, match.index)));
      const mark = document.createElement('mark');
      mark.className = 'search-hit';
      mark.textContent = match[0];
      button.append(mark);
      end = match.index + match[0].length;
    }
    if (end < title.length) button.append(document.createTextNode(title.slice(end)));
  }
  function updateSearch() {
    const terms = [...new Set(search.value.match(/\S+/gu) || [])];
    searchActive = terms.length > 0;
    const literals = terms.sort((a, b) => b.length - a.length)
      .map(term => term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
    const patterns = literals.map(literal => new RegExp(literal, 'iu'));
    const highlight = searchActive && new RegExp(literals.join('|'), 'giu');
    list.replaceChildren();
    results.hidden = !searchActive;
    $('nav').hidden = searchActive;
    $('#status-count').hidden = searchActive;
    for (const {card, title, text} of index) {
      const matches = searchActive && patterns.every(pattern => pattern.test(text));
      card.classList.toggle('search-match', matches);
      card.classList.toggle('search-dim', searchActive && !matches);
      if (!matches) continue;
      const button = document.createElement('button');
      button.type = 'button';
      appendTitle(button, title, highlight);
      button.onclick = () => {
        focus(card);
        card.focus({ preventScroll: true });
      };
      list.append(button);
    }
    const total = list.childElementCount;
    const {one, many, empty} = count.dataset;
    if (!total) count.textContent = searchActive ? empty : '';
    else count.textContent = total === 1 ? one : many.replaceAll('{n}', total);
    updateFrameMatches();
  }
  search.oninput = updateSearch;
  document.addEventListener('keydown', event => {
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229 ||
        event.ctrlKey || event.metaKey || event.altKey) return;
    if (event.key === '?') {
      if (event.repeat || event.target.isContentEditable ||
          event.target.closest?.('input, textarea, select, [contenteditable]')) return;
      event.preventDefault();
      toggleShortcuts();
      return;
    }
    if (shortcutsHelp.open) {
      if (event.key === 'Escape') {
        event.preventDefault();
        if (!event.repeat) shortcutsHelp.close();
      }
      return;
    }
    if (dialog.open) {
      if (event.repeat || event.shiftKey || event.target.isContentEditable ||
          event.target.closest('input, textarea, select, [contenteditable]:not([contenteditable="false"])')) return;
      const key = event.key.toLowerCase();
      if (key === 'g' || key === 't') {
        if ([...document.querySelectorAll('dialog[open]')].some(open => open !== dialog)) return;
        if (key === 't' && (event.target.closest('[contenteditable]') || !(dialog.scrollTop > 0))) return;
        event.preventDefault();
        if (key === 't') scrollReaderToTop();
        else locate.click();
        return;
      }
      const button = event.key === '[' ? previous : event.key === ']' ? next : null;
      if (!button || button.disabled || window.getSelection()?.isCollapsed === false) return;
      event.preventDefault();
      button.click();
      return;
    }
    if (event.target === search) {
      if (event.key === 'Escape') {
        event.preventDefault();
        if (search.value) {
          search.value = '';
          updateSearch();
        } else search.blur();
      } else if (event.key === 'Enter' && list.firstElementChild) {
        event.preventDefault();
        list.firstElementChild.click();
      }
      return;
    }
    if (event.target.isContentEditable || event.target.closest('input, textarea, select, [contenteditable]') ||
        document.querySelector('dialog[open]')) return;
    if (!event.shiftKey && (event.key === 'f' || event.key === 'F') && !frameMatches.hidden) {
      event.preventDefault();
      frameMatches.click();
    } else if (!event.shiftKey && (event.key === 'r' || event.key === 'R') &&
        (status !== 'all' || search.value.trim() !== '')) {
      event.preventDefault();
      setStatusFilter(allFilter);
      search.value = '';
      updateSearch();
    } else if (event.target === zoomReadout && !event.shiftKey && (event.key === 'Enter' || event.key === ' ')) {
      event.preventDefault();
      if (!event.repeat) zoomReadout.click();
    } else if (event.key === '/') {
      event.preventDefault();
      if (sidebar.hidden) $('#menu').click();
      search.focus();
    } else if (event.key === '0') {
      event.preventDefault();
      fit();
    } else if (['1', '+', '=', '-'].includes(event.key)) {
      event.preventDefault();
      const target = event.key === '1' ? 1 : event.key === '-' ? scale / 1.2 : scale * 1.2;
      zoomAtCenter(target);
    }
  });
  function follow(fragment) {
    if (!/^#atlas-(card|region)-/.test(fragment)) return false;
    let id;
    try { id = decodeURIComponent(fragment.slice(1)); } catch { return false; }
    const target = document.getElementById(id);
    if (!target) return false;
    if (dialog.open) dialog.close();
    focus(target);
    return true;
  }
  document.addEventListener('click', event => {
    const link = event.target.closest('a.atlas-jump');
    if (!link) return;
    event.preventDefault();
    if (!dragged || !event.detail || link.closest('dialog')) follow(link.hash);
  });
  window.addEventListener('hashchange', () => follow(location.hash));
  if (!follow(location.hash)) fit();
  window.addEventListener('resize',fit);
})();
