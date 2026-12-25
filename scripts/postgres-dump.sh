#!/usr/bin/env bash
# DB 호스트에서 역할과 모든 서비스 DB를 덤프해 OCI Object Storage에 올린다.
set -euo pipefail
umask 077

bucket=squarek8s-postgres-dumps
stamp=$(date -u +%Y%m%dT%H%M%SZ)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 호스트에는 OBJECT_CREATE만 있다. --force가 없으면 CLI가 기존 객체를 먼저 조회하고,
# multipart 업로드는 OBJECT_OVERWRITE를 요구해서 둘 다 거부된다.
upload() {
  oci os object put --auth instance_principal --bucket-name "$bucket" \
    --file "$work/$1" --name "$stamp/$1" --force --no-multipart >/dev/null \
    && rm "$work/$1" && echo "uploaded $stamp/$1"
}

databases=$(psql -XAtc "SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate AND datname <> 'postgres'")
if [[ -z "$databases" ]]; then
  echo "no databases to dump" >&2
  exit 1
fi

failed=()
pg_dumpall --globals-only --no-role-passwords --file "$work/globals.sql" && upload globals.sql || failed+=(globals)
for db in $databases; do
  pg_dump -Fc -b -e plpgsql -N datadog --file "$work/$db.dump" "$db" && upload "$db.dump" || failed+=("$db")
done

if ((${#failed[@]})); then
  echo "failed: ${failed[*]}" >&2
  exit 1
fi
printf 'squarek8s.postgres.dump_success:1|c' >/dev/udp/127.0.0.1/8125
