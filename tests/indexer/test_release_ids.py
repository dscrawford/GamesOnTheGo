"""Every kept release on an id of its own, and an id the catalog holds never re-pointed.

The names are the real ones from the 2026-12-30 import, which left 422 releases
unpublished (gotg-import-manual-20261230-230439).
"""

import os
from pathlib import Path

import pytest

from gotg.indexer.ids import alternative_ids, merge_sources
from gotg.indexer.plan import ACTION_CONVERT, ACTION_EXTRACT, ACTION_HARDLINK, ACTION_MANUAL, ACTION_SKIP, Op
from gotg.indexer.planner import plan_source
from gotg.indexer.rules import load

RULES = load()


@pytest.fixture
def roots(tmp_path):
    src, games = tmp_path / "Torrents", tmp_path / "Games"
    src.mkdir()
    games.mkdir()
    return src, games


def plan_set(roots, set_name, files, held=(), rules=RULES):
    src, games = roots
    d = src / set_name
    d.mkdir()
    for f in files:
        (d / f).write_bytes(f.encode())
    return plan_source(d, games, rules, held=frozenset(str(d / h) for h in held))


def kept(ops):
    return {Path(o.src).name: o.entry_id for o in ops if o.action in (ACTION_HARDLINK, ACTION_EXTRACT, ACTION_CONVERT)}


# --- the 414: a group's other European editions fell out of the plan ----------------


def test_every_european_edition_of_golden_sun_the_lost_age_is_kept(roots):
    ops = plan_set(
        roots,
        "Nintendo - Game Boy Advance",
        [
            "Golden Sun - The Lost Age (USA, Europe).zip",
            "Golden Sun - Die Vergessene Epoche (Germany).zip",
            "Golden Sun - L'Age Perdu (France).zip",
            "Golden Sun - L'Era Perduta (Italy).zip",
            "Golden Sun - La Edad Perdida (Spain).zip",
        ],
    )
    # The ids the catalog already has, unchanged; only the group joins them.
    assert sorted(kept(ops).values()) == [
        "eur.golden_sun_die_vergessene_epoche",
        "eur.golden_sun_la_edad_perdida",
        "eur.golden_sun_lage_perdu",
        "eur.golden_sun_lera_perduta",
        "world.golden_sun_the_lost_age",
    ]
    assert {o.group for o in ops if o.action == ACTION_HARDLINK} == {"golden_sun_the_lost_age"}


def test_a_new_revision_is_kept_beside_the_held_one(roots):
    ops = plan_set(
        roots,
        "Nintendo - Nintendo 64 (BigEndian)",
        ["AeroGauge (Japan).zip", "AeroGauge (Japan) (Rev 1).zip"],
        held=["AeroGauge (Japan).zip"],
    )
    assert sorted(kept(ops).values()) == ["jpn.aerogauge", "jpn.aerogauge_rev1"]


# --- same id, same game: the dump the catalog holds keeps it --------------------


def test_cool_hand_with_no_holder_takes_the_english_dump(roots):
    files = ["Cool Hand (Europe).zip", "Cool Hand (Europe) (Fr,De).zip"]
    # English first, when nothing holds the id yet.
    assert kept(plan_set(roots, "Nintendo - Game Boy", files)) == {"Cool Hand (Europe).zip": "eur.cool_hand"}


def test_cool_hand_held_by_the_french_german_dump_is_not_taken_over(roots):
    files = ["Cool Hand (Europe).zip", "Cool Hand (Europe) (Fr,De).zip"]
    ops = plan_set(roots, "Nintendo - Game Boy", files, held=["Cool Hand (Europe) (Fr,De).zip"])
    assert kept(ops) == {"Cool Hand (Europe) (Fr,De).zip": "eur.cool_hand"}
    assert [Path(o.src).name for o in ops if o.action == ACTION_SKIP] == []


@pytest.mark.parametrize(
    ("set_name", "newcomer", "entry_id"),
    [
        ("Nintendo - Game Boy", "Asterix & Obelix (Spain) (En,Es) (SGB Enhanced).zip", "eur.asterix_and_obelix"),
        (
            "Sega - Mega Drive - Genesis",
            "Where in Time Is Carmen Sandiego (USA, Europe) (En,Fr,De,Es,It).zip",
            "world.where_in_time_is_carmen_sandiego",
        ),
        (
            "Nintendo - Nintendo DS (Decrypted)",
            "Lernerfolg Vorschule - Capt'n Sharky (Germany).zip",
            "eur.lernerfolg_vorschule_captn_sharky",
        ),
        (
            "Nintendo - Nintendo DS (Decrypted)",
            "Transformers Prime - The Game (United Kingdom).zip",
            "eur.transformers_prime_the_game",
        ),
    ],
)
def test_a_same_named_dump_merges_into_the_held_release(roots, set_name, newcomer, entry_id):
    region = {"eur": "(Europe)", "world": "(Brazil)"}[entry_id.split(".")[0]]
    holder = newcomer.split(" (", 1)[0] + f" {region}.zip"
    ops = plan_set(roots, set_name, [newcomer, holder], held=[holder])
    assert kept(ops) == {holder: entry_id}


# --- same id, different games: the slug dropped what tells them apart -------------


def test_tetris_for_mega_drive_mini_is_not_the_1989_tetris(roots):
    ops = plan_set(roots, "Sega - Mega Drive - Genesis", ["Tetris (Japan).zip", "Tetris (Japan) (Mega Drive Mini).zip"])
    assert kept(ops) == {
        "Tetris (Japan).zip": "jpn.tetris",
        "Tetris (Japan) (Mega Drive Mini).zip": "jpn.tetris_mega_drive_mini",
    }
    dst = {o.entry_id: o.dst.rsplit("/", 1)[-1] for o in ops}
    assert dst["jpn.tetris_mega_drive_mini"] == "jpn.tetris_mega_drive_mini.zip"


def test_card_e_reader_plus_is_spelled_out(roots):
    ops = plan_set(
        roots,
        "Nintendo - Game Boy Advance",
        ["Card e-Reader (Japan).zip", "Card e-Reader+ (Japan).zip"],
        held=["Card e-Reader (Japan).zip"],
    )
    assert kept(ops) == {
        "Card e-Reader (Japan).zip": "jpn.card_e_reader",
        "Card e-Reader+ (Japan).zip": "jpn.card_e_reader_plus",
    }


def test_ace_combat_cross_rumble_plus_on_3ds(roots):
    ops = plan_set(
        roots,
        "Nintendo - Nintendo 3DS (Decrypted)",
        ["Ace Combat 3D - Cross Rumble (Japan).zip", "Ace Combat 3D - Cross Rumble+ (Japan).zip"],
    )
    assert kept(ops) == {
        "Ace Combat 3D - Cross Rumble (Japan).zip": "jpn.ace_combat_3d_cross_rumble",
        "Ace Combat 3D - Cross Rumble+ (Japan).zip": "jpn.ace_combat_3d_cross_rumble_plus",
    }


def test_a_newcomer_with_nothing_to_tell_it_apart_goes_to_a_person(roots):
    # The + release holds the bare id; the plain one has no tag to take instead.
    ops = plan_set(
        roots,
        "Nintendo - Nintendo 3DS (Decrypted)",
        ["Ace Combat 3D - Cross Rumble (Japan).zip", "Ace Combat 3D - Cross Rumble+ (Japan).zip"],
        held=["Ace Combat 3D - Cross Rumble+ (Japan).zip"],
    )
    assert kept(ops) == {"Ace Combat 3D - Cross Rumble+ (Japan).zip": "jpn.ace_combat_3d_cross_rumble"}
    manual = [o for o in ops if o.action == ACTION_MANUAL]
    assert [Path(o.src).name for o in manual] == ["Ace Combat 3D - Cross Rumble (Japan).zip"]


@pytest.mark.parametrize(
    ("name", "first"),
    [
        ("Asterix & Obelix (Spain) (En,Es) (SGB Enhanced).zip", "eur.asterix_and_obelix_sgb_enhanced"),
        ("Lernerfolg Vorschule - Capt'n Sharky (Germany).zip", "eur.lernerfolg_vorschule_captn_sharky_deu"),
        ("Transformers Prime - The Game (United Kingdom).zip", "eur.transformers_prime_the_game_gbr"),
        ("Cool Hand (Europe) (Fr,De).zip", "eur.cool_hand_fr_de"),
        ("Card e-Reader+ (Japan).zip", "jpn.card_e_reader_plus"),
    ],
)
def test_alternative_ids_read_the_name(name, first):
    assert alternative_ids(name)[0] == first


def test_the_region_prefix_stays_one_of_four():
    assert alternative_ids("Golden Sun - La Edad Perdida (Spain).zip") == ["eur.golden_sun_la_edad_perdida_esp"]


# --- two sources of one release -------------------------------------------------


def test_luigis_mansion_from_two_sources_is_one_release():
    standalone = Op(ACTION_EXTRACT, "gamecube", "/t/Luigi's Mansion (USA)", "", "usa.luigis_mansion")
    from_set = Op(
        ACTION_CONVERT, "gamecube", "/t/Nintendo - GameCube/Luigi's Mansion (USA).7z", "/g/x.rvz", "usa.luigis_mansion"
    )
    planned = [(Path("/t/a"), [standalone]), (Path("/t/b"), [from_set])]

    merged = merge_sources(planned, frozenset({"/t/Nintendo - GameCube/Luigi's Mansion (USA).7z"}))

    assert merged[0][1][0].action == ACTION_SKIP
    assert "same release as" in merged[0][1][0].reason
    assert merged[1][1][0] is from_set


def test_a_held_tree_is_matched_by_the_files_inside_it():
    tree = Op(ACTION_EXTRACT, "gamecube", "/t/Super Mario Sunshine (USA)", "", "usa.super_mario_sunshine")
    other = Op(
        ACTION_CONVERT, "gamecube", "/t/set/Super Mario Sunshine (USA).7z", "/g/x.rvz", "usa.super_mario_sunshine"
    )
    merged = merge_sources(
        [(Path("/t/set"), [other]), (Path("/t/tree"), [tree])],
        frozenset({"/t/Super Mario Sunshine (USA)/Super Mario Sunshine (USA).7z"}),
    )
    assert merged[0][1][0].action == ACTION_SKIP
    assert merged[1][1][0] is tree


# --- the games-root pass ----------------------------------------------------------


def test_a_hardlink_published_under_its_torrent_path_is_not_republished(tmp_path):
    from gotg.indexer.config import load as load_config
    from gotg.indexer.manifest import Entry
    from gotg.indexer.publish import publish_games_root

    torrent = tmp_path / "Torrents" / "Nintendo - Game Boy Advance" / "Golden Sun - La Edad Perdida (Spain).zip"
    torrent.parent.mkdir(parents=True)
    torrent.write_bytes(b"gba")
    link = tmp_path / "Games" / "gba" / "eur.golden_sun_la_edad_perdida.zip"
    link.parent.mkdir(parents=True)
    os.link(torrent, link)
    cfg = load_config(
        {
            "GAMES_ROOT": str(tmp_path / "Games"),
            "SOURCE_ROOT": str(tmp_path / "Torrents"),
            "STATE_DIR": str(tmp_path / "s"),
        }
    )
    stored = {
        "handler": "no_intro_set",
        "title": "Golden Sun - La Edad Perdida",
        "files": [{"name": link.name, "path": str(torrent), "size_bytes": 3, "mtime": 0, "sha256": "a" * 64}],
    }

    class Refusing:
        def put(self, *_):
            raise AssertionError("re-pointing a held id is a 409")

    class Pub:
        api = Refusing()
        allow_unhashed = True
        published_this_run: set = set()
        unchanged: set = set()
        rows = {("gba", "eur.golden_sun_la_edad_perdida"): stored}

    entry = Entry(
        "gba", "/Games/gba/eur.golden_sun_la_edad_perdida.zip", "file", 3, "a" * 64, "Golden Sun - La Edad Perdida"
    )
    assert publish_games_root(Pub, {entry.path: entry}, cfg) == (0, 0)
    assert ("gba", "eur.golden_sun_la_edad_perdida") in Pub.unchanged


def test_a_torrent_pass_onto_a_games_root_row_keeps_the_stored_path(tmp_path):
    from gotg.indexer.execute import STATUS_NOOP, Result
    from gotg.indexer.publish import Publisher

    name = "Bakugan - Battle Brawlers (Europe) (En,Fr,De,Es,It,Nl,Sv) (B6RP).zip"
    torrent = tmp_path / "Torrents" / "Nintendo - Nintendo DS (Decrypted)" / name
    torrent.parent.mkdir(parents=True)
    torrent.write_bytes(b"nds")
    link = tmp_path / "Games" / "nds" / "eur.bakugan_battle_brawlers.zip"
    link.parent.mkdir(parents=True)
    os.link(torrent, link)
    # What the games-root pass stored when the torrent pass's publish hit a DNS blip.
    stored = {
        "platform": "nds",
        "id": "eur.bakugan_battle_brawlers",
        "handler": "single_file",
        "title": "Bakugan - Battle Brawlers",
        "files": [{"name": link.name, "path": str(link), "size_bytes": 3, "mtime": 0, "sha256": "a" * 64}],
    }

    class API:
        puts = []

        def full_view(self):
            return {"games": [stored]}

        def put(self, platform, game_id, payload):
            self.puts.append(payload)

    api = API()
    op = Op(
        ACTION_HARDLINK,
        "nds",
        str(torrent),
        str(link),
        "eur.bakugan_battle_brawlers",
        title="Bakugan",
        handler="no_intro_set",
    )
    Publisher(api, allow_unhashed=True).publish(Result(op, STATUS_NOOP), checksum=False)

    assert [f["path"] for f in api.puts[0]["files"]] == [str(link)]
    assert api.puts[0]["handler"] == "no_intro_set"
