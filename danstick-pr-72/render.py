"""Which thread sends the Triton liveness probe, before and after: call sites counted from the source."""
import re, subprocess, sys
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
repo, base, head, out = sys.argv[1:5]
INK, MUTED, LOOP, OFF = "#222222", "#666666", "#EE7733", "#4477AA"
def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:rust/crates/{path}"], capture_output=True, text=True, check=True).stdout
def facts(rev):
    pad = show(rev, "danstick-input/src/pad.rs")
    server = show(rev, "danstick-daemon/src/server.rs")
    discovery_probes = len(re.findall(r"triton::slots\(true\)", pad))
    discovery_reads = len(re.findall(r"triton::slots_known\(\)", pad))
    thread_probe = len(re.findall(r"Probe::spawn\(triton_live\)", server))
    return discovery_probes, discovery_reads, thread_probe
fig, axes = plt.subplots(2, 1, figsize=(10, 8.4))
for ax, (title, rev) in zip(axes, [("Before", base), ("After", head)]):
    probes, reads, thread = facts(rev)
    ax.set_xlim(0, 10); ax.set_ylim(0, 4); ax.axis("off")
    ax.set_title(f"{title}: who asks a Steam Controller slot whether it is on", fontsize=17, color=INK, loc="left", pad=10)
    def box(x, y, text, color):
        ax.add_patch(plt.Rectangle((x, y), 4.2, 1.2, facecolor=color, alpha=0.16, edgecolor=color, linewidth=2))
        ax.text(x + 2.1, y + 0.6, text, ha="center", va="center", fontsize=14, color=INK)
    box(0.3, 2.4, f"Once a second\nasks on its own thread ({thread} place)", OFF)
    if probes:
        box(0.3, 0.5, f"A controller is plugged in\nasks on the input thread ({probes} place)", LOOP)
        ax.text(5.0, 1.1, "every press waits\nwhile USB answers", fontsize=14, color=LOOP, va="center")
    else:
        box(0.3, 0.5, f"A controller is plugged in\nreads the last answer ({reads} place)", OFF)
        ax.annotate("", xy=(2.4, 1.75), xytext=(2.4, 2.35), arrowprops=dict(arrowstyle="->", color=OFF, lw=2))
        ax.text(5.0, 1.1, "presses do not wait", fontsize=14, color=OFF, va="center")
    ax.text(5.0, 3.0, "presses do not wait", fontsize=14, color=OFF, va="center")
fig.text(0.02, 0.015, f"Orange: work on the thread that carries presses. Blue: off it. Counts are call sites in pad.rs and server.rs at {base[:7]} and {head[:7]}; nothing was timed (no hardware).", fontsize=10.5, color=MUTED, wrap=True)
fig.tight_layout(rect=(0, 0.05, 1, 1))
fig.savefig(out, dpi=110)
