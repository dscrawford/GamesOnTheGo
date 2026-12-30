// The 2026 Steam Controller over WebHID as a standard pad (no kernel driver claims it).
// Pure, so node tests it. Ported from SDL3's SDL_hidapi_steam_triton.c.

export const VALVE = 0x28de;
// The same controller by cable, by Bluetooth, and through either receiver (Puck).
export const PRODUCTS = [0x1302, 0x1303, 0x1304, 0x1305];
export const FILTERS = PRODUCTS.map((productId) => ({ vendorId: VALVE, productId }));
export const KEEP_LIZARD_OFF_MS = 3000;

const STATE = new Set([0x42, 0x45, 0x47]);
const WIRELESS = new Set([0x46, 0x79]);
const WIRELESS_GONE = 1;
const WIRELESS_HERE = 2;
// seq u8, buttons u32, two triggers and four stick axes as i16, little-endian.
const STATE_BYTES = 17;

const BIT = {
  a: 0x1, b: 0x2, x: 0x4, y: 0x8, r3: 0x20, view: 0x40, r: 0x200,
  down: 0x400, right: 0x800, left: 0x1000, up: 0x2000, menu: 0x4000, l3: 0x8000,
  steam: 0x10000, l: 0x80000, rtClick: 0x800000, ltClick: 0x8000000,
};
// https://w3c.github.io/gamepad/#remapping, by index. Menu and View sit as SDL puts
// them (back, start), so the picker and the page agree.
const BUTTONS = ["a", "b", "x", "y", "l", "r", null, null, "menu", "view", "l3", "r3", "up", "down", "left", "right", "steam"];
// About Chrome's own trigger threshold (30/255).
const TRIGGER_PRESSED = 0.12;

const button = (value, pressed) => Object.freeze({ pressed, touched: pressed || value > 0, value });
const unit = (v) => Math.max(-1, Math.min(1, v / 32768));

/** Settings feature report 1: lizard mode off, for 3 s; resent to keep it off. */
export function lizardOff() {
  const data = new Uint8Array(63);
  // ID_SET_SETTINGS_VALUES, one 3-byte setting, SETTING_LIZARD_MODE = LIZARD_MODE_OFF.
  data.set([0x87, 3, 9, 0, 0]);
  return data;
}

/** One input report (its id, and the bytes after it) as what it says, or null. */
export function decode(reportId, view) {
  if (WIRELESS.has(reportId) && view.byteLength >= 1) {
    const state = view.getUint8(0);
    if (state === WIRELESS_GONE) return { kind: "gone" };
    if (state === WIRELESS_HERE) return { kind: "here" };
    return null;
  }
  if (!STATE.has(reportId) || view.byteLength < STATE_BYTES) return null;
  const bits = view.getUint32(1, true);
  const i16 = (at) => view.getInt16(at, true);
  const trigger = (at) => Math.max(0, Math.min(1, i16(at) / 32767));
  const lt = trigger(5);
  const rt = trigger(7);
  const buttons = BUTTONS.map((name, i) => {
    if (i === 6) return button(lt, lt >= TRIGGER_PRESSED || (bits & BIT.ltClick) !== 0);
    if (i === 7) return button(rt, rt >= TRIGGER_PRESSED || (bits & BIT.rtClick) !== 0);
    const on = (bits & BIT[name]) !== 0;
    return button(on ? 1 : 0, on);
  });
  // The controller's Y grows upwards; a browser's downwards.
  const axes = [unit(i16(9)), -unit(i16(11)), unit(i16(13)), -unit(i16(15))];
  return { kind: "state", buttons: Object.freeze(buttons), axes: Object.freeze(axes) };
}

/** Each Steam pad's index: where it was unless a native pad has taken it, else
 * the lowest free one. EmulatorJS reads a pad's index as its place in the list,
 * so these stay small rather than sitting out of the native pads' way. */
export function places(nativeTaken, keys, before = new Map()) {
  const taken = new Set(nativeTaken);
  const next = new Map();
  const kept = keys.filter((k) => before.has(k) && !taken.has(before.get(k)));
  for (const k of kept) {
    next.set(k, before.get(k));
    taken.add(before.get(k));
  }
  for (const k of keys) {
    if (next.has(k)) continue;
    let i = 0;
    while (taken.has(i)) i++;
    next.set(k, i);
    taken.add(i);
  }
  return next;
}

/** A Gamepad-shaped object for a Steam pad's last state. */
export function gamepad(index, productId, state, timestamp) {
  const product = productId.toString(16).padStart(4, "0");
  return Object.freeze({
    id: `Steam Controller (STANDARD GAMEPAD Vendor: 28de Product: ${product})`,
    index, connected: true, mapping: "standard", timestamp,
    axes: state.axes, buttons: state.buttons, vibrationActuator: null,
  });
}

/** The browser's list with the Steam pads in their places. */
export function merged(native, steam) {
  const list = Array.from(native ?? []);
  for (const pad of steam) {
    while (list.length <= pad.index) list.push(null);
    if (!list[pad.index]) list[pad.index] = pad;
  }
  return list;
}
