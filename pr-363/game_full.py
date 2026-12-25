import os, sys, time
os.environ["PYGAME_HIDE_SUPPORT_PROMPT"]="1"
import pygame
open(sys.argv[1],"w").write("started\n")
pygame.init()
w = pygame.display.set_mode((0,0), pygame.FULLSCREEN)
pygame.display.set_caption("FAKE GAME")
t0=time.monotonic()
while time.monotonic()-t0 < float(sys.argv[2]):
    for e in pygame.event.get(): pass
    w.fill((0,140,60)); f=pygame.font.Font(None,120); w.blit(f.render("THE GAME",True,(255,255,255)),(380,330))
    pygame.display.flip(); time.sleep(0.03)
