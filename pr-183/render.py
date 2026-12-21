"""Before/after: pads held back across a save load, from sim.tsv (the crate's Gate)."""
import csv, sys
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt

rows = list(csv.DictReader(open(sys.argv[1]), delimiter="\t"))
t = [float(r["t"]) for r in rows]
def spans(key, val=lambda r, k: r[k] == "true"):
    out, start = [], None
    for r, x in zip(rows, t):
        on = val(r, key)
        if on and start is None: start = x
        if not on and start is not None: out.append((start, x - start)); start = None
    if start is not None: out.append((start, t[-1] - start))
    return out

fig, ax = plt.subplots(figsize=(10, 3.4), dpi=130)
lanes = [("Steam has the input (app 769)", spans("app", lambda r, k: r[k] == "769"), "#9aa5b1"),
         ("Save loading (reloading)", spans("reloading"), "#e0b84c"),
         ("Before: pads held back", spans("before_held"), "#d64545"),
         ("After: pads held back", spans("after_held"), "#2f7fd1")]
for i, (label, sp, color) in enumerate(reversed(lanes)):
    ax.broken_barh(sp, (i * 10 + 2, 6), color=color)
    for s, w in sp:
        if "held" in label:
            ax.text(s + w / 2, i * 10 + 5, f"{w:.0f} s", ha="center", va="center", color="white", fontsize=9, weight="bold")
ax.set_yticks([i * 10 + 5 for i in range(len(lanes))], [l[0] for l in reversed(lanes)])
ax.set_xlim(0, t[-1]); ax.set_xlabel("seconds")
for x, words in [(10, "load picked"), (40, "game window back"), (60, "Steam button"), (70, "closed")]:
    ax.axvline(x, color="#444", lw=0.6, ls=":"); ax.text(x, 41, words, fontsize=8, ha="center")
ax.set_ylim(0, 44)
ax.set_title("Before vs after: a save loaded at 10 s, then the Steam button at 60 s", fontsize=11)
for s in ("top", "right"): ax.spines[s].set_visible(False)
fig.text(0.01, 0.01, "Legend: bars are when each thing is true. Rows come from sim.tsv: the old edge detector and steam_overlay::Gate fed the same readings.", fontsize=7.5)
fig.tight_layout(rect=(0, 0.04, 1, 1)); fig.savefig(sys.argv[2])
