"""Before/after of the pod's "GOTG" app, read from host.sh and default.nix at two revisions."""
import html, re, subprocess, sys

repo, before, after, out = sys.argv[1:5]

def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout

def func(src, name):
    m = re.search(rf"^{name}\(\) \{{\n.*?^\}}\n", src, re.S | re.M)
    return m.group(0).rstrip("\n").split("\n") if m else []

def inputs(nix):
    block = re.search(r"runtimeInputs = \[\n(.*?)\n  \];", nix, re.S).group(1)
    return [l.strip() for l in block.split("\n") if l.strip()]

RETIRED = ["cage", "wlr-randr", "xprop", "GOTG_OVERLAY_DISPLAY", "SESSION_MESA", "LIBGL_ALWAYS_SOFTWARE", "WLR_RENDERER"]

def column(rev):
    host, nix = show(rev, "src/stream-host/host.sh"), show(rev, "src/stream-host/default.nix")
    code = func(host, "session")
    if "picker-play" in "\n".join(code):
        code += [""] + func(host, "picker_play")
    found = [w for w in RETIRED if w in host + nix]
    chain = ["Wolf's compositor (xdg_shell only)"]
    if "cage" in "\n".join(code):
        chain += ["cage -d, pixman (Xwayland: no GL)", "gotg-stream-session", "gotg-ui on Wayland, mesa in software"]
    else:
        chain += ["gotg-stream-session", "gamescope on the GPU (game-run)", "gotg-ui on gamescope's Xwayland"]
    return code, found, inputs(nix), chain

W, LH, FS = 900, 15, 11.5
revs = [subprocess.run(["git", "-C", repo, "rev-parse", "--short", r], capture_output=True, text=True, check=True).stdout.strip() for r in (before, after)]
cols = [("Before (master)", column(before), "#b3261e"), ("After (PR)", column(after), "#1b7f3a")]
height = 0
parts = []
for i, (title, (code, found, inp, chain), colour) in enumerate(cols):
    x = 20 + i * (W + 30)
    y = 50
    parts.append(f'<text x="{x}" y="{y}" font-size="22" font-weight="bold" fill="{colour}">{title}: what "GOTG" runs</text>')
    y += 20
    n = len(chain)
    total = n * 34 + n * 8
    for d, label in enumerate(chain):
        bx, bw, by = x + d * 22, W - d * 44, y + d * 34
        parts.append(f'<rect x="{bx}" y="{by}" width="{bw}" height="{total - d * 42}" rx="6" fill="none" stroke="{colour}" stroke-width="1.5"/>')
        parts.append(f'<text x="{bx + 10}" y="{by + 21}" font-size="14">{html.escape(label)}</text>')
    y += total + 30
    parts.append(f'<text x="{x}" y="{y}" font-size="14" font-weight="bold">Retired names still in host.sh/default.nix: {len(found)}</text>')
    y += 18
    parts.append(f'<text x="{x}" y="{y}" font-size="13" fill="{colour}">{html.escape(", ".join(found) or "none")}</text>')
    y += 24
    parts.append(f'<text x="{x}" y="{y}" font-size="14" font-weight="bold">runtimeInputs ({len(inp)}): </text>')
    y += 18
    words, line = inp, ""
    for w in words + [None]:
        if w is None or len(line) + len(w) > 120:
            parts.append(f'<text x="{x}" y="{y}" font-size="12">{html.escape(line)}</text>')
            y += 16
            line = ""
        if w is not None:
            line += w + " "
    y += 10
    parts.append(f'<text x="{x}" y="{y}" font-size="14" font-weight="bold">host.sh session() at {revs[i]} ({len(code)} lines)</text>')
    y += 8
    for line in code:
        y += LH
        hit = any(w in line for w in RETIRED)
        fill = colour if hit else "#222"
        parts.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans Mono" font-size="{FS}" fill="{fill}" xml:space="preserve">{html.escape(line[:118])}</text>')
    height = max(height, y + 20)
legend = 'Legend: boxes nest as the processes do; coloured code lines name cage, wlr-randr, xprop, GOTG_OVERLAY_DISPLAY or the software mesa. Read from the files at each commit.'
parts.append(f'<text x="20" y="{height + 10}" font-size="13" fill="#555">{html.escape(legend)}</text>')
total_w = 2 * W + 70
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{total_w}" height="{height + 30}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>' + "".join(parts) + "</svg>"
open(out, "w").write(svg)
