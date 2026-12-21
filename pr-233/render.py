"""inheritsPlatform before/after, from the CI job timestamps."""
from datetime import datetime as D
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
f = "%H:%M:%S"
def mins(a, b): return (D.strptime(b, f) - D.strptime(a, f)).seconds / 60
rows = [
    ("Before: run 50825383465 (#205)", mins("14:58:14", "15:33:49"), 375, "#c0504d"),
    ("Before: run 50822229837", mins("14:47:14", "15:17:32"), 375, "#c0504d"),
    ("After: run 50839787240 (#233)", 1 + 41 / 60, 22, "#4f81bd"),
]
fig, ax = plt.subplots(figsize=(9, 3.2), dpi=130)
for i, (label, m, drvs, c) in enumerate(rows):
    ax.barh(i, m, color=c)
    ax.text(m + 0.4, i, f"{m:.1f} min, {drvs} derivations built", va="center", fontsize=9)
ax.set_yticks(range(len(rows)), [r[0] for r in rows], fontsize=9)
ax.invert_yaxis(); ax.set_xlim(0, 48); ax.set_xlabel("minutes, cold GitHub runner")
ax.spines[["top", "right"]].set_visible(False)
ax.set_title("inheritsPlatform: before (builds every emulator) / after (greps the launcher text)", fontsize=10)
fig.text(0.01, 0.01, "Legend: red = before #233, blue = after. Derivation counts from nix build --dry-run.", fontsize=8, color="#555")
fig.tight_layout(rect=(0, 0.05, 1, 1)); fig.savefig("inherits-platform.png")
