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

function linuxSection(ctx, sh) {
  const made = h("div", { id: "install-made" });
  const parts = [
    h("h2", {}, "Linux and the Steam Deck"),
    h("p", {}, "One line installs Nix and GOTG, and puts GOTG in Steam. Paste it into a terminal (Konsole, in a Deck's Desktop Mode):"),
    commandBox("install-command", installLine(sh)),
    h("p", { class: "dim" }, "It asks for your password, and for a token from whoever runs this server."),
    h("ul", { id: "install-systems" }, ...SYSTEMS.map((s) => h("li", {}, s))),
  ];
  if (ctx.account && !ctx.offline) {
    const make = h("button", { class: "primary", id: "install-make", onclick: async () => {
      make.disabled = true;
      try {
        const r = await api.installLink();
        const claim = r.install_url.replace("/install#", "/claim/");
        made.replaceChildren(h("div", { class: "card" },
          h("p", {}, "Open this link on the machine you are installing on. It works once and for a day, and the machine signs in as ",
            h("strong", {}, `${r.user}-<machine>`), "."),
          h("p", {}, h("code", { id: "install-url" }, r.install_url)),
          h("div", { class: "bar" },
            h("a", { class: "button primary", id: "install-here", href: r.install_url }, "Install on this device"),
            copyButton(() => r.install_url)),
          h("p", { class: "dim" }, "Or this line, signed in already (name the machine at the end):"),
          commandBox("install-claim-command", installLine(sh, claim, "deck"))));
      } catch (err) {
        made.replaceChildren(h("div", { class: "banner" }, err.message));
      } finally {
        make.disabled = false;
      }
    } }, "Make an install link");
    parts.push(h("p", {}, "Or sign the machine in as you, with no token to type:"), make, made);
  }
  return h("section", { class: "card", id: "install-linux" }, ...parts);
}

export async function install(root, ctx) {
  const sh = await installSh();
  const kind = deviceKind(navigator.userAgent, navigator.maxTouchPoints || 0);
  const built = { app: appSection, linux: () => linuxSection(ctx, sh) };
  root.replaceChildren(h("h1", {}, "Install GOTG"), ...sections(kind).map((s) => built[s]()));
}
