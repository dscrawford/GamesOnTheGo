// GOTG's service worker (docs/web-install.md); the service fills in VERSION and
// SHELL. It never answers for anything authenticated, nor touches a credential.
"use strict";
const VERSION = "__VERSION__";
const SHELL = __SHELL__;
const SHELL_CACHE = "gotg-shell-" + VERSION;
// Shared with the pages (static/play/offline.js): EmulatorJS's files.
const EJS_CACHE = "gotg-ejs";
const SCOPE = new URL(self.registration.scope);
// A phone on a dead network is slow to fail, not quick: past this, the copy on the device.
const NETWORK_WAIT_MS = 4000;

const inScope = (path) => SCOPE.pathname + path;
const shellPaths = new Set(SHELL.map(inScope));

self.addEventListener("install", (event) => {
  event.waitUntil((async () => {
    const shell = await caches.open(SHELL_CACHE);
    await shell.addAll(SHELL.map(inScope));
    // Refresh every kept EmulatorJS file before taking over; offline, keep the old one.
    const ejs = await caches.open(EJS_CACHE);
    for (const request of await ejs.keys()) {
      try {
        const response = await fetch(request.url, { cache: "no-cache" });
        if (response.ok) await ejs.put(request, response);
      } catch (e) { /* offline: keep it */ }
    }
    await self.skipWaiting();
  })());
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    for (const name of await caches.keys()) {
      if (name.startsWith("gotg-shell-") && name !== SHELL_CACHE) await caches.delete(name);
    }
    await self.clients.claim();
  })());
});

function withTimeout(promise, ms) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error("timeout")), ms);
    promise.then((v) => { clearTimeout(timer); resolve(v); }, (e) => { clearTimeout(timer); reject(e); });
  });
}

// The shell: the network first, so nothing stale shows online; the device's copy when it fails.
async function shellFirst(request, path) {
  const cache = await caches.open(SHELL_CACHE);
  if (self.navigator.onLine === false) {
    const kept = await cache.match(path);
    if (kept) return kept; // airplane mode: no reason to wait on the network
  }
  try {
    const response = await withTimeout(fetch(request), NETWORK_WAIT_MS);
    if (response.ok && response.type === "basic") await cache.put(path, response.clone());
    return response;
  } catch (e) {
    const kept = await cache.match(path);
    if (kept) return kept;
    throw e;
  }
}

// EmulatorJS: the same bytes for everyone, and changed only by a deploy (see install).
async function emulatorFirst(request) {
  const cache = await caches.open(EJS_CACHE);
  const kept = await cache.match(request.url);
  if (kept) return kept;
  const response = await fetch(request);
  if (response.ok && response.type === "basic") await cache.put(request.url, response.clone());
  return response;
}

self.addEventListener("fetch", (event) => {
  const { request } = event;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== SCOPE.origin || !url.pathname.startsWith(SCOPE.pathname)) return;
  const path = url.pathname;
  if (path.startsWith(inScope("play/ejs/"))) {
    event.respondWith(emulatorFirst(request));
    return;
  }
  // The player's page is one file whatever game its query names.
  if (path === inScope("ui/") || path === inScope("ui/index.html") || path === inScope("play/") || shellPaths.has(path)) {
    const key = path === inScope("ui/index.html") ? inScope("ui/") : path;
    event.respondWith(shellFirst(request, key));
  }
});
