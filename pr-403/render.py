"""Before/after card for a PS2 port PR, from the repo's real files."""
import json, subprocess, sys, pathlib, re, textwrap
from PIL import Image, ImageDraw, ImageFont

REPO = "/workspace/wt/orpheus"
FONTS, spec, out = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
mono = lambda s: ImageFont.truetype(f"{FONTS}/DejaVuSansMono.ttf", s)
bold = lambda s: ImageFont.truetype(f"{FONTS}/DejaVuSans-Bold.ttf", s)
sans = lambda s: ImageFont.truetype(f"{FONTS}/DejaVuSans.ttf", s)
GREY, TEXT, GREEN, BG, CARD = "#9aa3ad", "#c9d1d9", "#5fd38d", "#0f1115", "#181b21"


def git(*a):
    return subprocess.run(["git", "-C", REPO, *a], capture_output=True, text=True, check=True).stdout


merge = spec["merge"]
base = git("rev-parse", merge + "^1").strip()
ids = spec["ids"]


def files(rev):
    names = [pathlib.Path(n).name for n in git("ls-tree", "--name-only", rev, "src/client/env/games/ps2/").split()]
    return [n for n in names if any(n.startswith(i + ".") for i in ids)]


def pcsx2(rev):
    line = next(l for l in git("show", f"{rev}:src/client/env/ps2.nix").splitlines() if re.match(r"\s*emulator = ", l))
    return "ps2.nix: " + line.strip()


before, after = files(base), files(merge)
new = [f for f in after if f not in before]
ports = git("show", f"{merge}:docs/ports.md").splitlines()
rows = [l for l in ports if l.startswith("| ") and any(f"`{i}`" in l for i in ids)]
check_src = git("show", f"{merge}:nix/checks/{spec['checkfile']}")
guards = re.findall(r'echo "([^"]*)"; exit 1', check_src)
nguards = check_src.count("exit 1")

W = 1400
top = 150 + 24 * max(len(after), 1)
H = top + 900
im = Image.new("RGB", (W, H), BG)
d = ImageDraw.Draw(im)
d.text((24, 16), f"PR #{spec['pr']}: {spec['title']}", font=bold(22), fill="#e8e8e8")
d.text((24, 48), "ps2 env files for " + ", ".join(ids) + " in src/client/env/games/ps2/, from git", font=sans(15), fill=GREY)


def panel(x, label, rev, fs):
    d.rounded_rectangle((x, 80, x + 664, top + 36), 8, fill=CARD, outline="#2a2f38")
    d.text((x + 14, 90), f"{label}: {rev[:8]}", font=bold(18), fill="#e8e8e8")
    d.text((x + 14, 122), "  " + pcsx2(rev), font=mono(15), fill=GREY)
    y = 146
    for f in fs or ["(no file of its own: plays on PCSX2 only)"]:
        d.text((x + 14, y), ("+ " if f in new else "  ") + f, font=mono(15), fill=GREEN if f in new else TEXT)
        y += 24
    d.text((x + 14, top + 8), f"{len(fs)} file(s) of its own; variants: " + (", ".join(sorted({f.split('.')[-2] for f in fs})) or "none"), font=sans(14), fill=GREY)


panel(24, "Before (development before the merge)", base, before)
panel(712, "After (merge commit)", merge, after)

y0 = top + 60
d.text((24, y0), f"After: {spec['port']} running it" if spec["frames"] else "After: what the launch is checked for", font=bold(18), fill="#e8e8e8")
fx, fy = 24, y0 + 32
if spec["frames"]:
    per = 640 if len(spec["frames"]) == 1 else 316
    for label, path in spec["frames"]:
        fr = Image.open(path).convert("RGB")
        fr.thumbnail((per, 360))
        im.paste(fr, (fx, fy))
        d.text((fx, fy + fr.height + 4), label, font=sans(13), fill=GREY)
        fx += fr.width + 8
    fx = 24 + 640 + 24
else:
    lines = [f"nix build .#checks.x86_64-linux.{spec['check']}  (builds on development {spec['dev'][:8]})",
             f"nix/checks/{spec['checkfile']}: {nguards} ways the launch can fail, each a failed build, e.g.:"]
    lines += ["  ✗ " + g for g in ([g for g in guards if "$" not in g] + [g for g in guards if "$" in g])[:12]]
    for ln in lines:
        for c in textwrap.wrap(ln, 70, subsequent_indent="    ") or [""]:
            d.text((fx, fy), c, font=mono(15), fill=TEXT)
            fy += 22
    left_end = fy
    fx = 24 + 660 + 24
left_end = locals().get("left_end", 0)
x, y = fx, y0 + 32
info = ["docs/ports.md row (Port | Game id | Pinned | Latest | Verdict):"]
for r in rows:
    info += ["  " + " | ".join(c.strip() for c in r.strip("|").split("|"))]
info += [""]
if spec["frames"]:
    info += [f"prelaunch check: {spec['check']} ({nguards} fail paths),", f"  builds on development {spec['dev'][:8]}", ""]
    run = spec["run"]
    r = json.load(open(run + "/run.json"))
    v = json.load(open(run + "/verdict.json"))["checks"]
    info += [f"frame: sandbox gotg qa, {r['duration']} s, boot wait {r['boot_wait']} s"]
    info += [f"  {k:<8} {'pass' if c['pass'] else 'FAIL (sandbox, no GPU)'}" for k, c in v.items() if c.get("pass") is not None]
else:
    info += ["no frame: " + spec["noframe"]]
for ln in info:
    for c in textwrap.wrap(ln, 74 if not spec["frames"] else 70, subsequent_indent="    ") or [""]:
        d.text((x, y), c, font=mono(14), fill=TEXT)
        y += 20
bottom = max(y, left_end, y0 + 32 + 400 if spec["frames"] else 0) + 20
d.text((24, bottom), "Legend: green + = file this PR added. Grey = the PCSX2 platform env the game kept before (unchanged; the game's plain variant still uses it).", font=sans(14), fill=GREY)
im.crop((0, 0, W, bottom + 34)).save(out)
