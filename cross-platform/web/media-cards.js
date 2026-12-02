import { element } from './dom.js';
import { languageFor, STRINGS } from './logic.js';
import { assetUrl } from './transport.js';

const kinds = new Set(['video', 'audio', 'web', 'file']);
const videoExt = /\.(?:mp4|m4v|webm|mov)$/i;
const audioExt = /\.(?:mp3|wav|m4a|aac|ogg|flac)$/i;
const hash = /^[a-f\d]{64}(?:\.[a-z\d]+)?$/i;
const labels = () => STRINGS[languageFor(document.documentElement?.lang || navigator.language || 'en')];

export function localAsset(target) {
  const value = target.trim().replace(/^<|>$/g, '');
  if (value.startsWith('assets/') && !/[\\:\x00-\x1f]/.test(value) &&
      value.split('/').every(part => part && !/[. ]$/.test(part))) return value;
  const writing = value.match(/^(?:atlas-image|atlas-asset):(?:\/\/)?([a-f\d]{64})(?:\.[a-z\d]+)?$/i);
  return writing?.[1] || (hash.test(value) ? value : null);
}

function destination(source, refs) {
  if (!source || /[\x00-\x1f\x7f]/.test(source)) return null;
  if (/^https?:\/\/[^/\\\s]/i.test(source) && !/[\\\s]/.test(source)) {
    try {
      const url = new URL(source);
      return { src: url.href, hostname: url.hostname, filename: url.pathname.split('/').pop() };
    } catch { return null; }
  }
  const asset = localAsset(source);
  if (asset) return { src: assetUrl(asset), asset, filename: source.split('/').pop() };
  const desktop = /^(?:file:\/\/(?:localhost)?\/|[a-z]:[\\/])/i.test(source);
  if (source.startsWith('//') || source.startsWith('assets/') ||
      (!desktop && /^[a-z][\w+.-]*:/i.test(source))) return null;
  const alias = Object.hasOwn(refs, source) && refs[source];
  const key = typeof alias === 'string' && localAsset(alias);
  if (key) return { src: assetUrl(key), asset: key, filename: source.split('/').pop() };
  // Flat attachments in older workspaces live under assets/ without a catalog row.
  if (/^[^/\\:?#]+\.[a-z\d]+$/i.test(source)) return { src: assetUrl(source), asset: source, filename: source };
  return { desktop: true, filename: source.split(/[\\/]/).pop() };
}

function descriptor(fields, refs) {
  const { kind, title, caption, duration } = fields;
  const sources = [fields.src, fields.file, fields.url].filter(Boolean);
  if (!kinds.has(kind) || sources.length !== 1) return null;
  const dest = destination(sources[0], refs);
  if (!dest || (kind === 'file' && dest.hostname && !dest.src.startsWith('https:'))) return null;
  const poster = destination(fields.poster, refs)?.src;
  return { kind, ...dest, poster, duration, caption,
    title: title || (kind === 'web' && dest.hostname) || dest.filename || dest.hostname || sources[0] };
}

export function parseMediaBlock(lines, refs = {}) {
  const fields = Object.create(null);
  for (const line of lines) {
    const colon = line.indexOf(':');
    if (colon < 0) continue;
    const value = line.slice(colon + 1).trim();
    if (value) fields[line.slice(0, colon).trim()] = value;
  }
  return descriptor(fields, refs);
}

export function inlineMedia(target, caption, refs = {}) {
  const src = target.trim().replace(/^<|>$/g, '');
  const kind = videoExt.test(src) ? 'video' : audioExt.test(src) ? 'audio' : null;
  if (!kind) return null;
  const media = descriptor({ kind, src, title: caption }, refs);
  return media?.asset ? media : null;
}

function durationLabel(raw) {
  if (/^\d+(?::[0-5]\d){1,2}$/.test(raw)) return raw;
  if (!/^\d+(?:\.\d+)?$/.test(raw) || !Number.isSafeInteger(Math.floor(Number(raw)))) return '';
  const seconds = Math.floor(Number(raw));
  return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0');
}

let activeAudio;
export function stopOtherAudio(current) {
  if (activeAudio && activeAudio !== current) activeAudio.pause();
  activeAudio = current;
}

let theater;
export function theaterOpen() { return Boolean(theater?.open); }

export function closeTheater() {
  if (!theater) return;
  const dialog = theater;
  theater = null;
  const video = dialog.querySelector('video');
  video.pause();
  video.removeAttribute('src');
  video.load();
  if (dialog.open) dialog.close();
  dialog.remove();
}

function openTheater(media, t) {
  closeTheater();
  stopOtherAudio(null);
  const dialog = element('dialog', 'media-theater');
  const video = element('video');
  video.controls = true;
  video.playsInline = true;
  video.preload = 'metadata';
  if (media.poster) video.poster = media.poster;
  const close = element('button', 'button theater-close', '×');
  close.type = 'button';
  close.setAttribute('aria-label', t.close);
  close.title = t.close;
  close.addEventListener('click', closeTheater);
  dialog.setAttribute('aria-label', media.title);
  dialog.addEventListener('cancel', event => { event.preventDefault(); closeTheater(); });
  dialog.addEventListener('close', () => { if (theater === dialog) closeTheater(); });
  dialog.addEventListener('click', event => { if (event.target === dialog) closeTheater(); });
  dialog.append(close, video);
  document.body.append(dialog);
  theater = dialog;
  dialog.showModal();
  video.src = media.src;
  video.play().catch(() => {}); // Native controls permit retry when autoplay is restricted.
}

export function renderMediaCard(media) {
  const t = labels();
  if (!media) return element('span', 'asset-unavailable', t.mediaUnavailable);
  const card = element('span', 'media-card media-' + media.kind);
  const duration = durationLabel(media.duration);
  const name = element('strong', 'media-title', media.title);
  if (media.kind === 'video' && !media.desktop) {
    const play = element('button', 'media-hero');
    play.type = 'button';
    play.setAttribute('aria-label', t.mediaPlay + ' · ' + media.title);
    play.setAttribute('aria-haspopup', 'dialog');
    if (media.poster) {
      const image = element('img');
      image.alt = '';
      image.loading = 'lazy';
      image.src = media.poster;
      image.addEventListener('error', () => image.remove(), { once: true });
      play.append(image);
    }
    const glyph = element('span', 'media-play', '▶');
    glyph.setAttribute('aria-hidden', 'true');
    play.append(glyph);
    if (duration) play.append(element('span', 'media-badge', duration));
    play.addEventListener('click', () => openTheater(media, t));
    card.append(play, name);
    if (media.caption) card.append(element('span', 'media-caption', media.caption));
    return card;
  }

  const extension = [media.filename, media.title].map(value => value?.match(/\.[a-z\d]+$/i)?.[0]).find(Boolean);
  const type = media.kind === 'file' && extension ? extension.toUpperCase() : media.kind.toUpperCase();
  card.append(name, element('span', 'media-badge media-type', type));
  const details = [media.desktop ? t.desktopFile : media.hostname || media.filename, media.caption];
  if (media.kind === 'audio' && duration) details.push(duration);
  const metadata = [...new Set(details.filter(value => value && value !== media.title))];
  if (!media.desktop && media.kind === 'audio') {
    const audio = element('audio');
    audio.controls = true;
    audio.preload = 'none';
    audio.src = media.src;
    audio.setAttribute('aria-label', media.title);
    const toggle = element('button', 'button media-action', t.mediaPlay);
    toggle.type = 'button';
    const status = element('span', 'media-error');
    status.setAttribute('role', 'status');
    toggle.addEventListener('click', () => {
      if (audio.paused) audio.play().catch(() => { status.textContent = t.playbackError; });
      else audio.pause();
    });
    audio.addEventListener('play', () => {
      if (audio.paused) return;
      stopOtherAudio(audio);
      status.textContent = '';
      toggle.textContent = t.mediaPause;
    });
    audio.addEventListener('pause', () => {
      if (activeAudio === audio && audio.paused) activeAudio = null;
      toggle.textContent = t.mediaPlay;
    });
    card.append(toggle, audio, status);
  } else if (!media.desktop) {
    const download = media.kind === 'file' && media.asset;
    const link = element('a', 'media-link media-action', download ? t.download : t.mediaOpen + ' ↗');
    link.href = media.src;
    link.target = '_blank';
    link.rel = 'noreferrer noopener';
    if (download) link.download = media.filename || media.title;
    card.append(link);
  }
  if (metadata.length) card.append(element('span', 'media-caption', metadata.join(' · ')));
  return card;
}
