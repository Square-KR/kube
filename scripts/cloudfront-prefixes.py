#!/usr/bin/env python3
import ipaddress
import json
import urllib.request

with urllib.request.urlopen("https://ip-ranges.amazonaws.com/ip-ranges.json", timeout=20) as response:
    networks = {
        ipaddress.IPv4Network(entry["ip_prefix"])
        for entry in json.load(response)["prefixes"]
        if entry["service"] == "CLOUDFRONT_ORIGIN_FACING"
    }
if not 0 < len(networks) <= 120 or any(not net.is_global or not net.prefixlen for net in networks):
    raise SystemExit("CloudFront 원본 IPv4 대역과 OCI NSG 한도를 확인하세요.")
print(json.dumps([str(net) for net in sorted(networks)], indent=2))
