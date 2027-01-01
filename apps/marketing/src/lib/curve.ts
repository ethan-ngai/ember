/** The curve from light to brightness, mirrored from `LightCurve` in `Brightness.swift`. Both go from 0 to 1. */
export type Curve = readonly number[];

/** The app's own to begin with, one position on the slider for each stop. */
export const CURVES = {
  room: [0.1, 0.18, 0.3, 0.45, 0.5],
  screen: [0.1, 0.2, 0.3, 0.4, 0.5],
} as const satisfies Record<string, Curve>;
export type Source = keyof typeof CURVES;

/** The harmonic mean of the slopes on both sides, which keeps the cubic from overshooting. */
function slope(curve: Curve, stop: number): number {
  const before = stop > 0 ? curve[stop]! - curve[stop - 1]! : undefined;
  const after = stop < curve.length - 1 ? curve[stop + 1]! - curve[stop]! : undefined;
  if (before === undefined || after === undefined) return before ?? after ?? 0;
  return before * after > 0 ? (2 * before * after) / (before + after) : 0;
}

export function positionAt(curve: Curve, amount: number): number {
  const place = Math.min(Math.max(amount, 0), 1) * (curve.length - 1);
  const stop = Math.min(Math.floor(place), curve.length - 2);
  const t = place - stop;
  const start = curve[stop]!, end = curve[stop + 1]!;
  const bend = t * (1 - t) * ((1 - t) * slope(curve, stop) - t * slope(curve, stop + 1));
  const position = start + (end - start) * t * t * (3 - 2 * t) + bend;
  return Math.min(Math.max(position, Math.min(start, end)), Math.max(start, end));
}

/** How much light there is to begin with, where nothing else decides. */
export const LIGHT: Record<Source, number> = { room: 0.35, screen: 0.6 };
