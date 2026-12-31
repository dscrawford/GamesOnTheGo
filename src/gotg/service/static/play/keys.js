// The player's keyboard: EJS_defaultControls and the Keys panel, both from one
// table (play_keys.json, stamped in where the placeholder is).
(() => {
  "use strict";
  const TABLE = "__GOTG_KEYS__";

  // EmulatorJS 4.2.3's own player-1 map (emulator.js initControlVars): its
  // gamepad half is kept as it is, its keyboard half is what "never rebound" looks like.
  const STOCK_KEYS = {
    0: "x", 1: "s", 2: "v", 3: "enter", 4: "up arrow", 5: "down arrow", 6: "left arrow", 7: "right arrow",
    8: "z", 9: "a", 10: "q", 11: "e", 12: "tab", 13: "r", 16: "h", 17: "f", 18: "g", 19: "t",
    20: "l", 21: "j", 22: "k", 23: "i", 24: "1", 25: "2", 26: "3",
  };
  const STOCK_PAD = {
    0: "BUTTON_2", 1: "BUTTON_4", 2: "SELECT", 3: "START", 4: "DPAD_UP", 5: "DPAD_DOWN", 6: "DPAD_LEFT",
    7: "DPAD_RIGHT", 8: "BUTTON_1", 9: "BUTTON_3", 10: "LEFT_TOP_SHOULDER", 11: "RIGHT_TOP_SHOULDER",
    12: "LEFT_BOTTOM_SHOULDER", 13: "RIGHT_BOTTOM_SHOULDER", 14: "LEFT_STICK", 15: "RIGHT_STICK",
    16: "LEFT_STICK_X:+1", 17: "LEFT_STICK_X:-1", 18: "LEFT_STICK_Y:+1", 19: "LEFT_STICK_Y:-1",
    20: "RIGHT_STICK_X:+1", 21: "RIGHT_STICK_X:-1", 22: "RIGHT_STICK_Y:+1", 23: "RIGHT_STICK_Y:-1",
  };
  const NAMED = {
    backspace: 8, tab: 9, enter: 13, space: 32,
    "left arrow": 37, "up arrow": 38, "right arrow": 39, "down arrow": 40,
  };
  const SHOWN = { "up arrow": "↑", "down arrow": "↓", "left arrow": "←", "right arrow": "→" };

  // A key's keyCode, the way EmulatorJS stores a binding; 0 is unbound.
  function code(name) {
    if (typeof name === "number") return name;
    if (!name) return 0;
    if (name in NAMED) return NAMED[name];
    if (/^f([1-9]|1[0-2])$/.test(name)) return 111 + Number(name.slice(1));
    if (/^[a-z0-9]$/.test(name)) return name.toUpperCase().charCodeAt(0);
    return -1;
  }
  const shown = (name) => SHOWN[name] || (name.length === 1 ? name.toUpperCase() : name[0].toUpperCase() + name.slice(1));

  const system = (name) => TABLE.systems[name] || null;
  const keyOf = (sys, id) => (sys.keys && sys.keys[id]) || TABLE.keys[id];
  const ids = (sys) => [...sys.controls, ...TABLE.hotkeys].flatMap(([, id]) => (Array.isArray(id) ? id : [id]));

  // Player 1's keyboard per this table, every gamepad binding EmulatorJS's own:
  // EJS_defaultControls replaces its whole table, not just the keys.
  function defaults(name) {
    const sys = system(name);
    if (!sys) return null;
    const mine = new Set(ids(sys));
    const first = {};
    for (let id = 0; id < 30; id++) {
      first[id] = { value: mine.has(id) ? keyOf(sys, id) : "" };
      if (STOCK_PAD[id]) first[id].value2 = STOCK_PAD[id];
    }
    return { 0: first, 1: {}, 2: {}, 3: {} };
  }

  // EmulatorJS saves the control table on any settings change, so older games hold its
  // stock keys as if chosen. A wholly stock table moves to ours; anything rebound stays.
  function adopt(storage, gameName, name) {
    const sys = system(name);
    if (!sys || !storage) return 0;
    let moved = 0;
    for (let i = 0; i < storage.length; i++) {
      // ejs-<EJS_gameID, unset: 1>-<EmulatorJS's system for the core>-<EJS_gameName>-settings
      const key = storage.key(i) || "";
      const tail = "-" + gameName + "-settings";
      if (!key.startsWith("ejs-1-") || !key.endsWith(tail)) continue;
      if (!/^[A-Za-z0-9]+$/.test(key.slice("ejs-1-".length, key.length - tail.length))) continue;
      let saved;
      try { saved = JSON.parse(storage.getItem(key)); } catch (e) { continue; }
      const first = saved && saved.controlSettings && saved.controlSettings[0];
      if (!first || typeof first !== "object") continue;
      const bound = Object.entries(first).filter(([, c]) => c && code(c.value) > 0);
      if (!bound.length || !bound.every(([id, c]) => code(c.value) === code(STOCK_KEYS[id]))) continue;
      const mine = new Set(ids(sys));
      for (const id of Object.keys(first)) {
        if (first[id]) first[id] = { ...first[id], value: mine.has(Number(id)) ? code(keyOf(sys, id)) : 0 };
      }
      for (const id of mine) if (!first[id]) first[id] = { value: code(keyOf(sys, id)) };
      storage.setItem(key, JSON.stringify(saved));
      moved++;
    }
    return moved;
  }

  // The panel's lines: a label and the keys it takes (four for a direction group).
  function rows(name) {
    const sys = system(name);
    if (!sys) return null;
    return [...sys.controls, ...TABLE.hotkeys].map(([label, id]) => ({
      label,
      keys: (Array.isArray(id) ? id : [id]).map((one) => shown(keyOf(sys, one))),
    }));
  }

  function render(panel, name) {
    const lines = rows(name);
    if (!panel || !lines) return false;
    const list = panel.querySelector(".keys-list");
    list.replaceChildren();
    for (const line of lines) {
      const label = document.createElement("dt");
      label.textContent = line.label;
      const keys = document.createElement("dd");
      for (const k of line.keys) {
        const kbd = document.createElement("kbd");
        kbd.textContent = k;
        keys.append(kbd);
      }
      list.append(label, keys);
    }
    const note = panel.querySelector(".keys-note");
    note.textContent = system(name).note || "";
    note.hidden = !system(name).note;
    panel.hidden = false;
    return true;
  }

  window.GotgKeys = { table: TABLE, code, defaults, adopt, rows, render };
})();
