"""danstick#65 before/after, stacked: rules from flood.rs and clone.rs, timings from CI's uinput log."""
import re, subprocess, sys
from html import escape

repo, log, out = sys.argv[1:4]
BEFORE, AFTER = "b46d338", "d4d42f0"
show = lambda rev, p: subprocess.run(["git", "-C", repo, "show", f"{rev}:{p}"], capture_output=True, text=True, check=True).stdout

flood = show(AFTER, "rust/crates/danstick-core/src/flood.rs")
enum = flood[flood.index("pub enum Class"):]; enum = enum[:enum.index("}")]
classes = [n for _, n in re.findall(r"/// (.+)\n\s+(\w+),", enum)]
assert classes == ["Press", "Position", "Motion", "Output"], classes
c = {k: int(v.replace("_", "")) for k, v in re.findall(r"pub const (\w+): u64 = ([\d_]+);", flood)}
assert "self.source.upload_ff_effect(data)" in show(BEFORE, "rust/crates/danstick-input/src/clone.rs")

before = [("Buttons", "passed on in order"),
          ("Sticks", "every tiny move passed on, up to 1000 a second"),
          ("Gyro", "only the newest reading kept, the rest lost"),
          ("Rumble", "sent in the same queue as buttons: a press waits for the controller")]
after = [("Buttons", "passed on at once, in order, never merged"),
         ("Sticks", f"newest position, at most every {c['POSITION_GAP_MS']} ms"),
         ("Gyro", f"readings added up, one every {c['MOTION_GAP_US']//1000} ms: no turn lost"),
         ("Rumble", f"sent on its own, newest level wins, every {c['OUTPUT_GAP_MS']} ms at most")]

t = open(log).read()
def p95(kind):
    m = re.search(rf"RUMBLE STORM {kind} quiet p50=[\d.]+ p95=([\d.]+) \| storm p50=[\d.]+ p95=([\d.]+)", t)
    return float(m[1]), float(m[2])
bars = [("Xbox-style pad, game rumbling", *p95("evdev")), ("Puck, game rumbling", *p95("hidraw"))]
for n in range(1, 5):
    q = re.search(rf"STORM quiet player {n} .*?p95=([\d.]+)", t)
    f = re.search(rf"STORM combined player {n} .*?p95=([\d.]+).*?lost=(\d+)", t)
    assert f[2] == "0"
    bars.append((f"Player {n} of 4, sticks + rumble", float(q[1]), float(f[1])))
gyro = re.search(r"GYRO FLOOD (\d+) samples .*?\| (\d+) sent .*?\| (\d+) summed \| pad turned (\[.*?\]) deg, client (\[.*?\])", t)
assert gyro[4] == gyro[5]
stall = re.search(r"CONSUMER STALL (\d+) edges \| (\d+) position frames waiting \(cap (\d+)\)", t)
stick = re.search(r"STICK FLOOD (\d+) edges \| (\d+) position frames in ([\d.]+)s \(cap (\d+)\)", t)

W = 1000; s = []; y = 0
def text(x, yy, v, size=22, bold=False, fill="#222"):
    s.append(f'<text x="{x}" y="{yy}" font-size="{size}"{" font-weight=\"bold\"" if bold else ""} fill="{fill}">{escape(v)}</text>')
y = 56; text(30, y, "Buttons stay instant while the controller is flooded", 34, True, "#111")
def panel(title, rows, colour):
    global y
    y += 26; top = y
    h = 64 + 44 * len(rows)
    s.append(f'<rect x="20" y="{top}" width="{W-40}" height="{h}" rx="12" fill="{colour}" fill-opacity="0.08" stroke="{colour}" stroke-width="2"/>')
    text(40, top + 42, title, 28, True, colour)
    for i, (k, v) in enumerate(rows):
        text(40, top + 92 + 44 * i, k, 24, True); text(180, top + 92 + 44 * i, v, 23)
    y = top + h
panel(f"Before ({BEFORE})", before, "#b23b3b")
panel(f"After ({AFTER})", after, "#1f6f43")
y += 62; text(30, y, "A button press, slowest 5 in 100 (milliseconds)", 28, True, "#111")
y += 32; s.append(f'<rect x="30" y="{y-18}" width="22" height="22" fill="#9aa0a6"/>'); text(60, y, "quiet", 22)
s.append(f'<rect x="160" y="{y-18}" width="22" height="22" fill="#1f6f43"/>'); text(190, y, "flooded", 22)
text(330, y, "One game frame is 16.7 ms.", 22, fill="#555")
scale = 520 / max(max(q, f) for _, q, f in bars)
for label, q, f in bars:
    y += 30; text(30, y + 24, label, 22)
    for i, (v, col) in enumerate([(q, "#9aa0a6"), (f, "#1f6f43")]):
        s.append(f'<rect x="390" y="{y + 26*i}" width="{max(v*scale, 3):.1f}" height="22" fill="{col}"/>')
        text(398 + v * scale, y + 19 + 26 * i, f"{v:.3f}", 20, fill="#333")
    y += 42
y += 50; text(30, y, f"Stick flood: all {stick[1]} presses arrived, in order.", 23)
y += 34; text(30, y, f"{stick[2]} stick updates in {float(stick[3]):.1f} s instead of thousands.", 23)
y += 34; text(30, y, f"Gyro flood: {gyro[2]} of {gyro[1]} readings sent, the turn arrives exactly.", 23)
y += 34; text(30, y, f"Game frozen 200 ms: all {stall[1]} presses still waiting for it.", 23)
y += 34; text(30, y, "Measured by danstick's CI on real virtual devices.", 20, fill="#555")
H = y + 30
open(out, "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans"><rect width="{W}" height="{H}" fill="#fff"/>' + "\n".join(s) + "</svg>")
