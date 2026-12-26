"""The installed app: the service worker, the manifest, and what the worker may never touch."""

from __future__ import annotations

import json
import re
import shutil
from pathlib import Path

import pytest
from harness import CLIENT_TOKEN, serve

from gotg.service import play_page, web_install
from gotg.service.app import Config
from gotg.service.routes_static import STATIC_DIR

AUTHENTICATED = ("catalog", "games", "saves", "auth", "play/plan", "play/patch", "art", "admin", "stream")


@pytest.fixture
def served():
    with serve(Config(token=CLIENT_TOKEN)) as s:
        yield s


def test_the_worker_is_served_at_the_root_before_authentication_and_never_cached(served):
    status, headers, body = served.call("GET", "/sw.js", token=None)
    assert status == 200
    assert headers["Content-Type"].startswith("text/javascript")
    assert headers["Cache-Control"] == "no-store"
    assert re.search(r'const VERSION = "[0-9a-f]{16}";', body.decode())


def test_the_shell_is_the_pages_and_nothing_authenticated(served):
    body = served.call("GET", "/sw.js", token=None)[2].decode()
    shell = json.loads(re.search(r"const SHELL = (\[.*?\]);", body).group(1))
    expected = {"ui/", "ui/js/main.js", "ui/js/views/device.js", "ui/manifest.webmanifest"}
    expected |= {"play/", "play/offline.js", "play/update.js"}
    assert expected <= set(shell)
    others = tuple(f"{a}/" for a in AUTHENTICATED if a != "play")
    for path in shell:
        assert path.startswith(("ui/", "play/")) and not path.startswith(others)
        assert not path.startswith(("play/plan/", "play/patch/", "play/ejs/")), path
    # Every path in the shell answers without a credential, or the install step fails.
    for path in shell:
        assert served.call("GET", "/" + path, token=None)[0] == 200, path


def test_the_worker_answers_only_for_the_shell_and_emulatorjs():
    script = (Path(web_install.__file__).with_name("sw.js")).read_text()
    for route in AUTHENTICATED:
        assert f'"{route}' not in script and f"'{route}" not in script, route
    assert "Authorization" not in script and "credentials" not in script
    assert script.count("event.respondWith(") == 2


def test_a_changed_file_is_a_new_worker(tmp_path):
    root = tmp_path / "web"
    shutil.copytree(STATIC_DIR, root)
    before = web_install.worker(root, "rev")
    (root / "style.css").write_text((root / "style.css").read_text() + "\n/* changed */\n")
    after = web_install.worker(root, "rev")
    version = re.compile(rb'const VERSION = "([0-9a-f]+)"')
    assert version.search(before).group(1) != version.search(after).group(1)
    assert version.search(after).group(1) != version.search(web_install.worker(root, "other-rev")).group(1)


def test_the_shell_of_a_built_web_root_has_its_icons_and_not_the_stray_copies(tmp_path):
    root = tmp_path / "web"
    shutil.copytree(STATIC_DIR, root)
    (root / "icons").mkdir()
    (root / "icons" / "icon-192.png").write_bytes(b"\x89PNG")
    (root / "play").mkdir(exist_ok=True)
    (root / "play" / "app.js").write_text("// a copy the frontend package carries")
    shell = web_install.shell_paths(root)
    assert "ui/icons/icon-192.png" in shell
    assert "ui/play/app.js" not in shell and "ui/index.html" not in shell


def test_the_manifest_installs_the_library_with_the_whole_service_in_scope(served):
    status, headers, body = served.call("GET", "/ui/manifest.webmanifest", token=None)
    assert status == 200 and headers["Content-Type"] == "application/manifest+json"
    manifest = json.loads(body)
    assert manifest["display"] == "standalone"
    # Relative to /ui/manifest.webmanifest, so a reverse proxy's prefix still works.
    assert (manifest["start_url"], manifest["scope"], manifest["id"]) == ("./", "../", "../")
    assert {i["purpose"] for i in manifest["icons"] if "purpose" in i} == {"maskable"}
    assert manifest["theme_color"] == manifest["background_color"] == "#121214"


def test_both_pages_may_load_the_manifest_and_link_it(served):
    ui = served.call("GET", "/ui/", token=None)
    play = served.call("GET", "/play/", token=None)
    for status, headers, body in (ui, play):
        assert status == 200
        assert "manifest-src 'self'" in headers["Content-Security-Policy"]
        assert b'rel="manifest"' in body and b'rel="apple-touch-icon"' in body
    assert "worker-src 'self'" in ui[1]["Content-Security-Policy"]
    assert b'src="../play/offline.js"' in ui[2]
    page = play[2].decode()
    assert page.index('src="offline.js"') < page.index('src="app.js"')


def test_the_offline_store_is_served_with_the_player():
    body, content_type = play_page.routes()["play/offline.js"]
    assert content_type.startswith("text/javascript")
    script = body.decode()
    assert "window.GotgOffline" in script
    # Downloads are named by the catalog's sha256 and checked before they are kept.
    assert "digest !== name" in script and "got !== want.size" in script
    assert '"If-Range": `"${name}"`' in script


def test_the_worker_is_not_on_the_admin_listener():
    with serve(Config(token=CLIENT_TOKEN, admin_token="a"), listener="admin") as s:
        assert s.call("GET", "/sw.js", token=None)[0] == 404


def test_both_pages_load_the_update_check_stamped_with_this_revision():
    with serve(Config(token=CLIENT_TOKEN), revision="abc123") as s:
        assert b'src="../play/update.js"' in s.call("GET", "/ui/", token=None)[2]
        assert b'src="update.js"' in s.call("GET", "/play/", token=None)[2]
        status, headers, body = s.call("GET", "/play/update.js", token=None)
        head = s.call("HEAD", "/play/update.js", token=None)[1]
    assert status == 200 and headers["Cache-Control"] == "no-store"
    assert 'const LOADED = "abc123";' in body.decode() and "__GOTG_REVISION__" not in body.decode()
    # What the open page compares its stamp with: the same file's server, without the body.
    assert head["X-Gotg-Revision"] == "abc123"
    assert int(head["Content-Length"]) == len(body)


def test_the_stamp_is_a_js_string_whatever_the_revision():
    script = play_page.routes()["play/update.js"][0]
    assert b'"__GOTG_REVISION__"' in script
    assert b'const LOADED = "a\\"b";' in play_page.stamped(script, 'a"b')
