"""Timeline of one measured mid-game settings change, read from data/."""
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

D = Path(sys.argv[1] if len(sys.argv) > 1 else "data")
OUT = sys.argv[2] if len(sys.argv) > 2 else "reconnect-timeline.png"

summary = (D / "summary.txt").read_text()
pid_before = re.search(r"pid before: (\d+)", summary)[1]
pid_after, started = re.search(r"pid after: (\d+) \(game processes started: (\d+)\)", summary).groups()
t_apply_rel, t_back_rel = map(float, re.search(r"apply at ([\d.]+) s; Moonlight's new stream at ([\d.]+) s", summary).groups())
t0 = float(re.search(r"recording starts ([\d.]+)", summary)[1])
apply = t0 + t_apply_rel
back = t_back_rel - t_apply_rel


def wall(line):
    s = re.match(r"\[(\S+ \S+)\]", line)[1]
    return datetime.strptime(s, "%Y-%m-%d %H:%M:%S.%f").replace(tzinfo=timezone.utc).timestamp() - apply


clients = [(wall(l), "DIS" not in l) for l in (D / "sunshine-clients.log").read_text().splitlines()]
gone = next(t for t, up in clients if not up and t > -1)
reconnected = next(t for t, up in clients if up and t > 0)

ml = (D / "moonlight-2nd.log").read_text().splitlines()
rel = lambda pat: next(int(l[6:8]) for l in ml if re.search(pat, l))
video_rel = rel(r"Video stream is")
warn_rel = rel(r"doesn't support H\.264")
mode = re.search(r"Video stream is (\d+x\d+x\d+)", "\n".join(ml))[1]

ACCENT, MUTED, INK, SOFT = "#2f6fd6", "#b7bcc6", "#1d2330", "#5b6372"
rows = [
    ("client stops Moonlight; Sunshine sees it leave", 0, gone, ACCENT),
    ("new Moonlight starts up: GPU decoder probes fail, a \"no GPU H.264\" warning shows, then audio + input", gone, reconnected, MUTED),
    (f"Sunshine resumes \"GOTG game\", first {mode.rsplit('x', 1)[0]}@{mode.rsplit('x', 1)[1]} frame", reconnected, max(back, reconnected + 0.08), ACCENT),
]

fig, ax = plt.subplots(figsize=(12, 4.6), dpi=130)
for i, (label, a, b, c) in enumerate(rows):
    y = len(rows) - i
    ax.barh(y, b - a, left=a, height=0.5, color=c, edgecolor="white", linewidth=2)
    ax.text(min(a, back - 0.1), y + 0.38, label, fontsize=10.5, color=INK, va="bottom", ha="left" if a < back - 3 else "right")
    ax.text(b + 0.15, y, f"{b - a:.1f} s" if b - a >= 0.1 else "< 0.1 s", fontsize=9.5, color=SOFT, va="center")
ax.axvline(0, color=INK, lw=1)
ax.axvline(back, color=INK, lw=1)
ax.text(0, 0.25, " pick applied", fontsize=9.5, color=INK)
ax.text(back, 0.25, f" new picture: {back:.1f} s", fontsize=9.5, color=INK)
ax.set_xlim(-0.5, back + 2.2)
ax.set_ylim(0, len(rows) + 0.9)
ax.set_yticks([])
ax.set_xlabel("seconds after the pick", color=SOFT)
for s in ("top", "right", "left"):
    ax.spines[s].set_visible(False)
ax.spines["bottom"].set_color(MUTED)
ax.tick_params(colors=SOFT)
same = "the same process" if pid_before == pid_after and started == "1" else "A NEW PROCESS"
fig.suptitle("After: changing stream settings mid-game reconnects Moonlight; the game keeps running", fontsize=13, color=INK, x=0.02, ha="left")
fig.text(0.02, 0.885, f"Game pid {pid_before} before, {pid_after} after: {same} (started {started}×). Before this PR, Moonlight ran with --quit-after, so leaving the stream ended the game.",
         fontsize=9.5, color=SOFT)
fig.text(0.02, 0.02, "Measured: Sunshine (software x264) on headless sway → GOTG's Moonlight via stream_play_moonlight on a second sway, in a GPU-less sandbox.\n"
         "Grey: Moonlight's own start-up. Much of it is the failed GPU-decoder probing and its warning, which a Deck's hardware decoder should not need (not yet timed on a Deck).", fontsize=8.5, color=SOFT)
fig.subplots_adjust(top=0.82, bottom=0.24, left=0.02, right=0.98)
fig.savefig(OUT, facecolor="white")
print(OUT, f"{back:.1f}s", gone, reconnected)
