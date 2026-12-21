"""`/stream/play`: the browser client's page, its signalling relay and the gate's questions.

    GET    /stream/play/<host>                    the page (before authentication; static)
    POST   /stream/play/<host>/webrtc             an SDP offer, relayed to the host's gate
    DELETE /stream/play/<host>/webrtc/<id>        the stream stopped, relayed
    GET    /stream/play/-/ticket                  the gate asks whether a ticket is good
    GET    /stream/play/<host>/reach              whether this service reaches the host's gate, and
                                                  whether its bridge can start one game ("GOTG game")

Only the caller's own hosts are reachable: the registry's lookup, with its owner, is
the whole of the authorisation. stream_play_page.py says why the relay carries tickets.
"""

from __future__ import annotations

import socket
import urllib.error
import urllib.request

from .._http import NO_REDIRECT_OPENER
from ..hosts import NAME_RE, SHARED_OWNER, allow_networks, refused
from . import stream_play_page as play

# A POST waits for the bridge to launch the app on the host and gather its ICE
# candidates, which takes seconds; the rest are quick.
RELAY_TIMEOUT = 30
REACH_TIMEOUT = 3

# Cloudflare, in front of the site, swaps an origin 502 or 504 for its own HTML
# page, and the person read that page instead of our sentence. A 503 passes.
UNREACHABLE = 503
# A refusal from the gate or the bridge is shown to the person; never a page of it.
MAX_REASON = 300

# No PATCH: the page sends its offer with every ICE candidate in it, so nothing trickles.
SDP_TYPES = {"POST": "application/sdp", "DELETE": ""}


class StreamPlayRoutes:
    def _serve_stream_play_page(self, clean: str) -> bool:
        """The page and its files, before authentication. Whether it answered."""
        if self.listener == "admin" or self.command not in ("GET", "HEAD") or not clean.startswith("stream/play/"):
            return False
        found = play.page_for(clean)
        if found is None:
            return False
        self.close_connection = True
        body, content_type = found
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Security-Policy", play.POLICY)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Frame-Options", "DENY")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)
        return True

    def _stream_play(self, rest: str, body: bytes | None, principal: str) -> None:
        if self.hosts is None:
            self._problem(503, "this service holds no stream hosts store")
            return
        segments = [s for s in rest.partition("?")[0].split("/") if s][1:]
        owner = self._stream_owner(principal)
        if owner is None:
            return
        if segments == ["-", "ticket"]:
            self._stream_ticket(owner)
        elif len(segments) == 2 and segments[1] == "reach":
            self._stream_reach(owner, segments[0])
        elif 2 <= len(segments) <= 3 and segments[1] == "webrtc":
            self._stream_relay(owner, segments[0], "/".join(segments[1:]), body or b"")
        else:
            self._problem(404, "nothing lives there under /stream/play")

    def _own_host(self, owner: str, name: str) -> dict | None:
        """The caller's own host of that name, or None once a 404 has been sent.
        The same 404 whether the name is somebody else's or nobody's."""
        if NAME_RE.match(name) and owner != SHARED_OWNER:
            for host in self.hosts.visible(owner):
                if host["name"] == name and host["owner"] == owner:
                    return host
        self._problem(404, f"no host of yours named {name!r} is streaming")
        return None

    def _gate_ip(self, host: dict) -> str:
        """The IP to reach the host's gate on, resolved once here so a name cannot
        resolve elsewhere by the time of the connection. OSError if it does not
        resolve; Refused if it is an address the service must not reach."""
        infos = socket.getaddrinfo(host["address"], host["gate"], type=socket.SOCK_STREAM)
        ips = [info[4][0] for info in infos]
        allow = allow_networks(self.config.stream_allow_networks)
        if not ips or any(refused(ip, allow) for ip in ips):
            raise Refused(f"{host['address']} is a loopback, link-local or cluster-internal address")
        return ips[0]

    def _stream_relay(self, owner: str, name: str, path: str, body: bytes) -> None:
        wanted = SDP_TYPES.get(self.command)
        if wanted is None or (path == "webrtc") != (self.command == "POST"):
            self._problem(405, "a stream starts with POST to webrtc and stops with DELETE at webrtc/<id>")
            return
        if path != "webrtc" and not play.STREAM_ID_RE.match(path.partition("/")[2]):
            self._problem(400, "not a stream id")
            return
        if wanted and self.headers.get("Content-Type", "").split(";")[0].strip() != wanted:
            self._problem(415, f"this wants {wanted}")
            return
        host = self._own_host(owner, name)
        if host is None:
            return
        try:
            ip = self._gate_ip(host)
        except Refused as error:
            self._problem(403, f"{error}: this service does not relay there")
            return
        except OSError as error:
            self._problem(UNREACHABLE, _unreachable(name, host, error))
            return
        key = play.ticket_key(self.config.token)
        ticket = play.issue(key, owner, name, self.command, path, body, self.clock())
        request = urllib.request.Request(
            play.gate_url(ip, host["gate"], path),
            data=body if self.command != "DELETE" else None,
            method=self.command,
        )
        request.add_header("X-GOTG-Ticket", ticket)
        if wanted:
            request.add_header("Content-Type", wanted)
        try:
            with NO_REDIRECT_OPENER.open(request, timeout=RELAY_TIMEOUT) as response:  # noqa: S310
                status, payload, headers = response.status, response.read(), response.headers
        except urllib.error.HTTPError as error:
            status, payload, headers = error.code, error.read(), error.headers
        except (urllib.error.URLError, OSError, ValueError) as error:
            self._problem(UNREACHABLE, _unreachable(name, host, error))
            return
        if status >= 400:
            self._problem(UNREACHABLE if status in (502, 504) else status, _reason(name, status, payload))
            return
        extra = {}
        location = (headers or {}).get("Location", "")
        stream_id = location.rstrip("/").rpartition("/")[2]
        if status == 201 and play.STREAM_ID_RE.match(stream_id):
            # Relative to .../<host>/webrtc, so a path prefix survives.
            extra["Location"] = f"webrtc/{stream_id}"
        kind = (headers or {}).get("Content-Type", "application/octet-stream") if payload else "text/plain"
        if kind.split(";")[0].strip() not in ("application/sdp", "application/json", "text/plain"):
            kind = "application/octet-stream"
        self._send(status, payload, kind, extra)

    def _stream_ticket(self, owner: str) -> None:
        """The gate asks, with its host's own token, whether a ticket is good for
        the request it holds. Good means signed here, unexpired, for exactly that
        request, from the owner of this very token, for a host they own."""
        if self.command != "GET":
            self._problem(405, "a ticket is checked with GET")
            return
        method, _, rest = self.headers.get("X-GOTG-Request", "").partition(" ")
        path, _, digest = rest.partition(" ")
        found = play.verify(
            play.ticket_key(self.config.token),
            self.headers.get("X-GOTG-Ticket", ""),
            method,
            path,
            digest,
            self.clock(),
        )
        if found is None or found["user"] != owner or not NAME_RE.match(str(found["host"])):
            self._problem(403, "not a ticket for this host's owner")
            return
        if not any(h["name"] == found["host"] and h["owner"] == owner for h in self.hosts.visible(owner)):
            self._problem(403, "not a ticket for this host's owner")
            return
        self._json(200, found)

    def _stream_reach(self, owner: str, name: str) -> None:
        """Whether the gate on this host answers from here, said plainly."""
        host = self._own_host(owner, name)
        if host is None:
            return
        udp, game = "", False
        try:
            url = play.gate_url(self._gate_ip(host), host["gate"], "healthz")
            with NO_REDIRECT_OPENER.open(url, timeout=REACH_TIMEOUT) as response:  # noqa: S310
                said = response.read(256).decode("utf-8", "replace")
            ok = response.status == 200 and said.startswith("gotg-stream-bridge")
            udp = play.udp_range(said) if ok else ""
            game = ok and play.offers_game(said)
            error = "" if ok else f"something else answers on {host['address']}:{host['gate']}"
        except Refused as failure:
            ok, error = False, f"{failure}: this service does not connect there"
        except urllib.error.HTTPError as failure:
            failure.close()
            ok, error = False, f"something else answers on {host['address']}:{host['gate']} ({failure.code})"
        except (urllib.error.URLError, OSError, ValueError) as failure:
            ok, error = False, _unreachable(name, host, failure)
        self._json(
            200,
            {
                "reachable": ok,
                "address": host["address"],
                "port": host["gate"],
                "udp": udp,
                "game": game,
                "error": error,
            },
        )


class Refused(Exception):
    """A host's address is one the service must not connect to (hosts.refused)."""


def _unreachable(name: str, host: dict, error: object) -> str:
    reason = getattr(error, "reason", error)
    where = f"{host['address']}:{host['gate']}"
    return (
        f"the bridge on {name} ({where}) did not answer ({reason}): "
        f"is gotg-stream-bridge running there, and is TCP {host['gate']} open in its firewall?"
    )


def _reason(name: str, status: int, payload: bytes) -> str:
    """What the gate said, as one short line, or what its status means if that was not text."""
    text = " ".join(payload.decode("utf-8", "replace").split())
    if not text or "<" in text or len(text) > MAX_REASON:
        return f"the bridge on {name} answered {status}"
    return text
