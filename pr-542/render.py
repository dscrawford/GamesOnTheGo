"""Before/after of the nix-run Check-for-updates press, drawn with the picker's own draw_chip/draw_select_menu."""
import os, sys
os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
repo = sys.argv[1]; out = sys.argv[2]
sys.path.insert(0, os.path.join(repo, "src/ui"))
import pygame
pygame.init(); pygame.display.set_mode((1, 1))
from gotg_ui import draw_grid, updates, refreshing, plans
from gotg_ui.select_menu import SelectMenu
from gotg_ui.updates import Report
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
W, H = 640, 360
NIX_RUN, ROOT = "/nix/store/aaa-gotg-ui", "/nix/store/bbb-gotg-ui"
landed = Report(available=False, behind=False, unbuilt=False, writable=True, stale=False, pending=False,
                picker=ROOT, picker_current=True, games={})
def panel(title, chip=None, menu=None, gone=False, foot=()):
    s = pygame.Surface((W, H)); s.fill(draw_grid.BACKGROUND if not gone else (0, 0, 0))
    if gone:
        t = font_at(30).render("(window closed; no chip, no log line)", True, (200, 80, 80))
        s.blit(t, ((W - t.get_width()) // 2, H // 2 - 10))
    else:
        for i in range(5):
            pygame.draw.rect(s, draw_grid.TILE, (40 + i * 115, 150, 100, 140), border_radius=6)
        draw_grid.draw_chip(s, font_at, chip)
        if menu: draw_grid.draw_select_menu(s, menu, font_at)
    framed = pygame.Surface((W, H + 70)); framed.fill((245, 245, 245))
    framed.blit(font_at(28).render(title, True, (20, 20, 20)), (10, 8))
    framed.blit(s, (0, 40))
    for i, line in enumerate(foot):
        framed.blit(font_at(18).render(line, True, (60, 60, 60)), (10, H + 44 + i * 14))
    return framed
# The menu opened before the report landed: select_action(None, ...) is CHECK.
opened = SelectMenu.open(refreshing.select_action(None, NIX_RUN))
pressed_before = refreshing.select_action(landed, NIX_RUN)  # what the old press re-asked
after_check = refreshing.checked_words(0, landed, NIX_RUN) or updates.chip(landed, NIX_RUN)
failed = plans.plan_restart_failed(ROOT, f"{ROOT}/bin/gotg-ui --list exited 2: error: ...")
panels = [
    panel("1. Select opens (report not in yet)", None, opened, foot=[f"row: {opened.rows[0].label!r}"]),
    panel("Before: press -> " + pressed_before, gone=True,
          foot=["select_action re-asked at press = 'update' -> Restart -> pygame.quit -> exec", "any failure after this went to stderr, which dmenu discards"]),
    panel("After: press does the check", after_check,
          foot=[f"row said {opened.update!r}; chip after the check: {after_check!r}"]),
    panel("After: a restart that can't start", failed.told,
          foot=["gotg-ui.log: " + failed.log[:80] + "…"]),
]
img = pygame.Surface((W * 2 + 10, (H + 70) * 2 + 10)); img.fill((255, 255, 255))
for i, p in enumerate(panels):
    img.blit(p, ((i % 2) * (W + 10), (i // 2) * (H + 80)))
pygame.image.save(img, out)
