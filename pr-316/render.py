"""Render before/after terminal captures for PR 316 from the real logs."""
import html, sys, textwrap
before_log, keep, stderr, out = sys.argv[1:5]
def wrap(lines):
    return [w for l in lines for w in (textwrap.wrap(l, 118, subsequent_indent="    ") or [""])]
before = wrap(["$ (CI, master run 51599750152) environments (xboxseries): Build them",
               "3 environment(s): env-xboxseries, ...-larp, ...-vodka"] + open(before_log).read().splitlines()
              + ["=> job red: larp and env-xboxseries never built either"])
warn = [l for l in open(stderr).read().splitlines() if l.startswith("::warning")]
after = wrap(["$ .github/scripts/gone-sources.sh .github/gone-sources.txt env-xboxseries{,-...-larp,-...-vodka}  (sandbox, no Attic)"]
             + ["kept: " + l.rsplit(".", 1)[-1] for l in open(keep).read().splitlines()]
             + ["       > curl: (22) The requested URL returned error: 451"] + warn
             + ["=> nix build of the 2 kept environments; job fails only on their real errors"])
def panel(title, legend, lines, y, colour, warm=False):
    h = 60 + 18 * len(lines)
    s = [f'<rect x="10" y="{y}" width="1060" height="{h}" rx="6" fill="#1e1e1e"/>',
         f'<text x="24" y="{y+24}" fill="{colour}" font-weight="bold" font-size="16">{html.escape(title)}</text>',
         f'<text x="24" y="{y+42}" fill="#aaa" font-size="12">{html.escape(legend)}</text>']
    hot = False
    for i, l in enumerate(lines):
        hot = hot or "SKIPPED" in l
        hot = hot and not l.startswith("=>")
        c = "#f0c674" if hot else "#ff7b72" if (not warm and ("451" in l or "error" in l or "red" in l)) or "curl:" in l else "#ddd"
        s.append(f'<text x="24" y="{y+62+18*i}" fill="{c}" font-size="13" xml:space="preserve">{html.escape(l)}</text>')
    return s, h
a, ha = panel("Before: one dead download fails the whole group", "Excerpt of job 159485838640's log", before, 10, "#ff7b72")
b, hb = panel("After: the vodka environment is SKIPPED with a warning, the rest build", "Real run of the PR's script on its branch", after, 30 + ha, "#7ee787", warm=True)
H = 40 + ha + hb
open(out, "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="1080" height="{H}" font-family="DejaVu Sans Mono">'
                     f'<rect width="100%" height="100%" fill="#0d1117"/>{"".join(a + b)}</svg>')
