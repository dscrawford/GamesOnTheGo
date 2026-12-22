import * as api from "../api.js";
import { bytes, h } from "../dom.js";

// "This device": the games kept here (every game played in this browser), the
// saves kept here, what they take of the browser's room, and clearing them.
export async function device(root, ctx) {
  const { Offline } = api;
  if (!ctx.account) {
    root.replaceChildren(h("h1", {}, "This device"), h("p", { class: "dim" }, "Sign in to see what this device keeps."));
    return;
  }
  const [rows, saves, store] = await Promise.all([Offline.list(ctx.account), Offline.saves(ctx.account), Offline.storage()]);
  const at = (p) => api.BASE + p;
  const cores = [...new Set(rows.map((r) => r.core))];
  const coreBytes = (await Promise.all(cores.map((c) => Offline.coreSize(at, c)))).reduce((a, b) => a + b, 0);
  const sizeOf = (r) => r.rom.size + (r.patch ? r.patch.size : 0);
  const gameBytes = rows.reduce((n, r) => n + sizeOf(r), 0);
  const unsynced = saves.filter((s) => s.dirty || s.conflict);
  const titleOf = (attr) => {
    const r = rows.find((g) => g.plan.save_attr === attr);
    return r ? r.title + (r.variant ? ` (${r.variant})` : "") : attr;
  };

  const again = () => device(root, ctx);
  const button = (id, label, enabled, run) => {
    const b = h("button", { id, disabled: !enabled }, label);
    b.onclick = async () => {
      b.disabled = true;
      if ((await run()) !== false) again();
      else b.disabled = false;
    };
    return b;
  };
  const removeGame = (r) => button(null, "Remove", true, () => Offline.remove(r.key));
  const removeSave = (s) => button(null, "Remove", true, () => {
    if ((s.dirty || s.conflict) && !confirm(`The save for ${titleOf(s.attr)} is not on the server yet. Removing it loses it. Remove it?`)) return false;
    return Offline.removeSave(ctx.account, s.attr);
  });
  const clearGames = button("clear-games", "Clear games", rows.length > 0, () => {
    if (!confirm(`Remove all ${rows.length} games from this device? They download again the next time you play them.`)) return false;
    return Offline.removeAll(ctx.account);
  });
  const clearSaves = button("clear-saves", "Clear saves", saves.length > 0, () => {
    const lose = unsynced.length
      ? confirm(`${unsynced.length} save${unsynced.length === 1 ? " is" : "s are"} not on the server yet. OK removes ${unsynced.length === 1 ? "it" : "them"} too and ${unsynced.length === 1 ? "it is" : "they are"} lost; Cancel keeps ${unsynced.length === 1 ? "it" : "them"} and clears the rest.`)
      : confirm("Remove every save from this device? The server keeps its copies.");
    if (!lose && !unsynced.length) return false;
    return Offline.clearSaves(ctx.account, { unsynced: lose });
  });
  const keepAsk = button("persist", "Ask the browser to keep them", true, () => navigator.storage.persist().catch(() => false));

  const status = (s) => {
    if (s.conflict) return h("span", { class: "bad" }, "conflict with the server's save: open the game to choose");
    if (s.dirty) return h("span", { class: "attention", "data-save": "unsynced" }, "saved on this device, not synced yet");
    return h("span", { class: "dim", "data-save": "synced" }, "synced");
  };
  const gameLink = (r) => h("a", { href: `#/game/${encodeURIComponent(r.platform)}/${encodeURIComponent(r.id)}` }, r.title + (r.variant ? ` (${r.variant})` : ""));

  root.replaceChildren(
    h("h1", {}, "This device"),
    h("p", { class: "dim", id: "device-summary" },
      "Every game you play in this browser stays here, and plays again with no network, until you clear it here or clear the site's data. ",
      `${rows.length} game${rows.length === 1 ? "" : "s"} for ${ctx.account}: ${bytes(gameBytes)}, plus ${bytes(coreBytes)} of emulator. `,
      `The browser lets this site use ${store.quota ? bytes(store.quota) : "an unknown amount"} (${bytes(store.usage)} used). `,
      store.persisted ? "Kept until you clear it." : "The browser may clear it if the device runs short of space. ",
      store.persisted ? "" : keepAsk),
    h("div", { class: "bar" }, h("h2", {}, "Games"), clearGames),
    rows.length ? h("table", { class: "downloads", id: "kept-games" },
      h("tr", {}, ["Game", "System", "Size", ""].map((t) => h("th", {}, t))),
      rows.map((r) => h("tr", { "data-game": `${r.platform}/${r.id}` },
        h("td", {}, gameLink(r)), h("td", {}, r.platform), h("td", {}, bytes(sizeOf(r))), h("td", {}, removeGame(r)))))
      : h("p", { class: "dim", id: "nothing-kept" }, "No games yet. Play one and it stays here."),
    h("div", { class: "bar" }, h("h2", {}, "Saves"), clearSaves),
    saves.length ? h("table", { class: "downloads", id: "kept-saves" },
      h("tr", {}, ["Game", "State", ""].map((t) => h("th", {}, t))),
      saves.map((s) => h("tr", { "data-save-attr": s.attr },
        h("td", {}, titleOf(s.attr)), h("td", {}, status(s)), h("td", {}, removeSave(s)))))
      : h("p", { class: "dim", id: "no-saves" }, "No saves on this device."));
}
