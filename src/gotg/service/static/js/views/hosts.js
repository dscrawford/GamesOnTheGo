import * as api from "../api.js";
import { h } from "../dom.js";
import { ago, hostAddress, hostGroups, moonlightUrl } from "../model.js";

export async function hosts(root) {
  const data = await api.streamHosts();
  root.replaceChildren(h("h1", {}, "Stream"));
  if (data === false) {
    root.append(h("div", { class: "banner" }, "Streaming is not open to your account yet."));
    return;
  }
  if (!data) {
    root.append(h("div", { class: "banner" }, "This service keeps no stream hosts."));
    return;
  }
  const { mine, shared } = hostGroups(data.hosts);
  root.append(
    h("p", { class: "dim" }, "Moonlight asks for a PIN the first time it connects to a host; enter it on that host."),
    h("h2", {}, "Your hosts"),
    mine.length ? table("mine", mine)
      : h("p", { class: "dim", id: "no-mine" }, "None of your machines is streaming. On one, run ", h("code", {}, "gotg stream host"), "."),
    h("h2", {}, "Shared hosts"),
    shared.length ? table("shared", shared) : h("p", { class: "dim", id: "no-shared" }, "No cluster host is up."));
}

function table(id, list) {
  return h("table", { id, class: "hosts" }, h("tr", {}, ["Host", "Backend", "GPU", "Sessions", "Seen", ""].map((t) => h("th", {}, t))),
    list.map((x) => h("tr", { "data-host": x.name },
      h("td", {}, h("strong", {}, x.name), h("br"), h("code", {}, hostAddress(x))),
      h("td", {}, x.backend), h("td", {}, x.gpu || "—"), h("td", {}, x.capacity), h("td", {}, ago(x.last_seen)),
      h("td", {},
        h("a", { class: "button primary moonlight", href: moonlightUrl(x) }, "Open in Moonlight"), " ",
        h("a", { class: "button browser", href: api.streamPlayUrl(x.name) }, "Play in browser")))));
}
