// A browser pad as page navigation: the Gamepad API's standard mapping turned
// into moves and presses. Pure: no DOM, so node can test it.

// https://w3c.github.io/gamepad/#remapping
const BUTTONS = { a: 0, b: 1, lb: 4, rb: 5, lt: 6, rt: 7, up: 12, down: 13, left: 14, right: 15 };
const STICK = 0.5;
export const DIRECTIONS = ["up", "down", "left", "right"];
// A held direction moves again after this long, then this often: a long grid is walkable.
export const REPEAT_DELAY = 400;
export const REPEAT_EVERY = 120;

/** What a pad is holding now, as names. */
export function held(pad) {
  const on = new Set();
  for (const [name, i] of Object.entries(BUTTONS)) {
    const b = pad.buttons[i];
    if (b && (b.pressed || b.value > 0.5)) on.add(name);
  }
  const [x = 0, y = 0] = pad.axes;
  if (x <= -STICK) on.add("left");
  if (x >= STICK) on.add("right");
  if (y <= -STICK) on.add("up");
  if (y >= STICK) on.add("down");
  return on;
}

/** One poll of one pad: the next memo and what it asks of the page.
 * With no memo the pad has just appeared, and the press that revealed it to
 * the browser is a baseline, not a request. */
export function step(memo, on, now) {
  if (!memo) return { memo: { on, since: new Map([...on].map((n) => [n, now])), fired: new Map() }, actions: [] };
  const since = new Map();
  const fired = new Map();
  const actions = [];
  for (const name of on) {
    if (!memo.on.has(name)) {
      since.set(name, now);
      fired.set(name, now);
      actions.push(name);
      continue;
    }
    since.set(name, memo.since.get(name) ?? now);
    const last = memo.fired.get(name);
    if (last !== undefined) fired.set(name, last);
    if (DIRECTIONS.includes(name) && last !== undefined
        && now - since.get(name) >= REPEAT_DELAY && now - last >= REPEAT_EVERY) {
      fired.set(name, now);
      actions.push(name);
    }
  }
  return { memo: { on, since, fired }, actions };
}
