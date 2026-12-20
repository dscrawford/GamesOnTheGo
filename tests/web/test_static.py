"""The SPA's files over the real service, and the mock server the UI is developed against."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

import pytest

sys.path[:0] = [str(Path(__file__).parent.parent / "service"), str(Path(__file__).parent)]
from harness import send, serve  # noqa: E402

from gotg.service.app import Config  # noqa: E402
from gotg.service.routes_static import STATIC_DIR, static_file  # noqa: E402

LEGACY = "legacy-token"


@pytest.fixture
def svc():
    with serve(Config(token=LEGACY)) as served:
        yield served


def test_the_index_is_served_without_a_token(svc):
    status, headers, body = svc.call("GET", "/ui/", token=None)
    assert status == 200
    assert headers["Content-Type"].startswith("text/html")
    assert b'src="js/main.js"' in body
    assert "script-src 'self'" in headers["Content-Security-Policy"]


@pytest.mark.parametrize("path", ["/ui/js/api.js", "/ui/style.css", "/ui/js/views/admin.js"])
def test_assets_carry_their_types(svc, path):
    status, headers, _ = svc.call("GET", path, token=None)
    assert status == 200
    assert headers["X-Content-Type-Options"] == "nosniff"


@pytest.mark.parametrize("path", ["/ui/../app.py", "/ui/%2e%2e/app.py", "/ui/js", "/ui/nope.js", "/ui/js/../../app.py"])
def test_nothing_outside_the_static_dir_is_served(svc, path):
    status, _, body = svc.call("GET", path, token=None)
    assert status in (400, 404)
    assert b"import" not in body


def test_only_get_reaches_the_static_route(svc):
    status, _, _ = svc.call("POST", "/ui/", token=None, body=b"x")
    assert status == 401


def test_the_service_api_still_wants_a_token(svc):
    assert svc.call("GET", "/catalog", token=None)[0] == 401


def test_static_file_refuses_a_symlink_out_of_the_root(tmp_path):
    (tmp_path / "root").mkdir()
    secret = tmp_path / "secret.js"
    secret.write_text("secret")
    (tmp_path / "root" / "link.js").symlink_to(secret)
    assert static_file("ui/link.js", tmp_path / "root") is None


def test_every_module_import_resolves_to_a_served_file():
    for js in STATIC_DIR.rglob("*.js"):
        for rel in re.findall(r'from "(\.[^"]+)"', js.read_text()):
            assert (js.parent / rel).resolve().is_file(), f"{js.name} imports missing {rel}"
    html = (STATIC_DIR / "index.html").read_text()
    for rel in re.findall(r'(?:src|href)="((?!#|http)[^"]+)"', html):
        assert (STATIC_DIR / rel).is_file(), rel


def test_no_inline_script_or_style_that_the_csp_would_block():
    html = (STATIC_DIR / "index.html").read_text()
    assert "<style" not in html and not re.search(r"<script(?![^>]*src=)", html) and " style=" not in html
    for js in STATIC_DIR.rglob("*.js"):
        assert "innerHTML" not in js.read_text(), js.name


def test_the_mock_serves_the_contract_the_ui_assumes():
    from mock_server import serve as mock

    server = mock()
    try:
        base = f"http://127.0.0.1:{server.server_port}"
        assert send(f"{base}/catalog", token=None)[0] == 401
        cookie = {"Cookie": "gotg_session=admin"}
        status, _, body = send(f"{base}/auth/whoami", token=None, headers=cookie)
        assert status == 200 and b'"admin": true' in body
        assert send(f"{base}/saves/env-n64-usa_game_00/meta", token=None, headers=cookie)[0] == 200
        listed = json.loads(send(f"{base}/saves", token=None, headers=cookie)[2])
        assert listed["saves"][0]["attr"] == "env-n64-usa_game_00" and listed["saves"][0]["generations"] == 2
        stale = {**cookie, "X-Gotg-Parent": "h1"}
        assert send(f"{base}/saves/env-n64-usa_game_00", "PUT", token=None, body=b"x", headers=stale)[0] == 409
    finally:
        server.shutdown()
        server.server_close()


def test_bare_ui_redirects_to_the_slash_form(svc):
    import http.client

    def get(path):
        conn = http.client.HTTPConnection(svc.url.removeprefix("http://"), timeout=10)
        conn.request("GET", path)
        reply = conn.getresponse()
        reply.read()
        return reply.status, reply.getheader("Location")

    # Relative, so it resolves under whatever prefix a reverse proxy mounts us at.
    assert get("/ui") == (302, "ui/")
    assert get("/ui?x=1") == (302, "ui/?x=1")
    assert get("/uix")[0] == 401


def test_ui_is_served_from_web_dir_when_set(tmp_path):
    (tmp_path / "index.html").write_text("<p>from the web dir</p>")
    with serve(Config(token=LEGACY, web_dir=str(tmp_path))) as served:
        status, _, body = served.call("GET", "/ui/", token=None)
        assert status == 200 and b"from the web dir" in body
        assert served.call("GET", "/ui/js/main.js", token=None)[0] == 404  # the packaged copy is not mixed in
        assert served.call("GET", "/ui/../secret.html", token=None)[0] in (400, 404)


def test_web_dir_must_exist(tmp_path):
    from gotg.service.cli import config_from_env

    with pytest.raises(ValueError, match="GOTG_WEB_DIR"):
        config_from_env({"GOTG_PROXY_TOKEN": "t", "GOTG_WEB_DIR": str(tmp_path / "missing")})
    assert config_from_env({"GOTG_PROXY_TOKEN": "t", "GOTG_WEB_DIR": str(tmp_path)}).web_dir == str(tmp_path)


def test_detail_offers_play_only_when_the_service_says_so():
    api = (STATIC_DIR / "js" / "api.js").read_text()
    detail = (STATIC_DIR / "js" / "views" / "detail.js").read_text()
    assert "/play/plan/" in api and "e.status === 404" in api  # no player on this service: no button
    assert "api.playPlan(platform, id, variant)" in detail
    assert 'plan.mode === "browser"' in detail and "api.playUrl(platform, id, variant)" in detail
    assert "plan.nix" in detail


def test_detail_says_it_is_asking_how_a_game_plays_and_offers_a_retry():
    detail = (STATIC_DIR / "js" / "views" / "detail.js").read_text()
    assert "Checking how this plays…" in detail
    assert 'id: "play-retry"' in detail and "retry.onclick = askPlan;" in detail


def test_browse_asks_for_a_cover_only_once_its_tile_is_on_screen():
    browse = (STATIC_DIR / "js" / "views" / "browse.js").read_text()
    assert "new IntersectionObserver(" in browse
    assert "whenSeen(link, () => api.art(g.platform, g.id)" in browse
    assert browse.count("api.art(") == 1


def test_detail_lists_the_flakes_ports_with_a_download_or_the_push():
    detail = (STATIC_DIR / "js" / "views" / "detail.js").read_text()
    api = (STATIC_DIR / "js" / "api.js").read_text()
    assert "api.gameBuilds(platform, id)" in detail and "api.portUrl(p.output)" in detail
    assert "gotg port push ${game.id}" in detail
    assert "`${BASE}/ports/${encodeURIComponent(output)}/file`" in api


def test_the_ui_reaches_the_service_through_its_base_only():
    # Under a path prefix (a reverse proxy at /c/<id>/gotg/) a root-absolute
    # URL would leave the service. Every request goes through raw(), which
    # prepends BASE; a string literal starting with a service route anywhere
    # else is a URL that skips it.
    api = (STATIC_DIR / "js" / "api.js").read_text()
    assert "const url = BASE + " in api and "export const BASE = location.pathname" in api
    for js in STATIC_DIR.joinpath("js").rglob("*.js"):
        text = js.read_text()
        for match in re.finditer(
            r"""(?<![\w}])["'`](/(?:catalog|games|saves|art|auth|admin|play|ui|files|stream)\b[^"'`]*)""", text
        ):
            line = text[: match.start()].count("\n") + 1
            context = text.splitlines()[line - 1]
            assert "call(" in context or "raw(" in context or "BASE" in context, f"{js.name}:{line}: {context.strip()}"


def test_detail_has_one_download_for_the_whole_game_and_the_files_folded():
    detail = (STATIC_DIR / "js" / "views" / "detail.js").read_text()
    api = (STATIC_DIR / "js" / "api.js").read_text()
    # One button, in the game's menu, never one per file row.
    assert detail.count("downloadButton(") == 2  # its call and its definition
    assert "game.files.length ? downloadButton(game, total) : null" in detail
    assert 'game.files.map((f) => h("tr", {}, h("td", {}, f.name), h("td", {}, bytes(f.size_bytes))))' in detail
    assert 'h("details", { class: "files" }' in detail and 'h("summary"' in detail
    # A single file downloads as itself; more than one as the service's zip of the game.
    assert "api.fileUrl(game.platform, game.id, only.name)" in detail
    assert "api.gameZipUrl(game.platform, game.id)" in detail
    assert "export const gameZipUrl = (platform, id) => gamesUrl([platform, id]);" in api
    assert 'export const fileUrl = (platform, id, name) => gamesUrl([platform, id, ...name.split("/")]);' in api


def test_the_mock_has_a_game_of_many_files_for_the_detail_page():
    from mock_server import games

    big = next(g for g in games() if g["id"] == "world.grand_theft_auto_vi")
    assert len(big["files"]) == 130
    assert sum(f["size_bytes"] for f in big["files"]) == 209_000_000_000


def test_the_stream_chooser_spins_while_it_asks_the_machines():
    detail = (STATIC_DIR / "js" / "views" / "detail.js").read_text()
    css = (STATIC_DIR / "style.css").read_text()
    assert 'h("span", { class: "spinner", "aria-hidden": "true" })' in detail
    assert 'spin, "Asking your machines…"' in detail
    assert ".spinner {" in css and ".machines .chip.asking::before" in css and "@keyframes spin" in css
