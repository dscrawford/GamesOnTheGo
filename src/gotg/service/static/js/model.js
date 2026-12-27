// Pure logic, no DOM: what the pygame picker's catalog.py/filters.py decide.

export const PER_PAGE = 48;

export const regionOf = (game) => game.id.split(".", 1)[0];

export const platforms = (games) => [...new Set(games.map((g) => g.platform))].sort();
export const regions = (games) => [...new Set(games.map(regionOf))].sort();

/** The game an entry is a release of; the service names one for every entry. */
export const groupKey = (g) => `${g.platform}/${g.group ?? g.id}`;

/** A game's releases, the one the service offers first at the head. */
export const releasesOf = (games, game) =>
  games.filter((g) => groupKey(g) === groupKey(game)).sort((a, b) => (a.release_rank ?? 0) - (b.release_rank ?? 0));

/** One entry per game: the release last played, else the preferred one, carrying `releases` when there are several. */
export function grouped(games, played = []) {
  const when = new Map(played.map((p) => [`${p.platform}/${p.id}`, p.last_played]));
  const at = (g) => when.get(`${g.platform}/${g.id}`) ?? -1;
  const groups = new Map();
  for (const g of games) (groups.get(groupKey(g)) ?? groups.set(groupKey(g), []).get(groupKey(g))).push(g);
  return [...groups.values()].map((members) => {
    members.sort((a, b) => (a.release_rank ?? 0) - (b.release_rank ?? 0));
    const head = members.reduce((best, g) => (at(g) > at(best) ? g : best), members[0]);
    return members.length > 1 ? { ...head, releases: members } : head;
  });
}

/** World releases ride through every region filter except region=world itself; a game matches by any release. */
export function filter(games, { platform = "", region = "", search = "" } = {}) {
  const q = search.trim().toLowerCase();
  return games.filter((game) => {
    const all = game.releases ?? [game];
    return (!platform || game.platform === platform) &&
      (!region || all.some((g) => regionOf(g) === region || regionOf(g) === "world")) &&
      (!q || all.some((g) => g.title.toLowerCase().includes(q) || g.id.includes(q)));
  });
}

/** The library's orders; the first is what it opens on. */
export const SORTS = { recent: "Recently played", title: "A–Z" };

/** Recently played first (newest first), the rest in catalog order; or by title. */
export function sorted(games, sort = "recent", played = []) {
  if (sort === "title") return [...games].sort((a, b) => a.title.localeCompare(b.title) || a.platform.localeCompare(b.platform));
  const when = new Map(played.map((p) => [`${p.platform}/${p.id}`, p.last_played]));
  if (!when.size) return games;
  const at = (game) => Math.max(...(game.releases ?? [game]).map((g) => when.get(`${g.platform}/${g.id}`) ?? -1));
  return [...games].sort((a, b) => at(b) - at(a)); // stable: the unplayed keep the catalog's order
}

export const page = (items, n) => items.slice(n * PER_PAGE, (n + 1) * PER_PAGE);
export const pageCount = (items) => Math.max(1, Math.ceil(items.length / PER_PAGE));

/** Environment names a game's saves can live in (its own, then its platform's); GET /saves says which exist. */
export const saveAttrs = (game) => [
  { attr: `env-${game.platform}-${game.id.replace(/\./g, "_")}`, scope: "this game" },
  { attr: `env-${game.platform}`, scope: `all ${game.platform} games without their own` },
];

/** Whether a local bundle's parent still matches the head. */
export const conflicts = (head, parent) => !!head && head.hash !== parent;

/** Distinct users across tokens and invites, with counts. */
export function users(tokens, invites) {
  const map = new Map();
  const row = (u) => map.get(u) ?? map.set(u, { user: u, tokens: 0, live: 0, invites: 0 }).get(u);
  for (const t of tokens) {
    const r = row(t.user || t.name);
    r.tokens++;
    if (!t.revoked_at) r.live++;
  }
  for (const i of invites) row(i.user || i.name).invites++;
  return [...map.values()].sort((a, b) => a.user.localeCompare(b.user));
}

/** GameStream's HTTP port, which Moonlight assumes when an address names none. */
export const MOONLIGHT_PORT = 47989;

// An IPv6 address is bracketed so its colons are not read as the port.
const bracketed = (address) => (address.includes(":") ? `[${address}]` : address);

/** A stream host as Moonlight's "Add host" takes it. */
export const hostAddress = (host) => `${bracketed(host.address)}:${host.port}`;

/** A stream host's Moonlight link, naming the port only when it is not GameStream's. */
export const moonlightUrl = (host) =>
  `moonlight://${bracketed(host.address)}${host.port === MOONLIGHT_PORT ? "" : `:${host.port}`}`;

/** GET /stream/hosts split into the caller's own and the shared (cluster) ones, without any past expires_at. */
export function hostGroups(hosts, now = Date.now() / 1000) {
  const live = hosts.filter((x) => x.expires_at > now);
  return { mine: live.filter((x) => !x.shared), shared: live.filter((x) => x.shared) };
}

export function ago(epoch, now = Date.now() / 1000) {
  const s = Math.max(0, Math.round(now - epoch));
  return s < 5 ? "just now" : s < 120 ? `${s} s ago` : `${Math.round(s / 60)} min ago`;
}
