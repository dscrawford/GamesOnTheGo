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
from harness import refusing_port, send, serve, serve_stub  # noqa: E402

from gotg.hosts import HostStore  # noqa: E402
from gotg.service import routes_stream_play as routes  # noqa: E402
from gotg.service import stream_play_page as play  # noqa: E402
from gotg.service.app import Config  # noqa: E402
from gotg.tokens import TokenStore  # noqa: E402

# The fakes listen on loopback, which a real service refuses to relay to.
LOOPBACK = ("127.0.0.0/8",)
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
    with (
        serve(Config(token="client-token", stream_allow_networks=LOOPBACK), hosts=hosts, token_store=tokens) as svc,
        serve_stub(FakeBridge) as fake,
    ):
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
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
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
    with refusing_port() as port:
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


def test_a_non_ascii_ticket_is_refused_not_a_crash():
    # compare_digest raised TypeError on it and the request's thread died.
    key = play.ticket_key("client-token")
    assert play.verify(key, "abc.é" * 3, "POST", "webrtc", play.body_hash(b""), 0) is None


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


def test_a_host_with_a_lan_and_a_tailnet_address_offers_browsers_both():
    config = bridge.bridge_config((48299, 48308), 48290, "192.168.0.6, 100.74.183.90,")
    assert config["webrtc"]["nat_1to1"] == {"ips": ["192.168.0.6", "100.74.183.90"], "ice_candidate_type": "host"}
    assert "nat_1to1" not in bridge.bridge_config(bridge.UDP_PORTS, address=" , ")["webrtc"]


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
    config = Config(token="client-token", stream_allow_networks=LOOPBACK)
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
    with refusing_port() as port:
        status, body, _ = bridge.Bridge(port).call("GET", "/hosts")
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
    for name in ("app.js", "game.js", "decode.js", "decode-worker.js"):
        subprocess.run(["node", "--check", str(ROOT / "src/gotg/service/static/stream" / name)], check=True)


# --- decoding in the page (WebCodecs) --------------------------------------------

ANSWER = "\r\n".join(
    [
        "v=0",
        "m=audio 9 UDP/TLS/RTP/SAVPF 111",
        "a=rtpmap:111 opus/48000/2",
        "m=video 9 UDP/TLS/RTP/SAVPF 97 96 98",
        "a=rtpmap:97 rtx/90000",
        "a=fmtp:97 apt=96",
        "a=rtpmap:96 {codec}/90000",
        "a=fmtp:96 {fmtp}",
        "a=rtpmap:98 VP8/90000",
        "",
    ]
)
NODE = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")


def decoder_string(codec: str, fmtp: str, width: int, height: int, fps: int = 60):
    sdp = json.dumps(ANSWER.format(codec=codec, fmtp=fmtp))
    return page_js("decode.js", f"p.codecString(p.negotiated({sdp}), {{width: {width}, height: {height}, fps: {fps}}})")


@NODE
def test_the_answers_video_codec_is_read_past_rtx_and_the_audio():
    sdp = json.dumps(ANSWER.format(codec="H264", fmtp="packetization-mode=1;profile-level-id=42e01f"))
    assert page_js("decode.js", f"p.negotiated({sdp})") == {
        "name": "H264",
        "fmtp": {"packetization-mode": "1", "profile-level-id": "42e01f"},
    }
    assert page_js("decode.js", 'p.negotiated("v=0\\r\\nm=audio 9 X 111\\r\\n")') is None


@NODE
@pytest.mark.parametrize(
    ("codec", "fmtp", "width", "height", "said"),
    [
        # The level is the stream's own, not the SDP's 3.1: a lower promise means software decoding.
        ("H264", "profile-level-id=42e01f", 1920, 1080, "avc3.42e02a"),
        ("H264", "profile-level-id=640c1f", 1280, 720, "avc3.640c20"),
        ("H264", "packetization-mode=1", 1280, 720, "avc3.42e020"),
        ("H265", "profile-id=1", 1920, 1080, "hev1.1.6.L123.B0"),
        ("H265", "profile-id=2", 1920, 1080, "hev1.2.4.L123.B0"),
        ("AV1", "profile=0", 1920, 1080, "av01.0.09M.08"),
        ("VP9", "profile-id=0", 1280, 720, "vp09.00.41.08"),
    ],
)
def test_the_decoder_is_promised_the_level_of_the_stream_asked_for(codec, fmtp, width, height, said):
    assert decoder_string(codec, fmtp, width, height) == said


@NODE
def test_nothing_decodes_before_a_key_frame_and_a_late_decoder_starts_over():
    gate = lambda *args: page_js("decode.js", f"p.gate({', '.join(json.dumps(a) for a in args)})")  # noqa: E731
    assert gate(True, "delta", 0) == {"decode": False, "needKey": True, "reset": False}
    assert gate(True, "key", 0) == {"decode": True, "needKey": False, "reset": False}
    assert gate(False, "delta", 3) == {"decode": True, "needKey": False, "reset": False}
    # Behind: emptied, a key frame asked for, and nothing shown till it comes.
    assert gate(False, "delta", 4) == {"decode": False, "needKey": True, "reset": True}
    assert gate(False, "key", 9)["decode"] is True
    assert gate(False, "empty", 0) == {"decode": False, "needKey": False, "reset": False}


@NODE
@pytest.mark.parametrize(
    ("can", "chosen", "where"),
    [
        ({"decoder": True, "transform": True}, None, "page"),
        ({"decoder": True, "transform": True}, "browser", "browser"),
        ({"decoder": True, "transform": True}, "page", "page"),
        # Safari before 17.4 and Firefox without WebCodecs keep the browser's own decoder.
        ({"decoder": False, "transform": True}, "page", "browser"),
        ({"decoder": True, "transform": False}, None, "browser"),
    ],
)
def test_the_page_decodes_where_the_browser_lets_it_unless_told_not_to(can, chosen, where):
    assert page_js("decode.js", f"p.decoding({json.dumps(can)}, {json.dumps(chosen)})") == where
    assert page_js("decode.js", f"p.decodeLabel({json.dumps(where)})") == (
        "Decoder: GOTG" if where == "page" else "Decoder: browser"
    )


@NODE
def test_the_bar_says_how_the_picture_is_decoded():
    mine = {"name": "H264", "width": 1920, "height": 1080, "dropped": 2, "hardware": True}
    said = page_js(
        "decode.js", f"p.statsText({{...{json.dumps(mine)}, ...p.tally([{{ms: 2}}, {{ms: 4}}, {{}}], 0.5)}})"
    )
    assert said == "H.264 1920x1080, 4 fps, decode 3.0 ms, hardware, 2 dropped"
    before = {"framesDecoded": 100, "totalDecodeTime": 1.0}
    after = {
        "framesDecoded": 160, "totalDecodeTime": 1.3, "framesPerSecond": 60, "framesDropped": 1,
        "frameWidth": 1280, "frameHeight": 720, "powerEfficientDecoder": False, "decoderImplementation": "FFmpeg",
    }  # fmt: skip
    said = page_js(
        "decode.js", f"p.statsText({{name: 'H264', ...p.browserTally({json.dumps(before)}, {json.dumps(after)})}})"
    )
    assert said == "H.264 1280x720, 60 fps, decode 5.0 ms, software, FFmpeg, 1 dropped"
    # A first reading has nothing to compare with.
    assert page_js("decode.js", f"p.browserTally(null, {json.dumps(after)})")["fps"] == 60


def test_the_page_has_the_decoder_button_and_the_stats_line(world):
    svc, _, _ = world
    body = svc.call("GET", "/stream/play/desk", token=None)[2]
    assert b'<span id="stats"></span>' in body and b'<button id="decode" type="button" hidden>' in body
    status, headers, _ = svc.call("GET", "/stream/play/-/decode-worker.js", token=None)
    assert status == 200 and headers["Content-Type"].startswith("text/javascript")
    # A module worker is a script to the policy: script-src 'self' covers it.
    assert "script-src 'self'" in play.POLICY and "worker-src" not in play.POLICY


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
    with refusing_port() as port:
        child = run_bridge("pair", "--json", "--bridge-port", str(port))
        said = json.loads(child.stdout.read())
        assert child.wait(10) == bridge.NOT_RUNNING
    assert said["paired"] is False and "not running" in said["error"]


@pytest.mark.parametrize(("paired", "code"), [("Paired", 0), ("NotPaired", 1)])
def test_paired_answers_with_its_exit_code(paired, code):
    SunshinePairingBridge.hosts = [{"host_id": 1, "paired": paired}]
    with serve_stub(SunshinePairingBridge) as fake:
        assert run_bridge("paired", "--bridge-port", str(fake.port)).wait(10) == code
    with refusing_port() as port:
        assert run_bridge("paired", "--bridge-port", str(port)).wait(10) == bridge.NOT_RUNNING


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


# Wolf's id for the bridge's client (a hash of its certificate), node3's.
OURS = "9353898261845063318"
DECK = {"client_id": "77", "client_ip": "192.168.0.50", "app_id": "42"}


def mine(app):
    """The bridge's session, its compositor's socket made."""
    (SessionsWolf.runtime / f"wayland-{OURS}").touch()
    return {"client_id": OURS, "client_ip": "127.0.0.1", "app_id": app}


class WolfBridge(FakeBridge):
    """moonlight-web-stream before Wolf: a launch resumes the client's session or starts one."""

    def do_POST(self):  # noqa: N802
        sdp = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        self.seen.append((self.command, self.path, self.headers.get("X-Forwarded-User"), sdp))
        app = sdp.split("x-moonlight-app-id:")[1].split("\r")[0]
        if not any(s["client_id"] == OURS for s in SessionsWolf.sessions):
            SessionsWolf.sessions = [*SessionsWolf.sessions, mine(app)]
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
    with (
        serve(Config(token="client-token", stream_allow_networks=LOOPBACK), hosts=hosts, token_store=tokens) as svc,
        serve_stub(WolfBridge) as fake,
    ):
        gate = make_gate(svc.url, minted["alice-pc"], "desk", fake.port)
        gate.RequestHandlerClass.wolf = path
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
    return [sdp.split("x-moonlight-app-id:")[1][:2] for m, _, _, sdp in WolfBridge.seen if m == "POST"]


def order():
    return [p for m, p, _, _ in WolfBridge.seen if m in ("WOLF", "POST")]


def test_a_game_after_the_picker_waits_till_the_pickers_session_is_gone(cluster):
    # Wolf resumes a client's session whatever app it asks for, so the picker's must end first.
    svc, deck, state = cluster
    SessionsWolf.sessions = [mine("42"), DECK]
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    assert launches() == ["43"]
    # The Deck's session is not the bridge's to end.
    assert SessionsWolf.stopped == [OURS]
    assert DECK in SessionsWolf.sessions
    assert order() == [f"stop {OURS}", f"exited {OURS}", "/api/host/stream/webrtc"]


def test_one_game_after_another_ends_the_one_before(cluster):
    svc, deck, _ = cluster
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    assert launches() == ["43", "43"]
    assert order() == ["/api/host/stream/webrtc", f"stop {OURS}", f"exited {OURS}", "/api/host/stream/webrtc"]


def test_the_picker_starts_afresh_rather_than_resume_its_last_session(cluster):
    # A resumed picker on node3 started no app and its pipelines ended at once.
    svc, deck, _ = cluster
    SessionsWolf.sessions = [mine("42")]
    assert offer(svc, deck)[0] == 201
    assert launches() == ["42"]
    assert SessionsWolf.stopped == [OURS]
    assert order() == [f"stop {OURS}", f"exited {OURS}", "/api/host/stream/webrtc"]


def test_the_picker_after_a_game_ends_the_game(cluster):
    svc, deck, _ = cluster
    SessionsWolf.sessions = [mine("43")]
    assert offer(svc, deck)[0] == 201
    assert launches() == ["42"]
    assert SessionsWolf.stopped == [OURS]


def test_every_launch_is_the_bridges_one_client(cluster):
    svc, deck, _ = cluster
    _, headers, _ = offer(svc, deck, body=GAME_OFFER)
    assert send(f"{svc.url}/stream/play/desk/{headers['Location']}", "DELETE", deck)[0] == 204
    assert {user for m, _, user, _ in WolfBridge.seen if m in ("POST", "DELETE")} == {"gotg"}


def test_a_wolf_that_does_not_answer_lets_the_launch_go_on(tmp_path):
    assert bridge.own_sessions(str(tmp_path / "absent.sock")) == {}
    started = time.monotonic()
    bridge.end_sessions(str(tmp_path / "absent.sock"), {"1": "42"}, wait=0.3, settle=0)
    assert time.monotonic() - started < 3


def test_the_wait_is_logged_step_by_step(cluster, capsys):
    svc, deck, _ = cluster
    SessionsWolf.sessions = [mine("42")]
    assert offer(svc, deck, body=GAME_OFFER)[0] == 201
    said = [line.split("s ", 1)[1] for line in capsys.readouterr().err.splitlines() if " +" in line]
    assert said[0] == f"asked Wolf to end session {OURS} (app 42)"
    assert said[-1] == "settled 0s; launching"
    assert any(line.startswith("app exited") for line in said) and any("socket gone" in line for line in said)
