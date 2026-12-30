"""Render the GTA VI variant table before and after, from the repo's files at two refs."""
import json, re, subprocess, sys, html
repo, refs, out = sys.argv[1], sys.argv[2:4], sys.argv[4]
D = "src/client/env/games/xboxseries/"
def show(ref, path):
    return subprocess.run(["git", "-C", repo, "show", f"{ref}:{path}"], capture_output=True, text=True).stdout
def rows(ref):
    names = subprocess.run(["git", "-C", repo, "ls-tree", "--name-only", ref, D], capture_output=True, text=True).stdout.split()
    out = []
    for n in sorted(names):
        m = re.match(r".*world\.grand_theft_auto_vi\.(\w[\w-]*)\.nix$", n)
        if not m: continue
        t = show(ref, n)
        g = lambda k: (re.search(k + r'\s*=\s*(?:gotgPkgs\.)?"?([^";]+)"?;', t) or [None, "—"])[1]
        emu = g("emulator")
        out.append((m[1], emu if emu != "—" else "larp (base)",
                    "larp's" if ("savesOf" in t and "larp" in g("savesOf")) or m[1] == "larp" else "own",
                    "alsa+spatial" if "WINEALSA_SPATIAL" in t else "default"))
    default = json.loads(show(ref, D + "world.grand_theft_auto_vi.json"))["default_variant"]
    return out, default
W, rowh = 980, 34
def table(y, title, ref):
    r, default = rows(ref)
    s = [f'<text x="20" y="{y}" font-size="20" font-weight="bold">{html.escape(title)}</text>']
    y += 14
    cols = [("variant", 20), ("engine (pkgs)", 200), ("save set", 440), ("Wine audio", 600), ("default", 800)]
    s += [f'<text x="{x}" y="{y+22}" font-size="14" fill="#555">{c}</text>' for c, x in cols]
    y += 30
    for v, emu, saves, audio in r:
        new = v == "suspect"
        s.append(f'<rect x="12" y="{y}" width="{W-24}" height="{rowh-4}" rx="4" fill="{"#fff1c6" if new else "#f2f2f2"}"/>')
        for (val, x) in zip([v, emu, saves, audio, "yes" if v == default else ""], [c[1] for c in cols]):
            s.append(f'<text x="{x}" y="{y+21}" font-size="15" font-family="DejaVu Sans Mono">{html.escape(val)}</text>')
        y += rowh
    return s, y + 20
parts, y = table(36, f"Before ({refs[0]}): GTA VI builds", refs[0])
p2, y = table(y + 10, f"After ({refs[1]}): GTA VI builds", refs[1])
legend = "Read from src/client/env/games/xboxseries/world.grand_theft_auto_vi.*.nix and its .json at each ref; new row highlighted."
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y+30}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>{"".join(parts+p2)}<text x="20" y="{y+8}" font-size="13" fill="#444">{html.escape(legend)}</text></svg>'
open(out, "w").write(svg)
