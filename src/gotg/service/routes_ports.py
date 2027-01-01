"""`/ports`: portable builds a client pushed, and what the flake can build.

    GET    /ports                       the user's pushed builds, both kinds
    GET    /ports/<platform>/<id>       the game's ports and variants, each with its build or null;
                                        plain_runs and default_variant from <id>.json; its pushed
                                        Windows builds
    GET    /ports/<output>              one build's record
    GET    /ports/<output>/file         its bytes (resumable)
    PUT    /ports/<output>              push one (streamed: X-Gotg-Sha256, X-Gotg-Device)
    DELETE /ports/<output>              drop it
    ...    /ports/<output>/win[/file]   the same four for the output's Windows zip

A build is the one body this service never holds in memory: it runs to
gigabytes, so the handler leaves it unread (app.py) and `put` streams it to disk.
"""

from __future__ import annotations

import os

from .. import runtimes
from ..ports import OUTPUT_RE, TOOL_RE, Incomplete, TooLarge, available, offered, plain_runs_and_default
from .routes_saves import clean_device


def ports_target(path: str) -> tuple[str, ...] | None:
    """`("list",)`, `("game", platform, id)`, `("build", output)` or `("file", output)`;
    a Windows exe's are `("build", output, "win")` and `("file", output, "win")`; a tool's
    `("tool", id)` and `("toolfile", id)`."""
    segments = [s for s in path.strip("/").split("/") if s]
    if not segments:
        return ("list",)
    if segments[0] == "tools":
        if len(segments) >= 2 and TOOL_RE.match(segments[1]):
            if len(segments) == 2:
                return ("tool", segments[1])
            if len(segments) == 3 and segments[2] == "file":
                return ("toolfile", segments[1])
        return None
    if segments[1:2] == ["win"] and OUTPUT_RE.match(segments[0]):
        if len(segments) == 2:
            return ("build", segments[0], "win")
        if len(segments) == 3 and segments[2] == "file":
            return ("file", segments[0], "win")
        return None
    if len(segments) == 1 and OUTPUT_RE.match(segments[0]):
        return ("build", segments[0])
    if len(segments) == 2 and segments[1] == "file" and OUTPUT_RE.match(segments[0]):
        return ("file", segments[0])
    if len(segments) == 2 and "." in segments[1] and "." not in segments[0]:
        return ("game", segments[0], segments[1])
    return None


class PortsRoutes:
    def _ports(self, rest: str, principal: str) -> None:
        upload = self.command == "PUT"
        if self.ports is None and self._ports_without_store(rest):
            return
        if self.ports is None:
            self._problem(503, "this service holds no ports store", close=upload)
            return
        parts = self._split(rest)
        if parts is None:
            self.close_connection = True
            return
        target = ports_target(parts.path)
        if target is None:
            self._problem(404, f"nothing lives at /ports/{parts.path.strip('/')}", close=upload)
            return
        user = self._saves_user(principal)
        kind = target[0]
        build = target[2] if kind in ("build", "file") and len(target) == 3 else "run"
        what = f"a Windows build of {target[1]}" if build == "win" else (target[1] if len(target) > 1 else "")
        if kind == "tool" and build == "run":
            what = f"the tool {target[1]}"
        allowed = {
            "list": ("GET", "HEAD"),
            "game": ("GET", "HEAD"),
            "file": ("GET", "HEAD"),
            "toolfile": ("GET", "HEAD"),
            "tool": ("GET", "HEAD", "PUT"),
        }.get(kind, ("GET", "HEAD", "PUT", "DELETE"))
        if self.command not in allowed:
            self._problem(405, f"{self.command} is not something /ports/{parts.path.strip('/')} answers", close=upload)
            return
        try:
            if kind == "list":
                self._json(200, {"version": 1, "ports": self.ports.listing(user)})
            elif kind == "game":
                self._json(
                    200,
                    {
                        "version": 1,
                        "available": self.ports.for_game(user, target[1], target[2]),
                        "windows": self.ports.windows_for_game(user, target[1], target[2]),
                        "runtimes": self._runtimes_of(target[1], target[2]),
                        **self.ports.builds_of(target[1], target[2]),
                    },
                )
            elif kind == "file":
                self._ports_file(user, target[1], build, what)
            elif kind == "toolfile":
                self._tool_file(user, target[1])
            elif kind == "tool" and self.command == "PUT":
                self._tool_put(user, target[1])
            elif kind == "tool":
                meta = self.ports.tool_meta(user, target[1])
                if meta is None:
                    self._problem(404, f"nothing has been pushed for {what}")
                else:
                    self._json(200, meta)
            elif self.command == "PUT":
                self._ports_put(user, target[1], build)
            elif self.command == "DELETE":
                if self.ports.delete(user, target[1], build):
                    self._json(200, {"deleted": target[1], "kind": build})
                else:
                    self._problem(404, f"nothing has been pushed for {what}")
            else:
                meta = self.ports.meta(user, target[1], build)
                if meta is None:
                    self._problem(404, f"nothing has been pushed for {what}")
                else:
                    self._json(200, meta)
        except ValueError as error:
            self._problem(400, str(error), close=upload)
        except OSError as error:
            self._problem(500, str(error), close=upload)

    def _ports_without_store(self, rest: str) -> bool:
        """GET /ports/<platform>/<id> with no store: the variants are the flake's, so the
        Mods: row still has them, each with no build. Whether it answered."""
        if self.command not in ("GET", "HEAD"):
            return False
        target = ports_target(rest.partition("?")[0])
        if target is None or target[0] != "game":
            return False
        _, platform, game_id = target
        listed = [{**entry, "build": None} for entry in offered(self.games_dir, platform, game_id)]
        plain, default = plain_runs_and_default(self.games_dir, platform, game_id)
        # store: false -- nothing can be pushed here, so the page offers no port downloads.
        self._json(
            200,
            {
                "version": 1,
                "available": listed,
                "windows": [],
                "runtimes": self._runtimes_of(platform, game_id),
                "plain_runs": plain,
                "default_variant": default,
                "store": False,
            },
        )
        return True

    def _runtimes_of(self, platform: str, game_id: str) -> dict:
        """Each variant's Windows runtime that a game's zip can carry, by variant."""
        variants = [e["variant"] for e in available(self.games_dir, platform, game_id)]
        return runtimes.of_game(self.runtimes_dir, platform, game_id, variants)

    def _ports_put(self, user: str, output: str, build: str) -> None:
        try:
            length = int(self.headers.get("Content-Length") or -1)
        except ValueError:
            length = -1
        if length <= 0:
            self._problem(411, "a build arrives with a Content-Length and a body", close=True)
            return
        try:
            meta = self.ports.put(
                user,
                output,
                self.rfile.read,
                length,
                device=clean_device(self.headers.get("X-Gotg-Device", "")),
                sha256=self.headers.get("X-Gotg-Sha256", "").strip().lower(),
                kind=build,
            )
        except TooLarge as error:
            self._problem(413, str(error), close=True)
            return
        except Incomplete as error:
            self._problem(400, str(error), close=True)
            return
        self._json(200, meta)

    def _body_length(self) -> int | None:
        try:
            length = int(self.headers.get("Content-Length") or -1)
        except ValueError:
            length = -1
        if length <= 0:
            self._problem(411, "an upload arrives with a Content-Length and a body", close=True)
            return None
        return length

    def _tool_put(self, user: str, tool: str) -> None:
        length = self._body_length()
        if length is None:
            return
        try:
            meta = self.ports.put_tool(
                user, tool, self.rfile.read, length, device=clean_device(self.headers.get("X-Gotg-Device", ""))
            )
        except TooLarge as error:
            self._problem(413, str(error), close=True)
            return
        except Incomplete as error:
            self._problem(400, str(error), close=True)
            return
        self._json(200, meta)

    def _tool_file(self, user: str, tool: str) -> None:
        found = self.ports.tool_path(user, tool)
        if found is None:
            self._problem(404, f"nothing has been pushed for the tool {tool}")
            return
        path, meta = found
        fd = os.open(path, os.O_RDONLY | os.O_CLOEXEC | os.O_NOFOLLOW)
        try:
            self._stream_fd(fd, f"{tool}.zip", f'"{meta["sha256"]}"')
        finally:
            os.close(fd)

    def _ports_file(self, user: str, output: str, build: str, what: str) -> None:
        found = self.ports.build_path(user, output, build)
        if found is None:
            self._problem(404, f"nothing has been pushed for {what}")
            return
        path, meta = found
        # The name bundle.nix gives the exe, so a download is the file it built.
        name = f"gotg-{output}.exe" if build == "win" else f"gotg-{output}.run"
        fd = os.open(path, os.O_RDONLY | os.O_CLOEXEC | os.O_NOFOLLOW)
        try:
            self._stream_fd(fd, name, f'"{meta["sha256"]}"')
        finally:
            os.close(fd)
