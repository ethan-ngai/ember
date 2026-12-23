import { drawnLight } from './level';
import { getLevel, setLevel } from './shared-level';

/** Pixels of the page for each one of the shades. */
const SHADE_SCALE = 6;

/**
 * Changes the shared level while a burning edge spreads over the hero keyboard: keys inside it already
 * have the new light, keys outside still have the old one, and keys on it flare up.
 *
 * @returns stops the animation where it is.
 */
export function sweep(keyboard: HTMLElement, from: HTMLElement, target: number, milliseconds: number): () => void {
  const light = keyboard.querySelector<HTMLElement>('[data-light]')!;
  const origin = getLevel();
  const before = drawnLight(origin);
  const after = drawnLight(target);
  const brightest = Math.max(before, after, 0.001);

  const area = keyboard.getBoundingClientRect();
  const flame = from.getBoundingClientRect();
  const share = (value: number) => Math.min(Math.max(value, 0), 1);
  const x = share((flame.x + flame.width / 2 - area.x) / area.width);
  const y = share((flame.y + flame.height / 2 - area.y) / area.height);

  const { offsetWidth: width, offsetHeight: height } = keyboard;
  const reach = Math.hypot(Math.max(x, 1 - x) * width, Math.max(y, 1 - y) * height);
  const edge = width * 0.11;

  const [lightShade, burnShade] = ['[data-light]', '[data-burn]'].map((layer) => shade(keyboard.querySelector(`${layer} canvas`)!));

  const start = performance.now();
  let request = 0;

  /** Darkens a layer around the flame: by distance from it, how much of the layer's light is left. */
  function shade(canvas: HTMLCanvasElement) {
    // Smooth, so a small one stretched over the layer looks the same as a mask, which costs far more.
    canvas.width = Math.ceil(width / SHADE_SCALE);
    canvas.height = Math.ceil(height / SHADE_SCALE);
    const context = canvas.getContext('2d')!;
    context.scale(canvas.width / width, canvas.height / height);
    return (stops: [distance: number, left: number][]) => {
      const last = stops.at(-1)![0];
      context.clearRect(0, 0, width, height);
      if (last <= 0) {
        context.fillStyle = `rgb(0 0 0 / ${1 - stops.at(-1)![1]})`;
      } else {
        const gradient = context.createRadialGradient(x * width, y * height, 0, x * width, y * height, last);
        stops.forEach(([distance, left], i) => {
          // Where the center cuts through a slope, start with the value it has there.
          const next = stops[i + 1];
          if (distance < 0 && next && next[0] > 0) left += (next[1] - left) * (-distance / (next[0] - distance));
          else if (distance < 0) return;
          gradient.addColorStop(Math.max(distance, 0) / last, `rgb(0 0 0 / ${1 - left})`);
        });
        context.fillStyle = gradient;
      }
      context.fillRect(0, 0, width, height);
    };
  }

  function finish() {
    cancelAnimationFrame(request);
    keyboard.removeAttribute('data-sweeping');
    setLevel(getLevel());
  }

  function frame(now: number) {
    const progress = share((now - start) / milliseconds);
    const eased = progress < 0.5 ? 2 * progress ** 2 : 1 - 2 * (1 - progress) ** 2;
    const front = eased * (reach + 2 * edge);
    setLevel(origin + (target - origin) * eased);

    light.style.setProperty('--light', String(brightest));
    lightShade!([[front - edge, after / brightest], [front, before / brightest]]);
    burnShade!([[front - 2 * edge, 0], [front - edge * 0.8, 0.55], [front - edge * 0.25, 1], [front + edge * 0.15, 0]]);
    if (progress < 1) request = requestAnimationFrame(frame);
    else finish();
  }

  keyboard.setAttribute('data-sweeping', '');
  request = requestAnimationFrame(frame);
  return finish;
}
