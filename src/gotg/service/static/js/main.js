import * as api from "./api.js";
import { h } from "./dom.js";
import { browse } from "./views/browse.js";
import { detail } from "./views/detail.js";
import { saves } from "./views/saves.js";
import { adminView } from "./views/admin.js";
import { hosts } from "./views/hosts.js";
import { device } from "./views/device.js";
import { appPrompt, install } from "./views/install.js";
import { padNav } from "./gamepad.js";
import { steam } from "./steamhid.js";

const view = document.getElementById("view");
const ctx = { who: null, admin: false };

// "#/game/n64/usa.foo?x=1" -> {segs:["game","n64","usa.foo"], q:URLSearchParams}
export function parse(hash) {
  const [path, query = ""] = hash.replace(/^#\/?/, "").split("?");
  return { segs: path.split("/").filter(Boolean).map(decodeURIComponent), q: new URLSearchParams(query) };
}

const routes = {
  "": browse, game: detail, saves, stream: hosts, admin: adminView, device, downloads: device, install,
};

// Signed out, the header's Install GOTG still works: neither the app nor the line needs an account.
function notSignedIn() {
  if (!notSignedIn.listening) {
    notSignedIn.listening = true;
    addEventListener("hashchange", notSignedIn);
  }
  if (parse(location.hash).segs[0] === "install") return void install(view, { ...ctx, segs: [] });
  view.replaceChildren(
    h("div", { class: "card" },
      h("h2", {}, "Sign in"),
      h("p", {}, "You need to sign in to see the library."),
      h("a", { href: api.loginUrl(), id: "login" }, "Sign in"),
      h("details", {}, h("summary", { class: "dim" }, "Use a token instead"),
        h("form", { onsubmit: (e) => { e.preventDefault(); api.setBearer(e.target.t.value.trim()); location.reload(); } },
          h("input", { name: "t", type: "password", placeholder: "bearer token" }), h("button", {}, "Use")))));
}

// A pad's B: shut the stream chooser, else back; the library is as far back as it goes.
function back() {
  const chooser = document.getElementById("chooser");
  if (chooser) {
    document.getElementById("stream")?.focus();
    chooser.remove();
  } else if (parse(location.hash).segs.length) {
    history.length > 1 ? history.back() : (location.hash = "#/");
  }
}

function tab(by) {
  const tabs = [...document.querySelectorAll("nav a")].filter((a) => !a.hidden);
  const at = tabs.findIndex((a) => a.classList.contains("active"));
  const next = tabs[Math.min(tabs.length - 1, Math.max(0, at + by))];
  if (next && next !== tabs[at]) location.hash = next.getAttribute("href");
}

// LT/RT turn the browse page, as its Previous and Next buttons do.
const turn = (by) => () => view.querySelectorAll(".pager button")[by < 0 ? 0 : 1]?.click();

const FIRST = "a[href], button:not([disabled]), input, select";
const pad = padNav({
  home: () => view.querySelector(".tile") ?? view.querySelector(FIRST),
  on: { b: back, lb: () => tab(-1), rb: () => tab(1), lt: turn(-1), rt: turn(1) },
  change: (on) => { document.getElementById("pad-chip").hidden = !on; },
});

// The installed Chrome app. Read here, not as a CSS media query, so a test can stand in for it.
const standalone = matchMedia("(display-mode: standalone)");
const asApp = () => document.body.classList.toggle("app", standalone.matches);
standalone.addEventListener("change", asApp);
asApp();

// WebHID needs one click per controller; after that it is a pad on every visit.
const steamButton = document.getElementById("steam-connect");
if (steam) {
  const fit = () => { steamButton.hidden = steam.granted(); };
  steam.onChange(fit);
  steam.ready.then(fit);
  steamButton.addEventListener("click", () => steam.connect().catch(() => {}).then(fit));
}

// The picker's top strip: the full title of the game under the cursor, a pointer's or a pad's.
const strip = document.getElementById("focus-title");
const name = (e) => {
  const at = e.target.closest?.(".tile");
  if (at) strip.textContent = at.dataset.title;
};
view.addEventListener("focusin", name);
view.addEventListener("mouseover", name);

async function render() {
  const { segs, q } = parse(location.hash);
  const name = segs[0] ?? "";
  document.querySelectorAll("nav a").forEach((a) => a.classList.toggle("active", a.dataset.nav === (name === "game" || name === "" ? "browse" : name)));
  document.getElementById("install-gotg").classList.toggle("active", name === "install");
  strip.textContent = "";
  view.replaceChildren(h("p", { class: "dim" }, "Loading…"));
  try {
    await (routes[name] ?? browse)(view, { ...ctx, segs: segs.slice(1), q });
    pad.settle();
  } catch (e) {
    if (e.login) return notSignedIn();
    if (e.offline) {
      view.replaceChildren(h("div", { class: "banner offline-only", id: "needs-network" },
        "This needs the network. The games on this device are under Games and This device."));
      return;
    }
    view.replaceChildren(h("div", { class: "banner" }, `Something went wrong: ${e.message}`));
  }
}

const accountOf = (who) => who.user || who.name;

// Offline: the last account that reached the service; the library is what this device keeps.
async function startOffline(reason) {
  const kept = await api.Offline.offlineAccount().catch(() => null);
  if (!kept) {
    view.replaceChildren(h("div", { class: "banner", id: "offline-none" },
      `You are offline (${reason}). Sign in once with a network; every game you play then stays on this device and opens here with none.`));
    return;
  }
  api.useOffline(kept);
  ctx.who = { name: kept.account };
  ctx.account = kept.account;
  ctx.offline = true;
  document.getElementById("who").textContent = kept.account;
  document.getElementById("offline-chip").hidden = false;
  document.body.classList.add("offline");
  // Back online: open again for real, which also pushes what was saved meanwhile.
  // Only once the service answers: "online" is the radio, not the route to it.
  // Not gated on navigator.onLine: it can say false with a working route (a host with only loopback).
  const back = async () => {
    const ok = await fetch(`${api.BASE}/healthz`, { cache: "no-store" }).then((r) => r.ok, () => false);
    if (ok) location.reload();
  };
  addEventListener("online", back);
  setInterval(back, 5000);
  addEventListener("hashchange", render);
  render();
}

// Saves written with no network: pushed now, with the store's usual parent rule.
async function syncSaves() {
  const conn = { at: (p) => api.BASE + p, token: sessionStorage.getItem("gotg.bearer") || "" };
  const pushing = api.Offline.syncAll(conn, ctx.account);
  // An update reload waits: one cut mid-push comes back as a conflict with itself.
  window.GotgUpdate?.during(pushing);
  const done = await pushing.catch(() => []);
  // The device tab drew its save states before the push finished: draw them again.
  if (done.length && ["device", "downloads"].includes(parse(location.hash).segs[0])) render();
  const conflicts = done.filter((d) => d.outcome === "conflict").length;
  if (conflicts) {
    document.getElementById("offline-chip").hidden = false;
    document.getElementById("offline-chip").textContent = `${conflicts} save conflict${conflicts === 1 ? "" : "s"}`;
  }
}

// Chrome's app install is kept for the header's Install GOTG page, which asks when pressed.
function offerInstall() {
  addEventListener("beforeinstallprompt", (e) => {
    e.preventDefault();
    appPrompt.event = e;
    appPrompt.onChange();
  });
  addEventListener("appinstalled", () => {
    appPrompt.event = null;
    appPrompt.onChange();
  });
}

async function start() {
  if ("serviceWorker" in navigator) {
    navigator.serviceWorker.register(`${api.BASE}/sw.js`, { updateViaCache: "none" }).catch(() => { /* still a website */ });
  }
  offerInstall();
  try {
    ctx.who = await api.me();
  } catch (e) {
    if (e.login) {
      api.Offline.forgetAccount();
      return notSignedIn();
    }
    if (api.unreachable(e)) return startOffline(navigator.onLine ? "the service did not answer" : "no network");
    view.replaceChildren(h("div", { class: "banner" }, `Cannot reach the service: ${e.message}`));
    return;
  }
  ctx.account = accountOf(ctx.who);
  await api.Offline.rememberAccount(ctx.account).catch(() => {});
  syncSaves();
  addEventListener("online", syncSaves);
  ctx.admin = await api.isAdmin(ctx.who);
  document.getElementById("who").textContent = ctx.who.user || ctx.who.name;
  document.querySelector('[data-nav="admin"]').hidden = !ctx.admin;
  addEventListener("hashchange", render);
  render();
}

start();
