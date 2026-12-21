"""Before/after for PR #184 from real bats output (vb.out: master, va.out: PR branch)."""
import html, re, sys
d = sys.argv[1]
before = open(f"{d}/vb.out").read().splitlines()
after = open(f"{d}/va.out").read().splitlines()
ok_b = sum(l.startswith("ok") for l in before); bad_b = sum(l.startswith("not ok") for l in before)
ok_a = sum(l.startswith("ok") for l in after); bad_a = sum(l.startswith("not ok") for l in after)
envs = [re.sub(r".*/now/", "", l) for l in after if l.startswith("# diff -ru")]
i = next(n for n, l in enumerate(after) if l.startswith("not ok"))
diff = [l[2:] if l.startswith("# ") else l for l in after[i:i + 18]]
B = ['$ # ares-pads.json: Nintendo64 "players": 4 -> 2', "$ bats tests/client/pads.bats"] + before[-3:] + ["", f"{ok_b} ok, {bad_b} failed  (rc 0: nothing noticed)"]
A = ['$ # ares-pads.json: Nintendo64 "players": 4 -> 2', "$ bats tests/client/pads.bats tests/client/pads-golden.bats"] + diff + ["...", f"{ok_a} ok, {bad_a} failed; goldens that differ ({len(envs)}):"] + ["  " + e for e in envs]
W, LH, X2 = 1900, 19, 960
H = 120 + LH * max(len(A), len(B)) + 40
def col(lines, x, w):
    out = []
    for n, l in enumerate(lines):
        c = "#e6e6e6"
        if l.startswith("-") or l.startswith("not ok") or "failed;" in l: c = "#ff7b72"
        elif l.startswith("ok") or "rc 0" in l: c = "#7ee787"
        elif l.startswith("$"): c = "#79c0ff"
        out.append(f'<text x="{x}" y="{110 + n * LH}" fill="{c}">{html.escape(l[:92])}</text>')
    return "\n".join(out)
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="14" xml:space="preserve">
<rect width="{W}" height="{H}" fill="#0d1117"/>
<text x="20" y="34" fill="#fff" font-size="20" font-family="DejaVu Sans">Before: master (no goldens)</text>
<text x="{X2}" y="34" fill="#fff" font-size="20" font-family="DejaVu Sans">After: PR #184 (pads-golden.bats)</text>
<text x="20" y="62" fill="#aaa" font-family="DejaVu Sans" font-size="14">Same deliberate break on both: ares N64 binds 2 ports instead of 4. Master's pads tests all pass.</text>
<text x="{X2}" y="62" fill="#aaa" font-family="DejaVu Sans" font-size="14">The golden test fails and shows players 3 and 4 losing their ports, naming every environment affected.</text>
<line x1="{X2 - 20}" y1="80" x2="{X2 - 20}" y2="{H - 20}" stroke="#30363d"/>
{col(B, 20, 900)}
{col(A, X2, 900)}
</svg>'''
open(f"{d}/pads-golden-before-after.svg", "w").write(svg)
