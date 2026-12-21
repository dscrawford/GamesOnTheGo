"""Before/after of PR #181: what the overlay says when its menu has no save-state row."""
import re, subprocess, sys
from html import escape
repo = sys.argv[1]
def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout
main = "rust/crates/gotg-killswitch/src/main.rs"
after = show("1de2a86", main)
before = show("1de2a86^", main)
fn = after[after.index("fn no_states_row"):]
fn = fn[:fn.index("\n}\n")]
reasons = re.findall(r'Some\("([^"]+)"\)', fn)
prefix = re.search(r'eprintln!\("(gotg-killswitch: the menu has no save states: )\{why\}"\)', after).group(1)
assert "no_states_row" not in before
W, LH, PAD = 1180, 24, 18
def panel(y, title, legend, lines, colour):
    h = PAD * 2 + 34 + LH * len(lines) + 26
    s = [f'<rect x="20" y="{y}" width="{W-40}" height="{h}" rx="8" fill="#1e1e2e"/>',
         f'<text x="{20+PAD}" y="{y+PAD+18}" font-size="20" font-weight="bold" fill="{colour}">{escape(title)}</text>']
    for i, (text, c) in enumerate(lines):
        s.append(f'<text x="{20+PAD}" y="{y+PAD+52+i*LH}" font-size="16" fill="{c}" xml:space="preserve">{escape(text)}</text>')
    s.append(f'<text x="{20+PAD}" y="{y+h-14}" font-size="14" fill="#9399b2">{escape(legend)}</text>')
    return s, h
grey, green = "#a6adc8", "#a6e3a1"
start = ["$ gotg play n64/usa.mario_party_3   # overlay log, menu opened", "gotg-killswitch: watching 13609; both shoulders and Start, held 3000ms"]
b, bh = panel(20, "Before: a missing Save states row leaves no trace",
              "The row was just absent; which of the guards hid it was not logged.",
              [(l, grey) for l in start] + [("gotg-killswitch: menu down for player 1: both shoulders and Select held", grey), ("   (nothing about save states)", "#f38ba8")], "#f38ba8")
lines = [(l, grey) for l in start] + [(f"{prefix}{r}", green) for r in reasons]
a, ah = panel(40 + bh, f"After: one line names the guard ({len(reasons)} possible causes, one is logged)",
              "Green lines: each cause no_states_row() can log, read from main.rs on master; a launch logs the one that applies.", lines, green)
H = 60 + bh + ah
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono"><rect width="100%" height="100%" fill="#11111b"/>' + "".join(b + a) + "</svg>"
open("pr181.svg", "w").write(svg)
