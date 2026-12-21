// The on-screen controller as the standard-mapping pad stateOf reads.
// Pure: no DOM, so node can test it.

// Standard-mapping button indices (https://w3c.github.io/gamepad/#remapping).
export const A = 0, B = 1, X = 2, Y = 3, LB = 4, RB = 5, LT = 6, RT = 7, BACK = 8, START = 9;
export const UP = 12, DOWN = 13, LEFT = 14, RIGHT = 15;

// What the page draws, by id: the label on each button and the index it presses.
export const BUTTONS = [
  { id: "a", label: "A", index: A },
  { id: "b", label: "B", index: B },
  { id: "x", label: "X", index: X },
  { id: "y", label: "Y", index: Y },
  { id: "lb", label: "LB", index: LB },
  { id: "rb", label: "RB", index: RB },
  { id: "lt", label: "LT", index: LT },
  { id: "rt", label: "RT", index: RT },
  { id: "back", label: "Back", index: BACK },
  { id: "start", label: "Start", index: START },
];

// A thumb resting on the stick's centre is not a push.
export const STICK_DEAD = 0.12;
// The D-pad's middle presses nothing, so a thumb can rest there.
export const DPAD_DEAD = 0.25;

/** The stick's axes for a thumb at (dx, dy) from its centre: [-1, 1], kept inside the ring. */
export function stickAxes(dx, dy, radius) {
  if (!(radius > 0)) return { x: 0, y: 0 };
  let x = dx / radius;
  let y = dy / radius;
  const length = Math.hypot(x, y);
  if (length < STICK_DEAD) return { x: 0, y: 0 };
  if (length > 1) {
    x /= length;
    y /= length;
  }
  return { x, y };
}

/**
 * The D-pad directions a thumb at (dx, dy) from its centre holds: eight sectors of
 * 45 degrees, so a diagonal holds two. Screen y grows downwards, as up is 12.
 */
export function dpadHeld(dx, dy, radius) {
  if (!(radius > 0) || Math.hypot(dx, dy) < DPAD_DEAD * radius) return [];
  const sector = ((Math.round(Math.atan2(dy, dx) / (Math.PI / 4)) % 8) + 8) % 8;
  return [[RIGHT], [RIGHT, DOWN], [DOWN], [DOWN, LEFT], [LEFT], [LEFT, UP], [UP], [UP, RIGHT]][sector];
}

/** The pad these touches make: `held` the pressed button indices, `stick` the left stick. */
export function touchPad(held, stick = { x: 0, y: 0 }) {
  const pressed = new Set(held);
  return {
    mapping: "standard",
    buttons: Array.from({ length: 17 }, (_, i) => ({ pressed: pressed.has(i), value: pressed.has(i) ? 1 : 0 })),
    axes: [stick.x, stick.y, 0, 0],
  };
}

/**
 * Whether the on-screen controller shows. Only while streaming; then `chosen` (the bar's
 * toggle, null until pressed) wins, else a touch screen with no pad in hand gets it.
 */
export function touchShown({ streaming, coarse, pads, chosen = null }) {
  if (!streaming) return false;
  if (chosen !== null) return chosen;
  return coarse && pads === 0;
}

/** The bar's toggle label. */
export function touchLabel(shown) {
  return shown ? "Hide controls" : "Touch controls";
}
