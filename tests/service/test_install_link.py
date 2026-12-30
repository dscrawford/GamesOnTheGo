"""The install link: an invite named by the machine that claims it.

`/install#<code>` asks `/claim/peek` whose invite it is (spending nothing),
takes a machine name, and downloads a launcher that runs install.sh with the
claim in it. The claim names the token `<user>-<machine>`, and a name, missing
or another user's, is refused without spending the code.
"""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest
from harness import send, serve

from gotg.service import install_page
from gotg.service.app import Config
from gotg.tokens import Absent, Claimed, Taken, TokenStore

ADMIN = "admin-token"
PUBLIC_URL = "https://gotg.example"


@pytest.fixture
def store(tmp_path):
    return TokenStore(db=tmp_path / "tokens.db")


@pytest.fixture
def pair(store):
    config = Config(
        token="legacy",
        admin_token=ADMIN,
        index_token="index",
        public_url=PUBLIC_URL,
        admin_url="http://100.64.0.1:30781",
    )
    with (
        serve(config, token_store=store, listener="public") as public,
        serve(config, token_store=store, listener="admin") as admin,
    ):
        yield public.url, admin.url


@pytest.fixture
def service(pair):
    return pair[0]


def post(url, payload, token=None):
    status, _, body = send(url, method="POST", token=token, body=json.dumps(payload).encode())
    return status, json.loads(body or b"{}")


def live_names(store):
    return sorted(t["name"] for t in store.tokens() if t["revoked_at"] is None)


# --- the store -----------------------------------------------------------------


def test_an_invite_for_a_user_alone_is_named_by_the_machine(store):
    code = store.mint_invite("", user="alice")
    assert store.peek(code)["user"] == "alice"
    assert store.peek(code)["name"] == ""
    name, token = store.claim(code, "deck")
    assert name == "alice-deck"
    assert store.user_for("alice-deck") == "alice"
    assert token.startswith("gotg_")


def test_peeking_spends_nothing_and_a_claim_ends_it(store):
    code = store.mint_invite("", user="alice")
    store.peek(code)
    store.peek(code)
    store.claim(code, "deck")
    assert store.peek(code) is Claimed
    assert store.peek("gotgi_" + "x" * 43) is Absent


def test_an_invite_with_no_name_needs_a_user(store):
    with pytest.raises(ValueError):
        store.mint_invite("")


@pytest.mark.parametrize("machine", [None, "", "Deck", "-deck", "a b", "x" * 27, "stream-0a1b2c", "web-0a1b2c"])
def test_a_bad_or_missing_machine_is_refused_and_spends_nothing(store, machine):
    code = store.mint_invite("", user="alice")
    with pytest.raises(ValueError):
        store.claim(code, machine)
    assert store.claim(code, "deck")[0] == "alice-deck"


def test_another_users_name_is_taken_and_the_code_survives(store):
    store.claim(store.mint_invite("alice-deck", user="bob"))
    code = store.mint_invite("", user="alice")
    assert store.claim(code, "deck") is Taken
    assert store.claim(code, "desk")[0] == "alice-desk"


def test_the_same_users_machine_again_is_a_rotation(store):
    _, first = store.claim(store.mint_invite("", user="alice"), "deck")
    _, second = store.claim(store.mint_invite("", user="alice"), "deck")
    assert store.verify(first) is None
    assert store.verify(second) == "alice-deck"


def test_a_named_invite_ignores_the_machine(store):
    assert store.claim(store.mint_invite("kim-laptop"), "deck")[0] == "kim-laptop"


def test_revoking_a_users_token_closes_their_open_machine_invites(store):
    store.claim(store.mint_invite("alice-deck"))
    leaked = store.mint_invite("", user="alice")
    store.revoke("alice-deck")
    assert store.claim(leaked, "deck") is Claimed


def test_an_open_invite_is_cancelled_by_its_id(store):
    code = store.mint_invite("", user="alice")
    [invite] = store.invites()
    assert store.cancel_invite(invite["id"])
    assert not store.cancel_invite(invite["id"])
    assert store.claim(code, "deck") is Claimed


# --- the wire ------------------------------------------------------------------


def test_peek_then_claim_over_the_wire(service, store):
    code = store.mint_invite("", user="alice")
    status, peek = post(f"{service}/claim/peek", {"code": code})
    assert status == 200
    assert peek["user"] == "alice"
    assert peek["name"] == ""

    status, got = post(f"{service}/claim", {"code": code})
    assert status == 400
    assert "named by its machine" in got["error"]

    status, got = post(f"{service}/claim", {"code": code, "machine": "deck"})
    assert status == 200
    assert got["name"] == "alice-deck"
    assert post(f"{service}/claim/peek", {"code": code})[0] == 410


def test_a_taken_machine_name_is_a_409(service, store):
    store.claim(store.mint_invite("alice-deck", user="bob"))
    code = store.mint_invite("", user="alice")
    assert post(f"{service}/claim", {"code": code, "machine": "deck"})[0] == 409
    assert post(f"{service}/claim", {"code": code, "machine": "desk"})[0] == 200


@pytest.mark.parametrize("body", [{"code": "gotgi_" + "x" * 43, "machine": 7}, {"machine": "deck"}])
def test_a_peek_or_claim_body_of_the_wrong_shape_is_a_400(service, body):
    assert post(f"{service}/claim/peek", body)[0] == 400
    assert post(f"{service}/claim", body)[0] == 400


def test_an_unknown_code_peeks_404(service):
    assert post(f"{service}/claim/peek", {"code": "gotgi_" + "x" * 43})[0] == 404


def test_the_admin_api_mints_and_cancels_an_invite_named_by_the_machine(pair, store):
    _, admin = pair
    status, minted = post(f"{admin}/admin/invites", {"name": "", "user": "alice"}, token=ADMIN)
    assert status == 200
    assert minted["user"] == "alice"
    [invite] = store.invites()
    status, _, _ = send(f"{admin}/admin/invites/{invite['id']}", method="DELETE", token=ADMIN)
    assert status == 200
    assert store.peek(minted["code"]) is Claimed
    assert send(f"{admin}/admin/invites/nope", method="DELETE", token=ADMIN)[0] == 404


# --- the page ------------------------------------------------------------------


@pytest.mark.parametrize("path", ["install", "install/app.js", "install/app.css"])
def test_the_install_page_is_on_the_public_listener_before_auth(pair, path):
    public, admin = pair
    status, headers, _ = send(f"{public}/{path}")
    assert status == 200
    assert "script-src 'self'" in headers["Content-Security-Policy"]
    assert headers["Referrer-Policy"] == "no-referrer"
    assert send(f"{admin}/{path}")[0] == 404


def test_no_install_page_where_no_claim_could_be_made():
    with serve(Config(token="legacy")) as server:
        assert send(f"{server.url}/install")[0] == 401


# The page's script in node, with as much DOM as it touches: the .desktop it
# hands the browser, given a peek reply.
DRIVER = r"""
const fs = require("fs");
const vm = require("vm");
const [script, href, peek, machine, own] = process.argv.slice(2);
const els = {};
const el = (id) => els[id] || (els[id] = {
  id, value: id === "machine" ? machine : "", hidden: false, disabled: false, textContent: "", maxLength: 0,
  listeners: {}, addEventListener(t, f) { this.listeners[t] = f; },
  checkValidity() { return /^[a-z0-9][a-z0-9_-]*$/.test(this.value); },
  reportValidity() { return this.checkValidity(); }, select() {},
});
let blob = null, onReady = null;
const sandbox = {
  location: new URL(href), URL: Object.assign(URL, { createObjectURL: () => "blob:x", revokeObjectURL() {} }),
  Blob: class { constructor(parts) { blob = parts.join(""); } },
  fetch: async (url, init) => url === "install.sh"
    ? { ok: own === "yes", status: own === "yes" ? 200 : 401 }
    : { status: 200, ok: true, json: async () => JSON.parse(peek) },
  setTimeout, console, navigator: {}, window: {},
  document: {
    getElementById: el, addEventListener: (t, f) => { onReady = f; },
    createElement: () => ({ click() {}, remove() {} }), body: { appendChild() {} }, execCommand() {},
  },
};
vm.runInNewContext(fs.readFileSync(script, "utf8"), sandbox);
onReady();
setTimeout(() => {
  el("form").listeners.submit({ preventDefault() {} });
  console.log(JSON.stringify({ desktop: blob, command: el("command").value, name: el("token-name").textContent }));
}, 20);
"""


def unquote_exec(value: str) -> list[str]:
    """Exec= back into argv, by the desktop-entry spec: string escapes, then quoting."""
    value = value.replace("\\\\", "\\")
    argv, current, quoted, i = [], "", False, 0
    while i < len(value):
        c = value[i]
        if quoted and c == "\\":
            current += value[i + 1]
            i += 2
            continue
        if c == '"':
            quoted = not quoted
        elif c == " " and not quoted:
            argv.append(current)
            current = ""
        else:
            current += c
        i += 1
    argv.append(current)
    return [a.replace("%%", "%") for a in argv]


@pytest.mark.skipif(not shutil.which("node"), reason="needs node (the python-tests check has it)")
@pytest.mark.parametrize(
    ("peek", "machine", "token_name", "tail"),
    [
        ({"user": "alice", "name": "", "expires_at": 2**31}, "deck", "alice-deck", " --machine deck"),
        ({"user": "kim", "name": "kim-laptop", "expires_at": 2**31}, "deck", "kim-laptop", ""),
    ],
    ids=["machine-named", "named"],
)
@pytest.mark.parametrize(
    ("own", "installer"),
    [("yes", "https://gotg.example/install.sh"), ("no", install_page.GITHUB_INSTALL_SH)],
    ids=["server-script", "github-script"],
)
def test_the_downloaded_launcher_runs_the_installer_with_the_claim(
    tmp_path, peek, machine, token_name, tail, own, installer
):
    code = "gotgi_" + "A" * 43
    (tmp_path / "app.js").write_text(install_page.SCRIPT)
    (tmp_path / "driver.js").write_text(DRIVER)
    run = subprocess.run(
        [
            "node",
            str(tmp_path / "driver.js"),
            str(tmp_path / "app.js"),
            f"https://gotg.example/install#{code}",
            json.dumps(peek),
            machine,
            own,
        ],
        capture_output=True,
        text=True,
        check=True,
    )
    got = json.loads(run.stdout)
    want = (
        f"curl --proto '=https' --tlsv1.2 -fsSL {installer}"
        f" | bash -s -- --claim https://gotg.example/claim/{code}{tail}"
    )
    assert got["command"] == want
    machine_arg = tail.split()[-1] if tail else ""
    assert want == install_page.install_line(installer, f"https://gotg.example/claim/{code}", machine_arg)
    assert got["name"] == token_name

    entry = dict(line.split("=", 1) for line in got["desktop"].splitlines()[1:] if line)
    assert got["desktop"].startswith("[Desktop Entry]\n")
    assert entry["Type"] == "Application"
    assert entry["Terminal"] == "true"
    # %k, the launcher's own path, is $0: removed once the install (and so the claim) went through.
    run_line = "set -o pipefail; " + want + " && rm -f -- \"$0\"; echo; read -r -p 'Press Enter to close. '"
    assert unquote_exec(entry["Exec"]) == ["bash", "-c", run_line, "%k"]


def test_every_install_line_is_the_one_line():
    """The install page, the admin's invite and docs/install.md show one command."""
    from gotg.service import admin_page

    for script in (install_page.SCRIPT, admin_page.SCRIPT):
        assert install_page.INSTALL_LINE_JS in script
        # Built nowhere else: only INSTALL_LINE_JS spells out the curl.
        assert script.count("curl --proto") == 1
        assert "installLine(" in script.replace("function installLine(", "")
    docs = (Path(__file__).resolve().parents[2] / "docs" / "install.md").read_text()
    assert install_page.install_line() in docs
