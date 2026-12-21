"""Reject the two patterns behind most flaky client tests.

- A bare `sleep N` outside a loop: a wait for something that is either too
  long or, on a loaded runner, too short. Poll with wait_for or a ready file.
- `| grep -q` under pipefail: grep exits at its first match and the writer
  dies of SIGPIPE, so the pipeline fails though the text was there.
  `grep ... >/dev/null` reads to the end.

A line that must keep one says why: `# lint: sleep-ok <why>` or
`# lint: grep-q-ok <why>`.

    python3 test-waits.py <file>...
"""

import re
import sys

SLEEP = re.compile(r"^\s*sleep\s+[0-9.]+[smh]?\s*(;\s*)?(#.*)?$")
PIPE_GREP_Q = re.compile(r"(^|[^|])\|\s*grep\s+(-[a-zA-Z]*q[a-zA-Z]*|--quiet|--silent)\b")
LOOP_OPEN = re.compile(r"(^|[;\s])(while|until|for)\b.*(;|\s)do\b|^\s*do\b")
LOOP_CLOSE = re.compile(r"(^|[;\s])done\b")


def problems(path: str) -> list[str]:
    found = []
    depth = 0
    with open(path, encoding="utf-8") as fh:
        for number, line in enumerate(fh, 1):
            code = line.split(" #", 1)[0] if not line.lstrip().startswith("#") else ""
            if SLEEP.match(line) and depth == 0 and "lint: sleep-ok" not in line:
                found.append(f"{path}:{number}: a bare sleep waits on luck; poll (wait_for, a ready file)")
            if PIPE_GREP_Q.search(code) and "lint: grep-q-ok" not in line:
                found.append(f"{path}:{number}: `| grep -q` under pipefail kills the writer; `grep ... >/dev/null`")
            depth += len(LOOP_OPEN.findall(code)) - len(LOOP_CLOSE.findall(code))
            depth = max(depth, 0)
    return found


def main(paths: list[str]) -> int:
    found = [p for path in paths for p in problems(path)]
    print("\n".join(found) or f"{len(paths)} files: no bare sleeps, no `| grep -q`")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
