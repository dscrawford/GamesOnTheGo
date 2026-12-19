"""Before/after for #111: the bridge's launch read at two commits, over the owner's node3 capture."""
import html, re, subprocess, sys

repo, before, after, out = sys.argv[1:5]

def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout

def rev(r):
    return subprocess.run(["git", "-C", repo, "rev-parse", "--short", r], capture_output=True, text=True, check=True).stdout.strip()

def launch(r):
    src = show(r, "src/bridge/gotg_stream_bridge.py")
    m = re.search(r"^    def _offer\(.*?(?=^    def )", src, re.S | re.M)
    lines = m.group(0).rstrip().split("\n")
    i = next(k for k, l in enumerate(lines) if "if self.wolf:" in l)
    return lines[i - 1:i + 6]

# The owner's node3 capture (12 picker sessions, 12 s apart), typed from the report: it is no file.
CAPTURE = ["plays", "no picture", "plays", "no picture", "plays", "no picture"]
W, LH, FS = 900, 16, 12.5
parts = []
for i, (title, r, colour) in enumerate([("Before (master)", before, "#b3261e"), ("After (#111)", after, "#1b7f3a")]):
    x, y = 20 + i * (W + 30), 46
    parts.append(f'<text x="{x}" y="{y}" font-size="22" font-weight="bold" fill="{colour}">{title} at {rev(r)}</text>')
    y += 24
    if i == 0:
        parts.append(f'<text x="{x}" y="{y}" font-size="13">node3 capture: picker sessions 1-6, each 12 s after the last (owner)</text>')
        y += 10
        for k, what in enumerate(CAPTURE):
            c = "#1b7f3a" if what == "plays" else "#b3261e"
            bx = x + k * 148
            parts.append(f'<rect x="{bx}" y="{y}" width="140" height="44" rx="6" fill="{c}" fill-opacity="0.12" stroke="{c}"/>')
            parts.append(f'<text x="{bx + 8}" y="{y + 18}" font-size="13" font-weight="bold">session {k + 1}</text>')
            parts.append(f'<text x="{bx + 8}" y="{y + 36}" font-size="12">{what}{" (resumed)" if what != "plays" else ""}</text>')
        y += 62
        parts.append(f'<text x="{x}" y="{y}" font-size="12">A picker launch kept the last picker session to resume; Wolf resumed it with no app.</text>')
    else:
        parts.append(f'<text x="{x}" y="{y}" font-size="13">Expected: each picker launch ends the paused session first and starts</text>')
        y += 18
        parts.append(f'<text x="{x}" y="{y}" font-size="13">a fresh one, as a game launch already did. node3 retest pending.</text>')
        y += 54
    y += 30
    parts.append(f'<text x="{x}" y="{y}" font-size="14" font-weight="bold">gotg_stream_bridge.py, _offer(): what a launch ends first</text>')
    y += 6
    for line in launch(r):
        y += LH
        hit = "end_sessions" in line or "game" in line
        parts.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans Mono" font-size="{FS}" fill="{colour if hit else "#222"}" xml:space="preserve">{html.escape(line[:110])}</text>')
height = y + 40
legend = "Legend: code read from each commit; coloured lines decide which sessions end. Session boxes are the owner's node3 capture, not a file."
parts.append(f'<text x="20" y="{height}" font-size="13" fill="#555">{html.escape(legend)}</text>')
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{2 * W + 70}" height="{height + 20}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>' + "".join(parts) + "</svg>"
open(out, "w").write(svg)
