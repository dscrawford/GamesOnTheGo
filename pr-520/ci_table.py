"""PR 520's distro jobs as a table, read from the job logs: ci_table.py <run-id> <out.png>."""
import html, json, re, subprocess, sys
from playwright.sync_api import sync_playwright
run, out = sys.argv[1], sys.argv[2]
gh = lambda *a: subprocess.run(["gh", *a], capture_output=True, text=True, check=True).stdout
jobs = json.loads(gh("run", "view", run, "-R", "dscrawford/GamesOnTheGo", "--json", "jobs"))["jobs"]
rows = []
for j in sorted((j for j in jobs if j["name"].startswith("install on")), key=lambda j: j["name"]):
    log = re.sub(r"\x1b\[[0-9;]*m", "", gh("api", "--allow-escape-sequences", f"repos/dscrawford/GamesOnTheGo/actions/jobs/{j['databaseId']}/logs"))
    find = lambda pat: (re.search(pat, log, re.M) or [None, "–"])[1]
    rows.append([
        j["name"].removeprefix("install on "),
        find(r"GOTG — installing onto (.*)$"),
        find(r"Z (nix \(.*\) [\d.]+)$"),
        find(r"Z (gotg \d[\d.]*)$"),
        "current" if '"picker_current": true' in log else "–",
        f"{log.count('verified' + chr(10))}×" ,
        ", ".join(x for x in [
            "xz put back" if "installing xz-utils" in log else "",
            "transient root + reboot" if "Reboot, then run this again" in log else "",
            "SELinux " + find(r"SELinux: (\w+)") if "SELinux:" in log else "",
        ] if x) or "–",
        j["conclusion"],
    ])
head = ["job", "installer saw", "Nix", "gotg --version", "update --check", "verified (2nd run idempotent)", "notes", "result"]
cell = lambda c: f"<td class='{'ok' if c == 'success' else ''}'>{html.escape(c)}</td>"
table = "<tr>" + "".join(f"<th>{h}</th>" for h in head) + "</tr>" + "".join("<tr>" + "".join(cell(c) for c in r) + "</tr>" for r in rows)
page = f"""<html><body style="margin:0;background:#0b0b0d;color:#eee;font:15px system-ui;padding:16px">
<h2 style="margin:0 0 4px">PR #520: the real installer per distro, CI run {run}</h2>
<p style="margin:0 0 12px;color:#aaa">Before: no CI job ran install.sh beyond <code>--dry-run</code> on the runner. After: <code>curl … | bash -s -- --yes --claim …</code> on each, against a GOTG server from the PR; every cell is read from that job's log.</p>
<style>table{{border-collapse:collapse}} td,th{{border:1px solid #333;padding:6px 10px;text-align:left}} th{{background:#1d1d22}} td.ok{{color:#78d878;font-weight:700}}</style>
<table>{table}</table></body></html>"""
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1500, "height": 300})
    pg.set_content(page); pg.screenshot(path=out, full_page=True); b.close()
