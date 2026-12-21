"""Before/after terminal capture of `gotg library --branch`, master's client vs #240's."""
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
b, a = open("before.txt").read(), open("after.txt").read()
fig, axes = plt.subplots(1, 2, figsize=(14, 4.2), dpi=120)
for ax, title, text in [(axes[0], "Before (master): --branch is taken for a library path", b),
                        (axes[1], "After (#240): the library follows a branch", a)]:
    ax.axis("off"); ax.set_title(title, fontsize=11, loc="left")
    ax.add_patch(plt.Rectangle((0, 0), 1, 1, transform=ax.transAxes, color="#1e1e1e"))
    for i, line in enumerate(text.splitlines()):
        ax.text(0.02, 0.92 - i * 0.085, line, family="monospace", fontsize=8.5,
                color="#9cdcfe" if line.startswith("$") else "#e0e0e0", transform=ax.transAxes)
fig.text(0.01, 0.01, "Legend: blue = the command typed, grey = gotg's output. Scratch library and config; nix is a stub that refuses, so the pin is put back.", fontsize=8, color="#555")
fig.tight_layout(rect=(0, 0.04, 1, 1)); fig.savefig("library-branch.png")
