const REST = 600;
const timers = new WeakMap<Element, number>();

/**
 * Gives the layers of a picture to the GPU while they change, and takes them back once they rest: each is as
 * large as the picture, and at rest the page can be drawn as one. See `Render.astro`.
 */
export function keepLive(picture: HTMLElement) {
  picture.setAttribute('data-live', '');
  clearTimeout(timers.get(picture));
  timers.set(picture, window.setTimeout(() => picture.removeAttribute('data-live'), REST));
}

/** Calls `enter` whenever an element comes on screen and `leave` when it is gone, for work that only matters there. */
export function whileVisible(element: Element, enter: () => void, leave: () => void) {
  let isVisible = false;
  new IntersectionObserver((entries) => {
    const isNow = entries.at(-1)!.isIntersecting;
    if (isNow === isVisible) return;
    isVisible = isNow;
    (isNow ? enter : leave)();
  }).observe(element);
}
