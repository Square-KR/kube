#!/usr/bin/env python3
import argparse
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


def allocate_prefixes(prefixes, previous, *, check=False):
    groups = {group: set() for group in GROUPS}
    unassigned = prefixes.copy()
    for group, rules in groups.items():
        rules.update(ipaddress.IPv4Network(cidr) for cidr in previous.get(group, []))
        rules.intersection_update(unassigned)
        unassigned.difference_update(rules)

    for prefix in sorted(unassigned):
        group = min(GROUPS, key=lambda name: len(groups[name]))
        groups[group].add(prefix)

    if not check and any(len(rules) > RULES_PER_GROUP for rules in groups.values()):
        raise ValueError("Bunny 원본 IPv4 목록이 OCI NSG 네 개의 규칙 한도를 넘었습니다.")
    return {group: [str(prefix) for prefix in sorted(rules)] for group, rules in groups.items()}


def validate_snapshot(previous):
    if not isinstance(previous, dict) or set(previous) != set(GROUPS):
        raise ValueError("Bunny IPv4 스냅샷의 그룹 구성이 잘못됐습니다.")
    if not all(isinstance(v, list) and all(isinstance(cidr, str) for cidr in v) for v in previous.values()):
        raise ValueError("Bunny IPv4 스냅샷의 그룹 구성이 잘못됐습니다.")
    rules = [cidr for group in previous.values() for cidr in group]
    if not rules or len(set(rules)) != len(rules):
        raise ValueError("Bunny IPv4 스냅샷이 비었거나 중복 대역이 있습니다.")
    for cidr in rules:
        network = ipaddress.IPv4Network(cidr)
        endpoints = (network.network_address, network.broadcast_address)
        if str(network) != cidr or any(not ip.is_global or ip.is_multicast for ip in endpoints):
            raise ValueError("Bunny 스냅샷에 공인 유니캐스트 IPv4 CIDR이 아닌 값이 있습니다.")


def check_prefixes(previous, planned):
    current = {group: set(previous[group]) for group in GROUPS}
    target = {group: set(planned[group]) for group in GROUPS}
    old = set.union(*current.values())
    new = set.union(*target.values())

    limit = RULES_PER_GROUP * len(GROUPS)
    peaks = {group: len(current[group] | target[group]) for group in GROUPS}
    planned_over = len(new) > limit or any(len(group) > RULES_PER_GROUP for group in target.values())
    peak_over = max(peaks.values()) > RULES_PER_GROUP or sum(peaks.values()) > limit
    lines = [
        f"IPv4 CIDR 추가 {len(new - old)}개, 제거 {len(old - new)}개",
        "",
        "| NSG | 기존 | 예정 | 교체 중 최대 | 한도 |",
        "|---|---:|---:|---:|---:|",
    ]
    for group in GROUPS:
        lines.append(f"| {group} | {len(current[group])} | {len(target[group])} | {peaks[group]} | {RULES_PER_GROUP} |")
    lines.append(f"| 합계 | {len(old)} | {len(new)} | {sum(peaks.values())} | {limit} |")
    if len(new) > limit:
        lines.append("\n예정 대역이 전체 한도를 초과합니다. 현재 NSG 구성으로 적용할 수 없습니다.")
    elif planned_over:
        lines.append("\n예정 규칙이 NSG별 한도를 초과합니다. 그룹별 배분을 조정하세요.")
    elif peak_over:
        lines.append("\n교체 중 NSG 규칙 한도를 초과합니다. 폐기 대역을 먼저 제거할 수 있는지 확인하세요.")
    return {"alert": old != new or planned_over or peak_over, "report": "\n".join(lines)}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="스냅샷과 공식 목록의 차이와 교체 중 규칙 수를 검사한다.")
    args = parser.parse_args()
    try:
        previous = json.loads(SNAPSHOT.read_text()) if args.check or SNAPSHOT.exists() else {}
        if args.check:
            validate_snapshot(previous)
        groups = allocate_prefixes(fetch_prefixes(), previous, check=args.check)
        if args.check:
            print(json.dumps(check_prefixes(previous, groups), ensure_ascii=False))
        else:
            print(json.dumps(groups, indent=2))
    except (OSError, ValueError) as error:
        if args.check:
            raise SystemExit("Bunny IPv4 공식 목록이나 스냅샷을 확인할 수 없습니다.") from None
        raise SystemExit(str(error)) from error


if __name__ == "__main__":
    main()
