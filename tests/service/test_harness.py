"""The harness the other service tests stand on: if it lies, they all do."""

from __future__ import annotations

import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler

import pytest
from harness import FakeClock, SeededIds, send, serve, serve_stub, world, world_subprocess

from gotg.service.app import Config


def test_serve_binds_port_zero_and_reports_the_port_it_got():
    with serve(Config(token="client-token")) as one, serve(Config(token="client-token")) as two:
        assert 0 < one.port < 65536
        assert one.port != two.port
        assert one.url.endswith(f":{one.port}")


def test_the_fake_clock_moves_only_when_told():
    clock = FakeClock(100.0)
    assert clock() == clock() == 100.0
    clock.advance(2.5)
    assert clock() == 102.5


def test_seeded_ids_repeat_for_a_seed_and_differ_between_seeds():
    first, again, other = SeededIds(7), SeededIds(7), SeededIds(8)
    drawn = [first.hex(8), first.urlsafe(32)]
    assert drawn == [again.hex(8), again.urlsafe(32)]
    assert drawn[0] != other.hex(8)
    assert len(drawn[0]) == 16 and len(drawn[1]) == 43


def test_two_worlds_with_one_seed_mint_the_same_tokens_and_ids(tmp_path):
    seen = []
    for run in ("a", "b"):
        with world(tmp_path / run, seed=3) as w:
            token = w.token_for("alice-deck", "alice")
            created = w.tokens.tokens()[0]["created_at"]
            seen.append((token, created))
    assert seen[0] == seen[1]
    assert seen[0][1] == 1_800_000_000


def test_the_world_server_reads_the_worlds_clock(world):
    token = world.token_for("bob-deck", "bob", ttl=60)
    assert world.served.call("GET", "/auth/whoami", token=token)[0] == 200
    world.clock.advance(60)
    assert world.served.call("GET", "/auth/whoami", token=token)[0] == 401


def test_the_packaged_entry_point_listens_on_the_port_it_bound(tmp_path):
    with world_subprocess(tmp_path) as svc:
        assert svc.port > 0
        assert svc.call("GET", "/healthz", token=None)[0] == 200
        assert svc.call("GET", "/nothing/here", token=None)[0] == 401


def test_serve_answers_and_then_stops():
    with serve(Config(token="client-token")) as svc:
        status, headers, body = svc.call("GET", "/nothing/here")
        assert status == 404
        assert body
        assert isinstance(headers, dict)
        url = svc.url
    with pytest.raises(urllib.error.URLError):
        urllib.request.urlopen(f"{url}/nothing/here", timeout=2)


def test_call_sends_the_clients_token_unless_told_otherwise():
    with serve(Config(token="client-token")) as svc:
        assert svc.call("GET", "/nothing/here")[0] == 404
        assert svc.call("GET", "/nothing/here", token=None)[0] == 401
        assert svc.call("GET", "/nothing/here", token="wrong")[0] == 401


def test_request_returns_an_error_status_as_an_answer_with_its_headers():
    class Teapot(BaseHTTPRequestHandler):
        def log_message(self, format, *args):  # noqa: A002
            pass

        def do_POST(self):  # noqa: N802
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            self.send_response(418)
            self.send_header("X-Echo", self.headers.get("X-In", ""))
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with serve_stub(Teapot) as stub:
        status, headers, body = send(f"{stub.url}/x", method="POST", token=None, body=b"hello", headers={"X-In": "yes"})
    assert (status, headers["X-Echo"], body) == (418, "yes", b"hello")
