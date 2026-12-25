"""A press on a stream client's pad reaches the host's game.

docs/stream-controllers.md end to end, on one kernel: a pad seated on the
client's danstick, the client's overlay (`--stream-seats`), GOTG's Moonlight
over its own /dev/input, a real Sunshine, and the host's danstick under a
relay. Each piece had its own test and the whole had none: the game heard
nothing from a Deck while every check was green.
"""

from __future__ import annotations

import glob
import json
import os
import select
import shutil
import signal
import subprocess
import time

import pytest
from conftest import _reap, _wait_gone
from fakepad import BTN_SOUTH, FakePad
from test_controllers import A_FRAME_MS, EV_KEY_T, PAIR_HOLD, _drain, _percentile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = ("sunshine", "Xvfb", "pulseaudio", "cage", "gotg-killswitch", "gotg-e2e-moonlight", "bwrap", "jq", "curl")
PATIENCE = 60.0
# The image has no /usr/bin/env for a shebang.
BASH = shutil.which("bash") or "bash"


class ToolsMissing(Exception):
    """No Sunshine or Moonlight here: the image was built without them."""


needs_a_stream = pytest.mark.xfail(
    any(shutil.which(tool) is None for tool in TOOLS),
    reason="needs Sunshine, Moonlight and the overlay on PATH (the controllers image carries them)",
    raises=ToolsMissing,
    strict=True,
)


def _until(what, seconds: float = PATIENCE, every: float = 0.1):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        got = what()
        if got:
            return got
        time.sleep(every)
    return what()


def _tail(path, lines: int = 40) -> str:
    try:
        with open(path, errors="replace") as text:
            return "".join(text.readlines()[-lines:])
    except OSError as error:
        return f"({error})"


def _throttle() -> dict[str, int]:
    """This pod's CPU-limit counters: periods it ran in, periods it was stopped in, and for how long."""
    try:
        # Its own group, not the node's: /sys/fs/cgroup here is the host's tree.
        with open("/proc/self/cgroup") as mine:
            group = next(line.strip().split("::", 1)[1] for line in mine if line.startswith("0::"))
        with open(f"/sys/fs/cgroup{group}/cpu.stat") as stat:
            return {key: int(value) for key, value in (line.split() for line in stat)}
    except (OSError, ValueError, StopIteration):
        return {}


def _cpu_by_name() -> dict[str, float]:
    """CPU-seconds each program in this pod has used so far, threads included, by its name."""
    ticks, spent = os.sysconf("SC_CLK_TCK"), {}
    for path in glob.glob("/proc/[0-9]*/stat"):
        try:
            with open(path) as stat:
                name, _, rest = stat.read().rpartition(")")
            fields = rest.split()
            name = name.split("(", 1)[1]
            spent[name] = spent.get(name, 0.0) + (int(fields[11]) + int(fields[12])) / ticks
        except (OSError, ValueError, IndexError):
            continue
    return spent


def _stalls(side: Side, since: int) -> str:
    """danstick's own "slow step" lines (its loop held 20 ms or more) written after byte `since`."""
    try:
        with open(side.log, errors="replace") as text:
            text.seek(since)
            slow = [line.split("slow step: ", 1)[1].strip() for line in text if "slow step: " in line]
    except OSError as error:
        return f"({error})"
    return f"{len(slow)} slow steps" + "".join(f"\n    {line}" for line in slow[:25])


class Side:
    """One machine's half: its directories and its danstick."""

    def __init__(self, room, root, name: str):
        self.root = root / name
        self.log = self.root / "run" / "danstick" / "danstick.log"
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("DANSTICK_")}
        self.env.pop("WAYLAND_DISPLAY", None)
        self.env.pop("DISPLAY", None)
        self.env.update(
            {
                "HOME": str(self.root),
                "XDG_RUNTIME_DIR": str(self.root / "run"),
                "XDG_CONFIG_HOME": str(self.root / "config"),
                "XDG_DATA_HOME": str(self.root / "data"),
                "XDG_STATE_HOME": str(self.root / "state"),
                "GOTG_CONFIG_DIR": str(self.root / "gotg-config"),
                "GOTG_STATE_DIR": str(self.root / "gotg-state"),
                # As danstick_ensure starts it for every launch.
                "DANSTICK_NO_AUTOSETUP": "1",
                "DANSTICK_NO_AUTOATTACH": "1",
                "DANSTICK_HOLD_SECONDS": str(PAIR_HOLD),
                "DANSTICK_SLOTS": "fixed",
            }
        )
        for key, value in self.env.items():
            if key.startswith(("XDG_", "GOTG_")) and value.startswith(str(self.root)):
                os.makedirs(value, mode=0o700, exist_ok=True)
        self.room = room
        self.procs: list[subprocess.Popen] = []
        self.daemon = None

    def start_danstick(self):
        started = subprocess.run(
            ["danstick", "ensure-daemon"], env=self.env, capture_output=True, text=True, timeout=60
        )
        assert started.returncode == 0, f"danstick would not start: {started.stderr or started.stdout}"
        self.room.watch(self.env["XDG_RUNTIME_DIR"])
        path = os.path.join(self.env["XDG_RUNTIME_DIR"], "danstick", "danstick.sock")
        assert _until(lambda: os.path.exists(path), 20), "danstick never bound its socket"
        self.daemon = self.room.connect(path)
        return self.daemon

    def spawn(self, argv, log: str, **env) -> subprocess.Popen:
        with open(self.root / log, "ab") as out:
            proc = subprocess.Popen(
                argv, env={**self.env, **env}, stdout=out, stderr=out, stdin=subprocess.DEVNULL, start_new_session=True
            )
        self.procs.append(proc)
        return proc

    def state(self) -> dict:
        """The daemon's latest `state`."""
        if self.daemon is None:
            return {}
        self.daemon.send({"cmd": "status"})
        self.daemon.drain(0.3)
        for event in reversed(self.daemon.seen):
            if event.get("event") == "state":
                return event
        return {}

    def stop(self):
        for proc in self.procs:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        for proc in self.procs:
            try:
                proc.wait(5)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)


def _sunshine_pads() -> list[str]:
    names = []
    with open("/proc/bus/input/devices") as devices:
        for line in devices:
            if line.startswith('N: Name="Sunshine '):
                names.append(line.split('"')[1])
    return names


def _devices() -> str:
    """Each input device's name, ids and handlers."""
    try:
        with open("/proc/bus/input/devices") as text:
            return "".join(line for line in text if line[:1] in "INH")
    except OSError as error:
        return f"({error})"


def _clones(player: int) -> set[str]:
    """The nodes of every clone of seat `player`: both sides' dansticks share this kernel."""
    found = set()
    for name in glob.glob("/sys/class/input/event*/device/name"):
        try:
            with open(name) as text:
                if text.read().strip() == f"danstick Player {player}":
                    found.add("/dev/input/" + name.split("/")[4])
        except OSError:
            pass
    return found


# danstick's hotplug.rs follows a new device with rescans for SETTLE_SECONDS (1.0).
SCAN_SETTLE = 1.5

# Of the pad to the client's clone (p50 0.2 to 0.7 ms). The whole trip's median reached 19.5 ms
# on node1: danstick stalls on device changes, the controller card's (5296530b) to fix; then #308.
MEDIAN_MS = 5.0

# Three frames. The stream is 640x400 at 30 fps so the pod stays under its CPU limit
# (k8s/controllers/job.yaml): at 1280x800 and 60 fps it was stopped in every period and p95 was
# 25 to 87 ms whatever danstick did; at this size p95 is 2 to 4 ms.
TAIL_MS = 3 * A_FRAME_MS


def _sides(timed: list[tuple[float, float]]) -> str:
    """p50/p95/max of the whole trip and of its first hop, the client's clone."""
    out = []
    for name, values in (("pad to host clone", [t for t, _ in timed]), ("pad to client clone", [c for _, c in timed])):
        if not values:
            return "no press arrived"
        p50, p95 = _percentile(values, 0.5), _percentile(values, 0.95)
        out.append(f"{name} p50 {p50:.1f} p95 {p95:.1f} max {max(values):.1f} ms")
    return f"{len(timed)} presses, " + "; ".join(out)


def _late(timed: list[tuple[float, float]]) -> str:
    """Each press over a frame, by its order: total (to the client's clone)."""
    late = [f"#{n} {t:.1f} ({c:.1f})" for n, (t, c) in enumerate(timed) if t > A_FRAME_MS]
    return ", ".join(late) or "none"


def _taps(pad: FakePad, fd: int, via: int, taps: int = 60) -> list[tuple[float, float]]:
    """Milliseconds from a write on the client's pad to the host's clone, and of that to the client's clone."""
    out: list[tuple[float, float]] = []
    _drain(fd)
    _drain(via)
    for turn in range(taps):
        value = 1 if turn % 2 == 0 else 0
        sent = time.monotonic()
        pad.down(BTN_SOUTH) if value else pad.up(BTN_SOUTH)
        end, left = sent + 1.0, None
        while time.monotonic() < end:
            ready = select.select([fd, via], [], [], 0.001)[0]
            arrived = time.monotonic()
            if via in ready and any(k == EV_KEY_T and c == BTN_SOUTH and v == value for k, c, v in _drain(via)):
                left = arrived
            if fd in ready and any(k == EV_KEY_T and c == BTN_SOUTH and v == value for k, c, v in _drain(fd)):
                out.append(((arrived - sent) * 1000, ((left or arrived) - sent) * 1000))
                break
        time.sleep(0.03)
    return out


@needs_a_stream
def test_a_press_on_the_clients_pad_reaches_the_hosts_game(room, tmp_path, capsys):
    if any(shutil.which(tool) is None for tool in TOOLS):
        raise ToolsMissing(", ".join(tool for tool in TOOLS if shutil.which(tool) is None))
    client, host = Side(room, tmp_path, "client"), Side(room, tmp_path, "host")
    lib = os.environ.get("GOTG_LIB") or os.path.join(os.path.dirname(os.path.dirname(HERE)), "src", "client", "lib")
    report: list[str] = []

    def said(line: str) -> None:
        report.append(line)
        # The numbers are wanted from a passing run too.
        with capsys.disabled():
            print(f"stream-pad: {line}", flush=True)

    pads = client.root / "run" / "gotg" / "stream-pads"

    def evidence() -> str:
        return "\n".join(
            [
                *report,
                "--- client stream log",
                _tail(client.root / "gotg-state" / "stream-client.log"),
                "--- client loop",
                _tail(client.root / "client.log", 15),
                "--- host relay",
                _tail(host.root / "relay.log"),
                "--- host danstick log",
                _tail(host.root / "run" / "danstick" / "danstick.log", 40),
                "--- client seats file",
                _tail(pads / "seats.json"),
                f"links: {sorted(os.listdir(pads / 'links')) if (pads / 'links').is_dir() else 'none'}",
                "--- input devices",
                _devices(),
                "--- client danstick state",
                json.dumps(client.state())[:1500],
                "--- host danstick state",
                json.dumps(host.state())[:1500],
            ]
        )

    with FakePad("E2E Stream Pad", vendor=0x2DC8, product=0x3106) as pad:
        try:
            # The client's pad takes its seat before the host's danstick exists: on one
            # kernel the host's would hear the hold too.
            client.start_danstick()
            setup = subprocess.run(
                [BASH, os.path.join(HERE, "stream_pad_host.sh"), str(host.root / "sunshine")],
                env={**host.env, "GOTG_CONFIG_DIR": client.env["GOTG_CONFIG_DIR"]},
                capture_output=True,
                text=True,
                timeout=420,
            )
            assert setup.returncode == 0, f"no paired host: {setup.stdout[-500:]}{setup.stderr[-2000:]}"
            with open(host.root / "sunshine" / "pids") as pids:
                host_pids = [int(pid) for pid in pids.read().split()]

            loop = client.spawn(
                [
                    "cage",
                    "--",
                    BASH,
                    os.path.join(HERE, "stream_pad_client.sh"),
                ],
                "client.log",
                GOTG_LIB=lib,
                GOTG_MOONLIGHT=shutil.which("gotg-e2e-moonlight"),
                GOTG_BWRAP=shutil.which("bwrap"),
                GOTG_KILLSWITCH_BIN=shutil.which("gotg-killswitch"),
                GOTG_STREAM_PADS="",
                GOTG_STREAM_VSYNC="off",
                GOTG_EXTERNAL_DISPLAY="1",
                GOTG_STREAM_RESOLUTION="640x400",
                WLR_BACKENDS="headless",
                WLR_RENDERER="pixman",
                WLR_LIBINPUT_NO_DEVICES="1",
            )
            started = client.root / "gotg-state" / "overlay-started"
            assert _until(lambda: started.exists() or loop.poll() is not None, 30), "the client's overlay never started"

            def seated():
                players = client.state().get("players") or []
                return [p for p in players if not p.get("keyboard")]

            for _ in range(4):
                pad.hold(BTN_SOUTH, PAIR_HOLD + 0.6)
                if _until(seated, 3):
                    break
            assert seated(), f"the client's danstick never seated the pad\n{evidence()}"
            said(f"client seat: {seated()}")

            log = client.root / "gotg-state" / "stream-client.log"
            sending = _until(lambda: "sending 1 pad(s)" in _tail(log, 400), 60)
            assert sending, f"Moonlight was not shown the seated clone\n{evidence()}"
            said("client: sending 1 pad(s)")

            # The host's game side: its own danstick and the relay beside the game.
            clients = {node for player in range(1, 5) for node in _clones(player)}
            host.start_danstick()
            # A game of its own: the entrypoint execs pytest, and the relay refuses to watch pid 1.
            game = host.spawn(["sleep", "600"], "game.log")
            host.spawn(
                ["gotg-killswitch", "--pid", str(game.pid), "--hold-ms", "3000", "--relay", "--platform", "n64"],
                "relay.log",
            )
            relaying = _until(lambda: "relaying for" in _tail(host.root / "relay.log"), 10)
            assert relaying, f"the host's relay never started\n{evidence()}"

            assert _until(lambda: "Video stream is" in _tail(log, 400), 120), f"Moonlight never streamed\n{evidence()}"
            # Moonlight says a pad has arrived with its first input.
            for _ in range(20):
                pad.tap(BTN_SOUTH, 0.05)
                if _sunshine_pads():
                    break
                time.sleep(0.5)
            made = _sunshine_pads()
            assert made, f"Sunshine made no pad: Moonlight sent the host no controller\n{evidence()}"
            said(f"sunshine pads: {made}")

            def host_seat():
                players = host.state().get("players") or []
                return [p for p in players if str(p.get("name", "")).startswith("Sunshine ")]

            assert _until(host_seat, 15), f"the host's danstick never seated Sunshine's pad\n{evidence()}"
            seat = host_seat()[0]
            said(f"host seat: {seat}")
            # danstick lists a clone under `reserved` only until its seat is taken.
            mine = _clones(seat.get("player")) - clients
            assert len(mine) == 1, f"the host's seat {seat.get('player')} has no one clone: {mine}\n{evidence()}"
            clone = mine.pop()

            with open(pads / "seats.json") as seats:
                sent = json.load(seats)[0]["clone"]
            # Sunshine's own pad is not read: the host's danstick has it grabbed.
            via = os.open(sent, os.O_RDONLY | os.O_NONBLOCK)
            fd = os.open(clone, os.O_RDONLY | os.O_NONBLOCK)
            logged = {side: os.path.getsize(side.log) if side.log.exists() else 0 for side in (client, host)}
            before = _throttle()
            burned = _cpu_by_name()
            began = time.monotonic()
            try:
                # Twice, either side of the second danstick rescans for after a device appears
                # (hotplug.rs): the late presses were as many in the second span as the first.
                arriving = _taps(pad, fd, via, 30)
                time.sleep(SCAN_SETTLE)
                timed = _taps(pad, fd, via)
            finally:
                os.close(fd)
                os.close(via)
            said(f"while the new pad settles: {_sides(arriving)}; late: {_late(arriving)}")
            said(f"settled: {_sides(timed)}; late: {_late(timed)}")
            spent, after = time.monotonic() - began, _throttle()
            used = {key: after.get(key, 0) - before.get(key, 0) for key in after}
            said(
                f"the pod's CPU limit, over both spans ({spent:.1f} s): stopped in {used.get('nr_throttled')} of "
                f"{used.get('nr_periods')} periods for {used.get('throttled_usec', 0) / 1000:.0f} ms in all, "
                f"used {used.get('usage_usec', 0) / 1e6:.1f} CPU-seconds"
            )
            by_name = {name: now - burned.get(name, 0.0) for name, now in _cpu_by_name().items()}
            most = sorted(by_name.items(), key=lambda item: -item[1])[:6]
            said(
                f"of {os.cpu_count()} CPUs the pod sees, CPU-seconds by program: "
                + ", ".join(f"{name} {seconds:.1f}" for name, seconds in most)
            )
            said(f"client danstick, over both spans: {_stalls(client, logged[client])}")
            said(f"host danstick, over both spans: {_stalls(host, logged[host])}")
            churn = sum(1 for e in host.daemon.seen if e.get("event") == "state")
            said(f"host danstick sent {churn} states")
            assert len(timed) == 60, (
                f"{len(timed)} of 60 presses on the client's pad reached the host's game\n{evidence()}"
            )
            near = _percentile([to_clone for _, to_clone in timed], 0.5)
            assert near < MEDIAN_MS, f"half the presses took over {near:.1f} ms to the client's clone\n{evidence()}"
            p50 = _percentile([total for total, _ in timed], 0.5)
            p95 = _percentile([total for total, _ in arriving + timed], 0.95)
            assert p95 < TAIL_MS, f"a press took {p95:.1f} ms through a loopback stream (p50 {p50:.1f})\n{evidence()}"
        finally:
            client.stop()
            host.stop()
            for pid in locals().get("host_pids", []):
                try:
                    os.kill(pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            _wait_gone(_reap(client.env["XDG_RUNTIME_DIR"]) + _reap(host.env["XDG_RUNTIME_DIR"]))
