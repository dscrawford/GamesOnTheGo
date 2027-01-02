"""Before/after timeline of the pengvin CI job, from the jobs' own step times and ci.yml's limits."""
import json
import re
import sys
from datetime import datetime

repo = sys.argv[1]  # the PR branch checkout


def t(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00"))


def steps(path):
    job = json.load(open(path))
    start = t(job["started_at"])
    end = t(job["completed_at"])
    out = []
    for s in job["steps"]:
        if not s["started_at"]:
            continue
        a = (t(s["started_at"]) - start).total_seconds() / 60
        b = ((t(s["completed_at"]) if s["completed_at"] else end) - start).total_seconds() / 60
        out.append((s["name"], a, b, s["completed_at"] is None))
    return out, (end - start).total_seconds() / 60, job["conclusion"]


ci = open(f"{repo}/.github/workflows/ci.yml").read()
nix_check = ci[ci.index("  nix-check:"):ci.index("  environments:")]
job_limit = int(re.search(r"timeout-minutes: (\d+)", nix_check).group(1))
push_limit = int(re.search(r'attic-push.sh push "\$RUNNER_TEMP/store-before" (\d+)', nix_check).group(1)) / 60

before, before_len, before_end = steps("job-53216634374.json")
cold, _, _ = steps("job-53210598945.json")
build = next(b - a for n, a, b, _ in cold if n.startswith("Run # shellcheck"))
setup = next(a for n, a, b, _ in cold if n.startswith("Run # shellcheck"))

W, X0, SCALE = 1200, 60, 18  # px per minute
BUILD, PUSH, LIMIT, CUT = "#3b82f6", "#f59e0b", "#dc2626", "#9ca3af"
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="720" font-family="DejaVu Sans">',
       '<rect width="100%" height="100%" fill="white"/>']


def bar(y, a, b, color, label):
    svg.append(f'<rect x="{X0 + a * SCALE:.0f}" y="{y}" width="{(b - a) * SCALE:.0f}" height="56" fill="{color}" rx="6"/>')
    svg.append(f'<text x="{X0 + a * SCALE + 12:.0f}" y="{y + 37}" font-size="24" fill="white" font-weight="bold">{label}</text>')


def axis(y):
    svg.append(f'<line x1="{X0}" y1="{y}" x2="{X0 + 60 * SCALE}" y2="{y}" stroke="#374151" stroke-width="2"/>')
    for m in range(0, 61, 10):
        svg.append(f'<text x="{X0 + m * SCALE}" y="{y + 30}" font-size="22" text-anchor="middle" fill="#374151">{m} min</text>')
    lx = X0 + job_limit * SCALE
    svg.append(f'<line x1="{lx}" y1="{y - 125}" x2="{lx}" y2="{y}" stroke="{LIMIT}" stroke-width="4" stroke-dasharray="10 6"/>')
    svg.append(f'<text x="{lx + 8}" y="{y - 130}" font-size="22" fill="{LIMIT}">{job_limit}-min limit</text>')


svg.append('<text x="40" y="60" font-size="34" font-weight="bold">Before: the build passed, the upload never finished</text>')
b_build = next((a, b) for n, a, b, _ in before if n.startswith("Run # shellcheck"))
b_push = next((a, b) for n, a, b, _ in before if n.startswith("Post Run ./.github/actions/nix"))
bar(150, b_build[0], b_build[1], BUILD, f"build {b_build[1] - b_build[0]:.0f} min")
bar(150, b_push[0], b_push[1], CUT, f"upload everything: {b_push[1] - b_push[0]:.0f} min, then {before_end}")
axis(250)

svg.append('<text x="40" y="380" font-size="34" font-weight="bold">After: the upload has a time limit of its own</text>')
bar(470, setup, setup + build, BUILD, f"build {build:.0f} min")
bar(470, setup + build, setup + build + push_limit, PUSH, f"upload ≤ {push_limit:.0f}")
axis(570)
svg.append('<text x="40" y="650" font-size="24" fill="#374151">The pieces pengvin is built from go up first: the next run downloads them.</text>')
svg.append('<text x="40" y="690" font-size="18" fill="#6b7280">Before: run 53216634374. After: build time of PR run 53210598945; limits read from ci.yml on the PR branch.</text>')
svg.append("</svg>")
open("pengvin-job.svg", "w").write("\n".join(svg))
