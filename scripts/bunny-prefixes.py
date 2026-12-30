#!/usr/bin/env python3
import ipaddress
import json
from pathlib import Path
import urllib.request


FEED = "https://api.bunny.net/system/edgeserverlist"
SNAPSHOT = Path(__file__).resolve().parents[1] / "terraform/bunny-origin-ipv4.json"
GROUPS = ("1", "2", "3", "4")
RULES_PER_GROUP = 120


def fetch_prefixes():
    with urllib.request.urlopen(FEED, timeout=20) as response:
        entries = json.load(response)
    if not isinstance(entries, list) or not entries or not all(isinstance(entry, str) for entry in entries):
        raise ValueError("Bunny 원본 IPv4 주소 목록이 비었거나 형식이 잘못됐습니다.")

    addresses = [ipaddress.IPv4Address(entry) for entry in entries]
    if any(not address.is_global or address.is_multicast for address in addresses):
        raise ValueError("Bunny 원본 목록에 공인 유니캐스트 IPv4가 아닌 주소가 있습니다.")
    return set(ipaddress.collapse_addresses(addresses))


def allocate_prefixes(prefixes, previous):
    groups = {group: set() for group in GROUPS}
    unassigned = prefixes.copy()
    for group, rules in groups.items():
        rules.update(ipaddress.IPv4Network(cidr) for cidr in previous.get(group, []))
        rules.intersection_update(unassigned)
        unassigned.difference_update(rules)

    for prefix in sorted(unassigned):
        group = min(GROUPS, key=lambda name: len(groups[name]))
        groups[group].add(prefix)

    if any(len(rules) > RULES_PER_GROUP for rules in groups.values()):
        raise ValueError("Bunny 원본 IPv4 목록이 OCI NSG 네 개의 규칙 한도를 넘었습니다.")
    return {group: [str(prefix) for prefix in sorted(rules)] for group, rules in groups.items()}


def main():
    try:
        previous = json.loads(SNAPSHOT.read_text()) if SNAPSHOT.exists() else {}
        groups = allocate_prefixes(fetch_prefixes(), previous)
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from error
    print(json.dumps(groups, indent=2))


if __name__ == "__main__":
    main()
