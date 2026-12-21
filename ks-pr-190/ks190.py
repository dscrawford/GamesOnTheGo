import sys, yaml
svc, ren = sys.argv[1], sys.argv[2]
for d in yaml.safe_load_all(open(svc)):
    if d and d["kind"] == "Service" and d["metadata"]["name"] == "ingress-nginx-controller":
        print(f"ingress-nginx/ingress-nginx-controller  spec.clusterIP = {d['spec'].get('clusterIP', '(unset: assigned at creation)')}")
for d in yaml.safe_load_all(open(ren)):
    if d and d["kind"] == "Deployment" and d["metadata"]["name"] == "agent-broker":
        for h in d["spec"]["template"]["spec"]["hostAliases"]:
            print(f"scooter/agent-broker  hostAliases          = {h['ip']} -> {', '.join(h['hostnames'])}")
