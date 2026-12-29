"""One Wind Waker HD co-op session, checked against the wrapper that has to run it."""
import re
import sys

from splitscreen.config import load

path, expected = sys.argv[1], int(sys.argv[2])
session = load(path)
instances = session.instances

assert len(instances) == expected, f"{path}: {len(instances)} instances, expected {expected}"
assert session.layout == "grid", f"{path}: layout is {session.layout!r}, not grid"
assert session.merge_audio, f"{path}: the copies' audio is not merged"
for i in instances:
    assert len(i.window_specs) == 1, f"{i.id}: {len(i.window_specs)} windows"

envs = [dict(i.env) for i in instances]
roles = [e["WWHD_COOP"] for e in envs]
hosts = [r for r in roles if re.fullmatch(r"host:\d+", r)]
assert len(hosts) == 1 and roles[0] == hosts[0], f"{path}: player one must be the only host: {roles}"
port = hosts[0].split(":")[1]
for r in roles[1:]:
    assert r == f"join:127.0.0.1:{port}", f"{path}: {r} does not join the host's port {port}"

# One code for everyone, from the port's alphabet, or the guests are refused.
codes = {e["WWHD_COOP_CODE"] for e in envs}
assert len(codes) == 1, f"{path}: join codes differ: {codes}"
assert re.fullmatch(r"[A-HJ-NP-Z2-9]{6}", codes.pop()), f"{path}: a code the game would not accept"

for e in envs:
    # The notice a pad cannot click, and no microphone.
    assert e["WWHD_COOP_NOTICE_OK"] == "1" and e["WWHD_COOP_VOICE"] == "0", f"{path}: {e}"
    assert e["WWHD_COOP_STAY_TOGETHER"] == "0", f"{path}: shared progress, not stay together"
assert len({e["WWHD_COOP_TUNIC"] for e in envs}) == expected, f"{path}: two players in one tunic"

# Each copy writes its own Quest Log and settings.
for flag in ("--save", "--user-dir"):
    dirs = [i.command[i.command.index(flag) + 1] for i in instances]
    assert len(set(dirs)) == expected, f"{path}: {flag} collides: {dirs}"

print(f"{expected}p ok: host {port}, {expected - 1} joining")
