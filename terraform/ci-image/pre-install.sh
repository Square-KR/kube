#!/bin/bash
set -euo pipefail

# 공급자가 만든 설치 파일은 권한 제한을 마친 뒤에만 runner가 읽을 수 있게 한다.
chmod 0700 /install_runner.sh
usermod -G '' runner
if [[ -f /etc/sudoers.d/90-cloud-init-users ]]; then
  sed -i '/^runner[[:space:]]/d' /etc/sudoers.d/90-cloud-init-users
fi
visudo -c
iptables -I OUTPUT -d 169.254.169.254 -p tcp --dport 80 -m owner ! --uid-owner 0 -j REJECT
ip6tables -I OUTPUT -d fd00:c1::a9fe:a9fe -p tcp --dport 80 -m owner ! --uid-owner 0 -j REJECT
systemctl restart "user@$(id -u runner).service"
chown runner:runner /install_runner.sh
