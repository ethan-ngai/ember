/** Turns the renders into the page's layers. The burning edge is the backlight, recolored by its heat. */
import { copyFile, exists, mkdir } from 'node:fs/promises';
import sharp from 'sharp';

const folder = process.argv[2]!;
const assets = new URL('../src/assets/render/', import.meta.url).pathname;
/** From no light to the most. */
const heat = [[0, 0, 0], [140, 33, 13], [255, 107, 41], [255, 204, 107], [255, 240, 214]];

/** The backlight as an eye sees it in the dark: with a soft bloom around whatever is bright. */
async function backlight(picture: string | Buffer, bloom: number) {
  const light = await sharp(picture).removeAlpha().toBuffer();
  const { width } = await sharp(light).metadata();
  const halos = await Promise.all([[0.0013, 0.26], [0.005, 0.24]].map(([radius, strength]) =>
    sharp(light).blur(width * radius!).linear(strength! * bloom, 0).toBuffer(),
  ));
  return sharp(light).composite(halos.map((input) => ({ input, blend: 'add' as const }))).removeAlpha();
}

async function burning(picture: string) {
  const { data, info } = await (await backlight(picture, 1.5)).raw().toBuffer({ resolveWithObject: true });
  for (let i = 0; i < data.length; i += 3) {
    const place = Math.min(data[i + 1]! / 255, 0.999) * (heat.length - 1);
    const from = heat[Math.floor(place)]!, to = heat[Math.floor(place) + 1]!;
    for (let c = 0; c < 3; c++) data[i + c] = from[c]! + (to[c]! - from[c]!) * (place % 1);
  }
  return sharp(data, { raw: { width: info.width, height: info.height, channels: 3 } });
}

/** Close together: a picture larger than its place on the page costs memory as well as time. */
const WIDTHS = [1280, 1600, 1920, 2240, 2640, 3040, 3456, 3840];
/** Those at which the strips of `savePress` start on whole pixels; see `surroundings` in `keyboard.py`. */
const STRIP_WIDTHS = [1280, 2560, 3840];
/** Barely compressed: the dark gradients and the grain of the metal are the first things to go. */
const avif = { quality: 70, tune: 'iq', chromaSubsampling: '4:2:0', effort: 6 } as const;

async function save(name: string, image: sharp.Sharp) {
  const picture = sharp(await image.png().toBuffer());
  for (const width of WIDTHS) {
    await picture.clone().resize(width).avif(avif).toFile(`${assets}${name}-${width}.avif`);
  }
}

/** The steps of a key going down, one below the other, in strips that fit over the picture of all keys. */
async function savePress(key: string, area: number[], steps: number) {
  for (const layer of ['dark', 'light']) {
    const still = `${folder}/keys-${layer}.png`;
    const { width: full, height: fullHeight } = await sharp(still).metadata();
    const [left, top, width, height] = area.map((share, i) => Math.round(share * (i % 2 ? fullHeight : full))) as [number, number, number, number];
    const box = { left, top, width, height };
    // Blends into the still picture at its edges, where nothing moves.
    const fade = Buffer.from(Array.from({ length: width * height }, (_, i) => {
      const x = i % width, y = Math.floor(i / width);
      return 255 * Math.min(Math.min(x, y, width - 1 - x, height - 1 - y) / (full * 0.006), 1);
    }));
    const frames = await Promise.all(Array.from({ length: steps }, async (_, i) => {
      const part = await sharp(`${folder}/keys-${key}-${i + 1}-${layer}.png`).extract(box).removeAlpha().toBuffer();
      const input = await sharp(part).joinChannel(fade, { raw: { width, height, channels: 1 } }).png().toBuffer();
      const whole = await sharp(still).removeAlpha().composite([{ input, left, top }]).png().toBuffer();
      const lit = layer === 'light' ? await (await backlight(whole, 1)).png().toBuffer() : whole;
      return sharp(lit).extract(box).png().toBuffer();
    }));
    for (const size of STRIP_WIDTHS) {
      const w = Math.round(area[2]! * size), h = Math.round((height / width) * w);
      const strip = sharp({ create: { width: w, height: h * steps, channels: 3, background: '#000' } });
      const parts = await Promise.all(frames.map(async (frame, i) => ({ input: await sharp(frame).resize(w, h, { fit: 'fill' }).toBuffer(), left: 0, top: i * h })));
      await strip.composite(parts).avif(avif).toFile(`${assets}keys-${key}-${layer}-${size}.avif`);
    }
  }
}

await mkdir(assets, { recursive: true });
for (const view of ['hero', 'keys', 'side', 'desk']) {
  if (!await exists(`${folder}/${view}-dark.png`)) continue;
  await save(`${view}-dark`, sharp(`${folder}/${view}-dark.png`).removeAlpha());
  await save(`${view}-light`, await backlight(`${folder}/${view}-light.png`, 1));
  for (const layer of view === 'desk' ? ['day', 'lamp'] : []) await save(`${view}-${layer}`, sharp(`${folder}/${view}-${layer}.png`).removeAlpha());
  // Only the hero's light burns.
  if (view === 'hero') await save('hero-burn', await burning(`${folder}/${view}-light.png`));
}
if (await exists(`${folder}/places.json`)) {
  await copyFile(`${folder}/places.json`, `${assets}places.json`);
  const { steps, keys } = await Bun.file(`${folder}/places.json`).json();
  for (const [key, { area }] of Object.entries<{ area: number[] }>(keys)) await savePress(key, area, steps);
}
