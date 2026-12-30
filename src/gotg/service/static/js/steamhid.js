// Steam Controllers granted over WebHID join navigator.getGamepads() and fire the
// gamepad events, so the library, the stream page and EmulatorJS read them as pads.
import { decode, FILTERS, gamepad, KEEP_LIZARD_OFF_MS, lizardOff, merged, places, PRODUCTS, VALVE } from "./steampad.js";

const INSTALLED = Symbol.for("gotg.steam");
// A receiver says a controller connected before it sends a state.
const IDLE = decode(0x42, new DataView(new ArrayBuffer(17)));

/** Wrap `nav.getGamepads` once; null where the browser has no WebHID. */
export function install({ nav = globalThis.navigator, win = globalThis.window, now = () => performance.now(),
  every = setInterval, cancel = clearInterval } = {}) {
  if (!nav?.hid || !nav.getGamepads) return null;
  if (nav[INSTALLED]) return nav[INSTALLED];
  const hid = nav.hid;
  const original = nav.getGamepads.bind(nav);
  const devices = new Map(); // HIDDevice -> its pad's state
  const listeners = new Set();
  let keys = 0;
  let where = new Map(); // key -> index
  let shown = new Map(); // key -> the pad last announced

  const fire = (type, pad) => queueMicrotask(() => {
    const event = new Event(type);
    Object.defineProperty(event, "gamepad", { value: pad });
    win.dispatchEvent(event);
  });

  function list() {
    const native = Array.from(original() ?? []);
    const live = [...devices.values()].filter((d) => d.state);
    where = places(native.filter(Boolean).map((p) => p.index), live.map((d) => d.key), where);
    const pads = live.map((d) => [d.key, gamepad(where.get(d.key), d.productId, d.state, d.timestamp)]);
    const next = new Map(pads);
    // Set before firing: a listener that reads the list sees nothing new to announce.
    const before = shown;
    shown = next;
    for (const [key, pad] of before) {
      if (next.get(key)?.index !== pad.index) fire("gamepaddisconnected", { ...pad, connected: false });
    }
    for (const [key, pad] of next) if (before.get(key)?.index !== pad.index) fire("gamepadconnected", pad);
    return merged(native, pads.map(([, pad]) => pad));
  }

  const changed = () => listeners.forEach((fn) => fn());

  function keep(device, d) {
    if (d.timer) return;
    const send = () => device.sendFeatureReport(1, lizardOff()).catch(() => {});
    send();
    d.timer = every(send, KEEP_LIZARD_OFF_MS);
  }

  // The controller turns lizard mode back on by itself once the resends stop.
  function drop(d) {
    if (d.timer) cancel(d.timer);
    d.timer = null;
    d.state = null;
    list();
  }

  function report(device, d, event) {
    const said = decode(event.reportId, event.data);
    if (!said) return;
    if (said.kind === "gone") return drop(d);
    const fresh = !d.state;
    if (said.kind === "state" || fresh) d.state = said.kind === "state" ? said : IDLE;
    d.timestamp = now();
    keep(device, d);
    if (fresh) list();
  }

  async function open(device) {
    if (devices.has(device) || device.vendorId !== VALVE || !PRODUCTS.includes(device.productId)) return;
    const d = { key: keys++, productId: device.productId, state: null, timestamp: 0, timer: null };
    devices.set(device, d);
    device.addEventListener("inputreport", (event) => report(device, d, event));
    try {
      if (!device.opened) await device.open();
    } catch {
      // A receiver's keyboard and mouse interfaces are the browser's, not the page's.
      devices.delete(device);
    }
    changed();
  }

  hid.addEventListener("connect", (event) => open(event.device));
  hid.addEventListener("disconnect", (event) => {
    const d = devices.get(event.device);
    if (!d) return;
    devices.delete(event.device);
    drop(d);
    changed();
  });
  nav.getGamepads = list;
  const ready = hid.getDevices().then((all) => Promise.all(all.map(open))).catch(() => {});

  const api = {
    ready,
    /** The browser's chooser; a click must start it. Granted once, a controller comes back on its own. */
    connect: () => hid.requestDevice({ filters: FILTERS }).then((all) => Promise.all(all.map(open))),
    granted: () => devices.size > 0,
    onChange: (fn) => listeners.add(fn),
  };
  nav[INSTALLED] = api;
  return api;
}

export const steam = typeof window === "undefined" ? null : install();
