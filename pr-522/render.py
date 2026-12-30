"""Before/after of qa_video_stats on the Wind Waker HD pc-2p capture (PR #522)."""
import json, html, subprocess, sys
d = sys.argv[1] if len(sys.argv) > 1 else "."
before = json.load(open(f"{d}/before.txt")); after = json.load(open(f"{d}/after.txt"))
frames = open(f"{d}/frames.txt").read().split()
def verdict(v): return "FAIL" if v["black_in_window"] / 120 > 0.25 else "pass"
cols = [("Before: development", before, "#c0392b"), ("After: PR #522", after, "#1e8449")]
W, H = 1000, 330
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="{W}" height="{H}" fill="#1e1e1e"/>',
       f'<text x="20" y="34" fill="#fff" font-size="20" font-family="DejaVu Sans">qa_video_stats on the pc-2p capture: all black, window 360–480 s</text>',
       f'<text x="20" y="60" fill="#aaa" font-size="14">video.mkv frames (wf-recorder, on change only): {len(frames)} at {", ".join(f"{float(f):.1f}" for f in frames)} s</text>']
for i, (title, v, col) in enumerate(cols):
    x = 20 + i * 490
    out.append(f'<rect x="{x}" y="80" width="470" height="230" rx="8" fill="#2b2b2b" stroke="{col}" stroke-width="3"/>')
    out.append(f'<text x="{x+16}" y="112" fill="{col}" font-size="18" font-family="DejaVu Sans" font-weight="bold">{html.escape(title)}</text>')
    for j, k in enumerate(["black_in_window", "freeze_in_window"]):
        out.append(f'<text x="{x+16}" y="{150+j*34}" fill="#ddd" font-size="17">{k}: {v[k]:.1f} s</text>')
    out.append(f'<text x="{x+16}" y="{240}" fill="#ddd" font-size="17">video: <tspan fill="{"#e74c3c" if verdict(v)=="FAIL" else "#2ecc71"}">{verdict(v)}</tspan></text>')
    out.append(f'<text x="{x+16}" y="{280}" fill="#999" font-size="13" font-family="DejaVu Sans">{"No frame in the window: nothing to measure." if i==0 else "Resampled to 10 fps: the black screen is counted."}</text>')
out.append('</svg>')
open(f"{d}/qa-window.svg", "w").write("\n".join(out))
subprocess.run(["rsvg-convert", f"{d}/qa-window.svg", "-o", f"{d}/qa-window.png"], check=True)
