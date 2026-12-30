"""Run-level behaviour: durability and cleanup when a run does not finish.

These cover what a real bootstrap hit — an OOM kill during a multi-gigabyte
extract, after thousands of games had already imported successfully.
"""

import json
import re
from pathlib import Path

import pytest

from gotg.indexer import scan as sc
from gotg.indexer.config import load as load_config
from gotg.indexer.execute import STATUS_ERROR, Result, cleanup_staging
from gotg.indexer.plan import ACTION_HARDLINK, Op
from gotg.indexer.planner import plan_source
from gotg.indexer.publish import Collision, PublishError
from gotg.indexer.rules import defaults
from gotg.indexer.rules import load as load_rules
from gotg.indexer.run import discover, run_paths, run_scan

RULES = defaults()


@pytest.fixture
def cfg(tmp_path):
    games = tmp_path / "Games"
    source = tmp_path / "Torrents"
    games.mkdir()
    source.mkdir()
    return load_config(
        {
            "GAMES_ROOT": str(games),
            "SOURCE_ROOT": str(source),
            "STATE_DIR": str(tmp_path / "state"),
        },
    )


def make_set(cfg, dirname, filenames):
    d = cfg.source_root / dirname
    d.mkdir()
    for name in filenames:
        (d / name).write_bytes(b"rom")
    return d


def test_catalog_survives_a_run_that_dies_later(cfg):
    # The first source imports; the second blows up. What already succeeded must
    # still be in the catalog, or the games are on disk with nothing naming them.
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    exploding = cfg.source_root / "second"
    exploding.mkdir()

    import gotg.indexer.run as runmod

    real = runmod.process_source
    calls = {"n": 0}

    def blow_up_on_second(path, *args, **kwargs):
        calls["n"] += 1
        if calls["n"] == 2:
            raise MemoryError("simulated OOM")
        return real(path, *args, **kwargs)

    runmod.process_source = blow_up_on_second
    try:
        with pytest.raises(MemoryError):
            run_paths(
                [cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)", exploding],
                cfg,
                RULES,
                dry_run=False,
            )
    finally:
        runmod.process_source = real

    manifest = json.loads(cfg.manifest_path.read_text())
    assert [g["path"] for g in manifest["games"]] == ["/Games/n64/usa.body_harvest.zip"]


def test_catalog_is_written_after_every_source(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    make_set(cfg, "Nintendo - Super Nintendo Entertainment System", ["Zelda (USA).zip"])

    run_paths(
        [
            cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)",
            cfg.source_root / "Nintendo - Super Nintendo Entertainment System",
        ],
        cfg,
        RULES,
        dry_run=False,
    )

    manifest = json.loads(cfg.manifest_path.read_text())
    assert len(manifest["games"]) == 2


def test_staging_from_a_killed_run_is_cleaned_up(cfg):
    # SIGKILL skips Python's temp-dir cleanup, so these would strand gigabytes.
    stale = cfg.games_root / "switch" / ".gotg-extract-abc123"
    stale.mkdir(parents=True)
    (stale / "partial.nsp").write_bytes(b"x" * 1000)
    keep = cfg.games_root / "switch" / "world.real_game.nsp"
    keep.write_bytes(b"rom")

    removed = cleanup_staging(cfg.games_root)

    assert removed == 1
    assert not stale.exists()
    assert keep.exists(), "cleanup must not touch imported games"


def test_cleanup_runs_before_importing(cfg):
    stale = cfg.games_root / "n64" / ".gotg-zip-xyz"
    stale.mkdir(parents=True)
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])

    run_paths([cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)"], cfg, RULES, dry_run=False)

    assert not stale.exists()


def test_cleanup_on_a_missing_games_root_is_harmless(tmp_path):
    assert cleanup_staging(tmp_path / "nope") == 0


def test_scan_finds_games_and_walks_past_everything_else(tmp_path):
    """The source tree is shared with film and television: a TV episode is not a
    low-confidence game, it is not a game, and must not become a manual item."""
    from gotg.indexer.rules import load as load_rules
    from gotg.indexer.run import discover

    root = tmp_path / "Torrents"
    root.mkdir()
    (root / "Some.Show.S01E01.1080p.WEB-DL.x264-GROUP.mkv").write_bytes(b"x")
    (root / "Some.Film.2024.2160p.BluRay.REMUX.HEVC.mkv").write_bytes(b"x")
    (root / "usa.zelda.z64").write_bytes(b"rom")
    dat = root / "Nintendo - Nintendo 64 (BigEndian)"
    dat.mkdir()
    for n in range(6):
        (dat / f"Game {n} (USA).z64").write_bytes(b"rom")

    found, ignored = discover(root, load_rules())

    names = {path.name for path, _ in found}
    assert "usa.zelda.z64" in names
    assert "Nintendo - Nintendo 64 (BigEndian)" in names
    assert ignored == 2
    assert not any(n.endswith(".mkv") for n in names)


ISO_UTC = r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z"


class FakePublisher:
    """The methods run.py touches, recorded, with injectable failures."""

    def __init__(self, publish_error=None, sweep_error=None, touch_error=None):
        self.publish_error = publish_error
        self.sweep_error = sweep_error
        self.touch_error = touch_error
        self.published = []
        self.swept = []
        self.touched = []
        self.published_this_run = set()
        self.unchanged = set()
        self.rows = {}
        self.allow_unhashed = True
        self.api = self

    def touch(self):
        """What a run says about entries it found unchanged: one call, at the
        end, naming all of them."""
        if self.touch_error:
            raise self.touch_error
        self.touched.append(sorted(self.unchanged))
        seen = len(self.unchanged)
        self.unchanged.clear()
        return seen

    def put(self, platform, game_id, payload):
        self.published.append(game_id)
        self.published_this_run.add((platform, game_id))

    def publish(self, result, *, checksum=True):
        self.published.append(result.op.entry_id)
        self.published_this_run.add((result.op.platform, result.op.entry_id))
        if self.publish_error:
            raise self.publish_error

    def sweep(self, since):
        self.swept.append(since)
        if self.sweep_error:
            raise self.sweep_error


def test_run_paths_keeps_importing_when_every_publish_raises(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    make_set(cfg, "Nintendo - Super Nintendo Entertainment System", ["Zelda (USA).zip"])
    publisher = FakePublisher(publish_error=PublishError("the API fell over"))

    stats = run_paths(
        [
            cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)",
            cfg.source_root / "Nintendo - Super Nintendo Entertainment System",
        ],
        cfg,
        RULES,
        dry_run=False,
        publisher=publisher,
    )

    manifest = json.loads(cfg.manifest_path.read_text())
    assert len(manifest["games"]) == 2, "a publish failure must never stop the import"
    assert stats.publish_errors == 2
    assert not stats.failed
    assert "unpublished=2" in stats.summary()


def test_a_collision_rides_the_same_per_entry_path(cfg):
    # Collision subclasses PublishError; the old hardlink no-clobber error must
    # not become the one publish failure that kills a run.
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher(publish_error=Collision("already points at different bytes"))

    stats = run_paths(
        [cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)"], cfg, RULES, dry_run=False, publisher=publisher
    )

    assert stats.publish_errors == 1
    assert json.loads(cfg.manifest_path.read_text())["games"]


def test_bootstrap_publishes_but_never_sweeps(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher()

    run_paths([cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)"], cfg, RULES, dry_run=False, publisher=publisher)

    assert publisher.published == ["usa.body_harvest"]
    assert publisher.swept == [], "only a full enumeration may sweep; --bootstrap is not one"


def test_a_clean_scan_sweeps_once_with_a_pre_scan_timestamp(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher()

    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher)

    assert stats.publish_errors == 0
    assert len(publisher.swept) == 1
    assert re.fullmatch(ISO_UTC, publisher.swept[0])


def test_a_dry_run_scan_neither_publishes_nor_sweeps(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher()

    run_scan(cfg.source_root, cfg, RULES, dry_run=True, publisher=publisher)

    assert publisher.published == []
    assert publisher.swept == []


def test_a_scan_with_publish_errors_does_not_sweep(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher(publish_error=PublishError("boom"))

    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher)

    assert stats.publish_errors == 1
    assert publisher.swept == [], "an unpublished game would read as vanished"


def test_a_scan_with_a_failed_import_does_not_sweep(cfg, monkeypatch):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])

    def fail(path, *args, **kwargs):
        op = Op(ACTION_HARDLINK, "n64", str(path), "", "usa.body_harvest")
        return [Result(op, STATUS_ERROR, "disk full")]

    monkeypatch.setattr("gotg.indexer.run.process_source", fail)
    publisher = FakePublisher()

    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher)

    assert stats.failed
    assert publisher.swept == []


def test_a_failing_sweep_is_counted_not_fatal(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher(sweep_error=PublishError("sweep would report 900 of 1000 entries vanished"))

    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher)

    assert stats.publish_errors == 1
    assert "unpublished=1" in stats.summary()


# --- the sets that must never go quiet ---------------------------------------


def zipped_set(cfg, dirname, count=6):
    """A No-Intro directory of zipped ROMs: every file is .zip, so only the
    directory name can say what console these are."""
    d = cfg.source_root / dirname
    d.mkdir(parents=True, exist_ok=True)
    for i in range(count):
        (d / f"A Game {i} (USA).zip").write_bytes(b"rom")
    return d


def test_a_mapped_zipped_set_is_found_and_planned(cfg):
    # Game Boy: 1926 real games sat unimported because this line was missing.
    zipped_set(cfg, "Nintendo - Game Boy")
    paths, ignored = discover(cfg.source_root, RULES)
    assert [path.name for path, _ in paths] == ["Nintendo - Game Boy"]
    assert ignored == 0

    ops = plan_source(cfg.source_root / "Nintendo - Game Boy", cfg.games_root, RULES)
    assert {op.platform for op in ops} == {"gb"}
    assert all(op.handler == "no_intro_set" for op in ops)


def test_an_unmapped_zipped_set_is_reported_not_silently_ignored(cfg, caplog):
    zipped_set(cfg, "Sega - Mega Drive")
    with caplog.at_level("WARNING", logger="gotg-importer"):
        paths, ignored = discover(cfg.source_root, RULES)
    assert paths == []
    assert ignored == 1
    # The whole point: a console missing from the library must be loud.
    assert "going unimported" in caplog.text
    assert "Sega - Mega Drive" in caplog.text
    assert "rules.yaml" in caplog.text


def test_films_and_television_stay_quiet(cfg, caplog):
    # The reason the ignore exists at all: this tree holds hundreds of these,
    # and warning about each would bury the one that matters.
    for name in ["The Righteous Gemstones S01 1080p WEB-DL", "One Piece E1094 2160p"]:
        d = cfg.source_root / name
        d.mkdir(parents=True)
        (d / "episode.mkv").write_bytes(b"video")
    with caplog.at_level("WARNING", logger="gotg-importer"):
        paths, ignored = discover(cfg.source_root, RULES)
    assert paths == []
    assert ignored == 2
    assert "going unimported" not in caplog.text


def test_the_two_platform_maps_never_drift(cfg):
    # rules.yaml overlays the code defaults, so a name in one and not the other
    # is a silent disagreement — the shape of the Game Boy miss.
    from gotg.indexer.plan import DAT_DIR_PLATFORM

    for name, (platform, handler) in DAT_DIR_PLATFORM.items():
        assert name in RULES.dat_dirs, f"{name} is in plan.py but not rules.yaml"
        assert RULES.dat_dirs[name] == (platform, handler)


def test_the_retail_nes_set_imports_and_the_aftermarket_one_does_not(cfg):
    # The names differ by a suffix, and the map is matched exactly: mapping the
    # retail set must not quietly un-exclude the homebrew one beside it.
    zipped_set(cfg, "Nintendo - Nintendo Entertainment System (Headered)")
    zipped_set(cfg, "Nintendo - Nintendo Entertainment System (Headered) (Aftermarket)")

    paths, _ = discover(cfg.source_root, RULES)
    assert sorted(path.name for path, _ in paths) == [
        "Nintendo - Nintendo Entertainment System (Headered)",
        "Nintendo - Nintendo Entertainment System (Headered) (Aftermarket)",
    ]

    retail = plan_source(cfg.source_root / "Nintendo - Nintendo Entertainment System (Headered)", cfg.games_root, RULES)
    assert {op.platform for op in retail} == {"nes"}
    assert all(op.action == "hardlink" for op in retail)

    after = plan_source(
        cfg.source_root / "Nintendo - Nintendo Entertainment System (Headered) (Aftermarket)",
        cfg.games_root,
        RULES,
    )
    assert [op.action for op in after] == ["skip"]


def test_updates_publish_after_the_games_they_attach_to(cfg):
    """Directory order is the release group's naming: the update's directory
    sorts before its base here, and must still be published second."""
    from gotg.indexer.plan import ACTION_ATTACH, ACTION_EXTRACT

    make_set(cfg, "Big_Game_Update_v1.1_NSW-GRP", ["u.nsp", "u.rar", "u.r00", "u.sfv"])
    make_set(cfg, "Zzz_Big_Game_NSW-GRP", ["g.nsp", "g.rar", "g.r00", "g.sfv"])
    order = []

    import gotg.indexer.run as runmod

    real = runmod.process_source

    def record(path, *args, **kwargs):
        order.append([op.action for op in kwargs["ops"]])
        return []

    runmod.process_source = record
    try:
        run_paths(
            [cfg.source_root / "Big_Game_Update_v1.1_NSW-GRP", cfg.source_root / "Zzz_Big_Game_NSW-GRP"],
            cfg,
            RULES,
            dry_run=False,
        )
    finally:
        runmod.process_source = real

    assert order == [[ACTION_EXTRACT], [ACTION_ATTACH]]


def test_dry_run_prints_attach_lines(cfg, capsys):
    make_set(cfg, "Big_Game_Update_v1.1_NSW-GRP", ["u.nsp", "u.rar", "u.r00", "u.sfv"])

    stats = run_paths([cfg.source_root / "Big_Game_Update_v1.1_NSW-GRP"], cfg, RULES, dry_run=True)

    out = capsys.readouterr().out
    assert out.startswith("attach    switch")
    assert "[world.big_game]" in out and "update v1.1 for world.big_game" in out
    assert "attach=1" in stats.summary()


def test_scan_finds_a_mapped_archive_set(cfg, capsys):
    """682 GameCube discs as one .7z each sat behind 'no recognizable game
    payload' for four days: a mapped archive set is a game source."""
    from gotg.indexer.plan import ACTION_CONVERT
    from gotg.indexer.rules import load

    make_set(cfg, "Nintendo - GameCube", [f"Game {i} (USA).7z" for i in range(6)])
    rules = load()

    found, ignored = discover(cfg.source_root, rules)
    assert [path.name for path, _ in found] == ["Nintendo - GameCube"]

    stats = run_paths([path for path, _ in found], cfg, rules, dry_run=True, sources=dict(found))
    assert stats.actions[ACTION_CONVERT] == 6
    assert "usa.game_3" in capsys.readouterr().out


# --- what a run costs when nothing changed -----------------------------------


def test_a_payload_is_probed_once_not_twice(cfg, monkeypatch):
    """Discovery and planning share one probe.

    A scan is a directory walk and, for a scene release, an `unrar l` per
    payload. Doing it again to plan what discovery already looked at was half
    of this phase — and the half nobody could see, since both passes produce
    the same answer.
    """
    zipped_set(cfg, "Nintendo - Game Boy")
    rules = load_rules()

    probes = []
    real = sc.scan
    monkeypatch.setattr(sc, "scan", lambda path, **kw: (probes.append(Path(path)), real(path, **kw))[1])

    paths, _ = discover(cfg.source_root, rules)
    run_paths([path for path, _ in paths], cfg, rules, dry_run=True, sources=dict(paths))

    assert probes.count(cfg.source_root / "Nintendo - Game Boy") == 1


def test_planning_without_a_probe_still_takes_one(cfg):
    # --bootstrap names paths nobody has looked at yet.
    zipped_set(cfg, "Nintendo - Game Boy")
    ops = run_paths([cfg.source_root / "Nintendo - Game Boy"], cfg, load_rules(), dry_run=True)
    assert ops.actions


def test_a_match_imports_only_what_matches_and_never_sweeps(cfg):
    # A full scan of the library takes twenty minutes; the person who just
    # dropped one update in wants that one indexed. A subset is not a full
    # enumeration, so nothing else is marked seen and nothing is swept.
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    make_set(cfg, "Nintendo - Super Nintendo Entertainment System", ["Zelda (USA).zip"])
    publisher = FakePublisher()
    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher, match="nintendo 64")
    assert publisher.published == ["usa.body_harvest"]
    assert publisher.swept == []
    assert publisher.touched == []
    assert not stats.failed


def test_a_match_is_a_case_insensitive_search_on_the_source_name(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher()
    run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher, match="BIGENDIAN")
    assert publisher.published == ["usa.body_harvest"]


def test_a_match_that_matches_nothing_imports_nothing(cfg, caplog):
    caplog.set_level("INFO")
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    publisher = FakePublisher()
    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher, match="breath of the wild")
    assert publisher.published == []
    assert publisher.swept == []
    assert not stats.failed
    assert "matched 0 of 1" in caplog.text


# --- mods: hand-placed extras follow the bases ---------------------------------


def place_mod(cfg, platform="n64", base="usa.body_harvest", release="refolded"):
    d = cfg.games_root / platform / "mods" / base / release
    d.mkdir(parents=True)
    (d / "pack.o2r").write_bytes(b"pack")
    return d


def test_a_dry_run_lists_the_mod_after_the_base(cfg, capsys):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    place_mod(cfg)

    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=True)

    lines = capsys.readouterr().out.splitlines()
    assert len(lines) > 1 and not any(line.startswith("attach") for line in lines[:-1])
    assert lines[-1].startswith("attach    n64") and "[usa.body_harvest]" in lines[-1]
    assert "mod refolded for usa.body_harvest" in lines[-1]
    assert stats.actions["attach"] == 1


def test_a_run_publishes_the_mod_after_its_base(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    place_mod(cfg)
    publisher = FakePublisher()

    stats = run_scan(cfg.source_root, cfg, RULES, dry_run=False, publisher=publisher)

    assert publisher.published == ["usa.body_harvest", "usa.body_harvest"]
    assert stats.actions["attach"] == 1


def test_a_bootstrap_carries_the_mods_too(cfg):
    make_set(cfg, "Nintendo - Nintendo 64 (BigEndian)", ["Body Harvest (USA).zip"])
    place_mod(cfg)
    publisher = FakePublisher()

    run_paths([cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)"], cfg, RULES, dry_run=False, publisher=publisher)

    assert publisher.published == ["usa.body_harvest", "usa.body_harvest"]


def test_a_mod_whose_base_is_missing_is_a_per_entry_publish_error(cfg):
    place_mod(cfg, base="usa.nothing_here")
    publisher = FakePublisher(publish_error=PublishError("no base game"))

    stats = run_paths([], cfg, RULES, dry_run=False, publisher=publisher)

    assert stats.publish_errors == 1
