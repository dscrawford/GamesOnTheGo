"""A stdlib mock of the API contract at the top of static/js/api.js, plus the SPA's files.

    python tests/web/mock_server.py [port]      # then open http://127.0.0.1:<port>/ui/

Sign-in is a cookie: GET /auth/login sets it (`?as=admin` for an admin) and
redirects to `next`. In-memory state, reset per process.
"""

from __future__ import annotations

import json
import re
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from gotg.saves import SavesStore
from gotg.service import stream_play_page as play
from gotg.service import web_install
from gotg.service.play_page import play_plan
from gotg.service.play_page import routes as player_routes
from gotg.service.routes_saves import clean_device
from gotg.service.routes_static import STATIC_DIR, static_file

PNG = bytes.fromhex(
    "89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c63f8cfc0f01f0005000201"
    "a5f645400000000049454e44ae426082"
)


def games():
    out = []
    for i in range(60):
        out.append(
            {
                "id": f"usa.game_{i:02d}",
                "platform": "n64",
                "handler": "mupen",
                "title": f"USA Game {i:02d}",
                "files": [{"name": f"game_{i}.z64", "size_bytes": 8388608, "sha256": "ab" * 32}],
            }
        )
    out += [
        # One game in three releases, as the service labels and ranks them: one tile, a Release choice.
        {
            "id": "usa.zelda",
            "platform": "n64",
            "handler": "mupen",
            "title": "Zelda",
            "files": [],
            "group": "zelda",
            "release": "USA · native",
            "preferred": True,
            "release_rank": 0,
        },
        {
            "id": "eur.zelda",
            "platform": "n64",
            "handler": "mupen",
            "title": "Zelda (EUR)",
            "files": [],
            "group": "zelda",
            "languages": "En,Fr,De",
            "release": "Europe (En,Fr,De) — Zelda (EUR)",
            "preferred": False,
            "release_rank": 1,
        },
        {
            "id": "jpn.zelda_no_densetsu",
            "platform": "n64",
            "handler": "mupen",
            "title": "Zelda No Densetsu",
            "files": [],
            "group": "zelda",
            "release": "Japan — Zelda No Densetsu",
            "preferred": False,
            "release_rank": 2,
        },
        {"id": "jpn.mario", "platform": "snes", "handler": "snes9x", "title": "Mario (JPN)", "files": []},
        {"id": "world.tetris", "platform": "gb", "handler": "sameboy", "title": "Tetris", "files": []},
        {
            "id": "world.grand_theft_auto_vi",
            "platform": "xboxseries",
            "handler": "xbox_series_dump",
            "title": "Grand Theft Auto VI",
            "files": many_files(),
        },
    ]
    return out


def many_files():
    """A big multi-file game in GTA VI's shape: 130 files, 209 GB, one of them 76 GB."""
    gb = 1_000_000_000
    files = [{"name": "game/levels.rpf", "size_bytes": 76 * gb, "sha256": "ef" * 32}]
    rest = 209 * gb - files[0]["size_bytes"]
    for i in range(129):
        size = rest // 129 + (rest % 129 if i == 0 else 0)
        files.append({"name": f"game/dlc/pack_{i:03d}.rpf", "size_bytes": size, "sha256": "ef" * 32})
    return files


# What the flake builds for usa.game_00, as GET /ports/<platform>/<id> says: one pushed.
PORTS = [
    {
        "output": "n64.usa.game_00",
        "variant": "",
        "description": "Game 00 — a native port.",
        "label": "native",
        "build": {
            "output": "n64.usa.game_00",
            "sha256": "cd" * 32,
            "size": 734003200,
            "device": "deck",
            "written_at": "2026-10-30T10:00:00Z",
        },
    },
    {
        "output": "n64.usa.game_00.emulate",
        "variant": "emulate",
        "description": "The n64 emulator instead.",
        "label": "emulate",
        "build": None,
    },
]


# GTA VI as the flake has it: only as mods, no plain entry (the platform's emulator cannot run it).
GTA_PORTS = [
    {
        "output": f"xboxseries.world.grand_theft_auto_vi.{v}",
        "variant": v,
        "description": f"GTA VI on {v}.",
        "build": None,
    }
    for v in ("darner", "larp", "vodka")
]

# What GTA VI's zip can carry (GOTG_RUNTIMES_DIR): darner on Windows; larp and vodka nothing.
GTA_RUNTIMES = {
    "darner": {
        "name": "Darner",
        "script": "Start Darner.cmd",
        "size": 41314762,
        "files": [{"name": "Start Darner.cmd", "size": 458}, {"name": "darner.exe", "size": 41314304}],
    }
}


# Who the owner has not given the stream grant: /stream answers them 403.
UNGRANTED = frozenset({"dave"})


def host(owner, name, backend, address, gpu="", capacity=1, port=47989, seen=10):
    """A record as GET /stream/hosts answers it (wire format v1, docs/streaming-plan.md)."""
    now = int(time.time())
    return {
        "name": name,
        "backend": backend,
        "address": address,
        "addresses": [address],
        "port": port,
        "gpu": gpu,
        "capacity": capacity,
        "gate": 48100,
        "owner": owner,
        "shared": owner == "stream",
        "registered_at": now - 3600,
        "last_seen": now - seen,
        "expires_at": now - seen + 180,
    }


def v2(platforms=(), protocol=0, busy="", games=(), builds=False):
    """A host's registry v2 fields (docs/streaming-per-game.md §3), and its installed games."""
    return {
        "platforms": list(platforms),
        "games_hash": "",
        "protocol": protocol,
        "busy": busy,
        "builds_on_play": builds,
        "games": set(games),
    }


# Every state the website's machine chooser shows, for admin and n64/usa.game_00.
N64 = ("n64", "snes", "gb")
V2 = {
    # desk also has GTA VI's plain build only, as the owner's desktop did on 2026-12-19.
    "desk": v2(
        (*N64, "xboxseries"),
        1,
        games=("n64/usa.game_00", "n64/usa.game_00.emulate", "n64/usa.game_01", "xboxseries/world.grand_theft_auto_vi"),
    ),
    "htpc": v2(),
    "attic": v2(N64, 1, games=("n64/usa.game_00",)),
    "den": v2(N64, 1, "locked", ("n64/usa.game_00",)),
    "laptop": v2(N64, 1, "streaming snes/jpn.mario", ("n64/usa.game_00",)),
    "node2": v2(N64, 1),
    # The person's cluster pod: it has installed nothing, and its first play builds the game.
    "cluster": v2(N64, 1, builds=True),
}
# What GET /stream/play/<host>/reach answers for each: htpc's bridge predates "GOTG game".
REACH = {
    "desk": {"reachable": True, "udp": "48110-48119", "game": True, "error": ""},
    "htpc": {"reachable": True, "udp": "48110-48119", "game": False, "error": ""},
    "attic": {
        "reachable": False,
        "udp": "",
        "game": False,
        "error": "the bridge on attic (192.168.0.40:48100) did not answer",
    },
    "den": {"reachable": True, "udp": "48110-48119", "game": True, "error": ""},
    "cluster": {"reachable": True, "udp": "51290-51299", "game": True, "error": ""},
    "laptop": {"reachable": True, "udp": "48110-48119", "game": True, "error": ""},
}
# An install request's word on each read, as a host running `gotg install` posts it (#118).
INSTALL_STEPS = [
    ("pending", ""),
    ("claimed", "{host} is starting the install"),
    ("claimed", "downloading 45% · 1.2 GB of 2.6 GB"),
    ("claimed", "building the emulator · 3 of 12"),
    ("ended", "installed on {host}"),
]
# A game whose install the host refuses, with the installer's last line.
REFUSED = "n64/usa.game_03"
REFUSAL = "error: no space left on device"
# GET /played: what admin played last, newest first; POST /played/<platform>/<id> adds one.
# GET /stars, PUT and DELETE /stars/<platform>/<id>: the build a launch naming none runs.
STARS: dict[str, dict[tuple[str, str], str]] = {}

PLAYED = {
    "admin": [
        {"platform": "gb", "id": "world.tetris", "last_played": 1_766_000_000, "plays": 3},
        {"platform": "n64", "id": "usa.game_05", "last_played": 1_765_000_000, "plays": 1},
    ]
}
# GET /machines: htpc and laptop run an older GOTG.
MACHINES = [
    {"name": n, "owner": "admin", "rev": "a" * 40, "current": n not in ("htpc", "laptop"), "busy": "", "managed": False}
    for n in ("desk", "htpc", "laptop")
]
# Its Windows exe, as the same response's "windows" says.
WINDOWS = [
    {
        "output": "n64.usa.game_00",
        "variant": "",
        "build": {
            "kind": "win",
            "output": "n64.usa.game_00",
            "sha256": "ef" * 32,
            "size": 68157440,
            "device": "deck",
            "written_at": "2026-11-06T10:00:00Z",
        },
    },
]


class State:
    def __init__(self):
        self.lock = threading.Lock()
        # The service's own saves store, so the mock's saves cannot drift from it (tests/contract).
        self.saves_root = Path(tempfile.mkdtemp(prefix="gotg-mock-saves-"))
        self.saves_clock = [1_767_261_600]  # 2026-01-01T10:00:00Z
        self.saves = SavesStore(self.saves_root, clock=lambda: self.saves_clock[0])
        first = self.saves.save("admin", "env-n64-usa_game_00", b"deck save" * 114, "", "deck").meta
        self.saves_clock[0] += 86_400
        self.saves.save("admin", "env-n64-usa_game_00", b"desktop save" * 171, first["hash"], "desktop")
        self.tokens = [
            {
                "name": "daniel-deck",
                "user": "daniel",
                "display": "",
                "created_at": 1700000000,
                "expires_at": None,
                "revoked_at": None,
                "last_used_at": 1700001000,
            },
            {
                "name": "old",
                "user": "guest",
                "display": "",
                "created_at": 1600000000,
                "expires_at": None,
                "revoked_at": 1650000000,
                "last_used_at": None,
            },
        ]
        # admin's two machines, bob's one (which nobody else may see), and a cluster host.
        self.hosts = [
            host("admin", "desk", "sunshine", "192.168.0.20", "RTX 4070"),
            host("admin", "htpc", "sunshine", "fd00::20", port=48010, seen=95),
            host("admin", "attic", "sunshine", "192.168.0.40"),
            host("admin", "den", "sunshine", "192.168.0.41"),
            host("admin", "laptop", "sunshine", "192.168.0.42"),
            host("admin", "cluster", "wolf", "192.168.0.6", "GTX 1080 Ti", 2, 50989),
            host("bob", "bobs-laptop", "sunshine", "192.168.0.31"),
            host("stream", "node2", "wolf", "gotg-stream.dcraw.net", "RTX 3090", capacity=4),
        ]
        self.requests = {}
        self.steps = {}
        self.v2 = dict(V2)
        self.installed = {name: set(extra["games"]) for name, extra in V2.items()}
        self.invites = [{"name": "friend", "user": "guest", "created_at": 1700000000, "expires_at": 1900000000}]


class Handler(BaseHTTPRequestHandler):
    state = State()

    def log_message(self, *a):
        pass

    def _send(self, code, body=b"", ctype="application/json", extra=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _json(self, code, obj, extra=None):
        self._send(code, json.dumps(obj).encode(), extra=extra)

    def _session(self):
        m = re.search(r"gotg_session=(\w+)", self.headers.get("Cookie", ""))
        return m.group(1) if m else None

    def _route(self):
        parts = urlsplit(self.path)
        path, query = parts.path, parse_qs(parts.query)
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if path.startswith("/stream/play/") and self.command == "GET":
            found = play.page_for(path.lstrip("/"))
            if found:
                return self._send(200, found[0], found[1])
        # The worker the library registers, and the player's files it keeps for offline.
        if path == "/sw.js":
            return self._send(200, web_install.worker(STATIC_DIR, "mock"), "text/javascript")
        if path.lstrip("/") in player_routes():
            return self._send(200, *player_routes()[path.lstrip("/")])
        if path.startswith("/ui/"):
            found = static_file(path.lstrip("/"))
            if not found:
                return self._send(404, b"", "text/plain")
            return self._send(200, found[0], found[1])
        if path == "/auth/login":
            who = query.get("as", ["user"])[0]
            return self._send(
                302, extra={"Location": query.get("next", ["/ui/"])[0], "Set-Cookie": f"gotg_session={who}; Path=/"}
            )
        who = self._session()
        if who is None:
            return self._json(401, {"error": "sign in"})
        admin = who == "admin"
        if path == "/auth/install" and self.command == "POST":
            code = "gotgi_MOCKINSTALL"
            return self._json(
                200, {"user": who, "code": code, "expires_in": 86400, "install_url": f"http://mock/install#{code}"}
            )
        if path == "/auth/download" and self.command == "POST":
            asked = json.loads(body)
            variant = f".{asked['variant']}" if asked.get("variant") else ""
            name = f"gotg-download-{asked['id']}{variant}.{asked['shell']}"
            script = f"# {asked['platform']}/{asked['id']}{variant} ({asked['shell']})\n".encode()
            return self._send(
                200, script, "text/plain", extra={"Content-Disposition": f'attachment; filename="{name}"'}
            )
        if path == "/auth/whoami":
            return self._json(200, {"name": who, "user": who, "admin": admin, "stream": who not in UNGRANTED})
        if path == "/saves":
            known = dict(p.partition(":")[::2] for v in query.get("known", []) for p in v.split(",") if p)
            return self._json(200, {"version": 1, "saves": self.state.saves.listing(who, known)})
        if path.startswith("/stream/") and who in UNGRANTED:
            return self._json(403, {"error": f"{who} may not stream"})
        if path == "/stream/hosts" and self.command == "POST":
            return self._beat(who, json.loads(body or b"null"))
        if path == "/stream/hosts":
            return self._hosts(who, query)
        if path == "/played":
            return self._json(200, {"version": 1, "now": int(time.time()), "played": PLAYED.get(who, [])})
        if path == "/stars":
            mine = STARS.get(who, {})
            stars = [{"platform": k[0], "id": k[1], "variant": v, "starred_at": 0} for k, v in mine.items()]
            return self._json(200, {"version": 1, "stars": stars})
        m = re.fullmatch(r"/stars/([a-z0-9_-]+)/([a-z]{3,5}\.[a-z0-9_]+)", path)
        if m and self.command == "PUT":
            STARS.setdefault(who, {})[m.groups()] = json.loads(body or b"null")["variant"]
            return self._json(200, {"platform": m[1], "id": m[2], "variant": STARS[who][m.groups()]})
        if m and self.command == "DELETE":
            return self._json(200, {"removed": STARS.get(who, {}).pop(m.groups(), None) is not None})
        m = re.fullmatch(r"/played/([a-z0-9_-]+)/([a-z]{3,5}\.[a-z0-9_]+)", path)
        if m and self.command == "POST":
            mine = [p for p in PLAYED.get(who, []) if (p["platform"], p["id"]) != m.groups()]
            PLAYED[who] = [{"platform": m[1], "id": m[2], "last_played": int(time.time()), "plays": 1}, *mine]
            return self._json(200, PLAYED[who][0])
        if path == "/machines":
            mine = [m for m in MACHINES if m["owner"] == who]
            return self._json(200, {"version": 1, "now": int(time.time()), "machines": mine})
        if path.startswith("/stream/requests"):
            return self._requests(who, path, body)
        m = re.fullmatch(r"/stream/play/([a-z0-9_-]+)/(reach|webrtc)", path)
        if m:
            return self._play(who, *m.groups(), body)
        if path == "/catalog":
            return self._json(200, {"version": 2, "games": games()})
        m = re.fullmatch(r"/play/plan/([^/]+)/([^/]+)", path)
        if m:
            plan = play_plan(*m.groups(), query.get("variant", [""])[-1])
            return self._json(200, plan) if plan else self._json(404, {"error": "not a game"})
        if path.startswith("/art/"):
            return self._send(200, PNG, "image/png") if "usa.game_0" in path else self._json(404, {"error": "none"})
        if path == "/ports/n64/usa.game_00":
            return self._json(
                200,
                {
                    "version": 1,
                    "available": PORTS,
                    "windows": WINDOWS,
                    "runtimes": {},
                    "plain_runs": True,
                    "default_variant": "",
                },
            )
        if path == "/ports/xboxseries/world.grand_theft_auto_vi":
            return self._json(
                200,
                {
                    "version": 1,
                    "available": GTA_PORTS,
                    "windows": [],
                    "runtimes": GTA_RUNTIMES,
                    "plain_runs": False,
                    "default_variant": "vodka",
                },
            )
        if path.startswith("/ports/") and path.endswith("/win/file"):
            return self._send(200, b"MZ", "application/vnd.microsoft.portable-executable")
        if path.startswith("/ports/") and path.endswith("/file"):
            return self._send(200, b"#!/bin/sh\n", "application/octet-stream")
        if path.startswith("/ports/"):
            return self._json(200, {"version": 1, "available": [], "windows": []})
        m = re.fullmatch(r"/saves/(env-[a-z0-9_-]+)(?:/(meta|history|gen/(\d+)))?", path)
        if m:
            return self._saves(who, m, query, body)
        if path.startswith("/admin/"):
            if not admin:
                return self._json(403, {"error": "admin only"})
            return self._admin(path, body)
        self._json(404, {"error": "nothing here"})

    def _own(self, who, name):
        return next((x for x in self.state.hosts if x["owner"] == who and x["name"] == name), None)

    def _beat(self, who, asked):
        """A host's heartbeat, as the registry takes it: register or refresh, then its v2 record."""
        record = host(who, asked["name"], asked["backend"], asked["address"], asked["gpu"], asked["capacity"],
                      asked["port"], seen=0)  # fmt: skip
        record["registered_at"] = record["last_seen"]
        self.state.hosts = [x for x in self.state.hosts if (x["owner"], x["name"]) != (who, asked["name"])]
        self.state.hosts.append(record)
        extra = v2(asked.get("platforms", ()), asked.get("protocol", 0), asked.get("busy", ""))
        self.state.v2[asked["name"]] = {**extra, "games": self.state.v2.get(asked["name"], extra)["games"]}
        return self._json(200, {**record, **{k: v for k, v in extra.items() if k != "games"}})

    def _hosts(self, who, query):
        # The registry's rule: the caller's own hosts, then the shared ones, each by name.
        mine = sorted((x for x in self.state.hosts if x["owner"] == who), key=lambda x: x["name"])
        shared = sorted((x for x in self.state.hosts if x["shared"]), key=lambda x: x["name"])
        game = query.get("game", [None])[-1]
        if game is None and query.get("version", [""])[-1] != "2":
            return self._json(200, {"version": 1, "heartbeat": 60, "hosts": mine + shared})
        out = []
        for x in mine + shared:
            extra = self.state.v2.get(x["name"], v2())
            record = {**x, **{k: v for k, v in extra.items() if k != "games"}}
            if game is not None:
                runnable = extra["protocol"] >= 1 and game.partition("/")[0] in extra["platforms"]
                # The host's games are builds: <game> and <game>.<variant>.
                ours = self.state.installed.get(x["name"], ())
                have = sorted(g[len(game) + 1 :] for g in ours if g == game or g.startswith(f"{game}."))
                variant = query.get("variant", [""])[-1]
                record["game"] = {
                    "installed": variant in have,
                    "runnable": runnable,
                    "variant": variant,
                    "installed_variants": have,
                }
            out.append(record)
        return self._json(200, {"version": 2, "heartbeat": 60, "hosts": out})

    def _requests(self, who, path, body):
        """/stream/requests as card 2 answers it; nothing claims one here, so it lapses."""
        rest = path.removeprefix("/stream/requests").strip("/")
        if not rest and self.command == "POST":
            asked = json.loads(body or b"null")
            target = self._own(who, asked.get("host"))
            extra = self.state.v2.get(asked.get("host"), v2())
            if target is None:
                return self._json(404, {"error": f"no live host of yours named {asked.get('host')!r}"})
            if extra["protocol"] < 1:
                return self._json(409, {"error": f"{target['name']} takes no per-game requests"})
            install = asked.get("install", False) is True
            if extra["busy"] and not install:
                return self._json(409, {"error": f"{target['name']} is busy: {extra['busy']}"})
            now = int(time.time())
            record = {
                "id": f"{len(self.state.requests) + 1:016x}",
                "user": who,
                "host": target["name"],
                "game": asked.get("game"),
                "variant": asked.get("variant", ""),
                "version": asked.get("version", ""),
                "client": asked.get("client", ""),
                "install": install,
                "state": "pending",
                "reason": "",
                "created_at": now,
                "updated_at": now,
                "expires_at": now + 60,
            }
            self.state.requests[record["id"]] = record
            return self._json(200, {**record, "app": "GOTG game"})
        record = self.state.requests.get(rest)
        if record is None or record["user"] != who:
            return self._json(404, {"error": "no such request"})
        if record["install"] and self.command == "GET":
            self._install_step(record)
        if self.command == "POST":
            asked = json.loads(body or b"null")
            record.update(state=asked["state"], reason=asked.get("reason", ""), updated_at=int(time.time()))
        return self._json(200, record)

    def _install_step(self, record):
        """The host's next word on an install: each read moves it one step, as if the host had posted it."""
        if record["state"] in ("ended", "refused"):
            return
        step = self.state.steps.get(record["id"], 0) + 1
        self.state.steps[record["id"]] = step
        state, reason = INSTALL_STEPS[min(step, len(INSTALL_STEPS) - 1)]
        if record["game"] == REFUSED and state == "ended":
            state, reason = "refused", REFUSAL
        if state == "ended":
            build = record["game"] + (f".{record['variant']}" if record.get("variant") else "")
            self.state.installed.setdefault(record["host"], set()).add(build)
        record.update(state=state, reason=reason.format(host=record["host"]), updated_at=int(time.time()))

    def _play(self, who, name, what, body):
        if self._own(who, name) is None:
            return self._json(404, {"error": f"no host of yours named {name!r} is streaming"})
        if what == "reach":
            return self._json(200, {"address": "192.168.0.20", "port": 48100, **REACH.get(name, REACH["attic"])})
        # No bridge here: the request it would have started is said to be refused, as a host would.
        for record in self.state.requests.values():
            if record["host"] == name and record["state"] == "pending" and b"a=x-gotg-app:game" in body:
                record.update(state="refused", reason="the mock has no host to start the game")
        return self._send(409, f"{name} is the mock's: there is no bridge behind it".encode(), "text/plain")

    def _saves(self, who, m, query, body):
        attr, what, gen = m.groups()
        store = self.state.saves
        if self.command == "PUT":
            parent = self.headers.get("X-Gotg-Parent", "")
            device = clean_device(self.headers.get("X-Gotg-Device", ""))
            published = store.save(who, attr, body, parent, device, force="force" in query)
            return self._json(published.status, published.meta)
        head = store.meta(who, attr)
        if not head:
            return self._json(404, {"error": "nothing has been pushed"})
        if what == "meta":
            return self._json(200, head)
        if what == "history":
            return self._json(200, {"generations": store.history(who, attr)})
        found = store.generation_path(who, attr, int(gen)) if gen else (store.bundle_path(who, attr), head)
        if not found or not found[0]:
            return self._json(404, {"error": "not kept"})
        path, record = found
        extra = {"X-Gotg-Generation": str(record["generation"]), "X-Gotg-Hash": record["hash"]}
        return self._send(200, path.read_bytes(), "application/zstd", extra)

    def _admin(self, path, body):
        s = self.state
        if path == "/admin/info":
            return self._json(200, {"public_url": "http://mock"})
        if path == "/admin/tokens" and self.command == "GET":
            return self._json(200, {"tokens": s.tokens})
        if path == "/admin/invites" and self.command == "GET":
            return self._json(200, {"invites": s.invites})
        if path == "/admin/invites":
            asked = json.loads(body)
            return self._json(200, {"name": asked["name"], "user": asked.get("user", ""), "code": "gotgi_MOCKCODE"})
        if self.command == "DELETE" and path.startswith("/admin/tokens/"):
            name = path.rsplit("/", 1)[1]
            for t in s.tokens:
                if t["name"] == name and not t["revoked_at"]:
                    t["revoked_at"] = 1700002000
                    return self._json(200, {"revoked": name})
            return self._json(404, {"error": "nothing live"})
        self._json(404, {"error": "no"})

    do_GET = do_PUT = do_POST = do_DELETE = _route


def serve(port: int = 0) -> ThreadingHTTPServer:
    Handler.state = State()
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


if __name__ == "__main__":
    server = serve(int(sys.argv[1]) if len(sys.argv) > 1 else 8099)
    print(f"http://127.0.0.1:{server.server_port}/ui/  (sign in: /auth/login?as=admin)")
    threading.Event().wait()
