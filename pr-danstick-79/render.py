"""Before/after chart of a game's rumble upload round trip, from the journey's cluster logs."""
import re
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

LINE = re.compile(r"RUMBLEFRAMES upload: n=(\d+) p50=([\d.]+) p99=([\d.]+) max=([\d.]+) over4=(\d+) over16=(\d+)")


def runs(paths):
    out = []
    for path in paths:
        for match in LINE.finditer(open(path).read()):
            n, p50, p99, worst, over4, over16 = match.groups()
            out.append(dict(p99=float(p99), max=float(worst), over16=int(over16)))
    return out


before = runs(sys.argv[1].split(","))
after = runs(sys.argv[2].split(","))
out = sys.argv[3]

BEFORE, AFTER = "#c2410c", "#1d4ed8"
INK, MUTED, GRID = "#1f2937", "#6b7280", "#e5e7eb"
plt.rcParams.update({"font.size": 17, "font.family": "DejaVu Sans"})
fig, axes = plt.subplots(2, 1, figsize=(12, 8.6), sharex=True)
fig.patch.set_facecolor("white")
rows = [("Before the fix", before, BEFORE), ("After the fix", after, AFTER)]
for ax, key, title, goal in [
    (axes[0], "max", "Slowest rumble call in each 6-second run", 4),
    (axes[1], "p99", "99th percentile rumble call in each run", 1),
]:
    for y, (label, data, color) in enumerate(rows):
        xs = [run[key] for run in data]
        jitter = [(-0.12 + 0.24 * i / max(1, len(xs) - 1)) for i in range(len(xs))]
        ax.scatter(xs, [1 - y + j for j in jitter], s=110, color=color, edgecolor="white", linewidth=2, zorder=3)
        ax.text(0.105, 1 - y + 0.3, f"{label} ({len(xs)} runs)", color=INK, fontsize=16, va="center")
    ax.axvline(16.7, color=INK, linewidth=2, linestyle="--", zorder=2)
    ax.axvline(goal, color=MUTED, linewidth=2, linestyle=":", zorder=2)
    ax.text(goal * 1.05, -0.45, f"goal: under {goal} ms", color=MUTED, fontsize=14)
    ax.set_xscale("log")
    ax.set_xlim(0.1, 120)
    ax.set_ylim(-0.55, 1.6)
    ax.set_yticks([])
    ax.set_title(title, loc="left", fontsize=20, color=INK, pad=12)
    ax.grid(axis="x", color=GRID, zorder=0)
    for side in ("top", "right", "left"):
        ax.spines[side].set_visible(False)
    ax.spines["bottom"].set_color(MUTED)
axes[0].text(17.5, 1.45, "one frame (16.7 ms)", color=INK, fontsize=14)
axes[1].set_xticks([0.1, 0.3, 1, 4, 16.7, 60])
axes[1].set_xticklabels(["0.1", "0.3", "1", "4", "16.7", "60"])
axes[1].set_xlabel("milliseconds the game waited (log scale)", color=INK)
worst_before = max(run["max"] for run in before)
worst_after = max(run["max"] for run in after)
frames = sum(run["over16"] for run in before) / len(before)
fig.suptitle(
    f"A game setting its rumble every frame on a danstick clone\n"
    f"worst wait {worst_before:.0f} ms before, {worst_after:.1f} ms after; "
    f"{frames:.1f} calls per run over a frame before, 0 after",
    x=0.02, ha="left", fontsize=18, color=INK, y=0.995,
)
fig.tight_layout(rect=(0, 0, 1, 0.965))
fig.savefig(out, dpi=110)
print(len(before), len(after), worst_before, worst_after)
