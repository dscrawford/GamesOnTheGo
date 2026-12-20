// The stream page's bar while a game plays: which keys reach it and when it shows.
// Pure: no DOM, so node can test it.

// Long enough to read the status after a tap, short enough not to sit over the game.
export const HIDE_AFTER_MS = 3000;

// Left to the browser even mid-game: they leave fullscreen or the browser's own.
const PASSED = new Set(["Escape", "F11"]);

/** Whether the page swallows a key. Android turns a pad's D-pad and A into keys
 * that walk and press the bar's buttons, so while a stream runs no key does. */
export function swallowed(key, streaming) {
  return streaming && !PASSED.has(key);
}

/** Whether the bar shows: always without a stream, else for a while after a touch. */
export function shown(streaming, touched, now) {
  return !streaming || (touched !== null && now - touched < HIDE_AFTER_MS);
}

/** The fullscreen button's label. */
export function fullLabel(full) {
  return full ? "Exit fullscreen" : "Fullscreen";
}
