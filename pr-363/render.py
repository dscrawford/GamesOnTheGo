"""Before/after for the PR, from the branch's real gotg_ui (argv[1]) and development's notice (argv[2])."""
import os, sys, importlib.util
os.environ["SDL_VIDEODRIVER"] = "dummy"; os.environ["PYGAME_HIDE_SUPPORT_PROMPT"] = "1"
sys.path.insert(0, sys.argv[1]); out = sys.argv[3]
import pygame
pygame.init()
from gotg_ui import draw_staying, staying, theme
W, H = 1280, 800
TITLE = "Super Mario 64"
def surf(): return pygame.Surface((W, H))
def old_notice():
    # development's notice.py drawing, verbatim words from its starting.py
    s = surf(); s.fill(theme.BACKGROUND)
    for i, (line, size, colour) in enumerate(((f"Starting {TITLE}", 64, theme.TEXT), ("Getting it ready. The game opens next.", 36, theme.TEXT_DIM))):
        t = pygame.font.Font(None, size).render(line, True, colour)
        s.blit(t, t.get_rect(center=(W // 2, H // 2 - 40 + i * 80)))
    return s
def gone():
    s = pygame.Surface((W, H)); s.fill((40, 12, 12))
    f = pygame.font.Font(None, 64); g = pygame.font.Font(None, 36)
    for i, (txt, ft, c) in enumerate((("No GOTG window", f, (255, 140, 140)), ("pygame.quit() as the emulator opens; nothing until the game ends", g, (220, 180, 180)))):
        t = ft.render(txt, True, c); s.blit(t, t.get_rect(center=(W // 2, H // 2 - 30 + i * 70)))
    return s
def phase(st, now, t):
    s = surf(); draw_staying.draw(s, st.words(now), t); return s
N = 1000.0
base = staying.Stay(TITLE, N)
after = [
    ("Starting (client preparing)", phase(base.heard("preparing"), N, 0.16)),
    ("Running, under the game's window", phase(base.heard("started"), N, 0.40)),
    ("B pressed: Are you sure?", phase(base.heard("started").press("back", N), N, 0.24)),
    ("A pressed: stopping, KILL after 5 s", phase(base.heard("started").press("back", N).press("ok", N), N, 0.08)),
]
before = [("Starting window (#294)", old_notice()), ("While the game runs", gone())]
TW, TH = 600, 375
font = pygame.font.Font(None, 34); big = pygame.font.Font(None, 46)
sheet = pygame.Surface((40 + 4 * (TW + 20), 1060)); sheet.fill((245, 245, 247))
def row(y, title, legend, items):
    sheet.blit(big.render(title, True, (20, 20, 24)), (40, y))
    sheet.blit(font.render(legend, True, (90, 90, 100)), (40, y + 44))
    for i, (cap, s) in enumerate(items):
        x = 40 + i * (TW + 20)
        sheet.blit(pygame.transform.smoothscale(s, (TW, TH)), (x, y + 90))
        sheet.blit(font.render(cap, True, (20, 20, 24)), (x, y + 100 + TH))
row(20, "Before: on Play the grid closes, a Starting window opens, then GOTG has no window",
    "development: app.run ends in pygame.quit(); notice.show closes when the client writes 'started'", before)
row(540, "After: one window for the whole session, the logo's runner kicking up dust",
    "feat/ui-one-window: stay_window.stay draws staying.Stay's phases; frames rendered by draw_staying.draw", after)
pygame.image.save(sheet, f"{out}/before-after.png")
# The animation itself, one stride and a half at 25 fps.
os.makedirs(f"{out}/gif", exist_ok=True)
for i in range(24):
    s = phase(base.heard("preparing"), N, i / 25)
    pygame.image.save(pygame.transform.smoothscale(s, (640, 400)), f"{out}/gif/{i:03d}.png")
