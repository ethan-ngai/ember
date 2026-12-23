/** Takes pictures of the top of the built page: for link previews and for the README. Run `bun run preview-image`. */
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import sharp from 'sharp';

const dist = new URL('../dist/', import.meta.url).pathname;
const preview = new URL('../src/assets/preview.jpg', import.meta.url).pathname;
const readme = new URL('../../../.github/readme/', import.meta.url).pathname;
const work = await mkdtemp(join(tmpdir(), 'ember-preview-'));

/**
 * Leaves only the panel and the keyboard, with shadows on a transparent ground: the README is read on white and on
 * black. The shadow is on the parent, as a mask would cut it off, too.
 */
const readmeStyle = `<style>
  html { zoom: 2; }
  html, body { background: none !important; }
  header, footer, main > :not(.hero), .hero .offer, .hero .vignette { display: none !important; }
  .hero { padding-block-start: 2.5rem !important; }
  .hero .top { display: flex !important; justify-content: center; inline-size: 100% !important; }
  .hero .control { font-size: 1.15rem !important; }
  .hero .panel { background: #1c1d1f !important; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1) !important; }
  .hero .machine {
    inline-size: 72rem !important;
    margin-block: 3rem 0 !important;
    mask: url(/outline.png) 0 0 / 100% 100%, linear-gradient(#000 68%, transparent 90%);
    mask-composite: intersect;
  }
  .hero { filter: drop-shadow(0 1rem 1.5rem rgb(0 0 0 / 0.4)); }
</style>`;

/** The shape of the MacBook: everything between the first and last pixels that are not black, in rows and in columns. */
async function outline() {
  const picture = sharp(new URL('../src/assets/render/hero-dark-3840.avif', import.meta.url).pathname);
  const { data, info: { width, height, channels } } = await picture.raw().toBuffer({ resolveWithObject: true });
  const isLit = (x: number, y: number) => {
    const i = (y * width + x) * channels;
    return data[i]! + data[i + 1]! + data[i + 2]! > 24;
  };
  const columns = Array.from({ length: width }, (_, x) => {
    let top = 0;
    while (top < height && !isLit(x, top)) top++;
    return top;
  });
  const alpha = Buffer.alloc(width * height);
  for (let y = 0; y < height; y++) {
    let left = 0, right = width - 1;
    while (left < width && !isLit(left, y)) left++;
    while (right > left && !isLit(right, y)) right--;
    // It is symmetric, but the noise of the compression around its edges is not.
    const inset = Math.max(left, width - 1 - right);
    for (let x = inset; x < width - inset; x++) {
      if (y >= Math.max(columns[x]!, columns[width - 1 - x]!)) alpha[y * width + x] = 255;
    }
  }
  return sharp({ create: { width, height, channels: 3, background: '#000' } })
    .joinChannel(alpha, { raw: { width, height, channels: 1 } }).png().toBuffer();
}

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
    if (pathname === '/outline.png') return new Response(await outline());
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
  const hero = await capture('/readme', '2400,1500', ['--force-prefers-reduced-motion', '--default-background-color=00000000']);
  await hero.webp({ quality: 92, smartSubsample: true }).toFile(`${readme}hero.webp`);
  await sharp(new URL('../src/assets/icon.png', import.meta.url).pathname).resize(256).png().toFile(`${readme}icon.png`);
} finally {
  server.stop(true);
  await rm(work, { recursive: true, force: true });
}
