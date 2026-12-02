import { envelope } from './logic.js';

const light = { canvasBg: '#F7F3E8', surfaceBg: '#FAF6ED', ink: '#1E2E3B', accent: '#2A4C5D', brass: '#B5966A' };
const dark = { canvasBg: '#171B1F', surfaceBg: '#20262C', ink: '#ECE6DA', accent: '#8BB8D4', brass: '#D4B27D' };
const fontFamily = '"Iowan Old Style", "Noto Serif SC", "Songti SC", Georgia, serif';

export const appearanceKey = 'living-atlas.appearance';
export const appearances = ['light', 'dark', 'system'];

export function hostTheme(preference, systemDark) {
  const appearance = preference === 'dark' || (preference === 'system' && systemDark) ? 'dark' : 'light';
  return { appearance, ...(appearance === 'dark' ? dark : light), fontFamily };
}

export function postWidget(frame, binding, payload) {
  frame?.postMessage({ atlasHost: payload, binding }, '*');
}

export function pushWidgetTheme(frame, binding, theme, context = {}) {
  if (binding) postWidget(frame, binding, envelope('contextChanged', { ...context, hostTheme: theme }));
}
