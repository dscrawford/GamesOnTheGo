"""Sheet of headless-sway screenshots from run.sh (argv[1] = sway dir)."""
import os, sys
os.environ["PYGAME_HIDE_SUPPORT_PROMPT"]="1"; os.environ["SDL_VIDEODRIVER"]="dummy"
import pygame; pygame.init()
d=sys.argv[1]
rows=[("Fullscreen game", "full"), ("Windowed game (GOTG stands aside after 1.5 s)", "win")]
caps={1.0:"t=1.0 s starting", 3.5:"t=3.5 s game up", 5.5:"t=5.5 s GOTG refocused"}
TW,TH=480,300; f=pygame.font.Font(None,30); b=pygame.font.Font(None,40)
S=pygame.Surface((40+3*(TW+20),90+2*(TH+110))); S.fill((245,245,247))
S.blit(b.render("After: headless sway (pixman), the real stay loop with a fake game; focused = swaymsg's focused window",True,(20,20,24)),(40,20))
for r,(title,m) in enumerate(rows):
    y=80+r*(TH+110); S.blit(b.render(title,True,(20,20,24)),(40,y))
    for i,t in enumerate((1.0,3.5,5.5)):
        x=40+i*(TW+20); img=pygame.image.load(f"{d}/{m}/shot-{t}.png")
        S.blit(pygame.transform.smoothscale(img,(TW,TH)),(x,y+40))
        foc=open(f"{d}/{m}/focus-{t}.txt").read().strip() if os.path.exists(f"{d}/{m}/focus-{t}.txt") else "?"
        S.blit(f.render(f"{caps[t]}, focus: {foc[:12]}",True,(20,20,24)),(x,y+50+TH))
pygame.image.save(S,sys.argv[2])
