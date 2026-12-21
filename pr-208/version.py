"""GET /version (no token) from the service with src at argv[1]."""
import os, subprocess, sys, tempfile, time, urllib.request, json
src = sys.argv[1]; tmp = tempfile.mkdtemp(); port = 18432
env = {"PATH": os.environ["PATH"], "PYTHONPATH": src, "HOME": tmp, "PORT": str(port), "GOTG_PROXY_TOKEN": "t",
       "GOTG_REVISION": sys.argv[2]}
p = subprocess.Popen([sys.executable, "-c", "import sys; from gotg.service.cli import main; sys.exit(main())"], env=env, cwd=tmp,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(100):
    try: urllib.request.urlopen(f"http://127.0.0.1:{port}/healthz"); break
    except Exception: time.sleep(0.1)
print("$ curl -i /version     # image built with GOTG_REVISION=" + sys.argv[2][:12] + "…")
try:
    with urllib.request.urlopen(f"http://127.0.0.1:{port}/version") as r:
        print(f"HTTP {r.status}"); print(f"X-Gotg-Revision: {r.headers.get('X-Gotg-Revision')}")
        d = json.load(r); d["handlers"] = d["handlers"][:3] + [f"… {len(d['handlers'])} in all"]
        print(json.dumps(d, indent=1, ensure_ascii=False))
except urllib.error.HTTPError as e: print(f"HTTP {e.code}"); print(f"X-Gotg-Revision: {e.headers.get('X-Gotg-Revision')}"); print(e.read().decode()[:90])
p.terminate()
