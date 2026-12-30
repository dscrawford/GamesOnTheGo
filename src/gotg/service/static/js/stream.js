// Pure logic, no DOM: which of a person's machines can stream one game, and what
// each says. docs/streaming-per-game.md §2-§4; the picker's game menu says the same.

/** The per-game request protocol this page speaks (§3 `protocol`). */
export const PROTOCOL = 1;

/** The name the plain game goes by among its mods where /ports says nothing else, as in the picker's "Mods:" row. */
export const PLAIN = "emulate";

/** What a build is shown as alone: /ports' `label` (native, emulate, 60 fps, ...), else its own name. */
export function labelOf(ports, variant) {
  return (ports || []).find((p) => p.variant === variant)?.label || variant || PLAIN;
}

/** The Mods choices, each choice once: builds /ports puts in one `group` (a build's split screens, the frame
 * rates, join or host), when two or more are offered, are one
 * {value: "group:<group>", label: "<group>", members: [{variant, label: "<member>"}, ...]}. */
export function modsChoices(offered, ports) {
  const entry = (v) => (ports || []).find((p) => p.variant === v) || {};
  const order = (v) => Number(/\d+/.exec(entry(v).member || "")?.[0] || 0);
  const members = (group) => offered.filter((v) => group && entry(v).group === group).sort((a, b) => order(a) - order(b));
  const rows = [];
  for (const v of offered) {
    const { group } = entry(v);
    const all = members(group);
    if (all.length < 2) rows.push({ value: v, label: labelOf(ports, v) });
    else if (all[0] === v) {
      rows.push({
        value: `group:${group}`,
        label: group,
        members: all.map((m) => ({ variant: m, label: entry(m).member })),
      });
    }
  }
  return rows;
}

/** The STAR mark: Mods choices (modsChoices) with the starred build's label, or its drop-down's, marked. */
export const STAR = "★";
export function markStar(rows, star) {
  if (star === null || star === undefined) return rows;
  return rows.map((r) => {
    if (r.members?.some((m) => m.variant === star)) {
      return { ...r, label: `${r.label} ${STAR}`, members: r.members.map((m) => (m.variant === star ? { ...m, label: `${m.label} ${STAR}` } : m)) };
    }
    return r.value === star ? { ...r, label: `${r.label} ${STAR}` } : r;
  });
}

/** The builds to offer for a game: the plain one ("") first, unless /ports says it does not run, then each variant. */
export function builds(ports, plainRuns = true) {
  // By name, as the picker lists them: a file sort puts pc-2p before pc.
  let mods = [...new Set((ports || []).map((p) => p.variant).filter((v) => v))].sort();
  // `emulate` is the way back from a native port; beside a plain build that is the emulator with settings of its
  // own, it only drops the settings, and the picker does not offer it there either (emulate_for).
  if (labelOf(ports, "") !== "native") mods = mods.filter((v) => v !== "emulate");
  return plainRuns || !mods.length ? ["", ...mods] : mods;
}

/** The build the game menu's Mods: starts on: the caller's star, else the game's declared default, else the
 * plain game where it runs, else the first mod. */
export function firstBuild(offered, { plainRuns = true, defaultVariant = "", star = null } = {}) {
  if (star !== null && offered.includes(star) && (star || plainRuns)) return star;
  if (defaultVariant && offered.includes(defaultVariant)) return defaultVariant;
  if (offered.includes("") && plainRuns) return "";
  return offered[0] ?? "";
}

/** Whether a host's `game` answer has `variant`'s build; a registry without installed_variants knows only the plain one. */
export function built(has, variant = "") {
  if (Array.isArray(has.installed_variants)) return has.installed_variants.includes(variant);
  return variant === "" && !!has.installed;
}

/**
 * One row per live host of the caller's own, in the registry's order.
 *  hosts:    GET /stream/hosts?game=<platform>/<id> (v2; a v1 answer reads as protocol 0)
 *  reaches:  Map name -> GET /stream/play/<name>/reach, or an Error when it could not be asked
 *  machines: GET /machines' list, or [] when the service keeps none
 *  variant:  the build asked about, "" for the plain game; a mod is its own build
 * Ready machines first, then those that install it first. Each row is {name, state, label, reason, can, picker,
 * builds, install}: `can` is whether choosing it streams the game, `picker` whether that machine streams its GOTG
 * picker instead, `builds` whether its first play builds the game, `install` whether choosing it asks that machine
 * to install the game before it can stream.
 */
export function choices(hosts, reaches, machines, game, { variant = "", now = Date.now() / 1000 } = {}) {
  const platform = game.split("/")[0];
  const rows = hosts.filter((x) => !x.shared && x.expires_at > now).map((x) => {
    const machine = machines.find((m) => m.name === x.name && m.owner === x.owner);
    return { name: x.name, ...verdict(x, reaches.get(x.name), machine, platform, variant) };
  });
  // Ready, then installs first, then the rest; otherwise the registry's order (by name).
  const rank = (r) => (r.can ? (r.builds || r.install ? 1 : 0) : 2);
  return [0, 1, 2].flatMap((n) => rows.filter((r) => rank(r) === n));
}

function verdict(host, reach, machine, platform, variant) {
  const older = machine ? machine.current === false : false;
  const row = (state, label, reason, can = false, picker = false, builds = false, install = false) =>
    ({ state, label, reason, can, picker, builds, install });
  if (reach === undefined) return row("asking", "asking…", "");
  if (reach instanceof Error || !reach.reachable) {
    const why = reach instanceof Error ? reach.message : reach.error;
    return row("unreachable", "not reachable", why ? `not offering browser play: ${why}` : "not offering browser play");
  }
  if ((host.protocol || 0) < PROTOCOL) {
    return row(older ? "older" : "picker", older ? "older GOTG" : "picker only",
      `${older ? "runs an older GOTG and " : ""}streams its GOTG picker only today, not one game`, false, true);
  }
  if (!reach.game) {
    return row("older", "older GOTG", "its browser bridge is older: it would stream the picker, not this game", false, true);
  }
  const busy = host.busy || "";
  if (busy === "locked") return row("locked", "locked", `${host.name} is locked`);
  if (busy) return row("busy", "busy", `${host.name} is busy: ${busy}`);
  const has = host.game || {};
  if (!has.runnable) return row("cannot", "cannot run it", `${host.name} does not run ${platform}`);
  if (!built(has, variant)) {
    // The cluster builds it on first play; a personal host is asked to install that build.
    if (host.builds_on_play) return row("install", "installs first", "builds it first, about a minute", true, false, true);
    const others = (has.installed_variants || []).filter((v) => v !== variant).map((v) => v || PLAIN);
    return row("install", "installs first", `${variant ? `${variant} is ` : ""}not installed on ${host.name} yet: `
      + `choose it to install, then stream${others.length ? ` (built there: ${others.join(", ")})` : ""}`,
      true, false, false, true);
  }
  if (older) return row("ready", "ready · older GOTG", `${host.name} runs an older GOTG; it can still stream this`, true);
  return row("ready", "ready", "", true);
}

