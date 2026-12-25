#!/bin/bash
# OKE 워커 user_data. OKE 기본 초기화를 실행한 뒤 이미지 정리 기준과 /var/log/messages 보존 정책을 설치한다.
# 실행 중인 노드에는 두 설정만 적용한다: sudo bash -s -- --settings-only < worker-init.sh

if [[ "${1:-}" != "--settings-only" ]]; then
  oke_init_script=$(curl --fail -m 5 -H "Authorization: Bearer Oracle" -L0 http://169.254.169.254/opc/v2/instance/metadata/oke_init_script)
  if [ $? -ne 0 ]; then
    oke_init_script=$(curl --fail -m 5 -g -H "Authorization: Bearer Oracle" -L0 http://[fd00:c1::a9fe:a9fe]/opc/v2/instance/metadata/oke_init_script)
  fi
  echo $oke_init_script | base64 --decode > /var/run/oke-init.sh
  bash /var/run/oke-init.sh
fi

set -euo pipefail

# 기본 rsyslog stanza는 주간 회전·무압축 4개 보존이라 30 GiB 루트에서 DiskPressure를 일으킨다.
sed -i '\#^/var/log/messages$#d' /etc/logrotate.d/rsyslog

cat > /etc/logrotate.d/messages <<'EOF'
/var/log/messages {
    daily
    maxsize 100M
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    dateext
    dateformat -%Y%m%d%H%M%S
    postrotate
        /usr/bin/systemctl -s HUP kill rsyslog.service >/dev/null 2>&1 || true
    endscript
}
EOF

mkdir -p /etc/systemd/system/logrotate.timer.d
cat > /etc/systemd/system/logrotate.timer.d/hourly.conf <<'EOF'
[Timer]
OnCalendar=
OnCalendar=hourly
AccuracySec=5m
EOF

logrotate -d /etc/logrotate.conf > /dev/null 2>&1 || {
  logrotate -d /etc/logrotate.conf
  exit 1
}

# kubelet 기본값은 사용률 85%에서 이미지를 지운다. 축출 기준(여유 15%)과 같아서 정리보다 DiskPressure가 먼저 날 수 있다.
# OKE가 kubelet-config.json을 직접 만들기 때문에 별도 디렉터리의 파일로 덮어쓴다.
mkdir -p /etc/kubernetes/kubelet.conf.d
cat > /etc/kubernetes/kubelet.conf.d/20-image-gc.conf <<'EOF'
apiVersion: kubelet.config.k8s.io/v1beta1
kind: KubeletConfiguration
imageGCHighThresholdPercent: 70
imageGCLowThresholdPercent: 60
EOF
cat > /etc/systemd/system/kubelet.service.d/20-config-dir.conf <<'EOF'
[Service]
Environment="KUBELET_EXTRA_ARGS=--config-dir=/etc/kubernetes/kubelet.conf.d"
EOF

systemctl daemon-reload
systemctl restart logrotate.timer kubelet.service
