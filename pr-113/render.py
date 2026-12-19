"""Before/after terminal captures of `gotg stream play`, from capture.bats output."""
import re
import sys
from pathlib import Path
from xml.sax.saxutils import escape

OUT = Path(sys.argv[1])
DEST = Path(sys.argv[2])
CW, LH, PAD = 8.4, 18, 14
BG, FG, DIM, OK, BAD, CMD = "#1e1f22", "#d4d4d4", "#8a8f98", "#7ec699", "#e5a46b", "#82aaff"


def lines(name, keep=None):
    text = (OUT / name).read_text().splitlines()
    return text if keep is None else text[:keep] + ["  … (the whole usage follows)"] + text[-1:]


def colour(line):
    if line.startswith("$ "):
        return CMD
    if line.startswith("[exit "):
        return OK if line == "[exit 0]" else BAD
    if line.startswith(("error:", "warning:")):
        return BAD
    if line.startswith(("moonlight ", "saves ", "inbox ", "claimed ")):
        return DIM
    return FG


def panel(title, legend, blocks, y0, width):
    out, y = [], y0
    out.append(f'<text x="{PAD}" y="{y + 18}" fill="#ffffff" font-size="17" font-weight="bold">{escape(title)}</text>')
    out.append(f'<text x="{PAD}" y="{y + 38}" fill="{DIM}" font-size="13">{escape(legend)}</text>')
    y += 50
    for label, block in blocks:
        h = LH * len(block) + 2 * PAD + (LH if label else 0)
        out.append(f'<rect x="{PAD}" y="{y}" width="{width - 2 * PAD}" height="{h}" rx="6" fill="{BG}"/>')
        ty = y + PAD + 13
        if label:
            out.append(f'<text x="{2 * PAD}" y="{ty}" fill="{DIM}" font-size="12" font-style="italic">{escape(label)}</text>')
            ty += LH
        for line in block:
            out.append(f'<text x="{2 * PAD}" y="{ty}" fill="{colour(line)}" xml:space="preserve">{escape(line)}</text>')
            ty += LH
        y += h + 10
    return out, y


def main():
    tmp = re.compile(r"/tmp/bats-run-[^/]+/test/\d+")
    events = [tmp.sub("$TEST", line) for line in lines("after-ok.events")]
    after = [
        ("a host that takes it (stand-in Moonlight on the real service)", lines("after-ok.txt")),
        ("what ran, in order: saves, pairing through the inbox, the stream, saves", events),
        ("the host busy", lines("after-busy.txt")),
        ("the host refuses", lines("after-refused.txt")),
    ]
    before = [("master", lines("before.txt", keep=3))]
    width = int(max(len(line) for _, b in after + before for line in b) * CW + 4 * PAD)
    svg, y = panel("Before: gotg stream play does not exist",
                   "master has only `stream request`: a person then starts Moonlight by hand", before, 0, width)
    more, y = panel("After: gotg stream play — one game, saves around it, an exit status per outcome",
                    "last stdout line is the sentence for the picker; [exit N] is the status it maps", after, y + 10, width)
    svg += more
    doc = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{y + 10}" '
           f'font-family="DejaVu Sans Mono" font-size="14"><rect width="100%" height="100%" fill="#2b2d31"/>'
           + "".join(svg) + "</svg>")
    DEST.write_text(doc)


main()
