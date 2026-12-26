"""update.js: when an open page reloads for a deploy, with a stub DOM, clock and server."""

from __future__ import annotations

import json
import shutil
import subprocess

import pytest

from gotg.service import play_page

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")

# One page load, stamped `loaded`, against a server on `served`: did it reload?
STUB = """
const [loaded, served, now, stored, busy, fails, typed, scripted] = JSON.parse(process.argv[1]);
let reloaded = false;
let failing = fails;
const store = new Map(stored ? [["gotg.update-tried", stored]] : []);
const timers = [];
const listeners = {};
Object.assign(globalThis, {
  Date: { now: () => now },
  sessionStorage: { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => store.set(k, v) },
  location: { reload: () => { reloaded = true; } },
  addEventListener: () => {},
  setInterval: () => {},
  setTimeout: (fn) => timers.push(fn),
  fetch: async () => {
    if (failing-- > 0) throw new TypeError("Failed to fetch");
    return { ok: true, headers: { get: () => served } };
  },
  document: {
    currentScript: { src: "http://gotg.test/play/update.js" },
    activeElement: null,
    addEventListener: (name, fn) => { listeners[name] = fn; },
    querySelector: () => null,
    // A filter the page restored from script: a value that is not its default, typed by nobody.
    querySelectorAll: () => (scripted ? [{ type: "text", value: "gba", defaultValue: "", isConnected: true }] : []),
    createElement: () => ({ addEventListener: () => {} }),
    body: { append: () => {} },
  },
});
Object.defineProperty(globalThis, "navigator", { value: {}, configurable: true });
globalThis.window = globalThis;
eval(SCRIPT);
if (busy) window.GotgUpdate.holdWhile(() => true);
if (typed) listeners.input({ target: { isConnected: true } });
(async () => {
  for (let i = 0; i < timers.length; i++) await timers[i]();
  console.log(JSON.stringify({ reloaded, stored: store.get("gotg.update-tried") ?? null, timers: timers.length }));
})();
"""


def opened(loaded, served, now, stored=None, busy=False, fails=0, typed=False, scripted=False):
    script = play_page.stamped(play_page.routes()["play/update.js"][0], loaded).decode()
    code = STUB.replace("SCRIPT", json.dumps(script))
    args = json.dumps([loaded, served, now, stored, busy, fails, typed, scripted])
    run = subprocess.run(["node", "-e", code, args], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


def test_the_same_revision_stays():
    assert opened("r1", "r1", 10_000)["reloaded"] is False


def test_a_new_revision_reloads_an_idle_page():
    assert opened("r1", "r2", 10_000)["reloaded"] is True


def test_a_busy_page_waits_for_the_player():
    assert opened("r1", "r2", 10_000, busy=True)["reloaded"] is False


def test_a_reload_answered_by_an_old_pod_is_tried_again_later_not_in_a_loop():
    first = opened("r1", "r2", 10_000)
    # The reload reached a pod still on r1: the page is r1 again, the server says r2.
    assert opened("r1", "r2", 20_000, first["stored"])["reloaded"] is False
    assert opened("r1", "r2", 10_000 + 6 * 60_000, first["stored"])["reloaded"] is True


def test_a_field_the_player_typed_in_holds_the_reload():
    assert opened("r1", "r2", 10_000, typed=True)["reloaded"] is False


def test_a_value_the_page_set_itself_does_not():
    assert opened("r1", "r2", 10_000, scripted=True)["reloaded"] is True


def test_a_check_the_network_could_not_answer_is_tried_once_more():
    assert opened("r1", "r2", 10_000, fails=1)["reloaded"] is True
    offline = opened("r1", "r2", 10_000, fails=99)
    assert offline["reloaded"] is False and offline["timers"] == 2  # one retry, not a loop
