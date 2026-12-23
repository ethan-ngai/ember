/**
 * Writes the keyboard's layout for Blender: `keys.json`, and `legends.html` to be photographed
 * on a Mac, which comes with the font on its keys: SF Compact, in its design for small text.
 */
import { drawing } from './glyphs';
import { COLUMNS, UNIT, keys, type Mark } from './keyboard';

const output = process.argv[2]!;

function draw(mark: Mark): string {
  if ('text' in mark) {
    const text = mark.text.replace('&', '&amp;').replace('<', '&lt;');
    return `<text x="${mark.x}" y="${mark.y}" font-size="${mark.size}" font-weight="${mark.weight}" text-anchor="${mark.align}">${text}</text>`;
  }
  const { line, filled, stroke = 1.6 } = drawing(mark.glyph);
  return `<g transform="translate(${mark.x} ${mark.y})">${filled ? `<path d="${filled}" fill="#fff"/>` : ''}${line ? `<path d="${line}" fill="none" stroke="#fff" stroke-width="${stroke}"/>` : ''}</g>`;
}

await Bun.write(`${output}/keys.json`, JSON.stringify({ unit: UNIT, columns: COLUMNS, keys }));
await Bun.write(`${output}/legends.html`, `<!doctype html><meta charset="utf-8"><style>
@font-face { font-family: Keys; font-weight: 1 1000; src: url(file:///System/Library/Fonts/SFCompact.ttf) }
body { margin: 0; background: #000 } svg { display: block; width: 100vw }
text { fill: #fff; font-family: Keys; font-optical-sizing: none; font-variation-settings: 'opsz' 17 }
</style><svg viewBox="0 0 ${COLUMNS * UNIT} ${6 * UNIT}" stroke-linecap="round" stroke-linejoin="round">${keys.flatMap((key) => key.marks.map(draw)).join('')}</svg>`);
