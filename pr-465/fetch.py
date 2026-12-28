"""Pull push-to-green minutes for the before/after runs from the Actions API."""
import json, subprocess, sys
from datetime import datetime
R = "repos/dscrawford/GamesOnTheGo/actions/runs/"
def api(p): return json.loads(subprocess.check_output(["gh", "api", p]))
def t(s): return datetime.fromisoformat(s.replace("Z", "+00:00"))
def gate(run, name):
    r = api(R + str(run)); jobs = api(R + f"{run}/jobs?per_page=100")["jobs"]
    j = next(j for j in jobs if j["name"] == name)
    e2e = next((j for j in jobs if j["name"].startswith("controller e2e")), None)
    q = (t(e2e["started_at"]) - t(e2e["created_at"])).seconds / 60 if e2e and e2e["conclusion"] != "skipped" else 0
    return {"min": (t(j["completed_at"]) - t(r["created_at"])).seconds / 60, "queued": q, "pr": r["head_branch"]}
def job(run, name):
    j = next(j for j in api(R + f"{run}/jobs?per_page=100")["jobs"] if j["name"] == name)
    return {"min": (t(j["completed_at"]) - t(j["started_at"])).seconds / 60, "pr": run}
out = {
 "ci": [["Port PR", gate(52193518951, "ci ok"), gate(52223336617, "ci ok")],
        ["Picker PR", gate(52120941593, "ci ok"), gate(52223339010, "ci ok")]],
 "e2e": [["Port PR", gate(52193518976, "e2e ok"), gate(52223336592, "e2e ok")],
         ["Picker PR", gate(52120941631, "e2e ok"), gate(52223338898, "e2e ok")]],
 "py": [job(52223336617, "python-tests"), job(52224533744, "python-tests")],
}
json.dump(out, open(sys.argv[1], "w"), indent=1)
