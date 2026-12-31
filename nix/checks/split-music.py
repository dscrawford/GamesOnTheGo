"""Seed, clear or check split mods' volumes: player one's music untouched, every guest's 0, the rest kept."""

import json
import os
import sys

# Per game: how a line is written, the music keys, and the volumes that must never move.
GAMES = {
    "sm64": ("{} {}", ["music_volume"], ["master_volume", "sfx_volume", "env_volume"]),
    "wwhd": ("{}={}", ["audioMusicVolume"], ["audioVolume", "audioEffectsVolume", "audioVoicesVolume"]),
    "acgc": ("{} = {}", ["music_volume"], ["master_volume"]),
    "soh": (None, ["MainMusic", "SubMusic"], ["Master", "SFX", "Fanfare"]),
}
SEED = 60  # in range for every game (sm64's is 0-127, the rest 0-100)


def read(game, path):
    """Every value each volume key has in the file, in order; a missing file has none."""
    fmt, music, other = GAMES[game]
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        if fmt is None:
            volume = json.load(f).get("CVars", {}).get("gSettings", {}).get("Volume", {})
            return {k: [volume[k]] for k in music + other if k in volume}
        sep = fmt.replace("{}", "")
        found = {}
        for line in f.read().splitlines():
            key, _, value = line.partition(sep)
            if key in music + other and _:
                found.setdefault(key, []).append(int(value))
        return found


def seed(game, path, value):
    """Every volume key set to value, or removed when it is None; the rest of the file kept."""
    fmt, music, other = GAMES[game]
    keys = music + other
    if fmt is None:
        with open(path) as f:
            config = json.load(f)
        settings = config.setdefault("CVars", {}).setdefault("gSettings", {})
        settings["Volume"] = {} if value is None else {k: value for k in keys}
        with open(path, "w") as f:
            json.dump(config, f)
        return
    with open(path, "a+") as f:
        f.seek(0)
        lines = [line for line in f.read().splitlines() if line.partition(fmt.replace("{}", ""))[0] not in keys]
    if value is not None:
        lines += [fmt.format(k, value) for k in keys]
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")


def check(game, paths, seeded):
    _, music, other = GAMES[game]
    for n, path in enumerate(paths, 1):
        found = read(game, path)
        for key in music:
            want = ([SEED] if seeded else []) if n == 1 else [0]
            assert found.get(key, []) == want, f"p{n} {path}: {key} is {found.get(key)}, expected {want}"
        for key in other:
            want = [SEED] if seeded else []
            assert found.get(key, []) == want, f"p{n} {path}: {key} moved to {found.get(key)}, expected {want}"
    print(f"{game} {len(paths)}p music ok: p1's {'kept' if seeded else 'unset'}, {len(paths) - 1} guest(s) at 0")


mode, game, *paths = sys.argv[1:]
if mode in ("seed", "clear"):
    for path in paths:
        seed(game, path, SEED if mode == "seed" else None)
else:
    check(game, paths, seeded=mode == "check-seeded")
