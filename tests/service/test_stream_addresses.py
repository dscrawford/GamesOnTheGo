"""Where a host may say it lives: the service connects there, so not to itself or the cluster."""

from __future__ import annotations

import json

import pytest
from harness import send, serve

from gotg.hosts import HostStore, allow_networks, parse_host
from gotg.service.app import Config
from gotg.service.cli import config_from_env
from gotg.tokens import TokenStore

DESK = {"name": "desk", "backend": "wolf", "address": "192.168.0.59", "port": 47989, "gpu": "", "capacity": 1}


@pytest.mark.parametrize(
    "address",
    [
        "127.0.0.1",
        "127.8.8.8",
        "::1",
        "::ffff:127.0.0.1",
        "0.0.0.0",
        "0.1.2.3",
        "::",
        "169.254.169.254",
        "fe80::1",
        "224.0.0.1",
        "ff02::1",
        "10.0.0.72",
        "10.1.4.9",
        "172.16.0.1",
        "172.31.255.255",
    ],
)
def test_loopback_link_local_multicast_and_cluster_addresses_are_refused(address):
    with pytest.raises(ValueError, match="cluster-internal"):
        parse_host({**DESK, "address": address})
    with pytest.raises(ValueError, match="cluster-internal"):
        parse_host({**DESK, "addresses": [address]})


def test_a_lan_and_a_tailnet_address_are_what_a_desk_registers():
    host = parse_host({**DESK, "address": "100.122.87.62", "addresses": ["192.168.0.59", "fd7a:115c:a1e0::1"]})
    assert host["addresses"] == ["100.122.87.62", "192.168.0.59", "fd7a:115c:a1e0::1"]
    assert parse_host({**DESK, "address": "172.32.0.1"})["address"] == "172.32.0.1"


def test_the_operator_can_allow_a_lan_on_a_refused_range():
    with pytest.raises(ValueError):
        parse_host({**DESK, "address": "10.0.5.20"})
    allow = config_from_env({"GOTG_PROXY_TOKEN": "t", "GOTG_STREAM_ALLOW_NETWORKS": "10.0.5.0/24, 172.20.0.0/16"})
    assert allow.stream_allow_networks == ("10.0.5.0/24", "172.20.0.0/16")
    networks = allow_networks(allow.stream_allow_networks)
    assert parse_host({**DESK, "address": "10.0.5.20"}, networks)["address"] == "10.0.5.20"
    with pytest.raises(ValueError):
        parse_host({**DESK, "address": "10.0.6.20"}, networks)


def test_a_bad_allowed_network_stops_the_service():
    with pytest.raises(ValueError, match="GOTG_STREAM_ALLOW_NETWORKS"):
        config_from_env({"GOTG_PROXY_TOKEN": "t", "GOTG_STREAM_ALLOW_NETWORKS": "lan"})


@pytest.fixture
def desk(tmp_path):
    tokens = TokenStore(db=tmp_path / "tokens.db")
    tokens.grant("alice", "stream")
    token = tokens.claim(tokens.mint_invite("alice-pc"))[1]
    with serve(Config(token="client-token"), token_store=tokens, hosts=HostStore(db=tmp_path / "hosts.db")) as svc:
        yield svc.url, token


def test_registering_a_refused_address_is_a_400_that_says_why(desk):
    url, token = desk
    status, _, raw = send(
        f"{url}/stream/hosts", method="POST", body=json.dumps({**DESK, "address": "127.0.0.1"}).encode(), token=token
    )
    assert status == 400 and "cluster-internal" in json.loads(raw)["error"]


def test_a_name_that_resolves_inside_is_neither_probed_nor_relayed_to(desk):
    url, token = desk
    body = json.dumps({**DESK, "address": "localhost"}).encode()
    assert send(f"{url}/stream/hosts", method="POST", body=body, token=token)[0] == 200
    status, _, raw = send(f"{url}/stream/play/desk/reach", token=token)
    reply = json.loads(raw)
    assert status == 200 and reply["reachable"] is False and "does not connect there" in reply["error"]
    status, _, raw = send(
        f"{url}/stream/play/desk/webrtc",
        method="POST",
        body=b"v=0\r\n",
        token=token,
        headers={"Content-Type": "application/sdp"},
    )
    assert status == 403 and "does not relay there" in json.loads(raw)["error"]
