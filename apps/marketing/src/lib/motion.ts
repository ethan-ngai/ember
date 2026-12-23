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
