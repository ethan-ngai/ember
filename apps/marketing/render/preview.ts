/** Takes pictures of the top of the built page: for link previews and for the README. Run `bun run preview-image`. */
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import sharp from 'sharp';

const dist = new URL('../dist/', import.meta.url).pathname;
const preview = new URL('../src/assets/preview.jpg', import.meta.url).pathname;
const readme = new URL('../../../.github/readme/', import.meta.url).pathname;
const work = await mkdtemp(join(tmpdir(), 'ember-preview-'));

/** Leaves only the panel and the keyboard, which is all the README needs under its own heading. */
const readmeStyle = `<style>
  html { zoom: 2; }
  header, .hero .offer { display: none !important; }
  .hero { padding-block-start: 3.5rem !important; }
  .hero .top { display: flex !important; justify-content: center; inline-size: 100% !important; }
  .hero .control { font-size: 1.15rem !important; }
  .hero .machine { inline-size: 76rem !important; margin-block-start: 3rem !important; }
</style>`;

/** Chrome takes the picture once everything has loaded, so this holds it back until the page has dimmed itself. */
const readmeWait = '<img src="/wait" alt="" hidden>';

const server = Bun.serve({
  port: 0,
  fetch: async (request) => {
    const { pathname } = new URL(request.url);
    if (pathname === '/wait') {
      await Bun.sleep(5000);
      return new Response();
    }
    if (pathname === '/readme') {
      const page = await Bun.file(join(dist, 'index.html')).text();
      return new Response(page.replace('</head>', () => `${readmeStyle}</head>`).replace('</body>', () => `${readmeWait}</body>`), { headers: { 'Content-Type': 'text/html' } });
    }
    return new Response(Bun.file(join(dist, pathname === '/' ? 'index.html' : pathname)));
  },
});

async function capture(path: string, size: string, flags: string[]) {
  const file = `${work}/page.png`;
  const chrome = Bun.spawn([
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '--headless=new', `--user-data-dir=${work}/profile`,
    '--hide-scrollbars', `--window-size=${size}`, ...flags,
    // Not `--virtual-time-budget`, which does not wait for the pictures of the keyboard to be decoded.
    '--timeout=9000',
    `--screenshot=${file}`, new URL(path, server.url).href,
  ], { stdout: 'ignore', stderr: 'ignore' });
  if (await chrome.exited) throw new Error('Chrome could not take the picture.');
  return sharp(file);
}

try {
  // 1200 x 630 is the shape that every network shows uncropped. Twice as large for sharp text.
  const page = await capture('/', '1200,630', ['--force-device-scale-factor=2']);
  await page.jpeg({ quality: 88, mozjpeg: true, chromaSubsampling: '4:4:4' }).toFile(preview);
  // Zoomed by the style instead: at a scale of 2, Chrome leaves out the keyboard once its light has changed.
  // Reduced motion skips the burning edge, so the keys go straight to the dim level.
  const hero = await capture('/readme', '2400,1280', ['--force-prefers-reduced-motion']);
  await hero.webp({ quality: 92, smartSubsample: true }).toFile(`${readme}hero.webp`);
  await sharp(new URL('../src/assets/icon.png', import.meta.url).pathname).resize(256).png().toFile(`${readme}icon.png`);
} finally {
  server.stop(true);
  await rm(work, { recursive: true, force: true });
}
