"""Side-by-side, titled: before/after of the Start panel, and the open host list."""
import json, os, sys, pathlib
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
viz, fixture, out = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
hosts = json.loads(pathlib.Path(fixture).read_text())["hosts"]
mine = sum(not h["shared"] for h in hosts)
panels = [
    ("Before: the Start panel on master", "no streaming rows", "before.png"),
    ("After: Stream to… and Connected", f"fixture: {len(hosts)} hosts ({mine} yours, {len(hosts)-mine} shared), 2 seated pads", "after.png"),
    ("After: A on Stream to… opens the host list", "name · whose · backend · sessions; the GPU is left out", "list.png"),
]
font, small = pygame.font.Font(None, 40), pygame.font.Font(None, 28)
crop = pygame.Rect(320, 170, 640, 470)
w, h = crop.w, crop.h + 90
sheet = pygame.Surface((w * 3 + 40, h + 20)); sheet.fill((245, 245, 245))
for i, (title, legend, name) in enumerate(panels):
    img = pygame.image.load(viz / name).subsurface(crop)
    x = 10 + i * (w + 10)
    sheet.blit(font.render(title, True, (20, 20, 20)), (x, 14))
    sheet.blit(small.render(legend, True, (80, 80, 80)), (x, 52))
    sheet.blit(img, (x, 100))
pygame.image.save(sheet, out)
