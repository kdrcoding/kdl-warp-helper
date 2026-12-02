// Renders docs/shots.html into the PNG screenshots used by the README.
// Usage: node docs/render.mjs   (needs the "playwright" package)
import { chromium } from 'playwright';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const names = { s1: '1-paste-link', s2: '2-tray-icon', s3: '3-tray-menu', s4: '4-kdl-window', s5: '5-log', s6: '6-finished' };

const browser = await chromium.launch();
const page = await browser.newPage({ deviceScaleFactor: 2 });
await page.goto(pathToFileURL(path.join(here, 'shots.html')).href);
for (const [id, name] of Object.entries(names)) {
  await page.locator('#' + id).screenshot({ path: path.join(here, name + '.png') });
  console.log('saved', name + '.png');
}
await browser.close();
