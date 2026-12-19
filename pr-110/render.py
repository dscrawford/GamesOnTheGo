"""Before/after for #110: the session code that leaked, read at two commits, over the owner's node3 capture."""
import html, re, subprocess, sys

repo, before, after, out = sys.argv[1:5]

def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout

def func(src, name, head=None):
    m = re.search(rf"^{name}\(\) \{{\n.*?^\}}\n", src, re.S | re.M)
    lines = m.group(0).rstrip("\n").split("\n") if m else [f"# no {name}()"]
    return lines[:head] if head else lines

def rev(r):
    return subprocess.run(["git", "-C", repo, "rev-parse", "--short", r], capture_output=True, text=True, check=True).stdout.strip()

def code(r):
    host, sess = show(r, "src/stream-host/host.sh"), show(r, "src/stream/gotg-stream-session.sh")
    out = ["# gotg-stream-session.sh"] + func(sess, "sweep_dead") + ["", "# host.sh (first lines)"]
    out += func(host, "game_run", 7) + ["  ..."] + [""] + func(host, "revoke_after")
    reap = func(host, "session_reap")
    out += [""] + (reap if not reap[0].startswith("# no") else ["# no session_reap(): nothing ends what outlives the group"])
    return out

MARK = ["DBUS_SESSION_BUS_ADDRESS", "session_reap", "umount", "leaving it", "-TERM", "-KILL", "rm -rf"]
# The owner's capture on node3 (6ef6637, 2 runs of 5 picker sessions): typed from the report, as it is no file.
CAPTURE = [("1", "plays", "#1b7f3a"), ("2", "no app started", "#b3261e"), ("3", "exit 1 on doc mount", "#b3261e"),
           ("4", "plays", "#1b7f3a"), ("5", "no app started", "#b3261e")]
W, LH, FS = 900, 15, 11.5
parts, height = [], 0
for i, (title, r, colour) in enumerate([("Before (master)", before, "#b3261e"), ("After (#110)", after, "#1b7f3a")]):
    x, y = 20 + i * (W + 30), 46
    parts.append(f'<text x="{x}" y="{y}" font-size="22" font-weight="bold" fill="{colour}">{title} at {rev(r)}</text>')
    y += 22
    if i == 0:
        parts.append(f'<text x="{x}" y="{y}" font-size="13">node3 capture, 5 "GOTG" picker sessions in a row (owner, 6ef6637):</text>')
        y += 10
        for k, (n, what, c) in enumerate(CAPTURE):
            bx = x + k * 178
            parts.append(f'<rect x="{bx}" y="{y}" width="170" height="44" rx="6" fill="{c}" fill-opacity="0.12" stroke="{c}"/>')
            parts.append(f'<text x="{bx + 8}" y="{y + 18}" font-size="13" font-weight="bold">session {n}</text>')
            parts.append(f'<text x="{bx + 8}" y="{y + 36}" font-size="12">{what}</text>')
        y += 60
        parts.append(f'<text x="{x}" y="{y}" font-size="12">Session 1 leaves dbus-daemon + portals holding Wolf\'s pipe (2: no app) and a FUSE mount (3: rm fails).</text>')
    else:
        parts.append(f'<text x="{x}" y="{y}" font-size="13">Expected: no session bus autolaunched; the watcher ends any leftovers</text>')
        y += 18
        parts.append(f'<text x="{x}" y="{y}" font-size="13">and unmounts their mounts; the sweep logs and carries on. node3 retest pending.</text>')
        y += 52
    y += 26
    lines = code(r)
    parts.append(f'<text x="{x}" y="{y}" font-size="14" font-weight="bold">The code involved ({len(lines)} lines shown)</text>')
    y += 6
    for line in lines:
        y += LH
        hit = any(m in line for m in MARK) or line.startswith("# no session_reap")
        parts.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans Mono" font-size="{FS}" fill="{colour if hit else "#222"}" xml:space="preserve">{html.escape(line[:118])}</text>')
    height = max(height, y + 20)
legend = "Legend: code read from each commit; coloured lines are the ones this fix is about. Session boxes are the owner's node3 capture, not a file."
parts.append(f'<text x="20" y="{height + 10}" font-size="13" fill="#555">{html.escape(legend)}</text>')
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{2 * W + 70}" height="{height + 30}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>' + "".join(parts) + "</svg>"
open(out, "w").write(svg)
