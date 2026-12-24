"""Variants made on the server, played in a real browser against the real service and EmulatorJS.

Not collected by pytest (needs playwright and the emulatorjs build):

    GOTG_E2E_EJS=<nix build .#emulatorjs> GOTG_E2E_WEB=<nix build .#gotg-web> \\
    PLAYWRIGHT_BROWSERS_PATH=<browsers> PYTHONPATH=src:tests/service:tests/web \\
    python tests/web/e2e_built_variant.py [outdir]

The catalog holds the plain game. Its `built` variant is a different cartridge in
GOTG_PLAY_ROMS_DIR, as nix/play-roms.nix lays out Emerald's rogue; its `made`
variant is a recipe in GOTG_PLAY_RECIPES_DIR, as nix/play-recipes.nix writes Smash
Remix's, that makes it from another catalog game (a combo's `requires`). Each
boots from its own route (never the catalog's ROM), is kept, boots again offline
from the device, and saves under the variant's own attr.
"""

from __future__ import annotations

import hashlib
import io
import json
import os
import sys
import tempfile
from pathlib import Path

from gb_rom import game_boy_rom
from harness import eventually, world
from PIL import Image
from playwright.sync_api import expect, sync_playwright

from gotg.catalog import CatalogStore
from gotg.service import app as service_app
from gotg.service.app import Config

expect.set_options(timeout=20_000)

out = Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/built-variant-shots")
out.mkdir(parents=True, exist_ok=True)
EJS = Path(os.environ["GOTG_E2E_EJS"])
WEB = Path(os.environ["GOTG_E2E_WEB"])

PLATFORM, GAME, SOURCE = "gb", "usa.built_demo", "usa.built_source"

hits: list[str] = []
_parse = service_app.Handler.parse_request


def _counted(self):
    ok = _parse(self)
    if ok and not self.headers.get("User-Agent", "").startswith("Python-urllib"):
        hits.append(f"{self.command} {self.path}")
    return ok


service_app.Handler.parse_request = _counted


def drawn(png: bytes) -> int:
    return len(Image.open(io.BytesIO(png)).convert("RGB").getcolors(1 << 20) or [])


def until(page, expression, timeout=15.0):
    def ask():
        try:
            return page.evaluate(expression)
        except Exception as e:
            if "context was destroyed" in str(e) or "navigating" in str(e):
                return False
            raise

    assert eventually(ask, timeout, every=0.2), f"timed out waiting for {expression}"


def boot(page, shot):
    until(page, "window.EJS_emulator && window.EJS_emulator.started", 60)
    canvas = page.locator("#game canvas").first
    expect(canvas).to_be_visible()
    assert eventually(lambda: drawn(canvas.screenshot()) > 2, 30, every=0.2), "no drawn frame"
    page.screenshot(path=out / shot)


tmp = Path(tempfile.mkdtemp(prefix="gotg-built-"))
plain, built = game_boy_rom(b"PLAIN"), game_boy_rom(b"BUILT ON SERVER")
(tmp / "library" / "release").mkdir(parents=True)
catalog = CatalogStore(db=tmp / "state" / "catalog.db", roots=[tmp / "library"])
for game, rom in ((GAME, plain), (SOURCE, built)):
    (tmp / "library" / "release" / f"{game}.gb").write_bytes(rom)
    catalog.upsert(PLATFORM, game, {
        "handler": "single_file", "title": game,
        "files": [{"name": f"{game}.gb", "path": str(tmp / "library" / "release" / f"{game}.gb"),
                   "size_bytes": len(rom), "mtime": 1, "sha256": hashlib.sha256(rom).hexdigest()}],
    })  # fmt: skip
roms = tmp / "roms"
(roms / PLATFORM).mkdir(parents=True)
(roms / PLATFORM / f"{GAME}.built.gb").write_bytes(built)
recipes = tmp / "recipes"
(recipes / PLATFORM).mkdir(parents=True)
recipe = recipes / PLATFORM / f"{GAME}.made"
recipe.write_text('#!/bin/sh\nset -eu\nmkdir -p "$1/made"\ncat "$GOTG_GAME_GB_USA_BUILT_SOURCE" >"$1/made/out.gb"\n')
recipe.chmod(0o755)
(recipes / PLATFORM / f"{GAME}.made.json").write_text(json.dumps({"out": "made/out.gb", "requires": [f"gb/{SOURCE}"]}))


def play(context, base, alice, variant, route):
    attr = f"env-web-gb-usa_built_demo-{variant}"
    page = context.new_page()
    errors: list[str] = []
    harmless = ("Wake Lock", "checkForUpdates")  # headless refusals; see e2e_offline.harmless
    page.on("pageerror", lambda e: any(h in f"{e}{e.stack}" for h in harmless) or errors.append(str(e)))
    hits.clear()
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}&variant={variant}")
    boot(page, f"{variant}-1-online.png")
    rom_hits = [h for h in hits if h.startswith(f"GET /play/{route}/{PLATFORM}/{GAME}/{variant}")]
    assert rom_hits, hits
    assert not [h for h in hits if h.startswith("GET /games/")], f"the catalog's ROM was fetched: {hits}"
    print(f"{variant} booted online from {rom_hits}")

    # Kept on the device by its sha256: offline it boots from there, asking nothing.
    page.evaluate("window.EJS_emulator.gameManager.saveSaveFiles()")
    until(page, "(window.GotgSaved || 0) >= 1", 30)
    context.set_offline(True)
    hits.clear()
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}&variant={variant}")
    boot(page, f"{variant}-2-offline.png")
    assert not [h for h in hits if "/play/" in h and route in h or "/games/" in h], hits
    context.set_offline(False)
    # The next start with a network pushes what the device kept, as e2e_offline relies on.
    page.goto(f"{base}/play/?platform={PLATFORM}&id={GAME}&variant={variant}")
    boot(page, f"{variant}-3-synced.png")
    saved = lambda: w.served.call("GET", f"/saves/{attr}", token=alice)[0] == 200  # noqa: E731
    assert eventually(saved, 30), f"no save under {attr}"
    assert not errors, errors
    page.close()


with world(tmp / "world", config=Config(token="client-token", web_dir=str(WEB)), catalog=catalog, ejs_dir=EJS,
           play_roms_dir=roms, play_recipes_dir=recipes, play_builds_dir=tmp / "builds") as w, \
        sync_playwright() as p:  # fmt: skip
    base = w.served.url
    alice = w.token_for("alice")
    browser = p.chromium.launch(args=["--use-angle=swiftshader", "--enable-unsafe-swiftshader"])
    context = browser.new_context(viewport={"width": 1100, "height": 800})
    context.add_init_script(f"sessionStorage.setItem('gotg.bearer', {alice!r})")
    first = context.new_page()
    first.goto(f"{base}/ui/")
    until(first, "navigator.serviceWorker.controller !== null", 15)  # what opens /play offline
    first.close()
    play(context, base, alice, "built", "rom")
    play(context, base, alice, "made", "build")
    browser.close()
    print("ok")
