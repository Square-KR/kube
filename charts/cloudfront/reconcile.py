"""기존 배포의 공개 정적 파일 캐시와 viewer-request 함수만 관리한다."""
import argparse
import json
from pathlib import Path

DISABLED = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
ALL_VIEWER = "216adef6-5c7f-47e4-b989-5492eafa07d3"
ORIGIN_CACHE_WITH_QUERY = "4cc15a8a-d715-48a4-82b8-cc0b614638fe"
STATIC = "/_next/static/*"
ROOT = Path(__file__).parent


def require(ok, message):
    if not ok:
        raise ValueError(message)


def viewer_code(sites):
    policies = {
        host: {
            "web": site["security"]["profile"] == "web",
            "blocked": sorted(ua.lower() for ua in site["security"]["blockedUserAgents"]),
            "cache": site["cache"]["enabled"],
        }
        for host, site in sites.items()
    }
    template = (ROOT / "viewer.js").read_text()
    code = template.replace("__POLICIES__", json.dumps(policies, sort_keys=True)).encode()
    require(len(code) <= 10240, "viewer function too large")
    return code


def static_behavior(default):
    # Host를 캐시 키에 포함한다. 인증 헤더와 쿠키는 정적 파일 원본에 전달하지 않는다.
    return {
        "PathPattern": STATIC,
        "TargetOriginId": default["TargetOriginId"],
        "ViewerProtocolPolicy": "redirect-to-https",
        "CachePolicyId": ORIGIN_CACHE_WITH_QUERY,
        "AllowedMethods": {"Quantity": 2, "Items": ["GET", "HEAD"],
                           "CachedMethods": {"Quantity": 2, "Items": ["GET", "HEAD"]}},
        "SmoothStreaming": False,
        "FieldLevelEncryptionId": "",
        "LambdaFunctionAssociations": {"Quantity": 0},
        "TrustedSigners": {"Enabled": False, "Quantity": 0},
        "TrustedKeyGroups": {"Enabled": False, "Quantity": 0},
        "Compress": True,
        "FunctionAssociations": default["FunctionAssociations"],
    }


def plan(cfg, domain, group):
    sites = group["sites"]
    require(set(cfg["Aliases"]["Items"]) == set(sites), "unexpected aliases")
    require(cfg["WebACLId"].endswith("/" + group["webACL"]), "unexpected web ACL")
    default = cfg["DefaultCacheBehavior"]
    require(default.get("CachePolicyId") == DISABLED and
            default.get("OriginRequestPolicyId") == ALL_VIEWER, "unsafe default behavior")
    associations = default["FunctionAssociations"]["Items"]
    require(len(associations) == 1 and associations[0]["EventType"] == "viewer-request"
            and associations[0]["FunctionARN"].endswith("/squarek8s-" + domain.replace(".", "-")),
            "unexpected viewer function")
    enabled = [host for host, site in sites.items() if site["cache"]["enabled"]]
    for host in enabled:
        require(host == domain and sites[host]["security"]["profile"] == "web" and
                sites[host]["cache"]["paths"] == [STATIC], "invalid cache scope")
    current = cfg["CacheBehaviors"].get("Items", [])
    require(all(item["PathPattern"] == STATIC for item in current), "unmanaged behavior")
    for item in current:
        require(not any(item.get(k, {}).get("Quantity") for k in
                        ["TrustedKeyGroups", "TrustedSigners", "LambdaFunctionAssociations"]),
                "unmanaged static restrictions")
    expected = [static_behavior(default)] if enabled else []
    if len(current) != len(expected):
        return expected
    if not expected:
        return None
    actual = current[0]
    for key, value in expected[0].items():
        if key == "AllowedMethods":
            methods = actual.get(key, {})
            if any(set(obj.get("Items", [])) != {"GET", "HEAD"}
                   for obj in [methods, methods.get("CachedMethods", {})]):
                return expected
        elif actual.get(key) != value:
            return expected
    if actual.get("OriginRequestPolicyId"):
        return expected
    return None


def check_function(cf, name, etag, sites):
    events = [(host, "/", 0) for host in sites] + [("invalid.example", "/", 403)]
    for host, site in sites.items():
        events.append((host, "/_next/static/test.js", 0 if site["security"]["profile"] == "web" else 404))
    for host, uri, expected in events:
        event = {"version": "1.0", "context": {"eventType": "viewer-request"},
                 "viewer": {"ip": "2001:db8::1"},
                 "request": {"method": "GET", "uri": uri, "querystring": {},
                             "headers": {"host": {"value": host},
                                         "cf-connecting-ip": {"value": "192.0.2.2"},
                                         "x-origin-verify": {"value": "untrusted"}},
                             "cookies": {"test": {"value": "sample"}}}}
        result = cf.test_function(Name=name, IfMatch=etag, Stage="DEVELOPMENT",
                                  EventObject=json.dumps(event).encode())["TestResult"]
        require(not result.get("FunctionErrorMessage"), "viewer function test failed")
        out = json.loads(result["FunctionOutput"])
        if expected:
            require(int(out["response"]["statusCode"]) == expected, "expected rejection")
        else:
            headers = out["request"]["headers"]
            require(headers["cf-connecting-ip"]["value"] == event["viewer"]["ip"] and
                    "x-origin-verify" not in headers, "invalid client IP")
            if uri != "/" and sites[host]["cache"]["enabled"]:
                require(not out["request"].get("cookies"), "static cookies forwarded")


def reconcile(cf, domain, group, dist_id, apply):
    name = "squarek8s-" + domain.replace(".", "-")
    response = cf.get_distribution(Id=dist_id)
    dist = response["Distribution"]
    cfg = dist["DistributionConfig"]
    require(cfg["Enabled"], "disabled distribution")
    desired = plan(cfg, domain, group)
    code = viewer_code(group["sites"])
    live = cf.get_function(Name=name, Stage="LIVE")["FunctionCode"].read()
    draft = cf.get_function(Name=name, Stage="DEVELOPMENT")
    current = draft["FunctionCode"].read()
    require(current in (live, code), "unpublished function changes")
    print(domain, dist["Status"], "function change", live != code, "cache change", desired is not None)
    if not apply or dist["Status"] != "Deployed":
        return
    if live != code:
        etag = draft["ETag"]
        if current != code:
            fn = cf.update_function(Name=name, IfMatch=etag, FunctionCode=code,
                                    FunctionConfig={"Runtime": "cloudfront-js-2.0", "Comment": name})
            etag = fn["ETag"]
        check_function(cf, name, etag, group["sites"])
        cf.publish_function(Name=name, IfMatch=etag)
        # 새 함수가 전파된 다음 주기에 캐시 동작을 연결한다.
        return
    if desired is not None:
        cfg["CacheBehaviors"] = {"Quantity": len(desired), "Items": desired}
        cf.update_distribution(Id=dist_id, IfMatch=response["ETag"], DistributionConfig=cfg)


def main():
    import boto3
    parser = argparse.ArgumentParser()
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--policy", type=Path, default=ROOT / "policies.json")
    args = parser.parse_args()
    cf = boto3.client("cloudfront", region_name="us-east-1")
    failures = []
    for domain, group in json.loads(args.policy.read_text()).items():
        try:
            reconcile(cf, domain, group, group["id"], args.apply)
        except Exception as exc:
            # AWS 요청과 오류 본문에 원본 전용 헤더가 포함될 수 있다.
            reason = getattr(exc, "response", {}).get("Error", {}).get("Code", type(exc).__name__)
            if type(exc) is ValueError:
                reason = str(exc)[:80]
            failures.append((domain, reason))
    if failures:
        raise SystemExit(str(failures))


if __name__ == "__main__":
    main()
