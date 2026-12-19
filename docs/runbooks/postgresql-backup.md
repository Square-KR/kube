# PostgreSQL 백업과 복원

마지막 검증일은 2026-11-19이고, 검증한 대상은 볼륨 백업 정책과 별도 볼륨으로 복원한 백업 내용이다. 운영 볼륨 교체 복원은 미검증이다.

## 절차

### 1. 백업 내용 검증

운영 볼륨을 건드리지 않고 백업을 별도 볼륨으로 복원해 임시 인스턴스로 확인한다. 이 단계를 수행한 기록은 [PostgreSQL 볼륨 백업 복원 시험 기록](../incidents/2026-11-19-postgresql-restore-test.md)에 있다.

기본 프로필은 `NotAuthorizedOrNotFound`를 반환한다. OCI CLI는 Terraform과 같은 `--profile k8s-tf`로 실행한다.

```bash
cd terraform
OCI=(--profile k8s-tf --region ap-seoul-1)
COMP=$(terraform state show oci_core_volume.postgres | awk '$1 == "compartment_id" {gsub(/"/, "", $3); print $3}')
VOL=$(terraform state show oci_core_volume.postgres | awk '$1 == "id" {gsub(/"/, "", $3); print $3}')
INST=$(terraform state show oci_core_instance.bastion | awk '$1 == "id" {gsub(/"/, "", $3); print $3}')
AD=$(terraform state show oci_core_volume.postgres | awk '$1 == "availability_domain" {gsub(/"/, "", $3); print $3}')

oci bv backup list "${OCI[@]}" --compartment-id "$COMP" --volume-id "$VOL" --output table \
  --query 'data[].{id:id,state:"lifecycle-state",created:"time-created",expires:"expiration-time"}'
BACKUP=<복원할 백업 OCID>

TEST_VOL=$(oci bv volume create "${OCI[@]}" --compartment-id "$COMP" --availability-domain "$AD" \
  --volume-backup-id "$BACKUP" --display-name squarek8s-postgres-restore-test \
  --wait-for-state AVAILABLE --query data.id --raw-output)
ATTACH=$(oci compute volume-attachment attach "${OCI[@]}" --instance-id "$INST" --volume-id "$TEST_VOL" \
  --type paravirtualized --wait-for-state ATTACHED --query data.id --raw-output)
```

복원 볼륨은 운영 볼륨과 ext4 UUID가 같다. 그래서 복원 볼륨은 UUID가 아니라 장치 경로로 마운트한다. 복원 볼륨을 `/etc/fstab`에 넣지 않는다. DB 호스트에서 `lsblk`로 새 디스크의 장치 이름을 확인하고 마운트한다.

```bash
lsblk -o NAME,SIZE,MOUNTPOINT,UUID
sudo mkdir -p /mnt/pgrestore
sudo mount -o noatime /dev/sdc /mnt/pgrestore
```

스냅샷의 `postmaster.pid`는 운영 postmaster PID를 가리켜 임시 인스턴스가 시작을 거부한다. 복원 볼륨 쪽 `postmaster.pid`만 지운다. Ubuntu 패키지는 설정을 `/etc/postgresql`에 둔다. 그래서 임시 설정 파일을 따로 만든다. 임시 인스턴스는 Unix 소켓 전용 포트 `5433`으로 띄운다.

```bash
D=/mnt/pgrestore/16/main
sudo rm "$D/postmaster.pid"
sudo install -d -o postgres -g postgres -m 700 /tmp/pgrestore-conf /tmp/pgrestore-sock
sudo -u postgres tee /tmp/pgrestore-conf/postgresql.conf >/dev/null <<'EOF'
port = 5433
listen_addresses = ''
unix_socket_directories = '/tmp/pgrestore-sock'
hba_file = '/tmp/pgrestore-conf/pg_hba.conf'
ident_file = '/tmp/pgrestore-conf/pg_ident.conf'
shared_buffers = 128MB
max_connections = 10
EOF
echo 'local all postgres peer' | sudo -u postgres tee /tmp/pgrestore-conf/pg_hba.conf >/dev/null
sudo -u postgres touch /tmp/pgrestore-conf/pg_ident.conf
sudo -u postgres /usr/lib/postgresql/16/bin/pg_ctl -D "$D" \
  -o '-c config_file=/tmp/pgrestore-conf/postgresql.conf' -l /tmp/pgrestore-conf/server.log -w start
```

`server.log`에서 `automatic recovery in progress` 뒤 `ready to accept connections`를 확인한다. `invalid record length ... got 0`은 복구가 WAL 끝에 이른 상태를 뜻한다.

임시 인스턴스에는 `psql -h /tmp/pgrestore-sock -p 5433`으로 접속한다. 다음 항목을 확인한다.

- DB별 테이블 목록과 행 수를 운영과 비교한다. 운영보다 적은 행은 백업 시각 이후의 변경과 맞는지 타임스탬프로 확인한다.
- `pg_dump -Fc`로 전체를 읽는다.
- `amcheck`의 `bt_index_check(oid, true)`로 btree 인덱스를 검사한다.

DB 호스트에서 임시 인스턴스를 멈추고 복원 볼륨을 해제한다.

```bash
sudo -u postgres /usr/lib/postgresql/16/bin/pg_ctl -D /mnt/pgrestore/16/main -m fast -w stop
sudo umount /mnt/pgrestore && sudo rmdir /mnt/pgrestore
sudo rm -rf /tmp/pgrestore-conf /tmp/pgrestore-sock
```

시험 볼륨을 분리하고 삭제한다.

```bash
oci compute volume-attachment detach "${OCI[@]}" --volume-attachment-id "$ATTACH" --force --wait-for-state DETACHED
oci bv volume delete "${OCI[@]}" --volume-id "$TEST_VOL" --force --wait-for-state TERMINATED
```

### 2. 논리 백업

DB 하나만 되돌리거나 인프라를 제거하기 전에는 `pg_dump`로 수동 백업한다.

```bash
sudo -u postgres pg_dump -Fc square_notification > square_notification.dump
```

백업 파일을 인스턴스 밖의 안전한 저장소로 옮긴다. 복원할 때는 [서비스 DB 추가 런북](postgresql-service-db.md)으로 새 DB와 역할을 먼저 만든다. 그다음 덤프를 복원한다.

```bash
sudo -u postgres pg_restore --clean --if-exists --no-owner \
  --role=notification_backend -d square_notification square_notification.dump
```

복원 후 시퀀스, 테이블 소유자, 애플리케이션 readiness를 확인한다.

### 3. 운영 볼륨 복원

운영 볼륨 교체 절차는 미검증이다. 볼륨을 바꾸는 동안 PostgreSQL을 멈춘다.

1. OCI 콘솔이나 OCI CLI로 볼륨 백업에서 새 볼륨을 만든다.
2. PostgreSQL을 멈춘다.
3. 새 볼륨을 기존 볼륨 대신 `/var/lib/postgresql`에 마운트한다.
4. Terraform state의 `oci_core_volume.postgres`를 새 볼륨에 맞춘다. 볼륨을 바꾸면 state가 실제 볼륨과 어긋난다.

## 관련 문서

- [백업과 복구](../backup-and-recovery.md)
- [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리 기록](../incidents/2026-11-19-gitops-drift-and-node-cpu.md)은 Datadog 호스트 Agent 이전과 볼륨 백업 정책 도입을 다룬다.
- [PostgreSQL 볼륨 백업 복원 시험 기록](../incidents/2026-11-19-postgresql-restore-test.md)은 정기 백업을 별도 볼륨으로 복원해 검증한 작업을 다룬다.
