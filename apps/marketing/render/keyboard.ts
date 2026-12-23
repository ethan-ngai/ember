import type { Glyph } from './glyphs';

type Side = 'left' | 'right';

/** Measured on a photo of a MacBook Pro taken straight from above, in hundredths of the distance between two letter keys. */
export const UNIT = 100;
export const COLUMNS = 14.5;
const GAP = 15;
const CAP = UNIT - GAP;
const RADIUS = 7.5;
/** Between the halves of the up and down arrows. */
const SPLIT = 4;

export type Mark =
  | { text: string; x: number; y: number; size: number; weight: number; align: 'start' | 'middle' | 'end' }
  | { glyph: Glyph; x: number; y: number };

type Spec = {
  /** In units of a letter key, gap included. */
  width: number;
  name?: string;
  half?: 'lower' | 'upper';
  isSensor?: boolean;
  /** The legend on a cap of this width. */
  marks?: (width: number) => Mark[];
};

const letter = (text: string): Spec => ({
  width: 1,
  name: text,
  marks: (w) => [{ text, x: w / 2, y: 53.3, size: 30, weight: 400, align: 'middle' }],
});

/** Characters whose shape or place on the keys is not the font's, with their middle's height. */
const DRAWN: Record<string, { glyph: Glyph; y: number }> = {
  '~': { glyph: 'tilde', y: 24.1 },
  '`': { glyph: 'grave', y: 54 },
  '^': { glyph: 'caret', y: 20.2 },
  '"': { glyph: 'quotes', y: 22.3 },
  "'": { glyph: 'quote', y: 57.6 },
  '<': { glyph: 'less', y: 25 },
  '>': { glyph: 'greater', y: 25 },
};

function pair(text: string): Spec {
  const [upper, lower] = [text[0]!, text[1]!];
  const isDigit = /\d/.test(lower);
  const mark = (character: string, y: number, size: number, w: number): Mark => {
    const drawn = DRAWN[character];
    if (drawn) return { ...drawn, x: w / 2 };
    return { text: character, x: w / 2, y, size, weight: 400, align: 'middle' };
  };
  return {
    width: 1,
    name: lower,
    marks: (w) => [
      // The underscore is printed as a dash, at the height of the other symbols.
      upper === '_' ? mark('–', 42, 28, w) : mark(upper, isDigit ? 29.5 : 35.5, isDigit ? 19.8 : 29, w),
      mark(lower, 70, 30, w),
    ],
  };
}

const functionKey = (glyph: Glyph, index: number): Spec => ({
  width: 1,
  name: `F${index + 1}`,
  marks: (w) => [
    { glyph, x: w / 2, y: 29.4 },
    { text: `F${index + 1}`, x: w / 2, y: 69.8, size: 12.8, weight: 560, align: 'middle' },
  ],
});

const word = (text: string, side: Side, w: number): Mark => ({
  text, x: side === 'left' ? 11.6 : w - 11.6, y: 69.8, size: 18.4, weight: 400, align: side === 'left' ? 'start' : 'end',
});

/** A wide key with a symbol in its lower outer corner. */
const symbol = (width: number, glyph: Glyph, side: Side): Spec => ({
  width,
  name: `${glyph} ${side}`,
  marks: (w) => [
    { glyph, x: side === 'left' ? 24.3 : w - (glyph === 'delete' ? 26 : 24.8), y: 61.5 },
    ...(glyph === 'capsLock' ? [{ glyph: 'light', x: 17.8, y: 18.6 } as const] : []),
  ],
});

const modifier = (width: number, glyph: Glyph, side: Side): Spec => ({
  width,
  name: `${glyph} ${side}`,
  marks: (w) => [{ glyph, x: side === 'left' ? 22.2 : w - 22.2, y: glyph === 'control' ? 19.8 : 23.4 }, word(glyph, side, w)],
});

const arrow = (glyph: Glyph, half: 'lower' | 'upper', width = 1): Spec => ({
  width, name: glyph, half, marks: (w) => [{ glyph, x: w / 2, y: (CAP - SPLIT) / 4 }],
});

const letters = (text: string) => [...text].map(letter);
const pairs = (text: string) => text.split(' ').map(pair);

const functionGlyphs: Glyph[] = [
  'dimmer', 'brighter', 'windows', 'search', 'mic', 'moon', 'rewind', 'play', 'forward', 'mute', 'quiet', 'loud',
];

/** The US layout. Every row is 14.5 units wide. */
const rows: Spec[][] = [
  [{ width: 1.5, name: 'esc', marks: (w) => [word('esc', 'left', w)] }, ...functionGlyphs.map(functionKey), { width: 1, isSensor: true }],
  [...pairs('~` !1 @2 #3 $4 %5 ^6 &7 *8 (9 )0 _- +='), symbol(1.5, 'delete', 'right')],
  [symbol(1.5, 'tab', 'left'), ...letters('QWERTYUIOP'), ...pairs('{[ }] |\\')],
  [symbol(1.75, 'capsLock', 'left'), ...letters('ASDFGHJKL'), ...pairs(`:; "'`), symbol(1.75, 'return', 'right')],
  [symbol(2.25, 'shift', 'left'), ...letters('ZXCVBNM'), ...pairs('<, >. ?/'), symbol(2.25, 'shift', 'right')],
  [
    { width: 1, name: 'fn', marks: (w) => [{ glyph: 'globe', x: 24.4, y: 60.3 }, word('fn', 'right', w)] },
    modifier(1, 'control', 'left'),
    modifier(1, 'option', 'left'),
    modifier(1.25, 'command', 'left'),
    { width: 5 },
    modifier(1.25, 'command', 'right'),
    modifier(1, 'option', 'right'),
    arrow('arrowLeft', 'lower'),
    // Shares its place with the down arrow, which follows it.
    arrow('arrowUp', 'upper', 0),
    arrow('arrowDown', 'lower'),
    arrow('arrowRight', 'lower'),
  ],
];

export type Key = {
  name?: string;
  row: number;
  x: number;
  y: number;
  w: number;
  h: number;
  /** Radius of the upper and of the lower corners. */
  radii: [upper: number, lower: number];
  isSensor: boolean;
  /** With a raised bar for finding it blindly. */
  isHome: boolean;
  /** Already moved to the key's place. */
  marks: Mark[];
};

export const keys: Key[] = rows.flatMap((row, rowIndex) => {
  let left = 0;
  return row.map((spec) => {
    const x = left * UNIT + GAP / 2;
    left += spec.width;
    const w = (spec.width || 1) * UNIT - GAP;
    const h = spec.half ? (CAP - SPLIT) / 2 : CAP;
    const y = rowIndex * UNIT + GAP / 2 + (spec.half === 'lower' ? CAP - h : 0);
    return {
      name: spec.name,
      row: rowIndex,
      x, y, w, h,
      radii: spec.name === 'arrowUp' ? [RADIUS, 1.5] : spec.name === 'arrowDown' ? [1.5, RADIUS] : [RADIUS, RADIUS],
      isSensor: spec.isSensor ?? false,
      isHome: spec.name === 'F' || spec.name === 'J',
      marks: (spec.marks?.(w) ?? []).map((mark) => ({ ...mark, x: x + mark.x, y: y + mark.y })),
    };
  });
});
