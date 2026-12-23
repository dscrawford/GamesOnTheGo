"""The browser client: `/stream/play/<host>` and the tickets its relay carries.

The page is static (it holds no secret: the session cookie is the credential) and
plays one of the caller's own stream hosts over WebRTC, through the bridge beside
that host (src/bridge). Its signalling goes through this service, never straight to
the host, so who may reach a host is the registry's answer and nobody else's. Each
request relayed to a host's gate carries a ticket: who asked, for which host, and
the hash of exactly what is relayed, signed here. The gate has no key; it asks this
service whether a ticket is good, with the host's own token. docs/streaming-plan.md,
"Browser client".
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import re
from pathlib import Path

from ..hosts import NAME_RE

STATIC = Path(__file__).parent / "static" / "stream"

# Where the page's own files live. "-" is never a host name (NAME_RE), so a host
# cannot shadow them.
ASSETS = "stream/play/-/"

# Long enough for a relay to cross the LAN and the gate to ask back, short enough
# that a ticket overheard on the LAN is stale before it is useful -- and it only
# ever fits the one body it was made for anyway.
TICKET_TTL = 30

# WebRTC is not governed by connect-src, so the page needs nothing off its origin:
# signalling is same-origin and the media arrives over the peer connection.
POLICY = (
    "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
    "media-src 'self' blob:; img-src 'self' data:; base-uri 'none'; form-action 'none'; "
    "frame-ancestors 'none'"
)

# The bridge's stream ids are integers; nothing else is relayed as a path.
STREAM_ID_RE = re.compile(r"^[0-9]{1,10}$")

PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>GOTG: play in the browser</title>
<link rel="stylesheet" href="-/style.css">
</head>
<body>
<main id="stage">
  <video id="screen" autoplay playsinline></video>
  <div id="cover" hidden></div>
  <div id="touchpad" hidden></div>
  <div id="bar">
    <span id="host"></span>
    <span id="status">Not connected</span>
    <span id="pads"></span>
    <span id="stats"></span>
    <button id="go" type="button">Play</button>
    <button id="stop" type="button" hidden>Stop</button>
    <button id="sound" type="button" hidden>Sound on</button>
    <button id="touch" type="button" hidden>Touch controls</button>
    <button id="decode" type="button" hidden>Decoder: browser</button>
    <button id="full" type="button">Fullscreen</button>
  </div>
</main>
<script type="module" src="-/app.js"></script>
</body>
</html>
"""

_TYPES = {
    ".js": "text/javascript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
}


def page_for(clean: str) -> tuple[bytes, str] | None:
    """The page or one of its files for this path, or None if it is neither."""
    if clean.startswith(ASSETS):
        name = clean[len(ASSETS) :]
        found = STATIC / name
        if "/" in name or found.suffix not in _TYPES or not found.is_file():
            return None
        return found.read_bytes(), _TYPES[found.suffix]
    host = clean.removeprefix("stream/play/")
    if host != clean and NAME_RE.match(host):
        return PAGE.encode(), "text/html; charset=utf-8"
    return None


def ticket_key(secret: str) -> bytes:
    """The tickets' key, derived from a secret every pod of a deployment shares."""
    return hashlib.sha256(b"gotg-stream-ticket\0" + secret.encode()).digest()


def body_hash(body: bytes) -> str:
    return hashlib.sha256(body).hexdigest()


def issue(key: bytes, user: str, host: str, method: str, path: str, body: bytes, now: float) -> str:
    """A ticket for one relayed request: `<payload>.<mac>`, both URL-safe."""
    payload = {"u": user, "h": host, "m": method, "p": path, "b": body_hash(body), "e": int(now) + TICKET_TTL}
    raw = base64.urlsafe_b64encode(json.dumps(payload, separators=(",", ":")).encode()).decode().rstrip("=")
    return f"{raw}.{hmac.new(key, raw.encode(), hashlib.sha256).hexdigest()}"


def verify(key: bytes, ticket: str, method: str, path: str, digest: str, now: float) -> dict | None:
    """The ticket's `{user, host}` if it is ours, unexpired, and for exactly this request."""
    raw, _, mac = ticket.partition(".")
    # Bytes: compare_digest raises TypeError on a non-ASCII str, from a forged header.
    expected = hmac.new(key, raw.encode(), hashlib.sha256).hexdigest().encode()
    if not raw or not hmac.compare_digest(mac.encode(), expected):
        return None
    try:
        payload = json.loads(base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4)))
    except ValueError:
        return None
    if not isinstance(payload, dict) or not isinstance(payload.get("e"), int) or payload["e"] < now:
        return None
    if (payload.get("m"), payload.get("p"), payload.get("b")) != (method, path, digest):
        return None
    return {"user": payload.get("u"), "host": payload.get("h")}


def udp_range(healthz: str) -> str:
    """The WebRTC ports a gate's healthz names (`... udp 48110-48119`), or ""."""
    found = re.search(r"\budp ([0-9]{1,5}-[0-9]{1,5})\b", healthz)
    return found.group(1) if found else ""


def offers_game(healthz: str) -> bool:
    """Whether a gate's healthz says its bridge can start "GOTG game" (`... game`)."""
    return healthz.startswith("gotg-stream-bridge ") and "game" in healthz.split()[2:]


def gate_url(address: str, port: int, path: str) -> str:
    """The gate's URL for a host the registry holds (an IPv6 literal in brackets)."""
    where = f"[{address}]" if ":" in address else address
    return f"http://{where}:{port}/{path}"
