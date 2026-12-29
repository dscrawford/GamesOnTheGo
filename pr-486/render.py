"""Before/after card for an N64 native-port PR, from the PR head's real files."""
import re, subprocess, sys, textwrap
from PIL import Image, ImageDraw, ImageFont

FONTS = sys.argv[1]
repo, pr, head, env, shot, out = sys.argv[2:8]
pkgs = sys.argv[8:]

def git(*a):
    return subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True)

def show(path, rev=head):
    r = git("show", f"{rev}:{path}")
    return r.stdout if r.returncode == 0 else None

added = git("log", "--diff-filter=A", "--format=%H", head, "--", env).stdout.split()[-1]
base = git("rev-parse", f"{added}^").stdout.strip()
gid = env.rsplit("/", 1)[1][:-4]
env_now, env_before = show(env), show(env, base)
assert env_now is not None
intro = []
for line in env_now.splitlines():
    if not line.startswith("#"):
        break
    intro.append(line.lstrip("# ").rstrip())
lead = " ".join(intro).split(". ")[0].rstrip(".") + "."
platform = (show("src/client/env/n64.nix", base) or "").splitlines()[0]
before = platform.split("\u2014", 1)[1].split(",")[0].strip()  # "RetroArch with mupen64plus-next"
ares_golden = show(f"tests/client/golden/pads/env-n64-{gid.replace('.', '_')}-ares.txt") is not None
ports = []
for p in pkgs:
    t = show(p) or ""
    name = re.search(r'pname\s*=\s*"([^"]+)"', t)
    ver = re.search(r'version\s*=\s*"([^"]+)"', t)
    if name:
        ports.append(f"{name.group(1)} {ver.group(1) if ver else ''}".strip())

W, H = 1640, 620
img = Image.new("RGB", (W, H), "#f6f6f4")
d = ImageDraw.Draw(img)
f = lambda s, b=False: ImageFont.truetype(f"{FONTS}/DejaVuSans{'-Bold' if b else ''}.ttf", s)
mono = ImageFont.truetype(f"{FONTS}/DejaVuSansMono.ttf", 15)
d.text((24, 14), f"GamesOnTheGo #{pr}: n64/{gid}", font=f(24, True), fill="#222")

# Before
bx, by, bw, bh = 24, 60, 700, 440
d.text((bx, by), f"Before: emulated ({before})", font=f(20, True), fill="#8a1c1c")
d.rectangle((bx, by + 34, bx + bw, by + 34 + bh - 40), fill="#1e1e1e")
lines = [
    f"$ git show {base[:8]}:\\",
    f"    {env}",
    "  (no such file)" if env_before is None else "  (file existed)",
    "",
    f"$ gotg play n64/{gid}",
    "  -> the n64 platform env, src/client/env/n64.nix:",
    "     " + platform.lstrip("# ").split(",")[0] + ", ...",
]
for i, l in enumerate(lines):
    d.text((bx + 14, by + 50 + i * 24), l, font=mono, fill="#ff8a80" if "no such" in l else "#e0e0e0")
# After
ax, ay, aw, ah = 760, 60, 856, 440
title = f"After: {', '.join(ports) or 'the native port'} runs it natively"
size = 20
while d.textlength(title, font=f(size, True)) > aw and size > 12:
    size -= 1
d.text((ax, ay), title, font=f(size, True), fill="#1b5e20")
s = Image.open(shot).convert("RGB")
s.thumbnail((aw, ah - 40))
img.paste(s, (ax + (aw - s.width) // 2, ay + 34))
d.rectangle((ax + (aw - s.width) // 2, ay + 34, ax + (aw + s.width) // 2, ay + 34 + s.height), outline="#1b5e20", width=3)

legend = [f"{env} (added, {len(env_now.splitlines())} lines): {lead}"]
legend.append(f"Frame: the native port in the PR's sandbox run. "
              + (f"The emulator stays one launch away: env-n64-{gid}-ares is built and has a pad golden." if ares_golden else ""))
y = 520
for item in legend:
    for l in textwrap.wrap(item, 170):
        d.text((24, y), l, font=f(14), fill="#333"); y += 20
img.save(out)
