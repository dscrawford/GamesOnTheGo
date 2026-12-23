"""The N64 per-game options table: every option real, cited, layered, written."""

import os
import re
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

table_path, header_path, opts_dir, wrapper = sys.argv[1:5]
failures = []


def fail(msg):
    failures.append(msg)


def core_options(header):
    """Each core option the pinned core declares, with the values it takes."""
    found = {}
    for block in header.split('CORE_NAME "-')[1:]:
        name = block.split('"', 1)[0]
        body = block.split("{ NULL, NULL }", 1)[0]
        found[f"mupen64plus-{name}"] = set(re.findall(r'\{\s*"([^"]+)"\s*,', body))
    return found


def read_opt(path):
    lines = Path(path).read_text().splitlines()
    return dict(re.fullmatch(r'(\S+) = "(.*)"', ln).groups() for ln in lines if not ln.startswith("#"))


games = tomllib.loads(Path(table_path).read_text())["games"]
known = core_options(Path(header_path).read_text())

# The owner's games, each with a row that says why it is set as it is.
owners = [
    "usa.mario_party",
    "usa.mario_party_2",
    "usa.mario_party_3",
    "usa.super_mario_64",
    "usa.super_smash_bros",
    "usa.super_smash_bros.remix",
    "usa.legend_of_zelda_majoras_mask",
    "usa.legend_of_zelda_ocarina_of_time_rev2",
    "usa.legend_of_zelda_ocarina_of_time_master_quest",
    "usa.paper_mario",
    "usa.donkey_kong_64",
    "usa.snowboard_kids_2",
    "usa.mario_tennis",
    "usa.diddy_kong_racing_rev1",
    "usa.conkers_bad_fur_day",
    "jpn.doubutsu_no_mori",
    "usa.bugs_life",
]
# Games the core's database cannot find, by MD5 or by header CRC.
unknown = ["usa.super_smash_bros.remix", "usa.mario_party_3.combo", "usa.mario_party_3.combo-mp2"]
owners += unknown[1:]
for key in owners:
    if key not in games:
        fail(f"{key}: no row in the table")
for key, g in games.items():
    if not g.get("why", "").strip():
        fail(f"{key}: no why")
    if not any(s.startswith("https://") for s in g.get("sources", [])):
        fail(f"{key}: no source")
    # Any CountPerOp but 0 replaces the database's; these ROMs are not in it.
    if "mupen64plus-CountPerOp" in g.get("options", {}) and key not in unknown:
        fail(f"{key}: CountPerOp replaces the core database's")

# Every option written, the platform's and machine's included, is one the
# pinned core has, set to a value it takes.
written = sorted(Path(opts_dir).glob("*.opt"))
if not written:
    fail("no .opt written")
for path in written:
    for k, v in read_opt(path).items():
        if k not in known:
            fail(f"{path.name}: {k} is no option of this core")
        elif known[k] and v not in known[k]:
            fail(f"{path.name}: {k} = {v}, which takes {sorted(known[k])}")

# Only a game with something to set gets an .opt; the .opt is the table's.
for key, g in games.items():
    has = os.path.exists(f"{opts_dir}/{key}.default.opt")
    if has != bool(g.get("options") or g.get("machine")):
        fail(f"{key}: .opt {'written' if has else 'missing'}")
    for path in Path(opts_dir).glob(f"{key}.*.opt"):
        machine = path.name[len(key) + 1 : -len(".opt")]
        want = g.get("options", {}) | g.get("machine", {}).get(machine, {})
        got = read_opt(path)
        for k, v in want.items():
            if got.get(k) != v:
                fail(f"{path.name}: {k} = {got.get(k)}, the table says {v}")


def expect(key, machine, k, v):
    got = read_opt(f"{opts_dir}/{key}.{machine}.opt").get(k)
    if got != v:
        fail(f"{key} on {machine}: {k} = {got}, expected {v}")


# Layers: platform < machine < game < the game's machine.
remix = "usa.super_smash_bros.remix"
expect(remix, "default", "mupen64plus-rdp-plugin", "parallel")  # the platform's
expect(remix, "default", "mupen64plus-parallel-rdp-upscaling", None)  # core default, 1x
expect(remix, "deck", "mupen64plus-parallel-rdp-upscaling", "2x")  # the machine over the platform
expect(remix, "deck", "mupen64plus-CountPerOp", "1")  # the game on every machine
expect(remix, "default", "mupen64plus-CountPerOp", "1")
oot = "usa.legend_of_zelda_ocarina_of_time_rev2"
expect(oot, "deck", "mupen64plus-parallel-rdp-upscaling", "1x")  # the game over the machine
expect(oot, "deck", "mupen64plus-parallel-rdp-vi-aa", "False")  # the machine's other keys stay
for combo in unknown[1:]:
    for machine in ("default", "deck"):
        expect(combo, machine, "mupen64plus-CountPerOp", "1")
sm64 = "usa.super_mario_64"
expect(sm64, "deck", "mupen64plus-parallel-rdp-native-texture-lod", "True")  # the game's machine
expect(sm64, "default", "mupen64plus-parallel-rdp-native-texture-lod", None)
expect(sm64, "deck", "mupen64plus-parallel-rdp-upscaling", "2x")

# The launch: the .opt lands under the content's name, a stale one of ours
# goes, the player's own stays, and an untuned game gets none.
with tempfile.TemporaryDirectory() as tmp:
    state = Path(tmp, "state")
    opts = state / "config/retroarch/Mupen64Plus-Next"
    opts.mkdir(parents=True)
    (opts / "old.opt").write_text("# gotg: usa.mario_tennis, deck\n")
    (opts / "mine.opt").write_text('mupen64plus-CountPerOp = "3"\n')
    fake = Path(tmp, "retroarch")
    fake.write_text(f"#!/bin/sh\nls {opts} > {tmp}/seen\n")
    fake.chmod(0o755)

    def launch(key, rom, machine="deck", **extra):
        env = dict(
            os.environ,
            GOTG_RETROARCH_STATE=str(state),
            GOTG_RETROARCH_BIN=str(fake),
            GOTG_RETROARCH_MACHINE=machine,
            GOTG_GAME_ID=key,
            **extra,
        )
        subprocess.run([wrapper, "--config", "x", f"{tmp}/{rom}"], env=env, check=True)
        return Path(tmp, "seen").read_text().split()

    seen = launch(remix, "smashremix2.0.1.z64")
    if seen != ["mine.opt", "smashremix2.0.1.opt"]:
        fail(f"remix launch: {seen}")
    if read_opt(opts / "smashremix2.0.1.opt") != read_opt(f"{opts_dir}/{remix}.deck.opt"):
        fail("remix launch: not the table's deck .opt")
    seen = launch("usa.mario_party_3", "Mario Party 3 (USA).z64")
    if seen != ["mine.opt"]:
        fail(f"untuned launch: {seen}")
    # A game file's key wins over the launch's id; the bench's one-off wins over the table.
    launch(
        "usa.mario_party_3", "remix.z64", GOTG_GAME_KEY=remix, GOTG_RETROARCH_CORE_SET='mupen64plus-CountPerOp = "2"'
    )
    if read_opt(opts / "remix.opt").get("mupen64plus-CountPerOp") != "2":
        fail("GOTG_GAME_KEY or GOTG_RETROARCH_CORE_SET ignored")

if failures:
    print("\n".join(failures))
    sys.exit(1)
print(f"{len(games)} games, {len(written)} .opt files, all options real")
