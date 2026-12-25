#!/usr/bin/env bash
# DB 호스트에서 최신 정기 볼륨 백업의 나이(초)를 로컬 Datadog Agent로 보낸다.
set -euo pipefail

compartment=$(curl -fsS --max-time 5 -H 'Authorization: Bearer Oracle' \
  http://169.254.169.254/opc/v2/instance/compartmentId)
latest=$(oci bv backup list --auth instance_principal --compartment-id "$compartment" \
  --lifecycle-state AVAILABLE --all --raw-output \
  --query 'data[?"source-type"==`SCHEDULED`]."time-created" | max(@)')

# date는 빈 문자열을 오늘 0시로 해석하므로 백업이 없으면 여기서 멈춘다.
if [[ -z "$latest" || "$latest" == null ]]; then
  echo "no available scheduled backup" >&2
  exit 1
fi

age=$(($(date +%s) - $(date -d "$latest" +%s)))
echo "latest scheduled backup $latest, age ${age}s"
printf 'squarek8s.postgres.backup_age_seconds:%d|g' "$age" >/dev/udp/127.0.0.1/8125
