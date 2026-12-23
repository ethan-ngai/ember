/** Key symbols as path data around the origin, traced from a photo taken straight from above, on a key 85 units wide. */
type Drawing = { line?: string; filled?: string; stroke?: number };

const ring = (r: number, x = 0, y = 0) => `M${x - r} ${y}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0z`;
const around = (draw: (x: number, y: number) => string) =>
  Array.from({ length: 8 }, (_, i) => {
    const angle = (i / 8) * 2 * Math.PI;
    return draw(Math.sin(angle), -Math.cos(angle));
  }).join('');
const n = (value: number) => value.toFixed(2);

export const glyphs = {
  dimmer: { line: ring(3.8), filled: around((x, y) => ring(1.05, +n(x * 7.7), +n(y * 7.7))), stroke: 1.6 },
  brighter: { line: ring(3.9) + around((x, y) => `M${n(x * 7.2)} ${n(y * 7.2)}L${n(x * 8.9)} ${n(y * 8.9)}`), stroke: 1.6 },
  windows: { line: 'M-10.7 -7H-1.7Q-.7 -7 -.7 -5.9V-1.4Q-.7 -.4 -1.7 -.4H-10.7Q-11.7 -.4 -11.7 -1.4V-5.9Q-11.7 -7 -10.7 -7ZM-8.4 3H-.9Q.1 3 .1 4V7.4Q.1 8.4 -.9 8.4H-8.4Q-9.3 8.4 -9.3 7.4V4Q-9.3 3 -8.4 3ZM4.4 -5.6H10.8Q11.7 -5.6 11.7 -4.6V6.2Q11.7 7.2 10.8 7.2H4.4Q3.4 7.2 3.4 6.2V-4.6Q3.4 -5.6 4.4 -5.6Z' },
  // The handle is thicker than the ring.
  search: { line: `${ring(6.3, -1.3, -1.3)}M2.9 3.6L7.2 8M3.6 2.9L7.9 7.3` },
  mic: { line: 'M-2.7 -6.1A2.7 2.7 0 0 1 2.7 -6.1V-.1A2.7 2.7 0 0 1 -2.7 -.1ZM-6 -1.9V-.1A6.1 6.1 0 0 0 6 -.1V-1.9M0 6V9.5M-4 9.5H4' },
  moon: { line: 'M8.6 3.4A8.6 8.6 0 1 1 -2.1 -8.4A8.3 8.3 0 0 0 8.6 3.4Z' },
  rewind: { line: 'M-1-6v12L-12 0zM11-6v12L0 0z', stroke: 1.6 },
  play: { line: 'M-11.5-6.4v12.8L.2 0zM5.2-6.2V6.2M10.6-6.2V6.2', stroke: 1.6 },
  forward: { line: 'M1-6v12L12 0zM-11-6v12L0 0z', stroke: 1.6 },
  mute: { line: 'M-7.6 -7.5L7.5 7.9M-.8 -4L2.5 -7Q3.6 -7.9 3.6 -6.6V.7M-5.6 -2.4V.9Q-5.6 2.5 -4 2.5H-2.6Q-1.6 2.5 -.9 3.2L3.2 6.9' },
  quiet: { line: 'M-7.1 -1.3Q-7.1 -2.7 -5.7 -2.7H-4.1Q-3.1 -2.7 -2.4 -3.3L.8 -6.4Q2.1 -7.6 2.1 -6.2V6.2Q2.1 7.6 .8 6.4L-2.4 3.3Q-3.1 2.7 -4.1 2.7H-5.7Q-7.1 2.7 -7.1 1.3ZM5.9 -3.1Q8.2 0 5.9 3.3' },
  loud: { line: 'M-11.1 -1.3Q-11.1 -2.7 -9.8 -2.7H-8.1Q-7.1 -2.7 -6.4 -3.3L-3.2 -6.4Q-1.9 -7.6 -1.9 -6.2V6.2Q-1.9 7.6 -3.2 6.4L-6.4 3.3Q-7.1 2.7 -8.1 2.7H-9.8Q-11.1 2.7 -11.1 1.3ZM2.1 -3.1Q4.4 0 2.1 3.3M5.4 -5.7Q8.8 0 5.4 5.6M8.8 -8.2Q13.6 0 8.8 8' },
  tab: { line: 'M-9 0H8.2M1.1 -6.7L8.4 0L1.1 6.7M9.1 -6.9V6.9' },
  capsLock: { line: 'M0 -9.4Q.4 -9.4 .8 -9L8.8 -1.4Q9.5 -.7 8.5 -.7H4.2V2.5Q4.2 3.3 3.5 3.3H-3.5Q-4.2 3.3 -4.2 2.5V-.7H-8.5Q-9.5 -.7 -8.8 -1.4L-.8 -9Q-.4 -9.4 0 -9.4ZM-3 6.4H3Q4.2 6.4 4.2 7.7V8.2Q4.2 9.5 3 9.5H-3Q-4.2 9.5 -4.2 8.2V7.7Q-4.2 6.4 -3 6.4Z' },
  shift: { line: 'M0 -8.4Q.4 -8.4 .8 -8L8.8 -.4Q9.5 .4 8.5 .4H4.2V7.7Q4.2 8.4 3.5 8.4H-3.5Q-4.2 8.4 -4.2 7.7V.4H-8.5Q-9.5 .4 -8.8 -.4L-.8 -8Q-.4 -8.4 0 -8.4Z' },
  delete: { line: 'M-1.6 -8.1H8.2Q9.8 -8.1 9.8 -6.4V6.4Q9.8 8.1 8.2 8.1H-1.6Q-2.3 8.1 -2.8 7.6L-9.3 .9Q-9.8 0 -9.3 -.9L-2.8 -7.6Q-2.3 -8.1 -1.6 -8.1ZM-1.4 -3.3L5.6 3.6M5.6 -3.3L-1.4 3.6' },
  return: { line: 'M1.2 -8.2H7.1Q9.1 -8.2 9.1 -6.1V.2Q9.1 2.3 7.1 2.3H-8.9M-3.3 -3.6L-9.1 2.3L-3.3 8.2' },
  caret: { line: 'M-5.7 4L0 -4L5.7 4' },
  tilde: { line: 'M-5.3 1.3Q-5 -1.4 -2.8 -1.4Q-1.4 -1.4 0 0Q1.4 1.4 2.8 1.4Q5 1.4 5.3 -1.2' },
  grave: { line: 'M-2.3-2.7L2.3 2.7', stroke: 2 },
  quote: { line: 'M.7-3.3L-.7 3.3', stroke: 1.9 },
  quotes: { line: 'M-2-3.3L-3.4 3.3M3.4-3.3L2 3.3', stroke: 1.9 },
  less: { line: 'M5.5-7.2L-5.5 0L5.5 7.2', stroke: 1.9 },
  greater: { line: 'M-5.5-7.2L5.5 0L-5.5 7.2', stroke: 1.9 },
  globe: { line: `${ring(9.5)}M-9.5 0H9.5M-8-5H8M-8 5H8M0-9.5V9.5M0-9.5c6 5 6 14 0 19c-6-5-6-14 0-19z`, stroke: 1.2 },
  control: { line: 'M-7.2 4L0-4 7.2 4', stroke: 1.7 },
  option: { line: 'M-9-8.5h5.6L3.4 8.5h5.6M2.8-8.5H9', stroke: 1.7 },
  command: {
    line: 'M-3.1-3.1H3.1V3.1H-3.1zM-3.1-3.1V-5.8A2.7 2.7 0 1 0-5.8-3.1zM3.1-3.1H5.8A2.7 2.7 0 1 0 3.1-5.8zM3.1 3.1V5.8A2.7 2.7 0 1 0 5.8 3.1zM-3.1 3.1H-5.8A2.7 2.7 0 1 0-3.1 5.8z',
  },
  light: { filled: ring(3.2) },
  arrowLeft: { filled: 'M5-4.4V4.4L-5 0z' },
  arrowRight: { filled: 'M-5-4.4V4.4L5 0z' },
  arrowUp: { filled: 'M-4.4 5H4.4L0-5z' },
  arrowDown: { filled: 'M-4.4-5H4.4L0 5z' },
} satisfies Record<string, Drawing>;

export type Glyph = keyof typeof glyphs;
export const drawing = (glyph: Glyph): Drawing => glyphs[glyph];
