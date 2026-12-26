"""Offline play in a real browser, against the real service and the real EmulatorJS.

Not collected by pytest (needs playwright and the emulatorjs build):

    GOTG_E2E_EJS=<nix build .#emulatorjs> GOTG_E2E_WEB=<nix build .#gotg-web> \\
    PLAYWRIGHT_BROWSERS_PATH=<browsers> PYTHONPATH=src:tests/service:tests/web \\
    python tests/web/e2e_offline.py [outdir]

One account plays a game once, in a plain tab, and the device keeps it; with
the browser offline the library opens on it, the game boots to a picture from
the device alone (the service sees no request at all), a save lands on the
device and survives the tab closing, and back online it syncs through the
store's parent rule -- including a conflict with a save another device made
meanwhile. Then a phone: touch controls and a Bluetooth pad. Then a second
account on the same browser, which sees none of the first one's games, and
clearing games and saves from "This device".
"""

from __future__ import annotations

import hashlib
import io
import json
import os
import sys
import tempfile
from pathlib import Path

from gb_rom import SRAM_MARK, game_boy_rom
from harness import eventually, world
from PIL import Image
from playwright.sync_api import expect, sync_playwright

from gotg.catalog import CatalogStore
from gotg.service import app as service_app
from gotg.service.app import Config
from gotg.service.artcache import ArtCache

# CI runners are several times slower than a desktop; every wait is on a real condition.
expect.set_options(timeout=20_000)

out = Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/offline-shots")
out.mkdir(parents=True, exist_ok=True)
EJS = Path(os.environ["GOTG_E2E_EJS"])
WEB = Path(os.environ["GOTG_E2E_WEB"])

PLATFORM, GAME = "gb", "usa.offline_demo"
ATTR = "env-web-gb-usa_offline_demo"


def drawn(png: bytes) -> int:
    """How many distinct colours a screenshot has: a blank canvas has one."""
    return len(Image.open(io.BytesIO(png)).convert("RGB").getcolors(1 << 20) or [])


def wait_for(predicate, timeout=30.0, what="condition"):
    """`eventually`, failing with what was awaited."""
    found = eventually(predicate, timeout, every=0.2)
    assert found, f"timed out waiting for {what}"
    return found


# Every request that reaches the service. set_offline does not stop everything
# (the browser's own worker update check, and a fetch the worker passes on), so
# while `airplane` is set every request is dropped unanswered, as a phone's radio
# would. Only three may have been tried: the worker update check, the library's
# "is the service back?" probe and the pages' "is there a new version?" (update.js),
# none of which carries a credential or fetches anything.
# The game, its emulator and its save must come from the device: zero requests.
hits: list[str] = []
airplane = False
ALLOWED_TRIES = {"GET /sw.js", "GET /healthz", "HEAD /play/update.js"}
_parse = service_app.Handler.parse_request


def _counted(self):
    ok = _parse(self)
    if ok and not self.headers.get("User-Agent", "").startswith("Python-urllib"):  # this script's own calls
        hits.append(f"{self.command} {self.path}")
        if airplane:
            self.close_connection = True
            return False
    return ok


def go_offline(context):
    global airplane
    context.set_offline(True)
    airplane = True
    hits.clear()


def go_online(context):
    global airplane
    airplane = False
    context.set_offline(False)


def asked_nothing(who):
    from_pages = [h for h in hits if h not in ALLOWED_TRIES]
    assert not from_pages, f"{who} asked the service for something while offline: {from_pages}"


service_app.Handler.parse_request = _counted

tmp = Path(tempfile.mkdtemp(prefix="gotg-offline-"))
rom = game_boy_rom()
(tmp / "library" / "release").mkdir(parents=True)
(tmp / "library" / "release" / f"{GAME}.gb").write_bytes(rom)
catalog = CatalogStore(db=tmp / "state" / "catalog.db", roots=[tmp / "library"])
catalog.upsert(PLATFORM, GAME, {
    "handler": "single_file", "title": "Offline Demo",
    "files": [{"name": f"{GAME}.gb", "path": str(tmp / "library" / "release" / f"{GAME}.gb"),
               "size_bytes": len(rom), "mtime": 1, "sha256": hashlib.sha256(rom).hexdigest()}],
})  # fmt: skip
(tmp / "art" / PLATFORM).mkdir(parents=True)
(tmp / "art" / PLATFORM / f"{GAME}.png").write_bytes((WEB / "icons" / "icon-512.png").read_bytes())

errors: list[str] = []


def harmless(error) -> bool:
    """EmulatorJS's own noise in this setting: it asks for a screen wake lock, which
    a headless browser refuses, and from a page on 127.0.0.1 it asks its CDN for a
    newer version, which the play page's CSP refuses (uncaught, in checkForUpdates)."""
    text, stack = str(error), getattr(error, "stack", "") or ""
    return "Wake Lock permission request denied" in text or ("Failed to fetch" in text and "checkForUpdates" in stack)


def watch(page):
    page.on("pageerror", lambda e: harmless(e) or errors.append(f"{page.url}: {e}\n{getattr(e, 'stack', '')}"))


def server_save(w, token):
    """The store's head for the game's save, as (generation hash, bundle files) or None."""
    status, headers, body = w.served.call("GET", f"/saves/{ATTR}", token=token)
    if status == 404:
        return None
    files = json.loads(body)["files"]
    return headers.get("X-Gotg-Hash"), files


def until(page, expression, timeout=15.0):
    """Polls `expression` in the page. Not wait_for_function: under the pages' CSP
    (no 'unsafe-eval' in /ui/) its string predicates are refused."""

    def ask():
        try:
            return page.evaluate(expression)
        except Exception as e:  # a navigation under way: ask the next page
            if "context was destroyed" in str(e) or "navigating" in str(e):
                return False
            raise

    wait_for(ask, timeout, expression)


def boot(page, shot):
    """Waits for the game's first frames and checks they are a picture, not a blank canvas."""
    until(page, "window.EJS_emulator && window.EJS_emulator.started", 60)
    canvas = page.locator("#game canvas").first
    expect(canvas).to_be_visible()
    colours = wait_for(lambda: (n := drawn(canvas.screenshot())) > 2 and n, 30, "a drawn frame")
    page.screenshot(path=out / shot)
    return colours


def signed_in(token):
    """A page signed in with a pasted token, as the web UI keeps one for the tab."""
    return f"sessionStorage.getItem('gotg.bearer') || sessionStorage.setItem('gotg.bearer', {token!r})"


def scribble(page, head):
    """Puts new battery RAM in the running core (as a game would), starting with `head`."""
    page.evaluate(
        """(head) => {
      const gm = window.EJS_emulator.gameManager;
      const ram = new Uint8Array(8192);
      ram.set(head);
      gm.FS.writeFile(gm.getSaveFilePath(), ram);
      gm.loadSaveFiles();
    }""",
        head,
    )


# Bytes to base64 in the page; a whole state is too many arguments for one fromCharCode.
B64 = (
    "(b) => { let s = ''; for (let i = 0; i < b.length; i += 8192)"
    " s += String.fromCharCode(...b.subarray(i, i + 8192)); return btoa(s); }"
)


def menu_button(page, name):
    """Presses one of EmulatorJS's bar buttons as a player would, opening the bar first."""
    page.evaluate("window.EJS_emulator.menu.open()")
    page.locator("#game .ejs_menu_button", has_text=name).click()


def record_loads(page):
    """Wraps the core's loadState to keep the bytes it was handed, as base64."""
    page.evaluate(
        """() => {
      const gm = window.EJS_emulator.gameManager;
      const load = gm.loadState.bind(gm);
      window.GotgLoaded = null;
      gm.loadState = (bytes) => { window.GotgLoaded = (B64)(bytes); return load(bytes); };
    }""".replace("B64", B64)
    )


def save_now(page, count):
    page.evaluate("window.EJS_emulator.gameManager.saveSaveFiles()")
    until(page, f"(window.GotgSaved || 0) >= {count}", 30)


with world(tmp / "world", config=Config(token="client-token", web_dir=str(WEB)), catalog=catalog,
           ejs_dir=EJS, art=ArtCache(tmp / "art")) as w, sync_playwright() as p:  # fmt: skip
    base = w.served.url
    alice, bob = w.token_for("alice"), w.token_for("bob")
    browser = p.chromium.launch(args=["--use-angle=swiftshader", "--enable-unsafe-swiftshader"])

    # --- 1. a desktop-sized window: play once, then everything offline -------------
    context = browser.new_context(viewport={"width": 1100, "height": 800})
    context.add_init_script(signed_in(alice))
    page = context.new_page()
    watch(page)
    page.goto(f"{base}/ui/")
    expect(page.locator(".tile").first).to_be_visible()
    until(page, "navigator.serviceWorker.controller !== null", 15)
    manifest = page.evaluate("fetch('manifest.webmanifest').then(r => r.json())")
    assert manifest["display"] == "standalone" and manifest["icons"], manifest

    page.goto(f"{base}/ui/#/game/{PLATFORM}/{GAME}")
    expect(page.locator("#kept")).to_have_count(0)
    expect(page.locator("#download-offline")).to_have_count(0)  # no per-game download
    page.screenshot(path=out / "1-game-before-play.png")
    page.locator("#play").click()
    boot(page, "2-playing-online.png")  # playing it is what keeps it
    page.goto(f"{base}/ui/#/game/{PLATFORM}/{GAME}")
    expect(page.locator("#kept")).to_contain_text("plays offline")
    page.goto(f"{base}/ui/#/")
    expect(page.locator(".tile.kept .kept-badge")).to_have_text("✓ On device")
    page.goto(f"{base}/ui/#/device")
    expect(page.locator("#kept-games tr[data-game]")).to_have_count(1)
    page.screenshot(path=out / "3-device-view-online.png")

    # Airplane mode. From here the service must see nothing.
    go_offline(context)
    page.goto(f"{base}/ui/")
    expect(page.locator("#offline-banner")).to_contain_text("alice played on this device")
    expect(page.locator("#offline-chip")).to_be_visible()
    expect(page.locator(".tile.kept img")).to_be_visible()  # the cover, from the device
    page.screenshot(path=out / "4-library-offline.png")
    page.locator(".tile.kept").click()
    expect(page.locator("#stream")).to_be_disabled()
    expect(page.locator("#stream")).to_contain_text("needs the network")
    page.screenshot(path=out / "5-game-offline.png")
    page.locator("#play").click()
    colours = boot(page, "6-playing-offline.png")
    # Online, the cartridge's first battery file was saved already; this is a new one.
    scribble(page, [SRAM_MARK, 0x55])
    save_now(page, 1)
    expect(page.locator("#status")).to_have_text("saved on this device, not synced yet")
    asked_nothing("the app")
    print(f"offline boot: {colours} colours, nothing fetched from the service")

    # The app closes and opens again, still offline: the save is on the device.
    page.close()
    page = context.new_page()
    watch(page)
    page.goto(f"{base}/ui/#/device")
    expect(page.locator('[data-save="unsynced"]')).to_have_text("saved on this device, not synced yet")
    page.screenshot(path=out / "7-unsynced-save.png")
    asked_nothing("the app")

    # Back online: the library pushes it, on the generation it came from (none yet).
    go_online(context)
    expect(page.locator("#offline-chip")).to_be_hidden(timeout=60000)  # it opens again by itself (probes every 5 s)

    # The one made offline, not the one the online play left behind.
    def offline_save_landed():
        found = server_save(w, alice)
        head = __import__("base64").b64decode(found[1]["save.srm"])[:2] if found else b""
        return found if head == bytes([SRAM_MARK, 0x55]) else None

    first = wait_for(offline_save_landed, 60, "the offline save on the server")
    # The tab redraws when its push is done. No reloads here: each one cut the push short.
    expect(page.locator('[data-save="synced"]')).to_have_text("synced", timeout=60000)

    # A conflict: offline, this device saves again; meanwhile another device pushes.
    go_offline(context)
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}")
    boot(page, "8-playing-offline-again.png")
    # The battery RAM changes (as a game's would): sevens, which the conflict below keeps.
    scribble(page, [7] * 8192)
    save_now(page, 1)
    other = json.dumps({"version": 1, "files": {"save.srm": "AQID"}}).encode()
    status, _, _ = w.served.call("PUT", f"/saves/{ATTR}", token=alice, body=other,
                          headers={"X-Gotg-Parent": first[0], "X-Gotg-Device": "deck"})  # fmt: skip
    assert status == 200, status
    deck = server_save(w, alice)[0]
    go_online(context)
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}")
    expect(page.locator("#conflict")).to_be_visible(timeout=60000)
    expect(page.locator("#conflict-text")).to_contain_text("not synced yet")
    page.screenshot(path=out / "9-conflict.png")
    assert server_save(w, alice)[0] == deck, "the other device's save was overwritten without asking"
    page.locator("#keep-mine").click()
    boot(page, "10-kept-mine.png")
    mine = server_save(w, alice)
    assert mine[0] != deck and __import__("base64").b64decode(mine[1]["save.srm"])[:2] == b"\x07\x07"

    # Load State: from the cloud by default, and only once the player says yes.
    page.screenshot(path=out / "10a-load-state-before.png")
    record_loads(page)
    earlier = page.evaluate(f"({B64})(window.EJS_emulator.gameManager.getState())")
    saved = page.evaluate("window.GotgSaved || 0")
    menu_button(page, "Save State")
    until(page, f"(window.GotgSaved || 0) > {saved}", 30)
    wait_for(lambda: (found := server_save(w, alice)) and "state.bin" in found[1], 30, "the state on the server")
    expect(page.locator("#status")).to_contain_text("synced", timeout=30000)
    # Meanwhile the Deck pushes the earlier moment: the cloud's state is that one now.
    head, bundle = server_save(w, alice)
    pushed = json.dumps({"version": 1, "files": {**bundle, "state.bin": earlier}}).encode()
    status, _, _ = w.served.call("PUT", f"/saves/{ATTR}", token=alice, body=pushed,
                          headers={"X-Gotg-Parent": head, "X-Gotg-Device": "deck"})  # fmt: skip
    assert status == 200, status
    menu_button(page, "Load State")
    expect(page.locator("#load-state")).to_be_visible()
    expect(page.locator("#load-state-text")).to_contain_text("from the cloud, last synced from deck")
    assert page.evaluate("window.EJS_emulator.paused"), "the game ran on behind the question"
    page.screenshot(path=out / "10b-load-state-asks.png")
    page.locator("#load-state-no").click()
    expect(page.locator("#load-state")).to_be_hidden()
    assert page.evaluate("window.GotgLoaded") is None, "Cancel loaded a state"
    assert not page.evaluate("window.EJS_emulator.paused"), "Cancel left the game paused"
    # Cancel took nothing of the Deck's: this game's next battery save still meets its conflict.
    deck_head = server_save(w, alice)[0]
    scribble(page, [SRAM_MARK, 0x66])
    save_now(page, page.evaluate("window.GotgSaved || 0") + 1)
    expect(page.locator("#conflict")).to_be_visible(timeout=30000)
    assert server_save(w, alice)[0] == deck_head, "after Cancel, the Deck's save was overwritten without asking"
    with page.expect_navigation():
        page.locator("#keep-server").click()
    boot(page, "10b2-kept-server.png")
    record_loads(page)
    # The Deck pushes once more while this game runs: Load is what takes that save.
    head, bundle = server_save(w, alice)
    deck_srm = __import__("base64").b64encode(bytes([SRAM_MARK, 0x88]) + bytes(8190)).decode()
    again = json.dumps({"version": 1, "files": {**bundle, "save.srm": deck_srm}}).encode()
    status, _, _ = w.served.call("PUT", f"/saves/{ATTR}", token=alice, body=again,
                          headers={"X-Gotg-Parent": head, "X-Gotg-Device": "deck"})  # fmt: skip
    assert status == 200, status
    menu_button(page, "Load State")
    expect(page.locator("#load-state-yes")).to_be_enabled()
    page.locator("#load-state-yes").click()
    until(page, "window.GotgLoaded !== null", 15)
    assert page.evaluate("window.GotgLoaded") == earlier, "loaded something other than the cloud's state"
    expect(page.locator("#status")).to_have_text("loaded the save state from the cloud")
    page.screenshot(path=out / "10c-load-state-loaded.png")
    # Loaded, the Deck's save is this game's: the next battery save builds on it.
    scribble(page, [SRAM_MARK, 0x77])
    save_now(page, page.evaluate("window.GotgSaved || 0") + 1)

    def built_on_deck():
        found = server_save(w, alice)
        head = __import__("base64").b64decode(found[1]["save.srm"])[:2] if found else b""
        return head == bytes([SRAM_MARK, 0x77])

    wait_for(built_on_deck, 30, "the save after Load on the server")
    expect(page.locator("#conflict")).to_be_hidden()

    # Offline, this device's state is the one, and the service is never asked.
    go_offline(context)
    saved = page.evaluate("window.GotgSaved || 0")
    menu_button(page, "Save State")
    until(page, f"(window.GotgSaved || 0) > {saved}", 30)
    here = page.evaluate(
        """async (attr) => {
      const off = window.GotgOffline;
      const row = await off.getSave((await off.offlineAccount()).account, attr);
      return (B64)(off.unpack(row.bundle)["state.bin"]);
    }""".replace("B64", B64),
        ATTR,
    )
    assert here != earlier
    page.evaluate("window.GotgLoaded = null")
    menu_button(page, "Load State")
    expect(page.locator("#load-state-text")).to_contain_text("kept on this device")
    expect(page.locator("#load-state-text")).to_contain_text("not synced yet")
    page.screenshot(path=out / "10d-load-state-offline.png")
    page.locator("#load-state-yes").click()
    until(page, "window.GotgLoaded !== null", 15)
    assert page.evaluate("window.GotgLoaded") == here, "offline, loaded something other than this device's state"
    asked_nothing("Load State")
    go_online(context)
    context.close()

    # --- 2. a phone: touch controls, then a Bluetooth pad ---------------------------------
    phone = browser.new_context(**p.devices["Pixel 7"])
    phone.add_init_script(signed_in(alice))
    page = phone.new_page()
    watch(page)
    page.goto(f"{base}/ui/#/game/{PLATFORM}/{GAME}")
    until(page, "navigator.serviceWorker.controller !== null", 15)
    page.locator("#play").tap()
    boot(page, "11-phone-playing-online.png")
    go_offline(phone)
    page.goto(f"{base}/ui/")
    expect(page.locator("#offline-banner")).to_be_visible()
    page.screenshot(path=out / "12-phone-library-offline.png")
    page.locator(".tile.kept").tap()
    page.locator("#play").tap()
    boot(page, "13-phone-playing-offline.png")
    # The on-screen buttons (the parent is an empty box; its buttons are what shows).
    pad = page.locator(".ejs_virtualGamepad_parent .ejs_virtualGamepad_button", has_text="A").first
    expect(pad).to_be_visible(timeout=30000)
    box = pad.bounding_box()
    page.touchscreen.tap(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)
    # A pad paired over Bluetooth is a Gamepad to the page: once it is in hand the on-screen buttons go.
    page.evaluate("""() => {
      const pad = { index: 0, id: "Bluetooth pad", mapping: "standard", connected: true, axes: [0, 0, 0, 0],
        buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0, touched: false })) };
      navigator.getGamepads = () => [pad, null, null, null];
      dispatchEvent(Object.assign(new Event("gamepadconnected"), { gamepad: pad }));
    }""")
    expect(page.locator("body.pad-in-hand")).to_have_count(1)
    expect(pad).to_be_hidden()
    page.screenshot(path=out / "14-phone-pad-in-hand.png")
    asked_nothing("the phone")
    go_online(phone)
    phone.close()

    # --- 3. another account on the same browser, then clearing this device ------------------
    shared = browser.new_context(viewport={"width": 1100, "height": 800})
    page = shared.new_page()
    watch(page)
    page.add_init_script(f"sessionStorage.setItem('gotg.bearer', {alice!r})")
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}")
    boot(page, "15-alice-plays.png")
    page.close()
    page = shared.new_page()
    watch(page)
    page.add_init_script(f"sessionStorage.setItem('gotg.bearer', {bob!r})")
    page.goto(f"{base}/ui/#/")
    expect(page.locator(".tile").first).to_be_visible()
    expect(page.locator(".tile.kept")).to_have_count(0)
    page.goto(f"{base}/ui/#/device")
    expect(page.locator("#nothing-kept")).to_be_visible()
    go_offline(shared)
    page.goto(f"{base}/ui/")
    expect(page.locator("#offline-banner")).to_contain_text("no game is on this device")
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}")
    expect(page.locator("#error")).to_contain_text("not on this device")
    page.screenshot(path=out / "16-other-account-offline.png")
    go_online(shared)
    page.close()

    # Alice clears what this device keeps: the games (and their files), then the saves.
    page = shared.new_page()
    watch(page)
    page.add_init_script(f"sessionStorage.setItem('gotg.bearer', {alice!r})")
    page.on("dialog", lambda d: d.accept())
    page.goto(f"{base}/ui/#/device")
    expect(page.locator("#kept-games tr[data-game]")).to_have_count(1)
    expect(page.locator("#kept-saves tr[data-save-attr]")).to_have_count(1)
    page.screenshot(path=out / "17-device-before-clearing.png")
    page.locator("#clear-games").click()
    expect(page.locator("#nothing-kept")).to_be_visible()
    page.locator("#clear-saves").click()
    expect(page.locator("#no-saves")).to_be_visible()
    page.screenshot(path=out / "18-device-cleared.png")
    left = page.evaluate("""async () => {
      const dir = await (await navigator.storage.getDirectory()).getDirectoryHandle("gotg-files", { create: true });
      const names = [];
      for await (const name of dir.keys()) names.push(name);
      return names;
    }""")
    assert left == [], f"clearing left game files on the device: {left}"
    go_offline(shared)
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}")
    expect(page.locator("#error")).to_contain_text("not on this device")
    shared.close()

    # --- 4. a deploy while the app is open ------------------------------------------------
    def deploy(revision):
        w.served.server.RequestHandlerClass.revision = revision

    def reloaded(page):
        return page.evaluate("window.GotgOpenedBefore === undefined")

    def network_back(context):
        """The phone's radio coming back: the pages look for a new version at once."""
        context.set_offline(True)
        context.set_offline(False)

    app = browser.new_context(**p.devices["Pixel 7"])
    app.add_init_script(signed_in(alice))
    page = app.new_page()
    watch(page)
    page.goto(f"{base}/ui/")
    expect(page.locator(".tile").first).to_be_visible()
    until(page, "navigator.serviceWorker.controller !== null", 15)
    page.wait_for_timeout(3500)  # past the check on open
    page.evaluate("window.GotgOpenedBefore = true")
    page.screenshot(path=out / "19-library-before-deploy.png")
    deploy("deploy-2")
    network_back(app)
    wait_for(lambda: reloaded(page) if page.locator(".tile").first.is_visible() else False, 30, "the library to reload")
    expect(page.locator("#update-app")).to_have_count(0)
    stamp = page.evaluate("fetch('../play/update.js').then((r) => r.text())")
    assert 'const LOADED = "deploy-2";' in stamp, "the reloaded library is not the new version"
    page.screenshot(path=out / "20-library-after-deploy.png")

    # A game is running: no reload, a chip; pressed, the game saves first.
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}")
    boot(page, "21-playing-before-deploy.png")
    page.wait_for_timeout(3500)
    page.evaluate("window.GotgOpenedBefore = true")
    deploy("deploy-3")
    network_back(app)
    expect(page.locator("#update-app")).to_be_visible(timeout=30000)
    page.wait_for_timeout(2000)
    assert not reloaded(page), "a running game was reloaded by a deploy"
    assert page.evaluate("window.EJS_emulator.started && !window.EJS_emulator.paused"), "the game stopped"
    page.screenshot(path=out / "22-playing-update-chip.png")
    scribble(page, [SRAM_MARK, 0x99])
    page.once("dialog", lambda d: d.accept())
    with page.expect_navigation():
        page.locator("#update-app").click()

    def chip_save_landed():
        found = server_save(w, alice)
        return found and __import__("base64").b64decode(found[1]["save.srm"])[:2] == bytes([SRAM_MARK, 0x99])

    wait_for(chip_save_landed, 30, "the save made by pressing Update on the server")
    boot(page, "23-playing-after-update.png")
    expect(page.locator("#update-app")).to_have_count(0)
    app.close()
    browser.close()

assert not errors, "page errors:\n" + "\n".join(errors)
print(f"offline e2e: ok, screenshots in {out}")
