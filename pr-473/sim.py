"""Run a pad.py on a fake clock with #422's desktop timings; print when it presses."""
import importlib.util, pathlib, sys, tempfile, types
path, hold = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else None)
BOOT_WAIT_AT, RECORDING_AT, EPOCH = 96.06, 96.78, 1798323680.764
sys.modules["evdev"] = ev = types.ModuleType("evdev")
class E:
    def __getattr__(s, n): return n
ev.ecodes, ev.AbsInfo = E(), lambda *a: a
spec = importlib.util.spec_from_file_location("pad", path); pad = importlib.util.module_from_spec(spec)
clock, events = [0.0], []
tmp = pathlib.Path(tempfile.mkdtemp())
class UI:
    devnode, device = "/dev/input/event3", None
    def __init__(s, *a, **k): pass
    def write(s, kind, code, value): events.append((clock[0], kind, code, value))
    def syn(s): pass
    def close(s): pass
ev.UInput = UI
def sleep(t):
    clock[0] += t
    if clock[0] >= BOOT_WAIT_AT and not (tmp / "boot-wait").exists(): (tmp / "boot-wait").write_text("150\n")
    if clock[0] >= RECORDING_AT and not (tmp / "recording.start").exists(): (tmp / "recording.start").write_text(f"{EPOCH + RECORDING_AT}\n")
    if clock[0] > RECORDING_AT + 230: pad.running = False
spec.loader.exec_module(pad)
pad.time.sleep, pad.time.monotonic, pad.time.time = sleep, lambda: clock[0], lambda: EPOCH + clock[0]
pad.signal.signal = lambda *a: None
argv = ["pad.py", "--ready-file", str(tmp / "r"), "--boot-wait-file", str(tmp / "boot-wait")]
if "recording-start-file" in pathlib.Path(path).read_text(): argv += [
        "--recording-start-file", str(tmp / "recording.start")]
if hold is not None:
    (tmp / "stick-hold").write_text(hold); argv += ["--stick-hold-file", str(tmp / "stick-hold")]
pad.sys.argv = argv
import contextlib, io
with contextlib.redirect_stdout(io.StringIO()):
    try: pad.main()
    except SystemExit: pass
keys = [(t, c) for t, k, c, v in events if k == "EV_KEY" and v == 1]
ys = [t for t, k, c, v in events if k == "EV_ABS" and c == "ABS_Y"]
print(f"first press  {keys[0][1]:<10} at {keys[0][0] - RECORDING_AT:6.1f} s into the recording")
downs = [(t, v) for t, k, c, v in events if k == "EV_ABS" and c == "ABS_Y" and v == 32767]
t0 = downs[0][0]; nxt = min(t for t in ys if t > t0)
print(f"stick down   held {nxt - t0:.2f} s = {round((nxt - t0) * 60)} frames at 60 Hz")
