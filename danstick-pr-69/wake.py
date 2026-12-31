"""Before/after for the per-report work: press delay against controller count, from the bench's JSONL."""
import json, statistics, sys
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
src, out = sys.argv[1:3]
BASE, FINAL, INK, MUTED = "#4477AA", "#EE7733", "#222222", "#666666"
rows = [json.loads(l) for l in open(src)]
def series(binary, f):
    pts = {}
    for r in rows:
        if r["bin"] == binary: pts.setdefault(r["pads"], []).append(f(r))
    return sorted(pts.items())
panels = [
    ("How late the slowest 1 in 100 presses arrive (ms)", lambda r: r["latency_ms"]["p99"], (16.7, "one screen frame")),
    ("How late a typical press arrives (ms)", lambda r: r["latency_ms"]["p50"], None),
]
fig, axes = plt.subplots(2, 1, figsize=(8, 7.6), dpi=130)
for ax, (title, f, ref) in zip(axes, panels):
    for label, col, b in (("Before", BASE, "m-main"), ("After", FINAL, "m-wake")):
        s = series(b, f); x = [p for p, _ in s]
        ax.fill_between(x, [min(v) for _, v in s], [max(v) for _, v in s], color=col, alpha=0.2, lw=0)
        ax.plot(x, [statistics.median(v) for _, v in s], color=col, lw=3, marker="o", ms=7, label=label)
    ax.set_xticks(x); ax.set_xticklabels([str(p) for p in x]); ax.set_ylim(bottom=0)
    if ref:
        ax.axhline(ref[0], color=MUTED, lw=1.5, ls="--"); ax.text(x[-1], ref[0] - 2.2, ref[1], color=MUTED, fontsize=13, ha="right")
    ax.set_title(title, fontsize=16, color=INK, loc="left", pad=10)
    ax.set_xlabel("controllers connected, each sending 1000 reports a second", fontsize=13, color=MUTED)
    ax.grid(True, axis="y", color="#DDDDDD", lw=0.7); ax.set_axisbelow(True)
    for sp in ("top", "right"): ax.spines[sp].set_visible(False)
    ax.tick_params(colors=MUTED, labelsize=13); ax.legend(frameon=False, fontsize=14, loc="upper left")
fig.suptitle("Press delay as controllers are added, before and after", fontsize=17, color=INK, x=0.02, ha="left")
fig.text(0.02, 0.005, "Line: middle of three runs. Band: the three runs' spread. Simulated controllers on a shared 4-CPU box.", fontsize=10.5, color=MUTED)
fig.tight_layout(rect=(0, 0.02, 1, 0.96)); fig.savefig(out)
