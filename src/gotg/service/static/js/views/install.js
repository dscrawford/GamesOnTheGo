import * as api from "../api.js";
import { h } from "../dom.js";
import { GITHUB_INSTALL_SH, SYSTEMS, appWay, deviceKind, installLine, sections } from "../installopts.js";

// "Install GOTG", from the header: the web app on this phone or browser, or the
// launcher on a Linux machine. The installer is one line on every Linux it supports.

// Chrome offers the app install once per page load; main.js keeps the event here.
export const appPrompt = { event: null, onChange: () => {} };

function copyButton(text) {
  const button = h("button", { onclick: async () => {
    await navigator.clipboard?.writeText(text()).catch(() => {});
    button.textContent = "Copied";
    setTimeout(() => { button.textContent = "Copy"; }, 1200);
  } }, "Copy");
  return button;
}

function commandBox(id, line) {
  const box = h("input", { id, readonly: "", value: line, class: "command", onfocus: (e) => e.target.select() });
  return h("div", { class: "copy" }, box, copyButton(() => box.value));
}

// The server's own install.sh when it serves one, else GitHub's, as the invite page does.
async function installSh() {
  const own = `${location.origin}${api.BASE}/install.sh`;
  const ok = await fetch(own, { cache: "no-store" }).then((r) => r.ok, () => false);
  return ok ? own : GITHUB_INSTALL_SH;
}

function appSection() {
  const body = h("div", {});
  const draw = () => {
    const way = appWay({
      standalone: matchMedia("(display-mode: standalone)").matches,
      canPrompt: Boolean(appPrompt.event),
      ua: navigator.userAgent,
    });
    if (way === "installed") {
      body.replaceChildren(h("p", {}, "This is the installed app."));
    } else if (way === "prompt") {
      body.replaceChildren(
        h("p", {}, "Play in the browser with a controller, and open GOTG from the home screen, offline too."),
        h("button", { class: "primary", id: "install-app", onclick: async () => {
          const e = appPrompt.event;
          appPrompt.event = null;
          e.prompt();
          await e.userChoice.catch(() => {});
          draw();
        } }, "Install the app"));
    } else if (way === "ios") {
      body.replaceChildren(h("p", {}, "In Safari, tap Share, then ", h("strong", {}, "Add to Home Screen"), "."));
    } else {
      body.replaceChildren(h("p", {}, "Open this page in Chrome or Edge, then choose ",
        h("strong", {}, "Install GamesOnTheGo"), " (or ", h("strong", {}, "Add to Home screen"), ") from its menu."));
    }
  };
  appPrompt.onChange = draw;
  draw();
  return h("section", { class: "card", id: "install-app-section" }, h("h2", {}, "The web app (phone, tablet, Chrome)"), body);
}

const MACHINE = /^[a-z0-9][a-z0-9_-]{0,30}$/;

// Signed in, the line signs the machine in as you. The invite is minted on the first
// Copy, not on load: each one stays open a day, and a person may have only a few.
function signedInLine(sh) {
  let invite = null;
  const name = h("input", { id: "install-machine", value: "deck", maxlength: "31", autocomplete: "off",
    spellcheck: "false", autocapitalize: "none", oninput: () => draw() });
  // Wrapped, so the sign-in at the end of the line is in sight.
  const box = h("textarea", { id: "install-command", readonly: "", rows: "3", class: "command",
    onfocus: (e) => e.target.select() });
  const who = h("strong", {});
  const note = h("p", { class: "dim", id: "install-note" },
    "Copy makes a one-time sign-in for this machine, so there is no token to type.");
  const machine = () => name.value.trim().toLowerCase();
  const copy = h("button", { class: "primary", id: "install-copy", onclick: async () => {
    copy.disabled = true;
    try {
      if (!invite) {
        const r = await api.installLink();
        invite = { ...r, claim: r.install_url.replace("/install#", "/claim/") };
        note.replaceChildren("It works once and for a day, and the machine signs in as ",
          who, ". Or open ",
          h("a", { id: "install-here", href: r.install_url }, "the install page"), " on that machine.");
      }
      draw();
      await navigator.clipboard?.writeText(box.value).catch(() => {});
      copy.textContent = "Copied";
      setTimeout(() => { copy.textContent = "Copy"; }, 1200);
    } catch (err) {
      note.replaceChildren(h("span", { class: "banner" }, err.message));
    } finally {
      copy.disabled = !MACHINE.test(machine());
    }
  } }, "Copy");
  const draw = () => {
    const ok = MACHINE.test(machine());
    name.setCustomValidity(ok ? "" : "lowercase letters, digits, - and _");
    copy.disabled = !ok;
    who.textContent = `${invite?.user}-${machine()}`;
    box.value = installLine(sh, invite ? invite.claim : `${location.origin}${api.BASE}/claim/…`, machine());
  };
  draw();
  return [h("label", {}, "Name this machine ", name), h("div", { class: "copy" }, box, copy), note];
}

function linuxSection(ctx, sh) {
  const signedIn = ctx.account && !ctx.offline;
  return h("section", { class: "card", id: "install-linux" },
    h("h2", {}, "Linux and the Steam Deck"),
    h("p", {}, "One line installs Nix and GOTG, puts GOTG in Steam, and signs the machine in. "
      + "Paste it into a terminal (Konsole, in a Deck's Desktop Mode):"),
    ...(signedIn ? signedInLine(sh) : [
      commandBox("install-command", installLine(sh)),
      h("p", { class: "dim" }, "It asks for your password, and for a token from whoever runs this server. ",
        h("a", { id: "install-signin", href: api.loginUrl() }, "Sign in"), " for a line that signs the machine in as you."),
    ]),
    h("ul", { id: "install-systems" }, ...SYSTEMS.map((s) => h("li", {}, s))));
}

export async function install(root, ctx) {
  const sh = await installSh();
  const kind = deviceKind(navigator.userAgent, navigator.maxTouchPoints || 0);
  const built = { app: appSection, linux: () => linuxSection(ctx, sh) };
  root.replaceChildren(h("h1", {}, "Install GOTG"), ...sections(kind).map((s) => built[s]()));
}
