import * as api from "../api.js";
import { h } from "../dom.js";

// "Install GOTG": a single-use link that installs the launcher on one of the
// signed-in person's own devices (a Steam Deck, a Linux PC), signed in as them.
export async function install(root, ctx) {
  root.replaceChildren(h("h1", {}, "Install GOTG"));
  if (!ctx.account || ctx.offline) {
    root.append(h("p", { class: "dim" }, "Sign in to install GOTG on a device."));
    return;
  }
  const made = h("div", { id: "install-made" });
  const make = h("button", { class: "primary", id: "install-make", onclick: async () => {
    make.disabled = true;
    try {
      const r = await api.installLink();
      const link = h("code", { id: "install-url" }, r.install_url);
      const copy = h("button", { onclick: async () => {
        await navigator.clipboard?.writeText(r.install_url).catch(() => {});
        copy.textContent = "Copied";
      } }, "Copy link");
      made.replaceChildren(h("div", { class: "card" },
        h("p", {}, "Open this link on the device you are installing on. It works once and for a day, and the device signs in as ",
          h("strong", {}, `${r.user}-<machine>`), "."),
        h("p", {}, link),
        h("div", { class: "bar" }, h("a", { class: "button primary", id: "install-here", href: r.install_url }, "Install on this device"), copy)));
    } catch (err) {
      made.replaceChildren(h("div", { class: "banner" }, err.message));
    } finally {
      make.disabled = false;
    }
  } }, "Make an install link");
  root.append(
    h("p", {}, "Play your library from a Steam Deck or a Linux PC with the GOTG launcher."),
    h("ol", {},
      h("li", {}, "On the Deck, switch to Desktop Mode and open this page in a browser, or make the link here and send it there."),
      h("li", {}, "Open the link, name the machine (", h("code", {}, "deck"), "), and press Download installer."),
      h("li", {}, "In Downloads, double-click Install GOTG. Then restart Steam: Games On The Go is in your library.")),
    make, made);
}
