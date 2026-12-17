"""For a run's Wolf frames: seconds since the first frame, and whether the top-centre strip differs from a frame at 2-3 s (before any join)."""
import os, sys, runpy
top = runpy.run_path("/workspace/viz/find_overlay.py", run_name="lib")["top"]
d = sys.argv[1]
frames = sorted(os.path.join(d, f) for f in os.listdir(d) if f.endswith(".png"))
t0 = os.stat(frames[0]).st_mtime
timed = [(os.stat(f).st_mtime - t0, f) for f in frames]
base = top(next(f for t, f in timed if t > 2.0))
seen = []
for t, f in timed:
    if not (3.5 < t < 10 or 17.5 < t < 26):
        continue
    if int(t * 2) in {int(s * 2) for s, _ in seen}:
        continue
    rows = top(f)
    changed = sum(1 for y in range(len(rows)) for x in range(0, len(rows[y]), 3)
                  if sum(abs(rows[y][x + k] - base[y][x + k]) for k in range(3)) > 60)
    seen.append((t, changed))
print(d, "last frame at %.1f s" % timed[-1][0])
print(" ".join("%.1f:%d" % (t, c) for t, c in seen))
