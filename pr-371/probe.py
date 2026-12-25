"""Time a refresh client out, then report the child's state from /proc."""
import os, pathlib, sys, tempfile, time
from gotg_ui import refreshing
from gotg_ui.catalog import Library
d = pathlib.Path(tempfile.mkdtemp()); s = d / "gotg"
s.write_text("#!/bin/sh\ntrap '' TERM\nwhile :; do sleep 0.05; done\n"); s.chmod(0o755)
os.environ["GOTG_BIN"] = str(s)
refreshing.REAP_SECONDS = 0.5
job = refreshing.Refresh(lambda: Library([]), run=lambda *a: 0)
while not job.done(): time.sleep(0.01)
t = time.monotonic(); code = job._spawn(["refresh", "--strict"], 1.0, {})
pid = job._child.pid; time.sleep(0.3)
try: state = pathlib.Path(f"/proc/{pid}/stat").read_text().split(") ")[1][0]
except FileNotFoundError: state = "gone (reaped)"
print(f"$ gotg refresh --strict   # client ignores SIGTERM, timeout 1.0 s")
print(f"_spawn returned {code} after {time.monotonic()-t:.1f} s")
print(f"child pid {pid}: /proc state = {state}")
print(f"Popen.returncode = {job._child.returncode}")
