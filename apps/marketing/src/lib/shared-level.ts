import { drawnLight } from './level';
import { keepLive, whileVisible } from './live';

/** The brightness shown across the page: one keyboard, seen in several places. */
let current = 1;
const listeners = new Set<(position: number) => void>();
/** Those of elements that are off screen. */
const waiting = new Set<(position: number) => void>();
let timer = 0;

export const getLevel = () => current;

export function setLevel(position: number) {
  current = position;
  for (const listener of listeners) listener(position);
  clearTimeout(timer);
  timer = window.setTimeout(() => waiting.forEach((listener) => listener(current)), 100);
}

/** Calls back right away and on every change. */
export function onLevel(listener: (position: number) => void) {
  listeners.add(listener);
  listener(current);
}

/** Like `onLevel`, but while the element is off screen, it only follows once the level rests. */
export function followLevel(element: Element, listener: (position: number) => void) {
  waiting.add(listener);
  listener(current);
  whileVisible(element, () => {
    waiting.delete(listener);
    onLevel(listener);
  }, () => {
    listeners.delete(listener);
    waiting.add(listener);
  });
}

for (const light of document.querySelectorAll<HTMLElement>('[data-light="hero"], [data-light="shared"]')) {
  followLevel(light, (position) => {
    const opacity = String(drawnLight(position));
    // Not compared with the last level: `sweep.ts` sets it too.
    if (opacity === (light.style.getPropertyValue('--light') || '1')) return;
    keepLive(light.parentElement!);
    light.style.setProperty('--light', opacity);
  });
}
