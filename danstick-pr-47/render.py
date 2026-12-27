"""Per-player latency from the storm test's CI log: before (untested) and after."""
import re
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

log, out = sys.argv[1], sys.argv[2]
rows = []
for line in open(log):
    m = re.match(r"STORM player (\d) n=(\d+) p50=([\d.]+) p95=([\d.]+) p99=([\d.]+) max=([\d.]+) ms lost=(\d+)", line.strip())
    if m:
        rows.append((int(m[1]), int(m[2]), *map(float, m.groups()[2:6]), int(m[7])))
summary = next(l.strip() for l in open(log) if l.startswith("STORM ") and "spread" in l)
cps = re.search(r"\(([\d.]+) cps each\)", summary)[1]
spread = re.search(r"spread ([\d.]+) ms", summary)[1]

INK, MUTED, GRID, SERIES, FRAME = "#1f2328", "#59636e", "#d8dee4", "#2f6fdb", "#b4232c"
fig, (before, after) = plt.subplots(1, 2, figsize=(13, 4.6), gridspec_kw={"width_ratios": [1, 2.2]})
for ax in (before, after):
    ax.set_facecolor("white")
    for s in ax.spines.values():
        s.set_color(GRID)

before.set_xticks([]), before.set_yticks([])
before.set_title("Before: no four-player test", loc="left", color=INK, fontsize=12, weight="bold")
before.text(0.05, 0.62, "The only latency journey timed one\nseated player while three others joined,\nand it was #[ignore]d (prints, never fails).",
            color=INK, fontsize=10.5, va="center", transform=before.transAxes)
before.text(0.05, 0.22, "No test held 4 pads × 20 CPS together.", color=MUTED, fontsize=10, transform=before.transAxes)

marks = [("p50", 2, "o", 9), ("p95", 3, "D", 7), ("p99", 4, "s", 7), ("max", 5, "|", 14)]
for name, i, marker, size in marks:
    xs = [r[i] for r in rows]
    ys = [r[0] for r in rows]
    after.scatter(xs, ys, marker=marker, s=size**2, color=SERIES if name != "max" else INK, zorder=3,
                  edgecolors=None if marker == "|" else "white", linewidths=1.5 if marker != "|" else 2, label=name)
for player, n, p50, p95, p99, mx, lost in rows:
    after.plot([p50, mx], [player, player], color=GRID, lw=2, zorder=2)
    after.text(22, player, f"n={n}  lost={lost}", va="center", color=MUTED, fontsize=9.5)
after.axvline(16.7, color=FRAME, ls="--", lw=1.5)
after.text(15.5, 4.55, "one frame, 16.7 ms (p95 bound) ", color=FRAME, fontsize=9.5, va="center", ha="right")
after.set_xscale("log")
after.set_xlim(0.03, 60)
after.set_xticks([0.05, 0.1, 0.3, 1, 3, 10, 16.7], ["0.05", "0.1", "0.3", "1", "3", "10", "16.7"])
after.minorticks_off()
after.set_ylim(4.8, 0.4)
after.set_yticks([r[0] for r in rows], [f"Player {r[0]}" for r in rows], color=INK)
after.tick_params(colors=MUTED)
after.grid(axis="x", color=GRID, lw=0.8)
after.set_xlabel("write → clone read, ms (log scale)", color=MUTED)
after.set_title(f"After: 4 players × {cps} CPS at once, medians {spread} ms apart", loc="left", color=INK, fontsize=12, weight="bold")
after.legend(loc="lower right", frameon=False, ncol=4, fontsize=9.5, bbox_to_anchor=(1, -0.32))
fig.text(0.01, 0.01, "Legend: each row is one seated player; dots are percentiles of 400 edges from CI run 52143298284 (GitHub runner, /dev/uinput). Seating stays open throughout.",
         color=MUTED, fontsize=9)
fig.tight_layout(rect=(0, 0.05, 1, 1))
fig.savefig(out, dpi=130, facecolor="white")
