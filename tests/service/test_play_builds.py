"""Mods made from catalog ROMs by their recipes on the pod holding the ROMs (play_builds)."""

import hashlib
import io
import json
import zipfile
from pathlib import Path

import pytest
from harness import CLIENT_TOKEN, serve

from gotg.catalog import CatalogStore
from gotg.service import play_page
from gotg.service.config import Config

GAME, VARIANT = "usa.super_smash_bros", "remix"
BUILD = f"/play/build/n64/{GAME}/{VARIANT}"

# The shape nix/play-recipes.nix writes: the launcher's preLaunch with $state and $target set.
RECIPE = """#!/bin/sh
set -eu
state="$1"; target="$2"
mkdir -p "$state/remix"
if [ -n "${GOTG_GAME_N64_USA_MARIO_PARTY_2:-}" ]; then cat "$GOTG_GAME_N64_USA_MARIO_PARTY_2" >>"$state/remix/extra"; fi
grep -q BASE "$target" || { echo "not the USA ROM" >&2; exit 1; }
{ cat "$target"; echo REMIXED; cat "$state/remix/extra" 2>/dev/null || true; } >"$state/remix/smashremix.z64"
echo "$$" >>"$state/../../../../../runs"
"""


def recipes(root: Path, requires: list[str]) -> Path:
    (root / "n64").mkdir(parents=True)
    script = root / "n64" / f"{GAME}.{VARIANT}"
    script.write_text(RECIPE)
    script.chmod(0o755)
    (root / "n64" / f"{GAME}.{VARIANT}.json").write_text(
        json.dumps({"out": "remix/smashremix.z64", "requires": requires})
    )
    return root


def add(catalog: CatalogStore, library: Path, game: str, body: bytes, name: str = "") -> None:
    name = name or f"{game}.z64"
    (library / name).write_bytes(body)
    catalog.upsert("n64", game, {
        "handler": "single_file", "title": game,
        "files": [{"name": name, "path": str(library / name), "size_bytes": len(body), "mtime": 1,
                   "sha256": hashlib.sha256(body).hexdigest()}],
    })  # fmt: skip


@pytest.fixture
def world(tmp_path):
    library = tmp_path / "library"
    library.mkdir()
    catalog = CatalogStore(db=tmp_path / "state" / "catalog.db", roots=[library])
    add(catalog, library, GAME, b"BASE-ROM\n")
    return tmp_path, library, catalog


def served(tmp_path, catalog, requires=()):
    return serve(
        Config(token=CLIENT_TOKEN), catalog=catalog,
        play_recipes_dir=recipes(tmp_path / "recipes", list(requires)),
        play_builds_dir=tmp_path / "builds",
    )  # fmt: skip


def member(body: bytes) -> tuple[str, bytes]:
    with zipfile.ZipFile(io.BytesIO(body)) as z:
        (name,) = z.namelist()
        return name, z.read(name)


def test_the_plan_names_the_build_where_a_recipe_exists(world):
    tmp_path, _, _ = world
    plan = play_page.play_plan("n64", GAME, VARIANT, recipes_dir=recipes(tmp_path / "r", []))
    assert plan["mode"] == "browser" and plan["build"] == BUILD and "rom" not in plan
    assert plan["save_attr"] == "env-web-n64-usa_super_smash_bros-remix"
    assert play_page.play_plan("n64", GAME, VARIANT)["mode"] == "nix"


def test_the_recipe_runs_once_and_its_rom_is_served_zipped(world):
    tmp_path, _, catalog = world
    with served(tmp_path, catalog) as s:
        status, _, body = s.call("GET", BUILD + "?info")
        assert status == 200
        info = json.loads(body)
        status, headers, zipped = s.call("GET", BUILD)
        assert status == 200 and headers["ETag"] == f'"{info["sha256"]}"'
        assert hashlib.sha256(zipped).hexdigest() == info["sha256"] and len(zipped) == info["size_bytes"]
        assert info["name"] == f"{GAME}.{VARIANT}.zip"
        assert member(zipped) == (f"{GAME}.{VARIANT}.z64", b"BASE-ROM\nREMIXED\n")
        s.call("GET", BUILD + "?info")
    assert len((tmp_path / "runs").read_text().split()) == 1


def test_a_new_dump_makes_a_new_build(world):
    tmp_path, library, catalog = world
    with served(tmp_path, catalog) as s:
        first = json.loads(s.call("GET", BUILD + "?info")[2])["sha256"]
        add(catalog, library, GAME, b"BASE-ROM v2\n")
        second = json.loads(s.call("GET", BUILD + "?info")[2])["sha256"]
    assert first != second
    assert len(list((tmp_path / "builds" / "n64" / f"{GAME}.{VARIANT}").glob("*.zip"))) == 1


def test_a_required_game_is_handed_over_as_the_launcher_names_it(world):
    tmp_path, library, catalog = world
    add(catalog, library, "usa.mario_party_2", b"MP2\n", name="mp2.zip")
    with served(tmp_path, catalog, ["n64/usa.mario_party_2"]) as s:
        _, _, zipped = s.call("GET", BUILD)
    assert member(zipped)[1] == b"BASE-ROM\nREMIXED\nMP2\n"


def test_a_recipe_that_refuses_says_why(world):
    tmp_path, library, catalog = world
    add(catalog, library, GAME, b"PAL-ROM\n")
    with served(tmp_path, catalog) as s:
        status, _, body = s.call("GET", BUILD + "?info")
    assert status == 422 and "not the USA ROM" in json.loads(body)["error"]


def test_a_missing_required_game_is_named(world):
    tmp_path, _, catalog = world
    with served(tmp_path, catalog, ["n64/usa.mario_party_2"]) as s:
        status, _, body = s.call("GET", BUILD)
    assert status == 422 and "n64/usa.mario_party_2" in json.loads(body)["error"]


def test_a_build_wants_a_token_a_recipe_and_a_catalog(world):
    tmp_path, _, catalog = world
    with served(tmp_path, catalog) as s:
        assert s.call("GET", BUILD, token=None)[0] == 401
        assert s.call("GET", f"/play/build/n64/{GAME}/other")[0] == 404
        assert s.call("GET", "/play/build/gamecube/usa.x/remix")[0] == 404
    with serve(Config(token=CLIENT_TOKEN), play_recipes_dir=tmp_path / "recipes") as s:
        status, _, body = s.call("GET", BUILD)
        assert status == 503 and "catalog" in json.loads(body)["error"]
        # The pod without the ROMs still tells the page where the build is.
        assert json.loads(s.call("GET", f"/play/plan/n64/{GAME}?variant={VARIANT}")[2])["build"] == BUILD


def test_nix_finds_the_recipes_of_mods_made_from_catalog_roms():
    """The three play-recipes.nix serves today, each a variant the launcher has."""
    root = Path(__file__).parents[2] / "src/client/env/games/n64"
    for name in ("usa.super_smash_bros.remix", "usa.mario_party_3.combo", "usa.mario_party_3.combo-mp2"):
        assert (root / f"{name}.nix").is_file(), name
