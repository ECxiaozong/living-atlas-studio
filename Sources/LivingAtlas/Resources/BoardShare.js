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
  function fly(left, top, width, height, max = 1.5) {
    stopFlight();
    const target = Math.min(max, (viewport.clientWidth - 52) / width, (viewport.clientHeight - 52) / height);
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
    stopFlight();
    const next = Math.min(24, Math.max(Math.min(.015, viewport.clientWidth/world.offsetWidth/2), scale * factor));
    x = px - (px-x) * next/scale; y = py - (py-y) * next/scale;
    scale = next; paint();
  }
  $('#fit').onclick = fit;
  const phonePreview = document.documentElement.classList.contains('phone-preview');
  if (phonePreview && matchMedia('(max-width: 640px)').matches) {
    sidebar.hidden = true;
    $('#menu').setAttribute('aria-expanded', 'false');
  }
  $('#menu').onclick = () => {
    sidebar.hidden = !sidebar.hidden;
    $('#menu').setAttribute('aria-expanded', String(!sidebar.hidden));
  };
  document.querySelectorAll('nav button').forEach(b => b.onclick = () => focus(document.getElementById(b.dataset.group)));
  const filters = [...$('#status-filters').querySelectorAll('button')];
  filters.forEach(button => button.onclick = () => {
    const status = button.dataset.filter;
    const filtered = status !== 'all';
    for (const filter of filters) filter.setAttribute('aria-pressed', String(filter === button));
    for (const card of cards) {
      const matches = card.dataset.status.split(' ').includes(status);
      card.classList.toggle('status-dim', filtered && !matches);
      card.classList.toggle('status-match', filtered && matches);
    }
    $('#status-count').textContent = button.dataset.matchLabel;
    if (search.value.trim()) updateSearch();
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
  function read(card) {
    document.querySelector('article.active')?.classList.remove('active'); card.classList.add('active');
    $('#reader').replaceChildren(...Array.from(card.children, el=>el.cloneNode(true))); $('dialog').showModal();
  }
  cards.forEach(card=>{
    card.onclick=e=>{ if (!dragged && !e.target.closest('a')) read(card); };
    card.onkeydown=e=>{ if (e.key==='Enter' && e.target === card && !e.isComposing && e.keyCode !== 229) read(card); };
  });
  document.addEventListener('click', e => {
    const link = e.target.closest('a.atlas-jump[href^="#"]');
    if (!link) return;
    const target = document.getElementById(decodeURIComponent(link.getAttribute('href').slice(1)));
    if (!target) return;
    e.preventDefault();
    if (dragged && world.contains(link) && e.detail !== 0) return;
    const dialog = $('dialog');
    if (dialog.open) dialog.close();
    focus(target);
    target.focus({preventScroll: true});
  });
  $('#close').onclick = () => $('dialog').close();
  $('dialog').onclick = e => { if (e.target === $('dialog')) $('dialog').close(); };
  const search = $('#search'), results = $('#results');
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
    $('nav').hidden = searching;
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
  }
  search.oninput = updateSearch;
  document.addEventListener('keydown', e => {
    if (e.defaultPrevented || e.isComposing || e.keyCode === 229 || $('dialog').open ||
        e.ctrlKey || e.metaKey || e.altKey) return;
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
    if (e.target.isContentEditable || e.target.closest?.('input, textarea, select')) return;
    if (e.key === '/') {
      e.preventDefault();
      if (sidebar.hidden) $('#menu').click();
      search.focus();
    } else if (e.key === '0') {
      e.preventDefault();
      fit();
    }
  });
  fit(); window.addEventListener('resize',fit);
})();
