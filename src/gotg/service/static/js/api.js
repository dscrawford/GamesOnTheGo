/*
 * The one place the SPA talks to the network.
 *
 * CONTRACT (docs/web-auth.md, docs/web-api.md):
 *
 *  Auth: a cookie session on the same origin. Every request is sent with
 *    credentials "same-origin". A 401 means "no session": the page navigates to
 *    GET /auth/login?next=<current /ui/ url>, which redirects to the provider
 *    and back. GET /auth/whoami answers {"name": str, "user"?: str, "admin"?: bool};
 *    `admin` is true for a session whose user is in GOTG_ADMIN_USERS, and /admin/*
 *    accepts that session. A developer may paste a bearer token (setBearer), kept
 *    in sessionStorage and sent as Authorization.
 *
 *  GET /catalog -> {"version":2,"games":[{id,platform,handler,title,
 *    files:[{name,size_bytes,sha256}]}], files_url?, files_urls?}.
 *    Region is the id's prefix before "." (usa, eur, jpn, world), as in the picker.
 *  GET /art/<platform>/<id> -> image bytes, or 404 (X-Gotg-Art: miss|absent).
 *    Fetched as a blob so it works with a cookie or a bearer.
 *
 *  Saves are per environment attr (^env-[a-z0-9][a-z0-9_-]*$).
 *  GET /saves -> {version:1, saves:[{attr, head:{generation,hash,size,device,written_at},
 *    generations, devices, overwritten_generations, has_conflict, sync}]}
 *  GET /saves/<attr>/meta -> {generation, hash, size, device, written_at, bundle}|404
 *  GET /saves/<attr>/history -> {"generations":[{generation,hash,size,device,written_at,current}]}
 *  GET /saves/<attr>/gen/<n> and GET /saves/<attr> -> zstd bundle bytes,
 *    headers X-Gotg-Generation, X-Gotg-Hash
 *  PUT /saves/<attr>[?force=1] body=bundle, X-Gotg-Parent=<hash>, X-Gotg-Device
 *    -> 200 meta | 409 head meta (the conflict)
 *
 *  Ports (portable builds a client pushed with `gotg port push`, per user):
 *  GET /ports/<platform>/<id> -> {version:1, available:[{output, variant, description,
 *    build: {output, sha256, size, device, written_at}|null}], plain_runs, default_variant,
 *    windows:[{output, variant, build: {kind:"win", ...}}],
 *    runtimes:{<variant>: {name, script, size, files:[{name, size}]}}}; 503 without a store.
 *    runtimes: what GET <files host>/games/<platform>/<id>?variant=<variant> adds to the zip;
 *    one file alone is GET <files host>/games/<platform>/<id>/<name>?runtime=<variant> (resumable).
 *    plain_runs false: the plain game does not run (it needs a mod); default_variant "" when none is declared.
 *    With no ports store: the same list, every build null, windows [], and store: false.
 *  GET /ports/<output>/file -> the build's bytes (a download; the session cookie is the credential).
 *  GET /ports/<output>/win/file -> the output's Windows exe (`gotg port push --windows`).
 *
 *  Stream hosts (docs/streaming-plan.md, wire format v1; the registry owns it):
 *  GET /stream/hosts -> {version:1, heartbeat, hosts:[{name, backend, address, port, gpu,
 *    capacity, owner, shared, registered_at, last_seen, expires_at}]}: the caller's own, then
 *    the shared (cluster) ones. 503 without a store, 403 without the stream grant. The browser player is /stream/play/<name>.
 *  GET /stream/hosts?game=<platform>/<id> -> {version:2, ...}: each host adds platforms, protocol, busy
 *    and game: {installed, runnable} (docs/streaming-per-game.md §3).
 *  GET /stream/play/<name>/reach -> {reachable, address, port, udp, game, error}: whether the service
 *    reaches that host's bridge, and whether the bridge can start one game ("GOTG game").
 *    /stream/play/<name>?game=<platform>/<id> plays that game from it (POST /stream/requests, §2).
 *  GET /machines -> {version:1, now, machines:[{name, owner, rev, current, busy, ...}]} (docs/machine-updates.md).
 *  POST /stream/requests {host, game, variant?, client, install: true} -> the request record {id, state, reason, ...}:
 *    asks one of the caller's hosts to install a game (#118). GET /stream/requests/<id> reads how it goes:
 *    pending, claimed (reason = progress), then ended ("installed on <host>") or refused (reason = why).
 *
 *  Admin (existing): GET /admin/info {public_url}; GET /admin/invites
 *    {invites:[{name,user,created_at,expires_at}]}; POST /admin/invites
 *    {name,user?,ttl_days?} -> {name,code}; GET /admin/tokens
 *    {tokens:[{name,user,display,created_at,expires_at,revoked_at,last_used_at}]};
 *    DELETE /admin/tokens/<name> -> {revoked}. Times are epoch seconds.
 *    Users are not a resource: they are the distinct `user` of tokens/invites.
 */

const BEARER_KEY = "gotg.bearer";
const DOWNLOAD_KEY = "gotg.download";

export class ApiError extends Error {
  constructor(status, message, body) {
    super(message);
    this.status = status;
    this.body = body;
  }
}

export const setBearer = (token) =>
  token ? sessionStorage.setItem(BEARER_KEY, token) : sessionStorage.removeItem(BEARER_KEY);

// Where the service is mounted: "" at a site's root, or a path prefix such as
// "/c/<id>/gotg" behind a reverse proxy that strips it. The UI lives at
// <BASE>/ui/, so everything before that is the base. Every path below starts
// with "/" and is relative to it.
export const BASE = location.pathname.replace(/\/ui(\/.*)?$/, "");

export const loginUrl = () => `${BASE}/auth/login?next=${encodeURIComponent(location.pathname + location.hash)}`;

async function raw(path, { method = "GET", body, headers = {}, query } = {}) {
  const h = { ...headers };
  const bearer = sessionStorage.getItem(BEARER_KEY);
  if (bearer) h.Authorization = `Bearer ${bearer}`;
  let init = { method, headers: h, credentials: "same-origin" };
  if (body !== undefined) {
    if (typeof body === "string" || body instanceof Blob || body instanceof ArrayBuffer) init.body = body;
    else {
      init.body = JSON.stringify(body);
      h["Content-Type"] = "application/json";
    }
  }
  const url = BASE + (query ? `${path}?${new URLSearchParams(query)}` : path);
  return fetch(url, init);
}

// Offline (docs/web-install.md): the library is what this device keeps; the rest fails.
export const Offline = window.GotgOffline;
let offline = null;
export const isOffline = () => offline !== null;
export const offlineAccount = () => offline;
export function useOffline(account) {
  offline = account;
  catalogCache = undefined;
  artCache.clear();
}
/** A failure that means "no network", not "the service said no". */
export const unreachable = (e) => e instanceof TypeError || (e instanceof ApiError && e.status >= 502 && e.status <= 504);

/** What the offline store needs to fetch for this tab: the path prefix, a pasted bearer, the byte hosts. */
export async function connection() {
  const cat = await catalog();
  return { at: (p) => BASE + p, token: sessionStorage.getItem(BEARER_KEY) || "", byteHosts: cat.files_urls || (cat.files_url ? [cat.files_url] : []) };
}

function offlineError() {
  const err = new ApiError(0, "this needs the network");
  err.offline = true;
  return err;
}

async function call(path, opts) {
  if (offline) throw offlineError();
  const res = await raw(path, opts);
  if (res.status === 401) {
    const err = new ApiError(401, "not signed in");
    err.login = true;
    throw err;
  }
  const text = await res.text();
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch { /* not json */ }
  if (!res.ok) throw new ApiError(res.status, (data && data.error) || text || res.statusText, data);
  return data;
}

export const me = () => call("/auth/whoami");
/** A script that downloads one game file by file, resuming, with a week's token for that game alone: a Blob.
 * Plain fetch, not raw(): the session cookie mints it, and a pasted bearer would be refused. */
export async function downloadScript(platform, id, shell, variant = "") {
  if (offline) throw offlineError();
  const res = await fetch(`${BASE}/auth/download`, {
    method: "POST",
    credentials: "same-origin",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(variant ? { platform, id, shell, variant } : { platform, id, shell }),
  });
  if (res.status === 401) throw Object.assign(new ApiError(401, "not signed in"), { login: true });
  if (!res.ok) {
    const text = await res.text();
    let data = null;
    try { data = JSON.parse(text); } catch { /* not json */ }
    throw new ApiError(res.status, (data && data.error) || text || res.statusText, data);
  }
  return res.blob();
}

/** A single-use install link for one of the signed-in person's devices: {user, code, install_url, expires_in}. */
export const installLink = () => call("/auth/install", { method: "POST", body: "" });

/** How a game plays: {mode: "browser", experimental, note, ...} or
 * {mode: "launcher", nix}. Null when the service has no player (/play/plan 404). */
export const playPlan = (platform, id, variant = "") => offline
  ? Offline.find(offline.account, platform, id, variant).then((r) => (r ? r.plan : null))
  : call(`/play/plan/${encodeURIComponent(platform)}/${encodeURIComponent(id)}${variant ? `?${new URLSearchParams({ variant })}` : ""}`).catch((e) => {
    if (e.status === 404) return null;
    throw e;
  });
export const playUrl = (platform, id, variant = "") =>
  `${BASE}/play/?${new URLSearchParams({ platform, id, ...(variant ? { variant } : {}) })}`;

export async function isAdmin(who) {
  if (who && typeof who.admin === "boolean") return who.admin;
  try { await call("/admin/info"); return true; } catch { return false; }
}

let catalogCache;
/** Where a game file downloads from: the catalog's https byte hosts in its
 * order of preference (an https page's link to http would be mixed content),
 * then this service, which answers 503 when it holds no files. */
export function fileBases(cat) {
  const hosts = cat.files_urls || (cat.files_url ? [cat.files_url] : []);
  const ok = hosts.map((b) => b.replace(/\/+$/, "")).filter((b) => location.protocol !== "https:" || b.startsWith("https:"));
  return ok.length ? ok : [location.origin + BASE];
}

/** A token a plain link can carry to a byte host on another origin: the one
 * pasted into this tab, or a short-lived one minted for the signed-in session
 * (POST /auth/bearer), kept for the tab. The byte host takes it as ?token= on
 * /games reads only. */
export async function downloadToken() {
  const pasted = sessionStorage.getItem(BEARER_KEY);
  if (pasted) return pasted;
  const kept = JSON.parse(sessionStorage.getItem(DOWNLOAD_KEY) || "null");
  if (kept && kept.until > Date.now()) return kept.token;
  const data = await call("/auth/bearer", { method: "POST" });
  // Renewed an hour early, so a download started now does not outlive it.
  const until = Date.now() + (data.expires_in - 3600) * 1000;
  sessionStorage.setItem(DOWNLOAD_KEY, JSON.stringify({ token: data.token, until }));
  return data.token;
}

/** A link under the byte host's /games, carrying a token when it is on another origin. */
async function gamesUrl(segments, query = {}) {
  const base = fileBases(await catalog())[0];
  const params = new URLSearchParams(query);
  // same origin: the cookie is enough
  if (base !== location.origin + BASE) params.set("token", await downloadToken());
  const url = `${base}/games/${segments.map(encodeURIComponent).join("/")}`;
  return params.size ? `${url}?${params}` : url;
}

/** The link for one member file of a game. */
export const fileUrl = (platform, id, name) => gamesUrl([platform, id, ...name.split("/")]);

/** The link for a whole game as one zip of every member, with a variant's Windows runtime when it names one. */
export const gameZipUrl = (platform, id, variant = "") => gamesUrl([platform, id], variant ? { variant } : {});

/** The link for one file of a variant's Windows runtime (darner.exe), alone and resumable. */
export const runtimeFileUrl = (platform, id, variant, name) => gamesUrl([platform, id, name], { runtime: variant });

export const catalog = () => (catalogCache ??= (offline ? offlineCatalog() : call("/catalog")).catch((e) => { catalogCache = undefined; throw e; }));

/** Offline, the library is what was downloaded for this account: one row per game. */
async function offlineCatalog() {
  const rows = new Map();
  for (const r of await Offline.list(offline.account)) rows.set(`${r.platform}/${r.id}`, { ...r.game, title: r.title });
  return { version: 2, games: [...rows.values()] };
}

const artCache = new Map();
/** A blob: URL for a game's art, or null when there is none. */
export function art(platform, id) {
  const key = `${platform}/${id}`;
  if (!artCache.has(key) && offline) {
    artCache.set(key, Offline.list(offline.account).then((rows) => {
      const kept = rows.find((r) => r.platform === platform && r.id === id && r.art);
      return kept ? URL.createObjectURL(kept.art) : null;
    }));
  }
  if (!artCache.has(key)) {
    artCache.set(key, raw(`/art/${encodeURIComponent(platform)}/${encodeURIComponent(id)}`)
      .then(async (r) => (r.ok ? URL.createObjectURL(await r.blob()) : null))
      .catch(() => null));
  }
  return artCache.get(key);
}

/** This user's plays, newest first, from any machine; [] when the service keeps none. */
/** The caller's starred builds as {"<platform>/<id>": variant}, "" the plain game; {} when the service keeps none. */
export const stars = () => call("/stars")
  .then((r) => Object.fromEntries((r.stars || []).map((s) => [`${s.platform}/${s.id}`, s.variant])))
  .catch((e) => { if (e.login) throw e; return {}; });
/** Star one build of a game ("" plain), or with null take the star off: its Steam entry then asks. */
export const setStar = (platform, id, variant) => {
  const at = `/stars/${encodeURIComponent(platform)}/${encodeURIComponent(id)}`;
  return variant === null ? call(at, { method: "DELETE" }) : call(at, { method: "PUT", body: { variant } });
};
export const played = () => call("/played").then((r) => r.played).catch((e) => { if (e.login) throw e; return []; });
export const saveList = () => call("/saves").then((r) => r.saves);
export const saveMeta = (attr) => call(`/saves/${attr}/meta`).catch((e) => { if (e.status === 404) return null; throw e; });
export const saveHistory = (attr) => call(`/saves/${attr}/history`).then((r) => r.generations);

export async function saveBytes(attr, generation) {
  const res = await raw(generation ? `/saves/${attr}/gen/${generation}` : `/saves/${attr}`);
  if (!res.ok) throw new ApiError(res.status, "could not fetch the bundle");
  return res.blob();
}

/** PUT a bundle. Resolves {ok:true, meta} or {ok:false, head} on a 409. */
export async function savePut(attr, bundle, { parent = "", device = "web", force = false } = {}) {
  try {
    const meta = await call(`/saves/${attr}`, {
      method: "PUT", body: bundle, query: force ? { force: "1" } : undefined,
      headers: { "X-Gotg-Parent": parent, "X-Gotg-Device": device, "Content-Type": "application/zstd" },
    });
    return { ok: true, meta };
  } catch (e) {
    if (e.status === 409) return { ok: false, head: e.body };
    throw e;
  }
}

/** What the flake can build for a game, with plain_runs and default_variant, and the game's
 * pushed Windows builds (windows); null when the service keeps none. */
export const gameBuilds = (platform, id) =>
  call(`/ports/${encodeURIComponent(platform)}/${encodeURIComponent(id)}`).catch((e) => {
    if (e.status === 404 || e.status === 503) return null;
    throw e;
  });
export const portUrl = (output) => `${BASE}/ports/${encodeURIComponent(output)}/file`;
export const windowsUrl = (output) => `${BASE}/ports/${encodeURIComponent(output)}/win/file`;

/** The stream hosts this user may point Moonlight at; null when the service keeps none, false when the user may not stream. */
export const streamHosts = () =>
  call("/stream/hosts").catch((e) => {
    if (e.status === 403) return false;
    if (e.status === 404 || e.status === 503) return null;
    throw e;
  });
export const streamPlayUrl = (name) => `${BASE}/stream/play/${encodeURIComponent(name)}`;
/** The browser player for one build of a game from that host ("GOTG game", not its picker); `builds`: its first play builds it. */
export const streamGameUrl = (name, game, builds = false, variant = "") =>
  `${streamPlayUrl(name)}?${new URLSearchParams({ game, ...(variant ? { variant } : {}), ...(builds ? { builds: "1" } : {}) })}`;

/** GET /stream/hosts?game=: v2 records, each saying whether it has and can run that game. */
export const streamHostsFor = (game) => call("/stream/hosts", { query: { game } }).then((r) => r.hosts);
/** Whether the service reaches a host's bridge, and whether that bridge starts one game. */
export const streamReach = (name) => call(`/stream/play/${encodeURIComponent(name)}/reach`);
/** The caller's machines and the GOTG each runs; [] when the service keeps none. */
export const machines = () => call("/machines").then((r) => r.machines).catch(() => []);
/** Asks one of the caller's hosts to install a game; resolves the request's record. `variant` "" is the default build. */
export const requestInstall = (host, game, variant = "") => call("/stream/requests", {
  method: "POST", body: { host, game, client: "browser", install: true, ...(variant ? { variant } : {}) },
});
/** One stream request of the caller's, as it stands. */
export const streamRequest = (id) => call(`/stream/requests/${encodeURIComponent(id)}`);

export const admin = {
  tokens: () => call("/admin/tokens").then((r) => r.tokens),
  invites: () => call("/admin/invites").then((r) => r.invites),
  info: () => call("/admin/info"),
  mint: (name, user, ttl_days) => call("/admin/invites", { method: "POST", body: { name, ...(user ? { user } : {}), ttl_days } }),
  revoke: (name) => call(`/admin/tokens/${encodeURIComponent(name)}`, { method: "DELETE" }),
};
