/** The app's animations from `Theme.swift`, for what is drawn by a script. Styles have them in `global.css`. */
interface Motion { response: number; damping: number }

/** What an action leads to. */
export const LEVEL: Motion = { response: 0.25, damping: 0.85 };
/** Answers the pointer. */
export const TOUCH: Motion = { response: 0.15, damping: 0.85 };
/** Close behind what is being dragged. */
export const FOLLOW: Motion = { response: 0.12, damping: 0.9 };

const STEP = 1 / 240;
const isStill = matchMedia('(prefers-reduced-motion: reduce)').matches;

/** Numbers that move to where they are sent, and are drawn on the way. */
export class Springs {
  readonly values: number[];
  #targets: number[];
  #speeds: number[];
  #motions: Motion[];
  #request = 0;
  #last = 0;

  constructor(values: readonly number[], private draw: (values: readonly number[]) => void) {
    this.values = [...values];
    this.#targets = [...values];
    this.#speeds = values.map(() => 0);
    this.#motions = values.map(() => LEVEL);
  }

  /** Without a motion, it is there at once. */
  send(index: number, target: number, motion?: Motion) {
    this.#targets[index] = target;
    if (motion && !isStill) {
      this.#motions[index] = motion;
    } else {
      this.values[index] = target;
      this.#speeds[index] = 0;
    }
    this.redraw();
  }

  /** With the next frame, once for everything that changes until then. */
  redraw() {
    if (this.#request) return;
    this.#last = performance.now();
    this.#request = requestAnimationFrame(this.#frame);
  }

  #frame = (now: number) => {
    // A frame may be as old as the call that asked for it.
    const passed = Math.min(Math.max((now - this.#last) / 1000, 0), 0.05);
    this.#last = now;
    let isMoving = false;
    this.values.forEach((value, i) => {
      const { response, damping } = this.#motions[i]!;
      const pull = 2 * Math.PI / response;
      let speed = this.#speeds[i]!, away = value - this.#targets[i]!;
      for (let time = 0; time < passed; time += STEP) {
        speed += (-pull * pull * away - 2 * damping * pull * speed) * STEP;
        away += speed * STEP;
      }
      const isResting = Math.abs(away) < 0.0004 && Math.abs(speed) < 0.01;
      this.values[i] = isResting ? this.#targets[i]! : this.#targets[i]! + away;
      this.#speeds[i] = isResting ? 0 : speed;
      isMoving ||= !isResting;
    });
    this.#request = isMoving ? requestAnimationFrame(this.#frame) : 0;
    this.draw(this.values);
  };
}
