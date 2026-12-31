"""danstick#65 before/after: policy from flood.rs, latencies from CI's uinput log."""
import re, subprocess, sys
from html import escape

repo, log, out = sys.argv[1], sys.argv[2], sys.argv[3]
BEFORE, AFTER = "b46d338", "d4d42f0"

def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout

flood = show(AFTER, "rust/crates/danstick-core/src/flood.rs")
enum = flood[flood.index("pub enum Class"):]
enum = enum[:enum.index("}")]
classes = re.findall(r"/// (.+)\n\s+(\w+),", enum)
consts = dict(re.findall(r"pub const (\w+): u64 = ([\d_]+);", flood))
gap = {"Position": f"at most every {consts['POSITION_GAP_MS']} ms",
       "Motion": f"one DSU sample per {int(consts['MOTION_GAP_US'].replace('_',''))//1000} ms",
       "Output": f"one batch per {consts['OUTPUT_GAP_MS']} ms", "Press": "leaves at once"}

clone_main = show(BEFORE, "rust/crates/danstick-input/src/clone.rs").splitlines()
up_line = next(i + 1 for i, l in enumerate(clone_main) if "self.source.upload_ff_effect(data)" in l)
before = [("Press", "in order, in the frame it came in"),
          ("Position", "every event reaches the clone, 1 kHz in, 1 kHz out"),
          ("Motion", "newest sample of a batch overwrites the rest"),
          ("Output", f"evdev upload on the read loop (clone.rs:{up_line}): a press waits on the pad's driver")]

text = open(log).read()
bars = []
m = re.search(r"RUMBLE STORM evdev quiet p50=[\d.]+ p95=([\d.]+) \| storm p50=[\d.]+ p95=([\d.]+)", text)
bars.append(("evdev pad, rumble at 1 kHz, 8 ms driver", float(m[1]), float(m[2])))
m = re.search(r"RUMBLE STORM hidraw quiet p50=[\d.]+ p95=([\d.]+) \| storm p50=[\d.]+ p95=([\d.]+)", text)
bars.append(("Puck (hidraw), rumble storm", float(m[1]), float(m[2])))
for player in range(1, 5):
    q = re.search(rf"STORM quiet player {player} .*?p95=([\d.]+)", text)
    c = re.search(rf"STORM combined player {player} .*?p95=([\d.]+).*?lost=(\d+)", text)
    bars.append((f"4 seats, sticks + rumble: player {player} (lost {c[2]})", float(q[1]), float(c[1])))
stick = re.search(r"STICK FLOOD (\d+) edges \| (\d+) position frames in ([\d.]+)s \(cap (\d+)\) \| .*?positions_replaced: (\d+)", text)
stall = re.search(r"CONSUMER STALL (\d+) edges \| (\d+) position frames waiting \(cap (\d+)\)", text)

W, H = 1400, 930
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">',
     f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
     '<text x="40" y="48" font-size="28" font-weight="bold" fill="#111">danstick#65: each stream keeps working while another floods</text>',
     '<text x="40" y="78" font-size="16" fill="#555">Per-class flood policy as it reads in each branch&#8217;s files; latencies are the uinput CI job&#8217;s own output.</text>']

def panel(x, title, rows, colour, sub):
    s.append(f'<rect x="{x}" y="100" width="640" height="360" rx="10" fill="{colour}" fill-opacity="0.08" stroke="{colour}"/>')
    s.append(f'<text x="{x+20}" y="134" font-size="21" font-weight="bold" fill="{colour}">{escape(title)}</text>')
    s.append(f'<text x="{x+20}" y="158" font-size="14" fill="#555">{escape(sub)}</text>')
    y = 196
    for name, desc in rows:
        s.append(f'<text x="{x+20}" y="{y}" font-size="17" font-weight="bold" fill="#222">{name}</text>')
        words, line, lines = desc.split(), "", []
        for w in words:
            if len(line) + len(w) > 52:
                lines.append(line); line = ""
            line += w + " "
        lines.append(line)
        for i, l in enumerate(lines):
            s.append(f'<text x="{x+130}" y="{y + i*20}" font-size="15" fill="#333">{escape(l.strip())}</text>')
        y += 30 + 20 * len(lines)

panel(40, f"Before: main ({BEFORE})", before, "#b23b3b", "one read loop does everything a flood asks")
panel(720, f"After: main {AFTER} (#65)", [(n, f"{d.rstrip('.')}; {gap[n]}.") for d, n in classes], "#1f6f43",
      "danstick-core/src/flood.rs, enum Class and its constants")

# Bars: press p95, quiet vs flooded.
top, left, bw = 520, 470, 820
s.append(f'<text x="40" y="{top-12}" font-size="20" font-weight="bold" fill="#111">After: a press under each flood, p95 ms (grey quiet, green flooded)</text>')
scale = bw / max(max(q, f) for _, q, f in bars) * 0.9
for i, (label, q, f) in enumerate(bars):
    y = top + 18 + i * 52
    s.append(f'<text x="40" y="{y+20}" font-size="15" fill="#222">{escape(label)}</text>')
    s.append(f'<rect x="{left}" y="{y}" width="{q*scale:.1f}" height="18" fill="#9aa0a6"/>')
    s.append(f'<text x="{left+q*scale+6:.1f}" y="{y+14}" font-size="13" fill="#555">{q:.3f}</text>')
    s.append(f'<rect x="{left}" y="{y+20}" width="{f*scale:.1f}" height="18" fill="#1f6f43"/>')
    s.append(f'<text x="{left+f*scale+6:.1f}" y="{y+34}" font-size="13" fill="#1f6f43">{f:.3f}</text>')
y = top + 18 + len(bars) * 52 + 26
s.append(f'<text x="40" y="{y}" font-size="16" fill="#222">Stick flood: {stick[1]} press edges all in order; {stick[2]} position frames in {float(stick[3]):.2f} s (cap {stick[4]}), {stick[5]} positions replaced.</text>')
s.append(f'<text x="40" y="{y+26}" font-size="16" fill="#222">Game stalled 200 ms: all {stall[1]} edges waiting, behind {stall[2]} position frames (cap {stall[3]}) &#8211; no 128-event overflow.</text>')
s.append('</svg>')
open(out, "w").write("\n".join(s))
