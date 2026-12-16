"""Render the before/after transcripts (capture.py) and the pod diagram (stream.yaml + gotg-stream-host ports)."""
import html, subprocess, sys, yaml

FONT = "DejaVu Sans Mono"


def esc(s):
    return html.escape(s)


def terminal(panels, out, width=1180):
    lh, pad, y = 19, 18, 20
    parts = []
    for title, legend, lines, colour in panels:
        h = pad * 2 + lh * (len(lines) + 2)
        parts.append(f'<text x="20" y="{y + 22}" font-family="DejaVu Sans" font-size="20" font-weight="bold" fill="{colour}">{esc(title)}</text>')
        parts.append(f'<text x="20" y="{y + 44}" font-family="DejaVu Sans" font-size="13" fill="#555">{esc(legend)}</text>')
        y += 56
        parts.append(f'<rect x="20" y="{y}" width="{width - 40}" height="{h}" rx="8" fill="#1e1e1e" stroke="{colour}" stroke-width="3"/>')
        ty = y + pad + lh
        for line in lines:
            fill = "#8ab4f8" if line.startswith(("$", ">>>")) else ("#f28b82" if line.startswith(("4", "5", "ValueError")) else "#e8eaed")
            parts.append(f'<text x="36" y="{ty}" font-family="{FONT}" font-size="13" fill="{fill}" xml:space="preserve">{esc(line)}</text>')
            ty += lh
        y += h + 24
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{y}"><rect width="100%" height="100%" fill="#fff"/>{"".join(parts)}</svg>'
    open(out + ".svg", "w").write(svg)
    subprocess.run(["rsvg-convert", out + ".svg", "-o", out + ".png"], check=True)


def pod(manifest, ports_out, out):
    docs = [d for d in yaml.safe_load_all(open(manifest)) if d]
    dep = next(d for d in docs if d["kind"] == "Deployment")
    pvc = next(d for d in docs if d["kind"] == "PersistentVolumeClaim")
    spec = dep["spec"]["template"]["spec"]
    ports = dict(l.split("=", 1) for l in open(ports_out).read().split())
    boxes = [("init", c) for c in spec.get("initContainers", [])] + [("", c) for c in spec["containers"]]
    W, bw, bh, gap = 1240, 286, 250, 14
    parts = [f'<text x="20" y="34" font-family="DejaVu Sans" font-size="20" font-weight="bold" fill="#1a73e8">After: {esc(dep["metadata"]["name"])} (config/GOTG/stream.yaml), replicas {dep["spec"]["replicas"]}</text>',
             f'<text x="20" y="56" font-family="DejaVu Sans" font-size="13" fill="#555">Before: no streaming host in the cluster. Pinned to {esc(spec["nodeSelector"]["kubernetes.io/hostname"])}, hostNetwork={spec["hostNetwork"]}; each box is a container, its mounts and its resources from the manifest.</text>']
    x0, y0 = 20, 80
    parts.append(f'<rect x="10" y="{y0 - 10}" width="{W - 20}" height="{bh + 20}" rx="10" fill="#f1f3f4" stroke="#999" stroke-dasharray="6 4"/>')
    for i, (kind, c) in enumerate(boxes):
        x = x0 + i * (bw + gap)
        priv = c.get("securityContext", {}).get("privileged")
        col = "#e37400" if priv else "#188038"
        parts.append(f'<rect x="{x}" y="{y0}" width="{bw}" height="{bh}" rx="8" fill="#fff" stroke="{col}" stroke-width="2.5"/>')
        name = c["name"] + (" (init)" if kind else "") + (" · privileged" if priv else "")
        parts.append(f'<text x="{x + 10}" y="{y0 + 22}" font-family="DejaVu Sans" font-size="15" font-weight="bold" fill="{col}">{esc(name)}</text>')
        img = c["image"].split("@")[0].split("/")[-1] + "@" + c["image"].split("@sha256:")[1][:8]
        cmd = " ".join(c.get("command", [])[-1:] + c.get("args", []))
        lines = [img, "cmd: " + cmd] + ["▸ " + m["mountPath"] + (f'  ({m.get("subPath")})' if m.get("subPath") else "") for m in c.get("volumeMounts", [])]
        r = c.get("resources", {}).get("requests", {})
        lines.append("req " + ", ".join(f"{k.split('/')[-1]} {v}" for k, v in r.items()))
        for j, l in enumerate(lines):
            parts.append(f'<text x="{x + 10}" y="{y0 + 44 + j * 17}" font-family="{FONT}" font-size="11" fill="#202124">{esc(l[:38])}</text>')
    y = y0 + bh + 50
    parts.append(f'<text x="20" y="{y}" font-family="DejaVu Sans" font-size="15" font-weight="bold" fill="#202124">PVC {esc(pvc["metadata"]["name"])}: {esc(pvc["spec"]["resources"]["requests"]["storage"])} {esc(pvc["spec"]["storageClassName"])}, shared by every user\'s pod  ·  ports of slot {esc(next(e["value"] for e in spec["containers"][0]["env"] if e["name"] == "GOTG_STREAM_SLOT"))} (gotg-stream-host ports):</text>')
    for j, (k, v) in enumerate(ports.items()):
        parts.append(f'<text x="{30 + (j % 3) * 380}" y="{y + 26 + (j // 3) * 20}" font-family="{FONT}" font-size="12" fill="#202124">{esc(k)}={esc(v)}</text>')
    H = y + 26 + 3 * 20 + 10
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#fff"/>{"".join(parts)}</svg>'
    open(out + ".svg", "w").write(svg)
    subprocess.run(["rsvg-convert", out + ".svg", "-o", out + ".png"], check=True)


if sys.argv[1] == "grant":
    terminal([
        ("Before: any person's token streams", "master @4de7519: alice has a token and nobody's say-so, and registers a host and mints a session token.", open("g-before.txt").read().rstrip().splitlines(), "#d93025"),
        ("After: only a user holding the stream grant", "feat/stream-grant: the owner grants dscrawford; alice gets 403 naming the command, and whoami says stream: false.", open("g-after.txt").read().rstrip().splitlines(), "#188038"),
    ], "grant")
elif sys.argv[1] == "sessions":
    terminal([
        ("Before: master has no /stream/sessions", "The same requests against the service built from master (with its hosts store); the plan's tokens.issue name is 34 characters for a 20-char sign-in slug.", open("before.txt").read().rstrip().splitlines(), "#d93025"),
        ("After: /stream/sessions mints, lists and fits the name", "feat/stream-cluster: each host token mints for its own user; the user part is cut so the name fits 32 characters.", open("after.txt").read().rstrip().splitlines(), "#188038"),
    ], "sessions")
else:
    pod(sys.argv[2], sys.argv[3], "pod")
