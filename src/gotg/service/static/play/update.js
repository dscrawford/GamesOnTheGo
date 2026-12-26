// A deploy reaching a page that is already open (docs/web-install.md): reloaded
// when nothing would be lost, else an "Update" chip. Shared by /ui/ and /play/.
"use strict";
(() => {
  // The service writes in the revision this copy was served with (routes_play.py).
  const LOADED = "__GOTG_REVISION__";
  const SELF = document.currentScript.src;
  const TRIED = "gotg.update-tried";
  // In a rolling deploy the reload may reach an old pod; the same revision is tried again after this.
  const RETRY_MS = 5 * 60 * 1000;
  const EVERY_MS = 10 * 60 * 1000;
  const SOONEST_MS = 30 * 1000; // focus and visibility fire together, and often
  const RETRY_SOON_MS = 10 * 1000;

  let holds = [];
  let flush = null;
  let newer = "";
  let asked = 0;
  let chip = null;

  // Only what the player typed or changed: a value a script set (a restored filter) holds nothing.
  let touched = new Set();
  document.addEventListener("input", (e) => { touched = new Set([...touched, e.target]); }, true);

  // Typing in a field, a dialog open, a change not sent: a reload would throw it away.
  function editing() {
    const el = document.activeElement;
    if (el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName))) return true;
    if (document.querySelector("dialog[open]")) return true;
    touched = new Set([...touched].filter((f) => f.isConnected));
    return touched.size > 0;
  }

  function triedLately(revision) {
    try {
      const tried = JSON.parse(sessionStorage.getItem(TRIED) || "null");
      return !!tried && tried.revision === revision && Date.now() - tried.at < RETRY_MS;
    } catch (e) { return false; }
  }

  const busy = () => editing() || holds.some((held) => held());

  function reload() {
    // A reload that did not bring the revision must not become a loop.
    sessionStorage.setItem(TRIED, JSON.stringify({ revision: newer, at: Date.now() }));
    location.reload();
  }

  function offer() {
    if (chip) return;
    chip = document.createElement("button");
    chip.id = "update-app";
    chip.className = "chip update";
    chip.textContent = "Update";
    chip.title = "A new version of GOTG is out";
    chip.addEventListener("click", async () => {
      chip.disabled = true;
      let go = true;
      try { if (flush) go = (await flush()) !== false; } catch (e) { go = false; }
      if (go) reload();
      else chip.disabled = false;
    });
    const right = document.querySelector("header .right");
    if (right) right.prepend(chip);
    else (document.querySelector("header") || document.body).append(chip);
  }

  function apply() {
    if (!newer) return;
    if (busy()) offer();
    else reload();
  }

  async function check(force, again = false) {
    if (LOADED.startsWith("__")) return; // served unstamped: nothing to compare
    if (!force && Date.now() - asked < SOONEST_MS) return apply();
    asked = Date.now();
    let revision = "";
    try {
      // This file's own server, not /version: an ingress may send that to another pod.
      const response = await fetch(SELF, { method: "HEAD", cache: "no-store" });
      if (response.ok) revision = response.headers.get("X-Gotg-Revision") || "";
    } catch (e) {
      // Offline, the copy on the device is the app. "online" can fire before the network carries
      // anything, so that is not an answer: one more try shortly.
      asked = 0;
      if (!again) setTimeout(() => check(true, true), RETRY_SOON_MS);
      return;
    }
    if (!revision || revision === LOADED || triedLately(revision)) return;
    if (!newer && navigator.serviceWorker) {
      // The new worker keeps the new shell, so the reload opens offline later too.
      navigator.serviceWorker.getRegistration().then((r) => r && r.update()).catch(() => {});
    }
    newer = revision;
    apply();
  }

  window.GotgUpdate = {
    /** `held()` is true while a reload would cut something short (a game, a sync). */
    holdWhile(held) { holds = [...holds, held]; },
    /** Holds reloads off until `promise` settles; returns it. */
    during(promise) {
      const held = () => true;
      const settle = () => { holds = holds.filter((h) => h !== held); apply(); };
      holds = [...holds, held];
      Promise.resolve(promise).then(settle, settle);
      return promise;
    },
    /** `fn()` runs before the chip reloads; false (the player said no) keeps the page. */
    beforeReload(fn) { flush = fn; },
    check: () => check(true),
  };

  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible") check(false); });
  addEventListener("focus", () => check(false));
  addEventListener("online", () => check(true));
  setInterval(() => check(true), EVERY_MS);
  // A shell kept on the device may have opened (offline, or a network slower than the worker waits).
  setTimeout(() => check(true), 3000);
})();
