#!/usr/bin/env python3
"""OKE NAT에서만 사용할 수 있는 기존 두 배포의 조정 권한을 준비한다."""
import argparse
import ipaddress
import json
from pathlib import Path

import boto3
import yaml


def permissions(group, nat, assets, write):
    scopes = {
        "waf": [
            ("webACL", ["wafv2:GetWebACL", "wafv2:GetLoggingConfiguration",
                        "wafv2:ListTagsForResource"], ["wafv2:UpdateWebACL"]),
        ],
        "distribution": [
            ("distribution", ["cloudfront:GetDistribution", "cloudfront:GetDistributionConfig"],
             ["cloudfront:UpdateDistribution"]),
            ("function", ["cloudfront:GetFunction", "cloudfront:DescribeFunction",
                          "cloudfront:TestFunction"],
             ["cloudfront:UpdateFunction", "cloudfront:PublishFunction"]),
        ],
    }
    statements = []
    for resource, read_actions, write_actions in scopes[group]:
        statements.append({
            "Effect": "Allow",
            "Condition": {"IpAddress": {"aws:SourceIp": nat + "/32"}},
            "Action": read_actions + (write_actions if write else []),
            "Resource": [asset[resource] for asset in assets],
        })
    return {"Version": "2012-10-17", "Statement": statements}


def provision(iam, ssm, group, policy):
    user = "squarek8s-cloudfront-" + group
    parameter = "/infrastructure/cloudfront/controllers/" + group
    try:
        iam.get_user(UserName=user)
        tags = iam.list_user_tags(UserName=user)["Tags"]
        if {"Key": "ManagedBy", "Value": "squarek8s-cloudfront"} not in tags:
            raise RuntimeError("unmanaged IAM identity")
    except iam.exceptions.NoSuchEntityException:
        iam.create_user(UserName=user, Tags=[{"Key": "ManagedBy", "Value": "squarek8s-cloudfront"}])
    iam.put_user_policy(UserName=user, PolicyName="reconcile", PolicyDocument=json.dumps(policy))
    if iam.list_access_keys(UserName=user)["AccessKeyMetadata"]:
        ssm.get_parameter(Name=parameter, WithDecryption=False)
        print(group, "updated policy, retained key")
        return
    key = iam.create_access_key(UserName=user)["AccessKey"]
    try:
        value = "[default]\naws_access_key_id = {}\naws_secret_access_key = {}\n".format(
            key["AccessKeyId"], key["SecretAccessKey"])
        ssm.put_parameter(Name=parameter, Type="SecureString", Value=value, Overwrite=False)
    except Exception:
        iam.delete_access_key(UserName=user, AccessKeyId=key["AccessKeyId"])
        raise
    print(group, "created credentials in SSM")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--nat", type=ipaddress.IPv4Address, required=True)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    if not args.nat.is_global:
        parser.error("expected the OKE NAT public IP")
    root = Path(__file__).resolve().parents[1]
    groups = yaml.safe_load((root / "charts/cloudfront/values.yaml").read_text())["distributions"]
    cf = boto3.client("cloudfront", region_name="us-east-1")
    iam = boto3.client("iam")
    ssm = boto3.client("ssm", region_name="ap-northeast-2")
    assets = []
    for domain, group in groups.items():
        dist = cf.get_distribution(Id=group["id"])["Distribution"]
        cfg = dist["DistributionConfig"]
        fn = cfg["DefaultCacheBehavior"]["FunctionAssociations"]["Items"][0]["FunctionARN"]
        if (not cfg["WebACLId"].endswith("/" + group["webACL"]) or
                set(cfg["Aliases"]["Items"]) != set(group["hosts"]) or
                not fn.endswith("/squarek8s-" + domain.replace(".", "-"))):
            raise RuntimeError("check distribution and web ACL mapping")
        assets.append({"distribution": dist["ARN"], "function": fn, "webACL": cfg["WebACLId"]})
    for group in ["waf", "distribution"]:
        policy = permissions(group, str(args.nat), assets, args.write)
        print(group, [(s["Action"], len(s["Resource"])) for s in policy["Statement"]])
        if args.apply:
            provision(iam, ssm, group, policy)


if __name__ == "__main__":
    main()
