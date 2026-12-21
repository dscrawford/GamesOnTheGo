import * as api from "../api.js";
import { h } from "../dom.js";
import * as model from "../model.js";

// The picker's tile: the cover alone, or the title and platform when there is none.
export function tile(g, kept = new Set()) {
  const offline = kept.has(`${g.platform}/${g.id}`);
  const link = h("a", { class: `tile${offline ? " kept" : ""}`, href: `#/game/${encodeURIComponent(g.platform)}/${encodeURIComponent(g.id)}`,
    "aria-label": g.title, "data-title": g.title },
    h("div", { class: "t" }, g.title, h("small", {}, `${g.platform} · ${model.regionOf(g)}`)),
    offline ? h("span", { class: "kept-badge", title: "Downloaded: plays offline" }, "✓ Offline") : null);
  whenSeen(link, () => api.art(g.platform, g.id).then((url) => {
    if (!url) return;
    link.prepend(h("img", { src: url, alt: "", loading: "lazy" }));
    link.classList.add("has-art");
  }));
  return link;
}

// Covers are fetched by script, so loading="lazy" never held them back: every keystroke
// in the search asked for a page of them, and on a phone's data the backlog starved the
// game page's own requests (its Play and Stream never came). Only a tile on screen asks.
const seen = typeof IntersectionObserver === "function" ? new IntersectionObserver((entries) => {
  for (const e of entries) {
    if (!e.isIntersecting) continue;
    seen.unobserve(e.target);
    e.target.onSeen?.();
  }
}, { rootMargin: "200px" }) : null;

function whenSeen(el, then) {
  if (!seen) return then();
  el.onSeen = then;
  seen.observe(el);
}

export async function browse(root, ctx) {
  const [{ games }, played, keptRows] = await Promise.all([api.catalog(), api.played(),
    ctx.account ? api.Offline.list(ctx.account).catch(() => []) : []]);
  const kept = new Set(keptRows.map((r) => `${r.platform}/${r.id}`));
  const sort = ctx.q.get("sort");
  const state = { platform: ctx.q.get("platform") ?? "", region: ctx.q.get("region") ?? "", search: ctx.q.get("q") ?? "",
    sort: sort in model.SORTS ? sort : "recent" };
  let pageNo = Number(ctx.q.get("p") ?? 0);

  const select = (name, label, values) => h("select", { name, "aria-label": label,
    onchange: (e) => { state[name] = e.target.value; pageNo = 0; draw(); } },
    h("option", { value: "" }, `All ${label}s`),
    values.map((v) => h("option", { value: v, selected: state[name] === v }, v)));
  const order = h("select", { name: "sort", "aria-label": "sort",
    onchange: (e) => { state.sort = e.target.value; pageNo = 0; draw(); } },
    Object.entries(model.SORTS).map(([v, label]) => h("option", { value: v, selected: state.sort === v }, label)));
  const search = h("input", { type: "search", placeholder: "Search titles", value: state.search, "aria-label": "search",
    oninput: (e) => { state.search = e.target.value; pageNo = 0; draw(); } });
  const results = h("div");
  root.replaceChildren(
    ctx.offline ? await offlineBanner(games.length) : "",
    h("div", { class: "bar" }, h("h1", {}, ctx.offline ? "Downloaded games" : "Games"), select("platform", "platform", model.platforms(games)),
      select("region", "region", model.regions(games)), order, search),
    results);

  function draw() {
    const found = model.sorted(model.filter(games, state), state.sort, played);
    const last = model.pageCount(found) - 1;
    pageNo = Math.min(pageNo, last);
    const go = (n) => () => { pageNo = n; draw(); };
    results.replaceChildren(
      h("div", { class: "grid" }, model.page(found, pageNo).map((g) => tile(g, kept))),
      // The picker's corner line; native replaceChildren would print a bare `false`, h() skips it.
      h("div", { class: "status" },
        ...(found.length > model.PER_PAGE ? [h("div", { class: "pager" },
          h("button", { disabled: pageNo === 0, onclick: go(pageNo - 1), "aria-label": "Previous" }, "‹"),
          `Page ${pageNo + 1} of ${last + 1}`,
          h("button", { disabled: pageNo >= last, onclick: go(pageNo + 1), "aria-label": "Next" }, "›")), "·"] : []),
        h("p", { id: "count" }, `${found.length} game${found.length === 1 ? "" : "s"}`)));
  }
  draw();
}

/** Offline: what this is, and until when it plays without the service. */
export async function offlineBanner(count) {
  const kept = api.offlineAccount();
  const until = new Date(kept.until).toLocaleDateString();
  if (kept.expired) {
    return h("div", { class: "banner bad", id: "offline-expired" },
      `Offline, and ${kept.account} last reached the service ${Math.floor((Date.now() - kept.checkedAt) / 86400000)} days ago. ` +
      "Connect once to keep playing your downloads offline; they are still on this device.");
  }
  return h("div", { class: "banner offline-banner", id: "offline-banner" },
    count ? `Offline: the ${count} game${count === 1 ? "" : "s"} downloaded to this device for ${kept.account}. Plays offline until ${until}; saves sync when the network is back.`
      : "Offline, and nothing is downloaded to this device yet. With a network, open a game and choose “Download for offline”.");
}
