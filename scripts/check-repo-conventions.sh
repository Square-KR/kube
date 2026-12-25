#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

failed=0
fail() {
  echo "FAIL: $*" >&2
  failed=1
}

tf_block() {
  awk -v start="resource \"$1\" \"$2\" {" '$0 == start { f = 1 } f { print } f && /^}/ { exit }' terraform/main.tf
}

for script in bootstrap.sh scripts/*.sh terraform/worker-init.sh terraform/ci-image/*.sh; do
  grep -Eq '^#!(/bin/bash|/usr/bin/env bash)$' < <(head -n 1 "$script") ||
    fail "$script: first line must be a bash shebang"
  grep -qx 'set -euo pipefail' "$script" ||
    fail "$script: missing 'set -euo pipefail' line"
done

oke_init_line=$(grep -n -m1 'bash /var/run/oke-init.sh' terraform/worker-init.sh | cut -d: -f1 || true)
strict_line=$(grep -n -m1 -x 'set -euo pipefail' terraform/worker-init.sh | cut -d: -f1 || true)
if [[ -z "$oke_init_line" ]]; then
  fail "terraform/worker-init.sh: OKE init 'bash /var/run/oke-init.sh' not found"
elif [[ -n "$strict_line" ]] && ((oke_init_line > strict_line)); then
  fail "terraform/worker-init.sh: OKE init (line $oke_init_line) must run before 'set -euo pipefail' (line $strict_line). OKE init checks \$? to retry the metadata fetch over IPv6, so -e would stop the node from joining"
fi

bastion=$(tf_block oci_core_instance bastion)
grep -Eq 'ignore_changes *= *\[.*source_details\[0\]\.source_id' <<<"$bastion" ||
  fail "terraform/main.tf: bastion lifecycle must ignore_changes source_details[0].source_id"
grep -Eq 'private_ip *= *"10\.20\.0\.45"' <<<"$bastion" ||
  fail "terraform/main.tf: bastion private_ip must be 10.20.0.45"
grep -Eq '^ *prevent_destroy *= *true$' < <(tf_block oci_core_volume postgres) ||
  fail "terraform/main.tf: oci_core_volume.postgres must set prevent_destroy = true"
if grep -n '5432' terraform/*.tf >&2; then
  fail "terraform: port 5432 must not appear in .tf files"
fi
public_sl=$(tf_block oci_core_security_list public)
[[ -n "$public_sl" ]] || fail "terraform/main.tf: oci_core_security_list.public not found"
if grep -nwE '80|443' <<<"$public_sl" >&2; then
  fail "terraform/main.tf: oci_core_security_list.public must not open 80 or 443"
fi

exit "$failed"
