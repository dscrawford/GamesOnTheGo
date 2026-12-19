// Pads drive the page: a move focuses the nearest control that way, A presses
// it, and the rest is the page's (`on`). Polls only while a pad is connected.
import { held, step } from "./padnav.js";
import { nearest } from "./spatial.js";

const FOCUSABLE = "a[href], button, select, input, summary, [tabindex]:not([tabindex='-1'])";
const TYPED = new Set(["text", "search", "password", "email", "url", "number", ""]);

const box = (el) => {
  const r = el.getBoundingClientRect();
  return { x: r.left, y: r.top, w: r.width, h: r.height };
};
const shown = (el) => !el.closest("[hidden]") && el.getClientRects().length > 0;
const usable = (el) => !el.disabled && shown(el);

/** Start listening. `active()` false keeps the pads' state but acts on nothing,
 * so a button still held when the page takes the pad back is not a press.
 * `on` maps an action (b, lb, rb, lt, rt) to what the page does with it;
 * `home()` is where focus lands when nothing of the page has it. */
export function padNav({ root = document.body, active = () => true, home = () => null, on = {}, change = () => {} }) {
  let memos = new Map();
  let polling = false;

  const pads = () => Array.from(navigator.getGamepads?.() ?? []).filter((p) => p && p.mapping === "standard");
  const controls = () => Array.from(root.querySelectorAll(FOCUSABLE)).filter(usable);
  const current = () => {
    const el = document.activeElement;
    return el && el !== document.body && root.contains(el) && shown(el) ? el : null;
  };

  function focus(el) {
    if (!el) return;
    document.documentElement.classList.add("pad");
    el.focus({ preventScroll: true });
    el.scrollIntoView({ block: "nearest", inline: "nearest" });
  }

  function move(dir) {
    const from = current();
    if (!from) return focus(home() ?? controls()[0]);
    if (from instanceof HTMLSelectElement && (dir === "left" || dir === "right")) {
      const next = from.selectedIndex + (dir === "right" ? 1 : -1);
      if (next >= 0 && next < from.options.length) {
        from.selectedIndex = next;
        from.dispatchEvent(new Event("change", { bubbles: true }));
      }
      return;
    }
    const others = controls().filter((el) => el !== from);
    const i = nearest(box(from), others.map(box), dir);
    if (i >= 0) focus(others[i]);
  }

  function press() {
    const el = current();
    if (!el) return focus(home() ?? controls()[0]);
    if (el.disabled) return;
    if (el instanceof HTMLSelectElement) {
      el.selectedIndex = (el.selectedIndex + 1) % el.options.length;
      el.dispatchEvent(new Event("change", { bubbles: true }));
    } else if (el instanceof HTMLInputElement && TYPED.has(el.type)) {
      el.focus();
    } else {
      el.click();
    }
  }

  function act(name) {
    if (name === "a") press();
    else if (["up", "down", "left", "right"].includes(name)) move(name);
    else on[name]?.();
  }

  function poll(now) {
    const list = pads();
    const next = new Map();
    const actions = [];
    for (const pad of list) {
      const done = step(memos.get(pad.index), held(pad), now);
      next.set(pad.index, done.memo);
      actions.push(...done.actions);
    }
    memos = next;
    if (active()) actions.forEach(act);
    if (list.length) requestAnimationFrame(poll);
    if (polling !== list.length > 0) change((polling = list.length > 0));
  }

  // A pad that has just appeared shows where it is from the start.
  const wake = () => {
    if (polling) return;
    change((polling = true));
    if (!current()) focus(home() ?? controls()[0]);
    requestAnimationFrame(poll);
  };
  addEventListener("gamepadconnected", wake);
  // A mouse or keyboard back in use hides the pad's focus ring again.
  for (const kind of ["pointerdown", "keydown"]) {
    addEventListener(kind, () => document.documentElement.classList.remove("pad"), true);
  }
  if (pads().length) wake();

  return {
    /** After the page redraws: a pad in use keeps a focused control. */
    settle() {
      if (document.documentElement.classList.contains("pad") && !current()) focus(home() ?? controls()[0]);
    },
  };
}
