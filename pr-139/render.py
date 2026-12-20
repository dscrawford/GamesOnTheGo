"""Dumbbell of % with art per platform, read from the before/after table in docs/art-audit-2026-12-19.md."""
import sys, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
doc = open(sys.argv[1]).read().split("### Before and after")[1].split("###")[0]
rows = []
for line in doc.splitlines():
    c = [x.strip() for x in line.strip("|").split("|")]
    if len(c) == 9 and c[1].isdigit():
        g = int(c[1]); rows.append((c[0].strip("*"), g, int(c[2]) / g * 100, int(c[3]) / g * 100, int(c[5])))
rows = [r for r in rows if r[1] > 10 or r[0] == "all"]
rows.sort(key=lambda r: (r[0] != "all", -r[2]), reverse=True)
BEFORE, AFTER, INK, MUTED = "#9aa0a6", "#1a6fd6", "#1f2328", "#59636e"
fig, ax = plt.subplots(figsize=(10, 6.2), dpi=150)
for i, (name, g, b, a, miss) in enumerate(rows):
    ax.plot([b, a], [i, i], color="#d0d7de", lw=2, zorder=1)
    ax.scatter([b], [i], s=70, color=BEFORE, zorder=2, edgecolor="white", linewidth=2)
    ax.scatter([a], [i], s=70, color=AFTER, zorder=3, edgecolor="white", linewidth=2)
    ax.text(101.5, i, f"{a:.1f}%  ({miss} still missing)", va="center", fontsize=9, color=INK)
labels = [f"{n} ({g})" if n != "all" else f"all games ({g})" for n, g, *_ in rows]
ax.set_yticks(range(len(rows)), labels, fontsize=9.5, color=INK)
ax.set_xlim(0, 100); ax.set_xlabel("% of games with art", color=MUTED)
ax.grid(axis="x", color="#eaeef2", lw=1); ax.set_axisbelow(True)
for s in ("top", "right", "left"): ax.spines[s].set_visible(False)
ax.spines["bottom"].set_color("#d0d7de"); ax.tick_params(colors=MUTED, length=0)
ax.scatter([], [], s=70, color=BEFORE, label="before (2026-12-19 audit)")
ax.scatter([], [], s=70, color=AFTER, label="after backfill (2026-12-20)")
ax.legend(loc="lower left", bbox_to_anchor=(0, 1.0), ncol=2, frameon=False, fontsize=9)
ax.set_title("Games with art, before and after the backfill: 91% → 98.5%", loc="left", fontsize=12, color=INK, pad=30)
fig.subplots_adjust(left=0.17, right=0.78)
fig.savefig("art-after.png")
