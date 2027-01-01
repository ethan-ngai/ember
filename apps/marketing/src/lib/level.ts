/**
 * The app's brightness scale, mirrored from `KeyboardLevel.swift` and `DutyScale`. A level is its slider
 * position from 0 to 1: off, then Ember's range, then the range macOS handles.
 */
export const DIM_START = 0.05;
export const NATIVE_START = 0.5;
/** Dimmer step of the lowest level macOS holds, as measured on a MacBook Pro. */
export const FLOOR_DUTY = 54;

const DIM_SPAN = NATIVE_START - DIM_START;
const NATIVE_MINIMUM = 1 / 16;
const STEEPNESS = 3.2;

export const positionForDepth = (depth: number) => DIM_START + depth * DIM_SPAN;
export const STANDARD_DIM = positionForDepth(0.4);
export const DETENTS = [positionForDepth(0), STANDARD_DIM, positionForDepth(0.7), NATIVE_START];

export const isDim = (position: number) => position > 0 && position < NATIVE_START;

/** Applies the gap between off and the dimmest level. */
export function normalize(position: number): number {
  if (position < DIM_START / 2) return 0;
  return Math.min(Math.max(position, DIM_START), 1);
}

export function levelName(position: number): string {
  if (position === 0) return 'Off';
  if (isDim(position)) {
    const depth = (position - DIM_START) / DIM_SPAN;
    return depth < 0.2 ? 'Faint' : depth < 0.55 ? 'Dim' : 'Soft';
  }
  const brightness = NATIVE_MINIMUM + ((position - NATIVE_START) / NATIVE_START) * (1 - NATIVE_MINIMUM);
  return brightness <= 0.3 ? 'Low' : brightness <= 0.7 ? 'Medium' : 'Bright';
}

/** On macOS's own scale, carried on below its minimum of 6%. */
export function percentage(position: number): string {
  if (position === 0) return '';
  if (isDim(position)) return `${((dutyForPosition(position) / FLOOR_DUTY) * NATIVE_MINIMUM * 100).toFixed(1)}%`;
  return `${Math.round((NATIVE_MINIMUM + ((position - NATIVE_START) / NATIVE_START) * (1 - NATIVE_MINIMUM)) * 100)}%`;
}

/** Step of the 960-step dimmer, up to the lowest one macOS holds. */
export function dutyForPosition(position: number): number {
  if (position === 0) return 0;
  if (position >= NATIVE_START) return FLOOR_DUTY;
  const curve = Math.expm1(STEEPNESS * ((position - DIM_START) / DIM_SPAN)) / Math.expm1(STEEPNESS);
  return 1 + Math.round(curve * (FLOOR_DUTY - 2));
}

export function positionForDuty(duty: number): number {
  if (duty <= 0) return 0;
  if (duty >= FLOOR_DUTY) return NATIVE_START;
  // Several positions share a duty; prefer the one the slider catches on.
  const detent = DETENTS.find((position) => dutyForPosition(position) === duty);
  if (detent !== undefined) return detent;
  const curve = (duty - 1) / (FLOOR_DUTY - 2);
  return positionForDepth(Math.log1p(curve * Math.expm1(STEEPNESS)) / STEEPNESS);
}

function stops(fine: boolean): number[] {
  // The app also skips these two: they round to the same dimmer step as the one before.
  const depths = Array.from({ length: fine ? 20 : 10 }, (_, i) => (fine ? i : i * 2)).filter((n) => n !== 1 && n !== 3);
  const native = fine ? 32 : 16;
  const first = native / 16;
  return [
    0,
    ...depths.map((n) => positionForDepth(n / 20)),
    ...Array.from(
      { length: native - first + 1 },
      (_, i) => NATIVE_START + (i / (native - first)) * (1 - NATIVE_START),
    ),
  ];
}

export function stepped(position: number, up: boolean, fine = false): number {
  const all = stops(fine);
  const next = up ? all.find((s) => s > position + 0.001) : all.findLast((s) => s < position - 0.001);
  return next ?? position;
}

/** Opacity of drawn light. Spread out for the eye; a screen cannot show the true ratios. */
export function drawnLight(position: number): number {
  if (position === 0) return 0;
  if (position < NATIVE_START) return 0.18 + ((position - DIM_START) / DIM_SPAN) * 0.34;
  return 0.52 + ((position - NATIVE_START) / NATIVE_START) * 0.48;
}
