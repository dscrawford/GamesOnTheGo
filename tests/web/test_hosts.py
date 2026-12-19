"""The Stream page: GET /stream/hosts as the mock and the registry answer it, and the links the page makes."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

sys.path[:0] = [str(Path(__file__).parent.parent / "service"), str(Path(__file__).parent)]
from harness import send, serve  # noqa: E402
from mock_server import State  # noqa: E402
from mock_server import serve as mock  # noqa: E402

from gotg.service.app import Config  # noqa: E402
from gotg.service.routes_static import STATIC_DIR  # noqa: E402

JS = STATIC_DIR / "js"


@pytest.fixture
def mocked():
    server = mock()
    try:
        yield f"http://127.0.0.1:{server.server_port}"
    finally:
        server.shutdown()
        server.server_close()


def hosts_of(base: str, who: str) -> dict:
    status, _, body = send(f"{base}/stream/hosts", token=None, headers={"Cookie": f"gotg_session={who}"})
    assert status == 200
    return json.loads(body)


def test_the_mock_shows_your_hosts_then_the_shared_ones_and_nobody_elses(mocked):
    assert send(f"{mocked}/stream/hosts", token=None)[0] == 401
    listed = hosts_of(mocked, "admin")
    assert listed["version"] == 1 and listed["heartbeat"] == 60
    assert [(x["owner"], x["name"]) for x in listed["hosts"]] == [
        ("admin", "attic"),
        ("admin", "cluster"),
        ("admin", "den"),
        ("admin", "desk"),
        ("admin", "htpc"),
        ("admin", "laptop"),
        ("stream", "node2"),
    ]
    assert [x["name"] for x in hosts_of(mocked, "bob")["hosts"]] == ["bobs-laptop", "node2"]
    assert [x["name"] for x in hosts_of(mocked, "carol")["hosts"]] == ["node2"]
    assert send(f"{mocked}/stream/hosts", token=None, headers={"Cookie": "gotg_session=dave"})[0] == 403


def test_the_mock_answers_what_the_registry_answers(mocked, tmp_path):
    # Skips until the registry merges; then the stub cannot drift from it.
    hosts = pytest.importorskip("gotg.hosts")
    store = hosts.HostStore(db=tmp_path / "hosts.db")
    fields = {k: v for k, v in hosts_of(mocked, "admin")["hosts"][-1].items() if k in hosts.FIELDS}
    store.beat(hosts.SHARED_OWNER, hosts.parse_host(fields))
    with serve(Config(token="legacy-token", stream_token="stream-token"), hosts=store) as svc:
        status, _, body = svc.call("GET", "/stream/hosts", token="stream-token")
    assert status == 200
    real, stub = json.loads(body), hosts_of(mocked, "admin")
    assert real.keys() == stub.keys() and real["version"] == stub["version"]
    for ours, theirs in zip(real["hosts"], stub["hosts"][-1:], strict=True):
        assert {k: type(v) for k, v in ours.items()} == {k: type(v) for k, v in theirs.items()}


def test_the_page_reads_only_the_wire_formats_fields():
    read = set(re.findall(r"\bx\.(\w+)", (JS / "views" / "hosts.js").read_text()))
    read |= set(re.findall(r"\bx\.(\w+)", (JS / "model.js").read_text()))
    record = set(State().hosts[0])
    assert read and read <= record, read - record


def test_the_hosts_page_is_a_route_and_a_tab():
    main = (JS / "main.js").read_text()
    assert 'import { hosts } from "./views/hosts.js"' in main and "stream: hosts" in main
    assert 'href="#/stream" data-nav="stream"' in (STATIC_DIR / "index.html").read_text()


def test_each_host_links_to_moonlight_and_to_the_browser_player():
    api = (JS / "api.js").read_text()
    view = (JS / "views" / "hosts.js").read_text()
    # /stream/play/<host> is the browser-client card's URL; the name is the registry's.
    assert "`${BASE}/stream/play/${encodeURIComponent(name)}`" in api
    assert 'call("/stream/hosts")' in api and "e.status === 503" in api
    # Without the stream grant the page says so, rather than failing.
    assert "e.status === 403) return false" in api and "data === false" in view
    assert "moonlightUrl(x)" in view and "api.streamPlayUrl(x.name)" in view


NODE_CASES = """
import { moonlightUrl, hostAddress, hostGroups, ago } from "%s";
const at = (o) => ({ name: "n", address: "192.168.0.20", port: 47989, shared: false, expires_at: 200, ...o });
console.log(JSON.stringify({
  plain: moonlightUrl(at({})),
  port: moonlightUrl(at({ port: 48010 })),
  v6: moonlightUrl(at({ address: "fd00::20" })),
  v6port: moonlightUrl(at({ address: "fd00::20", port: 48010 })),
  shown: [hostAddress(at({})), hostAddress(at({ address: "fd00::20", port: 48010 }))],
  groups: hostGroups([at({ name: "a" }), at({ name: "gone", expires_at: 100 }), at({ name: "c", shared: true })], 150),
  ago: [ago(150, 152), ago(100, 190), ago(0, 600)],
}));
"""


@pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")
def test_the_models_links_and_groups():
    script = NODE_CASES % (JS / "model.js").as_uri()
    ran = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, check=True)
    out = json.loads(ran.stdout)
    assert out["plain"] == "moonlight://192.168.0.20"
    assert out["port"] == "moonlight://192.168.0.20:48010"
    assert out["v6"] == "moonlight://[fd00::20]"
    assert out["v6port"] == "moonlight://[fd00::20]:48010"
    assert out["shown"] == ["192.168.0.20:47989", "[fd00::20]:48010"]
    assert [x["name"] for x in out["groups"]["mine"]] == ["a"]
    assert [x["name"] for x in out["groups"]["shared"]] == ["c"]
    assert out["ago"] == ["just now", "90 s ago", "10 min ago"]
