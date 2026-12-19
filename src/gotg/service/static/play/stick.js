// The left stick also presses the D-pad (plan.stick_dpad): EmulatorJS sends it to the
// RetroPad's analog stick, which these cores ignore, and it reads pads through getGamepads.
(() => {
  "use strict";
  const PRESS = 0.5; // EmulatorJS's own axis threshold
  const RELEASE = 0.4; // below this a held direction lets go, so a stick resting near PRESS does not chatter
  // Standard mapping: buttons 12..15 are up, down, left, right; axes 0/1 the left stick.
  const DIRECTIONS = [[12, 1, -1], [13, 1, 1], [14, 0, -1], [15, 0, 1]];

  // held: Set of the D-pad buttons the stick holds for this pad; returns the next one.
  function stickHeld(axes, held) {
    const next = new Set();
    for (const [button, axis, sign] of DIRECTIONS) {
      const along = sign * (axes[axis] || 0);
      if (along >= PRESS || (held.has(button) && along >= RELEASE)) next.add(button);
    }
    return next;
  }

  const pressed = { pressed: true, touched: true, value: 1 };

  // A plain copy of the pad with the stick's directions ORed into its D-pad.
  function merged(pad, held) {
    const buttons = Array.from(pad.buttons, (b) => b);
    for (const button of held) if (button < buttons.length) buttons[button] = pressed;
    return {
      id: pad.id, index: pad.index, connected: pad.connected, mapping: pad.mapping,
      timestamp: pad.timestamp, axes: pad.axes, buttons,
    };
  }

  function install(nav) {
    const original = nav.getGamepads && nav.getGamepads.bind(nav);
    if (!original) return;
    const holding = new Map(); // pad index -> Set of D-pad buttons
    nav.getGamepads = () => Array.from(original(), (pad) => {
      if (!pad || pad.mapping !== "standard") return pad;
      const held = stickHeld(pad.axes, holding.get(pad.index) || new Set());
      holding.set(pad.index, held);
      return held.size ? merged(pad, held) : pad;
    });
  }

  window.GotgStick = { install, stickHeld, merged };
})();
