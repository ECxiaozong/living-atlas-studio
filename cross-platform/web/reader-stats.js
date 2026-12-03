import { inlineTokens } from './atlas-jump.js';
import { element } from './dom.js';
import { languageFor, words } from './logic.js';

export function cardReadingParts(card) {
  const body = card.display_markdown ?? card.saved_markdown;
  return [card.question !== body ? card.question : '', body, card.ocr];
}

export function readingTotals(cjkCount, latinWordCount) {
  const totalUnits = cjkCount + latinWordCount;
  const minutes = Math.ceil(cjkCount / 300 + latinWordCount / 220);
  return { totalUnits, cjkCount, latinWordCount, minutes };
}

export function countReadableUnits(markdownOrText) {
  let cjkCount = 0;
  let latinWordCount = 0;
  function count(text) {
    const normalized = text.normalize('NFC');
    cjkCount += (normalized.match(/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}ー]/gu) ?? []).length;
    latinWordCount += (normalized.match(/[\p{Script=Latin}\p{Nd}]+(?:['’][\p{Script=Latin}\p{Nd}]+)*/gu) ?? []).length;
  }

  let fence;
  for (const line of (markdownOrText ?? '').split(/\r?\n/)) {
    const body = line.replace(/^(?: *> ?)+/, '');
    const marker = body.match(/^ {0,3}(`{3,}|~{3,})(.*)$/);
    if (fence) {
      if (marker?.[1].startsWith(fence) && !marker[2].trim()) fence = undefined;
      else count(body);
    } else if (marker) {
      fence = marker[1];
    } else {
      const prose = body.replace(/^\s*(?:\d+[.)]|[-+*])\s+(?:\[[xX ]\]\s+)?/, '');
      for (const token of inlineTokens(prose)) count(token.value);
    }
  }
  return readingTotals(cjkCount, latinWordCount);
}

export function formatReadingMeta({ totalUnits, minutes }, lang) {
  if (!totalUnits) return '';
  const copy = words[languageFor(lang)];
  return (totalUnits === 1 ? copy.readerUnit : copy.readerUnits)
    .replace('{n}', totalUnits).replace('{minutes}', minutes);
}

function readingCaption(source, lang) {
  return formatReadingMeta(countReadableUnits(source), lang);
}

export function createReadingMeta(source, lang) {
  const text = readingCaption(source, lang);
  return text ? element('span', 'reader-reading-meta', text) : null;
}

export function createLiveReadingMeta(textarea, lang) {
  const meta = element('span', 'reader-reading-meta', readingCaption(textarea.value, lang));
  textarea.addEventListener('input', () => { meta.textContent = readingCaption(textarea.value, lang); });
  return meta;
}

export function createReaderProgressTracker(scrollEl, barEl, backToTop) {
  const controller = new AbortController();
  let editing = false;
  function scrollToTop() {
    const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
    scrollEl.scrollTo({ top: 0, behavior: reducedMotion ? 'auto' : 'smooth' });
  }
  function update() {
    if (controller.signal.aborted) return;
    if (backToTop) backToTop.hidden = editing || !(scrollEl.scrollTop >= 480);
    const range = scrollEl.scrollHeight - scrollEl.clientHeight;
    barEl.hidden = editing || range <= 24;
    const ratio = barEl.hidden ? 0 : Math.min(1, Math.max(0, scrollEl.scrollTop / range));
    barEl.style.setProperty('--progress', String(ratio));
  }
  scrollEl.addEventListener('scroll', update, { passive: true, signal: controller.signal });
  backToTop?.addEventListener('click', () => {
    if (!backToTop.hidden) scrollToTop();
  }, { signal: controller.signal });
  // Images, links and the pager can change the scroll range after the dialog opens.
  const resize = globalThis.ResizeObserver && new ResizeObserver(update);
  if (resize) {
    resize.observe(scrollEl);
    for (const child of scrollEl.children) resize.observe(child);
  }
  update();
  return {
    update, scrollToTop,
    setEditing(value) { editing = value; update(); },
    destroy() {
      controller.abort();
      resize?.disconnect();
      barEl.hidden = true;
      if (backToTop) backToTop.hidden = true;
    },
  };
}
