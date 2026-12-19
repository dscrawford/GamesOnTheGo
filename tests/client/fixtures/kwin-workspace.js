// KWin's scripting `workspace` for the placement script, as Plasma 6.4 acts:
// a new window is activated after windowAdded, and an activation request
// (gamescope's) is honoured. qjs runs this, then the script, then kwin-check.js.
function signal() {
  const fns = [];
  return { connect: f => fns.push(f), emit: w => fns.forEach(f => f(w)) };
}
const eDP = { name: "eDP-1" }, virt = { name: "Virtual-gotg" };
const workspace = {
  screens: [eDP, virt],
  stackingOrder: [],
  windowAdded: signal(),
  windowRemoved: signal(),
  windowActivated: signal(),
  _active: null,
  get activeWindow() { return this._active; },
  set activeWindow(w) {
    if (this._active === w) return;
    this._active = w;
    this.windowActivated.emit(w);
  },
  windowList() { return this.stackingOrder.slice(); },
  sendClientToScreen(w, out) { w.output = out; },
};
function win(caption, pid) {
  return { caption, pid, output: eDP, normalWindow: true, minimized: false, fullScreen: false };
}
function map(w) {
  workspace.stackingOrder.push(w);
  workspace.windowAdded.emit(w);
  workspace.activeWindow = w;
}
// The desk before prep: a Konsole on the Deck's panel, focused (KWIN_DESK=1),
// or never focused, as after a click on the empty desktop.
const konsole = win("Konsole", 100);
map(konsole);
if (std.getenv("KWIN_DESK") !== "1") workspace._active = null;
