"""`/sw.js`: the service worker that lets the website install as an app and open offline.

At the root, so its scope covers `/ui/` and `/play/` with no header widening it.
The body is `sw.js` with the shell (the files a page needs to open with no
network) and a version filled in; the version is a digest of the shell's bytes
and the revision, so any deploy that changes a file is a new worker. It holds
no secret and caches nothing authenticated (docs/web-install.md).
"""

from __future__ import annotations

import hashlib
import json
from importlib import resources
from pathlib import Path

from . import play_page
from .routes_static import TYPES

# The play page's own parts, served from the package whatever GOTG_WEB_DIR is.
PLAY_SHELL = (
    "play/",
    "play/app.js",
    "play/stick.js",
    "play/patch.js",
    "play/offline.js",
    "play/update.js",
    "play/keys.js",
    "play/app.css",
)

# Directories a web root carries that are not the library's pages.
_NOT_SHELL = {"play", "stream"}


def shell_paths(web_root: Path) -> list[str]:
    """Every file the library and the player open with, relative to the service root."""
    paths = ["ui/"]
    root = web_root.resolve()
    for path in sorted(root.rglob("*")):
        rel = path.relative_to(root)
        if not path.is_file() or path.suffix not in TYPES or rel.parts[0] in _NOT_SHELL or rel.name == "index.html":
            continue
        paths.append("ui/" + rel.as_posix())
    return paths + list(PLAY_SHELL)


def worker(web_root: Path, revision: str) -> bytes:
    """The worker's script for this deployment."""
    paths = shell_paths(web_root)
    digest = hashlib.sha256(revision.encode())
    pages = play_page.routes()
    root = web_root.resolve()
    for rel in paths:
        name = rel[len("ui/") :] if rel.startswith("ui/") else None
        if name is not None:
            digest.update((root / (name or "index.html")).read_bytes())
        else:
            digest.update(pages[rel][0])
    template = resources.files("gotg.service").joinpath("sw.js").read_text(encoding="utf-8")
    body = template.replace('"__VERSION__"', json.dumps(digest.hexdigest()[:16]))
    return body.replace("__SHELL__", json.dumps(paths)).encode()
