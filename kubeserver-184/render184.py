"""KubeServer#184: atticd's answer to the readiness probe, before and after."""
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
rows = [("Before: httpGet / , Host = pod IP:8080", "400 Bad Host", "probe fails, 0/1", "#c5221f"),
        ("After: httpGet / , Host: nix-cache.dcraw.net", "200 OK", "probe passes", "#188038")]
fig, ax = plt.subplots(figsize=(9.5, 2.4), dpi=150); ax.axis("off")
ax.set_title("attic readiness probe vs. allowed-hosts = [\"nix-cache.dcraw.net\"]", loc="left", fontsize=11, color="#202124")
for i, (probe, code, result, c) in enumerate(rows):
    y = 0.68 - i * 0.42
    ax.text(0.0, y, probe, fontsize=10, va="center", color="#202124")
    ax.text(0.58, y, code, fontsize=10, va="center", color=c, weight="bold")
    ax.text(0.80, y, result, fontsize=10, va="center", color=c)
ax.text(0.0, -0.12, "Codes measured with curl against the same attic-server build and allowed-hosts (config/nix-cache/config.yaml).", fontsize=8, color="#5f6368")
fig.savefig("attic-probe.png", bbox_inches="tight")
