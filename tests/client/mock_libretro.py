#!/usr/bin/env python3
"""A stand-in for thumbnails.libretro.com, enough of it to exercise matching.

The real server is an Apache directory index over four folders per system, and
that index *is* the search: there is no API and no key, so finding a game means
fetching the list of names and matching against it. This serves the same shape —
an Apache-style listing, percent-encoded and HTML-escaped exactly as Apache
emits it, because unescaping that correctly is most of the client's job.

The images are real PNGs with real dimensions, because the client decides which
Steam filename a box art becomes by looking at its aspect: a cartridge-era box
is landscape and belongs in the wide capsule, a disc-era one is portrait and
belongs in the library tile. A fake header would test nothing.

Endpoints:

    GET /<system>/<kind>/                 -> an Apache index of that folder
    GET /<system>/<kind>/<name>.png       -> a PNG

and GitHub's copy, which the client falls back to (GOTG_LIBRETRO_GITHUB_API
and _RAW both pointed here):

    GET /repos/libretro-thumbnails/<repo>/git/trees/master:<kind>  -> the tree
    GET /libretro-thumbnails/<repo>/master/<kind>/<name>.png       -> a PNG, or
        for a symlink the name it points at, as raw.githubusercontent.com does

Usage: mock_libretro.py [--empty] [--no-logos] [--no-boxes]
                        [--down] [--no-github] [--github-truncated]

It binds a port of its own and prints it as its first line (start_mock).

--down is the server as it was on 2026-12-17: a 404 for every listing and box.
"""

from __future__ import annotations

import html
import json
import struct
import sys
import urllib.parse
import zlib
from http.server import BaseHTTPRequestHandler, HTTPServer

SYSTEM = "Nintendo - Nintendo 64"

# One game with several releases to choose between, one with none of the
# complications, and one that exists only as a development build.
NAMES = [
    "Legend of Zelda, The - Majora's Mask (USA)",
    "Legend of Zelda, The - Majora's Mask (USA) (Rev 1)",
    "Legend of Zelda, The - Majora's Mask (Europe) (En,Fr,De,Es)",
    "Legend of Zelda, The - Majora's Mask (Japan)",
    "Legend of Zelda, The - Majora's Mask (USA) (Debug)",
    "Super Mario 64 (USA)",
    "Perfect Dark (USA) (Beta)",
    # libretro writes "&" as "_".
    "Mario _ Luigi - Test Case (USA)",
    "F-Zero X (USA)",
    "F-Zero X (Europe)",
    # A compilation's first game, and Japanese titles whose subtitles the
    # catalog romanized differently: one game, then one name shared by two.
    "Pony Stable 3D (Europe)",
    "Ganbare Goemon - Neo Momoyama Bakufu no Odori (Japan)",
    "Boku wa Koukuu Kanseikan - Airport Hero Narita (Japan)",
    "Boku wa Koukuu Kanseikan - Airport Hero Shinchitose (Japan)",
]

# Kept by git as symlinks; the server follows them, raw does not.
LINKS = {"F-Zero X (USA)": "F-Zero X (Europe).png"}
REPO = SYSTEM.replace(" ", "_")

# Disc-era art is portrait, cartridge-era art is landscape. Keyed by the game so
# a test can have both shapes from one server.
SHAPES = {"Super Mario 64 (USA)": (512, 712)}
DEFAULT_SHAPE = (512, 357)


def png(width: int, height: int) -> bytes:
    """A real, valid PNG of the given size — one grey rectangle."""

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)
    raw = b"".join(b"\x00" + b"\x80" * width for _ in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


class Handler(BaseHTTPRequestHandler):
    empty = False
    no_logos = False
    no_boxes = False
    down = False
    no_github = False
    github_truncated = False

    def log_message(self, format, *args):  # noqa: A002 — quiet under bats
        pass

    def _send(self, code: int, body: bytes, kind: str) -> None:
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:  # noqa: N802
        # Same rule as the SteamGridDB stand-in: identify yourself.
        if self.headers.get("User-Agent", "").startswith("Python-urllib"):
            self._send(403, b"forbidden", "text/plain")
            return

        path = urllib.parse.unquote(self.path.split("?")[0]).lstrip("/")
        parts = path.split("/")
        if parts[0] in ("repos", "libretro-thumbnails"):
            self._github(parts)
            return
        if self.down:
            self._send(404, b"<h1>Not Found</h1>", "text/html")
            return
        if len(parts) < 2 or parts[0] != SYSTEM:
            self._send(404, b"not here", "text/plain")
            return

        folder, name = parts[1], "/".join(parts[2:])
        if folder == "Named_Logos" and self.no_logos:
            self._send(404, b"no logos", "text/plain")
            return

        if not name:  # the directory index, which is the whole search
            names = [] if self.empty else NAMES
            rows = "".join(
                '<tr><td><a href="{}.png">{}.png</a></td></tr>'.format(urllib.parse.quote(n), html.escape(n))
                for n in names
            )
            body = f"<html><body><table>{rows}</table></body></html>".encode()
            self._send(200, body, "text/html;charset=UTF-8")
            return

        if folder == "Named_Boxarts" and self.no_boxes:
            # Listed, then refused: the download failing, not the art missing.
            self._send(503, b"busy", "text/plain")
            return

        stem = name[:-4] if name.endswith(".png") else name
        if stem not in NAMES:
            self._send(404, b"no such image", "text/plain")
            return
        self._picture(stem)

    def _picture(self, stem: str) -> None:
        stem = LINKS.get(stem, stem + ".png")[:-4]
        width, height = SHAPES.get(stem, DEFAULT_SHAPE)
        self._send(200, png(width, height), "image/png")

    def _github(self, parts: list[str]) -> None:
        if self.no_github:
            self._send(403, b'{"message": "API rate limit exceeded"}', "application/json")
            return
        if parts[:5] == ["repos", "libretro-thumbnails", REPO, "git", "trees"] and len(parts) == 6:
            branch, _, folder = parts[5].partition(":")
            if branch != "master" or folder != "Named_Boxarts":
                self._send(404, b'{"message": "Not Found"}', "application/json")
                return
            tree = [
                {"path": n + ".png", "mode": "120000" if n in LINKS else "100644", "type": "blob"} for n in NAMES
            ]
            body = {"sha": "0" * 40, "tree": tree, "truncated": self.github_truncated}
            self._send(200, json.dumps(body).encode(), "application/json")
            return
        if parts[:3] == ["libretro-thumbnails", REPO, "master"] and len(parts) == 5:
            folder, name = parts[3], parts[4]
            stem = name[:-4]
            if stem not in NAMES or (folder == "Named_Logos" and self.no_logos):
                self._send(404, b"404: Not Found", "text/plain")
            elif stem in LINKS:
                self._send(200, LINKS[stem].encode(), "text/plain; charset=utf-8")
            else:
                self._picture(stem)
            return
        self._send(404, b'{"message": "Not Found"}', "application/json")


def main() -> int:
    Handler.empty = "--empty" in sys.argv
    Handler.no_logos = "--no-logos" in sys.argv
    Handler.no_boxes = "--no-boxes" in sys.argv
    Handler.down = "--down" in sys.argv
    Handler.no_github = "--no-github" in sys.argv
    Handler.github_truncated = "--github-truncated" in sys.argv
    server = HTTPServer(("127.0.0.1", 0), Handler)
    print(server.server_port, flush=True)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
