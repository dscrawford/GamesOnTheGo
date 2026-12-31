"""PR 553: the owner's card memory log, then what each branch's preLaunch hands Darner."""
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

here = sys.argv[1]
# darner-play-20261231-155623-376-native.log, `card memory:` lines (quoted in the card).
log = [("15:59:56", 8477, 9300), ("16:06:37", 8741, 9400), ("16:09:58", 9141, 9310),
       ("16:11:38", 9266, 9406), ("16:18:19", 9354, 9418), ("16:19:50", 9362, 9386)]
mins = lambda t: (int(t[:2]) - 15) * 60 + int(t[3:5]) + int(t[6:]) / 60 - 59 - 56 / 60
x = [mins(t) for t, _, _ in log]
own = [o for _, o, _ in log]
budget = [b for _, _, b in log]
limit = int(open(f"{here}/out-darner-card-budget.txt").read().split("=")[-1])
before = open(f"{here}/out-development.txt").read().strip()
after = open(f"{here}/out-darner-card-budget.txt").read().strip()

INK, MUTED, SERIES, LIMIT, CRASH = "#1f2328", "#59636e", "#2a6fdb", "#c2410c", "#b42318"
plt.rcParams.update({"font.size": 17, "font.family": "DejaVu Sans", "text.color": INK,
                     "axes.labelcolor": INK, "xtick.color": MUTED, "ytick.color": MUTED})
fig = plt.figure(figsize=(12, 12.5), dpi=100)
ax = fig.add_axes([0.1, 0.5, 0.86, 0.38])
fig.text(0.04, 0.955, "Before: GTA VI filled the graphics card, then it froze", fontsize=24, weight="bold")
fig.text(0.04, 0.92, "Video memory the game used, from the owner's log of 31 Dec", fontsize=17, color=MUTED)
ax.plot(x, budget, color=MUTED, lw=2, ls="--")
ax.plot(x, own, color=SERIES, lw=2.5, marker="o", ms=9)
ax.axhline(limit, color=LIMIT, lw=2.5)
end = mins("16:20:25")
ax.axvline(end, color=CRASH, lw=2, ls=":")
ax.text(0.5, 9470, "all the card had to give", color=MUTED, fontsize=16)
ax.text(0.5, 8820, "game's use", color=SERIES, fontsize=16, weight="bold")
ax.text(0.5, limit - 140, f"new limit: {limit} MB", color=LIMIT, fontsize=16, weight="bold")
ax.text(end - 0.4, 8750, "froze,\ngame ended", color=CRASH, fontsize=16, ha="right")
ax.set_xlim(-0.5, end + 1)
ax.set_ylim(7900, 9650)
ax.set_xlabel("minutes into the drive")
ax.set_ylabel("MB")
for s in ("top", "right"):
    ax.spines[s].set_visible(False)
ax.grid(axis="y", color="#d0d7de", lw=0.8)

fig.text(0.04, 0.37, "After: the game is told to stop 1 GB short", fontsize=24, weight="bold")
fig.text(0.04, 0.335, "What each branch starts Darner with, on a card with 9400 MB free", fontsize=17, color=MUTED)
for y, head, body in ((0.245, "development (before)", before), (0.085, "this PR (after)", after)):
    fig.text(0.06, y + 0.035, head, fontsize=18, weight="bold")
    fig.text(0.06, y - 0.015, body, family="DejaVu Sans Mono", fontsize=16, va="top",
             bbox={"boxstyle": "round,pad=0.6", "fc": "#f6f8fa", "ec": "#d0d7de"})
fig.savefig(f"{here}/before-after.png")
