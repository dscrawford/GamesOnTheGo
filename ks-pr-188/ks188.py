import json, sys, yaml
for d in yaml.safe_load_all(sys.stdin):
    if d and d["kind"] == "Deployment" and d["metadata"]["name"] == "agent-broker":
        env = {e["name"]: e for e in d["spec"]["template"]["spec"]["containers"][0]["env"]}
        p = json.loads(env["TOKENPROXY_PROVIDERS"]["value"])
        for k in ("gotg", "gotg-files"):
            print(f"{k:<11} url={p[k]['url']}")
            print(f"{'':<11} methods={p[k]['methods']}  apiPrefixes={p[k]['apiPrefixes']}")
