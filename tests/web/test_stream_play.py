"""The browser client: /stream/play's page and relay, the gate on the host, and the pad packets."""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path[:0] = [str(ROOT / "tests" / "service"), str(ROOT / "src" / "bridge")]
import gotg_stream_bridge as bridge  # noqa: E402
from harness import free_port, send, serve, serve_stub  # noqa: E402

from gotg.hosts import HostStore  # noqa: E402
from gotg.service import stream_play_page as play  # noqa: E402
from gotg.service.app import Config  # noqa: E402
from gotg.tokens import TokenStore  # noqa: E402

DESK = {"name": "desk", "backend": "sunshine", "address": "127.0.0.1", "port": 47989, "gpu": "", "capacity": 1}
OFFER = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\na=x-moonlight-mode:1920x1080x60\r\nm=video 9 UDP 96\r\n"


class FakeBridge(BaseHTTPRequestHandler):
    """moonlight-web-stream's API as far as the gate uses it."""

    seen: list = []

    def log_message(self, *args):
        pass

    def _answer(self, code, body=b"", kind="application/json", extra=None):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for key, value in (extra or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def _record(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length).decode() if length else ""
        self.seen.append((self.command, self.path, self.headers.get("X-Forwarded-User"), body))

    def do_GET(self):  # noqa: N802
        self._record()
        if self.path == "/api/hosts":
            self._answer(200, b'{"hosts":[{"host_id":7,"paired":"Paired"}]}\n', "application/x-ndjson")
        elif self.path == "/api/apps?host_id=7":
            self._answer(200, b'{"apps":[{"app_id":1,"title":"Desktop"},{"app_id":42,"title":"GOTG"}]}')
        else:
            self._answer(404)

    def do_POST(self):  # noqa: N802
        self._record()
        if self.path == "/api/host/stream/webrtc":
            self._answer(201, b"v=0 answer", "application/sdp", {"Location": "/api/host/stream/webrtc/5"})
        else:
            self._answer(404)

    def do_PATCH(self):  # noqa: N802
        self._record()
        self._answer(204)

    do_DELETE = do_PATCH


@pytest.fixture
def people(tmp_path):
    tokens = TokenStore(db=tmp_path / "tokens.db")
    minted = {name: tokens.claim(tokens.mint_invite(name))[1] for name in ("alice-pc", "alice-deck", "bob-pc")}
    tokens.grant("alice", "stream")
    tokens.grant("bob", "stream")
    return tokens, minted


@pytest.fixture
def world(tmp_path, people, monkeypatch):
    """The service, alice's desk registered, its gate and a fake bridge behind it."""
    FakeBridge.seen = []
    tokens, minted = people
    hosts = HostStore(db=tmp_path / "hosts.db")
    with serve(Config(token="client-token"), hosts=hosts, token_store=tokens) as svc, serve_stub(FakeBridge) as fake:
        assert send(f"{svc.url}/stream/hosts", "POST", minted["alice-pc"], json.dumps(DESK).encode())[0] == 200
        gate = make_gate(svc.url, minted["alice-pc"], "desk", fake.port)
        monkeypatch.setattr(play, "GATE_PORT", gate.server_port)
        try:
            yield svc, minted, gate
        finally:
            gate.shutdown()
            gate.server_close()


def make_gate(service: str, token: str, name: str, bridge_port: int) -> ThreadingHTTPServer:
    handler = type("TestGate", (bridge.Gate,), {"log_message": lambda *a: None})
    handler.name, handler.service, handler.token, handler.bridge = name, service, token, bridge.Bridge(bridge_port)
    server = ThreadingHTTPServer(("127.0.0.1", free_port()), handler)
    threading.Thread(target=lambda: server.serve_forever(poll_interval=0.05), daemon=True).start()
    return server


def offer(svc, token, host="desk", body=OFFER):
    return send(
        f"{svc.url}/stream/play/{host}/webrtc", "POST", token, body.encode(), {"Content-Type": "application/sdp"}
    )


def at_gate(gate, method, path, body=b"", ticket=""):
    headers = {"X-GOTG-Ticket": ticket, "Content-Type": "application/sdp"}
    return send(f"http://127.0.0.1:{gate.server_port}{path}", method, None, body or None, headers)


# --- the page ------------------------------------------------------------------


def test_the_page_is_static_and_served_without_a_token(world):
    svc, _, _ = world
    status, headers, body = svc.call("GET", "/stream/play/desk", token=None)
    assert status == 200 and headers["Content-Type"].startswith("text/html")
    assert b'src="-/app.js"' in body
    assert headers["Content-Security-Policy"] == play.POLICY
    status, headers, body = svc.call("GET", "/stream/play/-/pads.js", token=None)
    assert status == 200 and headers["Content-Type"].startswith("text/javascript") and b"controllerState" in body


@pytest.mark.parametrize("path", ["/stream/play/-/../app.py", "/stream/play/-/nope.js", "/stream/play/Not_A-Name!"])
def test_nothing_else_is_served_before_authentication(world, path):
    svc, _, _ = world
    assert svc.call("GET", path, token=None)[0] in (400, 401, 404)


# --- the relay -----------------------------------------------------------------


def test_an_offer_reaches_the_owners_host_through_its_gate(world):
    svc, minted, _ = world
    status, headers, body = offer(svc, minted["alice-deck"])
    assert status == 201, body
    assert body == b"v=0 answer" and headers["Location"] == "webrtc/5"
    method, path, user, sdp = FakeBridge.seen[-1]
    assert (method, path, user) == ("POST", "/api/host/stream/webrtc", bridge.BRIDGE_USER)
    # The page asks for the mode; the host and the app are the bridge's to say.
    assert "a=x-moonlight-mode:1920x1080x60\r\n" in sdp
    assert "a=x-moonlight-host-id:7\r\na=x-moonlight-app-id:42\r\nm=video" in sdp


def test_the_stream_is_stopped_through_the_same_gate(world):
    svc, minted, _ = world
    assert send(f"{svc.url}/stream/play/desk/webrtc/5", "DELETE", minted["alice-deck"])[0] == 204
    assert [(m, p) for m, p, _, _ in FakeBridge.seen] == [("DELETE", "/api/host/stream/webrtc/5")]


def test_nobody_reaches_another_persons_host(world):
    svc, minted, _ = world
    status, _, body = offer(svc, minted["bob-pc"])
    assert status == 404 and b"no host of yours" in body
    assert FakeBridge.seen == []


@pytest.mark.parametrize(
    ("method", "path", "kind"),
    [
        ("GET", "/stream/play/desk/webrtc", "application/sdp"),
        ("POST", "/stream/play/desk/webrtc/5", "application/sdp"),
        ("POST", "/stream/play/desk/webrtc", "application/json"),
        ("DELETE", "/stream/play/desk/webrtc/../hosts", ""),
        ("PUT", "/stream/play/desk/webrtc/5", "application/sdp"),
    ],
)
def test_the_relay_passes_on_signalling_and_nothing_else(world, method, path, kind):
    svc, minted, _ = world
    status, _, _ = send(f"{svc.url}{path}", method, minted["alice-pc"], b"x", {"Content-Type": kind})
    assert status in (400, 404, 405, 415)
    assert FakeBridge.seen == []


def test_a_gate_nobody_answers_on_is_said_plainly(world, monkeypatch):
    svc, minted, _ = world
    monkeypatch.setattr(play, "GATE_PORT", free_port())
    status, _, body = offer(svc, minted["alice-pc"])
    assert status == 502 and b"open in its firewall" in body
    status, _, body = svc.call("GET", "/stream/play/desk/reach", token=minted["alice-pc"])
    said = json.loads(body)
    assert status == 200 and said["reachable"] is False and "TCP" in said["error"]


def test_reach_says_yes_when_the_gate_answers(world):
    svc, minted, gate = world
    status, _, body = svc.call("GET", "/stream/play/desk/reach", token=minted["alice-pc"])
    assert json.loads(body) == {"reachable": True, "address": "127.0.0.1", "port": gate.server_port, "error": ""}


# --- the gate ------------------------------------------------------------------


def test_the_gate_wants_a_ticket(world):
    _, _, gate = world
    assert at_gate(gate, "POST", "/webrtc", OFFER.encode())[0] == 403
    assert FakeBridge.seen == []


def test_a_ticket_fits_only_the_body_it_was_made_for(world):
    _, _, gate = world
    ticket = play.issue(play.ticket_key("client-token"), "alice", "desk", "POST", "webrtc", b"other", 2e9 - 60)
    assert at_gate(gate, "POST", "/webrtc", OFFER.encode(), ticket)[0] == 403
    ticket = play.issue(play.ticket_key("client-token"), "alice", "desk", "POST", "webrtc", OFFER.encode(), 0)
    assert at_gate(gate, "POST", "/webrtc", OFFER.encode(), ticket)[0] == 403  # long expired


def test_a_ticket_for_one_host_does_not_open_another(world, people):
    svc, minted, gate = world
    # Bob's own gate, his own token, a ticket made out to alice's desk.
    send(f"{svc.url}/stream/hosts", "POST", minted["bob-pc"], json.dumps({**DESK, "name": "den"}).encode())
    bobs = make_gate(svc.url, minted["bob-pc"], "den", gate.server_port)
    try:
        ticket = play.issue(play.ticket_key("client-token"), "alice", "desk", "POST", "webrtc", b"x", 2e9)
        assert at_gate(bobs, "POST", "/webrtc", b"x", ticket)[0] == 403
    finally:
        bobs.shutdown()
        bobs.server_close()


@pytest.mark.parametrize(("method", "path"), [("POST", "/api/pair"), ("POST", "/api/host"), ("GET", "/api/hosts")])
def test_pairing_and_the_bridge_api_are_not_on_the_network(world, method, path):
    _, _, gate = world
    assert at_gate(gate, method, path, b"{}")[0] == 404
    assert FakeBridge.seen == []


def test_the_ticket_route_wants_the_hosts_owner(world):
    svc, minted, _ = world
    ticket = play.issue(play.ticket_key("client-token"), "alice", "desk", "POST", "webrtc", b"x", 2e9)
    asked = {"X-GOTG-Ticket": ticket, "X-GOTG-Request": f"POST webrtc {play.body_hash(b'x')}"}
    assert svc.call("GET", "/stream/play/-/ticket", headers=asked, token=minted["alice-pc"])[0] == 200
    assert svc.call("GET", "/stream/play/-/ticket", headers=asked, token=minted["bob-pc"])[0] == 403


# --- pure parts ------------------------------------------------------------------


def test_session_attributes_replace_and_sit_before_the_media():
    sdp = "v=0\na=x-moonlight-host-id:99\nm=audio 9\na=mid:0"
    out = bridge.with_session_attrs(sdp, {"x-moonlight-host-id": "7"})
    assert out == "v=0\na=x-moonlight-host-id:7\nm=audio 9\na=mid:0"


def test_the_default_name_matches_gotg_stream_host():
    assert bridge.default_name("My-Desk.lan") == "my-desk"
    assert bridge.default_name("") == "gotg"


def test_the_bridge_is_configured_loopback_only():
    config = bridge.bridge_config(bridge.UDP_PORTS)
    assert config["web_server"]["bind_address"].startswith("127.0.0.1:")
    assert config["webrtc"]["ice_servers"] == []


@pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")
def test_pad_packets_match_moonlight_common():
    script = f"""
    import * as p from {json.dumps(str(ROOT / "src/gotg/service/static/stream/pads.js"))};
    const button = (_, i) => ({{ pressed: i === 0 || i === 12, value: i === 7 ? 1 : 0 }});
    const pad = {{ buttons: Array.from({{ length: 17 }}, button), axes: [1, -1, 0, 0.5] }};
    const s = p.stateOf(pad);
    const hex = (b) => Buffer.from(b).toString("hex");
    console.log(JSON.stringify({{ s, state: hex(p.controllerState(0, 1, s)), arrival: hex(p.arrival(2)) }}));
    """
    out = json.loads(
        subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True).stdout
    )
    assert out["s"] == {"buttons": 0x1001, "lt": 0, "rt": 255, "lx": 32767, "ly": 32767, "rx": 0, "ry": -16383}
    # type 0x0206, len 34, input len 30 (big-endian), magic 0x0c, then the gen-5 multi-controller body.
    state = ["0602", "2200", "0000001e", "0c000000", "1a00", "0000", "0100", "1400", "0110", "00", "ff"]
    state += ["ff7f", "ff7f", "0000", "01c0", "9c00", "0000", "5500"]
    assert out["state"] == "".join(state)
    arrival = ["0602", "1000", "0000000c", "04000055", "02", "01", "0100", "fff70000"]
    assert out["arrival"] == "".join(arrival)
