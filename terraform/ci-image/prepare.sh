#!/bin/bash
set -euo pipefail

[[ $EUID == 0 && $(dpkg --print-architecture) == amd64 ]]
grep -qx 'VERSION_CODENAME=noble' /etc/os-release
[[ ${NODE_SHA256:-} =~ ^[a-f0-9]{64}$ ]] || { echo 'Node.js 24.22.1 x64의 SHA-256이 필요합니다.' >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
cat > /etc/apt/sources.list.d/ubuntu.sources <<'EOF'
Types: deb
URIs: https://archive.ubuntu.com/ubuntu/
Suites: noble noble-updates noble-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
apt-get update
apt-get install -y ca-certificates curl git tar unzip xz-utils zstd openjdk-21-jdk-headless \
  dbus-user-session uidmap slirp4netns iptables libicu74 libkrb5-3
install -d -m 0755 /etc/apt/keyrings
curl -fsS https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod 0644 /etc/apt/keyrings/docker.asc
echo 'deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable' > /etc/apt/sources.list.d/docker.list
apt-get update
systemctl mask docker.service docker.socket containerd.service
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-ce-rootless-extras

archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
curl -fsS https://nodejs.org/dist/v24.22.1/node-v24.22.1-linux-x64.tar.xz -o "$archive"
echo "$NODE_SHA256  $archive" | sha256sum -c -
tar -xJf "$archive" --strip-components=1 -C /usr/local
npm install --global --ignore-scripts pnpm@12.15.0
npx --yes playwright@1.66.1 install-deps chromium firefox webkit

useradd -m -U -s /bin/bash runner
cd /home/runner
uid=$(id -u runner)
loginctl enable-linger runner
systemctl start "user@$uid.service"
as_runner() {
  runuser -u runner -- env XDG_RUNTIME_DIR="/run/user/$uid" "$@"
}
as_runner dockerd-rootless-setuptool.sh install
install -d -o runner -g runner -m 0700 /var/lib/github-runner/.docker/run
ln -s "/run/user/$uid/docker.sock" /var/lib/github-runner/.docker/run/docker.sock
as_runner docker -H unix:///var/lib/github-runner/.docker/run/docker.sock info --format '{{json .SecurityOptions}}' | grep name=rootless > /dev/null
as_runner docker buildx version
as_runner systemctl --user stop docker.service

# 빌더가 만든 데몬 식별자와 호스트 키를 복제하지 않는다.
rm -rf /home/runner/.local/share/docker /home/runner/.config/docker
rm -f /etc/ssh/ssh_host_* /root/.ssh/authorized_keys /home/ubuntu/.ssh/authorized_keys
cloud-init clean --logs --machine-id --seed
