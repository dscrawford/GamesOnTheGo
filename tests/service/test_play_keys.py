"""The browser player's keyboard: one table, complete for every system, with nothing a browser keeps."""

from __future__ import annotations

import json
import shutil
import subprocess

import pytest
from harness import CLIENT_TOKEN, serve

from gotg.service import play_page, web_install
from gotg.service.app import Config

# Control ids each EmulatorJS 4.2.3 scheme lists (createControlSettingMenu); segaMD and psx
# get its generic list, so theirs are what genesis_plus_gx and pcsx_rearmed read.
USED = {
    "gb": {0, 2, 3, 4, 5, 6, 7, 8},
    "nes": {0, 2, 3, 4, 5, 6, 7, 8, 10},  # 10: nestopia's disk swap
    "gba": {0, 2, 3, 4, 5, 6, 7, 8, 10, 11},
    "snes": {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11},
    "nds": {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 14},
    "n64": {0, 1, 3, 4, 5, 6, 7, 10, 11, 12, *range(16, 24)},
    "segaMD": {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11},
    "psx": set(range(24)),
}
HOTKEYS = {24, 25}

# EmulatorJS's keyMap names (emulator.js initControlVars), the only names it binds.
EJS_NAMES = (
    {chr(c) for c in range(ord("a"), ord("z") + 1)}
    | {str(d) for d in range(10)}
    | {f"f{n}" for n in range(1, 13)}
    | {"backspace", "tab", "enter", "shift", "ctrl", "alt", "escape", "space", "caps lock", "pause/break"}
    | {"up arrow", "down arrow", "left arrow", "right arrow", "left window key", "right window key", "select key"}
    | {"num lock", "scroll lock", "insert", "delete", "home", "end", "page up", "page down"}
)
# Keys the browser, the OS or the page keep (Tab focus, Escape fullscreen, F5 reload,
# Ctrl+W, five Shifts for Sticky Keys); docs/browser-play.md "Keyboard" has the list.
RESERVED = {
    "tab",
    "escape",
    "f1",
    "f3",
    "f5",
    "f6",
    "f7",
    "f11",
    "f12",
    "ctrl",
    "alt",
    "shift",
    "left window key",
    "right window key",
    "select key",
    "caps lock",
    "num lock",
    "scroll lock",
    "pause/break",
}


def ids(rows) -> list[int]:
    return [one for _, id_ in rows for one in (id_ if isinstance(id_, list) else [id_])]


def key_map(system: str) -> dict[int, str]:
    entry = play_page.KEYS["systems"][system]
    rows = entry["controls"] + play_page.KEYS["hotkeys"]
    return {i: entry.get("keys", {}).get(str(i), play_page.KEYS["keys"][str(i)]) for i in ids(rows)}


@pytest.mark.parametrize("system", sorted({core.system for core in play_page.CORES.values()}))
def test_every_browser_system_has_a_complete_keyboard_with_nothing_twice_or_reserved(system):
    assert system in play_page.KEYS["systems"], f"{system} plays in a browser with EmulatorJS's stock keys"
    keys = key_map(system)
    assert set(keys) == USED[system] | HOTKEYS, "a control the core reads is unbound, or one it ignores is listed"
    assert all(keys.values()), "an empty key"
    doubled = sorted({k for k in keys.values() if list(keys.values()).count(k) > 1})
    assert not doubled, f"one key for two controls: {doubled}"
    assert set(keys.values()) <= EJS_NAMES, "a key name EmulatorJS does not know binds nothing"
    assert not set(keys.values()) & RESERVED


def test_one_scheme_learned_once():
    # The face buttons sit where they sit on the pad, on IJKL; whatever moves you is WASD.
    for system in play_page.KEYS["systems"]:
        keys = key_map(system)
        assert {i: keys[i] for i in (0, 1, 8, 9) if i in keys} == {
            i: k for i, k in {0: "k", 1: "j", 8: "l", 9: "i"}.items() if i in keys
        }, system
        assert (keys[2] if 2 in keys else "backspace", keys[3]) == ("backspace", "enter"), system
        moves = (19, 17, 18, 16) if system == "n64" else (4, 6, 5, 7)
        assert [keys[i] for i in moves] == ["w", "a", "s", "d"], system
    assert {play_page.KEYS["systems"]["psx"]["controls"][i][0] for i in range(1, 5)} == {
        "Cross",
        "Circle",
        "Square",
        "Triangle",
    }


@pytest.fixture
def served():
    with serve(Config(token=CLIENT_TOKEN)) as s:
        yield s


def test_the_page_loads_the_key_table_before_the_player(served):
    page = play_page.routes()["play/"][0].decode()
    assert page.index('src="keys.js"') < page.index('src="app.js"')
    assert '<details id="keys" open hidden>' in page
    status, headers, body = served.call("GET", "/play/keys.js", token=None)
    assert status == 200 and headers["Content-Type"].startswith("text/javascript")
    assert (
        b"__GOTG_KEYS__" not in body and json.dumps(play_page.KEYS["hotkeys"], separators=(",", ":")).encode() in body
    )
    # Offline, the page opens from the worker's cache: the table has to be in it.
    assert "play/keys.js" in web_install.PLAY_SHELL
    script = play_page.routes()["play/app.js"][0].decode()
    assert script.index("window.EJS_defaultControls = controls") < script.index('"/play/ejs/data/loader.js"')
    assert script.index("window.EJS_gameName =") < script.index("keys.adopt(")


DRIVER = """
globalThis.window = globalThis;
require(process.argv[2]);
const K = window.GotgKeys;
const store = (entries) => {
  const map = new Map(Object.entries(entries));
  return { get length() { return map.size; }, key: (i) => [...map.keys()][i] ?? null,
           getItem: (k) => map.get(k) ?? null, setItem: (k, v) => map.set(k, v), dump: () => Object.fromEntries(map) };
};
const saved = (first) =>
  JSON.stringify({ controlSettings: { 0: first, 1: {}, 2: {}, 3: {} }, settings: { a: 1 }, cheats: [] });
// EmulatorJS 4.2.3 saves keyCodes: its stock map for a GBA game, as a volume change left it.
const stock = {
  0: { value: 88, value2: "BUTTON_2" }, 2: { value: 86, value2: "SELECT" }, 3: { value: 13, value2: "START" },
  4: { value: 38, value2: "DPAD_UP" }, 5: { value: 40 }, 6: { value: 37 }, 7: { value: 39 },
  8: { value: 90, value2: "BUTTON_1" },
  10: { value: 81 }, 11: { value: 69 }, 24: { value: 49 }, 25: { value: 50 }, 26: { value: 51 }, 27: {} };
const rebound = { ...stock, 0: { value: 75, value2: "BUTTON_2" } };
const cleared = { 0: { value: 0 }, 8: { value: 0 } };
const s = store({
  "ejs-1-gba-usa.metroid_fusion-settings": saved(stock),
  "ejs-1-gba-usa.zelda-settings": saved(rebound),
  "ejs-1-gba-usa.golden_sun-settings": saved(cleared),
  "ejs-1-gba-usa.metroid_fusion.hack-settings": saved(stock),
  "ejs-settings": "{}",
});
const moved = ["usa.metroid_fusion", "usa.zelda", "usa.golden_sun"].map((g) => K.adopt(s, g, "gba"));
const again = K.adopt(s, "usa.metroid_fusion", "gba");
console.log(JSON.stringify({
  defaults: K.defaults("gba"), none: K.defaults("atari2600"),
  rows: K.rows("n64"), moved, again, after: s.dump(),
  codes: ["w", "enter", "backspace", "up arrow", "f2", "1", "space", "nope"].map(K.code),
}));
"""


@pytest.mark.skipif(not shutil.which("node"), reason="needs node (the python-tests check has it)")
def test_the_defaults_reach_emulatorjs_and_only_untouched_saved_keys_move(tmp_path):
    script = tmp_path / "keys.js"
    script.write_bytes(play_page.keys_script())
    driver = tmp_path / "driver.js"
    driver.write_text(DRIVER)
    out = json.loads(
        subprocess.run(["node", str(driver), str(script)], capture_output=True, text=True, check=True).stdout
    )

    first = out["defaults"]["0"]
    assert out["defaults"]["1"] == out["defaults"]["2"] == out["defaults"]["3"] == {}
    assert {i: first[str(i)]["value"] for i in key_map("gba")} == key_map("gba")
    assert first["0"] == {"value": "k", "value2": "BUTTON_2"} and first["12"] == {
        "value": "",
        "value2": "LEFT_BOTTOM_SHOULDER",
    }
    # The gamepad half is EmulatorJS's own, untouched.
    assert first["23"]["value2"] == "RIGHT_STICK_Y:-1" and "value2" not in first["24"]
    assert out["none"] is None

    assert out["moved"] == [1, 0, 0] and out["again"] == 0
    after = {k: json.loads(v) for k, v in out["after"].items()}
    fusion = after["ejs-1-gba-usa.metroid_fusion-settings"]
    assert fusion["controlSettings"]["0"]["0"] == {"value": 75, "value2": "BUTTON_2"}  # K, its pad button kept
    assert fusion["controlSettings"]["0"]["4"]["value"] == 87 and fusion["controlSettings"]["0"]["26"]["value"] == 0
    assert fusion["settings"] == {"a": 1}
    # A rebind, a deliberate Clear and another build's settings are left as they were.
    assert after["ejs-1-gba-usa.zelda-settings"]["controlSettings"]["0"]["8"]["value"] == 90
    assert after["ejs-1-gba-usa.golden_sun-settings"]["controlSettings"]["0"]["0"]["value"] == 0
    assert after["ejs-1-gba-usa.metroid_fusion.hack-settings"]["controlSettings"]["0"]["0"]["value"] == 88

    stick, a = out["rows"][0], out["rows"][1]
    assert stick == {"label": "Stick", "keys": ["W", "A", "S", "D"]} and a == {"label": "A", "keys": ["K"]}
    assert out["rows"][-2:] == [{"label": "Quick save", "keys": ["F2"]}, {"label": "Quick load", "keys": ["F4"]}]
    assert out["codes"] == [87, 13, 8, 38, 113, 49, 32, -1]
