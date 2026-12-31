"""GET /games/<platform>/<id>?variant=<name>: the game's zip with the variant's Windows runtime beside it."""

from __future__ import annotations

import io
import json
import zipfile

import pytest
from harness import send, serve

from gotg import runtimes
from gotg.catalog import CatalogStore
from gotg.service import gamezip
from gotg.service.app import Config

CLIENT = "client-token"
GAME = "world.big_game"
FILES = {"game_scarlett_master.exe": b"MZ game" * 300, "game/levels.rpf": bytes(range(256)) * 64}
RUNTIME = {
    "darner.exe": b"MZ darner" * 1000,
    "Start Darner.cmd": b'@echo off\r\nset "DARNER_UPSCALER_SCALE=performance"\r\n',
}


@pytest.fixture
def world(tmp_path):
    root = tmp_path / "Torrents"
    for name, data in FILES.items():
        (root / "release" / name).parent.mkdir(parents=True, exist_ok=True)
        (root / "release" / name).write_bytes(data)
    catalog = CatalogStore(db=tmp_path / "state" / "catalog.db", roots=[root])
    catalog.upsert(
        "xboxseries",
        GAME,
        {
            "handler": "xbox_series_dump",
            "title": "Big Game",
            "files": [
                {"name": n, "path": str(root / "release" / n), "size_bytes": len(d), "mtime": 1700000000}
                for n, d in FILES.items()
            ],
        },
    )
    # The flake's variants: darner has a runtime, larp (Linux only) has none.
    games = tmp_path / "env-games" / "xboxseries"
    games.mkdir(parents=True)
    for variant in ("darner", "larp"):
        (games / f"{GAME}.{variant}.nix").write_text(f"# {variant}.\n{{ base, ... }}: base\n")
    shipped = tmp_path / "runtimes"
    here = shipped / "xboxseries" / GAME / "darner"
    (here / "files").mkdir(parents=True)
    for name, data in RUNTIME.items():
        (here / "files" / name).write_bytes(data)
    listed = [{"name": n, "size": len(d), "sha256": "0" * 64} for n, d in sorted(RUNTIME.items())]
    (here / "runtime.json").write_text(
        json.dumps({"version": 1, "name": "Darner", "script": "Start Darner.cmd", "files": listed})
    )
    return {"catalog": catalog, "games_dir": games.parent, "runtimes_dir": shipped, "here": here}


@pytest.fixture
def base(world):
    with serve(
        Config(token=CLIENT), None, world["catalog"], games_dir=world["games_dir"], runtimes_dir=world["runtimes_dir"]
    ) as server:
        yield server.url


def unzip(body):
    archive = zipfile.ZipFile(io.BytesIO(body))
    assert archive.testzip() is None
    return {info.filename: archive.read(info) for info in archive.infolist()}


def plain():
    return {f"{GAME}/{n}": d for n, d in FILES.items()}


def test_no_variant_is_the_plain_zip(base):
    status, headers, body = send(f"{base}/games/xboxseries/{GAME}")
    assert status == 200 and headers["Content-Length"] == str(len(body))
    assert unzip(body) == plain()


def test_a_variant_with_a_runtime_adds_its_files_beside_the_game(base):
    status, headers, body = send(f"{base}/games/xboxseries/{GAME}?variant=darner")
    assert status == 200
    assert headers["Content-Length"] == str(len(body))
    assert headers["Content-Disposition"] == f"attachment; filename*=UTF-8''{GAME}.darner.zip"
    assert headers["Accept-Ranges"] == "none"
    assert unzip(body) == plain() | {f"{GAME}/{n}": d for n, d in RUNTIME.items()}
    # Stored like the rest, the runtime after the game's own files.
    names = [i.filename for i in zipfile.ZipFile(io.BytesIO(body)).infolist()]
    assert names[-2:] == [f"{GAME}/Start Darner.cmd", f"{GAME}/darner.exe"]


def test_head_promises_the_length_the_variant_zip_has(base):
    status, headers, body = send(f"{base}/games/xboxseries/{GAME}?variant=darner", method="HEAD")
    assert status == 200 and body == b""
    full = send(f"{base}/games/xboxseries/{GAME}?variant=darner")[2]
    assert headers["Content-Length"] == str(len(full))
    members = [gamezip.Member(f"{GAME}/{n}", len(d), 0) for n, d in (FILES | RUNTIME).items()]
    assert len(full) == gamezip.layout(members)[1]


def test_a_variant_without_a_runtime_is_the_plain_zip(base):
    status, headers, body = send(f"{base}/games/xboxseries/{GAME}?variant=larp")
    assert status == 200 and headers["Content-Disposition"].endswith(f"''{GAME}.zip")
    assert unzip(body) == plain()


@pytest.mark.parametrize("variant", ["vodka", "../darner", "DARNER", "darner/files"])
def test_a_variant_the_flake_does_not_have_is_a_404(base, variant):
    status, _, body = send(f"{base}/games/xboxseries/{GAME}?variant={variant}")
    assert status == 404 and b"no such variant" in body


def test_a_runtime_file_named_like_a_game_file_is_refused(base, world):
    here = world["here"]
    (here / "files" / "game_scarlett_master.exe").write_bytes(b"x")
    said = json.loads((here / "runtime.json").read_text())
    said["files"].append({"name": "game_scarlett_master.exe", "size": 1, "sha256": "0" * 64})
    (here / "runtime.json").write_text(json.dumps(said))
    assert send(f"{base}/games/xboxseries/{GAME}?variant=darner")[0] == 409


def test_a_runtime_file_not_the_size_it_says_is_refused_before_a_byte(base, world):
    (world["here"] / "files" / "darner.exe").write_bytes(b"MZ shorter")
    status, headers, _ = send(f"{base}/games/xboxseries/{GAME}?variant=darner")
    assert status == 500 and headers["Content-Type"] != "application/zip"


def test_a_runtime_file_that_is_a_symlink_out_of_the_tree_is_not_served(base, world, tmp_path):
    secret = tmp_path / "secret.exe"
    secret.write_bytes(RUNTIME["darner.exe"])
    target = world["here"] / "files" / "darner.exe"
    target.unlink()
    target.symlink_to(secret)
    assert send(f"{base}/games/xboxseries/{GAME}?variant=darner")[0] == 404


def test_ports_says_which_variants_carry_a_runtime_and_its_size(base):
    status, _, body = send(f"{base}/ports/xboxseries/{GAME}")
    assert status == 200
    said = json.loads(body)["runtimes"]
    assert said == {
        "darner": {
            "name": "Darner",
            "script": "Start Darner.cmd",
            "size": sum(len(d) for d in RUNTIME.values()),
            "files": [{"name": n, "size": len(d)} for n, d in sorted(RUNTIME.items())],
        }
    }


@pytest.mark.parametrize(
    "runtime_json",
    [
        "not json",
        json.dumps({"version": 2, "files": []}),
        json.dumps({"version": 1, "files": [{"name": "../x.exe", "size": 1}]}),
        json.dumps({"version": 1, "files": [{"name": ".hidden", "size": 1}]}),
        json.dumps({"version": 1, "files": [{"name": "a.exe", "size": -1}]}),
        json.dumps({"version": 1, "files": []}),
    ],
)
def test_a_malformed_runtime_is_no_runtime(tmp_path, runtime_json):
    here = tmp_path / "xboxseries" / GAME / "darner"
    here.mkdir(parents=True)
    (here / "runtime.json").write_text(runtime_json)
    assert runtimes.find(tmp_path, "xboxseries", GAME, "darner") is None


def test_no_runtimes_dir_means_no_runtime():
    assert runtimes.find(None, "xboxseries", GAME, "darner") is None


def test_one_runtime_file_downloads_alone_and_resumes(base):
    url = f"{base}/games/xboxseries/{GAME}/darner.exe?runtime=darner"
    status, headers, body = send(url)
    assert status == 200 and body == RUNTIME["darner.exe"]
    assert headers["Content-Disposition"] == "attachment; filename*=UTF-8''darner.exe"
    assert headers["Accept-Ranges"] == "bytes" and headers["ETag"] == f'"{"0" * 64}"'
    status, headers, body = send(url, headers={"Range": "bytes=3-", "If-Range": headers["ETag"]})
    assert status == 206 and body == RUNTIME["darner.exe"][3:]
    status, _, body = send(f"{base}/games/xboxseries/{GAME}/Start%20Darner.cmd?runtime=darner")
    assert status == 200 and body == RUNTIME["Start Darner.cmd"]


@pytest.mark.parametrize(
    "path",
    [
        "nope.exe?runtime=darner",  # not in the runtime
        "game_scarlett_master.exe?runtime=darner",  # a game file is not a runtime file
        "runtime.json?runtime=darner",
        "darner.exe?runtime=vodka",  # not a variant the flake has
        "darner.exe?runtime=larp",  # a variant with no runtime
        "darner.exe?runtime=../darner",
    ],
)
def test_a_runtime_file_that_is_not_there_is_a_404(base, path):
    assert send(f"{base}/games/xboxseries/{GAME}/{path}")[0] == 404


def test_a_runtime_file_of_an_unknown_game_is_a_404(base):
    assert send(f"{base}/games/xboxseries/world.no_game/darner.exe?runtime=darner")[0] == 404


def test_a_runtime_file_needs_the_same_credentials_as_a_game_file(base):
    assert send(f"{base}/games/xboxseries/{GAME}/darner.exe?runtime=darner", token=None)[0] == 401
    assert send(f"{base}/games/xboxseries/{GAME}/game_scarlett_master.exe", token=None)[0] == 401
