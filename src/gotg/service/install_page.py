"""The install page an invite links to: `/install#<code>`.

The code rides the fragment, which no browser sends, so it reaches no log on
the way here. The page asks `/claim/peek` whose invite it is, takes a machine
name when the invite leaves it open, and builds `Install GOTG.desktop` in the
browser: a launcher that runs install.sh with the claim in it and deletes
itself once that worked. Opening the page spends nothing; the installer's
claim does. Strings rather than files for the reason admin_page gives.
"""

from __future__ import annotations

# Until this server serves its own install.sh (#332, for a private repository).
GITHUB_INSTALL_SH = "https://raw.githubusercontent.com/dscrawford/GamesOnTheGo/master/install.sh"

# The one install line, wherever one is shown: this page, the admin's invite,
# docs/install.md. Every system install.sh supports takes it as it is.
INSTALL_LINE_JS = r"""
  function installLine(installSh, claim, machine) {
    let line = "curl --proto '=https' --tlsv1.2 -fsSL " + installSh + " | bash";
    if (claim) line += " -s -- --claim " + claim;
    if (claim && machine) line += " --machine " + machine;
    return line;
  }
"""


def install_line(install_sh: str = GITHUB_INSTALL_SH, claim: str = "", machine: str = "") -> str:
    """INSTALL_LINE_JS, for the docs and the tests."""
    line = f"curl --proto '=https' --tlsv1.2 -fsSL {install_sh} | bash"
    if claim:
        line += f" -s -- --claim {claim}"
        if machine:
            line += f" --machine {machine}"
    return line


PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>Install GOTG</title>
<link rel="stylesheet" href="install/app.css">
<script src="install/app.js" defer></script>
</head>
<body>
<main>
  <h1>Install Games On The Go</h1>
  <p id="status" class="dim">Reading the invite&hellip;</p>
  <p id="error" class="error" hidden></p>

  <form id="form" hidden>
    <p>An invite for <strong id="user"></strong>, open until <span id="expires"></span>.
    It works once: the installer spends it.</p>
    <label id="machine-row">Name this machine
      <input id="machine" required maxlength="31" pattern="[a-z0-9][a-z0-9_\\-]{0,30}" value="deck"
        autocomplete="off" spellcheck="false" autocapitalize="none">
    </label>
    <p class="dim">It signs in as <code id="token-name"></code>.</p>
    <button type="submit">Download installer</button>

    <ol>
      <li>On a Steam Deck, do this in Desktop Mode.</li>
      <li>Open <em>Downloads</em> and double-click <strong>Install GOTG</strong>. If it asks, choose
        <em>Execute</em> or <em>Continue</em>. If it opens as text instead, right-click it, open
        <em>Properties &rarr; Permissions</em>, tick <em>Is executable</em>, and try again.</li>
      <li>A terminal opens and asks for the machine's password once or twice. That is the Deck's
        own password, not your Steam one (run <code>passwd</code> first if you never set one).</li>
      <li>Restart Steam. <strong>Games On The Go</strong> is in your library.</li>
    </ol>
    <p class="dim">Or paste this into a terminal yourself:</p>
    <div class="copy"><input id="command" readonly><button type="button" id="copy">Copy</button></div>
  </form>
</main>
</body>
</html>
"""

STYLE = """
:root { color-scheme: dark; --bg: #14161a; --panel: #1d2026; --line: #2c3038; --text: #e6e8ec;
  --dim: #9097a3; --accent: #6ab0ff; --bad: #ff7a7a; }
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--text);
  font: 16px/1.5 system-ui, -apple-system, "Segoe UI", sans-serif; }
main { max-width: 640px; margin: 0 auto; padding: 28px 20px; }
h1 { font-size: 22px; margin: 0 0 14px; }
.dim { color: var(--dim); }
.error { color: var(--bad); }
code { background: #0f1114; padding: 1px 5px; border-radius: 4px; font-size: 14px; word-break: break-all; }
label { display: flex; flex-direction: column; gap: 4px; font-size: 14px; color: var(--dim); }
input { background: #0f1114; color: var(--text); border: 1px solid var(--line); border-radius: 6px;
  padding: 10px 12px; font: inherit; min-width: 0; }
input:focus { outline: 2px solid var(--accent); outline-offset: -1px; }
input:invalid { border-color: var(--bad); }
button { background: var(--accent); color: #08121f; border: 0; border-radius: 6px; padding: 10px 16px;
  font: inherit; font-weight: 600; cursor: pointer; }
form > button { width: 100%; padding: 14px; font-size: 18px; margin: 6px 0 10px; }
ol { padding-left: 22px; }
li { margin-bottom: 6px; }
.copy { display: flex; gap: 8px; }
.copy input { flex: 1; font-family: ui-monospace, monospace; font-size: 13px; }
[hidden] { display: none !important; }
"""

SCRIPT = r"""
"use strict";
(function () {
  const GITHUB_INSTALL_SH = "__GITHUB_INSTALL_SH__";
  let installSh = GITHUB_INSTALL_SH;
__INSTALL_LINE_JS__
  const $ = (id) => document.getElementById(id);
  const code = location.hash.slice(1);
  let invite = null;

  // desktop-entry-spec: inside a quoted Exec argument " ` $ \ are escaped,
  // % is a field code, and the value as a whole escapes \ once more.
  const execQuote = (s) => '"' + s.replace(/(["`$\\])/g, "\\$1").replace(/%/g, "%%").replace(/\\/g, "\\\\") + '"';

  function command(machine) {
    const claim = new URL("claim/" + code, location.href).href;
    return installLine(installSh, claim, invite.name ? "" : machine);
  }

  // %k is this file: spent once the claim is, so it removes itself after a good run.
  function desktop(machine) {
    // pipefail: a curl that failed hands bash an empty script, which "succeeds".
    const run = "set -o pipefail; " + command(machine)
      + ' && rm -f -- "$0"; echo; read -r -p \'Press Enter to close. \'';
    return [
      "[Desktop Entry]",
      "Type=Application",
      "Name=Install GOTG",
      "Comment=Installs Games On The Go and signs in as " + tokenName(machine),
      "Icon=system-software-install",
      "Terminal=true",
      "Exec=bash -c " + execQuote(run) + " %k",
      "",
    ].join("\n");
  }

  function tokenName(machine) { return invite.name || invite.user + "-" + machine; }

  function update() {
    const machine = $("machine").value.trim();
    $("token-name").textContent = tokenName(machine || "…");
    $("command").value = $("machine").checkValidity() || invite.name ? command(machine) : "";
  }

  function fail(text) {
    $("status").hidden = true;
    $("error").textContent = text;
    $("error").hidden = false;
  }

  async function load() {
    if (!/^gotgi_[A-Za-z0-9_-]{40,50}$/.test(code)) return fail("This link has no invite in it. Ask for a new one.");
    let reply;
    try {
      reply = await fetch("claim/peek", { method: "POST", body: JSON.stringify({ code }), cache: "no-store",
        headers: { "Content-Type": "application/json" } });
    } catch (error) {
      return fail("Could not reach the server: " + error.message);
    }
    if (reply.status === 404) return fail("This invite does not exist. Check the link, or ask for a new one.");
    if (reply.status === 410) return fail("This invite was already used or has expired. Ask for a new one.");
    if (!reply.ok) return fail("The server answered " + reply.status + ".");
    invite = await reply.json();
    try {
      const own = await fetch("install.sh", { cache: "no-store" });
      if (own.ok) installSh = new URL("install.sh", location.href).href;
    } catch (error) { /* GitHub's copy, then */ }
    $("user").textContent = invite.user;
    $("machine").maxLength = Math.max(1, 31 - invite.user.length);
    $("expires").textContent = new Date(invite.expires_at * 1000).toLocaleString();
    $("machine-row").hidden = Boolean(invite.name);
    $("machine").disabled = Boolean(invite.name);
    $("status").hidden = true;
    $("form").hidden = false;
    update();
  }

  document.addEventListener("DOMContentLoaded", () => {
    $("machine").addEventListener("input", () => {
      $("machine").value = $("machine").value.toLowerCase();
      update();
    });
    $("form").addEventListener("submit", (event) => {
      event.preventDefault();
      if (!invite.name && !$("machine").reportValidity()) return;
      const blob = new Blob([desktop($("machine").value.trim())], { type: "application/x-desktop" });
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = "Install GOTG.desktop";
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 10000);
    });
    $("copy").addEventListener("click", () => {
      $("command").select();
      if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText($("command").value);
      else document.execCommand("copy");
      $("copy").textContent = "Copied";
      setTimeout(() => { $("copy").textContent = "Copy"; }, 1200);
    });
    load();
  });
})();
""".replace("__GITHUB_INSTALL_SH__", GITHUB_INSTALL_SH).replace("__INSTALL_LINE_JS__", INSTALL_LINE_JS)

ROUTES: dict[str, tuple[bytes, str]] = {
    "install": (PAGE.encode(), "text/html; charset=utf-8"),
    "install/app.js": (SCRIPT.encode(), "text/javascript; charset=utf-8"),
    "install/app.css": (STYLE.encode(), "text/css; charset=utf-8"),
}
