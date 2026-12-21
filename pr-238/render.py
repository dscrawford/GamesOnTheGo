"""Before/after: what a PR builds, and where full CI runs. Counts from ci-plan.sh (no base); minutes from CI jobs."""
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch
fig, axes = plt.subplots(1, 2, figsize=(14, 5.2), dpi=120)
def box(ax, x, y, w, h, text, c):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.01", fc=c, ec="#333", transform=ax.transAxes))
    ax.text(x + w / 2, y + h / 2, text, ha="center", va="center", fontsize=9, transform=ax.transAxes)
def arrow(ax, a, b, t=""):
    ax.annotate("", xy=b, xytext=a, xycoords="axes fraction", arrowprops=dict(arrowstyle="->", color="#333"))
    if t: ax.text((a[0] + b[0]) / 2 - 0.02, (a[1] + b[1]) / 2 + 0.03, t, fontsize=8, transform=ax.transAxes)
ax = axes[0]; ax.axis("off"); ax.set_title("Before: every PR into master", loc="left", fontsize=11)
box(ax, 0.05, 0.62, 0.35, 0.2, "feature PR", "#eeeeee")
box(ax, 0.55, 0.62, 0.4, 0.2, "master", "#f4cccc")
arrow(ax, (0.40, 0.72), (0.55, 0.72))
ax.text(0.05, 0.45, "each PR: 35 checks + changed environments\n+ inheritsPlatform: up to ~60 min cold\n(#230 stopgap: PRs skip the two slow jobs,\n so they ran only after merging)", fontsize=9, transform=ax.transAxes, va="top")
ax = axes[1]; ax.axis("off"); ax.set_title("After (#238): fast into development, full into master", loc="left", fontsize=11)
box(ax, 0.02, 0.72, 0.25, 0.16, "feature PR", "#eeeeee")
box(ax, 0.38, 0.72, 0.28, 0.16, "development", "#d9ead3")
box(ax, 0.38, 0.22, 0.28, 0.16, "promotion PR\n(promote.yml, nightly)", "#fff2cc")
box(ax, 0.76, 0.22, 0.22, 0.16, "master", "#c9daf8")
arrow(ax, (0.27, 0.80), (0.38, 0.80), "fast")
arrow(ax, (0.52, 0.72), (0.52, 0.38), "  nightly, when green")
arrow(ax, (0.66, 0.30), (0.76, 0.30), "full")
ax.text(0.02, 0.62, "fast tier, `ci ok`: 35 checks, 0 environments\n(no inheritsPlatform); ~13 min cold, client-tests", fontsize=8.5, transform=ax.transAxes, va="top")
ax.text(0.02, 0.15, "full tier, `ci ok (full)`: 36 checks, 80 environments in 23 runners\n(6 at a time); failure lists the commits since master", fontsize=8.5, transform=ax.transAxes, va="top")
fig.text(0.01, 0.01, "Legend: counts are ci-plan.sh with TIER=fast / TIER=full and no base on this branch; minutes are CI job medians (docs/ci-flow.md).", fontsize=8, color="#555")
fig.tight_layout(rect=(0, 0.04, 1, 1)); fig.savefig("ci-flow.png")
