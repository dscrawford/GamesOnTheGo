"""Before/after for danstick#19 and GOTG#189, from the real files at each revision."""
import html
import subprocess
import sys

DS, GOTG = "/workspace/danstick", "/workspace/GamesOnTheGo"
OLD_DS, NEW_DS = "5c8d88f", "origin/main"
OLD_G, NEW_G = "origin/master", "origin/chore/danstick-deck-hidraw-off"


def show(repo, rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"],
                          capture_output=True, text=True, check=True).stdout.splitlines()


def block(lines, start, count):
    i = next(n for n, line in enumerate(lines) if line.startswith(start))
    return lines[i:i + count]


def pin(rev):
    line = next(l for l in show(GOTG, rev, "flake.nix") if "github:dscrawford/danstick" in l)
    return line.strip()


deck = "rust/crates/danstick-input/src/deck.rs"
old_code = block(show(DS, OLD_DS, deck), "pub fn slots", 6)
new_lines = show(DS, NEW_DS, deck)
new_code = block(new_lines, "pub fn enabled_by", 3) + [""] + block(new_lines, "pub fn slots", 10)
tests = [l for l in open(sys.argv[1]).read().splitlines() if "deck::tests" in l or "test result" in l][-11:]

before = [("GOTG flake.nix (master)", "h"), (pin(OLD_G), "")] + [("", "")] + \
    [(f"danstick {OLD_DS}: {deck}", "h")] + [(l, "") for l in old_code] + [("", "")] + \
    [("Deck hidraw reader: ALWAYS on beside Steam", "bad")]
after = [("GOTG flake.nix (#189)", "h"), (pin(NEW_G), "")] + [("", "")] + \
    [("danstick main 6ab6c0d (#19): " + deck, "h")] + [(l, "") for l in new_code] + [("", "")] + \
    [("Deck hidraw reader: off unless DANSTICK_DECK_HIDRAW=1", "good")] + [("", "")] + \
    [("cargo test -p danstick-input --lib", "h")] + [(t.strip(), "good" if "ok" in t else "") for t in tests]

LH, CW, PAD = 17, 7.6, 18
width_col = int(max(len(t) for t, _ in before + after) * CW) + 2 * PAD
rows = max(len(before), len(after))
W, H = 2 * width_col + 30, 90 + rows * LH + 50
colour = {"h": "#9cdcfe", "bad": "#ff6b6b", "good": "#7ee787", "": "#d4d4d4"}
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}">',
       f'<rect width="{W}" height="{H}" fill="#1e1e1e"/>']
for x, title, lines in ((10, "Before: GOTG pins danstick 5c8d88f", before),
                        (20 + width_col, "After: GOTG #189 pins danstick#19", after)):
    out.append(f'<rect x="{x}" y="50" width="{width_col}" height="{rows * LH + 30}" fill="#252526" rx="6"/>')
    out.append(f'<text x="{x + PAD}" y="38" font-family="DejaVu Sans" font-size="18" font-weight="bold" fill="#ffffff">{title}</text>')
    for i, (text, kind) in enumerate(lines):
        out.append(f'<text x="{x + PAD}" y="{75 + i * LH}" font-family="DejaVu Sans Mono" font-size="12.5" '
                   f'fill="{colour[kind]}" xml:space="preserve">{html.escape(text)}</text>')
out.append(f'<text x="10" y="{H - 14}" font-family="DejaVu Sans" font-size="13" fill="#aaaaaa">'
           'Legend: code and pins read from git at each revision; green = new behaviour and passing tests, red = old behaviour. '
           'Nothing on screen changes on the Deck: it reads the Steam mirror pad as before #12.</text>')
out.append("</svg>")
print("\n".join(out))
