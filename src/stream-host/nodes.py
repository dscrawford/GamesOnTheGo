"""Keep /dev/input holding exactly the uinput devices this container's own processes made."""

import ctypes
import fcntl
import json
import os
import sys
import time

PROC = os.environ.get("GOTG_STREAM_PROC", "/proc")
SYS = os.environ.get("GOTG_STREAM_SYS", "/sys")
DEV = os.environ.get("GOTG_STREAM_INPUT_DIR", "/dev/input")
EVERY = float(os.environ.get("GOTG_STREAM_NODES_EVERY", "0.1"))
MOUNTINFO = os.environ.get("GOTG_STREAM_MOUNTINFO", "/proc/self/mountinfo")

SYS_PIDFD_GETFD = 438
UI_GET_SYSNAME_64 = (2 << 30) | (64 << 16) | (ord("U") << 8) | 44
libc = ctypes.CDLL(None, use_errno=True)


def log(message: str) -> None:
    print(f"gotg-stream-host nodes: {message}", file=sys.stderr, flush=True)


def uinput_fds() -> list[tuple[int, int]]:
    """Every (pid, fd) in this pid namespace that is an open /dev/uinput."""
    found = []
    for pid in filter(str.isdigit, os.listdir(PROC)):
        try:
            fds = os.listdir(f"{PROC}/{pid}/fd")
        except OSError:
            continue
        for fd in fds:
            try:
                if os.readlink(f"{PROC}/{pid}/fd/{fd}") == "/dev/uinput":
                    found.append((int(pid), int(fd)))
            except (OSError, ValueError):
                continue
    return found


def sysname(pid: int, fd: int) -> str | None:
    """The input device that fd created: the kernel's answer, on a duplicate of the very fd."""
    fake = os.environ.get("GOTG_STREAM_SYSNAMES_FILE")
    if fake:  # the check: no uinput in a build sandbox
        with open(fake) as names:
            return json.load(names).get(f"{pid}:{fd}")
    try:
        pidfd = os.pidfd_open(pid)
    except OSError:
        return None
    try:
        dup = libc.syscall(SYS_PIDFD_GETFD, pidfd, fd, 0)
        if dup < 0:
            return None
        try:
            buf = bytearray(64)
            fcntl.ioctl(dup, UI_GET_SYSNAME_64, buf)
            return buf.split(b"\0", 1)[0].decode() or None
        except OSError:  # a uinput fd whose device is not created yet
            return None
        finally:
            os.close(dup)
    finally:
        os.close(pidfd)


def nodes_of(device: str) -> dict[str, tuple[int, int]]:
    """The device's event and js nodes, with the numbers sysfs gives them."""
    nodes = {}
    base = f"{SYS}/devices/virtual/input/{device}"
    try:
        children = os.listdir(base)
    except OSError:
        return nodes
    for child in children:
        if not (child.startswith("event") or child.startswith("js")):
            continue
        try:
            major, minor = map(int, open(f"{base}/{child}/dev").read().split(":"))
        except (OSError, ValueError):
            continue
        if (major, minor) != (0, 0):
            nodes[child] = (major, minor)
    return nodes


def make(name: str, numbers: tuple[int, int]) -> None:
    path = f"{DEV}/{name}"
    try:
        st = os.stat(path)
        if os.major(st.st_rdev) == numbers[0] and os.minor(st.st_rdev) == numbers[1]:
            return
        os.unlink(path)
    except FileNotFoundError:
        pass
    mknod = os.environ.get("GOTG_STREAM_MKNOD")
    if mknod:  # the check: a build sandbox may not make devices
        os.spawnlp(os.P_WAIT, mknod, mknod, "-m", "666", path, "c", *map(str, numbers))
    else:
        os.mknod(path, 0o666 | 0o020000, os.makedev(*numbers))
        os.chmod(path, 0o666)


def own_tmpfs(path: str) -> str | None:
    """None if path is the pod's own tmpfs; else what it is, and why nothing in it may be removed.

    Under a privileged container's /dev lies node3's devtmpfs: unlinking there
    would take the host's own nodes away.
    """
    fstype = None
    best = -1
    try:
        lines = open(MOUNTINFO).read().splitlines()
    except OSError as error:
        return f"no mountinfo ({error})"
    for line in lines:
        fields = line.split(" - ", 1)
        if len(fields) != 2:
            continue
        point = fields[0].split()[4]
        if (path == point or path.startswith(point.rstrip("/") + "/")) and len(point) > best:
            best, fstype = len(point), fields[1].split()[0]
    return None if fstype == "tmpfs" else f"{path} is on {fstype or 'nothing known'}, not the pod's tmpfs"


def scan(made: dict[str, tuple[int, int]], prune: bool = True) -> dict[str, tuple[int, int]]:
    """One pass: make this container's devices' nodes, and take away anything else. Returns what is there."""
    want: dict[str, tuple[int, int]] = {}
    owners: dict[str, str] = {}
    for pid, fd in uinput_fds():
        device = sysname(pid, fd)
        if device:
            for name, numbers in nodes_of(device).items():
                want[name] = numbers
                owners[name] = f"{device}, pid {pid}"
    for name, numbers in want.items():
        if made.get(name) != numbers:
            make(name, numbers)
            log(f"add {DEV}/{name} ({numbers[0]}:{numbers[1]}) for {owners[name]}")
    if prune:
        for name in sorted(set(os.listdir(DEV)) - set(want)):
            try:
                os.unlink(f"{DEV}/{name}")
            except FileNotFoundError:
                continue
            except IsADirectoryError:
                continue
            log(f"remove {DEV}/{name}" + ("" if name in made else ": not this pod's"))
    return want


def main() -> None:
    os.makedirs(DEV, exist_ok=True)
    refused = own_tmpfs(DEV)
    if refused:
        log(f"{refused}: adding only, removing nothing")
    log(f"publishing exactly this container's uinput devices into {DEV}")
    made: dict[str, tuple[int, int]] = {}
    once = "--once" in sys.argv[1:] or os.environ.get("GOTG_STREAM_NODES_ONCE")
    while True:
        made = scan(made, prune=not refused)
        if once:
            return
        time.sleep(EVERY)


if __name__ == "__main__":
    main()
