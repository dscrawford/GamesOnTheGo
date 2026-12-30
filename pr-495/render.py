"""Before/after terminal captures, side by side, as one PNG.

    render.py out.png "Title" "legend" before.txt "Before: ..." after.txt "After: ..."

The text files are real command output; nothing here is typed by hand.
"""

import os
import sys

os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
import pygame  # noqa: E402

out, title, legend, btxt, btitle, atxt, atitle = sys.argv[1:8]
font_path = os.environ["MONO_FONT"]
pygame.init()
mono = pygame.font.Font(font_path, 15)
head = pygame.font.Font(os.environ.get("SANS_FONT", font_path), 22)
sub = pygame.font.Font(os.environ.get("SANS_FONT", font_path), 18)

BG, PANEL, FG, DIM = (250, 250, 250), (30, 32, 38), (230, 230, 230), (110, 110, 110)
ACCENT = {"before": (200, 90, 70), "after": (60, 160, 90)}


def lines(path):
    text = open(path, encoding="utf-8").read().expandtabs(4).rstrip("\n").split("\n")
    return [t[:110] for t in text]


left, right = lines(btxt), lines(atxt)
lh = mono.get_linesize()
colw = max(mono.size(t)[0] for t in left + right + ["x" * 60]) + 32
rows = max(len(left), len(right))
pad = 24
h = pad + 40 + 30 + 36 + rows * lh + 32 + pad
w = pad + colw + pad + colw + pad
surf = pygame.Surface((w, h))
surf.fill(BG)
surf.blit(head.render(title, True, (20, 20, 20)), (pad, pad))
surf.blit(sub.render(legend, True, DIM), (pad, pad + 36))
y0 = pad + 76
for i, (txt, t, kind) in enumerate(((left, btitle, "before"), (right, atitle, "after"))):
    x = pad + i * (colw + pad)
    surf.blit(sub.render(t, True, ACCENT[kind]), (x, y0))
    panel = pygame.Rect(x, y0 + 30, colw, rows * lh + 24)
    pygame.draw.rect(surf, PANEL, panel, border_radius=8)
    pygame.draw.rect(surf, ACCENT[kind], panel, width=3, border_radius=8)
    for j, line in enumerate(txt):
        color = (150, 200, 255) if line.startswith("$ ") else FG
        surf.blit(mono.render(line, True, color), (x + 14, y0 + 42 + j * lh))
pygame.image.save(surf, out)
print(out, w, h)
