import * as api from "../api.js";
import { h, when } from "../dom.js";
import { users } from "../model.js";

export async function adminView(root, ctx) {
  if (!ctx.admin) { root.replaceChildren(h("div", { class: "banner" }, "Administration needs an admin.")); return; }
  const [tokens, invites, info, signIns] = await Promise.all([api.admin.tokens(), api.admin.invites(),
    api.admin.info().catch(() => ({})), api.admin.signIns().catch(() => null)]);
  const minted = h("div");
  const refresh = () => adminView(root, ctx);

  const form = h("form", { class: "bar", onsubmit: async (e) => {
    e.preventDefault();
    const f = e.target;
    try {
      const r = await api.admin.mint(f.name.value.trim(), f.user.value.trim(), Number(f.days.value));
      const base = info.public_url || location.origin;
      minted.replaceChildren(h("div", { class: "card" }, h("p", {}, `Invite for ${r.name || `${r.user}-<machine>`} (shown once):`),
        h("code", { id: "code" }, r.code),
        h("p", {}, "Install link (downloads an installer that claims it): ", h("code", { id: "install-link" }, `${base}/install#${r.code}`)),
        h("p", { class: "dim" }, "Claim link: ", h("code", {}, `${base}/claim/${r.code}`))));
    } catch (err) { minted.replaceChildren(h("div", { class: "banner" }, err.message)); }
  } },
  h("input", { name: "user", placeholder: "user" }), h("input", { name: "name", placeholder: "name (empty: they pick the machine)" }),
  h("input", { name: "days", type: "number", value: 7, min: 1, max: 3650, "aria-label": "days valid" }),
  h("button", { class: "primary" }, "Mint invite"));

  root.replaceChildren(h("h1", {}, "Admin"),
    signInSection(signIns, refresh),
    h("h2", {}, "Users"),
    h("table", { id: "users" }, h("tr", {}, ["User", "Live tokens", "Tokens", "Open invites"].map((t) => h("th", {}, t))),
      users(tokens, invites).map((u) => h("tr", {}, h("td", {}, u.user), h("td", {}, u.live), h("td", {}, u.tokens), h("td", {}, u.invites)))),
    h("h2", {}, "Invites"), form, minted,
    h("table", { id: "invites" }, h("tr", {}, ["Name", "User", "Created", "Expires"].map((t) => h("th", {}, t))),
      invites.map((i) => h("tr", {}, h("td", {}, i.name || `${i.user}-<machine>`), h("td", {}, i.user || "—"), h("td", {}, when(i.created_at)), h("td", {}, when(i.expires_at))))),
    h("h2", {}, "Tokens"),
    h("table", { id: "tokens" }, h("tr", {}, ["Name", "User", "Created", "Last used", "Status", ""].map((t) => h("th", {}, t))),
      tokens.map((t) => h("tr", {}, h("td", {}, t.name), h("td", {}, t.user || "—"), h("td", {}, when(t.created_at)), h("td", {}, when(t.last_used_at)),
        h("td", { class: t.revoked_at ? "bad" : "ok" }, t.revoked_at ? "revoked" : "live"),
        h("td", {}, !t.revoked_at && h("button", { class: "danger", onclick: async () => {
          if (confirm(`Revoke ${t.name}?`)) { await api.admin.revoke(t.name); refresh(); }
        } }, "Revoke"))))));
}

// Who may sign in with GitHub. An older service has no /admin/sign-ins (null): show nothing.
function signInSection(signIns, refresh) {
  if (!signIns || !signIns.enabled) return null;
  const said = h("div", { id: "sign-in-said" });
  const form = h("form", { class: "bar", id: "sign-in-add", onsubmit: async (e) => {
    e.preventDefault();
    const entry = e.target.entry.value.trim();
    if (!entry) return;
    try { await api.admin.allowSignIn(entry); refresh(); } catch (err) { said.replaceChildren(h("div", { class: "banner" }, err.message)); }
  } },
  h("input", { name: "entry", placeholder: "GitHub username, email or @domain", "aria-label": "who may sign in" }),
  h("button", { class: "primary" }, "Allow sign-in"));
  const remove = async (entry) => {
    if (!confirm(`Stop ${entry} signing in? Their browser and CLI sign-ins end now.`)) return;
    try { await api.admin.removeSignIn(entry); refresh(); } catch (err) { said.replaceChildren(h("div", { class: "banner" }, err.message)); }
  };
  return h("section", {}, h("h2", {}, "Who can sign in"),
    h("p", { class: "dim" }, "GitHub accounts allowed to sign in. Entries from GOTG_OIDC_ALLOWLIST are fixed."),
    form, said,
    h("table", { id: "sign-ins" }, h("tr", {}, ["Who", "Added by", "Added", ""].map((t) => h("th", {}, t))),
      signIns.sign_ins.map((s) => h("tr", { "data-entry": s.entry }, h("td", {}, s.entry),
        h("td", {}, s.fixed ? "server config" : (s.added_by || "—")), h("td", {}, s.fixed ? "—" : when(s.added_at)),
        h("td", {}, s.fixed ? h("span", { class: "dim" }, "fixed")
          : h("button", { class: "danger", onclick: () => remove(s.entry) }, "Remove"))))));
}
