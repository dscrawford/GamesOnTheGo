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
  let parent = ""; // X-Gotg-Hash of the generation this tab descends from
  let dirty = null; // files waiting to be pushed: {name: Uint8Array}
  let pushTimer = null;
  let conflicted = false;

  const status = (text) => { $("status").textContent = text; };
  const fail = (text) => { $("error").textContent = text; $("error").hidden = false; status(""); };
  const auth = () => (token ? { Authorization: "Bearer " + token } : {});

  // --- the save bundle: {"version":1,"files":{name: base64}} ------------------
  // The store never opens a bundle. A browser's is JSON, under its own attr
  // prefix (env-web-), so a native client can never try to untar it.
  const b64 = (bytes) => {
    let s = "";
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return btoa(s);
  };
  const unb64 = (text) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  const pack = (files) => JSON.stringify({
    version: 1,
    files: Object.fromEntries(Object.entries(files).map(([k, v]) => [k, b64(v)])),
  });
  const unpack = (text) => {
    const bundle = JSON.parse(text);
    if (bundle.version !== 1) throw new Error("unknown save bundle version " + bundle.version);
    return Object.fromEntries(Object.entries(bundle.files).map(([k, v]) => [k, unb64(v)]));
  };

  // --- saves: pull before start, push on save / exit ---------------------------
  async function pull() {
    const response = await fetch(at("/saves/" + plan.save_attr), { headers: auth() });
    if (response.status === 404) return {}; // nothing pushed yet
    if (!response.ok) throw new Error("pulling the save: HTTP " + response.status);
    parent = response.headers.get("X-Gotg-Hash") || "";
    return unpack(await response.text());
  }

  async function push(files, { force = false, keepalive = false } = {}) {
    if (conflicted && !force) return "conflict";
    const body = pack(files);
    const response = await fetch(at("/saves/" + plan.save_attr + (force ? "?force=1" : "")), {
      method: "PUT",
      headers: { ...auth(), "X-Gotg-Parent": parent, "X-Gotg-Device": DEVICE, "Content-Type": "application/json" },
      body,
      keepalive: keepalive && body.length < 60000, // fetch's keepalive cap is 64 KiB
    });
    if (response.status === 409) {
      conflicted = true;
      $("conflict").hidden = false;
      return "conflict";
    }
    if (!response.ok) throw new Error("pushing the save: HTTP " + response.status);
    parent = (await response.json()).hash || parent;
    lastFiles = files;
    status("saved " + new Date().toLocaleTimeString());
  }

  function queue(name, bytes) {
    dirty = { ...(dirty || {}), [name]: bytes };
    clearTimeout(pushTimer);
    pushTimer = setTimeout(flush, PUSH_DELAY_MS);
  }
  function flush(keepalive = false) {
    clearTimeout(pushTimer);
    if (!dirty) return;
    const sending = dirty;
    dirty = null; // anything queued while this is in flight goes in the next push
    push({ ...lastFiles, ...sending }, { keepalive }).then((outcome) => {
      if (outcome === "conflict") dirty = { ...sending, ...(dirty || {}) }; // kept for "keep mine"
    }).catch((e) => {
      dirty = { ...sending, ...(dirty || {}) };
      fail(e.message);
    });
  }
  let lastFiles = {}; // everything known server-side, so a partial push never drops a file
  let exiting = false;
  const sameBytes = (a, b) => !!b && a.length === b.length && a.every((v, i) => v === b[i]);

  // --- the ROM -----------------------------------------------------------------
  async function findRom() {
    const response = await fetch(at("/catalog"), { headers: auth() });
    if (!response.ok) throw new Error("reading the catalog: HTTP " + response.status);
    const catalog = await response.json();
    byteHosts = catalog.files_urls || (catalog.files_url ? [catalog.files_url] : []);
    const game = catalog.games.find((g) => g.platform === platform && g.id === gameId);
    if (!game) throw new Error("no such game: " + platform + "/" + gameId);
    const ext = (n) => (n.lastIndexOf(".") < 0 ? "" : n.slice(n.lastIndexOf(".")).toLowerCase());
    const files = game.files;
    // The first member in the system's preference order; a lone file is taken as is.
    for (const wanted of plan.exts) {
      const hit = files.find((f) => ext(f.name) === wanted);
      if (hit) return hit;
    }
    if (files.length === 1) return files[0];
    throw new Error("none of " + files.length + " files looks like a " + plan.system + " ROM");
  }

  // Where the bytes are: the catalog's byte hosts in its order of preference,
  // then this service. A split deployment's API answers /games with 503 (it
  // holds no files), and a byte host must allow this origin (GOTG_CORS_ORIGINS).
  // An https page cannot fetch http (mixed content), so those are skipped.
  let byteHosts = [];
  // A signed-in browser has no bearer of its own, and a byte host on another
  // origin never sees this site's cookie: ask for a short-lived one (POST
  // /auth/bearer, cookie + same Origin), kept in memory for this page only.
  let byteToken = "";
  async function bearerForByteHosts() {
    if (token) return token;
    if (byteToken) return byteToken;
    const response = await fetch(at("/auth/bearer"), { method: "POST", credentials: "same-origin" });
    if (!response.ok) return "";
    byteToken = (await response.json()).token || "";
    return byteToken;
  }
  async function fetchRom(path) {
    const bases = byteHosts
      .map((b) => b.replace(/\/+$/, ""))
      .filter((b) => location.protocol !== "https:" || b.startsWith("https:"));
    const tried = [];
    for (const base of [...bases, ""]) {
      try {
        // A cross-origin byte host gets a bearer only; the session cookie is this site's.
        let headers = auth();
        if (base) {
          const bearer = await bearerForByteHosts();
          if (!bearer) { tried.push(base + ": no bearer for a cross-origin byte host"); continue; }
          headers = { Authorization: "Bearer " + bearer };
        }
        const response = await fetch(base ? base + path : at(path), { headers, credentials: base ? "omit" : "same-origin" });
        if (response.ok) return response;
        tried.push((base || location.origin) + ": HTTP " + response.status);
      } catch (e) {
        tried.push(base + ": " + e.message); // CORS refusal or unreachable host
      }
    }
    throw new Error("fetching the ROM: " + tried.join("; "));
  }
  async function download(file) {
    const path = "/games/" + [platform, gameId, ...file.name.split("/")].map(encodeURIComponent).join("/");
    const response = await fetchRom(path);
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

  // A variant that is a patch on this ROM: fetched from the service, applied in the tab.
  async function patchedRom(blob) {
    status("patching (" + variant + ")");
    const response = await fetch(at(plan.patch), { headers: auth() });
    if (!response.ok) throw new Error("fetching the " + variant + " patch: HTTP " + response.status);
    const patch = new Uint8Array(await response.arrayBuffer());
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
    if (saved[STATE]) window.EJS_loadStateURL = URL.createObjectURL(new Blob([saved[STATE]]));

    // EmulatorJS writes the battery file out on its own timer (System Save
    // interval) and once more while it exits on beforeunload; each time it emits
    // "saveSaveFiles" with the bytes. That event is the only reliable hook: by
    // pagehide its exit handler has already unmounted /data/saves.
    window.EJS_defaultOptions = { "save-save-interval": "30" };
    // On-screen buttons: EmulatorJS turns them on only from a phone-looking user
    // agent (iPads say Mac) or a tap on its Start button, which EJS_startOnLoaded
    // skips. Any touch screen gets them; the player's menu still turns them off.
    if (window.matchMedia("(pointer: coarse)").matches) window.EJS_defaultOptions["virtual-gamepad"] = "enabled";
    // Before the loader, so EmulatorJS's pad loop only ever sees the wrapped getGamepads.
    if (plan.stick_dpad && window.GotgStick) window.GotgStick.install(navigator);
    window.EJS_ready = () => {
      status("loading core");
      window.EJS_emulator.on("saveSaveFiles", (bytes) => {
        if (!bytes || !bytes.length || sameBytes(bytes, lastFiles[SRAM])) return;
        queue(SRAM, new Uint8Array(bytes));
        if (exiting) flush(true);
      });
    };
    window.EJS_onGameStart = () => {
      status("playing");
      // The user's history, for every picker and the library page; a play still plays without it.
      fetch(at("/played/" + platform + "/" + gameId), { method: "POST", headers: auth() }).catch(() => {});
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
      if (e && e.state) { queue(STATE, e.state); flush(); }
    };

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
    flush(true);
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
    const response = await fetch(at("/play/plan/" + platform + "/" + gameId + asked), { headers: auth() });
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
      status("pulling save");
      lastFiles = await pull();
      const rom = await findRom();
      plan.rom_ext = rom.name.includes(".") ? rom.name.slice(rom.name.lastIndexOf(".")) : "";
      const bytes = await download(rom);
      start(plan.patch ? await patchedRom(bytes) : bytes, lastFiles);
    } catch (e) { fail(e.message); }
  }

  $("login-form").addEventListener("submit", (e) => {
    e.preventDefault();
    token = $("token").value.trim();
    sessionStorage.setItem("gotg-token", token);
    run();
  });
  $("keep-server").addEventListener("click", () => location.reload());
  $("keep-mine").addEventListener("click", () => {
    conflicted = false; $("conflict").hidden = true;
    push({ ...lastFiles, ...(dirty || {}) }, { force: true }).catch((e) => fail(e.message));
  });
  // Registered before EmulatorJS loads, so this runs before its own
  // beforeunload handler, whose final saveSaveFiles must push at once.
  window.addEventListener("beforeunload", () => { exiting = true; });
  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "hidden") pushOnExit(); });
  window.addEventListener("pagehide", pushOnExit);
  followPads();
  followMenuSwipes();
  run();
})();
