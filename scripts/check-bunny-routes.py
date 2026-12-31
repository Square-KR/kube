#!/usr/bin/env python3
"""렌더링한 서비스별 라우트를 Bunny의 원본 인증 설정과 대조한다."""
import json
from pathlib import Path
import subprocess
import sys


def documents(*paths):
    output = subprocess.check_output(["yq", "-N", ". | to_json(0)", *paths], text=True)
    return [json.loads(line) for line in output.splitlines() if line != "null"]


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def accepts_prod_http(listener):
    allowed = listener.get("allowedRoutes", {})
    kinds = allowed.get("kinds", [])
    if kinds and not any(k.get("group", group) == group and k["kind"] == "HTTPRoute" for k in kinds):
        return False
    ns = allowed.get("namespaces")
    prod = {"from": "Selector", "selector": {"matchLabels": {"kubernetes.io/metadata.name": "prod"}}}
    return listener["protocol"] == "HTTPS" and (ns == prod or (listener["port"] == 443 and ns == {"from": "All"}))


render_dir = Path(sys.argv[1])
group = "gateway.networking.k8s.io"
gateway, = documents("networking/gateway/gateway.yaml")
require(gateway["metadata"]["namespace"] == "infra" and gateway["metadata"]["name"] == "http",
        "expected Gateway infra/http")
listeners = {item["name"]: item for item in gateway["spec"]["listeners"]}
require(all(item["port"] in (80, 443, 9443) for item in listeners.values()), "unexpected Gateway port")
bunny = {name: item["hostname"] for name, item in listeners.items() if item["port"] == 9443}
ignored = gateway["metadata"]["annotations"].get("cert-manager.io/ignore-tls-listeners", "")
require(set(ignored.split(",")) == set(bunny), "exclude only Bunny listeners from certificate issuance")

resources = documents("networking/gateway/bunny-origin-auth.yaml")
secrets = {item["spec"].get("target", {}).get("name"): item["spec"] for item in resources
           if item["kind"] == "ExternalSecret" and item["metadata"]["namespace"] == "infra"}
policies = {}
for item in resources:
    if item["kind"] != "SecurityPolicy":
        continue
    name = item["metadata"]["name"]
    require(item["metadata"]["namespace"] == "infra", f"{name}: expected SecurityPolicy in infra")
    for target in item["spec"].get("targetRefs", []):
        section = target.get("sectionName")
        require(target == {"group": group, "kind": "Gateway", "name": "http", "sectionName": section}
                and section in bunny and section not in policies, f"{name}: invalid target {section}")
        policies[section] = item["spec"].get("apiKeyAuth", {})


def check_origin(section, key):
    require(accepts_prod_http(listeners[section]), f"{section}: expected HTTPS for prod HTTPRoutes only")
    auth = policies.get(section, {})
    require(auth.get("sanitize") is True and auth.get("extractFrom") == [{"headers": ["X-Origin-Verify"]}],
            f"{section}: expected SecurityPolicy with X-Origin-Verify and sanitize")
    refs = auth.get("credentialRefs", [])
    require(len(refs) == 1 and refs[0].get("group") == "" and refs[0].get("kind") == "Secret"
            and refs[0].get("namespace", "infra") == "infra", f"{section}: expected one Secret in infra")
    secret = secrets.get(refs[0].get("name", ""), {})
    primary = {"secretKey": "primary", "remoteRef": {"key": key}}
    secondary = {"secretKey": "next", "remoteRef": {"key": key + "-next"}}
    require(secret.get("secretStoreRef") == {"kind": "ClusterSecretStore", "name": "aws-ssm"}
            and secret.get("data") in ([primary], [primary, secondary], [secondary, primary])
            and not secret.get("dataFrom") and not secret.get("target", {}).get("template"),
            f"{section}: expected ExternalSecret for {key} and optional rotation key")


expected = {}
hosts = set()
route_ids = set()
for path in sorted(Path("projects").glob("*/*/values.yaml")):
    _, service, env, _ = path.parts
    values = next(iter(documents(path)), {})
    declared = set()
    if "bunny" in values:
        declared = set(values.get("route", {}).get("hostnames", []))
        require(env == "prod" and len(declared) == 1 and not hosts.intersection(declared) and values["bunny"],
                f"{path}: expected unique prod host and policy")
        expected[service] = f"../../{path}"
        hosts.update(declared)

    # ApplicationSet은 차트와 환경 디렉터리의 매니페스트를 함께 배포한다.
    rendered = render_dir / f"{service}-{env}.yaml"
    extra = [p for p in path.parent.iterdir() if p != path and p.suffix in (".yaml", ".yml", ".json")]
    routes = {443: set(), 9443: set()}
    for obj in documents(rendered, *extra):
        if obj["kind"] != "HTTPRoute":
            continue
        namespace = obj["metadata"].get("namespace", env)
        # 같은 리소스를 두 소스에 선언하면 ArgoCD는 마지막 선언만 적용한다.
        route_id = namespace, obj["metadata"]["name"]
        require(route_id not in route_ids, f"{path}: duplicate HTTPRoute {namespace}/{route_id[1]}")
        route_ids.add(route_id)
        for ref in obj["spec"].get("parentRefs", []):
            if (ref.get("group", group) != group or ref.get("kind", "Gateway") != "Gateway"
                    or ref["name"] != "http" or ref.get("namespace", namespace) != "infra"):
                continue
            section = ref.get("sectionName")
            require(section or ref.get("port") not in (None, 9443),
                    f"{path}: specify sectionName for infra/http routes that can reach 9443")
            listener = listeners.get(section, {})
            port = listener.get("port")
            if port not in routes or ref.get("port", port) != port:
                continue
            names = obj["spec"].get("hostnames", [])
            if port == 9443:
                require(namespace == env == "prod" and names, f"{path}: expected prod hostnames for {section}")
                require(names == [bunny[section]], f"{path}: expected exact hostname for {section}")
                primary = listeners[values["route"]["sectionName"]]
                require(primary["port"] == 443 and listener.get("tls") == primary["tls"],
                        f"{section}: reuse the 443 certificate")
                check_origin(section, f"/infrastructure/bunny/origin/{service}/verify")
            for host in names:
                matches = listener.get("hostname") in (host, "*." + host.partition(".")[2])
                if matches and namespace == "prod" and accepts_prod_http(listener):
                    routes[port].add(host)
    require(routes[9443] == declared, f"{path}: 9443 routes must match public hosts")
    require(declared <= routes[443], f"{path}: missing 443 recovery route")

app, = documents("networking/bunny/application.yaml")
helm = app["spec"]["source"]["helm"]
params = helm.get("fileParameters", [])
require(sorted((p.get("name", ""), p.get("path", "")) for p in params) ==
        sorted((f"projects.{service}", path) for service, path in expected.items()),
        "networking/bunny/application.yaml: fileParameters must match prod Bunny projects")
require(expected and set(helm["valuesObject"]["zones"]) == set(expected), "Bunny zones must match prod Bunny projects")
require(len(bunny) == len(hosts) and set(bunny.values()) == hosts,
        "expected one exact Bunny listener per public host")
