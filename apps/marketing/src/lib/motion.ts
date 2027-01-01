const isStill = matchMedia('(prefers-reduced-motion: reduce)').matches;
const EASE = 'cubic-bezier(0.2, 0.8, 0.2, 1)';

/**
 * Replaces an element's text: the new text slides in from below, or from above when `direction` is -1. With
 * `fit`, the element grows or shrinks to its new size on that side, which moves what is next to it.
 */
export function changeText(element: HTMLElement, text: string, { direction = 1, fit }: { direction?: 1 | -1; fit?: 'width' | 'height' } = {}) {
  if (element.textContent === text) return;
  const before = element.getBoundingClientRect();
  element.textContent = text;
  if (isStill) return;
  const after = element.getBoundingClientRect();
  for (const animation of element.getAnimations()) animation.cancel();
  element.animate({ opacity: [0, 1], transform: [`translateY(${direction * 0.45}em)`, 'none'] }, { duration: 260, easing: EASE });
  if (fit && Math.abs(after[fit] - before[fit]) > 0.5) {
    element.animate({ [fit]: [`${before[fit]}px`, `${after[fit]}px`] }, { duration: 260, easing: EASE });
  }
}

const lastRoll = new WeakMap<Element, number>();

/** Changes a number like the app does: the digits that differ roll up when it grows and down when it shrinks. */
export function rollNumber(element: HTMLElement, text: string, isGrowing: boolean) {
  const before = element.textContent!;
  if (before === text) return;
  const now = performance.now();
  // While it runs through many numbers, there is no time to roll to each.
  const isQuick = now - (lastRoll.get(element) ?? -Infinity) < 90;
  lastRoll.set(element, now);
  if (isStill || isQuick || !before || !text) {
    element.textContent = text;
    return;
  }
  const way = isGrowing ? 1 : -1;
  element.replaceChildren(...[...text].map((character, i) => {
    const digit = document.createElement('span');
    digit.style.display = 'inline-block';
    digit.textContent = character;
    // Compared from the end, where the point and the percent sign stay.
    if (before.at(i - text.length) !== character) {
      digit.animate({ opacity: [0, 1], transform: [`translateY(${way * 0.6}em)`, 'none'], filter: ['blur(2px)', 'none'] }, { duration: 200, easing: EASE });
    }
    return digit;
  }));
}
