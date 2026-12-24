"""The browser player: the platform mapping, the plan route, the static page."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import zlib
from pathlib import Path

import pytest
from harness import CLIENT_TOKEN, serve

from gotg.contract import ENTRY_ID_RE
from gotg.saves import ATTR_RE
from gotg.service import play_page
from gotg.service.app import Config

RULES = Path(__file__).parents[2] / "src/gotg/indexer/rules.yaml"
CONFIG = Path(__file__).parents[2] / "config/controllers"


def test_every_mapped_platform_is_a_real_platform_shape():
    for slug, core in play_page.CORES.items():
        assert re.match(r"^[a-z0-9][a-z0-9_-]{0,15}$", slug)
        assert core.system and core.core and core.exts


def test_the_mapped_systems_that_the_indexer_knows_are_the_wasm_ones():
    rules = RULES.read_text()
    known = set(re.findall(r"platform: (\w+)", rules))
    # Everything the indexer emits is either mapped or sent to the launcher; the
    # heavy ones are deliberately not mapped.
    for slug in ("gamecube",):
        assert slug in known and slug not in play_page.CORES
    for slug in ("nes", "snes", "gb", "gba", "genesis", "n64"):
        assert slug in known and slug in play_page.CORES
    assert play_page.CORES["gb"].system == play_page.CORES["gbc"].system


def test_every_platform_the_indexer_emits_is_browser_played_or_unsupported():
    from gotg.indexer.plan import DAT_DIR_PLATFORM, EXT_PLATFORM

    emitted = set(re.findall(r"platform: (\w+)", RULES.read_text()))
    emitted |= {platform for platform, _ in DAT_DIR_PLATFORM.values()} | set(EXT_PLATFORM.values())
    unplaced = emitted - set(play_page.CORES) - set(play_page.UNSUPPORTED)
    assert not unplaced, f"decide browser or unsupported for: {sorted(unplaced)}"
    assert {"gamecube", "wiiu", "switch", "ps2"} <= set(play_page.UNSUPPORTED)
    assert not set(play_page.CORES) & set(play_page.UNSUPPORTED)


def test_unsupported_systems_get_the_launcher_and_a_reason():
    plan = play_page.play_plan("switch", "usa.x")
    assert plan["mode"] == "nix" and plan["unsupported"] is True
    assert "browser" in plan["reason"] and plan["nix"] == "nix run gotg#switch.usa.x"
    other = play_page.play_plan("dreamcast", "usa.x")
    assert other["mode"] == "nix" and other["unsupported"] is False and other["reason"]


def test_nix_packages_the_cores_from_the_same_file():
    systems = json.loads(play_page.SYSTEMS_FILE.read_text())
    assert set(systems) >= {"browser", "unsupported"}
    for slug, entry in systems["browser"].items():
        assert set(entry) <= {"system", "core", "exts", "note", "experimental", "stick_dpad"}, slug
        assert entry["core"] == play_page.CORES[slug].core
    nix = (Path(__file__).parents[2] / "nix/emulatorjs.nix").read_text()
    assert "../src/gotg/service/play_systems.json" in nix and "systems.browser" in nix


def test_gbc_is_a_platform_the_controller_config_names():
    assert "gbc" in (CONFIG / "gameboy.yaml").read_text()


def test_plan_for_a_browser_system():
    plan = play_page.play_plan("snes", "usa.super_metroid")
    assert plan["mode"] == "browser"
    assert plan["system"] == "snes"
    assert plan["nix"] == "nix run gotg#snes.usa.super_metroid"
    assert ATTR_RE.match(plan["save_attr"])
    assert plan["save_attr"] == "env-web-snes-usa_super_metroid"


def test_plan_for_a_launcher_system():
    plan = play_page.play_plan("gamecube", "usa.luigis_mansion")
    assert plan == {
        "platform": "gamecube",
        "id": "usa.luigis_mansion",
        "nix": "nix run gotg#gamecube.usa.luigis_mansion",
        "mode": "nix",
        "unsupported": True,
        "reason": play_page.UNSUPPORTED["gamecube"],
    }


def test_ds_games_play_in_the_browser_on_melonds():
    plan = play_page.play_plan("nds", "usa.chrono_trigger")
    assert plan["mode"] == "browser" and plan["system"] == "nds" and plan["core"] == "melonds"
    assert plan["experimental"] is True and ".nds" in plan["exts"]
    assert plan["save_attr"] == "env-web-nds-usa_chrono_trigger"


def test_a_ds_frame_is_two_stacked_screens_with_the_buttons_below_them():
    script = (Path(play_page.__file__).parent / "static/play/app.js").read_text()
    assert '$("game").dataset.system = plan.system;' in script
    assert '#game[data-system="nds"] { aspect-ratio: 2 / 3;' in play_page.STYLE
    # Upright on a touch screen the canvas stops short of the buttons' strip, so
    # they never cover the lower screen, the touchscreen; with a pad in hand it is all game.
    upright = "@media (orientation: portrait) and (pointer: coarse) {"
    portrait = play_page.STYLE.split(upright, 1)[1].split("\n}\n", 1)[0]
    assert 'body:not(.pad-in-hand) #game[data-system="nds"] .ejs_canvas { height: calc(100% - 290px); }' in portrait
    assert "(100vw - 2rem) * 1.5 + 290px" in portrait


@pytest.mark.parametrize(
    "platform,game_id", [("../x", "usa.a"), ("snes", "nodot"), ("SNES", "usa.a"), ("snes", "usa.a/b")]
)
def test_plan_refuses_names_that_are_not_catalog_shaped(platform, game_id):
    assert play_page.play_plan(platform, game_id) is None


@pytest.fixture
def served(tmp_path):
    ejs = tmp_path / "ejs"
    (ejs / "data").mkdir(parents=True)
    (ejs / "data" / "loader.js").write_text("// loader")
    (tmp_path / "secret.txt").write_text("nope")
    with serve(Config(token=CLIENT_TOKEN), ejs_dir=ejs) as s:
        yield s


def test_plan_route_needs_a_token(served):
    assert served.call("GET", "/play/plan/snes/usa.x", token=None)[0] == 401


def test_plan_route_answers(served):
    status, _, body = served.call("GET", "/play/plan/n64/usa.x")
    assert status == 200
    plan = json.loads(body)
    assert plan["mode"] == "browser" and plan["experimental"] is True
    assert json.loads(served.call("GET", "/play/plan/switch/usa.x")[2])["mode"] == "nix"
    assert served.call("GET", "/play/plan/n64/bad")[0] == 404
    assert served.call("POST", "/play/plan/n64/usa.x")[0] == 404


@pytest.fixture
def patched(tmp_path):
    patches = tmp_path / "patches"
    (patches / "gba").mkdir(parents=True)
    (patches / "gba" / "jpn.mother_3.english.ups").write_bytes(b"UPS1patch")
    (tmp_path / "secret.ups").write_bytes(b"nope")
    with serve(Config(token=CLIENT_TOKEN), play_patches_dir=patches) as s:
        yield s


def test_a_patch_variant_plays_in_the_browser_with_its_own_save(patched):
    plan = json.loads(patched.call("GET", "/play/plan/gba/jpn.mother_3?variant=english")[2])
    assert plan["mode"] == "browser" and plan["variant"] == "english"
    assert plan["patch"] == "/play/patch/gba/jpn.mother_3/english"
    assert plan["save_attr"] == "env-web-gba-jpn_mother_3-english"
    assert ATTR_RE.match(plan["save_attr"])
    assert plan["nix"] == "nix run gotg#gba.jpn.mother_3.english"
    plain = json.loads(patched.call("GET", "/play/plan/gba/jpn.mother_3")[2])
    assert "patch" not in plain and plain["save_attr"] == "env-web-gba-jpn_mother_3"


def test_a_variant_with_no_patch_stays_with_nix(patched):
    plan = json.loads(patched.call("GET", "/play/plan/gba/world.pokemon_emerald_version?variant=rogue")[2])
    assert plan["mode"] == "nix" and "rogue" in plan["reason"]
    assert plan["nix"] == "nix run gotg#gba.world.pokemon_emerald_version.rogue"
    assert patched.call("GET", "/play/plan/gba/jpn.mother_3?variant=../x")[0] == 404


def test_the_patch_is_served_to_a_signed_in_caller_only(patched):
    status, _, body = patched.call("GET", "/play/patch/gba/jpn.mother_3/english")
    assert status == 200 and body == b"UPS1patch"
    assert patched.call("GET", "/play/patch/gba/jpn.mother_3/english", token=None)[0] == 401
    for path in ("/play/patch/gba/jpn.mother_3/rogue", "/play/patch/gba/jpn.mother_3/..", "/play/patch/../secret"):
        assert patched.call("GET", path)[0] in (400, 404), path


def test_page_is_served_without_a_token_with_a_strict_policy(served):
    import http.client

    conn = http.client.HTTPConnection(served.url.removeprefix("http://"), timeout=10)
    conn.request("GET", "/play?platform=nes&id=usa.x")
    reply = conn.getresponse()
    reply.read()
    # Relative, so a path prefix in front of the service survives the redirect.
    assert (reply.status, reply.getheader("Location")) == (302, "play/?platform=nes&id=usa.x")
    for path in ("/play/", "/play/app.js", "/play/app.css"):
        status, headers, body = served.call(
            "GET", path + ("?platform=nes&id=usa.x" if path == "/play/" else ""), token=None
        )
        assert status == 200 and body
        assert "script-src 'self'" in headers["Content-Security-Policy"]
        assert "http" not in headers["Content-Security-Policy"]


def test_policy_allows_the_eval_that_emulatorjs_core_extraction_needs():
    # Every EmulatorJS core is a 7z; its extractor (compression/extract7z.js)
    # calls eval() in a blob worker that inherits this policy. Without
    # 'unsafe-eval' Chromium hangs at "Decompress Game Core" (seen in a browser).
    script_src = next(d for d in play_page.POLICY.split(";") if d.strip().startswith("script-src"))
    assert "'unsafe-eval'" in script_src and "'wasm-unsafe-eval'" in script_src
    assert "http" not in play_page.POLICY


def test_script_saves_through_emulatorjs_events_that_exist():
    # EmulatorJS 4.2.3 has no EJS_onSaveUpdate; battery saves arrive on the
    # emulator's "saveSaveFiles" event, the only one still firing on unload.
    script = play_page.routes()["play/app.js"][0].decode()
    assert "EJS_onSaveUpdate" not in script
    assert 'on("saveSaveFiles"' in script
    assert "plan.core" in script


def test_player_runs_on_the_session_cookie_and_offers_sign_in():
    # No token is required up front: same-origin fetches carry a signed-in
    # browser's cookie, and only a 401 asks for sign-in (link) or a token.
    script = play_page.routes()["play/app.js"][0].decode()
    page = play_page.routes()["play/"][0].decode()
    assert "if (!token)" not in script
    assert '(token ? { Authorization: "Bearer " + token } : {})' in script
    assert 'at("/auth/login?next=") + encodeURIComponent(location.pathname + location.search)' in script
    assert 'sessionStorage.getItem("gotg.bearer")' in script  # a token pasted in the web UI carries over
    assert 'id="sso"' in page


def test_policy_adds_only_the_origins_of_http_byte_hosts():
    connect = lambda hosts: next(d for d in play_page.policy(hosts).split(";") if "connect-src" in d)  # noqa: E731
    assert play_page.policy([]) == play_page.POLICY
    assert "https://files.example:45581 " in connect(["https://files.example:45581/some/path"])
    assert "http://100.70.0.1:30780 " in connect(["http://100.70.0.1:30780"])
    assert "https://files.example:* " in connect(["https://files.example:*"])
    for junk in ("javascript:alert(1)", "https://evil.test; script-src *", "ftp://x.test", "https://", "https://*"):
        assert play_page.policy([junk]) == play_page.POLICY, junk


def test_page_policy_allows_the_advertised_byte_host(tmp_path):
    config = Config(token=CLIENT_TOKEN, files_url="https://files.example:45581")
    with serve(config) as s:
        _, headers, _ = s.call("GET", "/play/?platform=nes&id=usa.x", token=None)
    assert "connect-src 'self' https://files.example:45581 " in headers["Content-Security-Policy"]


def test_page_policy_allows_a_portless_byte_host_on_any_port(tmp_path):
    # gotg-api serves the page; the tunnel's port file lives on gotg-library.
    config = Config(token=CLIENT_TOKEN, files_url="https://files.example")
    with serve(config) as s:
        _, headers, _ = s.call("GET", "/play/?platform=nes&id=usa.x", token=None)
    assert "connect-src 'self' https://files.example:* " in headers["Content-Security-Policy"]


def test_page_policy_keeps_the_port_read_from_a_port_file(tmp_path):
    port_file = tmp_path / "forwarded_port"
    port_file.write_text("52695\n")
    config = Config(token=CLIENT_TOKEN, files_url="https://files.example", files_port_file=str(port_file))
    with serve(config) as s:
        _, headers, _ = s.call("GET", "/play/?platform=nes&id=usa.x", token=None)
    assert "connect-src 'self' https://files.example:52695 " in headers["Content-Security-Policy"]


def test_script_fetches_the_rom_from_the_catalogs_byte_hosts():
    # The byte-host fetch is shared with the library's "Download for offline" (offline.js).
    script = play_page.routes()["play/offline.js"][0].decode()
    assert "byteHosts" in play_page.routes()["play/app.js"][0].decode()
    assert "catalog.files_urls" in play_page.routes()["play/app.js"][0].decode()
    assert '"/auth/bearer"' in script  # a cookie session's bearer for a cross-origin host
    assert 'credentials: base ? "omit"' in script  # this site's cookie never goes to a byte host


def test_player_reaches_the_service_through_its_base_only():
    script = play_page.routes()["play/app.js"][0].decode()
    page = play_page.routes()["play/"][0].decode()
    assert "const BASE = location.pathname.replace(" in script
    for match in re.finditer(r"""["'`](/(?:catalog|games|saves|art|auth|play)\b[^"'`]*)""", script):
        context = script.splitlines()[script[: match.start()].count("\n")]
        # "/games/..." is built into `path` first, then fetched as at(path) or base + path.
        assert "at(" in context or "const path = " in context, context.strip()
    assert 'src="app.js"' in page and 'href="app.css"' in page and 'href="/' not in page


def test_script_uses_the_saves_api_with_parent_and_pull_first():
    script = play_page.routes()["play/app.js"][0].decode()
    shared = play_page.routes()["play/offline.js"][0].decode()
    assert "X-Gotg-Parent" in script and "/saves/" in script and "/games/" in shared
    assert '"X-Gotg-Parent": row.parent' in shared  # a device save pushes on the generation it came from
    # The save is settled (pulled, or the device's kept, or chosen) before the ROM is fetched.
    assert script.index("files = await startingSave()") < script.index("await romBlob(rom)")


def test_ejs_assets_are_served_from_the_directory_only(served):
    assert served.call("GET", "/play/ejs/data/loader.js", token=None)[2] == b"// loader"
    for bad in ("/play/ejs/../secret.txt", "/play/ejs/%2e%2e/secret.txt", "/play/ejs/data", "/play/ejs/nothing.js"):
        assert served.call("GET", bad, token=None)[0] == 404


def test_without_an_ejs_directory_the_assets_say_so():
    with serve(Config(token=CLIENT_TOKEN)) as s:
        status, _, body = s.call("GET", "/play/ejs/data/loader.js", token=None)
        assert status == 404 and b"browser-play" in body


def test_admin_listener_has_no_player():
    with serve(Config(token=CLIENT_TOKEN, admin_token="a" * 20), listener="admin") as s:
        assert s.call("GET", "/play/", token=None)[0] == 404


def test_player_names_the_control_scheme_and_follows_a_phone_turned_sideways():
    script = (Path(play_page.__file__).parent / "static/play/app.js").read_text()
    # EmulatorJS would guess the system from the core, and genesis_plus_gx is
    # listed under the Master System first: no Start button for Genesis games.
    assert "window.EJS_controlScheme = plan.system;" in script
    assert {"genesis": "segaMD"}.items() <= {p: c.system for p, c in play_page.CORES.items()}.items()
    # On-screen buttons on any touch screen, not just phone-looking user agents.
    assert '"virtual-gamepad"] = "enabled"' in script
    # Sideways on a touch screen: the game is the whole viewport, then fullscreen.
    assert "@media (orientation: landscape) and (pointer: coarse)" in play_page.STYLE
    assert "body.playing #game" in play_page.STYLE
    assert 'requestFullscreen({ navigationUI: "hide" })' in script


def test_a_connected_pad_hides_the_on_screen_buttons_without_turning_them_off():
    script = (Path(play_page.__file__).parent / "static/play/app.js").read_text()
    assert 'window.addEventListener("gamepadconnected", fit)' in script
    assert 'window.addEventListener("gamepaddisconnected", fit)' in script
    assert 'classList.toggle("pad-in-hand"' in script and "followPads();" in script
    # Hidden by a class, never through the setting, so they come back when the pad goes.
    assert "changeSettingOption" not in script and "toggleVirtualGamepad" not in script
    assert "body.pad-in-hand .ejs_virtualGamepad_parent { display: none !important; }" in play_page.STYLE


def test_the_stick_drives_the_dpad_only_where_games_read_nothing_else():
    stick = {slug for slug, core in play_page.CORES.items() if core.stick_dpad}
    assert stick == {"nes", "snes", "gb", "gbc", "gba", "genesis", "psx", "nds"}
    # N64 games read the stick as a stick.
    assert play_page.play_plan("n64", "usa.x")["stick_dpad"] is False
    assert play_page.play_plan("nes", "usa.x")["stick_dpad"] is True


def test_the_stick_script_loads_before_the_player_and_before_emulatorjs(served):
    page = play_page.routes()["play/"][0].decode()
    assert page.index('src="stick.js"') < page.index('src="app.js"')
    status, headers, body = served.call("GET", "/play/stick.js", token=None)
    assert status == 200 and headers["Content-Type"].startswith("text/javascript") and b"GotgStick" in body
    script = play_page.routes()["play/app.js"][0].decode()
    assert script.index("GotgStick.install(navigator)") < script.index('"/play/ejs/data/loader.js"')
    assert "if (plan.stick_dpad && window.GotgStick)" in script


STICK_DRIVER = """
globalThis.window = globalThis;
require(process.argv[2]);
const button = (pressed) => ({ pressed, touched: pressed, value: pressed ? 1 : 0 });
let axes = [0, 0, 0, 0];
let dpad = [false, false, false, false];
const pad = (mapping) => ({
  id: "pad", index: 0, connected: true, mapping, timestamp: 1, axes,
  buttons: Array.from({ length: 17 }, (_, i) => button(i >= 12 && i <= 15 && dpad[i - 12])),
});
let mapping = "standard";
const nav = { getGamepads: () => [pad(mapping), null] };
window.GotgStick.install(nav);
const held = () => [12, 13, 14, 15].filter((i) => nav.getGamepads()[0].buttons[i].pressed);
const out = {};
const at = (name, x, y) => { axes = [x, y, 0, 0]; out[name] = held(); };
at("rest", 0, 0);
at("up", 0, -0.9);
at("right", 0.9, 0);
at("diagonal", -0.7, 0.7);
at("small", 0.3, 0);
at("pressed", 0.55, 0);
at("still held above release", 0.45, 0);
at("released", 0.35, 0);
at("not yet pressed", 0.45, 0);
axes = [0, 0, 0.9, 0.9]; out["right stick ignored"] = held();
axes = [0, 0, 0, 0]; dpad = [false, true, false, false]; out["real dpad kept"] = held();
axes = [0.9, 0, 0, 0]; out["both"] = held(); dpad = [false, false, false, false];
mapping = ""; out["unknown layout untouched"] = held();
out["null kept"] = nav.getGamepads()[1];
console.log(JSON.stringify(out));
"""


@pytest.mark.skipif(not shutil.which("node"), reason="needs node (the python-tests check has it)")
def test_the_stick_presses_the_dpad_with_a_little_hysteresis(tmp_path):
    driver = tmp_path / "driver.js"
    driver.write_text(STICK_DRIVER)
    stick = Path(play_page.__file__).parent / "static/play/stick.js"
    run = subprocess.run(["node", str(driver), str(stick)], capture_output=True, text=True, check=True)
    assert json.loads(run.stdout) == {
        "rest": [],
        "up": [12],
        "right": [15],
        "diagonal": [13, 14],
        "small": [],
        "pressed": [15],
        "still held above release": [15],
        "released": [],
        "not yet pressed": [],
        "right stick ignored": [],
        "real dpad kept": [13],
        "both": [13, 15],
        "unknown layout untouched": [],
        "null kept": None,
    }


def test_a_swipe_up_from_the_bottom_edge_brings_the_menu_bar_back():
    script = (Path(play_page.__file__).parent / "static/play/app.js").read_text()
    assert "followMenuSwipes();" in script
    # EmulatorJS 4.2.3's own menu API; the bar's hidden class is how it is read.
    assert "emu.menu.open()" in script and "emu.menu.close()" in script
    assert '"ejs_menu_bar_hidden"' in script
    # Swipes that start on the on-screen buttons stay theirs.
    assert ".ejs_virtualGamepad_parent" in script


def test_the_menu_button_is_a_full_tap_target_clear_of_the_notch():
    style = play_page.STYLE
    assert "#game .ejs_virtualGamepad_open {" in style
    assert "env(safe-area-inset-top)" in style and "env(safe-area-inset-right)" in style
    assert "padding: 10px; box-sizing: content-box" in style


SWIPE_DRIVER = """
const src = require("fs").readFileSync(process.argv[2], "utf8");
const verdict = new Function(src.match(/const EDGE_PX[\\s\\S]*?\\n  }\\n/)[0] + "return swipeVerdict;")();
const swipe = (x0, y0, x1, y1, open) => verdict({ x: x0, y: y0 }, { x: x1, y: y1 }, 400, open);
console.log(JSON.stringify({
  "up from the edge": swipe(100, 390, 105, 300, false),
  "up from mid-screen": swipe(100, 300, 100, 200, false),
  "up with the bar open": swipe(100, 390, 100, 300, true),
  "too short": swipe(100, 390, 100, 370, false),
  "sideways": swipe(100, 390, 220, 340, false),
  "down with the bar open": swipe(100, 200, 100, 300, true),
  "down with the bar hidden": swipe(100, 200, 100, 300, false),
}));
"""


@pytest.mark.skipif(not shutil.which("node"), reason="needs node (the python-tests check has it)")
def test_only_a_swipe_up_from_the_bottom_edge_opens_and_a_swipe_down_closes(tmp_path):
    driver = tmp_path / "driver.js"
    driver.write_text(SWIPE_DRIVER)
    script = Path(play_page.__file__).parent / "static/play/app.js"
    run = subprocess.run(["node", str(driver), str(script)], capture_output=True, text=True, check=True)
    assert json.loads(run.stdout) == {
        "up from the edge": "open",
        "up from mid-screen": None,
        "up with the bar open": None,
        "too short": None,
        "sideways": None,
        "down with the bar open": "close",
        "down with the bar hidden": None,
    }


def _ups(source: bytes, target: bytes) -> bytes:
    """A UPS patch from source to target, as byuu's tool writes one."""

    def number(n: int) -> bytes:
        out = bytearray()
        while True:
            x = n & 0x7F
            n >>= 7
            if n == 0:
                return bytes(out + bytes([0x80 | x]))
            out.append(x)
            n -= 1

    body = bytearray(b"UPS1" + number(len(source)) + number(len(target)))
    i = last = 0
    while i < len(target):
        a = source[i] if i < len(source) else 0
        if a == target[i]:
            i += 1
            continue
        body += number(i - last)
        while i < len(target) and (source[i] if i < len(source) else 0) != target[i]:
            body.append((source[i] if i < len(source) else 0) ^ target[i])
            i += 1
        body.append(0)
        i += 1
        last = i
    body += zlib.crc32(source).to_bytes(4, "little") + zlib.crc32(target).to_bytes(4, "little")
    return bytes(body + zlib.crc32(body).to_bytes(4, "little"))


PATCH_DRIVER = """
const [, , script, dir] = process.argv;
const fs = require("fs");
const { patched } = require(script);
const read = (n) => new Uint8Array(fs.readFileSync(dir + "/" + n));
(async () => {
  const out = {};
  for (const rom of ["plain.gba", "zipped.zip", "stored.zip", "wrong.gba"]) {
    try {
      const bytes = await patched(read(rom), read("patch.ups"), [".gba", ".zip", ".7z"]);
      out[rom] = Buffer.from(bytes).equals(Buffer.from(read("target.gba"))) ? "ok" : "differs";
    } catch (e) { out[rom] = e.message; }
  }
  console.log(JSON.stringify(out));
})();
"""


@pytest.mark.skipif(not shutil.which("node"), reason="needs node (the python-tests check has it)")
def test_the_page_unzips_the_rom_and_applies_a_ups_patch(tmp_path):
    import random
    import zipfile

    rng = random.Random(3)
    source = bytes(rng.randrange(256) for _ in range(70_000))
    target = bytearray(source + bytes(rng.randrange(256) for _ in range(5_000)))
    for at in (0, 17, 18, 19, 40_000, 69_999):
        target[at] ^= 0x5A
    (tmp_path / "plain.gba").write_bytes(source)
    (tmp_path / "target.gba").write_bytes(target)
    (tmp_path / "patch.ups").write_bytes(_ups(source, bytes(target)))
    (tmp_path / "wrong.gba").write_bytes(source[:-1] + b"\0")
    for name, method in (("zipped.zip", zipfile.ZIP_DEFLATED), ("stored.zip", zipfile.ZIP_STORED)):
        with zipfile.ZipFile(tmp_path / name, "w", method) as z:
            z.writestr("readme.txt", "not this one")
            z.writestr("Mother 3 (Japan).gba", source)
    driver = tmp_path / "driver.js"
    driver.write_text(PATCH_DRIVER)
    script = Path(play_page.__file__).parent / "static/play/patch.js"
    run = subprocess.run(["node", str(driver), str(script), str(tmp_path)], capture_output=True, text=True, check=True)
    said = json.loads(run.stdout)
    want = f"{zlib.crc32(source):08x}"
    assert said == {
        "plain.gba": "ok",
        "zipped.zip": "ok",
        "stored.zip": "ok",
        "wrong.gba": f"this patch needs the ROM with CRC32 {want}; the catalog's is not it",
    }


def test_the_page_loads_the_patcher_before_the_player():
    page = play_page.PAGE
    assert page.index('src="patch.js"') < page.index('src="app.js"')
    assert "play/patch.js" in play_page.routes()


@pytest.fixture
def built(tmp_path):
    roms = tmp_path / "roms"
    (roms / "gba").mkdir(parents=True)
    (roms / "gba" / "world.pokemon_emerald_version.rogue.gba").write_bytes(b"ROGUE-ROM")
    (tmp_path / "secret.gba").write_bytes(b"nope")
    with serve(Config(token=CLIENT_TOKEN), play_roms_dir=roms) as s:
        yield s


def test_a_built_variant_plays_in_the_browser_from_the_service(built):
    import hashlib

    plan = json.loads(built.call("GET", "/play/plan/gba/world.pokemon_emerald_version?variant=rogue")[2])
    assert plan["mode"] == "browser" and plan["variant"] == "rogue" and "patch" not in plan
    assert plan["rom"] == {
        "name": "world.pokemon_emerald_version.rogue.gba",
        "url": "/play/rom/gba/world.pokemon_emerald_version/rogue",
        "sha256": hashlib.sha256(b"ROGUE-ROM").hexdigest(),
        "size_bytes": len(b"ROGUE-ROM"),
    }
    assert plan["save_attr"] == "env-web-gba-world_pokemon_emerald_version-rogue"
    plain = json.loads(built.call("GET", "/play/plan/gba/world.pokemon_emerald_version")[2])
    assert "rom" not in plain and plain["save_attr"] == "env-web-gba-world_pokemon_emerald_version"


def test_the_built_rom_is_served_to_a_signed_in_caller_only(built):
    status, headers, body = built.call("GET", "/play/rom/gba/world.pokemon_emerald_version/rogue")
    assert status == 200 and body == b"ROGUE-ROM"
    assert built.call("GET", "/play/rom/gba/world.pokemon_emerald_version/rogue", token=None)[0] == 401
    for path in (
        "/play/rom/gba/world.pokemon_emerald_version/english",
        "/play/rom/gba/world.pokemon_emerald_version/..",
        "/play/rom/../secret",
        "/play/rom/nes/world.pokemon_emerald_version/rogue",
    ):
        assert built.call("GET", path)[0] in (400, 404), path


def test_a_built_variant_without_a_roms_dir_stays_with_nix():
    plan = play_page.play_plan("gba", "world.pokemon_emerald_version", "rogue")
    assert plan["mode"] == "nix"


def test_nix_gathers_built_roms_by_platform_and_variant():
    root = Path(__file__).parents[2] / "src/client/env/roms"
    for platform in (p for p in root.iterdir() if p.is_dir()):
        assert platform.name in play_page.CORES, platform
        for rom in platform.glob("*.nix"):
            game_id, _, variant = rom.stem.rpartition(".")
            assert ENTRY_ID_RE.match(game_id) and play_page.VARIANT_RE.match(variant), rom
            assert (Path(__file__).parents[2] / f"src/client/env/games/{platform.name}/{rom.name}").is_file(), rom


def test_the_zipped_build_is_preferred(tmp_path):
    (tmp_path / "gba").mkdir()
    (tmp_path / "gba" / "world.x.rogue.gba").write_bytes(b"bare")
    (tmp_path / "gba" / "world.x.rogue.zip").write_bytes(b"PK")
    plan = play_page.play_plan("gba", "world.x", "rogue", roms_dir=tmp_path)
    assert plan["rom"]["name"] == "world.x.rogue.zip" and plan["rom"]["size_bytes"] == 2
