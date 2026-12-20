"""Before/after build times from results.tsv (bench/t.sh output)."""
import csv, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

rows = {r[0]: float(r[1]) for r in csv.reader(open(sys.argv[1]), delimiter="\t") if r[2] == "0"}
scen = [
    ("(1) one-line change: gotg-killswitch", "before-1-killswitch", "after-1-killswitch"),
    ("(1) one-line change: checks.rust", "before-1-rustcheck", "after-1-rustcheck"),
    ("(2) danstick pin bump: danstick-rs", "before-2-bump", "after-2-bump"),
    ("(2) pin bump, CI already pushed to Attic", "before-2-bump", "after-2-bump-attic"),
]
BEFORE, AFTER, INK, MUTED = "#9aa0a6", "#2a6fdb", "#202124", "#5f6368"
fig, ax = plt.subplots(figsize=(10, 4.6), dpi=150)
h = 0.36
for i, (label, b, a) in enumerate(scen):
    y = len(scen) - 1 - i
    for off, key, col in ((h / 2, b, BEFORE), (-h / 2, a, AFTER)):
        v = rows[key]
        ax.barh(y + off, v, height=h - 0.04, color=col)
        ax.text(v + 6, y + off, f"{v:.0f} s" if v >= 10 else f"{v:.1f} s", va="center", fontsize=9, color=INK)
ax.set_yticks(range(len(scen)), [s[0] for s in reversed(scen)], fontsize=9, color=INK)
ax.set_xlabel("seconds, --max-jobs 2 --cores 4 (8-vCPU sandbox)", color=MUTED, fontsize=9)
for s in ("top", "right"):
    ax.spines[s].set_visible(False)
ax.grid(axis="x", color="#e8eaed"); ax.set_axisbelow(True)
ax.set_xlim(0, max(rows[k] for s in scen for k in s[1:]) * 1.12)
from matplotlib.patches import Patch
ax.legend(handles=[Patch(color=BEFORE, label="Before: buildRustPackage, no shared cache"),
                   Patch(color=AFTER, label="After: crane deps cached (+ Attic)")],
          loc="lower right", frameon=False, fontsize=9)
ax.set_title("Before / after: rebuild time for the same change", loc="left", fontsize=12, color=INK)
fig.tight_layout(); fig.savefig(sys.argv[2])
