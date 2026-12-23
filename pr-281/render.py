"""Before/after for PR 281: the combo's .opt, and why the core doesn't know the ROM."""
import html, subprocess, sys
from pathlib import Path

before_opts, after_opts, bps, ini = sys.argv[1:5]

def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout.rstrip()

hdr = [l for l in sh(f"python3 -I bps.py {bps}").splitlines() if l.startswith("0x10 ")][0]
crc_combo = hdr.split()[-1][:8].upper()
crc_mp3 = sh(f"grep -A2 '76A8BBC81BC2060EC99C9645867237CC' {ini} | grep -o 'CRC=[0-9A-F]* '").removeprefix("CRC=")
common = [
    "$ # header CRC1 the core looks the ROM up by",
    f"Mario Party 3 (U), database: {crc_mp3}",
    f"combo patch writes at 0x10:  {crc_combo}..",
    "",
]
def opts_lines(d):
    ls = sh(f"ls {d} | grep mario_party_3 || echo '(none: unknown ROM, CountPerOp 2)'")
    out = ["$ ls game-options | grep mario_party_3", *ls.splitlines()]
    f = Path(d, "usa.mario_party_3.combo.deck.opt")
    if f.exists():
        out += ["", "$ grep CountPerOp usa.mario_party_3.combo.deck.opt",
                sh(f"grep CountPerOp {f}")]
    return out

panels = [("Before: development", common + opts_lines(before_opts)),
          ("After: fix/n64-combo-countperop", common + opts_lines(after_opts))]
W, lh, pad = 620, 20, 16
H = max(len(p[1]) for p in panels) * lh + 110
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*W+30}" height="{H}" font-family="DejaVu Sans Mono" font-size="13">',
       f'<rect width="100%" height="100%" fill="#f4f4f4"/>']
for i, (title, lines) in enumerate(panels):
    x = 10 + i * (W + 10)
    svg.append(f'<text x="{x}" y="26" font-family="DejaVu Sans" font-size="17" font-weight="bold">{html.escape(title)}</text>')
    svg.append(f'<rect x="{x}" y="38" width="{W}" height="{H-80}" rx="6" fill="#1e1e1e"/>')
    for j, l in enumerate(lines):
        col = "#8fd18f" if "CountPerOp = \"1\"" in l else "#ff8a80" if "unknown ROM" in l or (crc_combo in l) else "#ddd"
        svg.append(f'<text x="{x+pad}" y="{62+j*lh}" fill="{col}" xml:space="preserve">{html.escape(l)}</text>')
svg.append(f'<text x="10" y="{H-14}" font-family="DejaVu Sans" font-size="13" fill="#333">Legend: the patched header matches no database entry, so mupen64plus-next ran the combo at CountPerOp 2; the PR writes a per-game .opt with 1, the value MP3/MP2/MP1 get.</text>')
svg.append("</svg>")
Path("pr281.svg").write_text("\n".join(svg))
subprocess.run(["rsvg-convert", "pr281.svg", "-o", "countperop.png"], check=True)
