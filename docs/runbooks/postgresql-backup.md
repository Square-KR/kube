# PostgreSQL 백업과 복원

마지막 검증일은 2026-12-25이고, 검증한 대상은 볼륨 백업 정책, 별도 볼륨으로 복원한 백업 내용, 서비스 DB 하나를 되돌리는 DB 단계, 매시간 덤프로 빈 서버에 모든 DB를 복원하는 단계, 운영 데이터 디렉터리를 바꾸고 되돌리는 단계다. 볼륨을 잃은 경우와 새 호스트의 설치 단계는 미검증이다.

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
sudo rm -f "$D/postmaster.pid"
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

DB 호스트가 매시간 모든 서비스 DB를 덤프해 `squarek8s-postgres-dumps` 버킷에 30일 보관한다. 설정은 [PostgreSQL 설치 런북](postgresql-install.md#11-매시간-덤프)에 있다. 볼륨 백업보다 최근 데이터가 필요하면 이 덤프를 쓴다. 그날의 덤프 목록을 보고 시각을 고른다. 시각은 UTC다. 사고가 나기 전이면서 이번 복원으로 디렉터리나 DB 이름을 바꾸기 전에 만든 덤프만 고른다. 덤프는 복원하는 동안에도 매시간 생기므로, 그 뒤의 덤프에는 되돌린 옛 데이터가 들어 있다.

```bash
cd terraform
OS=(--profile k8s-tf --region ap-seoul-1 --bucket-name squarek8s-postgres-dumps)
oci os object list "${OS[@]}" --all --prefix <YYYYMMDD> --query 'data[].{name:name,size:size}' --output table
```

고른 덤프를 노트북에 저장하지 않고 DB 호스트의 홈 디렉터리로 바로 보낸다.

```bash
oci os object get "${OS[@]}" --name <시각>/<db>.dump --file - \
  | ssh -i ~/.ssh/squarek8s ubuntu@$(terraform output -raw bastion_public_ip) 'umask 077; cat > <db>.dump'
```

인프라를 제거하기 전에는 모든 서비스 DB를 `pg_dump`로 백업한다. 대상 DB는 PostgreSQL에서 직접 조회한다.

```bash
for db in $(sudo -u postgres psql -XAtc "SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate AND datname <> 'postgres'"); do
  sudo -u postgres pg_dump -Fc -b -e plpgsql -N datadog "$db" > "$db.dump" || { echo "$db 덤프 실패"; break; }
done
ls -l ./*.dump
```

`-e plpgsql`은 `pg_stat_statements`를, `-N datadog`은 모니터링 함수를 뺀다. 서비스 역할은 두 객체를 만들 수 없어서 덤프에 있으면 복원이 실패한다. `-b`가 없으면 `-e` 때문에 large object가 오류 없이 빠진다. `plpgsql`과 `pg_stat_statements` 외의 확장을 쓰는 DB는 그 확장도 `-e`로 추가한다.

백업 파일을 인스턴스 밖의 안전한 저장소로 옮긴다.

백업 파일을 복원할 때는 [서비스 DB 하나 되돌리기](#3-서비스-db-하나-되돌리기)를 따르되 임시 인스턴스를 띄우지 않는다. 그 절의 2단계와 9단계, 5단계의 임시 인스턴스 비교는 건너뛰고, 끝나면 호스트의 백업 파일을 지운다. 3단계에서는 다음 명령을 실행한다. `postgres` 사용자는 `/home/ubuntu`를 읽을 수 없으므로 파일을 표준 입력으로 넘긴다. `cat`으로 넘기면 복원이 성공해도 `SIGPIPE` 때문에 실패로 끝난다.

```bash
sudo -u postgres psql -c 'CREATE DATABASE <db>_restore OWNER <role>' \
  && sudo -u postgres pg_restore --exit-on-error --single-transaction --no-owner --role=<role> -d <db>_restore < <db>.dump \
  && sudo -u postgres vacuumdb --analyze-only -d <db>_restore \
  && echo '<db>_restore 복원 완료'
```

덤프에는 `plpgsql` 외의 확장이 들어가지 않는다. 확장이 없다는 오류로 복원이 실패하면 `<db>_restore`에 그 확장을 만들고 `pg_restore`부터 다시 실행한다.

#### 새 호스트에 복원

DB 호스트와 볼륨을 모두 잃었을 때 매시간 덤프로 모든 DB를 복원한다. 덤프 이후의 쓰기는 되찾을 수 없다. 새 호스트에서 전체 덤프를 복원하는 절차는 미검증이다.

1. DB 접속을 확인할 때까지 부트스트랩을 보류한다. 기존 클러스터에서는 [서비스 DB 하나 되돌리기](#3-서비스-db-하나-되돌리기)의 1단계대로 서비스 앱을 모두 멈춘다.
2. 새 호스트와 빈 볼륨이 없으면 `terraform plan`을 확인하고 apply해 만든다. 그다음 [PostgreSQL 설치 런북](postgresql-install.md)의 1단계부터 5단계까지 수행한다. 6단계는 다음 단계의 `globals.sql`이 대신한다. 서비스 DB를 미리 만들면 이름을 바꿀 수 없다.
3. 같은 시각의 `globals.sql`과 [모든 애플리케이션 DB](../../README.md#postgresql-적용-구성)의 `<db>.dump`를 호스트로 보낸다. 과거 백업을 쓸 때는 실행 전에 `globals.sql`에서 폐기한 역할의 SQL 문을 지운다. 아래 명령으로 역할을 만든다. `postgres` 역할이 이미 있다는 오류만 나와야 한다.

   ```bash
   sudo -u postgres psql < globals.sql
   ```

4. `globals.sql`에는 비밀번호가 없다. `sudo -u postgres psql`에서 역할별로 `\password <role>`을 실행한다. 서비스 역할에는 SSM의 기존 값을 넣는다. `square_datadog`에는 SSM의 `/infrastructure/datadog/postgresql-password` 값을 넣는다. `square_admin`에는 macOS 키체인의 값을 넣는다.
5. DB마다 위의 `pg_restore` 명령으로 `<db>_restore`를 만든다. 이어서 [서비스 DB 하나 되돌리기](#3-서비스-db-하나-되돌리기)의 4단계를 수행한다.
6. 운영 서비스의 `<db>_restore`에서 [서비스별 재개 준비](#서비스별-재개-준비)를 수행한다. 이전 DB를 잃었으므로 `_broken` DB에서 옮길 행은 없다.
7. DB마다 이름을 바꾼다.

   ```bash
   sudo -u postgres psql -c 'ALTER DATABASE <db>_restore RENAME TO <db>'
   ```

8. 설치 런북의 7단계를 `postgres` DB에서만 수행하고 8단계로 Tailscale을 준비한다. 7단계의 `CREATE ROLE`, `\password`, `GRANT pg_monitor`는 건너뛴다. DB 접속, 역할과 SSM 설정을 확인한다.
9. 호스트의 덤프 파일을 지운다. 새 클러스터는 [GitOps 부트스트랩](new-cluster.md#4-gitops-부트스트랩)으로 이어간다. 기존 클러스터에서는 서비스를 하나씩 열고 readiness와 읽기, 쓰기를 확인한 뒤 설치 런북의 9단계부터 수행한다.

### 3. 서비스 DB 하나 되돌리기

다른 서비스 DB를 멈추지 않고 DB 하나만 볼륨 백업 시각으로 되돌린다. 더 최근 시각이 필요하면 [매시간 덤프](#2-논리-백업)를 쓴다. 백업 시각 이후의 쓰기는 새 DB에 없다. 이전 DB는 `<db>_broken_<시각>`으로 남는다.

서비스를 먼저 멈춘다. 네 서비스는 기동할 때 마이그레이션을 실행하고, `potato-diary`와 `domain-backend`는 DB에 저장된 예약 작업을 이어서 처리한다. 서비스를 켠 채 되돌리면 지금 쓰는 사진을 지우거나 이미 처리한 작업을 다시 실행한다.

1. `projects/<service>/prod/values.yaml`에 `replicas: 0`을 커밋한다. 배포가 원인이면 `image.version`도 백업 시각 이전 값으로 되돌린다. `kubectl -n prod get pods -l app.kubernetes.io/instance=<service>`에 파드가 없는지 확인한다. 봇이 새 이미지를 커밋하지 않도록, 서비스를 다시 열 때까지 서비스 저장소에 머지하지 않는다.
2. [백업 내용 검증](#1-백업-내용-검증)의 임시 인스턴스 기동까지 수행한다.
3. 새 DB를 만들고 임시 인스턴스의 데이터를 바로 복원한다.

   ```bash
   set -o pipefail
   sudo -u postgres psql -c 'CREATE DATABASE <db>_restore OWNER <role>' \
     && sudo -u postgres pg_dump -h /tmp/pgrestore-sock -p 5433 -Fc -b -e plpgsql -N datadog <db> \
     | sudo -u postgres pg_restore --exit-on-error --single-transaction --no-owner --role=<role> -d <db>_restore \
     && sudo -u postgres vacuumdb --analyze-only -d <db>_restore \
     && echo '<db>_restore 복원 완료'
   ```

   `복원 완료`가 나오지 않으면 `<db>_restore`가 비어 있을 수 있다. 다음 단계로 가지 않고 `<db>_restore`를 지운 뒤 원인을 찾는다. 덤프에는 쿼리 계획에 쓰는 통계가 들어가지 않아 `vacuumdb`로 다시 만든다.

4. `<db>_restore`에서 [Datadog DBM 역할](postgresql-install.md#7-datadog-dbm-역할) 단계의 SQL을 실행한다. 이때 `CREATE ROLE`, `\password`, `GRANT pg_monitor`는 건너뛴다.
5. 임시 인스턴스와 행 수를 비교한다. 덤프에는 DB 접속 권한과 `ALTER DATABASE ... SET` 설정이 들어가지 않는다. `sudo -u postgres psql -c '\l <db>*'`에서 소유자와 접속 권한이 이전 DB와 같은지 확인한다. `square_notification`은 이전 DB에만 권한이 보이지만 기본 권한과 범위가 같다. 이 DB의 `TimeZone=UTC` 설정도 서버 기본값과 같아 옮기지 않는다.
6. [서비스별 재개 준비](#서비스별-재개-준비)를 `<db>_restore`에서 마친다.
7. `sudo -u postgres psql -d postgres -v ON_ERROR_STOP=1`에서 이름을 바꾼다. `<시각>`은 `202612251200` 형식으로 쓴다.

   ```sql
   SELECT pg_terminate_backend(pid) FROM pg_stat_activity
     WHERE datname IN ('<db>', '<db>_restore') AND usename = 'square_datadog';
   BEGIN;
   ALTER DATABASE <db> RENAME TO <db>_broken_<시각>;
   ALTER DATABASE <db>_restore RENAME TO <db>;
   COMMIT;
   ```

8. `replicas`를 원래 값으로 커밋한다. 서비스의 readiness와 읽기, 쓰기를 확인한다.
9. [백업 내용 검증](#1-백업-내용-검증)의 임시 인스턴스 정리와 시험 볼륨 삭제를 수행한다.

막히면 상태를 보고 다음과 같이 이어간다.

| 막힌 곳 | 상태 | 할 일 |
|---|---|---|
| `<db>_restore`가 이미 있다 | 끝나지 않은 이전 시도가 남긴 DB다 | 내용을 확인하고 지운 뒤 3단계부터 다시 한다 |
| 이름을 바꿀 때 `is being accessed by other users`가 나온다 | 두 DB의 이름이 그대로다 | `pg_stat_activity`에서 남은 접속을 찾아 없앤 뒤 7단계를 다시 한다 |
| 되돌린 DB의 데이터가 맞지 않다 | `<db>_broken_<시각>`에 이전 데이터가 있다 | 매시간 덤프로 되돌렸으면 다른 덤프를 받아 1단계부터 다시 한다. 볼륨 백업으로 되돌렸으면 9단계로 임시 인스턴스와 시험 볼륨을 정리하고 다른 백업으로 1단계부터 다시 한다. 정리하지 않으면 이전 백업을 다시 복사한다. 사고 직전 데이터는 처음 만든 `_broken` DB에만 있다. 탈퇴, 삭제, 작업 상태는 그 DB에서 찾는다. 서비스를 다시 연 적이 있으면 그 뒤의 탈퇴와 삭제는 나중에 만든 `_broken` DB에서도 찾는다 |

#### 서비스별 재개 준비

백업 뒤에 처리한 탈퇴와 삭제가 되돌아간다. 이름을 바꾸기 전에 이전 DB에서 백업 시각 이후의 탈퇴와 삭제를 찾아 `<db>_restore`에 다시 적용한다. 로그아웃한 세션도 되살아난다. 침해 사고면 그 서비스의 세션을 모두 지운다.

| DB | 재개 전에 할 일 |
|---|---|
| `potato_diary` | 아래 SQL로 삭제 시각을 7일 뒤로 미루고 남은 푸시 발송을 지운다. 7일 안에 `_broken` DB에서 필요한 행을 옮긴다 |
| `domain_prod` | 아래 SQL로 모든 작업과 주문을 정지한다. 서비스를 연 뒤 결제사와 LETO의 기록을 대조한다. 그다음 `_broken` DB에서 켜져 있던 작업과 주문 유형을 `DELETE /admin/jobs/{jobName}/pause`와 `DELETE /admin/orders/controls/{orderType}/pause`로 하나씩 재개한다 |
| `honami` | `replicas`를 1로만 되돌린다. 학교 계정 수집기가 프로세스 메모리에 상태를 둔다 |
| `square_notification` | 없음. DB의 대기 건을 다시 보내는 작업이 없다 |

`potato_diary`에서 실행한다.

```sql
UPDATE uploads SET delete_after = now() + interval '7 days' WHERE delete_after < now() + interval '7 days';
UPDATE "user" SET deleted_at = now() - interval '23 days' WHERE deleted_at < now() - interval '23 days';
UPDATE diaries SET deleted_at = now() - interval '23 days' WHERE deleted_at < now() - interval '23 days';
DELETE FROM pgboss.job WHERE name = 'push.send' AND state IN ('created', 'retry', 'active');
```

`domain_prod`에서 실행한다. 먼저 이미 정지돼 있던 작업과 주문 유형을 적어 둔다. 재개할 때는 `_broken` DB가 있으면 그 DB의 상태를 따르고, 없으면 적어 둔 항목만 정지한 채로 둔다.

```sql
SELECT job_name FROM job_controls WHERE paused;
SELECT * FROM order_types;
```

이어서 모두 정지한다. 작업 이름은 `domain-backend` 저장소의 `ControllableJob` 구현과 같아야 한다.

```sql
INSERT INTO job_controls (job_name, paused, updated_at)
SELECT name, true, now() FROM unnest(ARRAY[
  'contact.recover-deletion', 'domain.dns-zone-provision', 'domain.leto-event-poll',
  'domain.recover-contacts', 'domain.resource-alert', 'domain.resource-cleanup',
  'domain.resource-monitor', 'domain.transfer-reconcile', 'notice.send',
  'order.domain-registration', 'order.domain-renewal', 'order.domain-transfer-in',
  'order.expiration', 'order.payment-refund', 'user.withdrawal-cleanup'
]) AS name
ON CONFLICT (job_name) DO UPDATE SET paused = true, updated_at = now();
UPDATE order_types SET paused = true, updated_at = now();
```

서비스를 열기 직전에, 이름을 바꾼 뒤의 운영 DB에서 다시 확인한다. 값이 다르면 다른 사본에 SQL을 실행한 것이므로 서비스를 열지 않는다.

`potato_diary`에서는 `overdue`가 0이어야 한다. 재개 준비 SQL을 실행한 지 하루가 지나도 0이 아니다. 그때는 이 DB에서 재개 준비 SQL을 다시 실행하고 확인한다.

```sql
SELECT (SELECT count(*) FROM uploads WHERE delete_after < now() + interval '6 days')
     + (SELECT count(*) FROM "user" WHERE deleted_at < now() - interval '24 days')
     + (SELECT count(*) FROM diaries WHERE deleted_at < now() - interval '24 days')
     + (SELECT count(*) FROM pgboss.job WHERE name = 'push.send' AND state IN ('created', 'retry', 'active')) AS overdue;
```

`domain_prod`에서는 `paused_jobs`가 15이고 `open_order_types`가 0이어야 한다.

```sql
SELECT (SELECT count(*) FROM job_controls WHERE paused) AS paused_jobs,
       (SELECT count(*) FROM order_types WHERE NOT paused) AS open_order_types;
```

### 4. 운영 볼륨 복원

모든 서비스 DB를 볼륨 백업 시각으로 되돌린다. 운영 볼륨은 그대로 두고 데이터 디렉터리만 바꾼다. 이 절차를 수행한 기록과 걸린 시간은 [모든 서비스 DB를 되돌리는 절차 시험](../incidents/2026-12-25-postgresql-full-restore-test.md)에 있다. DB 하나만 문제이면 [서비스 DB 하나 되돌리기](#3-서비스-db-하나-되돌리기)를 따른다.

운영 볼륨을 복원하거나 잃은 볼륨을 교체하기 전에 `sudo systemctl stop postgres-dump.timer`를 실행한다. 실행 중인 덤프가 끝날 때까지 기다린 뒤 `systemctl is-active postgres-dump.service`의 결과가 `inactive` 또는 `failed`인지 확인한다. 복원을 취소하고 기존 DB가 정상으로 돌아오면 `sudo systemctl start postgres-dump.timer`를 실행한다.

1. [서비스 DB 하나 되돌리기](#3-서비스-db-하나-되돌리기)의 1단계대로 서비스 앱을 모두 멈춘다. PostgreSQL이 켜지면 서비스가 1초 안에 쓰기 시작하므로, 하나라도 켜져 있으면 되돌릴 수 없는 쓰기가 생긴다.
2. [백업 내용 검증](#1-백업-내용-검증)으로 백업을 임시 인스턴스에 띄워 확인한다. 검사에 쓴 `amcheck` 확장은 지운다. 임시 인스턴스만 멈추고 볼륨은 마운트해 둔다.

   ```bash
   sudo -u postgres /usr/lib/postgresql/16/bin/pg_ctl -D /mnt/pgrestore/16/main -m fast -w stop \
     && sudo -u postgres /usr/lib/postgresql/16/bin/pg_checksums --check -D /mnt/pgrestore/16/main
   ```

3. 데이터 디렉터리를 바꾼다. `<시각>`은 `202612251200` 형식으로 쓴다. `mv -T`는 같은 이름의 디렉터리가 이미 있으면 그 안으로 옮기지 않고 멈춘다. 시도할 때마다 새 `<시각>`을 쓰고, 되돌릴 때는 그 시도의 `<시각>`을 쓴다.

   ```bash
   cd /var/lib/postgresql/16 \
     && sudo systemctl stop postgresql@16-main \
     && sudo rm -rf main.new \
     && sudo cp -a /mnt/pgrestore/16/main main.new \
     && sync \
     && sudo mv -T main main.old_<시각> \
     && sudo mv -T main.new main \
     && sudo systemctl start postgresql@16-main \
     && pg_isready \
     && echo '교체 완료'
   ```

4. 모든 DB의 행 수와 최근 행의 시각을 확인한다. 데이터가 맞지 않으면 이전 디렉터리로 되돌린다. 서비스를 연 뒤에는 되돌리지 않는다. 그 뒤의 쓰기가 사라지기 때문이다. 다른 백업을 시도할 때는 되돌린 다음 [백업 내용 검증](#1-백업-내용-검증)의 볼륨 마운트 해제와 시험 볼륨 삭제를 마치고 2단계부터 다시 한다.

   ```bash
   cd /var/lib/postgresql/16 \
     && sudo systemctl stop postgresql@16-main \
     && sudo mv -T main main.failed_<시각> \
     && sudo mv -T main.old_<시각> main \
     && sudo systemctl start postgresql@16-main \
     && pg_isready \
     && echo '되돌리기 완료'
   ```

   데이터가 맞으면 복원한 DB와 역할을 [폐기 기록](https://github.com/Square-KR/kube/pull/69)과 대조한다. 폐기가 확인된 DB와 전용 역할만 이 순서로 삭제한다.

5. 애플리케이션 DB마다 다음 방법 중 하나로 재개를 준비한다.

   - 볼륨 백업 시각의 데이터를 그대로 쓰면 [서비스별 재개 준비](#서비스별-재개-준비)를 운영의 `<db>`에서 마친다.
   - 더 최근 데이터가 필요하면 [논리 백업](#2-논리-백업)대로 3단계의 교체보다 먼저 만든 덤프를 받아 [서비스 DB 하나 되돌리기](#3-서비스-db-하나-되돌리기)의 3단계부터 7단계까지 수행한다. 재개 준비는 이름을 바꾸기 전에 `<db>_restore`에서 마친다.

   두 방법 모두 재개 준비의 `_broken` DB를 `main.old_<시각>`의 `<db>`로 바꿔 읽는다. 이전 데이터를 보려면 [백업 내용 검증](#1-백업-내용-검증)의 임시 인스턴스 명령에서 `D`를 `/var/lib/postgresql/16/main.old_<시각>`으로 바꾸고 `postmaster.pid`를 지우는 줄을 빼서 띄운다. 경로를 운영 `main`으로 잘못 쓴 채 이 파일을 지우면 운영 PostgreSQL이 꺼진다. 확인을 마치면 멈춘다.

   ```bash
   sudo -u postgres /usr/lib/postgresql/16/bin/pg_ctl -D /var/lib/postgresql/16/main.old_<시각> -m fast -w stop
   ```

6. 서비스를 하나씩 열고 readiness와 읽기, 쓰기를 확인한다. `sudo systemctl start postgres-dump.timer`로 정기 덤프를 재개한다.
7. [백업 내용 검증](#1-백업-내용-검증)의 볼륨 마운트 해제와 시험 볼륨 삭제를 수행한다. `main.old_<시각>`은 다음 정기 백업을 확인하고 필요한 행을 모두 옮긴 뒤 지운다.

`교체 완료`가 나오지 않으면 `ls /var/lib/postgresql/16`으로 멈춘 곳을 찾는다.

| 남은 디렉터리 | 상태 | 할 일 |
|---|---|---|
| `main.old_<시각>`이 없다 | 바꾸기 전에 멈췄다. `main`은 이전 데이터다 | 원인을 없애고 3단계를 다시 한다. 복원을 그만두면 PostgreSQL을 켠다. 기존 DB가 정상으로 돌아오면 정기 덤프를 재개한다 |
| `main`이 없고 `main.old_<시각>`이 있다 | 이름을 바꾸다 멈췄다 | `sudo mv -T main.old_<시각> main`으로 되돌리고 3단계를 다시 한다 |
| `main`과 `main.old_<시각>`이 모두 있다 | 바꾼 뒤 PostgreSQL이 켜지지 않는다 | `/var/log/postgresql/postgresql-16-main.log`를 확인하고 4단계의 명령으로 되돌린다 |

#### 볼륨을 잃은 경우

운영에서는 미검증이다. 볼륨이 없거나 손상돼 쓸 수 없을 때 운영 볼륨 복원 절차의 3단계 대신 수행한다. 앞 절에 따라 정기 덤프를 멈추고 실행 중인 덤프가 끝났는지 확인한다.

1. DB 호스트에서 PostgreSQL을 멈추고 `/var/lib/postgresql`의 마운트를 해제한다.
2. `terraform state rm oci_core_volume.postgres`로 볼륨을 state에서만 뺀다. `prevent_destroy` 때문에 Terraform은 기존 볼륨을 교체할 수 없다. 원본 볼륨은 OCI에 남는다.
3. `terraform plan`에서 볼륨 생성, 볼륨 연결 교체, 백업 정책 할당 교체만 있는지 확인하고 apply한다.
4. `/etc/fstab`에서 이전 볼륨의 줄을 지우고 `sudo systemctl daemon-reload`를 실행한다. 그다음 [PostgreSQL 설치 런북](postgresql-install.md#1-인스턴스-접속과-디스크-확인)대로 파일시스템을 만들고 마운트한다.
5. 백업을 고른다. 새 볼륨의 OCID로는 이전 백업이 나오지 않으므로 [백업 내용 검증](#1-백업-내용-검증)의 백업 목록 명령에서 `--volume-id "$VOL"`을 빼고 `--query`에 `volume:"volume-id"`를 추가한다. `$VOL`이 아닌 볼륨의 백업을 고른다.
6. 2단계대로 백업을 확인하고 빈 볼륨에 복사한다. 그다음 4단계의 데이터 확인부터 이어간다. 되돌릴 이전 디렉터리는 없다. 데이터가 맞지 않으면 시험 볼륨을 정리하고 다른 백업으로 위 [운영 볼륨 복원](#4-운영-볼륨-복원)의 2단계와 3단계를 수행한다.

   ```bash
   mountpoint /var/lib/postgresql \
     && sudo install -d -o postgres -g postgres -m 755 /var/lib/postgresql/16 \
     && cd /var/lib/postgresql/16 \
     && sudo rm -rf main.new \
     && sudo cp -a /mnt/pgrestore/16/main main.new \
     && sync \
     && sudo mv -T main.new main \
     && sudo systemctl start postgresql@16-main \
     && pg_isready \
     && echo '복사 완료'
   ```

## 관련 문서

- [백업과 복구](../backup-and-recovery.md)
- [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리 기록](../incidents/2026-11-19-gitops-drift-and-node-cpu.md)은 Datadog 호스트 Agent 이전과 볼륨 백업 정책 도입을 다룬다.
- [PostgreSQL 볼륨 백업 복원 시험 기록](../incidents/2026-11-19-postgresql-restore-test.md)은 정기 백업을 별도 볼륨으로 복원해 검증한 작업을 다룬다.
- [서비스 DB 하나를 되돌리는 절차 시험](../incidents/2026-12-25-postgresql-single-db-restore-test.md)은 실제 백업으로 서비스 DB 5개를 되돌린 작업을 다룬다.
- [모든 서비스 DB를 되돌리는 절차 시험](../incidents/2026-12-25-postgresql-full-restore-test.md)은 운영 데이터 디렉터리를 백업으로 바꾸고 되돌린 작업을 다룬다.
