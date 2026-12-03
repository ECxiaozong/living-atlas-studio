const scrollListeners = new WeakMap();

export function collectReaderHeadings(bodyEl) {
  const headings = [];
  const existingIds = new Set(Array.from(bodyEl.querySelectorAll('[id]'), node => node.id));
  let sequence = 1;
  for (const element of bodyEl.querySelectorAll('h1, h2, h3')) {
    const text = element.textContent.trim();
    if (!text) continue;
    if (!element.id) {
      let id;
      do {
        id = 'reader-heading-' + sequence++;
      } while (existingIds.has(id) || bodyEl.ownerDocument.getElementById(id));
      element.id = id;
    }
    headings.push({ id: element.id, level: Number(element.tagName.slice(1)), text, element });
  }
  return headings;
}

export function clearReaderToc(nav) {
  scrollListeners.get(nav)?.abort();
  scrollListeners.delete(nav);
  nav.hidden = true;
  nav.replaceChildren();
}

export function renderReaderToc(nav, bodyEl, label, scrollContainer) {
  clearReaderToc(nav);
  nav.setAttribute('aria-label', label);
  const headings = collectReaderHeadings(bodyEl);
  nav.hidden = headings.length < 3;
  if (nav.hidden) return;

  let active = -1;
  let jumpTop;
  function setActive(index) {
    if (index === active) return;
    nav.children[active]?.removeAttribute('aria-current');
    active = index;
    const pill = nav.children[index];
    pill.setAttribute('aria-current', 'location');
    const { top, bottom, left, right } = pill.getBoundingClientRect();
    const viewport = scrollContainer.getBoundingClientRect();
    if (top >= viewport.top && bottom <= viewport.bottom) {
      pill.scrollIntoView?.({ block: 'nearest', inline: 'nearest' });
    } else {
      // Keep the pill in view within the strip without pulling the reader back up.
      const strip = nav.getBoundingClientRect();
      const offset = left < strip.left ? left - strip.left : Math.max(0, right - strip.right);
      if (offset) nav.scrollLeft += offset;
    }
  }
  function update() {
    const { scrollTop } = scrollContainer;
    // The jump can be clamped at the end of the reader. Keep its pill until the reader moves again.
    if (scrollTop === jumpTop) return;
    jumpTop = undefined;
    let index = 0;
    if (scrollTop > 8) {
      const threshold = scrollContainer.getBoundingClientRect().top + 56;
      for (let i = headings.length - 1; i > 0; i--) {
        if (headings[i].element.getBoundingClientRect().top <= threshold) {
          index = i;
          break;
        }
      }
    }
    setActive(index);
  }
  const controller = new AbortController();
  scrollListeners.set(nav, controller);
  for (const [index, { id, level, text, element }] of headings.entries()) {
    const pill = document.createElement('button');
    pill.type = 'button';
    pill.className = 'reader-toc-pill';
    pill.dataset.level = String(level);
    pill.textContent = text;
    pill.setAttribute('aria-controls', id);
    pill.addEventListener('click', () => {
      setActive(index);
      element.scrollIntoView?.({ behavior: 'instant', block: 'start' });
      jumpTop = scrollContainer.scrollTop;
    }, { signal: controller.signal });
    nav.append(pill);
  }
  scrollContainer.addEventListener('scroll', update, { passive: true, signal: controller.signal });
  update();
}
