"""What test_returning.py did in one E2E run, from its share logs (nothing typed).

    python3 capture.py run-id danstick-pin share.log [share.log ...]
"""
import json, re, sys

run, pin, logs = sys.argv[1], sys.argv[2], sys.argv[3:]
out = [f"$ pytest tests/e2e/test_returning.py", f"# E2E run {run} on the cluster, danstick {pin}", ""]
for log in logs:
    text = open(log).read().splitlines()
    failed = {l.split("::")[-1] for l in text if l.startswith("FAILED tests/e2e/test_returning.py::")}
    durations = {}
    for l in text:
        if l.startswith("gotg-e2e-durations "):
            durations = json.loads(l.split(" ", 1)[1])
    for name, secs in durations.items():
        if not name.startswith("test_returning.py::"):
            continue
        test = name.split("::")[-1]
        out.append(f"{'FAILED' if test in failed else 'PASSED'} {test} ({secs:.1f} s)")
        if test not in failed:
            continue
        for l in text:
            m = re.match(r"^E\s+AssertionError: (.*?); roster (\[.*\])$", l)
            if m:
                out.append("E  " + m.group(1))
                for seat in re.findall(r"\{[^}]*\}", m.group(2)):
                    get = lambda k: re.search(rf"'{k}': '?([^',]*)", seat).group(1)
                    out.append(f"E    seat {get('player')}: {get('name'):<14} node {get('node')}")
print("\n".join(out))
