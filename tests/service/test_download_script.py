"""A game's download script: its token reads that one game, and the script resumes and checks every file."""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import urllib.parse

import pytest
from harness import serve
from test_oauth import config_for, github, raw, session_of, sign_in  # noqa: F401  (github is a fixture)

from gotg.catalog import CatalogStore
from gotg.service.app import scope_reaches
from gotg.service.download_script import render
from gotg.service.routes_oauth import DOWNLOAD_TTL
from gotg.tokens import TokenStore

ORIGIN = {"Origin": "https://gotg.example"}
FILES = {
    "game.bin": os.urandom(300_000),
    "content/it's a [file].dat": b"second file " * 1000,
}
# Darner's Windows runtime for usa.big (GOTG_RUNTIMES_DIR); larp is a variant with none.
RUNTIME = {"darner.exe": b"MZ darner" * 1000, "Start Darner.cmd": b"@echo off\r\ndarner.exe\r\n"}


@pytest.fixture
def site(tmp_path, github):  # noqa: F811
    """A byte host and the API in front of it, sharing one catalog and one token store, as in production."""
    root = tmp_path / "Torrents"
    for name, data in FILES.items():
        (root / "rel" / name).parent.mkdir(parents=True, exist_ok=True)
        (root / "rel" / name).write_bytes(data)
    catalog = CatalogStore(db=tmp_path / "catalog.db", roots=[root])
    for game_id in ("usa.big", "usa.other"):
        files = [
            {
                "name": name,
                "path": str(root / "rel" / name),
                "size_bytes": len(data),
                "mtime": int((root / "rel" / name).stat().st_mtime),
                "sha256": hashlib.sha256(data).hexdigest(),
            }
            for name, data in FILES.items()
        ]
        catalog.upsert("switch", game_id, {"handler": "single_file", "title": "Big Game", "files": files})
    games = tmp_path / "env-games" / "switch"
    games.mkdir(parents=True)
    for variant in ("darner", "larp"):
        (games / f"usa.big.{variant}.nix").write_text("{ base, ... }: base\n")
    here = tmp_path / "runtimes" / "switch" / "usa.big" / "darner"
    (here / "files").mkdir(parents=True)
    for name, data in RUNTIME.items():
        (here / "files" / name).write_bytes(data)
    listed = [{"name": n, "size": len(d), "sha256": hashlib.sha256(d).hexdigest()} for n, d in RUNTIME.items()]
    (here / "runtime.json").write_text(json.dumps({"version": 1, "name": "Darner", "files": listed}))
    dirs = {"games_dir": games.parent, "runtimes_dir": tmp_path / "runtimes"}
    store = TokenStore(db=tmp_path / "tokens.db")
    base, _, _ = github
    with serve(config_for(base), catalog=catalog, token_store=store, **dirs) as byte_host:
        config = config_for(base, files_url=byte_host.url)
        with serve(config, catalog=catalog, token_store=store, **dirs) as api:
            yield api.url, byte_host.url, store


def mint(url, shell="sh", game="usa.big", headers=None, variant=None):
    session = session_of(sign_in(url)[1][1])
    asked = {"platform": "switch", "id": game, "shell": shell} | ({"variant": variant} if variant else {})
    body = json.dumps(asked).encode()
    return raw(
        f"{url}/auth/download", method="POST", body=body, headers={"Cookie": session, **ORIGIN, **(headers or {})}
    )


def token_of(script: bytes) -> str:
    return next(line.split("'")[1] for line in script.decode().splitlines() if line.startswith(("TOKEN=", "$Token")))


def test_a_session_gets_a_script_whose_token_reads_one_game_for_a_week(site):
    url, byte_host, store = site
    status, headers, script = mint(url)
    assert status == 200 and headers["Cache-Control"] == "no-store"
    assert headers["Content-Disposition"] == 'attachment; filename="gotg-download-usa.big.sh"'
    name = headers["X-Gotg-Token-Name"]
    assert name.startswith("alice-dl-")
    row = next(t for t in store.tokens() if t["name"] == name)
    assert row["scope"] == "switch/usa.big" and row["expires_at"] - row["created_at"] == DOWNLOAD_TTL
    assert f"HOSTS='{byte_host}'".encode() in script

    bearer = {"Authorization": "Bearer " + token_of(script)}
    assert raw(f"{byte_host}/games/switch/usa.big/game.bin", headers=bearer)[2] == FILES["game.bin"]
    assert json.loads(raw(f"{url}/catalog/switch/usa.big", headers=bearer)[2])["files_urls"] == [byte_host]
    assert json.loads(raw(f"{url}/auth/whoami", headers=bearer)[2])["scope"] == "switch/usa.big"
    for path in ("/games/switch/usa.other/game.bin", "/catalog", "/catalog/switch/usa.other", "/saves", "/played"):
        assert raw(f"{byte_host}{path}", headers=bearer)[0] == 401, path
    # As ?token= and as the cookie, the scope is the same.
    query = f"?token={urllib.parse.quote(token_of(script))}"
    assert raw(f"{byte_host}/games/switch/usa.other/game.bin{query}")[0] == 401
    assert raw(f"{url}/saves", headers={"Cookie": f"gotg_session={token_of(script)}"})[0] == 401
    assert mint(url, headers={"Cookie": f"gotg_session={token_of(script)}"})[0] == 401
    assert store.revoke(name)
    assert raw(f"{byte_host}/games/switch/usa.big/game.bin", headers=bearer)[0] == 401


@pytest.mark.parametrize(
    ("body", "status"),
    [
        ({"platform": "switch", "id": "usa.nope"}, 404),
        ({"platform": "switch", "id": "usa.big", "shell": "bat"}, 400),
        ({"platform": "switch", "id": "usa.big", "variant": "larp"}, 404),
        ({"platform": "switch", "id": "usa.big", "variant": "nope"}, 404),
        ({"platform": "switch", "id": "usa.other", "variant": "darner"}, 404),
        ({"platform": "switch", "id": "usa.big", "variant": 3}, 400),
    ],
)
def test_a_script_for_what_cannot_be_downloaded_is_refused(site, body, status):
    url, _, _ = site
    session = session_of(sign_in(url)[1][1])
    sent = raw(
        f"{url}/auth/download", method="POST", body=json.dumps(body).encode(), headers={"Cookie": session, **ORIGIN}
    )
    assert sent[0] == status


def test_minting_a_script_needs_this_sites_origin_and_a_session(site):
    url, _, _ = site
    assert raw(f"{url}/auth/download", method="POST", body=b"{}", headers=ORIGIN)[0] == 401
    session = session_of(sign_in(url)[1][1])
    assert raw(f"{url}/auth/download", method="POST", body=b"{}", headers={"Cookie": session})[0] == 403


@pytest.mark.parametrize(
    ("prefix", "rest", "command", "reaches"),
    [
        ("games", "switch/usa.big/a/b.bin", "GET", True),
        ("games", "switch/usa.big", "HEAD", True),
        ("games", "switch/usa.big%2Fx", "GET", False),
        ("games", "switch/usa.bigger/a", "GET", False),
        ("games", "switch/usa.big/a", "PUT", False),
        ("catalog", "switch/usa.big", "GET", True),
        ("catalog", "", "GET", False),
        ("catalog", "switch/usa.big/x", "GET", False),
        ("auth", "whoami", "GET", True),
        ("saves", "switch/usa.big", "GET", False),
    ],
)
def test_what_a_download_token_reaches(prefix, rest, command, reaches):
    assert scope_reaches("switch/usa.big", prefix, rest, command) is reaches


def test_a_byte_host_that_asks_whoami_keeps_the_scope(site, github, tmp_path):  # noqa: F811
    url, _, _ = site
    base, _, _ = github
    status, _, script = mint(url)
    (tmp_path / "lib").mkdir()
    catalog = CatalogStore(db=tmp_path / "remote" / "catalog.db", roots=[tmp_path / "lib"])
    with serve(config_for(base, auth_url=url), catalog=catalog) as remote:
        bearer = {"Authorization": "Bearer " + token_of(script)}
        assert raw(f"{remote.url}/catalog", headers=bearer)[0] == 401
        assert raw(f"{remote.url}/catalog", headers=bearer)[0] == 401  # and again from its cache
        # Through the door: this host's own catalog has no such game.
        assert raw(f"{remote.url}/catalog/switch/usa.big", headers=bearer)[0] == 404


def run_sh(script: bytes, tmp_path, *args):
    path = tmp_path / "dl.sh"
    path.write_bytes(script)
    return subprocess.run(["sh", str(path), *args], cwd=tmp_path, capture_output=True, text=True, timeout=60)


needs_curl = pytest.mark.skipif(not (shutil.which("curl") and shutil.which("sha256sum")), reason="needs curl")


@needs_curl
def test_the_sh_script_downloads_resumes_and_checks(site, tmp_path):
    url, _, _ = site
    _, _, script = mint(url)
    first = run_sh(script, tmp_path, "out")
    assert first.returncode == 0, first.stderr
    for name, data in FILES.items():
        assert (tmp_path / "out" / name).read_bytes() == data
    assert not list((tmp_path / "out").rglob("*.part"))

    # A cut-off download: the file half there as .part, which a second run finishes.
    (tmp_path / "out" / "game.bin").unlink()
    (tmp_path / "out" / "game.bin.part").write_bytes(FILES["game.bin"][:100_000])
    again = run_sh(script, tmp_path, "out")
    assert again.returncode == 0, again.stderr
    assert (tmp_path / "out" / "game.bin").read_bytes() == FILES["game.bin"]

    # A damaged partial fails its hash, is fetched again whole, and the run still succeeds.
    (tmp_path / "out" / "game.bin").unlink()
    (tmp_path / "out" / "game.bin.part").write_bytes(b"\0" * 100_000)
    damaged = run_sh(script, tmp_path, "out")
    assert damaged.returncode == 0 and "arrived damaged" in damaged.stderr
    assert (tmp_path / "out" / "game.bin").read_bytes() == FILES["game.bin"]


@needs_curl
def test_the_sh_script_says_when_its_token_is_gone(site, tmp_path):
    url, _, store = site
    _, headers, script = mint(url)
    store.revoke(headers["X-Gotg-Token-Name"])
    ran = run_sh(script, tmp_path)
    assert ran.returncode == 1
    assert "expired or was revoked: download a new one from https://gotg.example/ui/#/game/switch/usa.big" in ran.stderr


@needs_curl
def test_the_sh_script_reads_todays_byte_host(site, tmp_path):
    """The host baked in at mint time is dead; the catalog names the live one."""
    url, byte_host, _ = site
    _, _, script = mint(url)
    # public_url is a name these tests cannot reach; the API is where it really is.
    stale = script.replace(f"HOSTS='{byte_host}'".encode(), b"HOSTS='http://127.0.0.1:9'")
    stale = stale.replace(b"API='https://gotg.example'", f"API='{url}'".encode())
    assert stale.count(url.encode()) == 1
    assert run_sh(stale, tmp_path).returncode == 0


@needs_curl
def test_with_darner_picked_the_script_fetches_its_runtime_into_the_game(site, tmp_path):
    url, _, _ = site
    status, headers, script = mint(url, variant="darner")
    assert status == 200
    assert headers["Content-Disposition"] == 'attachment; filename="gotg-download-usa.big.darner.sh"'
    assert b"?runtime=darner" in script and b"Big Game + Darner for Windows" in script
    ran = run_sh(script, tmp_path, "out")
    assert ran.returncode == 0, ran.stderr
    for name, data in {**FILES, **RUNTIME}.items():
        assert (tmp_path / "out" / name).read_bytes() == data
    # A cut-off darner.exe resumes from the runtime-file route like any game file.
    (tmp_path / "out" / "darner.exe").unlink()
    (tmp_path / "out" / "darner.exe.part").write_bytes(RUNTIME["darner.exe"][:3000])
    again = run_sh(script, tmp_path, "out")
    assert again.returncode == 0, again.stderr
    assert "[3/4] darner.exe" in again.stdout and "game.bin" not in again.stdout
    assert (tmp_path / "out" / "darner.exe").read_bytes() == RUNTIME["darner.exe"]


def test_a_runtime_without_hashes_or_over_a_game_file_has_no_script(site, tmp_path):
    url, _, _ = site
    here = tmp_path / "runtimes" / "switch" / "usa.big" / "darner"
    said = json.loads((here / "runtime.json").read_text())
    unhashed = {**said, "files": [{k: v for k, v in f.items() if k != "sha256"} for f in said["files"]]}
    (here / "runtime.json").write_text(json.dumps(unhashed))
    assert mint(url, variant="darner")[0] == 409
    (here / "files" / "game.bin").write_bytes(b"x")
    (here / "runtime.json").write_text(json.dumps({**said, "files": [*said["files"], {"name": "game.bin", "size": 1}]}))
    assert mint(url, variant="darner")[0] == 409


@pytest.mark.skipif(not shutil.which("shellcheck"), reason="needs shellcheck")
def test_the_sh_script_passes_shellcheck(site, tmp_path):
    _, _, script = mint(site[0], variant="darner")
    (tmp_path / "dl.sh").write_bytes(script)
    checked = subprocess.run(["shellcheck", "-s", "sh", str(tmp_path / "dl.sh")], capture_output=True, text=True)
    assert checked.returncode == 0, checked.stdout


@pytest.mark.skipif(not (shutil.which("pwsh") and shutil.which("curl")), reason="needs pwsh")
def test_the_powershell_script_downloads_and_resumes(site, tmp_path):
    _, _, script = mint(site[0], shell="ps1", variant="darner")
    (tmp_path / "dl.ps1").write_bytes(script)

    def run():
        args = ["pwsh", "-NoProfile", "-NonInteractive", "-File", str(tmp_path / "dl.ps1"), str(tmp_path / "out")]
        return subprocess.run(args, capture_output=True, text=True, timeout=120)

    assert run().returncode == 0
    (tmp_path / "out" / "game.bin").unlink()
    (tmp_path / "out" / "game.bin.part").write_bytes(FILES["game.bin"][:100_000])
    ran = run()
    assert ran.returncode == 0, ran.stderr
    for name, data in {**FILES, **RUNTIME}.items():
        assert (tmp_path / "out" / name).read_bytes() == data


def test_a_game_with_an_unhashed_file_has_no_script():
    game = {"platform": "switch", "id": "usa.x", "title": "X", "files": [{"name": "a", "size_bytes": 1}]}
    with pytest.raises(ValueError, match="sha256"):
        render("sh", game=game, token="t", api="https://a", hosts=["https://b"], page="p", expires="e")
