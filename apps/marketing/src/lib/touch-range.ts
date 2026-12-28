/** Pixels a finger moves before it is known to drag or to scroll. */
const SLOP = 4;

/**
 * Lets a finger drag a range input from anywhere on it. By themselves, iPhones only move it by its thumb, which
 * our drawings hide, and other phones already change it when the page is scrolled past. The mouse, the keyboard
 * and assistive technology keep the native behavior. Needs `touch-action: pan-y` on the input.
 *
 * @param inset Distance in pixels from the input's sides to the centers of its first and last positions.
 */
export function dragByTouch(input: HTMLInputElement, inset = () => 0) {
  let finger: { id: number; x: number; y: number; isDragging: boolean } | undefined;
  /** From when a finger lands until the browser is done with its touch. */
  let isTouched = false;
  let value = input.value;

  function moveTo(x: number) {
    const { left, width } = input.getBoundingClientRect();
    const share = Math.min(Math.max((x - left - inset()) / (width - 2 * inset()), 0), 1);
    const min = Number(input.min), max = Number(input.max);
    input.value = String(min + share * (max - min));
    input.dispatchEvent(new Event('input', { bubbles: true }));
    value = input.value;
  }

  /** Whether the finger drags. Its first few pixels decide between that and scrolling. */
  function isDragging(x: number, y: number) {
    if (!finger || finger.isDragging) return !!finger;
    const across = Math.abs(x - finger.x), along = Math.abs(y - finger.y);
    if (Math.max(across, along) < SLOP) return false;
    if (along > across) finger = undefined;
    else finger.isDragging = true;
    return !!finger;
  }

  // The browser's own idea of where the finger is.
  input.addEventListener('input', (event) => {
    if (!event.isTrusted || !isTouched) return;
    event.stopImmediatePropagation();
    input.value = value;
  }, { capture: true });

  input.addEventListener('pointerdown', ({ pointerType, isPrimary, pointerId, clientX, clientY }) => {
    isTouched = pointerType !== 'mouse';
    if (!isTouched || !isPrimary) return;
    value = input.value;
    finger = { id: pointerId, x: clientX, y: clientY, isDragging: false };
  });
  input.addEventListener('pointermove', ({ pointerId, clientX, clientY }) => {
    if (finger?.id === pointerId && isDragging(clientX, clientY)) moveTo(clientX);
  });
  // iPhones would still scroll with a drag that slopes, and cancel it.
  input.addEventListener('touchmove', (event) => {
    const { clientX, clientY } = event.targetTouches[0]!;
    if (event.cancelable && isDragging(clientX, clientY)) event.preventDefault();
  }, { passive: false });
  input.addEventListener('pointerup', ({ pointerId, clientX }) => {
    if (finger?.id !== pointerId) return;
    finger = undefined;
    moveTo(clientX);
  });
  // The page scrolls instead.
  input.addEventListener('pointercancel', ({ pointerId }) => {
    if (finger?.id === pointerId) finger = undefined;
  });
  // Without the mouse events that would follow a tap.
  input.addEventListener('touchend', (event) => {
    if (event.cancelable) event.preventDefault();
    isTouched = false;
  });
  input.addEventListener('touchcancel', () => { isTouched = false; });
}
