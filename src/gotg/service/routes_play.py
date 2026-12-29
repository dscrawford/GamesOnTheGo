"""`/play`: the browser player's page, its EmulatorJS assets and its plan route.

The page and `/play/ejs/...` are answered before authentication, like the admin
page: they are static code that holds no secret (the token is typed into the page
and used for `/catalog`, `/games` and `/saves`, which authenticate as ever). Only
`/play/plan/<platform>/<id>[?variant=]`, `/play/patch/...`, `/play/rom/<platform>/<id>/<variant>`
and `/play/build/...` (a pod with the catalog) are credentialed.
"""

from __future__ import annotations

import os
import shutil
import urllib.parse
from pathlib import Path

from . import play_builds, play_page
from .routes_catalog import advertised_hosts
from .routes_files import open_contained


class PlayRoutes:
    def _serve_play_page(self, clean: str) -> bool:
        """The static half, before authentication. Whether it answered. Not on the admin listener."""
        if self.listener == "admin" or self.command not in ("GET", "HEAD"):
            return False
        top = clean.split("/")[0]
        if top != "play":
            return False
        if clean == "play":
            # The page's links are relative (app.js, app.css), so it must be
            # loaded as play/. A relative Location keeps a path prefix intact.
            self.close_connection = True
            query = self.path.partition("?")[2]
            self._redirect("play/" + (f"?{query}" if query else ""))
            return True
        if clean.startswith("play/ejs/"):
            self.close_connection = True
            self._play_asset(clean[len("play/ejs/") :])
            return True
        page = play_page.routes().get(clean)
        if page is None:
            return False  # /play/plan/... and anything else wants a token
        self.close_connection = True
        body, content_type = page
        if clean == "play/update.js":
            body = play_page.stamped(body, self.revision)
        self._send_play(body, content_type)
        return True

    def _play_files_origin(self) -> str:
        """files_url as the play page's policy should name it. The pod serving
        this page is often not the one holding the tunnel's port file (gotg-api
        vs gotg-library): there files_url is a bare host whose port is whatever
        the VPN lease says today, so the policy allows that host on any port.
        A port named in files_url, or read from a port file here, stays exact."""
        files = self._files_url()
        if not files or self.config.files_port_file or urllib.parse.urlsplit(files).port is not None:
            return files
        return files + ":*"

    def _send_play(self, body: bytes, content_type: str) -> None:
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        # The ROM may come from the catalog's byte hosts (a split deployment):
        # the same list, worked out the same way, as /catalog's files_urls.
        hosts = advertised_hosts(self.config.files_preferred_url, self._play_files_origin())
        self.send_header("Content-Security-Policy", play_page.policy(hosts))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Frame-Options", "DENY")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _play_asset(self, name: str) -> None:
        """One file of the vendored EmulatorJS, from the directory the operator
        fetched it into (nix/emulatorjs.nix: `nix build .#emulatorjs`). Served whole: the cores are
        ~1 MB compressed, and the browser caches them."""
        if self.ejs_dir is None:
            self._problem(404, "this service holds no EmulatorJS; see docs/browser-play.md")
            return
        if not play_page.EJS_PATH_RE.match(name) or ".." in name.split("/"):
            self._problem(404, "no such asset")
            return
        fd = open_contained(self.ejs_dir / name, self.ejs_dir)
        if fd is None:
            self._problem(404, "no such asset")
            return
        try:
            with os.fdopen(fd, "rb", closefd=False) as src:
                body = src.read()
        finally:
            os.close(fd)
        kind = play_page.EJS_TYPES.get(Path(name).suffix, "application/octet-stream")
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "public, max-age=86400")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _play_patch(self, platform: str, game_id: str, variant: str) -> None:
        """A variant's UPS patch, which the page applies to the catalog's ROM."""
        plan = play_page.play_plan(platform, game_id, variant, self.play_patches_dir) if variant else None
        if not (plan and plan.get("patch")):
            self._problem(404, "no such patch")
            return
        name = play_page.patch_name(game_id, variant)
        directory = self.play_patches_dir / platform
        fd = open_contained(directory / name, directory)
        if fd is None:
            self._problem(404, "no such patch")
            return
        try:
            with os.fdopen(fd, "rb", closefd=False) as src:
                body = src.read()
        finally:
            os.close(fd)
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "private, max-age=86400")
        self.end_headers()
        self.wfile.write(body)

    def _play_rom(self, platform: str, game_id: str, variant: str) -> None:
        """A variant Nix built whole (Emerald's rogue), streamed like a catalog file."""
        plan = play_page.play_plan(platform, game_id, variant, roms_dir=self.play_roms_dir)
        if not (plan and plan.get("rom")):
            self._problem(404, "no such build")
            return
        self._send_built(self.play_roms_dir / platform / plan["rom"]["name"], plan["rom"]["sha256"])

    def _play_build(self, platform: str, game_id: str, variant: str, info: bool) -> None:
        """A mod its recipe makes from the catalog's ROMs (play_builds); `?info` is its name, sha256 and size."""
        core = play_page.CORES.get(platform)
        plan = play_page.play_plan(platform, game_id, variant, recipes_dir=self.play_recipes_dir) if core else None
        if not (plan and plan.get("build")):
            self._problem(404, "no such build")
            return
        if self.play_builds is None:
            self._problem(503, "this service holds no catalog to build from")
            return
        try:
            built = self.play_builds.build(platform, game_id, variant, core.exts)
        except play_builds.BuildError as error:
            self._problem(422, str(error))
            return
        if built is None:
            self._problem(404, "no such build")
            return
        if info:
            self._json(200, {"name": built.name, "sha256": built.sha256, "size_bytes": built.size_bytes})
            return
        self._send_built(built.path, built.sha256)

    def _send_built(self, path: Path, sha256: str) -> None:
        fd = open_contained(path, path.parent)
        if fd is None:
            self._problem(404, "no such build")
            return
        with os.fdopen(fd, "rb") as src:
            size = os.fstat(src.fileno()).st_size
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(size))
            self.send_header("ETag", f'"{sha256}"')
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Cache-Control", "private, max-age=86400")
            self.end_headers()
            if self.command != "HEAD":
                shutil.copyfileobj(src, self.wfile, 1 << 20)

    def _play(self, rest: str) -> None:
        """`GET /play/plan/<platform>/<id>[?variant=]`: how this game (or a variant of it) is played."""
        parts = self._split(rest)
        if parts is None:
            return
        segments = [s for s in parts.path.strip("/").split("/") if s]
        if self.command == "GET" and len(segments) == 4 and segments[0] == "patch" and segments[3]:
            self._play_patch(*segments[1:])
            return
        if self.command in ("GET", "HEAD") and len(segments) == 4 and segments[0] == "rom" and segments[3]:
            self._play_rom(*segments[1:])
            return
        if self.command in ("GET", "HEAD") and len(segments) == 4 and segments[0] == "build" and segments[3]:
            self._play_build(*segments[1:], info="info" in urllib.parse.parse_qs(parts.query, keep_blank_values=True))
            return
        if self.command != "GET" or len(segments) != 3 or segments[0] != "plan":
            self._problem(404, "ask /play/plan/<platform>/<id>")
            return
        variant = urllib.parse.parse_qs(parts.query).get("variant", [""])[0]
        plan = play_page.play_plan(
            segments[1], segments[2], variant, self.play_patches_dir, self.play_roms_dir, self.play_recipes_dir
        )
        if plan is None:
            self._problem(404, "not a platform and game id")
            return
        self._json(200, plan)
