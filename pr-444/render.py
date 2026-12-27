"""Before/after of PR #444: the real helper code on each side, and the suite counts from the logs."""

import html
import re
import subprocess
import sys
from pathlib import Path

REPO, OUT = Path(sys.argv[1]), Path(sys.argv[2])
BEFORE, AFTER = "59bf47a8", "7ec01c49"


def show(rev: str, path: str) -> str:
    return subprocess.run(["git", "-C", str(REPO), "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout


def block(text: str, start: str, end: str) -> list[str]:
    lines = text.splitlines()
    i = next(n for n, line in enumerate(lines) if line.startswith(start))
    j = next(n for n in range(i, len(lines)) if lines[n].startswith(end))
    return lines[i : j + 1]


def setup_failures(log: Path) -> int:
    text = log.read_text(errors="replace")
    return len(re.findall(r"from function `start_saves_service' in file tests/client/helper\.bash", text))


before = block(show(BEFORE, "tests/client/helper.bash"), "pick_port() {", "}") + [""] + block(
    show(BEFORE, "tests/client/libretro.bats"), "start_libretro() {", "}"
)
after = block(show(AFTER, "tests/client/helper.bash"), "start_mock() {", "}") + [""] + block(
    show(AFTER, "tests/client/libretro.bats"), "start_libretro() {", "}"
)
suite = Path("/workspace/viz/suite")
old = [setup_failures(p) for p in sorted(suite.glob("old-*.log"))]
new = [setup_failures(p) for p in sorted(suite.glob("new-*.log"))]

W, LH, X2 = 1500, 17, 760
rows = max(len(before), len(after))
H = 120 + rows * LH + 90
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="13">',
       f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
       '<text x="20" y="34" font-family="DejaVu Sans" font-size="20" font-weight="bold">PR #444: mock servers bind their own port</text>',
       f'<text x="20" y="76" font-family="DejaVu Sans" font-size="16" font-weight="bold" fill="#b42318">Before ({BEFORE}): pick a port, close it, then bind it</text>',
       f'<text x="{X2}" y="76" font-family="DejaVu Sans" font-size="16" font-weight="bold" fill="#067647">After ({AFTER}): bind port 0, print the port it got</text>']
for col, lines, hot in ((20, before, ("s.close()", "pick_port", '"$LR_PORT"')), (X2, after, ("print", "read -r", "MOCK_PORT", "wait"))):
    for n, line in enumerate(lines):
        y = 104 + n * LH
        if any(h in line for h in hot):
            svg.append(f'<rect x="{col - 4}" y="{y - 13}" width="720" height="{LH}" fill="{"#fee4e2" if col == 20 else "#dcfae6"}"/>')
        svg.append(f'<text x="{col}" y="{y}" xml:space="preserve">{html.escape(line)}</text>')
y = 104 + rows * LH + 30
svg.append(f'<text x="20" y="{y}" font-family="DejaVu Sans" font-size="15">Whole client suite, --jobs 8 as a CI shard runs it, setup failures in start_saves_service:'
           f' first head f8eeaeec {sum(old)} in {len(old)} run(s); {AFTER} {sum(new)} in {len(new)} run(s).</text>')
svg.append(f'<text x="20" y="{y + 26}" font-family="DejaVu Sans" font-size="13" fill="#475467">Shaded lines: the gap a parallel test could take the port in (left), and what closes it (right). Code is shown as it is at each commit.</text>')
svg.append("</svg>")
OUT.with_suffix(".svg").write_text("\n".join(svg))
subprocess.run(["rsvg-convert", str(OUT.with_suffix(".svg")), "-o", str(OUT)], check=True)
