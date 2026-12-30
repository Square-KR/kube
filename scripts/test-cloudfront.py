#!/usr/bin/env python3
from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "charts/cloudfront"))
import reconcile as edge


class PolicyTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.groups = json.load(sys.stdin)

    def setUp(self):
        self.domain = "sqr.kr"
        self.group = deepcopy(self.groups[self.domain])
        self.cfg = {
            "Aliases": {"Items": list(self.group["sites"])},
            "WebACLId": "example/" + self.group["webACL"],
            "DefaultCacheBehavior": {
                "CachePolicyId": edge.DISABLED,
                "OriginRequestPolicyId": edge.ALL_VIEWER,
                "TargetOriginId": "oke",
                "FunctionAssociations": {
                    "Items": [{
                        "EventType": "viewer-request",
                        "FunctionARN": "example/squarek8s-sqr-kr",
                    }],
                },
            },
            "CacheBehaviors": {"Quantity": 0},
        }

    def test_static_only_and_idempotent(self):
        self.group["sites"][self.domain]["cache"] = {"enabled": True, "paths": [edge.STATIC]}
        rules = edge.plan(self.cfg, self.domain, self.group)
        self.assertEqual([r["PathPattern"] for r in rules], ["/_next/static/*"])
        self.assertEqual(rules[0]["CachePolicyId"], edge.ORIGIN_CACHE_WITH_QUERY)
        self.assertEqual(rules[0]["FunctionAssociations"], self.cfg["DefaultCacheBehavior"]["FunctionAssociations"])
        self.assertNotIn("OriginRequestPolicyId", rules[0])
        self.assertIs(rules[0]["SmoothStreaming"], False)
        self.assertEqual(rules[0]["FieldLevelEncryptionId"], "")
        self.assertEqual(rules[0]["LambdaFunctionAssociations"], {"Quantity": 0})
        self.assertIs(rules[0]["TrustedSigners"]["Enabled"], False)
        self.cfg["CacheBehaviors"] = {"Quantity": 1, "Items": rules}
        self.assertIsNone(edge.plan(self.cfg, self.domain, self.group))
        self.group["sites"][self.domain]["cache"]["enabled"] = False
        self.assertEqual(edge.plan(self.cfg, self.domain, self.group), [])

    def test_reject_unmanaged_or_unsafe_changes(self):
        changes = (
            {"Aliases": {"Items": ["unknown"]}},
            {"WebACLId": "other"},
            {"CacheBehaviors": {"Items": [{"PathPattern": "*"}]}},
        )
        for change in changes:
            with self.subTest(change=change), self.assertRaises(ValueError):
                edge.plan({**self.cfg, **change}, self.domain, self.group)
        self.group["sites"]["domain-api.sqr.kr"]["cache"] = {"enabled": True, "paths": [edge.STATIC]}
        with self.assertRaises(ValueError):
            edge.plan(self.cfg, self.domain, self.group)

    def test_viewer(self):
        sites = self.group["sites"]
        sites["domain-api.sqr.kr"]["security"]["blockedUserAgents"] = []
        sites[self.domain]["security"]["blockedUserAgents"] = ["TestBot"]
        sites[self.domain]["cache"]["enabled"] = True
        script = edge.viewer_code(sites).decode() + """
const assert = require('node:assert/strict');
function call(host, uri, agent='testbot') {
    return handler({viewer: {ip:'2001:db8::1'}, request: {
        uri, cookies: {session: {value:'example'}}, headers: {
            host: {value:host}, 'user-agent': {value:agent},
            'cf-connecting-ip': {value:'192.0.2.1'}, 'x-origin-verify': {value:'example'},
            authorization: {value:'example'}
        }
    }});
}
assert.equal(call('unknown.kr','/').statusCode,403);
assert.equal(call('sqr.kr','/').statusCode,403);
assert.equal(call('domain-api.sqr.kr','/_next/static/app.js').statusCode,404);
const api = call('domain-api.sqr.kr','/api');
assert.deepEqual(api.headers['cf-connecting-ip'],{value:'2001:db8::1'});
assert.ok(!api.headers['x-origin-verify'] && api.cookies.session && api.headers.authorization);
const asset = call('sqr.kr','/_next/static/app.js','browser');
assert.deepEqual(asset.cookies,{});
assert.ok(!asset.headers.authorization);
"""
        subprocess.run(["node", "-"], input=script, text=True, check=True)


if __name__ == "__main__":
    unittest.main()
