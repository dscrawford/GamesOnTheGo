"""Inside the jail: the display and sound sockets are there; the bus, agents and host /tmp are not."""
import os
import sys

run, home = sys.argv[1], sys.argv[2]
seen = {p: os.path.exists(p) for p in (f"{run}/pulse/native", f"{run}/wayland-1")}
hidden = {p: os.path.exists(p) for p in (f"{run}/bus", f"{run}/ssh-agent", f"{run}/gnupg/S.gpg-agent", "/tmp/host-secret", f"{home}/.ssh/id")}
leaked = [v for v in ("DBUS_SESSION_BUS_ADDRESS", "SSH_AUTH_SOCK", "GPG_AGENT_INFO") if v in os.environ]
assert all(seen.values()), f"missing in the jail: {[p for p, ok in seen.items() if not ok]}"
assert not any(hidden.values()), f"visible in the jail: {[p for p, ok in hidden.items() if ok]}"
assert not leaked, f"still set in the jail: {leaked}"
print("jail ok")
