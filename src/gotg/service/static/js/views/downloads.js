import * as api from "../api.js";
import { bytes, h } from "../dom.js";

// "Offline": every game kept on this device for this account, what it takes,
// the saves not on the server yet, and the browser's own limit.
export async function downloads(root, ctx) {
  const { Offline } = api;
  if (!ctx.account) {
    root.replaceChildren(h("h1", {}, "Offline"), h("p", { class: "dim" }, "Sign in to see what this device keeps."));
    return;
  }
  const [rows, saves, store, kept] = await Promise.all([
    Offline.list(ctx.account), Offline.saves(ctx.account), Offline.storage(), Offline.offlineAccount(),
  ]);
  const at = (p) => api.BASE + p;
  const cores = [...new Set(rows.map((r) => r.core))];
  const coreBytes = (await Promise.all(cores.map((c) => Offline.coreSize(at, c)))).reduce((a, b) => a + b, 0);
  const gameBytes = rows.reduce((n, r) => n + r.rom.size + (r.patch ? r.patch.size : 0), 0);
  const saveOf = (r) => saves.find((s) => s.attr === r.plan.save_attr);

  const again = () => downloads(root, ctx);
  const remove = (r) => async (e) => {
    e.target.disabled = true;
    const pending = saveOf(r);
    if (pending && pending.dirty && !confirm(`${r.title} has a save not on the server yet. It stays on this device; remove the game anyway?`)) {
      e.target.disabled = false;
      return;
    }
    await Offline.remove(r.key);
    again();
  };
  const removeAll = h("button", { id: "remove-all", disabled: !rows.length }, "Remove all");
  removeAll.onclick = async () => {
    if (!confirm(`Remove all ${rows.length} downloaded games from this device? Saves not synced yet stay.`)) return;
    removeAll.disabled = true;
    await Offline.removeAll(ctx.account);
    again();
  };
  const keepAsk = h("button", { id: "persist" }, "Ask the browser to keep them");
  keepAsk.onclick = async () => {
    await navigator.storage.persist().catch(() => false);
    again();
  };

  const status = (s) => {
    if (!s) return h("span", { class: "dim" }, "no save yet");
    if (s.conflict) return h("span", { class: "bad" }, "conflict with the server's save: open the game to choose");
    if (s.dirty) return h("span", { class: "attention", "data-save": "unsynced" }, "saved on this device, not synced yet");
    return h("span", { class: "dim", "data-save": "synced" }, "synced");
  };

  root.replaceChildren(
    h("h1", {}, "Offline"),
    h("p", { class: "dim", id: "offline-summary" },
      `${rows.length} game${rows.length === 1 ? "" : "s"} for ${ctx.account}: ${bytes(gameBytes)}, plus ${bytes(coreBytes)} of emulator. `,
      `The browser lets this site use ${store.quota ? bytes(store.quota) : "an unknown amount"} (${bytes(store.usage)} used). `,
      store.persisted ? "Kept until you remove them." : "The browser may clear them if the device runs short of space. ",
      store.persisted ? "" : keepAsk),
    kept && !kept.expired ? h("p", { class: "dim", id: "offline-until" },
      `Plays offline until ${new Date(kept.until).toLocaleDateString()}: ${Offline.OFFLINE_DAYS} days after this account last reached the service.`) : "",
    rows.length ? h("table", { class: "downloads", id: "downloads" },
      h("tr", {}, ["Game", "System", "On device", "Save", ""].map((t) => h("th", {}, t))),
      rows.map((r) => h("tr", { "data-game": `${r.platform}/${r.id}` },
        h("td", {}, h("a", { href: `#/game/${encodeURIComponent(r.platform)}/${encodeURIComponent(r.id)}` }, r.title + (r.variant ? ` (${r.variant})` : ""))),
        h("td", {}, r.platform),
        h("td", {}, bytes(r.rom.size + (r.patch ? r.patch.size : 0))),
        h("td", {}, status(saveOf(r))),
        h("td", {}, h("button", { class: "remove", onclick: remove(r) }, "Remove")))))
      : h("p", { class: "dim", id: "nothing-kept" }, "Nothing is downloaded. Open a game and choose “Download for offline”."),
    removeAll);
}
