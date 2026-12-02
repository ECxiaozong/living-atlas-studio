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
  function zoom(factor, px, py) {
    stopFlight();
    const next = Math.min(24, Math.max(Math.min(.015, viewport.clientWidth/world.offsetWidth/2), scale * factor));
    x = px - (px-x) * next/scale; y = py - (py-y) * next/scale;
    scale = next; paint();
  }
  $('#fit').onclick = fit;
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
  });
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
  viewport.onpointerdown = e => {
    if (e.button !== 0 || e.target.closest('a, video, audio')) return;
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
    card.onclick=e=>{ if (!dragged && !e.target.closest('a, video, audio')) read(card); };
    card.onkeydown=e=>{ if (e.key==='Enter' && e.target === card) read(card); };
  });
  $('dialog').addEventListener('close', () => $('#reader').replaceChildren());
  document.addEventListener('play', e => {
    if (e.target.matches('audio, video')) document.querySelectorAll('audio, video').forEach(player => {
      if (player !== e.target && !player.paused) player.pause();
    });
  }, true);
  $('#close').onclick = () => $('dialog').close();
  $('dialog').onclick = e => { if (e.target === $('dialog')) $('dialog').close(); };
  $('#search').oninput = e => {
    const query = e.target.value.trim().toLocaleLowerCase(), results = $('#results');
    results.replaceChildren(); $('nav').hidden = !!query;
    if (!query) return;
    cards.filter(c=>c.textContent.toLocaleLowerCase().includes(query)).forEach(card=>{
      const result=document.createElement('button'); result.textContent=card.querySelector('h3').textContent;
      result.onclick=()=>{focus(card);read(card)}; results.append(result);
    });
  };
  function follow(fragment) {
    if (!/^#atlas-(card|region)-/.test(fragment)) return false;
    let id;
    try { id = decodeURIComponent(fragment.slice(1)); } catch { return false; }
    const target = document.getElementById(id);
    if (!target) return false;
    if ($('dialog').open) $('dialog').close();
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
