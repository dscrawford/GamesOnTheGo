"""Before/after push-to-green for #465 and #468, drawn from rows.json (fetch.py, Actions API)."""
import json, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Patch

d = json.load(open(sys.argv[1]))
B, A, Q, INK, MUTED = "#a3a8b0", "#2a6fdb", "#e3e5e8", "#1f2328", "#59636e"

def panel(ax, rows, title, goal=None):
    h = 0.36
    for i, (label, before, after) in enumerate(rows):
        y = len(rows) - 1 - i
        for off, r, c, tag in ((h / 2, before, B, "before"), (-h / 2, after, A, "after")):
            q = r["queued"]
            if q:
                ax.barh(y + off, q, height=h - 0.04, color=Q, edgecolor=c, linewidth=1, hatch="///")
            ax.barh(y + off, r["min"] - q, left=q, height=h - 0.04, color=c)
            note = f"{r['min']:.1f} min" + (f"  ({q:.0f} queued)" if q else "")
            if tag == "after" and r["min"] < 1:
                note += "  e2e not needed"
            ax.text(r["min"] + ax_max(rows) * 0.015, y + off, note + f"   {r['pr']}", va="center", fontsize=8, color=INK)
    ax.set_yticks(range(len(rows)))
    ax.set_yticklabels([r[0] for r in reversed(rows)], fontsize=10, color=INK)
    if goal:
        ax.axvline(goal, color=MUTED, linestyle=(0, (3, 3)), linewidth=1)
        ax.text(goal, len(rows) - 0.5, f" {goal} min goal", color=MUTED, fontsize=8)
    ax.set_xlim(0, ax_max(rows) * 1.75)
    ax.set_title(title, loc="left", fontsize=11, color=INK)
    style(ax)

def ax_max(rows): return max(max(b["min"], a["min"]) for _, b, a in rows)
def style(ax):
    for s in ("top", "right", "left"):
        ax.spines[s].set_visible(False)
    ax.tick_params(axis="y", length=0)
    ax.grid(axis="x", color="#eceef0", linewidth=0.8)
    ax.set_axisbelow(True)
    ax.set_xlabel("minutes", color=MUTED, fontsize=8)

fig, axes = plt.subplots(3, 1, figsize=(10.5, 8.2), dpi=150, gridspec_kw={"height_ratios": [2, 2, 1]})
panel(axes[0], d["ci"], "#465 · push → ci ok", goal=5)
panel(axes[1], d["e2e"], "#465 · push → e2e ok (hatched: waiting for the one cluster runner)")
b, a = d["py"]
py = [["python-tests job", {**b, "queued": 0, "pr": "pytest, 1 process"}, {**a, "queued": 0, "pr": "pytest-xdist, -n 4"}]]
panel(axes[2], py, "#468 · python-tests job alone")
axes[0].legend(handles=[Patch(color=B, label="Before: development's CI"), Patch(color=A, label="After: with the PR, warm deps cache")],
               loc="lower right", frameon=False, fontsize=8.5)
fig.suptitle("Before / after: a PR's CI, push to green", x=0.01, ha="left", fontsize=14, color=INK)
fig.text(0.01, 0.005, "Wall-clock from the GitHub Actions API. Before: #434 (port) and #461 (picker). After: dry-run PRs #466 (port) and #467 (picker).",
         fontsize=7.5, color=MUTED)
fig.tight_layout(rect=(0, 0.02, 1, 0.97))
fig.savefig(sys.argv[2])
