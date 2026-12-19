"""Before/after: what the page says, second by second, for a launch that sends no video; verdicts from game.js's pictureCheck."""
import html, json, subprocess, sys
game = sys.argv[1]
def verdicts(retried):
    expr = json.dumps([f"{t}" for t in range(1, 11)])
    js = f"import * as m from {json.dumps(game)}; console.log(JSON.stringify([...Array(10).keys()].map(i => m.pictureCheck(0, (i + 1) * 1000, {str(retried).lower()}))))"
    return json.loads(subprocess.run(["node", "--input-type=module", "-e", js], capture_output=True, text=True, check=True).stdout)
first, second = verdicts(False), verdicts(True)
said = {"wait": "Waiting for the picture…", "retry": "cluster sent no picture; starting it again…", "give up": "cluster could not start the picture, twice. Try again"}
before = [(t, "Playing  (0 video packets)") for t in range(1, 11)]
after = [(t, said[v]) for t, v in zip(range(1, 11), first)]
after2 = [(t, said[v]) for t, v in zip(range(1, 11), second)]
def col(x, title, legend, rows, colour):
    out = [f'<text x="{x}" y="32" font-size="18" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="{x}" y="52" font-size="12" fill="#9aa">{html.escape(legend)}</text>']
    for i, (t, s) in enumerate(rows):
        out.append(f'<text x="{x}" y="{80+i*20}" font-size="13" fill="#ddd">{t:>2}s  {html.escape(s)}</text>')
    return out
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1500" height="300" font-family="DejaVu Sans Mono">', '<rect width="1500" height="300" fill="#16181c"/>']
svg += col(20, "Before: master's page", "a launch with no video, as on node3", before, "#ff6b6b")
svg += col(380, "After: first launch", "no packets in 8 s: started once more", after, "#6bdc8b")
svg += col(940, "After: if the relaunch has none either", "said plainly, not Playing", after2, "#6bdc8b")
svg.append("</svg>")
open("pr98-picture.svg", "w").write("\n".join(svg))
