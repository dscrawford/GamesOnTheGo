"""One Ocarina of Time co-op session, checked against the wrapper that has to run it."""

import sys

from splitscreen.config import load

path, expected = sys.argv[1], int(sys.argv[2])
session = load(path)
instances = session.instances

assert len(instances) == expected, f"{path}: {len(instances)} instances, expected {expected}"
assert session.layout == "grid", f"{path}: layout is {session.layout!r}, not grid"
assert session.merge_audio, f"{path}: the copies' audio is not merged"
# Each copy keeps its own saves and settings.
homes = [dict(i.env)["SHIP_HOME"] for i in instances]
assert len(set(homes)) == expected, f"{path}: SHIP_HOME collides: {homes}"
print(f"{expected}p ok: {expected} copies, each its own home")
