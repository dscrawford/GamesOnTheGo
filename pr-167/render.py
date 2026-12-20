"""Before/after: loudness of a 4-player FSA-like scene, summed vs merged by splitscreen.merge."""
import sys
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
sys.path.insert(0, sys.argv[1])
from splitscreen.merge import BLOCK, RATE, Merger

rng = np.random.default_rng(3)
sec = lambda s: int(RATE * s)
def melody(seconds, notes=(262, 330, 392, 523, 440, 349)):
    f = np.repeat(np.array(notes * 50), sec(0.08))[: sec(seconds)]
    return 0.2 * np.sign(np.sin(2 * np.pi * np.cumsum(f) / RATE))
def delay(x, ms):
    return np.concatenate((np.zeros(sec(ms / 1000)), x))[: len(x)]

T = 3.0
shared = np.zeros(sec(T)); shared[: sec(1)] = melody(1); shared[sec(2):] = melody(1, (196, 247, 294))
private = np.zeros(sec(T)); private[sec(1):] = 0.12 * rng.standard_normal(sec(2))  # only player 2
players = [delay(shared, d) for d in (0, 3, 7, 12)]
players[1] = players[1] + private
target = shared + private  # one copy of what anyone hears

def run(streams):
    m = Merger(len(streams))
    s16 = [np.round(np.repeat(s[:, None], 2, 1) * 32767).astype(np.int16) for s in streams]
    out = [m.mix(np.stack([s[i:i + BLOCK] for s in s16])) for i in range(0, len(streams[0]) // BLOCK * BLOCK, BLOCK)]
    return np.concatenate(out)[:, 0] / 32768
def env(x, w=sec(0.02)):
    n = len(x) // w
    return np.arange(n) * w / RATE, np.sqrt((x[: n * w].reshape(n, w) ** 2).mean(1))

before, after = sum(players), run(players)
fig, axes = plt.subplots(1, 2, figsize=(11, 4.0), sharey=True, dpi=130)
for ax, sig, title, color in ((axes[0], before, "Before: 4 GBAs summed", "#8a8f98"),
                              (axes[1], after, "After: merged (splitscreen.audio)", "#2a6fdb")):
    t, e = env(target); ax.plot(t, e, color="#222", lw=1.2, ls="--", label="one copy (what one player hears)")
    t, e = env(sig); ax.plot(t, e, color=color, lw=2, label=title.split(":")[0].lower())
    ax.set_title(title, fontsize=11, loc="left")
    for x0 in (1, 2): ax.axvline(x0, color="#ddd", lw=1, zorder=0)
    ax.set_xlabel("seconds"); ax.spines[["top", "right"]].set_visible(False); ax.grid(axis="y", color="#eee")
    ax.legend(frameon=False, fontsize=8, loc="center right")
    for x0, lab in ((0.5, "shared sound,\nall 4"), (1.5, "sound only\nplayer 2 hears"), (2.5, "shared +\nplayer 2's")):
        ax.text(x0, 0.99, lab, ha="center", va="top", fontsize=7.5, color="#555", transform=ax.get_xaxis_transform())
axes[0].set_ylabel("loudness (RMS, 20 ms)")
r = lambda x, a, b: float(np.sqrt(np.mean(x[sec(a):sec(b)] ** 2)))
fig.suptitle(f"Shared sound: {r(before,.1,1)/r(target,.1,1):.1f}x one copy before, {r(after,.1,1)/r(target,.1,1):.2f}x after.  "
             f"Player 2's own sound: {r(after,1.1,2)/r(target,1.1,2):.2f}x (untouched).  Copies 0-12 ms apart.", fontsize=9, y=0.03, color="#333", va="bottom")
axes[0].set_ylim(0, 0.62)
fig.tight_layout(rect=(0, 0.1, 1, 1))
fig.savefig("before-after.png")
print("ok")
