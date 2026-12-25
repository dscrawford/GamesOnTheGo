"""Before/after #37: what a walk hears when it opens with the stick still held. render.py before.txt after.txt out.svg"""
import re, subprocess, sys, os
def lines(path):
    out = ["walk: GameCube layout, first prompt A", ""]
    for row in open(path).read().rstrip().split("\n"):
        at, what, heard = row.split("|")
        if at:
            out.append(f"{at:>6}  {what:<26}{heard.lower()}")
        else:
            m = re.match(r"(\w+) <- Binding \{ kind: (\w+), index: (\d+), value: (-?\d+)", heard)
            ctl, kind, idx, val = m.groups()
            src = f"axis {idx} {'left' if val == '-1' else 'right'}" if kind == "Axis" else f"button {idx}"
            out.append(f"{'':>8}-> prompt {ctl} bound to {src}")
    bound = sum(1 for l in out if "bound to axis" in l)
    out += ["", f"{bound} prompt(s) bound with nothing pressed"]
    return out
b, a, out = sys.argv[1:4]
for src, dst in ((b, "before.lines"), (a, "after.lines")):
    open(dst, "w").write("\n".join(lines(src)) + "\n")
subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "term.py"), "before.lines", "after.lines",
                "Before: letting go is taken as a push (8b504dc)", "After: letting go answers nothing (297b8b2)",
                "danstick-core MappingRun fed the same events at each commit by probe.rs: rest taken where the stick sat as the walk opened (held right).|Before, the first prompt (A) is bound to left stick left and the real A press lands on B; after, A gets the A button.", out], check=True)
