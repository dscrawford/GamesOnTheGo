"""What ci-plan.sh plans for a one-line gotg-killswitch edit, master vs #234 (local runs)."""
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
before = ["client", "client-tests", "inheritsPlatform", "library", "rust"], 3
after = ["client", "client-tests", "library", "rust"], 0
fig, axes = plt.subplots(1, 2, figsize=(9, 3.4), dpi=130)
for ax, (title, (checks, envs)) in zip(axes, [("Before (master): kill switch edit", before), ("After (#234): kill switch edit", after)]):
    ax.axis("off"); ax.set_title(title, fontsize=10)
    for i, c in enumerate(checks):
        heavy = c == "inheritsPlatform"
        ax.text(0.05, 0.85 - i * 0.12, ("● " if heavy else "○ ") + c, fontsize=10, color="#c0504d" if heavy else "#333", transform=ax.transAxes)
    ax.text(0.05, 0.85 - len(checks) * 0.12, f"{'● ' if envs else '○ '}environments to build: {envs}", fontsize=10,
            color="#c0504d" if envs else "#333", transform=ax.transAxes)
fig.text(0.01, 0.02, "Legend: red ● = a heavy job planned only because gotg-pads' drvPath moved. Output of .github/scripts/ci-plan.sh, base = the commit before the edit.", fontsize=7.5, color="#555")
fig.tight_layout(rect=(0, 0.06, 1, 1)); fig.savefig("plan-killswitch-edit.png")
