import * as api from "../api.js";
import { bytes, h } from "../dom.js";
import { regionOf, releasesOf } from "../model.js";
import { going, targets } from "../install.js";
import { builds, choices, firstBuild, markStar, modsChoices } from "../stream.js";
import { install, progress, runFor } from "./installing.js";

export async function detail(root, ctx) {
  const [platform, id] = ctx.segs;
  const { games } = await api.catalog();
  const game = games.find((g) => g.platform === platform && g.id === id);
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
  // Whether this device keeps the game, and how big it is.
  const keep = h("div", { class: "keep" });
  // The "Mods:" choice Play, Stream and Install all follow; "" is the plain game.
  const pick = { variant: "" };
  const askPlan = () => {
    const { variant } = pick;
    play.replaceChildren(h("p", { class: "dim", id: "play-wait" }, "Checking how this plays…"));
    return api.playPlan(platform, id, variant).then((plan) => {
      if (variant !== pick.variant) return; // another build was chosen meanwhile
      // The plan knows the system, not the entry: a composite has no ROM for a tab to load.
      if (plan && game.handler === "composite") {
        plan = { ...plan, mode: "nix", reason: "Made from other games by the Nix launcher; it does not play in a browser." };
      }
      play.replaceChildren();
      if (plan && plan.mode === "browser") {
        play.replaceChildren(
          h("a", { class: "button primary", href: api.playUrl(platform, id, variant), id: "play" }, "▶ Play in browser"),
          ...(plan.experimental ? [h("span", { class: "dim" }, " experimental: may stutter on slower devices")] : []));
        if (ctx.account) keptRow(keep, ctx, game, plan);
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
      h("p", {}, h("a", { href: "#/" }, "← Games on this device")),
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
  const download = game.files.length ? downloadButton(game, total, pick) : null;
  const files = game.files.length ? filesSection(game, total, pick) : null;
  const script = wantsScript(game, total) ? scriptRow(game, pick) : null;
  // An install ending or another build chosen: both lists read the hosts again.
  const changed = () => {
    download?.refresh();
    files?.refresh();
    script?.refresh();
    installRows(game, installs, pick.variant, changed);
    machinesAt.querySelector(".chooser")?.refresh();
  };
  // The flake's native ports and variants of this game, and its Windows builds,
  // filled in when the service answers.
  const ports = h("div", { class: "ports" });
  const windows = h("div", { class: "windows" });
  const starred = api.stars().catch(() => ({}));
  const offers = Promise.all([api.gameBuilds(platform, id), starred]).then(([said, all]) => {
    const key = `${platform}/${id}`;
    const star = key in all ? all[key] : null;
    // A composite has no file of its own for the emulator to run.
    const list = said?.available?.filter((b) => !(game.handler === "composite" && b.variant === "emulate"));
    if (list && list.length && said.store !== false) ports.replaceChildren(...portsSection(game, list));
    if (said && said.store !== false) windows.replaceChildren(...windowsSection(game, said.windows || []));
    // A game whose plain build does not run (its <id>.json, as GTA VI) offers its mods only, even one.
    const plainRuns = said?.plain_runs !== false;
    const offered = builds(list, plainRuns);
    pick.variant = firstBuild(offered, { plainRuns, defaultVariant: said?.default_variant || "", star });
    download?.know(said?.runtimes, list || []);
    files?.know(said?.runtimes);
    script?.know(said?.runtimes);
    if (pick.variant) askPlan();
    if (offered.length < 2 && !pick.variant) return;
    const rows = modsChoices(offered, list);
    const draw = (now) => mods.replaceChildren(
      modsRow(markStar(rows, now), pick, () => { askPlan(); changed(); draw(now); }),
      offered.length > 1 ? dontAsk(platform, id, pick, now, draw) : "");
    draw(star);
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
        releaseRow(releasesOf(games, game), game),
        play,
        keep,
        mods,
        stream,
        installs,
        download,
        script,
        h("a", { class: "row", href: `#/saves/${encodeURIComponent(platform)}/${encodeURIComponent(id)}` }, "Saves for this game")),
      machinesAt,
      h("p", {}, h("code", {}, `gotg play ${game.id}`)),
      windows,
      ports,
      files)));
}

/** The one download of a game: its file as it is, or every file as one zip.
 * It follows the Mods choice: a variant with a Windows runtime (`runtimes` from
 * /ports) downloads as the zip with that runtime beside the game's files.
 * Resolved on click: the byte host's port moves when its tunnel reconnects,
 * and the token is minted only when someone wants it. */
export function downloadButton(game, total, pick = { variant: "" }) {
  const [only] = game.files.length === 1 ? game.files : [];
  const button = h("button", { class: "row download", id: "download" });
  let runtimes = {};
  let named = {};
  const runtime = () => (pick.variant ? runtimes[pick.variant] : undefined);
  button.refresh = () => {
    const rt = runtime();
    if (rt) {
      button.replaceChildren(`⬇ ${game.title} + ${rt.name} for Windows, ${bytes(total + rt.size)}`,
        h("br"), h("small", { class: "dim", id: "download-note" },
          `${game.files.length} game files with ${rt.files.map((x) => x.name).join(" and ")}, as one .zip`));
      return;
    }
    const plain = `⬇ Download (${bytes(total)}${only ? "" : `, ${game.files.length} files as .zip, no resume`})`;
    // A mod picked that brings nothing to Windows: say the download is the game alone.
    const mod = pick.variant && named[pick.variant] !== undefined ? named[pick.variant] || pick.variant : "";
    button.replaceChildren(plain, ...(mod
      ? [h("br"), h("small", { class: "dim", id: "download-note" }, `${mod} adds nothing on Windows: this is the game alone`)]
      : []));
  };
  /** What /ports said: each variant's runtime, and the variants by the name the Mods row shows. */
  button.know = (said, list = []) => {
    runtimes = said || {};
    named = Object.fromEntries(list.map((b) => [b.variant, b.label || b.name || b.variant]));
    button.refresh();
  };
  button.refresh();
  button.onclick = async () => {
    button.disabled = true;
    const rt = runtime();
    try {
      const href = rt ? await api.gameZipUrl(game.platform, game.id, pick.variant)
        : only ? await api.fileUrl(game.platform, game.id, only.name) : await api.gameZipUrl(game.platform, game.id);
      const name = rt ? `${game.id}.${pick.variant}.zip` : only ? only.name.split("/").pop() : `${game.id}.zip`;
      const a = h("a", { href, download: name });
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

/** Resolve a link on click, as the byte host's port and the token are, and start the browser's download. */
async function fetchAs(resolve, name, el) {
  el.setAttribute("aria-busy", "true");
  try {
    const a = h("a", { href: await resolve(), download: name });
    document.body.append(a);
    a.click();
    a.remove();
  } catch (e) {
    if (e.login) location.href = api.loginUrl();
    else alert(`Could not start the download: ${e.message}`);
  } finally {
    el.removeAttribute("aria-busy");
  }
}

/** The Files table: every file a link of its own, and the picked mod's Windows runtime files under them. */
export function filesSection(game, total, pick = { variant: "" }) {
  const link = (name, resolve, cls) => {
    const a = h("a", { href: "#", class: cls, "data-name": name }, name);
    a.onclick = (event) => {
      event.preventDefault();
      fetchAs(resolve, name.split("/").pop(), a);
    };
    return a;
  };
  const gameRows = game.files.map((f) => h("tr", {},
    h("td", {}, link(f.name, () => api.fileUrl(game.platform, game.id, f.name), "file")),
    h("td", {}, bytes(f.size_bytes))));
  const table = h("table", { class: "files" });
  const summary = h("summary", {});
  let runtimes = {};
  const section = h("details", { class: "files" }, summary, table);
  section.refresh = () => {
    const variant = pick.variant;
    const rt = variant ? runtimes[variant] : undefined;
    const rtRows = rt ? [h("tr", { class: "runtime-head" }, h("th", { colspan: 2 }, `${rt.name} for Windows`)),
      ...rt.files.map(({ name, size }) => h("tr", { class: "runtime" },
        h("td", {}, link(name, () => api.runtimeFileUrl(game.platform, game.id, variant, name), "runtime-file")),
        h("td", {}, bytes(size))))] : [];
    summary.replaceChildren(`Files (${game.files.length} · ${bytes(total)})${rt ? ` + ${rt.name} for Windows` : ""}`);
    table.replaceChildren(h("tr", {}, h("th", {}, "Name"), h("th", {}, "Size")), ...gameRows, ...rtRows);
  };
  section.know = (said) => {
    runtimes = said || {};
    section.refresh();
  };
  section.refresh();
  return section;
}

// Past this, a browser download that cannot resume is a gamble on one connection lasting.
const SCRIPT_FROM = 4 * 1024 ** 3;

/** Whether to offer the script: a zip of several files never resumes, nor does one big file once its token is gone. */
export const wantsScript = (game, total) => game.files.length > 1 || total >= SCRIPT_FROM;

/** "Download with a script": the game file by file, each resumed and checked, by running it again after a cut-off.
 * With a mod picked that has a Windows runtime, the script fetches its files into the game's folder too. */
export function scriptRow(game, pick = { variant: "" }) {
  let runtimes = {};
  const runtime = () => (pick.variant ? runtimes[pick.variant] : undefined);
  const hint = h("p", { class: "dim script-hint" });
  const plainHint = () => {
    const rt = runtime();
    hint.replaceChildren("Saves a small script; run it and it fetches the game file by file, picking up where it stopped "
      + `if run again${rt ? `, with ${rt.files.map((x) => x.name).join(" and ")} for ${rt.name}` : ""}. `
      + "Its sign-in reads this game alone, for a week.");
  };
  const save = (shell, label) => {
    const button = h("button", { class: "script", "data-shell": shell }, label);
    button.onclick = async () => {
      button.disabled = true;
      const variant = runtime() ? pick.variant : "";
      try {
        const name = `gotg-download-${game.id}${variant ? `.${variant}` : ""}.${shell}`;
        const href = URL.createObjectURL(await api.downloadScript(game.platform, game.id, shell, variant));
        const a = h("a", { href, download: name });
        document.body.append(a);
        a.click();
        a.remove();
        setTimeout(() => URL.revokeObjectURL(href), 60_000);
        hint.replaceChildren("Saved. Now run it where the game should go: ",
          h("code", {}, shell === "sh" ? `sh ${name}` : `powershell -ExecutionPolicy Bypass -File ${name}`));
      } catch (e) {
        if (e.login) location.href = api.loginUrl();
        else alert(`Could not make the script: ${e.message}`);
      } finally {
        button.disabled = false;
      }
    };
    return button;
  };
  const lead = h("span", {});
  const row = h("div", { class: "row script-row", id: "download-script" },
    lead, save("sh", "Linux / macOS / Deck"), " ", save("ps1", "Windows"), hint);
  row.refresh = () => {
    const rt = runtime();
    lead.replaceChildren(`⬇ Download with a script${rt ? ` (+ ${rt.name} for Windows)` : ""}: `);
    plainHint();
  };
  /** What /ports said: each variant's Windows runtime. */
  row.know = (said) => {
    runtimes = said || {};
    row.refresh();
  };
  row.refresh();
  return row;
}

/** "Release: <region · revision>", the game's other regions and revisions; each is its own page, saves and installs. */
export function releaseRow(releases, game) {
  if (releases.length < 2) return null;
  const select = h("select", { id: "release", "aria-label": "Release" },
    releases.map((r) => h("option", { value: r.id, selected: r.id === game.id }, r.release ?? r.id)));
  select.onchange = () => { location.hash = `#/game/${encodeURIComponent(game.platform)}/${encodeURIComponent(select.value)}`; };
  return h("div", { class: "release" }, h("label", {}, "Release: ", select));
}

/** "Mods: <build>", one choice for the whole menu as in the picker; a drop-down's builds are a second select. */
/** "Don't ask again": the star on the build Mods: names, which the game's Steam entry then runs on every
 * machine instead of asking which (gotg-ui --choose). Unticked, it asks again. */
export function dontAsk(platform, id, pick, star, redraw) {
  const box = h("input", { type: "checkbox", id: "dont-ask", checked: star === pick.variant });
  box.onchange = async () => {
    const next = box.checked ? pick.variant : null;
    box.disabled = true;
    try {
      await api.setStar(platform, id, next);
      redraw(next);
    } catch {
      box.checked = !box.checked;
      box.disabled = false;
    }
  };
  return h("label", { class: "dont-ask", title: "A launch from Steam or a terminal plays this build without asking" },
    " ", box, " Don't ask again");
}

export function modsRow(rows, pick, chose) {
  const holding = (r) => r.value === pick.variant || r.members?.some((m) => m.variant === pick.variant);
  const select = h("select", { id: "mod", "aria-label": "Mods" },
    rows.map((r) => h("option", { value: r.value, selected: holding(r) }, r.label)));
  const which = h("span", { class: "members" });
  const show = () => {
    const row = rows.find((r) => r.value === select.value);
    if (!row?.members) return which.replaceChildren();
    const member = h("select", { id: "member", "aria-label": row.label },
      row.members.map((m) => h("option", { value: m.variant, selected: m.variant === pick.variant }, m.label)));
    member.onchange = () => { pick.variant = member.value; chose(); };
    which.replaceChildren(" ", member);
    return member.value;
  };
  select.onchange = () => {
    const row = rows.find((r) => r.value === select.value);
    pick.variant = row?.members ? show() : select.value;
    if (!row?.members) show();
    chose();
  };
  show();
  return h("span", {}, h("label", {}, "Mods: ", select), which);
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
const pushedBy = (build) => `${build.device || "unknown machine"} · ${new Date(build.written_at).toLocaleDateString()}`;

/** A Download for Windows per game exe a client has pushed (`gotg port push --windows`),
 * and otherwise how to push one. */
export function windowsSection(game, list) {
  if (!list.length) {
    return [h("p", { class: "dim", id: "no-windows" }, "No Windows build yet. On a machine with Nix: ",
      h("code", {}, `gotg port push --windows ${game.id}`))];
  }
  return [
    ...list.map((w) => h("p", { class: "windows-build", "data-output": w.output },
      h("a", { class: "button primary", href: api.windowsUrl(w.output), download: `gotg-${w.output}.exe` },
        `⬇ Download for Windows${w.variant ? ` (${w.variant})` : ""} · ${mib(w.build.size)}`),
      " ", h("small", { class: "dim" }, pushedBy(w.build)))),
    h("p", { class: "dim" }, "Run it from anywhere. It signs in once, downloads the game a single time, ",
      "keeps saves in sync and updates itself; the next time, ", h("code", {}, "gotg.exe play"),
      " starts it too."),
  ];
}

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
             h("br"), h("small", { class: "dim" }, pushedBy(p.build))]
          : [h("span", { class: "dim" }, "Not built yet. On a machine with Nix: "), h("code", {}, push(p.variant))])))),
  ];
}

/** Whether this device keeps the game (it does once played here), with Remove. */
async function keptRow(where, ctx, game, plan) {
  const { Offline } = api;
  const kept = await Offline.find(ctx.account, game.platform, game.id, plan.variant || "").catch(() => null);
  if (!kept || !(await Offline.romFor(kept))) {
    return where.replaceChildren(ctx.offline ? h("p", { class: "dim", id: "not-kept" }, "Not on this device.") : "");
  }
  const remove = h("button", { class: "row", id: "remove-kept" }, "Remove from this device");
  remove.onclick = async () => {
    remove.disabled = true;
    await Offline.remove(kept.key);
    keptRow(where, ctx, game, plan);
  };
  where.replaceChildren(h("p", { class: "kept-line", id: "kept" },
    `✓ On this device: plays offline · ${bytes(kept.rom.size + (kept.patch ? kept.patch.size : 0))}`), ctx.offline ? "" : remove);
}
