// Browser pads as Moonlight controllers: the Gamepad API's standard mapping turned
// into the control packets a GameStream host reads (Sunshine/Wolf INPUT_DATA,
// gen-5 multi-controller). Pure: no DOM, no channel, so node can test it.

const INPUT_DATA = 0x0206;
const MULTI_CONTROLLER_GEN5 = 0x0000000c;
const CONTROLLER_ARRIVAL = 0x55000004;
const MC_HEADER_B = 0x001a;
const MC_MID_B = 0x0014;
const MC_TAIL_A = 0x009c;
const MC_TAIL_B = 0x0055;

export const TYPE_XBOX = 1;
export const CAP_ANALOG_TRIGGERS = 0x01;

// https://w3c.github.io/gamepad/#remapping, index -> moonlight-common-c's flag.
// Index 0 is the bottom face button, which is A to SDL and so to the host's pad.
// 6 and 7 are the triggers, sent as axes.
export const BUTTON_FLAGS = [
  0x1000, 0x2000, 0x4000, 0x8000, 0x0100, 0x0200, 0, 0,
  0x0020, 0x0010, 0x0040, 0x0080, 0x0001, 0x0002, 0x0004, 0x0008, 0x0400,
];
export const SUPPORTED = BUTTON_FLAGS.reduce((all, flag) => all | flag, 0);
export const MAX_PADS = 16;

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, Number.isFinite(v) ? v : 0));

// One pad's state as the host wants it. The browser's Y axes grow downwards and
// the host's upwards.
export function stateOf(pad) {
  let buttons = 0;
  pad.buttons.forEach((button, i) => {
    if (BUTTON_FLAGS[i] && button.pressed) buttons |= BUTTON_FLAGS[i];
  });
  const axis = (i) => clamp(pad.axes[i] ?? 0, -1, 1);
  const trigger = (i) => clamp(pad.buttons[i]?.value ?? 0, 0, 1);
  return {
    buttons,
    lt: Math.trunc(trigger(6) * 255),
    rt: Math.trunc(trigger(7) * 255),
    lx: Math.trunc(axis(0) * 32767),
    ly: Math.trunc(-axis(1) * 32767),
    rx: Math.trunc(axis(2) * 32767),
    ry: Math.trunc(-axis(3) * 32767),
  };
}

export function sameState(a, b) {
  return !!a && !!b && Object.keys(a).every((k) => a[k] === b[k]);
}

function header(view, inputLen, magic) {
  view.setUint16(0, INPUT_DATA, true);
  view.setUint16(2, 4 + inputLen, true);
  view.setUint32(4, inputLen, false);
  view.setUint32(8, magic, true);
}

// A pad arriving: what kind it is, so the host makes the right virtual pad.
export function arrival(number, type = TYPE_XBOX, capabilities = CAP_ANALOG_TRIGGERS, supported = SUPPORTED) {
  const bytes = new Uint8Array(20);
  const view = new DataView(bytes.buffer);
  header(view, 12, CONTROLLER_ARRIVAL);
  view.setUint8(12, number);
  view.setUint8(13, type);
  view.setUint16(14, capabilities, true);
  view.setUint32(16, supported >>> 0, true);
  return bytes;
}

// One pad's buttons and axes. `mask` is every pad present, a bit each; a pad
// that leaves is said by a state whose mask no longer has its bit.
export function controllerState(number, mask, s) {
  const bytes = new Uint8Array(38);
  const view = new DataView(bytes.buffer);
  header(view, 30, MULTI_CONTROLLER_GEN5);
  view.setInt16(12, MC_HEADER_B, true);
  view.setInt16(14, number, true);
  view.setUint16(16, mask, true);
  view.setInt16(18, MC_MID_B, true);
  view.setUint16(20, s.buttons & 0xffff, true);
  view.setUint8(22, s.lt);
  view.setUint8(23, s.rt);
  view.setInt16(24, s.lx, true);
  view.setInt16(26, s.ly, true);
  view.setInt16(28, s.rx, true);
  view.setInt16(30, s.ry, true);
  view.setInt16(32, MC_TAIL_A, true);
  view.setUint16(34, (s.buttons >>> 16) & 0xffff, true);
  view.setInt16(36, MC_TAIL_B, true);
  return bytes;
}

export const IDLE = { buttons: 0, lt: 0, rt: 0, lx: 0, ly: 0, rx: 0, ry: 0 };

// Which host controller number each browser pad holds: the lowest free one,
// kept for as long as the pad stays. Immutable: each call returns a new map.
export function seat(seats, padIndex) {
  if (seats.has(padIndex)) return seats;
  const taken = new Set(seats.values());
  for (let n = 0; n < MAX_PADS; n++) {
    if (!taken.has(n)) return new Map(seats).set(padIndex, n);
  }
  return seats;
}

export function unseat(seats, padIndex) {
  const next = new Map(seats);
  next.delete(padIndex);
  return next;
}

export function maskOf(seats) {
  let mask = 0;
  for (const n of seats.values()) mask |= 1 << n;
  return mask;
}

// A pad that was pressing something when the stream started (Play, pressed
// with it) reads as idle to the host until it has let go of every button.
export function heldBack(latched, padIndex, state) {
  if (!latched.has(padIndex)) return { latched, state };
  if (state.buttons || state.lt || state.rt) return { latched, state: IDLE };
  const next = new Set(latched);
  next.delete(padIndex);
  return { latched: next, state };
}

// The session-level a= lines this page asks for (the bridge fills in the host and app).
export function withOfferAttrs(sdp, { width, height, fps, bitrate }) {
  const nl = sdp.includes("\r\n") ? "\r\n" : "\n";
  const lines = sdp.split(nl);
  const at = lines.findIndex((l) => l.startsWith("m="));
  const attrs = [`a=x-moonlight-mode:${width}x${height}x${fps}`, `a=x-moonlight-bitrate:${bitrate}`];
  lines.splice(at < 0 ? lines.length : at, 0, ...attrs);
  return lines.join(nl);
}
