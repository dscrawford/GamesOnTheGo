import * as api from "../api.js";
import { bytes, h } from "../dom.js";
import { regionOf } from "../model.js";
import { going, targets } from "../install.js";
import { builds, choices, firstBuild, PLAIN } from "../stream.js";
import { install, progress, runFor } from "./installing.js";

export async function detail(root, ctx) {
  const [platform, id] = ctx.segs;
  const game = (await api.catalog()).games.find((g) => g.platform === platform && g.id === id);
  if (!game) {
    root.replaceChildren(h("div", { class: "banner" }, `No game ${platform}/${id}.`), h("a", { href: "#/" }, "Back"));
    return;
  }
  const art = h("div", { class: "art" });
  api.art(platform, id).then((url) => art.replaceChildren(url ? h("img", { src: url, alt: game.title }) : h("p", { class: "dim" }, "No art")));
  const total = game.files.reduce((n, f) => n + f.size_bytes, 0);
  // Filled in once the service says how this system plays; empty if it has no player.
  // Waiting and failing are said: on a slow phone a silent row read as "no Play".
  const play = h("div", { class: "play" });
  // "Download for offline", or what is on this device and how big it is.
  const keep = h("div", { class: "keep" });
  // The "Mods:" choice Play, Stream and Install all follow; "" is the plain game.
  const pick = { variant: "" };
  const askPlan = () => {
    const { variant } = pick;
    play.replaceChildren(h("p", { class: "dim", id: "play-wait" }, "Checking how this plays…"));
    return api.playPlan(platform, id, variant).then((plan) => {
      if (variant !== pick.variant) return; // another build was chosen meanwhile
      play.replaceChildren();
      if (plan && plan.mode === "browser") {
        const expired = ctx.offline && api.offlineAccount().expired;
        play.replaceChildren(
          expired ? h("button", { class: "primary", id: "play", disabled: true }, "▶ Play: connect once to keep playing offline")
            : h("a", { class: "button primary", href: api.playUrl(platform, id, variant), id: "play" }, "▶ Play in browser"),
          ...(plan.experimental ? [h("span", { class: "dim" }, " experimental: may stutter on slower devices")] : []));
        if (ctx.account) offlineRow(keep, ctx, game, plan);
      } else {
        keep.replaceChildren();
        if (plan && plan.nix) {
          play.replaceChildren(
            h("p", { class: "dim", id: "no-play" }, plan.reason || "Not playable in a browser."),
            h("p", {}, "With the Nix launcher: ", h("code", {}, plan.nix)));
        }
      }
    }).catch((e) => {
      if (variant !== pick.variant) return;
      if (e.login) {
        location.href = api.loginUrl();
        return;
      }
      const retry = h("button", { class: "row", id: "play-retry" }, "↻ Try again");
      retry.onclick = askPlan;
      play.replaceChildren(h("p", { class: "bad" }, `Could not ask how this plays: ${e.message}`), retry);
    });
  };
  askPlan();
  if (ctx.offline) {
    root.replaceChildren(
      h("p", {}, h("a", { href: "#/" }, "← Downloaded games")),
      h("div", { class: "detail" }, art, h("div", { class: "info" },
        h("h1", {}, game.title),
        h("p", { class: "dim" }, `${game.platform} · ${regionOf(game)} · ${game.handler}`),
        h("div", { class: "menu" }, play, keep,
          h("button", { class: "row", id: "stream", disabled: true }, "⇶ Stream: needs the network"),
          h("button", { class: "row", id: "install-offline", disabled: true }, "+ Install on a machine: needs the network")))));
    return;
  }
  // Stream: shown to anyone the service lets stream; the machines are asked when it is chosen.
  // The button is a row of the menu; the machines open under the menu, not inside it.
  const stream = h("div");
  const machinesAt = h("div", { class: "stream" });
  const installs = h("div", { class: "installs" });
  const mods = h("div", { class: "mods" });
  // An install ending or another build chosen: both lists read the hosts again.
  const changed = () => {
    installRows(game, installs, pick.variant, changed);
    machinesAt.querySelector(".chooser")?.refresh();
  };
  // The flake's native ports and variants of this game, filled in when the service answers.
  const ports = h("div", { class: "ports" });
  const offers = api.gameBuilds(platform, id).then((said) => {
    const list = said?.available;
    if (list && list.length && said.store !== false) ports.replaceChildren(...portsSection(game, list));
    // A game whose plain build does not run (its <id>.json, as GTA VI) offers its mods only, even one.
    const plainRuns = said?.plain_runs !== false;
    const offered = builds(list, plainRuns);
    pick.variant = firstBuild(offered, { plainRuns, defaultVariant: said?.default_variant || "" });
    if (pick.variant) askPlan();
    if (offered.length < 2 && !pick.variant) return;
    mods.replaceChildren(modsRow(offered, pick, () => { askPlan(); changed(); }));
  }).catch(() => { /* the page still works without it */ });
  // Wait for the starting build: a mod-only game must not offer its plain one.
  Promise.all([api.streamHosts(), offers]).then(([data]) => {
    if (!data) return;
    stream.replaceChildren(streamButton(game, machinesAt, pick, changed));
    installRows(game, installs, pick.variant, changed);
  }).catch(() => { /* the page still works without it */ });
  root.replaceChildren(
    h("p", {}, h("a", { href: "#/" }, "← All games")),
    h("div", { class: "detail" }, art, h("div", { class: "info" },
      h("h1", {}, game.title),
      h("p", { class: "dim" }, `${game.platform} · ${regionOf(game)} · ${game.handler}`),
      // The picker's per-game menu: one row per thing to do with this game.
      h("div", { class: "menu" },
        play,
        keep,
        mods,
        stream,
        installs,
        game.files.length ? downloadButton(game, total) : null,
        h("a", { class: "row", href: `#/saves/${encodeURIComponent(platform)}/${encodeURIComponent(id)}` }, "Saves for this game")),
      machinesAt,
      h("p", {}, h("code", {}, `gotg play ${game.id}`)),
      ports,
      h("details", { class: "files" },
        h("summary", {}, `Files (${game.files.length} · ${bytes(total)})`),
        h("table", { class: "files" }, h("tr", {}, h("th", {}, "Name"), h("th", {}, "Size")),
          game.files.map((f) => h("tr", {}, h("td", {}, f.name), h("td", {}, bytes(f.size_bytes)))))))));
}

/** The one download of a game: its file as it is, or every file as one zip.
 * Resolved on click: the byte host's port moves when its tunnel reconnects,
 * and the token is minted only when someone wants it. */
export function downloadButton(game, total) {
  const [only] = game.files.length === 1 ? game.files : [];
  const button = h("button", { class: "row download", id: "download" },
    `⬇ Download (${bytes(total)}${only ? "" : `, ${game.files.length} files as .zip`})`);
  button.onclick = async () => {
    button.disabled = true;
    try {
      const href = only ? await api.fileUrl(game.platform, game.id, only.name) : await api.gameZipUrl(game.platform, game.id);
      const a = h("a", { href, download: only ? only.name.split("/").pop() : `${game.id}.zip` });
      document.body.append(a);
      a.click();
      a.remove();
    } catch (e) {
      if (e.login) location.href = api.loginUrl();
      else alert(`Could not start the download: ${e.message}`);
    } finally {
      button.disabled = false;
    }
  };
  return button;
}

/** "Mods: <build>", one choice for the whole menu as in the picker. */
function modsRow(offered, pick, chose) {
  const select = h("select", { id: "mod", "aria-label": "Mods" },
    offered.map((v) => h("option", { value: v, selected: v === pick.variant }, v || PLAIN)));
  select.onchange = () => { pick.variant = select.value; chose(); };
  return h("label", {}, "Mods: ", select);
}

function streamButton(game, where, pick, changed) {
  const button = h("button", { class: "primary", id: "stream" }, "⇶ Stream");
  button.onclick = () => {
    button.disabled = true;
    chooser(game, where, pick, changed).finally(() => { button.disabled = false; });
  };
  return button;
}

/** "Install on <host>" for each of the person's machines that runs this game but lacks the chosen build, and the
 * progress of any install of that build asked for here; read again whenever one ends or another build is chosen. */
async function installRows(game, where, variant, changed) {
  const key = `${game.platform}/${game.id}`;
  let hosts;
  try {
    hosts = await api.streamHostsFor(key);
  } catch {
    return; // the page still works without it
  }
  const lacking = new Set(targets(hosts, variant).map((x) => x.name));
  const rows = hosts.filter((x) => !x.shared && (lacking.has(x.name) || runFor(x.name, key, variant))).map((x) => {
    const run = runFor(x.name, key, variant);
    const button = h("button", { class: "install-on" }, `+ Install ${variant ? `${variant} ` : ""}on ${x.name}`);
    button.disabled = Boolean(run && going(run.state, Date.now()));
    button.onclick = () => {
      button.disabled = true;
      install(x.name, key, game.title, variant, changed);
      changed();
    };
    return h("div", { "data-host": x.name }, lacking.has(x.name) ? button : null, run ? progress(run) : null);
  });
  where.replaceChildren(...rows);
}

/** The person's machines that could stream this game, each with what it can do today.
 * Shown even when only one can: choosing the machine is the person's step.
 * Each machine says whether the build the menu's "Mods:" names is there, and choosing one that lacks it installs it. */
async function chooser(game, where, pick, changed) {
  const key = `${game.platform}/${game.id}`;
  where.querySelector(".chooser")?.remove();
  // The first answer can take seconds over Tailscale; a spinner says the page has not stalled.
  const spin = h("span", { class: "spinner", "aria-hidden": "true" });
  const list = h("ul", { class: "machines" }, h("li", { class: "dim", id: "asking-machines" }, spin, "Asking your machines…"));
  const close = h("button", { class: "close", "aria-label": "Close" }, "✕");
  const panel = h("div", { class: "card chooser", id: "chooser" },
    h("div", { class: "head" }, h("strong", {}, `Stream ${game.title} from…`), close), list);
  close.onclick = () => panel.remove();
  where.append(panel);
  let hosts;
  let machines;
  try {
    [hosts, machines] = await Promise.all([api.streamHostsFor(key), api.machines()]);
  } catch (e) {
    if (e.login) location.href = api.loginUrl();
    list.replaceChildren(h("li", { class: "bad" }, `Could not ask the service: ${e.message}`));
    return;
  }
  const reaches = new Map();
  const draw = () => {
    const { variant } = pick;
    const head = panel.querySelector("strong");
    head.textContent = `Stream ${game.title}${variant ? ` (${variant})` : ""} from…`;
    const rows = choices(hosts, reaches, machines, key, { variant });
    list.replaceChildren(...(rows.length ? rows.map((row) => machineRow(row, game, variant, changed)) : [h("li", { class: "dim", id: "no-machines" },
      "None of your machines is streaming. On one, run ", h("code", {}, "gotg stream host"), ".")]));
  };
  panel.refresh = async () => {
    hosts = await api.streamHostsFor(key).catch(() => hosts);
    if (panel.isConnected) draw();
  };
  draw();
  await Promise.all(hosts.filter((x) => !x.shared).map((x) => api.streamReach(x.name)
    .catch((e) => e)
    .then((said) => { reaches.set(x.name, said); draw(); })));
}

function machineRow(row, game, variant, changed) {
  const key = `${game.platform}/${game.id}`;
  const chip = h("span", { class: `chip ${row.state}` }, row.label);
  const run = runFor(row.name, key, variant);
  let name;
  if (row.install) {
    name = h("button", { class: "primary machine", title: row.reason }, row.name);
    name.disabled = Boolean(run && going(run.state, Date.now()));
    name.onclick = () => {
      name.disabled = true;
      install(row.name, key, game.title, variant, changed);
      changed();
    };
  } else if (row.can) {
    name = h("a", { class: "button primary machine", href: api.streamGameUrl(row.name, key, row.builds, variant) }, row.name);
  } else {
    name = h("button", { class: "machine", disabled: true, title: row.reason }, row.name);
  }
  return h("li", { "data-host": row.name, "data-state": row.state, class: row.can ? "" : "off" },
    name, " ", chip,
    row.reason ? h("div", { class: "dim reason" }, row.reason) : null,
    row.picker ? h("div", { class: "reason" }, h("a", { href: api.streamPlayUrl(row.name) }, `Stream ${row.name}'s GOTG picker instead`)) : null,
    run ? progress(run) : null);
}

const mib = (n) => `${Math.max(1, Math.round(n / 1048576))} MiB`;

/** One row per output the flake builds for this game: a Download when a client
 * has pushed it (`gotg port push`), and otherwise how to push one. */
export function portsSection(game, list) {
  const push = (variant) => `gotg port push ${game.id}${variant ? ` ${variant}` : ""}`;
  return [
    h("h2", {}, "Native ports & variants"),
    h("p", { class: "dim" }, "Each downloads as one file that runs on Linux without Nix: ",
      h("code", {}, "./file login"), " once per machine, then ", h("code", {}, "./file"), "."),
    h("table", {}, h("tr", {}, h("th", {}, "Build"), h("th", {}, "What it is"), h("th", {}, "Download")),
      list.map((p) => h("tr", { class: "port", "data-output": p.output },
        h("td", {}, h("code", {}, p.variant || "default")),
        h("td", {}, p.description, h("br"), h("small", { class: "dim" }, h("code", {}, `nix run gotg#${p.output}`))),
        h("td", {}, p.build
          ? [h("a", { class: "button primary", href: api.portUrl(p.output), download: `gotg-${p.output}.run` }, `⬇ ${mib(p.build.size)}`),
             h("br"), h("small", { class: "dim" }, `${p.build.device || "unknown machine"} · ${new Date(p.build.written_at).toLocaleDateString()}`)]
          : [h("span", { class: "dim" }, "Not built yet. On a machine with Nix: "), h("code", {}, push(p.variant))])))),
  ];
}

const MB = (n) => bytes(n);

/** The game's offline row: "Download for offline" with its size, the progress of one, or what is kept and Remove. */
async function offlineRow(where, ctx, game, plan) {
  const { Offline } = api;
  let rom;
  try {
    rom = Offline.pickRom(game.files, plan.exts, plan.system);
  } catch {
    return where.replaceChildren();
  }
  const kept = await Offline.find(ctx.account, game.platform, game.id, plan.variant || "").catch(() => null);
  const fresh = kept && kept.rom.sha256 === rom.sha256 && (await Offline.romFor(kept));
  if (fresh) {
    const remove = h("button", { class: "row", id: "remove-offline" }, "Remove from this device");
    remove.onclick = async () => {
      remove.disabled = true;
      await Offline.remove(kept.key);
      offlineRow(where, ctx, game, plan);
    };
    const size = kept.rom.size + (kept.patch ? kept.patch.size : 0);
    where.replaceChildren(h("p", { class: "kept-line", id: "kept" }, `✓ Downloaded: plays offline · ${MB(size)} on this device`),
      ctx.offline ? "" : remove);
    return;
  }
  if (ctx.offline) {
    return where.replaceChildren(h("p", { class: "dim" }, "Not downloaded to this device."));
  }
  if (!rom.sha256) {
    return where.replaceChildren(h("p", { class: "dim", id: "no-offline" }, "Cannot be kept offline: the catalog has no checksum for its file."));
  }
  const label = `↓ Download for offline (${MB(rom.size_bytes)} + emulator)`;
  const button = h("button", { class: "row", id: "download-offline" }, kept ? `↓ Update the offline copy (${MB(rom.size_bytes)})` : label);
  const status = h("span", { class: "dim", id: "offline-progress" });
  button.onclick = async () => {
    button.disabled = true;
    try {
      const conn = await api.connection();
      const { persisted } = await Offline.download(conn, ctx.account, game, plan, (what, got, total) => {
        status.textContent = what === "game" ? ` ${Math.floor((100 * got) / (total || 1))}% of ${MB(total)}` : ` getting the ${what}…`;
      });
      if (kept && kept.rom.sha256 !== rom.sha256) await Offline.tidy().catch(() => {}); // the old file
      await offlineRow(where, ctx, game, plan);
      if (!persisted) where.append(h("p", { class: "dim", id: "not-persisted" }, "The browser may clear downloads when the device runs short of space; installing the app makes that less likely."));
    } catch (e) {
      button.disabled = false;
      status.textContent = ` Could not download: ${e.message}. Try again to resume.`;
    }
  };
  where.replaceChildren(button, status);
}
