import * as api from "../api.js";
import { bytes, h } from "../dom.js";
import { regionOf } from "../model.js";
import { builds, choices, PLAIN } from "../stream.js";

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
  const play = h("div", { class: "play" });
  api.playPlan(platform, id).then((plan) => {
    if (plan && plan.mode === "browser") {
      play.replaceChildren(
        h("a", { class: "button primary", href: api.playUrl(platform, id), id: "play" }, "▶ Play in browser"),
        ...(plan.experimental ? [h("span", { class: "dim" }, " experimental: may stutter on slower devices")] : []));
    } else if (plan && plan.nix) {
      play.replaceChildren(
        h("p", { class: "dim", id: "no-play" }, plan.reason || "Not playable in a browser."),
        h("p", {}, "With the Nix launcher: ", h("code", {}, plan.nix)));
    }
  }).catch(() => { /* the page still works without a play button */ });
  // Stream: shown to anyone the service lets stream; the machines are asked when it is chosen.
  // The button is a row of the menu; the machines open under the menu, not inside it.
  const stream = h("div");
  const machinesAt = h("div", { class: "stream" });
  api.streamHosts().then((data) => {
    if (data) stream.replaceChildren(streamButton(game, machinesAt));
  }).catch(() => { /* the page still works without it */ });
  // The flake's native ports and variants of this game, filled in when the service answers.
  const ports = h("div", { class: "ports" });
  api.ports(platform, id).then((list) => {
    if (list && list.length) ports.replaceChildren(...portsSection(game, list));
  }).catch(() => { /* the page still works without it */ });
  root.replaceChildren(
    h("p", {}, h("a", { href: "#/" }, "← All games")),
    h("div", { class: "detail" }, art, h("div", { class: "info" },
      h("h1", {}, game.title),
      h("p", { class: "dim" }, `${game.platform} · ${regionOf(game)} · ${game.handler}`),
      // The picker's per-game menu: one row per thing to do with this game.
      h("div", { class: "menu" },
        play,
        stream,
        h("a", { class: "row", href: `#/saves/${encodeURIComponent(platform)}/${encodeURIComponent(id)}` }, "Saves for this game")),
      machinesAt,
      h("p", {}, h("code", {}, `gotg play ${game.id}`)),
      ports,
      h("h2", {}, `Files (${bytes(total)})`),
      h("table", { class: "files" }, h("tr", {}, h("th", {}, "Name"), h("th", {}, "Size"), h("th", {}, "")),
        game.files.map((f) => h("tr", {}, h("td", {}, f.name), h("td", {}, bytes(f.size_bytes)),
          h("td", {}, downloadButton(game, f))))))));
}

/** A link to one file, resolved on click: the byte host's port moves when its
 * tunnel reconnects, and the token is minted only when someone wants it. */
export function downloadButton(game, file) {
  const button = h("button", { class: "download" }, "⬇ Download");
  button.onclick = async () => {
    button.disabled = true;
    try {
      const a = h("a", { href: await api.fileUrl(game.platform, game.id, file.name), download: file.name.split("/").pop() });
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

function streamButton(game, where) {
  const button = h("button", { class: "primary", id: "stream" }, "⇶ Stream");
  button.onclick = () => {
    button.disabled = true;
    chooser(game, where).finally(() => { button.disabled = false; });
  };
  return button;
}

/** The person's machines that could stream this game, each with what it can do today.
 * Shown even when only one can: choosing the machine is the person's step.
 * A game with mods gets the picker's "Mods:" choice above them; each machine then says whether that build is there. */
async function chooser(game, where) {
  const key = `${game.platform}/${game.id}`;
  where.querySelector(".chooser")?.remove();
  const list = h("ul", { class: "machines" }, h("li", { class: "dim" }, "Asking your machines…"));
  const mods = h("div", { class: "mods" });
  const close = h("button", { class: "close", "aria-label": "Close" }, "✕");
  const panel = h("div", { class: "card chooser", id: "chooser" },
    h("div", { class: "head" }, h("strong", {}, `Stream ${game.title} from…`), close), mods, list);
  close.onclick = () => panel.remove();
  where.append(panel);
  let hosts;
  let machines;
  let ports;
  try {
    [hosts, machines, ports] = await Promise.all([
      api.streamHostsFor(key), api.machines(), api.ports(game.platform, game.id).catch(() => null)]);
  } catch (e) {
    if (e.login) location.href = api.loginUrl();
    list.replaceChildren(h("li", { class: "bad" }, `Could not ask the service: ${e.message}`));
    return;
  }
  const reaches = new Map();
  let variant = "";
  const draw = () => {
    const rows = choices(hosts, reaches, machines, key, { variant });
    list.replaceChildren(...(rows.length ? rows.map((row) => machineRow(row, key, variant)) : [h("li", { class: "dim", id: "no-machines" },
      "None of your machines is streaming. On one, run ", h("code", {}, "gotg stream host"), ".")]));
  };
  const offered = builds(ports);
  if (offered.length > 1) {
    const select = h("select", { id: "mod", "aria-label": "Mods" },
      offered.map((v) => h("option", { value: v }, v || PLAIN)));
    select.onchange = () => { variant = select.value; draw(); };
    mods.replaceChildren(h("label", {}, "Mods: ", select));
  }
  draw();
  await Promise.all(hosts.filter((x) => !x.shared).map((x) => api.streamReach(x.name)
    .catch((e) => e)
    .then((said) => { reaches.set(x.name, said); draw(); })));
}

function machineRow(row, key, variant) {
  const chip = h("span", { class: `chip ${row.state}` }, row.label);
  const name = row.can
    ? h("a", { class: "button primary machine", href: api.streamGameUrl(row.name, key, row.builds, variant) }, row.name)
    : h("button", { class: "machine", disabled: true, title: row.reason }, row.name);
  return h("li", { "data-host": row.name, "data-state": row.state, class: row.can ? "" : "off" },
    name, " ", chip,
    row.reason ? h("div", { class: "dim reason" }, row.reason) : null,
    row.picker ? h("div", { class: "reason" }, h("a", { href: api.streamPlayUrl(row.name) }, `Stream ${row.name}'s GOTG picker instead`)) : null);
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
