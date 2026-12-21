"""Pin bump before/after, from results.tsv."""
import csv, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
rows = {r[0]: float(r[1]) for r in csv.reader(open(sys.argv[1]), delimiter="\t") if r[2] == "0"}
bars = [("Before: buildRustPackage\n(one-line danstick-core bump)", rows["before-2-bump"], "#9aa0a6"),
        ("After: this PR's bump, 5c8d88f\n(crane, deps cached)", rows["pin-bump-crane"], "#2a6fdb")]
fig, ax = plt.subplots(figsize=(9, 2.8), dpi=150)
for i, (l, v, c) in enumerate(reversed(bars)):
    ax.barh(i, v, height=0.55, color=c); ax.text(v + 8, i, f"{v:.0f} s", va="center", fontsize=10, color="#202124")
ax.set_yticks(range(2), [b[0] for b in reversed(bars)], fontsize=9)
ax.set_xlim(0, max(b[1] for b in bars) * 1.15)
for s in ("top", "right"): ax.spines[s].set_visible(False)
ax.grid(axis="x", color="#e8eaed"); ax.set_axisbelow(True)
ax.set_xlabel("seconds to build danstick-rs after a pin bump, --max-jobs 2 --cores 4", color="#5f6368", fontsize=9)
ax.set_title("Before / after: a danstick pin bump in GOTG", loc="left", fontsize=12)
fig.tight_layout(); fig.savefig(sys.argv[2])
