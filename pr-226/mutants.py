"""Plant one bug at a time; does master's suite catch it, and do PR2's state machines?"""
import subprocess, sys
from pathlib import Path
REPO = Path(sys.argv[1])
MUTANTS = [
    ("tokens", "claim at the expiry second", "src/gotg/tokens.py", "WHERE code_hash = ? AND claimed_at IS NULL AND expires_at > ?", "WHERE code_hash = ? AND claimed_at IS NULL AND expires_at >= ?"),
    ("tokens", "an invite claims twice", "src/gotg/tokens.py", "WHERE code_hash = ? AND claimed_at IS NULL AND", "WHERE code_hash = ? AND"),
    ("tokens", "revoking stream keeps sessions", "src/gotg/tokens.py", '            if grant == "stream":\n                for name in self._stream_sessions', '            if False:\n                for name in self._stream_sessions'),
    ("saves", "forced push not marked forced_over", "src/gotg/saves.py", 'meta["forced_over"] = current["generation"]', "pass"),
    ("saves", "stale parent not a conflict", "src/gotg/saves.py", 'not force and parent != current["hash"]', "not force and False"),
    ("stream", "host hidden at its expiry second", "src/gotg/hosts.py", "last_seen + ? >= ? ORDER BY owner = ?", "last_seen + ? > ? ORDER BY owner = ?"),
    ("stream", "host pruned at its expiry second", "src/gotg/hosts.py", "WHERE last_seen + ? < ?", "WHERE last_seen + ? <= ?"),
    ("stream", "request refused a second early", "src/gotg/stream_requests.py", "'pending' AND created_at + ? < ?", "'pending' AND created_at + ? <= ?"),
    ("stream", "request forgotten a second early", "src/gotg/stream_requests.py", "updated_at + ? < ?", "updated_at + ? <= ?"),
    ("stream", "pin dropped a second early", "src/gotg/stream_requests.py", "stream_pins WHERE created_at + ? < ?", "stream_pins WHERE created_at + ? <= ?"),
]
def run(*args):
    r = subprocess.run([sys.executable, "-m", "pytest", *args, "-x", "-q", "--tb=no", "-p", "no:randomly", "-p", "no:cacheprovider"],
                       cwd=REPO, env={"PYTHONPATH": "src:tests/service", "PATH": __import__("os").environ["PATH"]}, capture_output=True, text=True)
    return "caught" if r.returncode == 1 else "missed" if r.returncode == 0 else f"rc={r.returncode}"
print(f"none   |no bug planted|{run('tests/service', '--ignore-glob=*test_stateful_*')}|{run('tests/service/test_stateful_saves.py', 'tests/service/test_stateful_tokens.py', 'tests/service/test_stateful_stream.py')}", flush=True)
for store, what, path, old, new in MUTANTS:
    f = REPO / path; text = f.read_text(); assert text.count(old) == 1, (path, old)
    f.write_text(text.replace(old, new))
    try:
        before = run("tests/service", "--ignore-glob=*test_stateful_*")
        after = run(f"tests/service/test_stateful_{store}.py")
    finally:
        f.write_text(text)
    print(f"{store:7}|{what}|{before}|{after}", flush=True)
