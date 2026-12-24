// What a phone keeps to play with no network (docs/web-install.md).
// Shared by the library and the player as window.GotgOffline.
(() => {
  "use strict";
  const DB_NAME = "gotg-offline";
  // The worker keeps /play/ejs/ files here too, the first time any page loads them.
  const EJS_CACHE = "gotg-ejs";
  const ACCOUNT_KEY = "gotg.account";

  // --- SHA-256, fed chunk by chunk: SubtleCrypto only hashes a whole buffer ----
  const K = new Uint32Array([
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ]);

  class Sha256 {
    constructor() {
      this.h = new Uint32Array([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
      this.w = new Uint32Array(64);
      this.block = new Uint8Array(64);
      this.fill = 0;
      this.length = 0;
    }

    compress(bytes, at) {
      const w = this.w;
      const h = this.h;
      for (let i = 0; i < 16; i++) {
        const j = at + i * 4;
        w[i] = (bytes[j] << 24) | (bytes[j + 1] << 16) | (bytes[j + 2] << 8) | bytes[j + 3];
      }
      for (let i = 16; i < 64; i++) {
        const a = w[i - 15];
        const b = w[i - 2];
        const s0 = ((a >>> 7) | (a << 25)) ^ ((a >>> 18) | (a << 14)) ^ (a >>> 3);
        const s1 = ((b >>> 17) | (b << 15)) ^ ((b >>> 19) | (b << 13)) ^ (b >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) | 0;
      }
      let [a, b, c, d, e, f, g, k] = h;
      for (let i = 0; i < 64; i++) {
        const S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
        const t1 = (k + S1 + ((e & f) ^ (~e & g)) + K[i] + w[i]) | 0;
        const S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
        const t2 = (S0 + ((a & b) ^ (a & c) ^ (b & c))) | 0;
        k = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
      }
      h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += k;
    }

    update(bytes) {
      let i = 0;
      this.length += bytes.length;
      if (this.fill) {
        const take = Math.min(64 - this.fill, bytes.length);
        this.block.set(bytes.subarray(0, take), this.fill);
        this.fill += take;
        i = take;
        if (this.fill < 64) return this;
        this.compress(this.block, 0);
        this.fill = 0;
      }
      for (; i + 64 <= bytes.length; i += 64) this.compress(bytes, i);
      this.block.set(bytes.subarray(i), 0);
      this.fill = bytes.length - i;
      return this;
    }

    hex() {
      const bits = this.length * 8;
      const tail = new Uint8Array(this.fill < 56 ? 64 : 128);
      tail.set(this.block.subarray(0, this.fill));
      tail[this.fill] = 0x80;
      const view = new DataView(tail.buffer);
      view.setUint32(tail.length - 8, Math.floor(bits / 0x100000000));
      view.setUint32(tail.length - 4, bits >>> 0);
      for (let at = 0; at < tail.length; at += 64) this.compress(tail, at);
      return Array.from(this.h, (x) => x.toString(16).padStart(8, "0")).join("");
    }
  }

  // --- IndexedDB: games, saves, accounts (and file bodies where OPFS cannot write) ---
  let opened = null;
  function db() {
    opened ??= new Promise((resolve, reject) => {
      const request = indexedDB.open(DB_NAME, 1);
      request.onupgradeneeded = () => {
        const d = request.result;
        d.createObjectStore("games", { keyPath: "key" });
        d.createObjectStore("saves", { keyPath: "key" });
        d.createObjectStore("accounts", { keyPath: "account" });
        d.createObjectStore("files", { keyPath: "name" });
      };
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    return opened;
  }
  async function run(store, mode, fn) {
    const d = await db();
    return new Promise((resolve, reject) => {
      const tx = d.transaction(store, mode);
      const result = fn(tx.objectStore(store));
      // Resolved on complete, not on the request's success: only then is a write durable.
      tx.oncomplete = () => resolve(result && "result" in result ? result.result : undefined);
      tx.onerror = tx.onabort = () => reject(tx.error);
    });
  }
  const idbGet = (store, key) => run(store, "readonly", (s) => s.get(key));
  const idbAll = (store) => run(store, "readonly", (s) => s.getAll());
  const idbPut = (store, value) => run(store, "readwrite", (s) => { s.put(value); });
  const idbDel = (store, key) => run(store, "readwrite", (s) => { s.delete(key); });

  // --- file bodies: OPFS where it can be written as it streams, else IndexedDB ---
  const canStream = typeof FileSystemFileHandle === "function" && "createWritable" in FileSystemFileHandle.prototype &&
    !!(navigator.storage && navigator.storage.getDirectory);
  let dirHandle = null;
  async function dir() {
    dirHandle ??= navigator.storage.getDirectory().then((root) => root.getDirectoryHandle("gotg-files", { create: true }));
    return dirHandle;
  }
  async function readFile(name) {
    if (canStream) {
      try { return await (await (await dir()).getFileHandle(name)).getFile(); } catch (e) { return null; }
    }
    const row = await idbGet("files", name);
    return row ? row.blob : null;
  }
  async function removeFile(name) {
    if (canStream) {
      try { await (await dir()).removeEntry(name); } catch (e) { /* already gone */ }
    }
    await idbDel("files", name);
  }
  // OPFS appends to a cut-off download; the fallback holds the file in memory.
  async function sink(name, keep) {
    if (canStream) {
      const handle = await (await dir()).getFileHandle(name, { create: true });
      const stream = await handle.createWritable({ keepExistingData: keep > 0 });
      if (keep > 0) await stream.seek(keep); else await stream.truncate(0);
      return { write: (b) => stream.write(b), close: () => stream.close(), abort: () => stream.abort().catch(() => {}) };
    }
    const parts = [];
    return {
      write: async (b) => { parts.push(b); },
      close: () => idbPut("files", { name, blob: new Blob(parts) }),
      abort: async () => {},
    };
  }

  // --- fetching from the service and its byte hosts -------------------------------
  // The catalog's byte hosts, then this service. A cross-origin byte host never
  // sees this site's cookie, so it gets a bearer (pasted, or POST /auth/bearer).
  async function bearerFor(conn) {
    if (conn.token) return conn.token;
    if (conn.minted) return conn.minted;
    const response = await fetch(conn.at("/auth/bearer"), { method: "POST", credentials: "same-origin" });
    if (!response.ok) return "";
    conn.minted = (await response.json()).token || "";
    return conn.minted;
  }
  async function fetchGame(conn, path, extra = {}) {
    const bases = (conn.byteHosts || [])
      .map((b) => b.replace(/\/+$/, ""))
      .filter((b) => location.protocol !== "https:" || b.startsWith("https:"));
    const tried = [];
    for (const base of [...bases, ""]) {
      try {
        let headers = { ...extra, ...(conn.token ? { Authorization: "Bearer " + conn.token } : {}) };
        if (base) {
          const bearer = await bearerFor(conn);
          if (!bearer) { tried.push(base + ": no bearer for a cross-origin byte host"); continue; }
          headers = { ...extra, Authorization: "Bearer " + bearer };
        }
        const response = await fetch(base ? base + path : conn.at(path), { headers, credentials: base ? "omit" : "same-origin" });
        if (response.ok) return response;
        tried.push((base || location.origin) + ": HTTP " + response.status);
      } catch (e) {
        tried.push((base || location.origin) + ": " + e.message);
      }
    }
    throw new Error("fetching " + path.split("/").pop() + ": " + tried.join("; "));
  }

  const ext = (n) => (n.lastIndexOf(".") < 0 ? "" : n.slice(n.lastIndexOf(".")).toLowerCase());
  // The member a system plays: the first in its preference order; a lone file is taken as is.
  function pickRom(files, exts, system) {
    for (const wanted of exts) {
      const hit = files.find((f) => ext(f.name) === wanted);
      if (hit) return hit;
    }
    if (files.length === 1) return files[0];
    throw new Error("none of " + files.length + " files looks like a " + system + " ROM");
  }
  const gamePath = (platform, id, name) => "/games/" + [platform, id, ...name.split("/")].map(encodeURIComponent).join("/");

  // Named by the catalog's sha256; resumed with If-Range on that ETag; kept only
  // when size and hash match.
  async function keepFile(conn, path, want, progress = () => {}) {
    const name = want.sha256;
    const done = await idbGet("files", "ok:" + name);
    const have = await readFile(name);
    if (done && have && have.size === want.size) return have;
    let hash = new Sha256();
    let from = 0;
    if (have && canStream && have.size > 0 && have.size < want.size) {
      // Hash what is already here, then ask only for the rest.
      for (let at = 0; at < have.size; at += 1 << 22) hash.update(new Uint8Array(await have.slice(at, at + (1 << 22)).arrayBuffer()));
      from = have.size;
    }
    const extra = from ? { Range: `bytes=${from}-`, "If-Range": `"${name}"` } : {};
    const response = await fetchGame(conn, path, extra);
    if (from && response.status !== 206) {
      from = 0; // the file changed, or no ranges: start over
      hash = new Sha256();
    }
    const out = await sink(name, from);
    let got = from;
    try {
      const reader = response.body.getReader();
      for (;;) {
        const { done: end, value } = await reader.read();
        if (end) break;
        hash.update(value);
        await out.write(value);
        got += value.length;
        progress(got, want.size);
      }
      await out.close();
    } catch (e) {
      await out.abort();
      throw e;
    }
    const digest = hash.hex();
    if (got !== want.size || digest !== name) {
      await removeFile(name);
      throw new Error(`the download did not match the catalog (${got} bytes, sha256 ${digest.slice(0, 12)}…)`);
    }
    await idbPut("files", { name: "ok:" + name, size: got });
    return readFile(name);
  }

  // --- the emulator: everything EmulatorJS loads for one core -----------------------
  // Both the WebGL 2 and legacy builds: which runs is decided on the phone at start.
  function ejsFiles(core) {
    const files = [
      "data/loader.js", "data/emulator.min.js", "data/emulator.min.css",
      "data/compression/extract7z.js", "data/compression/extractzip.js",
      `data/cores/reports/${core}.json`, `data/cores/${core}-wasm.data`, `data/cores/${core}-legacy-wasm.data`,
    ];
    return files;
  }
  async function keepCore(at, core) {
    const cache = await caches.open(EJS_CACHE);
    let size = 0;
    for (const name of ejsFiles(core)) {
      const url = new URL(at("/play/ejs/" + name), location.href).href;
      let hit = await cache.match(url);
      if (!hit) {
        const response = await fetch(url, { credentials: "same-origin" });
        if (!response.ok) throw new Error(`the emulator file ${name} is missing (HTTP ${response.status})`);
        await cache.put(url, response.clone());
        hit = response;
      }
      size += (await hit.clone().blob()).size;
    }
    // EmulatorJS also asks for the phone's language; a missing one is not an error.
    const lang = (() => { try { return Intl.DateTimeFormat().resolvedOptions().locale; } catch (e) { return ""; } })();
    if (/^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$/.test(lang)) {
      const url = new URL(at(`/play/ejs/data/localization/${lang}.json`), location.href).href;
      if (!(await cache.match(url))) {
        try {
          const response = await fetch(url);
          if (response.ok) await cache.put(url, response);
        } catch (e) { /* optional */ }
      }
    }
    return size;
  }
  async function hasCore(at, core) {
    const cache = await caches.open(EJS_CACHE);
    for (const name of ejsFiles(core)) {
      if (!(await cache.match(new URL(at("/play/ejs/" + name), location.href).href))) return false;
    }
    return true;
  }
  async function coreSize(at, core) {
    const cache = await caches.open(EJS_CACHE);
    let size = 0;
    for (const name of ejsFiles(core).filter((n) => n.startsWith("data/cores/"))) {
      const hit = await cache.match(new URL(at("/play/ejs/" + name), location.href).href);
      if (hit) size += (await hit.blob()).size;
    }
    return size;
  }

  // --- accounts --------------------------------------------------------------------
  // Offline, the app opens as the last account that reached the service.
  async function rememberAccount(account) {
    localStorage.setItem(ACCOUNT_KEY, account);
    await idbPut("accounts", { account, checkedAt: Date.now() });
  }
  function forgetAccount() {
    localStorage.removeItem(ACCOUNT_KEY);
  }
  async function offlineAccount() {
    const account = localStorage.getItem(ACCOUNT_KEY);
    if (!account) return null;
    const row = await idbGet("accounts", account);
    if (!row) return null;
    return { account, checkedAt: row.checkedAt };
  }

  // --- games kept on this device: every game played here, until cleared -------------
  const gameKey = (account, platform, id, variant = "") => `${account}\n${platform}/${id}${variant ? "#" + variant : ""}`;

  async function list(account) {
    return (await idbAll("games")).filter((g) => g.account === account);
  }
  const find = (account, platform, id, variant = "") => idbGet("games", gameKey(account, platform, id, variant));

  // ROM (the catalog's, or plan.rom when the server built it), patch, emulator, catalog row, plan and cover. `conn` is {at, token, byteHosts}.
  async function keep(conn, account, game, plan, progress = () => {}) {
    if (plan.mode !== "browser") throw new Error("this game does not play in a browser");
    // A variant Nix built comes from this service; one a recipe made, from the byte hosts that made it.
    const rom = plan.rom || pickRom(game.files, plan.exts, plan.system);
    const from = plan.rom && !plan.rom.hosts ? { ...conn, byteHosts: [] } : conn;
    if (!/^[0-9a-f]{64}$/.test(rom.sha256 || "")) {
      throw new Error("the catalog has no checksum for this game's file, so a copy could not be checked");
    }
    progress("emulator", 0, 1);
    await keepCore(conn.at, plan.core);
    await keepFile(from, plan.rom ? plan.rom.url : gamePath(game.platform, game.id, rom.name), { sha256: rom.sha256, size: rom.size_bytes },
      (got, total) => progress("game", got, total));
    let patch = null;
    if (plan.patch) {
      progress("patch", 0, 1);
      const response = await fetch(conn.at(plan.patch), { headers: conn.token ? { Authorization: "Bearer " + conn.token } : {} });
      if (!response.ok) throw new Error("fetching the " + plan.variant + " patch: HTTP " + response.status);
      const bytes = new Uint8Array(await response.arrayBuffer());
      const sha256 = new Sha256().update(bytes).hex();
      const out = await sink("patch-" + sha256, 0);
      await out.write(bytes);
      await out.close();
      patch = { sha256, size: bytes.length };
    }
    let art = null;
    try {
      const response = await fetch(conn.at(`/art/${game.platform}/${game.id}`), {
        headers: conn.token ? { Authorization: "Bearer " + conn.token } : {}, credentials: "same-origin",
      });
      if (response.ok) art = await response.blob();
    } catch (e) { /* a game without its cover still plays */ }
    const variant = plan.variant || "";
    const record = {
      key: gameKey(account, game.platform, game.id, variant), account, platform: game.platform, id: game.id, variant,
      title: game.title, game, plan, rom: { name: rom.name, sha256: rom.sha256, size: rom.size_bytes }, patch, art,
      core: plan.core, at: Date.now(),
    };
    await idbPut("games", record);
    // Without it the browser may drop the lot when the phone runs short of space.
    // Chrome answers at once (granted to installed or engaged sites); Safari may prompt.
    let persisted = false;
    try { persisted = await navigator.storage.persist(); } catch (e) { /* not offered */ }
    return { record, persisted };
  }

  // From the device only; null when gone or the wrong size.
  async function romFor(record) {
    const file = await readFile(record.rom.sha256);
    if (!file || file.size !== record.rom.size) return null;
    return file;
  }
  async function patchFor(record) {
    if (!record.patch) return null;
    const file = await readFile("patch-" + record.patch.sha256);
    return file && file.size === record.patch.size ? file : null;
  }
  async function romBySha(sha256, size) {
    if (!(await idbGet("files", "ok:" + sha256))) return null;
    const file = await readFile(sha256);
    return file && file.size === size ? file : null;
  }

  // Removes a download, then every file and emulator core no download still uses.
  async function remove(key) {
    await idbDel("games", key);
    await collect();
  }
  async function removeAll(account) {
    for (const g of await list(account)) await idbDel("games", g.key);
    await collect();
  }
  async function collect() {
    const games = await idbAll("games");
    const used = new Set(games.flatMap((g) => [g.rom.sha256, g.patch ? "patch-" + g.patch.sha256 : null]));
    for (const row of await idbAll("files")) {
      const name = row.name.startsWith("ok:") ? row.name.slice(3) : row.name;
      if (!used.has(name)) { await idbDel("files", row.name); await removeFile(name); }
    }
    if (canStream) {
      for await (const name of (await dir()).keys()) if (!used.has(name)) await removeFile(name);
    }
    const cores = new Set(games.map((g) => g.core));
    const cache = await caches.open(EJS_CACHE);
    for (const request of await cache.keys()) {
      const m = /\/data\/cores\/(?:reports\/)?([a-z0-9_]+?)(?:-legacy)?(?:-wasm\.data|\.json)$/.exec(request.url);
      if (m && !cores.has(m[1])) await cache.delete(request);
    }
  }

  // Saves on the server are dropped; one not there yet only with `unsynced`.
  async function clearSaves(account, { unsynced = false } = {}) {
    let n = 0;
    for (const s of await saves(account)) {
      if (!unsynced && (s.dirty || s.conflict)) continue;
      await idbDel("saves", s.key);
      n += 1;
    }
    return n;
  }
  async function removeSave(account, attr) {
    await idbDel("saves", saveKey(account, attr));
  }

  async function storage() {
    const estimate = navigator.storage && navigator.storage.estimate ? await navigator.storage.estimate() : {};
    const persisted = navigator.storage && navigator.storage.persisted ? await navigator.storage.persisted() : false;
    return { usage: estimate.usage || 0, quota: estimate.quota || 0, persisted };
  }

  // --- saves -------------------------------------------------------------------------
  // Written here first, then pushed: `dirty` until the server has it, `parent` the
  // generation it descends from, so the store's conflict rule holds.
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

  const saveKey = (account, attr) => `${account}\n${attr}`;
  const getSave = (account, attr) => idbGet("saves", saveKey(account, attr));
  async function putSave(account, attr, fields) {
    const before = (await getSave(account, attr)) || { key: saveKey(account, attr), account, attr, parent: "", dirty: false, conflict: false };
    const row = { ...before, ...fields, at: Date.now() };
    await idbPut("saves", row);
    return row;
  }
  async function saves(account) {
    return (await idbAll("saves")).filter((s) => s.account === account);
  }

  // Outcome "synced", "conflict" or "offline" (kept, tried again later).
  async function syncSave(conn, row, { force = false } = {}) {
    let response;
    try {
      response = await fetch(conn.at("/saves/" + row.attr + (force ? "?force=1" : "")), {
        method: "PUT",
        headers: {
          ...(conn.token ? { Authorization: "Bearer " + conn.token } : {}),
          "X-Gotg-Parent": row.parent, "X-Gotg-Device": "web", "Content-Type": "application/json",
        },
        body: row.bundle,
        credentials: "same-origin",
      });
    } catch (e) {
      return { outcome: "offline" };
    }
    if (response.status === 409) {
      // The head may be this very save, pushed before the page closed: synced.
      const head = await headIfSame(conn, row);
      if (head) {
        await putSave(row.account, row.attr, { parent: head, dirty: false, conflict: false });
        return { outcome: "synced", hash: head };
      }
      await putSave(row.account, row.attr, { conflict: true });
      return { outcome: "conflict" };
    }
    if (!response.ok) {
      if (response.status >= 502) return { outcome: "offline" };
      throw new Error("pushing the save: HTTP " + response.status);
    }
    const hash = (await response.json()).hash || row.parent;
    const now = await getSave(row.account, row.attr);
    // A save written while this push was in flight stays dirty, on top of the new head.
    const changed = now && now.bundle !== row.bundle;
    await putSave(row.account, row.attr, { parent: hash, dirty: !!changed, conflict: false });
    return { outcome: "synced", hash };
  }
  async function headIfSame(conn, row) {
    try {
      const response = await fetch(conn.at("/saves/" + row.attr), {
        headers: conn.token ? { Authorization: "Bearer " + conn.token } : {}, credentials: "same-origin",
      });
      if (!response.ok) return "";
      const theirs = unpack(await response.text());
      const mine = unpack(row.bundle);
      const same = Object.keys(theirs).length === Object.keys(mine).length && Object.entries(mine).every(([k, v]) =>
        theirs[k] && theirs[k].length === v.length && theirs[k].every((b, i) => b === v[i]));
      return same ? response.headers.get("X-Gotg-Hash") || "" : "";
    } catch (e) {
      return "";
    }
  }
  async function syncAll(conn, account) {
    const outcomes = [];
    for (const row of await saves(account)) {
      if (row.dirty && !row.conflict) outcomes.push({ attr: row.attr, ...(await syncSave(conn, row)) });
    }
    return outcomes;
  }

  // A mod its recipe makes on the pod holding the ROMs (plan.build): made there now
  // if it is not yet, then fetched like a catalog file, by its sha256.
  async function builtRom(conn, build) {
    const response = await fetchGame(conn, build + "?info");
    const info = await response.json();
    return { name: info.name, sha256: info.sha256, size_bytes: info.size_bytes, url: build, hosts: true };
  }

  window.GotgOffline = {
    builtRom,
    Sha256, pickRom, gamePath, fetchGame, keepFile, keepCore, hasCore, coreSize,
    rememberAccount, forgetAccount, offlineAccount, gameKey, list, find, keep, romFor, patchFor, romBySha,
    remove, removeAll, tidy: collect, storage, pack, unpack, getSave, putSave, saves, removeSave, clearSaves,
    syncSave, syncAll,
  };
})();
