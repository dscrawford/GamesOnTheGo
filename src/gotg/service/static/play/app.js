// GOTG browser player. No framework, no third-party origin: EmulatorJS is served
// from /play/ejs/ (see docs/browser-play.md). A signed-in browser's session cookie
// is enough: same-origin fetches carry it. Without one, a pasted token (kept for
// the tab) goes as a bearer, the same as the CLI; a bearer always wins over the cookie.
(() => {
  "use strict";
  const $ = (id) => document.getElementById(id);
  // "" at a site's root, or the prefix a reverse proxy mounts the service under
  // (e.g. "/c/<id>/gotg"): the page is <BASE>/play/, and every service path is
  // relative to BASE.
  const BASE = location.pathname.replace(/\/play(\/.*)?$/, "");
  const at = (path) => BASE + path;
  const query = new URLSearchParams(location.search);
  const platform = query.get("platform") || "";
  const gameId = query.get("id") || "";
  const variant = query.get("variant") || "";
  const DEVICE = "web";
  const PUSH_DELAY_MS = 5000;

  // "gotg.bearer" is the web UI's key: a token pasted there carries over to here.
  let token = sessionStorage.getItem("gotg-token") || sessionStorage.getItem("gotg.bearer") || "";
  let plan = null;

  const status = (text) => { $("status").textContent = text; };
  const fail = (text) => { $("error").textContent = text; $("error").hidden = false; status(""); };
  const auth = () => (token ? { Authorization: "Bearer " + token } : {});

  // --- saves: on this device first, then the server ------------------------------
  // Every save goes to the device first, then to the server with X-Gotg-Parent:
  // a newer server save is a 409, and the page asks which to keep.
  const Off = window.GotgOffline;
  let account = "";
  let offline = false;
  let files = {}; // every save file this game has, as of the last write
  const conn = () => ({ at, token });

  async function pull() {
    const response = await fetch(at("/saves/" + plan.save_attr), { headers: auth() });
    if (response.status === 404) return { files: null, parent: "" }; // nothing pushed yet
    if (!response.ok) throw new Error("pulling the save: HTTP " + response.status);
    return { files: Off.unpack(await response.text()), parent: response.headers.get("X-Gotg-Hash") || "" };
  }

  const sameBytes = (a, b) => !!b && a.length === b.length && a.every((v, i) => v === b[i]);
  const sameFiles = (a, b) => Object.keys(a).length === Object.keys(b).length &&
    Object.entries(a).every(([k, v]) => sameBytes(v, b[k]));

  // The server's save, unless the device has an unsynced one: that wins if the
  // server has not moved since, else the person chooses.
  async function startingSave() {
    const local = await Off.getSave(account, plan.save_attr);
    const server = await pull();
    if (local && local.dirty && server.files && sameFiles(Off.unpack(local.bundle), server.files)) {
      // The push on the way out landed after all.
      await Off.putSave(account, plan.save_attr, { parent: server.parent, dirty: false, conflict: false });
      return server.files;
    }
    if (!local || !local.dirty) {
      if (server.files) await Off.putSave(account, plan.save_attr, { bundle: Off.pack(server.files), parent: server.parent, dirty: false, conflict: false });
      return server.files || {};
    }
    if (!local.conflict && local.parent === server.parent) {
      schedulePush(0);
      return Off.unpack(local.bundle);
    }
    return choose(server, local);
  }

  let chosen = null; // set while the page waits for "keep server / keep mine" before starting
  function choose(server, local) {
    $("conflict-text").textContent = "The server has a different save from the one kept on this device (saved here " +
      new Date(local.at).toLocaleString() + ", not synced yet). Which one should this game use?";
    $("conflict").hidden = false;
    status("");
    return new Promise((resolve) => {
      chosen = async (mine) => {
        chosen = null;
        $("conflict").hidden = true;
        if (mine) {
          const outcome = await Off.syncSave(conn(), { ...local, parent: server.parent }, { force: true });
          if (outcome.outcome !== "synced") await Off.putSave(account, plan.save_attr, { parent: server.parent, conflict: false });
          resolve(Off.unpack(local.bundle));
        } else {
          await Off.putSave(account, plan.save_attr, {
            bundle: server.files ? Off.pack(server.files) : Off.pack({}), parent: server.parent, dirty: false, conflict: false,
          });
          resolve(server.files || {});
        }
      };
    });
  }

  let pushTimer = null;
  let conflicted = false;
  function schedulePush(delay = PUSH_DELAY_MS) {
    clearTimeout(pushTimer);
    if (offline || conflicted) return;
    pushTimer = setTimeout(push, delay);
  }
  async function push() {
    clearTimeout(pushTimer);
    const row = await Off.getSave(account, plan.save_attr);
    if (!row || !row.dirty || conflicted) return;
    let outcome;
    try {
      ({ outcome } = await Off.syncSave(conn(), row));
    } catch (e) {
      return fail(e.message);
    }
    if (outcome === "conflict") {
      conflicted = true;
      $("conflict-text").textContent = "The server has a newer save than the one this game started from.";
      $("conflict").hidden = false;
    } else if (outcome === "offline") {
      status("saved on this device, not synced yet");
    } else {
      const again = await Off.getSave(account, plan.save_attr);
      status(again && again.dirty ? "saved on this device, not synced yet" : "saved and synced " + new Date().toLocaleTimeString());
      if (again && again.dirty) schedulePush();
    }
  }

  // One save file from the emulator: onto the device now, to the server soon.
  let writing = Promise.resolve();
  function keep(name, bytes) {
    files = { ...files, [name]: bytes };
    const bundle = Off.pack(files);
    const fields = name === STATE ? { bundle, dirty: true, state_at: Date.now() } : { bundle, dirty: true };
    writing = writing.then(() => Off.putSave(account, plan.save_attr, fields)).then(() => {
      status("saved on this device, not synced yet");
      window.GotgSaved = (window.GotgSaved || 0) + 1; // the tests wait on it
      if (!exiting) schedulePush();
    }, (e) => fail("could not keep the save on this device: " + e.message));
    if (exiting && !offline && !conflicted) pushNow(bundle);
  }
  // The page is going away: the device has the save; this push may finish after it.
  function pushNow(bundle) {
    Off.getSave(account, plan.save_attr).then((row) => {
      if (!row || bundle.length >= 60000) return; // fetch's keepalive cap is 64 KiB; the next start pushes it
      fetch(at("/saves/" + plan.save_attr), {
        method: "PUT", keepalive: true, body: bundle,
        headers: { ...auth(), "X-Gotg-Parent": row.parent, "X-Gotg-Device": DEVICE, "Content-Type": "application/json" },
      }).catch(() => {});
    });
  }
  let exiting = false;

  // --- Load State: GOTG's saves, not EmulatorJS's file picker ----------------------
  // The cloud's state when the server answers, else this device's. Loading one throws
  // away the game in progress, so the player is asked first.
  async function stateToLoad() {
    await writing;
    const local = await Off.getSave(account, plan.save_attr);
    const here = files[STATE] ? { bytes: files[STATE], where: "device", at: local && local.state_at, dirty: !!(local && local.dirty) } : null;
    // An unsynced state is this device's newest; a conflict waits on its own banner.
    if (offline || conflicted || (local && local.dirty)) return here;
    let server, meta;
    try {
      [server, meta] = await Promise.all([
        pull(),
        fetch(at("/saves/" + plan.save_attr + "/meta"), { headers: auth() }).then((r) => (r.ok ? r.json() : null)),
      ]);
    } catch (e) {
      return here; // the server is out of reach
    }
    if (!server.files) return here;
    if (!server.files[STATE]) return null;
    // A newer save from another device is taken only on Load: taking its parent on
    // Cancel would let this game's old battery file overwrite it with no 409.
    const adopt = server.parent !== (local && local.parent) ? server : null;
    return { bytes: server.files[STATE], where: "cloud", at: meta && meta.written_at, device: meta && meta.device, adopt };
  }

  // The server's whole bundle becomes this game's: its battery file into the core
  // too, so the next write builds on it rather than on the one this game started with.
  async function adoptServerSave(server) {
    files = server.files;
    await Off.putSave(account, plan.save_attr, { bundle: Off.pack(files), parent: server.parent, dirty: false, conflict: false, state_at: null });
    const gm = window.EJS_emulator.gameManager;
    if (files[SRAM]) {
      gm.FS.writeFile(gm.getSaveFilePath(), files[SRAM]);
      gm.loadSaveFiles();
    }
  }

  function describeState(found) {
    if (!found) return "There is no saved state for this game yet, in the cloud or on this device. Use Save State first, or load one from a file.";
    const when = found.at ? new Date(found.at).toLocaleString() : "";
    if (found.where === "cloud") {
      return "Load the save state from the cloud" + (found.device ? ", last synced from " + found.device : "") + (when ? " at " + when : "") + "?";
    }
    return "Load the save state kept on this device" + (when ? ", saved " + when : "") + (found.dirty ? " (not synced yet)" : "") + "?";
  }

  let toLoad = null;
  let resumeAfterLoad = false;
  let asking = 0;
  async function askToLoadState() {
    const emu = window.EJS_emulator;
    const dialog = $("load-state");
    if (dialog.open) return;
    resumeAfterLoad = !!emu && !emu.paused;
    if (resumeAfterLoad) emu.pause();
    toLoad = null;
    $("load-state-text").textContent = "Looking for a saved state…";
    $("load-state-yes").disabled = true;
    dialog.showModal();
    const asked = ++asking;
    let found = null;
    try { found = await stateToLoad(); } catch (e) { console.warn("could not look for a saved state", e); }
    if (!dialog.open || asked !== asking) return; // cancelled (and maybe asked again) while it looked
    toLoad = found;
    $("load-state-text").textContent = describeState(found);
    $("load-state-yes").disabled = !found;
    if (found) $("load-state-yes").focus();
  }

  // Resumes at once: the dialog's own "close" event is queued as a task, and a
  // game still paused after Cancel is what CI saw.
  function closeLoadDialog() {
    const dialog = $("load-state");
    if (dialog.open) dialog.close();
    toLoad = null;
    if (resumeAfterLoad && window.EJS_emulator) window.EJS_emulator.play();
    resumeAfterLoad = false;
  }

  function loadState(bytes, from) {
    try {
      window.EJS_emulator.gameManager.loadState(bytes);
      status("loaded the save state from " + from);
    } catch (e) {
      fail("could not load the save state: " + e.message);
    }
  }

  // --- the ROM -----------------------------------------------------------------
  let byteHosts = [];
  async function findRom() {
    const response = await fetch(at("/catalog"), { headers: auth() });
    if (!response.ok) throw new Error("reading the catalog: HTTP " + response.status);
    const catalog = await response.json();
    byteHosts = catalog.files_urls || (catalog.files_url ? [catalog.files_url] : []);
    const game = catalog.games.find((g) => g.platform === platform && g.id === gameId);
    if (!game) throw new Error("no such game: " + platform + "/" + gameId);
    if (plan.build && !plan.rom) {
      status("making the " + variant + " build (the first time takes a while)");
      plan.rom = await Off.builtRom({ at, token, byteHosts }, plan.build);
    }
    return { game, rom: plan.rom || Off.pickRom(game.files, plan.exts, plan.system) };
  }

  // Played here, kept here until cleared; null (and streamed) when it cannot be kept.
  async function keepAndLoad(game) {
    try {
      const { record } = await Off.keep({ at, token, byteHosts }, account, game, plan, (what, got, total) => {
        status(what === "game" ? "downloading " + (total ? Math.round((100 * got) / total) + "%" : got + " bytes") : "getting the " + what);
      });
      const rom = await Off.romFor(record);
      const patch = record.patch ? await Off.patchFor(record) : null;
      return rom && (!record.patch || patch) ? { rom, patch } : null;
    } catch (e) {
      console.warn("not kept on this device:", e);
      return null;
    }
  }

  // From the device when this game (or the same file) was downloaded, else the network.
  async function romBlob(file) {
    const kept = /^[0-9a-f]{64}$/.test(file.sha256 || "") && await Off.romBySha(file.sha256, file.size_bytes);
    if (kept) return kept;
    // A file with a url was built on the server (plan.rom): by this service, or by the byte hosts (hosts).
    const response = file.url
      ? await Off.fetchGame({ at, token, byteHosts: file.hosts ? byteHosts : [] }, file.url)
      : await Off.fetchGame({ at, token, byteHosts }, Off.gamePath(platform, gameId, file.name));
    const total = Number(response.headers.get("Content-Length")) || file.size_bytes || 0;
    const reader = response.body.getReader();
    const chunks = [];
    let got = 0;
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      got += value.length;
      status("downloading " + (total ? Math.round((100 * got) / total) + "%" : got + " bytes"));
    }
    return new Blob(chunks);
  }

  // A variant's UPS patch, applied in the tab.
  async function patchedRom(blob, kept) {
    status("patching (" + variant + ")");
    let patch;
    if (kept) patch = new Uint8Array(await kept.arrayBuffer());
    else {
      const response = await fetch(at(plan.patch), { headers: auth() });
      if (!response.ok) throw new Error("fetching the " + variant + " patch: HTTP " + response.status);
      patch = new Uint8Array(await response.arrayBuffer());
    }
    const rom = await window.GotgPatch.patched(new Uint8Array(await blob.arrayBuffer()), patch, plan.exts);
    plan.rom_ext = plan.exts[0];
    return new Blob([rom]);
  }

  // --- EmulatorJS --------------------------------------------------------------
  const SRAM = "save.srm";
  const STATE = "state.bin";

  function start(romBlob, saved) {
    const named = (blob, name) => URL.createObjectURL(new File([blob], name));
    $("game").dataset.system = plan.system; // app.css shapes the frame per system
    window.EJS_player = "#game";
    window.EJS_core = plan.core || plan.system; // the exact core the plan (and the licence table) names
    // EmulatorJS guesses the system from the core by taking the first system
    // that lists it, and genesis_plus_gx is listed under segaMS (Master System)
    // first: a Genesis game got the two-button layout with no Start. Name it.
    window.EJS_controlScheme = plan.system;
    window.EJS_pathtodata = at("/play/ejs/data/");
    window.EJS_gameUrl = named(romBlob, gameId + (plan.rom_ext || ""));
    window.EJS_gameName = gameId + (variant ? "." + variant : ""); // EmulatorJS keys its own storage by it
    window.EJS_startOnLoaded = true;
    // EmulatorJS would keep its own copy of the core in IndexedDB; the worker's
    // cache (static/play/offline.js) already holds it for offline play.
    window.EJS_disableDatabases = true;
    if (saved[STATE]) window.EJS_loadStateURL = URL.createObjectURL(new Blob([saved[STATE]]));

    // EmulatorJS writes the battery file out on its own timer (System Save
    // interval) and once more while it exits on beforeunload; each time it emits
    // "saveSaveFiles" with the bytes. That event is the only reliable hook: by
    // pagehide its exit handler has already unmounted /data/saves.
    window.EJS_defaultOptions = { "save-save-interval": "30" };
    // On-screen buttons: EmulatorJS turns them on only from a phone-looking user
    // agent (iPads say Mac) or a tap on its Start button, which EJS_startOnLoaded
    // skips. Any touch screen gets them; the player's menu still turns them off.
    const touch = window.matchMedia("(pointer: coarse)").matches;
    if (touch) window.EJS_defaultOptions["virtual-gamepad"] = "enabled";
    // The keyboard (static/play/keys.js); a key somebody set in the player's menu still wins.
    const keys = window.GotgKeys;
    const controls = keys && keys.defaults(plan.system);
    if (controls) {
      window.EJS_defaultControls = controls;
      try { keys.adopt(window.localStorage, window.EJS_gameName, plan.system); } catch (e) { console.warn("keys not adopted", e); }
      // Touch screens play on the on-screen buttons, so no list of keys there.
      if (!touch) keys.render($("keys"), plan.system);
    }
    // Before the loader, so EmulatorJS's pad loop only ever sees the wrapped getGamepads.
    if (plan.stick_dpad && window.GotgStick) window.GotgStick.install(navigator);
    window.EJS_ready = () => {
      status("loading core");
      window.EJS_emulator.on("saveSaveFiles", (bytes) => {
        if (!bytes || !bytes.length || sameBytes(bytes, files[SRAM])) return;
        keep(SRAM, new Uint8Array(bytes));
      });
    };
    window.EJS_onGameStart = () => {
      status("playing");
      // The user's history, for every picker and the library page; a play still plays without it.
      if (!offline) fetch(at("/played/" + platform + "/" + gameId), { method: "POST", headers: auth() }).catch(() => {});
      document.body.classList.add("playing");
      followRotation();
      // Battery file: write the pulled one into the core's filesystem, then have
      // the core re-read it (EmulatorJS 4.2.3; checked in Chromium).
      const gm = window.EJS_emulator && window.EJS_emulator.gameManager;
      if (gm && saved[SRAM]) {
        try {
          gm.FS.writeFile(gm.getSaveFilePath(), saved[SRAM]);
          gm.loadSaveFiles();
        } catch (e) { console.warn("could not restore the battery save", e); }
      }
    };
    // The player's own "Save State" button.
    window.EJS_onSaveState = (e) => {
      if (e && e.state) keep(STATE, new Uint8Array(e.state));
    };
    // And its "Load State" button, which would otherwise open a file picker.
    window.EJS_onLoadState = () => { askToLoadState(); };

    const script = document.createElement("script");
    script.src = at("/play/ejs/data/loader.js");
    script.onerror = () => fail("EmulatorJS is not installed on this service (docs/browser-play.md).");
    document.body.appendChild(script);
  }

  // --- Phone rotation -----------------------------------------------------------
  // In landscape on a touch screen the game takes the whole viewport (app.css),
  // and the page asks for real fullscreen too. Browsers grant that only after a
  // tap, so if the rotation alone is refused, the next tap enters it. Turning
  // back to portrait leaves the fullscreen the rotation entered.
  const LANDSCAPE = window.matchMedia("(orientation: landscape) and (pointer: coarse)");
  let autoFullscreen = false;
  let armed = false;

  function enterFullscreen() {
    const el = $("game");
    if (document.fullscreenElement || !el.requestFullscreen) return;
    el.requestFullscreen({ navigationUI: "hide" }).then(() => {
      autoFullscreen = true;
      try { screen.orientation.lock("landscape").catch(() => {}); } catch (e) { /* not supported */ }
    }, () => arm());
  }

  function onTap() {
    disarm();
    if (LANDSCAPE.matches) enterFullscreen();
  }
  function arm() {
    if (armed) return;
    armed = true;
    // touchend and pointerup carry user activation; touchstart does not.
    document.addEventListener("touchend", onTap, true);
    document.addEventListener("pointerup", onTap, true);
  }
  function disarm() {
    armed = false;
    document.removeEventListener("touchend", onTap, true);
    document.removeEventListener("pointerup", onTap, true);
  }

  function onRotate() {
    if (LANDSCAPE.matches) return enterFullscreen();
    disarm();
    if (autoFullscreen && document.fullscreenElement) document.exitFullscreen().catch(() => {});
    autoFullscreen = false;
  }
  function followRotation() {
    LANDSCAPE.addEventListener("change", onRotate);
    if (LANDSCAPE.matches) enterFullscreen();
  }
  document.addEventListener("fullscreenchange", () => { if (!document.fullscreenElement) autoFullscreen = false; });

  // --- A controller in hand ------------------------------------------------------
  // The on-screen buttons only cover the game while somebody plays on a pad, so a
  // class hides them (app.css) and the player's own Virtual Gamepad setting is
  // left alone: they come back when the last pad goes. Browsers report a pad only
  // after one of its buttons is pressed, so that press is what hides them.
  function followPads() {
    const fit = () => {
      const pads = navigator.getGamepads ? Array.from(navigator.getGamepads()) : [];
      document.body.classList.toggle("pad-in-hand", pads.some((pad) => pad && pad.connected));
    };
    window.addEventListener("gamepadconnected", fit);
    window.addEventListener("gamepaddisconnected", fit);
    fit();
  }

  // --- The menu bar on a touch screen -----------------------------------------------
  // EmulatorJS hides its bar after 3 s. The edge strip sits below the on-screen
  // buttons, which EmulatorJS places 50 px up.
  const EDGE_PX = 48;
  const SWIPE_PX = 40;
  // A swipe down on the bar itself closes it, so the bar is not excluded.
  const NOT_THE_GAME = ".ejs_virtualGamepad_parent, .ejs_virtualGamepad_open, .ejs_popup_container";

  function swipeVerdict(start, end, bottom, menuOpen) {
    const dx = end.x - start.x;
    const dy = end.y - start.y;
    if (Math.abs(dy) < SWIPE_PX || Math.abs(dx) > Math.abs(dy)) return null;
    if (dy < 0 && !menuOpen && start.y >= bottom - EDGE_PX) return "open";
    if (dy > 0 && menuOpen) return "close";
    return null;
  }

  function followMenuSwipes() {
    let start = null;
    const menuOpen = () => {
      const bar = document.querySelector("#game .ejs_menu_bar");
      return !!bar && !bar.classList.contains("ejs_menu_bar_hidden");
    };
    $("game").addEventListener("touchstart", (e) => {
      const touch = e.touches[0];
      start = e.touches.length === 1 && !e.target.closest(NOT_THE_GAME) ? { x: touch.clientX, y: touch.clientY } : null;
    }, { capture: true, passive: true });
    $("game").addEventListener("touchend", (e) => {
      const emu = window.EJS_emulator;
      if (!start || !emu || !emu.started || !emu.menu) return;
      const touch = e.changedTouches[0];
      const verdict = swipeVerdict(start, { x: touch.clientX, y: touch.clientY },
        $("game").getBoundingClientRect().bottom, menuOpen());
      start = null;
      if (verdict === "open") emu.menu.open();
      else if (verdict === "close") emu.menu.close();
    }, { capture: true, passive: true });

    // EmulatorJS toggles on all five of a tap's events and then ignores the button
    // for 2 s, so a second tap did nothing; one toggle per tap, handled here.
    const onMenuButton = (e) => {
      if (!e.target.closest || !e.target.closest(".ejs_virtualGamepad_open")) return;
      e.stopPropagation();
      if (e.type === "touchend") e.preventDefault(); // no click after it
      if ((e.type === "touchend" || e.type === "click") && window.EJS_emulator) window.EJS_emulator.menu.toggle();
    };
    for (const type of ["touchstart", "touchend", "mousedown", "mouseup", "click"]) {
      document.addEventListener(type, onMenuButton, { capture: true, passive: false });
    }
  }

  // Tab hidden (switching away, phone locking): the core is still alive, so ask
  // it to write the battery file now; its saveSaveFiles event queues the bytes.
  function pushOnExit() {
    const gm = window.EJS_emulator && window.EJS_emulator.gameManager;
    try { if (gm && window.EJS_emulator.started) gm.saveSaveFiles(); } catch (e) { /* core already gone */ }
    if (!offline) push();
  }

  async function run() {
    if (!/^[a-z0-9][a-z0-9_-]*$/.test(platform) || !/^[a-z]{3,5}\.[a-z0-9_]+$/.test(gameId) ||
        (variant && !/^[a-z0-9][a-z0-9_-]*$/.test(variant))) {
      return fail("open this page as /play/?platform=<slug>&id=<id>");
    }
    $("login").hidden = true;
    $("error").hidden = true;
    status("checking");
    // No token: try the session cookie. A 401 then just means "not signed in".
    const asked = variant ? "?" + new URLSearchParams({ variant }) : "";
    let response = null;
    try {
      response = await fetch(at("/play/plan/" + platform + "/" + gameId + asked), { headers: auth() });
    } catch (e) { /* no network */ }
    if (!response || (response.status >= 502 && response.status <= 504)) return runOffline();
    if (response.status === 401) {
      const refused = !!token;
      sessionStorage.removeItem("gotg-token"); sessionStorage.removeItem("gotg.bearer"); token = "";
      $("sso").href = at("/auth/login?next=") + encodeURIComponent(location.pathname + location.search);
      $("login").hidden = false;
      status("");
      return refused ? fail("that token was refused") : undefined;
    }
    if (!response.ok) return fail("HTTP " + response.status);
    plan = await response.json();

    if (plan.mode !== "browser") {
      $("nix-title").textContent = gameId + (variant ? " (" + variant + ")" : "");
      $("nix-command").textContent = plan.nix;
      if (plan.reason) $("nix-reason").textContent = plan.reason;
      $("nix").hidden = false;
      return status("");
    }
    try {
      const who = await fetch(at("/auth/whoami"), { headers: auth() }).then((r) => (r.ok ? r.json() : null));
      if (!who) throw new Error("could not tell which account this is");
      account = who.user || who.name;
      await Off.rememberAccount(account);
      status("pulling save");
      files = await startingSave();
      const { game, rom } = await findRom();
      plan.rom_ext = rom.name.includes(".") ? rom.name.slice(rom.name.lastIndexOf(".")) : "";
      const kept = await keepAndLoad(game);
      const bytes = kept ? kept.rom : await romBlob(rom);
      start(plan.patch ? await patchedRom(bytes, kept && kept.patch) : bytes, files);
    } catch (e) { fail(e.message); }
  }

  // No network: the account, the plan and every byte come from this device.
  async function runOffline() {
    offline = true;
    document.body.classList.add("offline");
    const kept = await Off.offlineAccount();
    if (!kept) return fail("You are offline, and no account has signed in on this device. Sign in once with a network.");
    account = kept.account;
    const record = await Off.find(account, platform, gameId, variant);
    if (!record) {
      return fail("You are offline, and this game is not on this device. Play it once with a network and it stays here.");
    }
    plan = record.plan;
    plan.rom_ext = record.rom.name.includes(".") ? record.rom.name.slice(record.rom.name.lastIndexOf(".")) : "";
    const local = await Off.getSave(account, plan.save_attr);
    files = local && local.bundle ? Off.unpack(local.bundle) : {};
    if (local && local.conflict) status("offline: this save differs from the server's; you will choose when back online");
    const rom = await Off.romFor(record);
    if (!rom) return fail("This device's copy of the game is gone or damaged (the browser may have cleared it). Play it once with a network to keep it again.");
    const patch = record.patch ? await Off.patchFor(record) : null;
    if (record.patch && !patch) return fail("This device's copy of the game's patch is gone. Play it once with a network to keep it again.");
    status("offline");
    try {
      start(plan.patch ? await patchedRom(rom, patch) : rom, files);
    } catch (e) { fail(e.message); }
    // The network back mid-game: push what was saved meanwhile.
    window.addEventListener("online", () => { offline = false; schedulePush(0); });
  }

  $("login-form").addEventListener("submit", (e) => {
    e.preventDefault();
    token = $("token").value.trim();
    sessionStorage.setItem("gotg-token", token);
    run();
  });
  $("keep-server").addEventListener("click", async () => {
    if (chosen) return chosen(false);
    // Mid-game: the device's save gives way, and the page starts again on the server's.
    await Off.putSave(account, plan.save_attr, { dirty: false, conflict: false });
    location.reload();
  });
  $("keep-mine").addEventListener("click", async () => {
    if (chosen) return chosen(true);
    conflicted = false; $("conflict").hidden = true;
    const row = await Off.getSave(account, plan.save_attr);
    if (!row) return;
    try {
      const { outcome } = await Off.syncSave(conn(), row, { force: true });
      status(outcome === "synced" ? "saved and synced " + new Date().toLocaleTimeString() : "saved on this device, not synced yet");
    } catch (e) { fail(e.message); }
  });
  $("load-state-yes").addEventListener("click", async () => {
    const found = toLoad;
    closeLoadDialog();
    if (!found) return;
    try {
      if (found.adopt) await adoptServerSave(found.adopt);
    } catch (e) {
      return fail("could not take the server's save: " + e.message);
    }
    loadState(found.bytes, found.where === "cloud" ? "the cloud" : "this device");
  });
  $("load-state-file").addEventListener("click", async () => {
    closeLoadDialog();
    const file = await window.EJS_emulator.selectFile();
    if (file) loadState(new Uint8Array(await file.arrayBuffer()), file.name);
  });
  $("load-state-no").addEventListener("click", closeLoadDialog);
  // Escape closes it without a button; the game goes on either way.
  $("load-state").addEventListener("close", closeLoadDialog);
  // Registered before EmulatorJS loads, so this runs before its own
  // beforeunload handler, whose final saveSaveFiles must push at once.
  window.addEventListener("beforeunload", () => { exiting = true; });
  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "hidden") pushOnExit(); });
  window.addEventListener("pagehide", pushOnExit);
  window.addEventListener("online", () => { if (plan && account) { offline = false; schedulePush(0); } });
  // A deploy never reloads a game by itself (static/play/update.js): its chip asks, then saves first.
  if (window.GotgUpdate) {
    const playing = () => !!plan && plan.mode === "browser";
    window.GotgUpdate.holdWhile(playing);
    window.GotgUpdate.beforeReload(async () => {
      if (!playing()) return true;
      if (!window.confirm("Update GOTG now? The game restarts: its save file is kept, play since the game last saved is not.")) return false;
      const gm = window.EJS_emulator && window.EJS_emulator.gameManager;
      try { if (gm && window.EJS_emulator.started) gm.saveSaveFiles(); } catch (e) { /* core already gone */ }
      await writing;
      // Kept on the device either way; a push that has not finished by then goes on the next start.
      if (!offline) await Promise.race([push(), new Promise((done) => setTimeout(done, 5000))]);
      return true;
    });
  }
  if ("serviceWorker" in navigator) {
    navigator.serviceWorker.register(at("/sw.js"), { updateViaCache: "none" }).catch(() => {});
  }
  // Opening or closing the list must not leave the keys typing into it.
  $("keys").addEventListener("toggle", () => {
    const emu = window.EJS_emulator;
    if (emu && emu.elements && emu.elements.parent) emu.elements.parent.focus();
  });
  followPads();
  followMenuSwipes();
  run();
})();
