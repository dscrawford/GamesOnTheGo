"""Before/after terminal capture of a docked `gotg stream play` for PR 161."""
import html, subprocess, sys, textwrap
before = subprocess.run(["./capture.sh", sys.argv[1]], capture_output=True, text=True).stdout.splitlines()
after = subprocess.run(["./capture.sh", sys.argv[2]], capture_output=True, text=True).stdout.splitlines()
W, CH, LH, COLS = 1500, 8.4, 20, 168
def block(title, lines, others, y, mark):
    out = [f'<text x="20" y="{y}" font-size="20" font-weight="bold" fill="#fff">{html.escape(title)}</text>']
    y += 14
    rows = []
    for ln in lines:
        new = mark and ln not in others and not ln.startswith("$")
        for i, part in enumerate(textwrap.wrap(ln, COLS) or [""]):
            rows.append((("    " if i else "") + part, ln.startswith("$"), new))
    out.append(f'<rect x="12" y="{y}" width="{W-24}" height="{len(rows)*LH+16}" rx="6" fill="#1e1e1e" stroke="#444"/>')
    y += 26
    for text, prompt, new in rows:
        col = "#8ab4f8" if prompt else ("#7ee787" if new else "#d0d0d0")
        out.append(f'<text x="24" y="{y}" font-size="14" fill="{col}" xml:space="preserve">{html.escape(text)}</text>')
        y += LH
    return out, y + 30
parts, y = block("Before (master): docked, over a relayed tailnet path", before, after, 40, False)
p2, y = block("After (PR 161): V-Sync off, the DERP relay called out, latency split by stage", after, before, y, True)
legend = ("Legend: green = new in the PR. Output of the real client functions (stream_tailnet_route, stream_play_moonlight); "
          "Moonlight and tailscale are stubs printing each patch's own log format, numbers are sample input.")
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y+30}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#111"/>'] + parts + p2 + [
       f'<text x="20" y="{y}" font-size="13" fill="#aaa">{html.escape(legend)}</text>', '</svg>']
open("stream-latency.svg", "w").write("\n".join(svg))
