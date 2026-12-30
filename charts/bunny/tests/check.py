"""ArgoCD에 전달할 실제 프로젝트 설정으로 인증서 발급 전후를 검사한다."""
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[3]
CHART = ROOT / "charts/bunny"
APP = ROOT / "networking/bunny/application.yaml"


def yq(expression, *paths, data=None):
    return json.loads(subprocess.check_output(["yq", "ea", "-o=json", expression, *paths], input=data))


helm = yq(".spec.source.helm", APP)
command = ["helm", "template", "bunny", CHART, "-n", "bunny", "-f", "-"]
for item in helm["fileParameters"]:
    command.extend(["--set-file", f'{item["name"]}={CHART / item["path"]}'])


def render(stage=None):
    zones = helm["valuesObject"]["zones"]
    values = helm["valuesObject"] if stage is None else {"zones": {project: {"hostnameStage": stage} for project in zones}}
    output = subprocess.check_output(command, input=json.dumps(values).encode())
    return {(obj["kind"], obj["metadata"]["name"]): obj["spec"] for obj in yq("[.]", data=output)}


current = render()
resources = render("off")
assert len(helm["valuesObject"]["zones"]) == 4
assert not any(kind == "Hostname" for kind, _ in resources)
stages = {stage: render(stage) for stage in ("attach", "managed")}
for item in helm["fileParameters"]:
    project = item["name"].removeprefix("projects.")
    zone = f"squarekr-{project}"
    host = yq(".route.hostnames[0]", CHART / item["path"])
    stage = helm["valuesObject"]["zones"][project]["hostnameStage"]
    expected = None if stage == "off" else stages[stage]["Hostname", zone]
    assert current.get(("Hostname", zone)) == expected
    template = resources["ExternalSecret", zone + "-origin"]["target"]["template"]
    assert template["engineVersion"] == "v2"
    assert template["data"]["viewerIP"] == "%%{User.IP}"
    assert not any(re.search(r"\bfail\b", t) for t in template["data"].values())
    origin = resources["Pullzone", zone]["forProvider"]["origin"]
    assert origin["verifySsl"] and origin["forwardHostHeader"] and not origin["followRedirects"]
    assert origin["urlSecretRef"] == {"name": zone + "-origin", "key": "url"} and "url" not in origin
    assert not resources["Shield", zone]["forProvider"]["waf"]["logHeaders"]
    assert re.fullmatch("[A-Za-z0-9 ]+", resources["RatelimitRule", zone]["forProvider"]["name"])
    block = resources["Edgerule", zone + "-host"]["forProvider"]
    assert block["actions"] == [{"type": "BlockRequest"}]
    assert block["triggers"][0] == {
        "type": "Url", "matchType": "MatchNone",
        "patterns": [f"https://{host}/*", f"http://{host}/.well-known/acme-challenge/*"],
    }
    headers = resources["Edgerule", zone + "-headers"]["forProvider"]
    assert headers["triggers"] == [{"type": "Url", "matchType": "MatchAny", "patterns": [f"https://{host}/*"]}]
    assert headers["actions"][0]["parameter2SecretRef"] == {"name": zone + "-origin", "key": "verify"}
    cache = resources["Edgerule", zone + "-cache"]["forProvider"]
    assert cache["actions"] == [{"type": "OverrideCacheTime", "parameter1": "0"}]
    if yq(".cloudfront.cache.enabled", CHART / item["path"]):
        triggers = cache["triggers"]
        assert cache["matchType"] == "MatchAny" and triggers[0]["matchType"] == "MatchNone"
        assert triggers[0]["patterns"] == [f"https://{host}/_next/static/*"]
        assert {t["parameter1"] for t in triggers if t["type"] == "RequestHeader"} == {"Authorization", "Cookie"}
    else:
        assert cache["triggers"] == [{"type": "Url", "matchType": "MatchAny", "patterns": ["*"]}]
        assert block["triggers"][1]["patterns"] == [f"https://{host}/_next/static/*"]
    for stage, rendered in stages.items():
        spec = rendered["Hostname", zone]
        managed = stage == "managed"
        assert spec["managementPolicies"] == (["Observe", "Create", "Update"] if managed else ["Observe", "Create"])
        assert spec["forProvider"]["name"] == host
        assert spec["forProvider"]["forceSsl"] is managed and spec["forProvider"]["tlsEnabled"] is managed
