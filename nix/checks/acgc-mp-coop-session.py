"""One Animal Crossing co-op session, checked against the wrapper that runs it."""
import sys

from splitscreen.config import load

path, expected = sys.argv[1], int(sys.argv[2])
session = load(path)

assert len(session.instances) == expected, f"{path}: {len(session.instances)} instances, expected {expected}"
assert session.layout == "grid", f"{path}: layout is {session.layout!r}, not grid"
assert session.merge_audio, f"{path}: the copies' audio is not merged"

hosts = [i for i in session.instances if "--host" in i.command]
clients = [i for i in session.instances if "--connect" in i.command]
assert len(hosts) == 1 and hosts[0] is session.instances[0], f"{path}: player one must be the one host"
assert len(clients) == expected - 1, f"{path}: {len(clients)} clients"

port = hosts[0].command[hosts[0].command.index("--host") + 1]
for client in clients:
    joined = client.command[client.command.index("--connect") + 1]
    assert joined == f"127.0.0.1:{port}", f"{client.id} joins {joined}, but the host holds {port}"
    assert client.pre_launch, f"{client.id} does not wait for the host"

# Every copy binds loopback only: env LD_PRELOAD=<shim> <launcher> <dir> ...
for i in session.instances:
    assert i.command[0] == "env" and i.command[1].startswith("LD_PRELOAD=") and i.command[1].endswith(
        "/libgotg-loopback.so"
    ), f"{i.id} can be reached from other machines: {i.command[:2]}"

# The player's directory: their save/ and settings.ini.
homes = [i.command[3] for i in session.instances]
assert len(set(homes)) == expected, f"{path}: player directories collide: {homes}"
print(f"{expected}p ok: port {port}, homes {homes}")
