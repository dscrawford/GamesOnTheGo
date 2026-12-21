"""Before/after of KubeServer config/scooter/skills/github-workflow.md (the lines agents read)."""
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
b = open("before.md").read().splitlines()[3:]; a = open("after.md").read().splitlines()[3:]
fig, axes = plt.subplots(1, 2, figsize=(14, 3.6), dpi=120)
for ax, title, lines in [(axes[0], "Before: github-workflow skill", b), (axes[1], "After (KubeServer#194)", a)]:
    ax.axis("off"); ax.set_title(title, loc="left", fontsize=11)
    for i, l in enumerate(lines):
        new = l not in b
        ax.text(0.0, 0.95 - i * 0.075, l, family="monospace", fontsize=7.5, color="#38761d" if new else "#333",
                weight="bold" if new else "normal", transform=ax.transAxes)
fig.text(0.01, 0.01, "Legend: green bold = lines added. Text from the file on each branch.", fontsize=8, color="#555")
fig.tight_layout(rect=(0, 0.05, 1, 1)); fig.savefig("skill.png")
