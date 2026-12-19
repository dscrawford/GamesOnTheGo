import * as api from "./api.js";
import { h } from "./dom.js";
import { browse } from "./views/browse.js";
import { detail } from "./views/detail.js";
import { saves } from "./views/saves.js";
import { adminView } from "./views/admin.js";
import { hosts } from "./views/hosts.js";
import { padNav } from "./gamepad.js";

const view = document.getElementById("view");
const ctx = { who: null, admin: false };

// "#/game/n64/usa.foo?x=1" -> {segs:["game","n64","usa.foo"], q:URLSearchParams}
export function parse(hash) {
  const [path, query = ""] = hash.replace(/^#\/?/, "").split("?");
  return { segs: path.split("/").filter(Boolean).map(decodeURIComponent), q: new URLSearchParams(query) };
}

const routes = {
  "": browse, game: detail, saves, stream: hosts, admin: adminView,
};

function notSignedIn() {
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
  strip.textContent = "";
  view.replaceChildren(h("p", { class: "dim" }, "Loading…"));
  try {
    await (routes[name] ?? browse)(view, { ...ctx, segs: segs.slice(1), q });
    pad.settle();
  } catch (e) {
    if (e.login) return notSignedIn();
    view.replaceChildren(h("div", { class: "banner" }, `Something went wrong: ${e.message}`));
  }
}

async function start() {
  try {
    ctx.who = await api.me();
    ctx.admin = await api.isAdmin(ctx.who);
    document.getElementById("who").textContent = ctx.who.user || ctx.who.name;
    document.querySelector('[data-nav="admin"]').hidden = !ctx.admin;
  } catch (e) {
    if (e.login) return notSignedIn();
    view.replaceChildren(h("div", { class: "banner" }, `Cannot reach the service: ${e.message}`));
    return;
  }
  addEventListener("hashchange", render);
  render();
}

start();
