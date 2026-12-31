"""Before/after figure for danstick#67/#68 from the bench's own JSONL records."""
import json, statistics, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

scale, out = sys.argv[1], sys.argv[2]
rows = [json.loads(l) for l in open(scale)]
BASE, FINAL, INK, MUTED = "#4477AA", "#EE7733", "#222222", "#777777"
names = {"base": ("Before: main with #65 (4536239)", BASE), "final": ("After: perf/hot-path (ec0cc65)", FINAL)}

def series(binary, field):
    pts = {}
    for r in rows:
        if binary in r["bin"]:
            pts.setdefault(r["pads"], []).append(field(r))
    return sorted(pts.items())

fig, axes = plt.subplots(1, 3, figsize=(15, 4.8), dpi=140)
panels = [
    ("Press-to-clone p99 (ms)", lambda r: r["latency_ms"]["p99"], 16.7, "one frame, 16.7 ms"),
    ("Reports delivered per pad per second", lambda r: r["reports_per_s_per_pad"], 1000, "asked: 1000"),
    ("Allocations per report", lambda r: r["allocs_per_report"], None, None),
]
for ax, (title, field, line, line_label) in zip(axes, panels):
    for key, (label, colour) in names.items():
        s = series(key, field)
        xs = [p for p, _ in s]
        mid = [statistics.median(v) for _, v in s]
        lo = [min(v) for _, v in s]
        hi = [max(v) for _, v in s]
        ax.fill_between(xs, lo, hi, color=colour, alpha=0.18, linewidth=0)
        ax.plot(xs, mid, color=colour, linewidth=2, marker="o", markersize=5, label=label)
    if line is not None:
        ax.axhline(line, color=MUTED, linewidth=1, linestyle="--")
        ax.text(16, line, " " + line_label, color=MUTED, fontsize=9, va="bottom")
    ax.set_xscale("log", base=2)
    xs_all = sorted({r["pads"] for r in rows})
    ax.set_xticks(xs_all, [str(x) for x in xs_all])
    ax.set_xlabel("pads at 1 kHz, all streams, fast consumer", color=INK)
    ax.set_title(title, loc="left", fontsize=11, color=INK)
    ax.set_ylim(bottom=0)
    ax.grid(axis="y", color="#e6e6e6", linewidth=0.8)
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)
axes[0].legend(frameon=False, fontsize=9, loc="upper left")
runs = len(rows)
lost = sum(r["lost"] + r["order_violations"] for r in rows)
fig.suptitle("danstick under load, before and after the hot-path commits", x=0.01, ha="left", fontsize=13, color=INK)
fig.text(0.01, 0.01,
         f"Line: median of 3 runs; band: min to max. {runs} runs, presses lost or out of order: {lost}. "
         "Fake pads into the real republisher (no uinput), shared 4-CPU sandbox; past 128 pads the box is the bound.",
         fontsize=8.5, color=MUTED)
fig.tight_layout(rect=(0, 0.04, 1, 0.95))
fig.savefig(out)
