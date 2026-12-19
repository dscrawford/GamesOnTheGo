"""The browser client: /stream/play's page and relay, the gate on the host, and the pad packets."""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path[:0] = [str(ROOT / "tests" / "service"), str(ROOT / "src" / "bridge")]
import gotg_stream_bridge as bridge  # noqa: E402
from harness import free_port, send, serve, serve_stub  # noqa: E402

from gotg.hosts import HostStore  # noqa: E402
from gotg.service import routes_stream_play as routes  # noqa: E402
from gotg.service import stream_play_page as play  # noqa: E402
from gotg.service.app import Config  # noqa: E402
from gotg.tokens import TokenStore  # noqa: E402

DESK = {"name": "desk", "backend": "sunshine", "address": "127.0.0.1", "port": 47989, "gpu": "", "capacity": 1}
OFFER = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\na=x-moonlight-mode:1920x1080x60\r\nm=video 9 UDP 96\r\n"


class FakeBridge(BaseHTTPRequestHandler):
    """moonlight-web-stream's API as far as the gate uses it."""

    seen: list = []
    apps = b'{"apps":[{"app_id":1,"title":"Desktop"},{"app_id":42,"title":"GOTG"},{"app_id":43,"title":"GOTG game"}]}'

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
            self._answer(200, self.apps)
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
        gate = make_gate(svc.url, minted["alice-pc"], "desk", fake.port)
        register(svc, minted["alice-pc"], gate=gate.server_port)
        try:
            yield svc, minted, gate
        finally:
            gate.shutdown()
            gate.server_close()


def register(svc, token, **fields):
    body = json.dumps({**DESK, **fields}).encode()
    assert send(f"{svc.url}/stream/hosts", "POST", token, body)[0] == 200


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
    assert b'src="-/app.js"' in body and b'<div id="cover" hidden></div>' in body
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


def test_an_offer_for_one_game_starts_gotg_game_and_says_nothing_else(world):
    svc, minted, _ = world
    status, _, body = offer(svc, minted["alice-deck"], body=OFFER.replace("m=video", "a=x-gotg-app:game\r\nm=video"))
    assert status == 201, body
    sdp = FakeBridge.seen[-1][3]
    assert "a=x-moonlight-app-id:43\r\nm=video" in sdp and "x-gotg-app" not in sdp


class OlderHost(FakeBridge):
    """A host whose backend has the picker app and no "GOTG game" yet."""

    apps = b'{"apps":[{"app_id":1,"title":"Desktop"},{"app_id":42,"title":"GOTG"}]}'


def test_a_game_never_falls_back_to_the_picker():
    OlderHost.seen = []
    with serve_stub(FrontDoor) as door, serve_stub(OlderHost) as fake:
        gate = make_gate(door.url, "host-token", "desk", fake.port)
        try:
            game = OFFER.replace("m=video", "a=x-gotg-app:game\r\nm=video").encode()
            status, _, said = at_gate(gate, "POST", "/webrtc", game, "any")
            assert (status, said) == (409, b"desk has no 'GOTG game' app yet: it streams its GOTG picker only\n")
            assert at_gate(gate, "POST", "/webrtc", OFFER.encode(), "any")[0] == 201
            other = OFFER.replace("m=video", "a=x-gotg-app:Desktop\r\nm=video").encode()
            assert at_gate(gate, "POST", "/webrtc", other, "any")[0] == 400
        finally:
            gate.shutdown()
            gate.server_close()
    assert [p for m, p, _, _ in OlderHost.seen if m == "POST"] == ["/api/host/stream/webrtc"]


@pytest.mark.parametrize(
    ("healthz", "game"),
    [
        ("gotg-stream-bridge desk udp 48110-48119 game", True),
        ("gotg-stream-bridge desk udp 48110-48119", False),
        ("gotg-stream-bridge game udp 48110-48119", False),
        ("something game", False),
    ],
)
def test_reach_says_whether_the_bridge_starts_one_game(healthz, game):
    assert play.offers_game(healthz) is game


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


def test_a_gate_nobody_answers_on_is_said_plainly_in_a_status_cloudflare_passes(world):
    svc, minted, _ = world
    port = free_port()
    register(svc, minted["alice-pc"], gate=port)
    status, headers, body = offer(svc, minted["alice-pc"])
    # Cloudflare replaces an origin 502 or 504 with its own HTML page.
    assert status == 503 and headers["Content-Type"].startswith("application/json")
    assert f"127.0.0.1:{port}" in json.loads(body)["error"] and b"open in its firewall" in body
    status, _, body = svc.call("GET", "/stream/play/desk/reach", token=minted["alice-pc"])
    said = json.loads(body)
    assert status == 200 and said["reachable"] is False and f"TCP {port}" in said["error"]


def test_a_refusal_from_the_gate_arrives_as_a_problem(world, monkeypatch):
    svc, minted, _ = world
    monkeypatch.setattr(bridge.Bridge, "paired_host", lambda self: None)
    status, headers, body = offer(svc, minted["alice-pc"])
    assert status == 409 and headers["Content-Type"].startswith("application/json")
    assert "gotg-stream-bridge pair" in json.loads(body)["error"]


@pytest.mark.parametrize(
    ("status", "payload", "said"),
    [
        (502, b"<html><body>Bad gateway</body></html>", "the bridge on desk answered 502"),
        (500, b"x" * 400, "the bridge on desk answered 500"),
        (403, b"that ticket is for 'den'\n", "that ticket is for 'den'"),
    ],
)
def test_a_gates_answer_is_one_short_line_or_its_status(status, payload, said):
    assert routes._reason("desk", status, payload) == said


def test_a_gate_that_is_not_a_bridge_is_not_offered(world):
    svc, minted, _ = world
    with serve_stub(FakeBridge) as other:
        register(svc, minted["alice-pc"], gate=other.port)
        said = json.loads(svc.call("GET", "/stream/play/desk/reach", token=minted["alice-pc"])[2])
    assert said["reachable"] is False and "something else answers" in said["error"]


def test_reach_says_yes_and_names_the_bridges_udp_ports(world):
    svc, minted, gate = world
    status, _, body = svc.call("GET", "/stream/play/desk/reach", token=minted["alice-pc"])
    assert json.loads(body) == {
        "reachable": True,
        "address": "127.0.0.1",
        "port": gate.server_port,
        "udp": "48110-48119",
        "game": True,
        "error": "",
    }


def test_a_host_registered_without_a_gate_has_the_default_one(world):
    svc, minted, _ = world
    register(svc, minted["alice-pc"])
    listed = json.loads(svc.call("GET", "/stream/hosts", token=minted["alice-pc"])[2])
    assert [h["gate"] for h in listed["hosts"] if h["name"] == "desk"] == [48100]


# --- the gate ------------------------------------------------------------------


def test_the_gate_wants_a_ticket(world):
    _, _, gate = world
    assert at_gate(gate, "POST", "/webrtc", OFFER.encode())[0] == 403
    assert FakeBridge.seen == []


class FrontDoor(BaseHTTPRequestHandler):
    """The service behind Cloudflare: Python's own user agent is turned away (error 1010)."""

    def log_message(self, *args):
        pass

    def do_GET(self):  # noqa: N802
        named = not self.headers.get("User-Agent", "").startswith("Python-urllib")
        body = b'{"host": "desk"}' if named else b"error code: 1010\n"
        self.send_response(200 if named else 403)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def test_the_gate_asks_the_service_under_its_own_name():
    with serve_stub(FrontDoor) as door, serve_stub(FakeBridge) as fake:
        gate = make_gate(door.url, "host-token", "desk", fake.port)
        try:
            assert at_gate(gate, "POST", "/webrtc", OFFER.encode(), "any")[0] == 201
        finally:
            gate.shutdown()
            gate.server_close()


def test_a_refusal_that_is_not_the_services_is_not_called_one(monkeypatch):
    monkeypatch.setattr(bridge, "USER_AGENT", "Python-urllib/3")
    with serve_stub(FrontDoor) as door, serve_stub(FakeBridge) as fake:
        gate = make_gate(door.url, "host-token", "desk", fake.port)
        try:
            status, _, said = at_gate(gate, "POST", "/webrtc", OFFER.encode(), "any")
        finally:
            gate.shutdown()
            gate.server_close()
    assert status == 403
    assert b"could not be asked" in said and b"403" in said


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


# --- pairing with Wolf, no PIN typed ---------------------------------------------


class FakeWolf(BaseHTTPRequestHandler):
    """Wolf's API socket: a stranger's Moonlight and the bridge's own, both waiting."""

    pending: list = []
    entered: list = []
    done = threading.Event()

    def log_message(self, *args):
        pass

    def address_string(self):
        return "wolf.sock"

    def _json(self, value):
        body = json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802
        self._json({"requests": self.pending})

    def do_POST(self):  # noqa: N802
        self.entered.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        self.done.set()
        self._json({"success": True})


class PairingBridge(BaseHTTPRequestHandler):
    """moonlight-web-stream with no host yet: it adds one, then shows a PIN and waits."""

    added: list = []

    def log_message(self, *args):
        pass

    def do_GET(self):  # noqa: N802
        body = b'{"hosts":[]}\n'
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):  # noqa: N802
        asked = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.send_response(200)
        self.end_headers()
        if self.path == "/api/host":
            self.added.append(asked)
            self.wfile.write(b'{"host":{"host_id":3}}')
            return
        # Two lines, the second once the PIN is in: the bridge reads them as they come.
        FakeWolf.pending.append({"client_ip": "127.0.0.1", "pair_secret": "ours"})
        self.wfile.write(b'{"Pin":"4821"}\n')
        self.wfile.flush()
        FakeWolf.done.wait(5)
        self.wfile.write(b'{"Paired":{"host_id":3}}\n' if FakeWolf.done.is_set() else b'"PinWrong"\n')


@pytest.fixture
def wolf(tmp_path):
    import socketserver

    FakeWolf.pending = [{"client_ip": "192.168.0.50", "pair_secret": "strangers"}]
    FakeWolf.entered = []
    FakeWolf.done = threading.Event()
    PairingBridge.added = []
    path = str(tmp_path / "wolf.sock")
    server = type("UnixHTTP", (socketserver.ThreadingMixIn, socketserver.UnixStreamServer), {"daemon_threads": True})(
        path, FakeWolf
    )
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        yield path
    finally:
        server.shutdown()
        server.server_close()


def test_the_bridge_pairs_with_wolf_by_itself_and_with_nobody_else(wolf):
    with serve_stub(PairingBridge) as fake:
        args = bridge.argparse.Namespace(bridge_port=fake.port, host_port=47989, wolf=wolf)
        assert bridge.pair(args) is True
    assert PairingBridge.added == [{"address": "127.0.0.1", "http_port": 47989}]
    # The stranger's Moonlight stays waiting for a person with its PIN.
    assert FakeWolf.entered == [{"pair_secret": "ours", "pin": "4821"}]


def test_a_cluster_host_reads_its_service_and_token_from_the_pod(tmp_path, monkeypatch):
    (tmp_path / "token").write_text("host-token\n")
    monkeypatch.setenv("GOTG_SERVICE_URL", "https://gotg.example/")
    monkeypatch.setenv("GOTG_STREAM_HOST_TOKEN_FILE", str(tmp_path / "token"))
    monkeypatch.setenv("GOTG_STREAM_HOST_NAME", "cluster")
    assert bridge.read_api(tmp_path / "no-api.json") == ("https://gotg.example", "host-token")
    assert bridge.host_name(None) == "cluster"


def test_a_host_with_an_address_offers_browsers_that_one_alone():
    config = bridge.bridge_config((48299, 48308), 48290, "192.168.0.6")
    assert config["web_server"]["bind_address"] == "127.0.0.1:48290"
    assert config["webrtc"]["port_range"] == {"min": 48299, "max": 48308}
    assert config["webrtc"]["nat_1to1"] == {"ips": ["192.168.0.6"], "ice_candidate_type": "host"}
    assert "nat_1to1" not in bridge.bridge_config(bridge.UDP_PORTS)["webrtc"]


class RefusingBridge(FakeBridge):
    """Sunshine failed the launch: moonlight-web-stream says 500 and nothing more."""

    def do_POST(self):  # noqa: N802
        self._record()
        self._answer(500, b"", "text/plain")


@pytest.mark.parametrize(("ago", "said"), [(0, "desk cannot stream: its screen DP-3 is off"), (600, None)])
def test_a_launch_the_host_refused_is_answered_with_its_sentence(tmp_path, people, monkeypatch, ago, said):
    refusal = tmp_path / "stream-refusal.json"
    at = int(bridge.time.time()) - ago
    refusal.write_text(json.dumps({"at": at, "reason": "desk cannot stream: its screen DP-3 is off"}))
    monkeypatch.setenv("GOTG_STREAM_REFUSAL", str(refusal))
    tokens, minted = people
    hosts = HostStore(db=tmp_path / "hosts.db")
    config = Config(token="client-token")
    with serve(config, hosts=hosts, token_store=tokens) as svc, serve_stub(RefusingBridge) as fake:
        gate = make_gate(svc.url, minted["alice-pc"], "desk", fake.port)
        register(svc, minted["alice-pc"], gate=gate.server_port)
        try:
            status, _, body = offer(svc, minted["alice-deck"])
        finally:
            gate.shutdown()
            gate.server_close()
    assert status != 201
    reason = json.loads(body).get("error", "")
    if said:
        assert reason == said
    else:
        # One from an earlier launch is not this one's.
        assert "cannot stream" not in reason


def test_a_bridge_that_is_down_is_said_by_the_gate():
    status, body, _ = bridge.Bridge(free_port()).call("GET", "/hosts")
    assert status == 503 and b"moonlight-web-stream is not answering" in body


@pytest.mark.parametrize(("text", "ports"), [("48299-48308", (48299, 48308)), ("1-1", (1, 1))])
def test_udp_ranges_are_read_from_the_command_line(text, ports):
    assert bridge.port_range(text) == ports


@pytest.mark.parametrize("text", ["48308-48299", "0-5", "x-y", "48299"])
def test_a_udp_range_that_is_not_one_is_refused(text):
    with pytest.raises(bridge.argparse.ArgumentTypeError):
        bridge.port_range(text)


# --- what the page says ----------------------------------------------------------

CLOUDFLARE = "<!DOCTYPE html><html><head><title>dcraw.net | 502: Bad gateway</title></head><body>...</body></html>"


@pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")
@pytest.mark.parametrize(
    ("status", "kind", "text", "said"),
    [
        (
            503,
            "application/json",
            '{"error": "the bridge on cluster did not answer"}',
            "The bridge on cluster did not answer",
        ),
        (502, "text/html; charset=UTF-8", CLOUDFLARE, "The GOTG service answered 502: try again in a minute."),
        (409, "text/plain", "cluster is not paired with its bridge yet\n", "Cluster is not paired with its bridge yet"),
        (500, "text/plain", "<b>boom</b>", "The GOTG service answered 500: try again in a minute."),
        (404, "application/json", "not json", "The GOTG service answered 404."),
        (401, "application/json", '{"error": "x"}', "Sign in on the GOTG site first, then come back to this page."),
    ],
)
def test_the_page_says_a_problem_never_a_page_of_markup(status, kind, text, said):
    assert page_js("problem.js", f"p.problemText({status}, {json.dumps(kind)}, {json.dumps(text)})") == said


@pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")
def test_play_is_offered_only_for_a_host_whose_bridge_answers():
    down = {"reachable": False, "error": "the bridge on cluster (192.168.0.6:48289) did not answer"}
    assert page_js("problem.js", f"p.offering('cluster', {json.dumps(down)})") == {
        "play": False,
        "text": "cluster is not offering browser play: the bridge on cluster (192.168.0.6:48289) did not answer",
        "udp": "",
    }
    up = {"reachable": True, "udp": "48299-48308", "error": ""}
    assert page_js("problem.js", f"p.offering('cluster', {json.dumps(up)})")["udp"] == "48299-48308"
    # A game asked of a bridge that would start the picker instead is not offered.
    assert page_js("problem.js", f"p.offering('cluster', {json.dumps(up)}, true)") == {
        "play": False,
        "text": "cluster's browser bridge is older: it streams its GOTG picker only",
        "udp": "",
    }
    assert page_js("problem.js", f"p.offering('cluster', {json.dumps({**up, 'game': True})}, true)")["play"] is True


def page_js(module: str, expression: str):
    path = json.dumps(str(ROOT / "src/gotg/service/static/stream" / module))
    script = f"import * as p from {path}; console.log(JSON.stringify({expression}));"
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


@pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")
def test_the_page_script_parses():
    for name in ("app.js", "game.js"):
        subprocess.run(["node", "--check", str(ROOT / "src/gotg/service/static/stream" / name)], check=True)


class SunshinePairingBridge(BaseHTTPRequestHandler):
    """moonlight-web-stream pairing with Sunshine: the PIN now, the outcome once `entered` is set."""

    hosts: list = []
    entered = threading.Event()

    def log_message(self, *args):
        pass

    def do_GET(self):  # noqa: N802
        body = json.dumps({"hosts": self.hosts}).encode() + b"\n"
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):  # noqa: N802
        self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{"Pin":"5172"}\n')
        self.wfile.flush()
        self.wfile.write(b'{"Paired":{"host_id":1}}\n' if self.entered.wait(10) else b'"PinWrong"\n')


def run_bridge(*args: str) -> subprocess.Popen:
    """The bridge as the unit runs it: `python -I`, its stdout a pipe."""
    script = ROOT / "src" / "bridge" / "gotg_stream_bridge.py"
    return subprocess.Popen([sys.executable, "-I", str(script), *args], stdout=subprocess.PIPE, text=True)


def test_pair_json_hands_over_the_pin_through_a_pipe_before_it_is_entered():
    SunshinePairingBridge.hosts = [{"host_id": 1, "paired": "NotPaired"}]
    SunshinePairingBridge.entered = threading.Event()
    with serve_stub(SunshinePairingBridge) as fake:
        child = run_bridge("pair", "--json", "--bridge-port", str(fake.port))
        # Read while the bridge still waits: a buffered PIN would never arrive.
        assert json.loads(child.stdout.readline()) == {"pin": "5172"}
        SunshinePairingBridge.entered.set()
        assert json.loads(child.stdout.readline()) == {"paired": True}
        assert child.wait(10) == 0


def test_pair_json_says_already_paired_and_why_it_failed():
    SunshinePairingBridge.hosts = [{"host_id": 1, "paired": "Paired"}]
    with serve_stub(SunshinePairingBridge) as fake:
        child = run_bridge("pair", "--json", "--bridge-port", str(fake.port))
        assert json.loads(child.stdout.read()) == {"paired": True, "already": True}
        assert child.wait(10) == 0
    child = run_bridge("pair", "--json", "--bridge-port", str(free_port()))
    said = json.loads(child.stdout.read())
    assert said["paired"] is False and "not running" in said["error"]
    assert child.wait(10) == bridge.NOT_RUNNING


@pytest.mark.parametrize(("paired", "code"), [("Paired", 0), ("NotPaired", 1)])
def test_paired_answers_with_its_exit_code(paired, code):
    SunshinePairingBridge.hosts = [{"host_id": 1, "paired": paired}]
    with serve_stub(SunshinePairingBridge) as fake:
        assert run_bridge("paired", "--bridge-port", str(fake.port)).wait(10) == code
    assert run_bridge("paired", "--bridge-port", str(free_port())).wait(10) == bridge.NOT_RUNNING


class SessionsWolf(BaseHTTPRequestHandler):
    """Wolf's sessions API and event stream. A stop drops the session from the list at once,
    as Wolf's StopStreamEvent does; its app exits, its socket goes and a second stop follows later."""

    sessions: list = []
    stopped: list = []
    events: list = []
    runtime: Path = Path()
    exit_after = 0.3

    def log_message(self, *args):
        pass

    def address_string(self):
        return "wolf.sock"

    def _json(self, value):
        body = json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802
        if self.path != "/api/v1/events":
            self._json({"success": True, "sessions": SessionsWolf.sessions})
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        sent = len(SessionsWolf.events)
        try:
            while True:
                for event in SessionsWolf.events[sent:]:
                    self.wfile.write(event)
                    sent += 1
                self.wfile.flush()
                time.sleep(0.02)
        except OSError:
            return

    def do_POST(self):  # noqa: N802
        sid = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["session_id"]
        SessionsWolf.stopped.append(sid)
        FakeBridge.seen.append(("WOLF", f"stop {sid}", None, ""))
        SessionsWolf.sessions = [s for s in SessionsWolf.sessions if s["client_id"] != sid]
        stop = f'event: wolf::core::events::StopStreamEvent\ndata: {{"session_id": {sid}}}\n\n'.encode()
        SessionsWolf.events.append(stop)

        def app_exits():
            (SessionsWolf.runtime / f"wayland-{sid}").unlink(missing_ok=True)
            FakeBridge.seen.append(("WOLF", f"exited {sid}", None, ""))
            SessionsWolf.events.append(stop)

        threading.Timer(SessionsWolf.exit_after, app_exits).start()
        self._json({"success": True})


# Wolf's id for each of the bridge's clients (a hash of its certificate); "gotg"'s is node3's.
WOLF_IDS = {"gotg": "9353898261845063318", "gotg-game-1": "101", "gotg-game-2": "102", "gotg-game-3": "103"}
DECK = {"client_id": "77", "client_ip": "192.168.0.50", "app_id": "42"}


def mine(user, app):
    """One of the bridge's sessions, its compositor's socket made."""
    (SessionsWolf.runtime / f"wayland-{WOLF_IDS[user]}").touch()
    return {"client_id": WOLF_IDS[user], "client_ip": "127.0.0.1", "app_id": app}


class WolfBridge(FakeBridge):
    """moonlight-web-stream before Wolf: a launch resumes the client's session or starts one."""

    def do_POST(self):  # noqa: N802
        user = self.headers.get("X-Forwarded-User")
        sdp = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        self.seen.append((self.command, self.path, user, sdp))
        app = sdp.split("x-moonlight-app-id:")[1].split("\r")[0]
        if not any(s["client_id"] == WOLF_IDS[user] for s in SessionsWolf.sessions):
            SessionsWolf.sessions = [*SessionsWolf.sessions, mine(user, app)]
            (SessionsWolf.runtime / f"wayland-{WOLF_IDS[user]}").touch()
        self._answer(201, b"v=0 answer", "application/sdp", {"Location": f"/api/host/stream/webrtc/{len(self.seen)}"})


@pytest.fixture
def cluster(tmp_path, people, monkeypatch):
    """The cluster's gate, its bridge on Wolf, and Wolf's sessions API."""
    import socketserver

    monkeypatch.setenv("GOTG_BRIDGE_SETTLE", "0")
    WolfBridge.seen = FakeBridge.seen = []
    SessionsWolf.sessions, SessionsWolf.stopped, SessionsWolf.events = [], [], []
    SessionsWolf.runtime = tmp_path
    tokens, minted = people
    hosts = HostStore(db=tmp_path / "hosts.db")
    path = str(tmp_path / "wolf.sock")
    unix = type("UnixHTTP", (socketserver.ThreadingMixIn, socketserver.UnixStreamServer), {"daemon_threads": True})
    wolf = unix(path, SessionsWolf)
    threading.Thread(target=wolf.serve_forever, daemon=True).start()
    with serve(Config(token="client-token"), hosts=hosts, token_store=tokens) as svc, serve_stub(WolfBridge) as fake:
        gate = make_gate(svc.url, minted["alice-pc"], "desk", fake.port)
        gate.RequestHandlerClass.identities = bridge.Identities(path, bridge.Bridge(fake.port), tmp_path)
        register(svc, minted["alice-pc"], gate=gate.server_port)
        try:
            yield svc, minted["alice-deck"], tmp_path
        finally:
            gate.shutdown()
            gate.server_close()
            wolf.shutdown()
            wolf.server_close()


GAME_OFFER = OFFER.replace("m=video", "a=x-gotg-app:game\r\nm=video")


def launches():
    return [(user, sdp.split("x-moonlight-app-id:")[1][:2]) for m, _, user, sdp in WolfBridge.seen if m == "POST"]


def test_a_game_after_the_picker_launches_on_a_client_of_its_own(cluster):
    # node3: "GOTG game" right after the picker, on the picker's client id, sent no video.
    svc, deck, state = cluster
    SessionsWolf.sessions = [mine("gotg", "42"), DECK]
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    assert launches() == [("gotg-game-1", "43")]
    # The picker's paused session ends; the Deck's is not the bridge's to end.
    assert SessionsWolf.stopped == [WOLF_IDS["gotg"]]
    assert DECK in SessionsWolf.sessions
    assert json.loads((state / "identities.json").read_text())["ids"] == {"gotg-game-1": "101"}
    # Launched only once the picker's app has exited and its socket is gone.
    order = [p for m, p, _, _ in WolfBridge.seen if m in ("WOLF", "POST")]
    assert order == [f"stop {WOLF_IDS['gotg']}", f"exited {WOLF_IDS['gotg']}", "/api/host/stream/webrtc"]
    assert not (state / f"wayland-{WOLF_IDS['gotg']}").exists()


def test_one_game_after_another_takes_the_next_client(cluster):
    svc, deck, _ = cluster
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    assert [user for user, _ in launches()] == ["gotg-game-1", "gotg-game-2"]
    assert SessionsWolf.stopped == ["101"]


def test_with_every_game_client_busy_the_oldest_is_ended_and_waited_for(cluster):
    svc, deck, state = cluster
    (state / "identities.json").write_text(
        json.dumps(
            {
                "ids": {u: WOLF_IDS[u] for u in bridge.GAME_USERS},
                "used": {"gotg-game-1": 3, "gotg-game-2": 1, "gotg-game-3": 2},
            }
        )
    )
    SessionsWolf.sessions = [mine(u, "43") for u in bridge.GAME_USERS]
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    assert launches() == [("gotg-game-2", "43")]
    order = [p for m, p, _, _ in WolfBridge.seen if m in ("WOLF", "POST")]
    assert order[-1] == "/api/host/stream/webrtc" and {"stop 102", "exited 102"} <= set(order[:-1])


def test_the_picker_comes_back_to_its_own_session(cluster):
    svc, deck, _ = cluster
    SessionsWolf.sessions = [mine("gotg", "42"), mine("gotg-game-1", "43")]
    assert offer(svc, deck)[0] == 201
    assert launches() == [("gotg", "42")]
    assert SessionsWolf.stopped == ["101"]


def test_a_stream_is_closed_as_the_client_that_opened_it(cluster):
    svc, deck, _ = cluster
    _, headers, _ = offer(svc, deck, body=GAME_OFFER)
    assert send(f"{svc.url}/stream/play/desk/{headers['Location']}", "DELETE", deck)[0] == 204
    assert [(m, user) for m, _, user, _ in WolfBridge.seen if m == "DELETE"] == [("DELETE", "gotg-game-1")]


@pytest.mark.parametrize(
    ("live", "used", "chosen"),
    [
        (set(), {}, ("gotg-game-1", False)),
        ({"101"}, {}, ("gotg-game-2", False)),
        ({"101", "102", "103"}, {"gotg-game-1": 5, "gotg-game-2": 9, "gotg-game-3": 7}, ("gotg-game-1", True)),
    ],
)
def test_a_game_takes_a_free_client_least_recently_used(live, used, chosen):
    ids = {"gotg-game-1": "101", "gotg-game-2": "102", "gotg-game-3": "103"}
    assert bridge.choose_identity(list(bridge.GAME_USERS), ids, used, live) == chosen


def test_a_wolf_that_does_not_answer_lets_the_launch_go_on(tmp_path):
    assert bridge.own_sessions(str(tmp_path / "absent.sock")) == {}
    started = time.monotonic()
    bridge.end_sessions(str(tmp_path / "absent.sock"), {"1": "42"}, wait=0.3, settle=0)
    assert time.monotonic() - started < 3


def test_the_wait_is_logged_step_by_step(cluster, capsys):
    svc, deck, _ = cluster
    SessionsWolf.sessions = [mine("gotg", "42")]
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    said = [line.split("s ", 1)[1] for line in capsys.readouterr().err.splitlines() if " +" in line]
    assert said[0] == f"asked Wolf to end session {WOLF_IDS['gotg']} (app 42)"
    assert said[-1] == "settled 0s; launching"
    assert any(line.startswith("app exited") for line in said) and any("socket gone" in line for line in said)
