"""Before/after terminal captures for PR #334, from the repo and the E2E run log."""
import html, re, subprocess, sys
repo, run, job = sys.argv[1:4]
sh = lambda c: subprocess.run(c, shell=True, cwd=repo, capture_output=True, text=True)
def out(c):
    r = sh(c); return (r.stdout + r.stderr).rstrip() or "(no output)"
src = open(f"{repo}/tests/e2e/test_native_pads.py").read()
params = re.search(r'params=\[([^\]]*)\]', src).group(1).replace('"', "").split(", ")
tests = re.findall(r"^def (test_\w+)", src, re.M)
log = sh(f"gh run view {run} --job {job} --log").stdout
shares = [re.sub(r"^.*?Z ", "", l) for l in log.splitlines() if "Succeeded --" in l or "failed --" in l.lower()]
before = [
 ("$ git ls-tree origin/development tests/e2e/test_native_pads.py", out("git ls-tree origin/development tests/e2e/test_native_pads.py")),
 ("$ git grep -c GOTG_E2E_LIBSDL3 origin/development -- nix tests", out("git grep -c GOTG_E2E_LIBSDL3 origin/development -- nix tests") ),
]
after = [
 ("$ git grep -n GOTG_E2E_LIBSDL3 5e672c73 -- nix", out("git grep -n GOTG_E2E_LIBSDL3 5e672c73 -- nix").replace("5e672c73:", "")),
 ("# cases in tests/e2e/test_native_pads.py", "\n".join(f"{t}[{p}]" for t in tests for p in params)),
 (f"# controller e2e (cluster), run {run}", "\n".join(shares)),
]
def panel(title, legend, blocks, colour):
    lines = []
    for cmd, o in blocks:
        lines.append((cmd, "#8be9fd")); lines += [("  " + l[:110], "#f8f8f2") for l in o.splitlines()]; lines.append(("", "#fff"))
    return title, legend, lines, colour
panels = [panel("Before: origin/development", "No e2e test reads danstick's clones through SDL3; the harness exports no libSDL3.", before, "#ff5555"),
          panel("After: 5e672c73 (PR #334)", "SDL3 under `danstick exec` sees \"danstick Player 1\" and LEFTX/LEFTY move, seated and fixed slots; CI green.", after, "#50fa7b")]
W, LH = 1000, 18; y = 20; body = []
for title, legend, lines, colour in panels:
    h = 60 + LH * len(lines)
    body.append(f'<rect x="10" y="{y}" width="{W-20}" height="{h}" rx="6" fill="#282a36" stroke="{colour}" stroke-width="3"/>')
    body.append(f'<text x="24" y="{y+24}" fill="{colour}" font-size="17" font-weight="bold">{html.escape(title)}</text>')
    body.append(f'<text x="24" y="{y+44}" fill="#bbb" font-size="12">{html.escape(legend)}</text>')
    for i, (t, c) in enumerate(lines):
        body.append(f'<text x="24" y="{y+66+i*LH}" fill="{c}" font-size="12.5" xml:space="preserve">{html.escape(t)}</text>')
    y += h + 16
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans Mono"><rect width="100%" height="100%" fill="#1e1f29"/>{"".join(body)}</svg>'
open("e2e.svg", "w").write(svg)
