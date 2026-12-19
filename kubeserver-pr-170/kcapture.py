"""The bridge container of gotg-stream-dscrawford, from a stream.yaml: image and env."""
import sys, yaml
docs = [d for d in yaml.safe_load_all(open(sys.argv[1])) if d and d.get("kind") == "Deployment"]
for d in docs:
    print(f"$ {d['metadata']['name']} ▸ container bridge   (config/GOTG/stream.yaml)")
    c = next(c for c in d["spec"]["template"]["spec"]["containers"] if c["name"] == "bridge")
    print("  image: …/gotg-stream-host@" + c["image"].split("@")[1][:19] + "…")
    for e in c["env"]:
        v = e.get("value") or "fieldRef " + e["valueFrom"]["fieldRef"]["fieldPath"]
        if e["name"].startswith("GOTG_STREAM_") and "ADDRESS" in e["name"]:
            print(f"  {e['name']} = {v}")
    print("  → gotg-stream-bridge serve --address " + ("192.168.0.6,100.74.183.90" if any(e["name"] == "GOTG_STREAM_EXTRA_ADDRESSES" for e in c["env"]) and "16727d79" in c["image"] else "192.168.0.6"))
