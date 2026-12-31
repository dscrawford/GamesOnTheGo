"""Baseline vs optimized through real uinput: table and figure from the bench's JSONL."""
import glob, json, statistics, sys
src, out_md, out_png = sys.argv[1], sys.argv[2], sys.argv[3]
runs = {"base": {}, "final": {}}
for n in runs:
    for f in sorted(glob.glob(f"{src}/{n}-*.jsonl")):
        for l in open(f):
            r = json.loads(l)
            if "skipped" in r:
                print("SKIPPED", n, f, r.get("skipped")); continue
            runs[n].setdefault((r["pads"], r["rate_hz"], r["streams"], r["consumer"]), []).append(r)
med = lambda rs, f: statistics.median(f(r) for r in rs)
fields = {
    "p99": lambda r: r["latency_ms"]["p99"], "p50": lambda r: r["latency_ms"]["p50"],
    "rw": lambda r: r["rw_syscalls_per_report"], "alloc": lambda r: r["allocs_per_report"],
    "cpu": lambda r: r["cpu_pct_per_pad_daemon"], "lost": lambda r: r["lost"],
    "order": lambda r: r["order_violations"], "rps": lambda r: r["reports_per_s_per_pad"],
}
keys = sorted(runs["base"])
L = [f"runs per binary: {len(glob.glob(src+'/base-*.jsonl'))} / {len(glob.glob(src+'/final-*.jsonl'))}; points: {len(keys)}", ""]
for n in runs:
    tot = {c: sum(r["lost"] for k, rs in runs[n].items() if k[3] == c for r in rs) for c in ("fast", "slow", "stalled")}
    order = sum(r["order_violations"] for rs in runs[n].values() for r in rs)
    worst = {c: max(fields["p99"](r) for k, rs in runs[n].items() if k[3] == c for r in rs) for c in ("fast", "slow", "stalled")}
    L.append(f"{n}: lost by consumer {tot}, order violations {order}, worst single-run p99 by consumer {worst}")
L += ["", "| pads | Hz | streams | consumer | p99 ms base (runs) | p99 ms final (runs) | rw syscalls/report base → final | allocs/report base → final | daemon cpu %/pad base → final | lost base / final |", "|--:|--:|---|---|---|---|---|---|---|---|"]
for k in keys:
    b, f = runs["base"][k], runs["final"].get(k, [])
    if not f: continue
    p = lambda rs: f"{med(rs, fields['p99']):.2f} ({' / '.join(f'{fields['p99'](r):.2f}' for r in rs)})"
    L.append(f"| {k[0]} | {k[1]} | {k[2]} | {k[3]} | {p(b)} | {p(f)} | {med(b, fields['rw']):.2f} → {med(f, fields['rw']):.2f} | {med(b, fields['alloc']):.2f} → {med(f, fields['alloc']):.2f} | {med(b, fields['cpu']):.2f} → {med(f, fields['cpu']):.2f} | {sum(r['lost'] for r in b)} / {sum(r['lost'] for r in f)} |")
open(out_md, "w").write("\n".join(L) + "\n")
print("\n".join(L[:6]))

import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
BASE, FINAL, INK, MUTED = "#4477AA", "#EE7733", "#222222", "#777777"
names = {"base": ("Before: main with #65 (4536239)", BASE), "final": ("After: perf/hot-path (d78902d)", FINAL)}
panels = [("p99", "p99 press-to-clone latency (ms)", True), ("rw", "read/write syscalls per report", False), ("cpu", "daemon CPU per pad (%)", False)]
fig, axes = plt.subplots(1, 3, figsize=(14, 4.6), dpi=150)
for ax, (fld, title, log) in zip(axes, panels):
    for n, (label, col) in names.items():
        pads = sorted({k[0] for k in runs[n]})
        sel = lambda p: runs[n].get((p, 1000, "sticks", "fast"), [])
        pads = [p for p in pads if sel(p)]
        vals = [[fields[fld](r) for r in sel(p)] for p in pads]
        ax.fill_between(pads, [min(v) for v in vals], [max(v) for v in vals], color=col, alpha=0.18, lw=0)
        ax.plot(pads, [statistics.median(v) for v in vals], color=col, lw=2, marker="o", ms=5, label=label)
    ax.set_xscale("log", base=2); ax.set_xticks(pads); ax.set_xticklabels([str(p) for p in pads])
    if log: ax.set_yscale("log")
    else: ax.set_ylim(bottom=0)
    ax.set_title(title, fontsize=11, color=INK, loc="left"); ax.set_xlabel("pads", color=MUTED)
    ax.grid(True, axis="y", color="#DDDDDD", lw=0.6); ax.set_axisbelow(True)
    for s in ("top", "right"): ax.spines[s].set_visible(False)
    ax.tick_params(colors=MUTED)
axes[0].legend(frameon=False, fontsize=9, loc="upper left")
fig.suptitle("danstick through real /dev/uinput, before and after: sticks at 1 kHz, fast consumer (cluster node2, median and range of the runs)", fontsize=12, color=INK, x=0.01, ha="left")
fig.tight_layout(rect=(0, 0, 1, 0.94)); fig.savefig(out_png)
