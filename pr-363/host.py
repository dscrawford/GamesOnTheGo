"""The real stay loop under sway with a fake game; logs focus each 0.25 s."""
import os, sys, subprocess, tempfile, time, threading
os.environ["PYGAME_HIDE_SUPPORT_PROMPT"]="1"
sys.path.insert(0, sys.argv[1]); game_secs = sys.argv[2]
import pygame
from gotg_ui import stay_window, staying
d = tempfile.mkdtemp(); path = os.path.join(d, "starting")
client = subprocess.Popen(["sh","-c",f"echo preparing > {path}; sleep 1.5; exec {sys.executable} /workspace/viz/sway/game.py {path} {game_secs}"], process_group=0)
orig = staying.Stay.listens
log=[]
def listens(self, focused, now):
    r = orig(self, focused, now); log.append((round(now,2), focused, self.left, r)); return r
staying.Stay.listens = listens
def snap():
    for t in (1.0, 3.5, 5.5):
        time.sleep({1.0: 1.0, 3.5: 2.5, 5.5: 2.0}[t])
        if t == 5.5:
            subprocess.run(["swaymsg", '[title="GamesOnTheGo"] focus'], capture_output=True)
            time.sleep(0.3)
        subprocess.run(["grim", f"/workspace/viz/sway/shot-{t}.png"])
        subprocess.run(["sh","-c",f"swaymsg -t get_tree | jq -r '.. | objects | select(.focused==true) | .name' > /workspace/viz/sway/focus-{t}.txt"])
threading.Thread(target=snap, daemon=True).start()
t0=time.monotonic()
stay_window.stay("Super Mario 64", path, client, lambda: False)
print("game ended; stay returned after", round(time.monotonic()-t0,1))
last=None
for now, f, left, r in log:
    k=(f,left,r)
    if k!=last: print(f"t={now-log[0][0]:5.2f} focused={f} left={left} listens={r}"); last=k
