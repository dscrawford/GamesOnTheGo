"""Before/after for danstick#63: the Puck regression test on main and on the PR branch."""
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

before = open("before.txt").read().strip()
after = open("after.txt").read().strip()
cmd = "$ cargo test -p danstick-input --test triton_protocol continuous\n"
fig, axes = plt.subplots(2, 1, figsize=(11, 6.2))
panels = [
    ("Before: danstick main 8056fea",
     "read loop: read Puck -> on each FF change, write(hidraw) [blocks] -> next read",
     cmd + before.replace(" (21224)", ""), "#c0392b"),
    (f"After: PR #63 {sys.argv[1][:7]}",
     "read loop: read Puck -> post(level) to a 1-slot mailbox\nout thread: newest level -> write(hidraw), >= 20 ms apart; lizard-off every 3 s",
     cmd + after, "#1e8449"),
]
for ax, (title, flow, text, colour) in zip(axes, panels):
    ax.axis("off")
    ax.set_title(title, fontsize=13, color=colour, loc="left")
    ax.text(0, 0.95, flow, fontsize=10, va="top", family="DejaVu Sans")
    ax.text(0, 0.55, text, fontsize=9, va="top", family="DejaVu Sans Mono",
            bbox=dict(facecolor="#111", edgecolor=colour, boxstyle="round,pad=0.6"), color="#eee", wrap=True)
fig.suptitle("A level change every 1 ms (GTA VI engine rumble) on a pty Steam Controller Puck", fontsize=14)
fig.text(0.5, 0.0, "Legend: the test allows one rumble write per 20 ms, and each press must land within a frame (16 ms). Output is from the real runs.",
         ha="center", fontsize=9, color="#444")
fig.savefig("rumble-before-after.png", dpi=110, bbox_inches="tight")
