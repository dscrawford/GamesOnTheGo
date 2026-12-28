"""Before/after card for a GameCube port PR, from the repo's real files."""
import json, subprocess, sys, pathlib
from PIL import Image, ImageDraw, ImageFont

REPO = "/workspace/wt/star-fox-adventures"
FONTS = sys.argv[1]
spec = json.loads(sys.argv[2])
out = sys.argv[3]
mono = lambda s: ImageFont.truetype(f"{FONTS}/DejaVuSansMono.ttf", s)
bold = lambda s: ImageFont.truetype(f"{FONTS}/DejaVuSans-Bold.ttf", s)
sans = lambda s: ImageFont.truetype(f"{FONTS}/DejaVuSans.ttf", s)


def git(*a):
    return subprocess.run(["git", "-C", REPO, *a], capture_output=True, text=True, check=True).stdout


def variants(rev, gid):
    names = git("ls-tree", "--name-only", rev, "src/client/env/games/gamecube/").split()
    return [pathlib.Path(n).name for n in names if pathlib.Path(n).name.startswith(gid + ".")]


merge, gid = spec["merge"], spec["id"]
base = git("rev-parse", merge + "^1").strip()
before, after = variants(base, gid), variants(merge, gid)


def plain(rev):
    """The platform env every GameCube game without its own file plays on."""
    code = [l for l in git("show", f"{rev}:src/client/env/gamecube.nix").splitlines() if l and not l.startswith(("#", "{"))]
    return f"gamecube.nix: {code[-1].strip()}"

new = [f for f in after if f not in before]
W, H = 1400, 720
im = Image.new("RGB", (W, H), "#0f1115")
d = ImageDraw.Draw(im)
d.text((24, 16), f"PR #{spec['pr']}: {spec['title']}", font=bold(22), fill="#e8e8e8")
d.text((24, 48), f"env files for gamecube/{gid} in src/client/env/games/gamecube/, from git", font=sans(15), fill="#9aa3ad")


def panel(x, label, rev, files, mark):
    d.rounded_rectangle((x, 80, x + 640, 250), 8, fill="#181b21", outline="#2a2f38")
    d.text((x + 14, 90), f"{label}: {rev[:8]}", font=bold(18), fill="#e8e8e8")
    d.text((x + 14, 124), "  " + plain(rev), font=mono(15), fill="#9aa3ad")
    y = 148
    for f in files:
        d.text((x + 14, y), ("+ " if f in mark else "  ") + f, font=mono(15), fill="#5fd38d" if f in mark else "#c9d1d9")
        y += 24
    d.text((x + 14, 222), f"{len(files)} file(s) of this game's own", font=sans(14), fill="#9aa3ad")


panel(24, "Before (development before the merge)", base, before, [])
panel(736, "After (merge commit)", merge, after, new)
fr = Image.open(spec["frame"]).convert("RGB")
fr.thumbnail((640, 360))
d.text((24, 268), f"After: the {spec['port']} port running it", font=bold(18), fill="#e8e8e8")
im.paste(fr, (24, 300))
x = 24 + fr.width + 24
lines = ["new variant: pc", "", "frame: " + spec["frame_src"]]
v = json.load(open(spec["run"] + "/verdict.json"))["checks"] if spec.get("run") else {}
if v and all(c.get("pass") is not False for c in v.values()):
    r = json.load(open(spec["run"] + "/run.json"))
    lines += ["", f"gotg qa, {r['duration']} s, boot wait {r['boot_wait']} s:"]
    lines += [f"  {k:<10} {'pass' if c.get('pass') else 'skip' if c.get('pass') is None else 'FAIL'}" for k, c in v.items()]
y = 300
for ln in lines:
    import textwrap
    for chunk in textwrap.wrap(ln, 52, subsequent_indent="  ") or [""]:
        d.text((x, y), chunk, font=mono(15), fill="#c9d1d9")
        y += 22
d.text((24, H - 30), "Legend: green + = file this PR added. Grey = the Dolphin platform env the plain game keeps (unchanged).", font=sans(14), fill="#9aa3ad")
im.save(out)
