"""Every contract case against the real service, in-process: one fake clock and seeded ids, so values are exact."""

from __future__ import annotations

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import runner  # noqa: E402
from harness import CLIENT_TOKEN, world  # noqa: E402

from gotg.catalog import CatalogStore  # noqa: E402
from gotg.service.app import Config  # noqa: E402

ADMIN = "admin-token"
STREAM = "stream-token"
GAMES = {
    ("n64", "usa.the_legend_of_zelda"): {"zelda.z64": b"zelda rom"},
    ("xboxseries", "world.big_game"): {"default.xex": b"xex", "game/levels.rpf": b"levels"},
}


def library(root: Path) -> CatalogStore:
    files_root = root / "Games"
    catalog = CatalogStore(db=root / "state" / "catalog.db", roots=[files_root])
    for (platform, game_id), files in GAMES.items():
        entries = []
        for name, data in files.items():
            path = files_root / platform / game_id / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            entries.append({"name": name, "path": str(path), "size_bytes": len(data), "mtime": 1_700_000_000})
        handler = "single_file" if len(files) == 1 else "xbox_series_dump"
        catalog.upsert(platform, game_id, {"handler": handler, "title": game_id.split(".")[1], "files": entries})
    return catalog


@pytest.fixture
def served(tmp_path):
    """The world every case starts from: alice and bob (stream granted), carol (not), the admin and the cluster."""
    config = Config(token=CLIENT_TOKEN, admin_token=ADMIN, stream_token=STREAM)
    with world(tmp_path, config=config, catalog=library(tmp_path)) as w:
        tokens = {
            "alice": w.token_for("alice-deck", "alice"),
            "alice-pc": w.token_for("alice-pc", "alice"),
            "bob": w.token_for("bob-deck", "bob"),
            "carol": w.token_for("carol-deck", "carol"),
            "admin": ADMIN,
            "stream": STREAM,
            "legacy": CLIENT_TOKEN,
        }
        for user in ("alice", "bob"):
            w.tokens.grant(user, "stream")
        yield w, tokens


CASES = runner.load()


@pytest.mark.parametrize("case", CASES, ids=[f"{c['area']}:{c['name']}" for c in CASES])
def test_the_service_keeps_the_contract(served, case):
    w, tokens = served
    for step, *_ in runner.steps(case, w.served.url, runner.bearer_auth(tokens)):
        if "advance" in step:
            w.clock.advance(step["advance"])


def test_every_case_is_named_once_and_says_whether_it_mutates():
    names = [(c["area"], c["name"]) for c in CASES]
    assert len(names) == len(set(names))
    assert all(isinstance(c.get("mutates"), bool) for c in CASES)
