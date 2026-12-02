import { copyFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const root = new URL('../web/', import.meta.url);
const dist = new URL('dist/', root);
await mkdir(fileURLToPath(dist), { recursive: true });
await Promise.all(['index.html', 'studio.css', 'app.js', 'canvas.js', 'atlas-jump.js', 'freehand.js', 'transport.js', 'logic.js', 'markdown.js', 'lightbox.js', 'theme.js', 'pupu.js', 'workbench.js', 'export-menu.js', 'history.js', 'templates.js', 'review-hub.js', 'palette.js', 'card-links.js', 'minimap.js', 'board-edits.js', 'lan-share.js', 'github-sync.js']
  .map(name => copyFile(new URL(name, root), new URL(name, dist))));
