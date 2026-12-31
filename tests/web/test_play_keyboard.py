"""The player's keyboard in a real browser: EJS_defaultControls and the Keys panel (skipped without playwright)."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path

import pytest

playwright = pytest.importorskip("playwright.sync_api")
from gb_rom import game_boy_rom  # noqa: E402
from mock_server import serve  # noqa: E402

ROM = game_boy_rom()
GAME = {
    "id": "usa.keys_demo",
    "platform": "gba",
    "handler": "mgba",
    "title": "Keys demo",
    "files": [{"name": "Keys demo.gba", "size_bytes": len(ROM), "sha256": hashlib.sha256(ROM).hexdigest()}],
}
# Stands in for EmulatorJS: what the page handed it, and nothing else.
LOADER = "window.GotgSawControls = window.EJS_defaultControls; window.GotgSawScheme = window.EJS_controlScheme;"


def _browsers_installed() -> bool:
    where = os.environ.get("PLAYWRIGHT_BROWSERS_PATH")
    return bool(where) and any(Path(where).glob("chromium*"))


pytestmark = pytest.mark.skipif(not _browsers_installed(), reason="no PLAYWRIGHT_BROWSERS_PATH with chromium")


@pytest.fixture(scope="module")
def browser():
    with playwright.sync_playwright() as p:
        b = p.chromium.launch()
        yield b
        b.close()


@pytest.fixture
def base():
    server = serve()
    yield f"http://127.0.0.1:{server.server_port}"
    server.shutdown()


def player(browser, base, **context_args):
    context = browser.new_context(**context_args)
    context.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
    page = context.new_page()
    page.set_default_timeout(10_000)
    page.route("**/catalog", lambda r: r.fulfill(json={"version": 2, "games": [GAME]}))
    page.route("**/games/gba/usa.keys_demo/**", lambda r: r.fulfill(body=ROM, content_type="application/octet-stream"))
    page.route("**/play/ejs/data/loader.js", lambda r: r.fulfill(body=LOADER, content_type="text/javascript"))
    page.goto(f"{base}/play/?platform=gba&id=usa.keys_demo")
    page.wait_for_function("window.GotgSawControls !== undefined")
    return page


def test_a_gba_game_gets_the_table_s_keys_and_lists_them(browser, base):
    page = player(browser, base)
    controls = page.evaluate("window.GotgSawControls")
    assert page.evaluate("window.GotgSawScheme") == "gba"
    first = controls["0"]
    assert {i: first[i]["value"] for i in ("0", "8", "10", "11", "2", "3", "4", "6")} == {
        "0": "k",
        "8": "l",
        "10": "q",
        "11": "e",
        "2": "backspace",
        "3": "enter",
        "4": "w",
        "6": "a",
    }
    assert first["0"]["value2"] == "BUTTON_2", "the gamepad half is EmulatorJS's own"
    assert controls["1"] == controls["2"] == controls["3"] == {}

    panel = page.locator("#keys")
    assert panel.is_visible() and panel.get_attribute("open") is not None
    lines = page.evaluate(
        """[...document.querySelectorAll('#keys dt')].map((dt) =>
             [dt.textContent, [...dt.nextElementSibling.querySelectorAll('kbd')].map((k) => k.textContent)])"""
    )
    assert lines[:3] == [["D-pad", ["W", "A", "S", "D"]], ["B", ["K"]], ["A", ["L"]]]
    assert ["Select", ["Backspace"]] in lines and ["Start", ["Enter"]] in lines and ["L", ["Q"]] in lines
    assert json.dumps(lines).count("Quick save") == 1


def test_a_touch_screen_plays_on_the_on_screen_buttons_and_gets_no_key_list(browser, base):
    page = player(browser, base, has_touch=True, is_mobile=True, viewport={"width": 390, "height": 844})
    assert page.evaluate("window.GotgSawControls")["0"]["0"]["value"] == "k"
    assert page.locator("#keys").is_hidden()
