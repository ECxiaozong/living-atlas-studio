import { copyFile, mkdir, readdir } from 'node:fs/promises';

const root = new URL('../web/', import.meta.url);
const dist = new URL('dist/', root);
await mkdir(new URL('fonts/', dist), { recursive: true });
const modules = (await readdir(root)).filter(name => name.endsWith('.js'));
const files = ['index.html', 'studio.css', ...modules,
  'fonts/Excalifont-Regular.ttf', 'fonts/Excalifont-OFL.txt',
  'fonts/FiraCode-Regular.ttf', 'fonts/FiraCode-OFL.txt'];
await Promise.all(files.map(name => copyFile(new URL(name, root), new URL(name, dist))));
