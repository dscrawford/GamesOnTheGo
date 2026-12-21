"""Render #232's before/after from the lint output and the CI stress logs."""
import glob, re, html
def stress(ids):
    runs = fails = 0
    for i in ids:
        t = open(f"log-{i}.txt", errors="replace").read()
        copies = int(re.search(r"Stressing \((\d+) copies", t).group(1))
        rounds = re.findall(r"round (\d+) \(\d+s\): (\d+) failure", t)
        if rounds:
            runs += copies * int(rounds[-1][0]); fails += int(rounds[-1][1])
    return runs, fails
jobs = [l.split() for l in open("jobs.txt")]
old = [j[0] for j in jobs if "/5)" in " ".join(j)]
new = [j[0] for j in jobs if "/10)" in " ".join(j)]
b_runs, b_fail = stress(old); a_runs, a_fail = stress(new)
before = open("before.txt").read().splitlines(); after = open("after.txt").read().splitlines()
sleeps = sum("bare sleep" in l for l in before); greps = sum("grep -q" in l for l in before)
failed = sorted({int(n) for i in old for n in re.findall(r"Z not ok (\d+) ", open(f"log-{i}.txt", errors="replace").read())})
def panel(x, title, color, lines):
    out = [f'<rect x="{x}" y="60" width="580" height="400" rx="8" fill="#1e1e1e"/>',
           f'<text x="{x+12}" y="50" font-size="20" font-weight="bold" fill="{color}">{html.escape(title)}</text>']
    for n, (txt, c) in enumerate(lines):
        out.append(f'<text x="{x+14}" y="{90+n*20}" font-family="DejaVu Sans Mono" font-size="13" fill="{c}">{html.escape(txt)}</text>')
    return out
W, G, R, Y = "#dddddd", "#7ee787", "#ff7b72", "#e3b341"
bl = [("$ nix build .#checks…test-waits   (master)", Y)] + [(l[:62] + "…", R) for l in before[:6]] + [(f"  … {len(before)-1} problems: {sleeps} bare sleeps, {greps} | grep -q", R), ("", W),
      ("$ bats stress, first run: copies share /proc", Y),
      (f"  {b_fail} of {b_runs} runs failed under load", R),
      ("  stream.bats tests " + ", ".join(map(str, failed)) + " found another", W), ("  copy's kill switch or game in /proc", W)]
al = [("$ nix build .#checks…test-waits   (PR branch)", Y)] + [(l, G) for l in after] + [("", W),
      ("$ bats stress, full tier: own net + PID namespace", Y),
      (f"  {a_fail} of {a_runs} runs failed under load", G),
      (f"  {len(new)} runners x 2 rounds of whole stream.bats", W), ("  and host.bats, 4 copies beside 4 busy loops", W),
      ("", W), ("  fast tier on PRs (job in #238): changed @tests,", W), ("  up to 4 min", W)]
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="500" font-family="DejaVu Sans">',
       '<rect width="100%" height="100%" fill="#ffffff"/>']
svg += panel(10, "Before: master, and the gate’s first run", "#b62324", bl) + panel(610, "After: #232", "#1a7f37", al)
svg.append('<text x="10" y="488" font-size="13" fill="#555">Legend: counts come from test-waits.py output and the CI stress job logs (runs 50835934168, 50845524146).</text></svg>')
open("before-after.svg", "w").write("\n".join(svg))
