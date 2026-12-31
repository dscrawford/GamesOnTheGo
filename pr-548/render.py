"""Stacked before/after figures for the PR bodies, from the bench's JSONL."""
import glob, json, statistics, sys
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
scale, uinput_dir, which, out = sys.argv[1:5]
BASE, FINAL, INK, MUTED = "#4477AA", "#EE7733", "#222222", "#666666"
fake = [json.loads(l) for l in open(scale)]
def fake_series(binary, f):
    pts = {}
    for r in fake:
        if binary in r["bin"]: pts.setdefault(r["pads"], []).append(f(r))
    return sorted(pts.items())
def uinput_series(n, f):
    pts = {}
    for path in glob.glob(f"{uinput_dir}/{n}-*.jsonl"):
        for l in open(path):
            r = json.loads(l)
            if (r["rate_hz"], r["streams"], r["consumer"]) == (1000, "buttons", "fast"):
                pts.setdefault(r["pads"], []).append(f(r))
    return sorted(pts.items())
who = [("Before", BASE, "m-base", "base")] + ([("After", FINAL, "m-final", "final")] if which == "both" else [])
panels = [
    ("How late the slowest 1 in 100 presses arrive (ms)", "fake", lambda r: r["latency_ms"]["p99"], True, (16.7, "one screen frame")),
    ("Controller reports delivered, of every 1000 sent", "fake", lambda r: r["reports_per_s_per_pad"], False, None),
    ("Memory allocations per controller report", "fake", lambda r: r["allocs_per_report"], False, None),
]
if which == "both":
    panels.append(("Kernel calls per button report, on the real device", "uinput", lambda r: r["rw_syscalls_per_report"], False, None))
else:
    panels = panels[:2]
fig, axes = plt.subplots(len(panels), 1, figsize=(8, 3.6 * len(panels)), dpi=130)
for ax, (title, src, f, log, ref) in zip(axes, panels):
    for label, col, fb, ub in who:
        s = fake_series(fb, f) if src == "fake" else uinput_series(ub, f)
        x = [p for p, _ in s]
        ax.fill_between(x, [min(v) for _, v in s], [max(v) for _, v in s], color=col, alpha=0.2, lw=0)
        ax.plot(x, [statistics.median(v) for _, v in s], color=col, lw=3, marker="o", ms=7, label=label)
    ax.set_xscale("log", base=2); ax.set_xticks(x); ax.set_xticklabels([str(p) for p in x])
    if log: ax.set_yscale("log")
    else: ax.set_ylim(bottom=0)
    if ref:
        ax.axhline(ref[0], color=MUTED, lw=1.5, ls="--"); ax.text(x[0], ref[0] * 1.15, ref[1], color=MUTED, fontsize=13)
    ax.set_title(title, fontsize=16, color=INK, loc="left", pad=10)
    ax.set_xlabel("controllers connected", fontsize=13, color=MUTED)
    ax.grid(True, axis="y", color="#DDDDDD", lw=0.7); ax.set_axisbelow(True)
    for sp in ("top", "right"): ax.spines[sp].set_visible(False)
    ax.tick_params(colors=MUTED, labelsize=13)
    if which == "both": ax.legend(frameon=False, fontsize=14)
fig.suptitle("danstick under load, before and after" if which == "both" else "danstick under load today, as the new benchmark measures it", fontsize=17, color=INK, x=0.02, ha="left")
fig.tight_layout(rect=(0, 0, 1, 0.97)); fig.savefig(out)
