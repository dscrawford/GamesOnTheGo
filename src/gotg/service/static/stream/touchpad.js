// The on-screen controller's drawing and fingers; what they mean is touch.js.
import { BUTTONS, dpadHeld, stickAxes, touchPad } from "./touch.js";

const DIRECTIONS = [["up", "▲"], ["right", "▶"], ["down", "▼"], ["left", "◀"]];
const INDEX = { up: 12, down: 13, left: 14, right: 15 };

function element(tag, attrs, text = "") {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, v);
  el.textContent = text;
  return el;
}

/** Fills `root` with the controls; `pad()` reads where the fingers are. */
export function touchpad(root) {
  const stick = element("div", { class: "stick", "data-control": "stick" });
  const knob = element("div", { class: "knob" });
  stick.append(knob);
  const dpad = element("div", { class: "dpad", "data-control": "dpad" });
  for (const [dir, arrow] of DIRECTIONS) dpad.append(element("span", { class: dir }, arrow));
  const face = element("div", { class: "face" });
  const buttons = {};
  for (const b of BUTTONS) {
    buttons[b.id] = element("div", { class: `button ${b.id}`, "data-control": b.id }, b.label);
    (["a", "b", "x", "y"].includes(b.id) ? face : root).append(buttons[b.id]);
  }
  root.append(stick, dpad, face);

  // pointerId -> { control, x, y }: a finger on the stick keeps it; one on a button or
  // the D-pad presses whatever it slides onto.
  const fingers = new Map();
  let axes = { x: 0, y: 0 };
  let pressed = new Set();

  const controlAt = (x, y) => document.elementFromPoint(x, y)?.closest("[data-control]");
  const centre = (el) => {
    const r = el.getBoundingClientRect();
    return { cx: r.left + r.width / 2, cy: r.top + r.height / 2, radius: r.width / 2 };
  };

  function settle() {
    const next = new Set();
    axes = { x: 0, y: 0 };
    for (const f of fingers.values()) {
      if (f.control === stick) {
        const { cx, cy, radius } = centre(stick);
        axes = stickAxes(f.x - cx, f.y - cy, radius);
      } else if (f.control === dpad) {
        const { cx, cy, radius } = centre(dpad);
        for (const i of dpadHeld(f.x - cx, f.y - cy, radius)) next.add(i);
      } else if (f.control) {
        next.add(BUTTONS.find((b) => b.id === f.control.dataset.control).index);
      }
    }
    if ([...next].some((i) => !pressed.has(i))) navigator.vibrate?.(8);
    pressed = next;
    knob.style.transform = `translate(${axes.x * 50}%, ${axes.y * 50}%)`;
    for (const b of BUTTONS) buttons[b.id].classList.toggle("on", pressed.has(b.index));
    for (const [dir] of DIRECTIONS) dpad.querySelector(`.${dir}`).classList.toggle("on", pressed.has(INDEX[dir]));
  }

  function track(event) {
    const f = fingers.get(event.pointerId);
    if (!f) return;
    f.x = event.clientX;
    f.y = event.clientY;
    if (f.control !== stick) {
      const under = controlAt(f.x, f.y);
      f.control = under && under !== stick && root.contains(under) ? under : null;
    }
    settle();
  }

  root.addEventListener("pointerdown", (event) => {
    const control = event.target.closest("[data-control]");
    if (!control) return;
    // The video's tap brings the bar; a press on a control is the game's.
    event.stopPropagation();
    event.preventDefault();
    root.setPointerCapture?.(event.pointerId);
    fingers.set(event.pointerId, { control, x: event.clientX, y: event.clientY });
    settle();
  });
  root.addEventListener("pointermove", track);
  for (const kind of ["pointerup", "pointercancel", "lostpointercapture"]) {
    root.addEventListener(kind, (event) => {
      if (fingers.delete(event.pointerId)) settle();
    });
  }
  root.addEventListener("contextmenu", (event) => event.preventDefault());

  return {
    /** The pad as it stands, for stateOf. */
    pad: () => touchPad(pressed, axes),
    /** Every finger let go: when the controls hide, nothing stays held. */
    release() {
      fingers.clear();
      settle();
    },
  };
}
