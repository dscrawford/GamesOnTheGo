"""The browser player: which systems run in a tab, and the page that runs them.

`/play/?platform=<slug>&id=<id>[&variant=]` is a static page (like the admin page: it holds
no secret, the token is typed into it and kept for the tab) that fetches the ROM
from `/games`, starts EmulatorJS on it and keeps the game's save in step with the
saves store. `/play/plan/<platform>/<id>` is the one authenticated route: it says
whether this platform runs in the browser at all, with which EmulatorJS system, and
-- for everything else -- the `nix run` command that plays it properly.

The mapping is the point of this module and is plain data (`CORES`), so a test can
hold it against `config/` and the indexer's platform list. EmulatorJS itself is not
in the repository: see docs/browser-play.md and nix/emulatorjs.nix.
"""

from __future__ import annotations

import functools
import hashlib
import json
import re
import urllib.parse
from pathlib import Path

from ..contract import ENTRY_ID_RE, PLATFORM_RE
from . import play_builds

# EmulatorJS needs wasm, blob workers and the styles its loader injects. Nothing
# third-party: every asset comes from /play/ejs on this origin. 'unsafe-eval' is
# required: EmulatorJS ships every core as a 7z, and its extractor
# (data/compression/extract7z.js, old Emscripten) calls eval() while it starts.
# It runs in a blob worker, which inherits this policy, so without 'unsafe-eval'
# no core decompresses and the player hangs at "Decompress Game Core". This
# applies to /play only; the SPA and the admin page keep their stricter policy.
POLICY = (
    "default-src 'none'; script-src 'self' 'unsafe-eval' 'wasm-unsafe-eval' blob:; worker-src 'self' blob:; "
    "style-src 'self' 'unsafe-inline'; connect-src 'self' blob: data:; img-src 'self' blob: data:; "
    "media-src 'self' blob:; font-src 'self' data:; manifest-src 'self'; "
    "base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
)


def policy(byte_hosts: list[str] | tuple[str, ...] = ()) -> str:
    """POLICY, plus the byte hosts the catalog advertises in connect-src.

    Where the service holds no game files itself (a split deployment), the ROM
    comes from the catalog's files_urls, cross-origin. Only scheme://host[:port]
    of an http(s) URL is added; anything else is dropped, never pasted in.
    """
    origins = []
    for host in byte_hosts:
        parts = urllib.parse.urlsplit(host)
        if parts.scheme in ("http", "https") and parts.hostname and _ORIGIN_SAFE.fullmatch(parts.netloc):
            origins.append(f"{parts.scheme}://{parts.netloc}")
    if not origins:
        return POLICY
    return POLICY.replace(
        "connect-src 'self' blob: data:;", "connect-src 'self' " + " ".join(dict.fromkeys(origins)) + " blob: data:;"
    )


# A trailing ":*" is CSP's any-port, for a byte host whose port the VPN assigns.
_ORIGIN_SAFE = re.compile(r"[A-Za-z0-9.\-\[\]:]+?(:\*)?")

# The bundle a browser pushes is a tiny JSON container, not the tar.zst a native
# client pushes, so the two can never be mistaken for one another: its attr has
# its own prefix. The store never opens a bundle, only the machine whose disk it
# lands on does.
SAVE_ATTR_PREFIX = "env-web-"


class Core:
    """One browser-playable system.

    `system` is what EmulatorJS is told (EJS_core); `core` is the libretro core
    it resolves to, for the licence table; `exts` are the ROM extensions to pick
    among a catalog entry's member files (archives are handed to EmulatorJS as is);
    `stick_dpad` has the left stick press the D-pad too (static/play/stick.js).
    """

    def __init__(
        self,
        system: str,
        core: str,
        exts: tuple[str, ...],
        note: str = "",
        experimental: bool = False,
        stick_dpad: bool = False,
    ):
        self.system, self.core, self.exts, self.note, self.experimental = system, core, exts, note, experimental
        self.stick_dpad = stick_dpad

    def view(self) -> dict:
        return {
            "system": self.system,
            "core": self.core,
            "exts": list(self.exts),
            "note": self.note,
            "experimental": self.experimental,
            "stick_dpad": self.stick_dpad,
        }


ARCHIVES = (".zip", ".7z")

# The one list of browser-playable systems, shared with Nix: nix/emulatorjs.nix
# packages exactly the cores named here, so the two cannot drift. Only what
# runs in WASM at a useful speed is under "browser" (n64 and psx flagged: they
# run on good hardware and are the first thing to stutter on a phone).
# "unsupported" are the systems that stay with the Nix launcher for good.
SYSTEMS_FILE = Path(__file__).with_name("play_systems.json")
_SYSTEMS = json.loads(SYSTEMS_FILE.read_text())

CORES: dict[str, Core] = {
    slug: Core(
        entry["system"],
        entry["core"],
        tuple(entry["exts"]) + ARCHIVES,
        entry.get("note", ""),
        entry.get("experimental", False),
        entry.get("stick_dpad", False),
    )
    for slug, entry in _SYSTEMS["browser"].items()
}
UNSUPPORTED: dict[str, str] = dict(_SYSTEMS["unsupported"])

# Player 1's keyboard per EmulatorJS system: EJS_defaultControls and the Keys
# panel (static/play/keys.js) are both read from this one file.
KEYS_FILE = Path(__file__).with_name("play_keys.json")
KEYS = json.loads(KEYS_FILE.read_text())


def save_attr(platform: str, game_id: str) -> str:
    """The saves-store attr for a game played in the browser. Per game, because
    EmulatorJS keeps one battery file per ROM, not per emulator; it matches the
    store's ATTR_RE by construction (platform and id are validated shapes)."""
    return f"{SAVE_ATTR_PREFIX}{platform}-{game_id.replace('.', '_')}"


def nix_command(platform: str, game_id: str, variant: str = "") -> str:
    return f"nix run gotg#{platform}.{game_id}" + (f".{variant}" if variant else "")


VARIANT_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,63}$")


def patch_name(game_id: str, variant: str) -> str:
    """A variant's patch file under GOTG_PLAY_PATCHES_DIR/<platform>/ (nix/play-patches.nix)."""
    return f"{game_id}.{variant}.ups"


def built_rom(roms_dir: Path | None, platform: str, game_id: str, variant: str, exts: tuple[str, ...]) -> Path | None:
    """A variant built whole by Nix, under GOTG_PLAY_ROMS_DIR/<platform>/ (nix/play-roms.nix zips it)."""
    if roms_dir is None:
        return None
    for ext in (".zip", *exts):
        path = roms_dir / platform / f"{game_id}.{variant}{ext}"
        if path.is_file():
            return path
    return None


@functools.cache
def _sha256(path: Path, size: int, mtime_ns: int) -> str:
    with path.open("rb") as src:
        return hashlib.file_digest(src, "sha256").hexdigest()


def rom_view(path: Path, platform: str, game_id: str, variant: str) -> dict:
    """The plan's `rom`: the page fetches it from `url` and keeps it by `sha256`, as a catalog file."""
    stat = path.stat()
    return {
        "name": path.name,
        "url": f"/play/rom/{platform}/{game_id}/{variant}",
        "sha256": _sha256(path, stat.st_size, stat.st_mtime_ns),
        "size_bytes": stat.st_size,
    }


def play_plan(
    platform: str,
    game_id: str,
    variant: str = "",
    patches_dir: Path | None = None,
    roms_dir: Path | None = None,
    recipes_dir: Path | None = None,
) -> dict | None:
    """How to play a game, or None when the names are not shaped like a catalog entry.

    A variant plays in a tab as a ROM Nix built, as one its recipe makes from the
    catalog's ROMs on the pod that holds them, or as a UPS patch the page applies
    itself; any other stays with Nix."""
    if not (PLATFORM_RE.match(platform) and ENTRY_ID_RE.match(game_id)):
        return None
    if variant and not VARIANT_RE.match(variant):
        return None
    plan = {"platform": platform, "id": game_id, "nix": nix_command(platform, game_id, variant)}
    core = CORES.get(platform)
    if core is None:
        reason = UNSUPPORTED.get(platform, "This system is not set up for browser play.")
        return {**plan, "mode": "nix", "unsupported": platform in UNSUPPORTED, "reason": reason}
    attr = save_attr(platform, game_id)
    if variant:
        rom = built_rom(roms_dir, platform, game_id, variant, core.exts)
        if rom is not None:
            plan = {**plan, "variant": variant, "rom": rom_view(rom, platform, game_id, variant)}
        elif play_builds.recipe(recipes_dir, platform, game_id, variant) is not None:
            plan = {**plan, "variant": variant, "build": f"/play/build/{platform}/{game_id}/{variant}"}
        elif patches_dir is not None and (patches_dir / platform / patch_name(game_id, variant)).is_file():
            plan = {**plan, "variant": variant, "patch": f"/play/patch/{platform}/{game_id}/{variant}"}
        else:
            reason = f"The {variant} build is made by the Nix launcher; it does not play in a browser."
            return {**plan, "mode": "nix", "unsupported": False, "reason": reason, "variant": variant}
        # Its own save: a variant's battery file is not the plain game's.
        attr = f"{attr}-{variant.replace('_', '-')}"
    return {**plan, "mode": "browser", "save_attr": attr, **core.view()}


PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="referrer" content="no-referrer">
<meta name="theme-color" content="#121214">
<title>GOTG play</title>
<link rel="manifest" href="../ui/manifest.webmanifest">
<link rel="apple-touch-icon" href="../ui/icons/apple-touch-icon.png">
<link rel="stylesheet" href="app.css">
<script type="module" src="../ui/js/steamhid.js"></script>
<script src="stick.js" defer></script>
<script src="patch.js" defer></script>
<script src="offline.js" defer></script>
<script src="update.js" defer></script>
<script src="keys.js" defer></script>
<script src="app.js" defer></script>
</head>
<body>
<header><h1>GOTG <span class="dim">play</span></h1><span id="status" class="dim"></span></header>
<main>
  <section id="login" hidden>
    <h2>Sign in</h2>
    <p><a id="sso" href="../auth/login">Sign in with your account</a></p>
    <p class="dim">Or paste a GOTG token. It is kept for this tab only.</p>
    <form id="login-form">
      <input id="token" type="password" autocomplete="off" spellcheck="false" placeholder="token" required>
      <button type="submit">Sign in</button>
    </form>
  </section>
  <section id="nix" hidden>
    <h2 id="nix-title"></h2>
    <p id="nix-reason">This system does not run in a browser.</p>
    <p>Play it with the Nix launcher:</p>
    <pre id="nix-command"></pre>
  </section>
  <section id="conflict" hidden>
    <p class="error" id="conflict-text">The server has a newer save than the one this game started from.</p>
    <button id="keep-server">Use the server's save</button>
    <button id="keep-mine">Keep this device's save (overwrites the server's)</button>
  </section>
  <dialog id="load-state" aria-labelledby="load-state-title">
    <h2 id="load-state-title">Load saved state?</h2>
    <p id="load-state-text"></p>
    <p class="dim">The game goes back to that moment. Progress since then that is not in a save is lost.</p>
    <div class="actions">
      <button id="load-state-yes" class="primary" disabled>Load</button>
      <button id="load-state-file">Load from a file…</button>
      <button id="load-state-no" autofocus>Cancel</button>
    </div>
  </dialog>
  <p id="error" class="error" hidden></p>
  <div id="game"></div>
  <details id="keys" open hidden>
    <summary>Keys</summary>
    <dl class="keys-list"></dl>
    <p class="keys-note" hidden></p>
    <p class="dim">Change them in the player's menu, under Controls. Your own keys are kept for this game.</p>
  </details>
</main>
</body>
</html>
"""

STYLE = """
body { margin: 0; font: 15px system-ui, sans-serif; background: #111; color: #eee; }
header { display: flex; gap: 1rem; align-items: baseline; padding: .5rem 1rem; }
h1 { font-size: 1.1rem; margin: 0; }
main { padding: 0 1rem 1rem; }
.dim { color: #999; }
.error { color: #f77; }
.chip.update { margin-left: auto; border: 0; border-radius: 999px; padding: .25rem .75rem; font-weight: 700;
  background: #3fb950; color: #111; cursor: pointer; }
pre { background: #000; padding: .75rem; overflow-x: auto; user-select: all; }
button, input { font: inherit; padding: .4rem .7rem; }
dialog { background: #1b1b1b; color: #eee; border: 1px solid #444; border-radius: 8px; max-width: min(28rem, 90vw); }
dialog::backdrop { background: rgba(0, 0, 0, .6); }
dialog h2 { margin-top: 0; font-size: 1.1rem; }
dialog .actions { display: flex; flex-wrap: wrap; gap: .5rem; justify-content: flex-end; }
button.primary { background: #2d6cdf; color: #fff; border: 1px solid #2d6cdf; border-radius: 4px; }
button.primary:disabled { opacity: .5; }
#game { width: 100%; max-width: 960px; aspect-ratio: 4 / 3; margin: 0 auto; }
#keys { max-width: 960px; margin: .75rem auto 0; }
#keys summary { cursor: pointer; color: #bbb; }
#keys .keys-list { display: grid; grid-template-columns: max-content max-content; gap: .3rem .6rem; margin: .5rem 0;
  align-items: center; }
@media (min-width: 640px) {
  #keys .keys-list { grid-template-columns: repeat(3, max-content max-content); column-gap: .6rem; }
  #keys .keys-list dt:nth-of-type(3n + 2), #keys .keys-list dt:nth-of-type(3n + 3) { margin-left: 1.5rem; }
}
#keys dt { color: #bbb; text-align: right; }
#keys dd { margin: 0; display: flex; gap: .2rem; }
#keys kbd { min-width: 1.1em; padding: .05rem .35rem; border: 1px solid #555; border-bottom-width: 3px;
  border-radius: 4px; background: #222; color: #eee; font: 600 .8rem ui-monospace, monospace; text-align: center; }
#keys p { margin: .25rem 0; font-size: .85rem; }
/* A DS's two screens stack into a 2:3 frame, small enough to leave room under it. */
#game[data-system="nds"] { aspect-ratio: 2 / 3; max-width: min(100%, calc((100dvh - 3rem) * 2 / 3)); }
/* Upright on a touch screen, the on-screen buttons get a strip of their own: over
   the frame they covered the lower screen, which is the DS's touchscreen. */
@media (orientation: portrait) and (pointer: coarse) {
  body:not(.pad-in-hand) #game[data-system="nds"] {
    aspect-ratio: auto; max-width: none; height: calc((100vw - 2rem) * 1.5 + 290px);
  }
  body:not(.pad-in-hand) #game[data-system="nds"] .ejs_canvas { height: calc(100% - 290px); }
  body:not(.pad-in-hand) #game[data-system="nds"] .ejs_virtualGamepad_parent { bottom: 10px; }
}
/* EmulatorJS sets the on-screen buttons' display inline; a pad in hand outranks it. */
body.pad-in-hand .ejs_virtualGamepad_parent { display: none !important; }
/* EmulatorJS's menu button is 24 px at half opacity in a corner a notch can cover. */
#game .ejs_virtualGamepad_open {
  width: 24px; height: 24px; padding: 10px; box-sizing: content-box; border-radius: 50%;
  background: rgba(0, 0, 0, .45); opacity: .85;
  top: max(6px, env(safe-area-inset-top)); right: max(6px, env(safe-area-inset-right));
}
/* A phone turned sideways: the game is the whole screen, even where the
   browser has no element fullscreen (iPhone Safari). */
@media (orientation: landscape) and (pointer: coarse) {
  body.playing header { display: none; }
  body.playing main { padding: 0; }
  body.playing #game {
    position: fixed; inset: 0; z-index: 10; max-width: none; aspect-ratio: auto;
    width: 100vw; height: 100vh; height: 100dvh;
  }
  body.playing #conflict, body.playing #error {
    position: fixed; top: 0; left: 0; right: 0; z-index: 20; margin: 0; padding: .5rem 1rem; background: #111;
  }
}
"""


def _load_script(name: str = "app.js") -> str:
    from importlib import resources

    return resources.files("gotg.service").joinpath("static/play", name).read_text(encoding="utf-8")


def stamped(script: bytes, revision: str) -> bytes:
    """update.js with the revision it was served with, which it compares with the server's."""
    return script.replace(b'"__GOTG_REVISION__"', json.dumps(revision).encode())


def keys_script() -> bytes:
    """keys.js with the key table in it."""
    table = json.dumps(KEYS, separators=(",", ":"))
    return _load_script("keys.js").replace('"__GOTG_KEYS__"', table).encode()


def routes() -> dict[str, tuple[bytes, str]]:
    """`path -> (body, content type)` for the page's static parts."""
    html = "text/html; charset=utf-8"
    js = "text/javascript; charset=utf-8"
    return {
        "play/": (PAGE.encode(), html),
        "play/app.js": (_load_script().encode(), js),
        "play/stick.js": (_load_script("stick.js").encode(), js),
        "play/patch.js": (_load_script("patch.js").encode(), js),
        "play/offline.js": (_load_script("offline.js").encode(), js),
        "play/update.js": (_load_script("update.js").encode(), js),
        "play/keys.js": (keys_script(), js),
        "play/app.css": (STYLE.encode(), "text/css; charset=utf-8"),
    }


EJS_PATH_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*$")

EJS_TYPES = {
    ".js": "text/javascript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".wasm": "application/wasm",
    ".json": "application/json",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".woff2": "font/woff2",
}
