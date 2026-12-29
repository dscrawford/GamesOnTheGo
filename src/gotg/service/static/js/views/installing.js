// Installs asked of the person's machines from this page, and the line that follows one.
// One run per host, game and variant, shared by the Stream chooser and the game's Install rows.
import * as api from "../api.js";
import { h } from "../dom.js";
import { POLL_MS, begun, going, heard, posted, tone, words } from "../install.js";

const runs = new Map();
const keyOf = (host, game, variant) => `${host} ${game} ${variant}`;
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

/** The run for that install, if one was asked for since the page loaded. */
export const runFor = (host, game, variant = "") => runs.get(keyOf(host, game, variant));

// A reload would lose the line that follows an install, so an update waits for it.
window.GotgUpdate?.holdWhile(() => [...runs.values()].some((run) => going(run.state, Date.now())));

/** Asks `host` to install `game` unless that is already going; `ended(state)` is called once it stops. */
export function install(host, game, title, variant, ended) {
  const key = keyOf(host, game, variant);
  const old = runs.get(key);
  if (old && going(old.state, Date.now())) {
    old.ended.add(ended);
    return old;
  }
  const run = { state: begun(host, game, title, Date.now(), variant), watchers: new Set(), ended: new Set([ended]) };
  runs.set(key, run);
  drive(run);
  return run;
}

async function drive(run) {
  const tell = () => run.watchers.forEach((see) => see(run.state));
  tell();
  let answer;
  try {
    answer = await api.requestInstall(run.state.host, run.state.game, run.state.variant);
  } catch (e) {
    if (e.login) location.href = api.loginUrl();
    answer = e;
  }
  run.state = posted(run.state, answer, Date.now());
  tell();
  while (going(run.state, Date.now())) {
    await sleep(POLL_MS);
    // A failed read is no news: the quiet clock decides when to stop.
    const record = await api.streamRequest(run.state.id).catch(() => null);
    run.state = heard(run.state, record, Date.now());
    tell();
  }
  tell();
  run.ended.forEach((then) => then(run.state));
}

/** A line saying how that run is going, kept current while it is on the page. */
export function progress(run) {
  const chip = h("span", { class: "chip" });
  const line = h("div", { class: "install-progress", role: "status" }, chip);
  const see = (state) => {
    if (!line.isConnected && line.dataset.state) {
      run.watchers.delete(see);
      return;
    }
    const now = Date.now();
    line.dataset.state = tone(state, now);
    chip.className = `chip ${tone(state, now)}`;
    chip.textContent = words(state, now);
  };
  run.watchers.add(see);
  see(run.state);
  return line;
}
