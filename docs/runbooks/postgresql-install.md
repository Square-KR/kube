# PostgreSQL 설치

마지막 검증일은 신규 설치와 재부팅이 2026-08-04, Datadog 호스트 Agent가 2026-11-19, 볼륨 백업 점검과 매시간 덤프가 2026-12-25다.

## 목적과 범위

Bastion 인스턴스(`10.20.0.45`)에 PostgreSQL을 설치하고 역할, 서비스 DB, Tailscale, Datadog 호스트 Agent, 볼륨 백업 점검, 매시간 덤프를 구성한다. 새 인스턴스의 데이터 볼륨에 기존 데이터가 있으면 [기존 볼륨 보존](#기존-볼륨-보존)부터 시작한다.

## 사전 조건

- `terraform apply`로 Bastion 인스턴스에 데이터 볼륨을 연결한 상태
- `~/.ssh/squarek8s` SSH 키, 저장소 루트의 `terraform` 출력 조회 권한
- [Datadog 호스트 Agent](#9-datadog-호스트-agent) 단계에 쓸 클러스터 `kubectl` 접근과 AWS SSM 조회 권한

## 절차

### 1. 인스턴스 접속과 디스크 확인

```bash
ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip)
lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS
```

다음 포맷 명령은 볼륨의 데이터를 지운다. 새로 연결한 빈 50 GB 볼륨이 `/dev/sdb`인지 `lsblk`로 확인한 경우에만 실행한다.

```bash
sudo mkfs.ext4 -L pgdata -m 0 /dev/sdb
sudo mkdir -p /var/lib/postgresql
PGDATA_UUID=$(sudo blkid -s UUID -o value /dev/sdb)
echo "UUID=$PGDATA_UUID /var/lib/postgresql ext4 defaults,noatime 0 2" | sudo tee -a /etc/fstab
sudo mount -a
findmnt /var/lib/postgresql
```

#### 기존 볼륨 보존

새 호스트에서 기존 볼륨을 사용하는 절차는 미검증이다. [OCI 인프라 생성](new-cluster.md#1-oci-인프라-생성)에서 보존한 볼륨의 OCID와 파일시스템 UUID를 대조한다. 새 호스트의 `/etc/fstab`에 기존 파일시스템의 UUID로 마운트 항목을 추가한다. `/var/lib/postgresql`에 마운트하고 `findmnt /var/lib/postgresql`로 확인한다. 기존 파일시스템은 포맷하지 않는다.

기동 전에 데이터 디렉터리의 메이저 버전과 일치하는 PostgreSQL 패키지와 보존한 `/etc/postgresql` 설정을 준비한다. 패키지 설치가 새 클러스터를 자동으로 만들거나 PostgreSQL을 먼저 기동하지 않도록 한다. 기존 역할과 DB를 유지한다. 3단계부터 5단계까지 확인하고 8단계로 Tailscale을 준비한다. 새 클러스터를 구축 중이면 [GitOps 부트스트랩](new-cluster.md#4-gitops-부트스트랩)으로 돌아간다. 기존 클러스터에서는 `datadog-secret`을 확인하고 9단계부터 진행한다.

### 2. PostgreSQL 설치와 체크섬

배포판 패키지의 메이저 버전이 16이 아니면 다음 명령과 이후 경로의 `16`도 함께 바꾼다.

```bash
sudo apt update
sudo apt full-upgrade -y
sudo apt install -y postgresql postgresql-contrib
sudo systemctl stop postgresql
sudo -u postgres /usr/lib/postgresql/16/bin/pg_checksums \
  --enable -D /var/lib/postgresql/16/main
sudo systemctl start postgresql
```

### 3. PostgreSQL 튜닝

`/etc/postgresql/16/main/conf.d/99-squarek8s.conf`를 다음과 같이 만든다.

```conf
# squarek8s: 2 OCPU / 8 GiB / dedicated OCI block volume
listen_addresses = '*'
port = 5432
max_connections = 100
password_encryption = 'scram-sha-256'
ssl = on

shared_buffers = '2GB'
effective_cache_size = '6GB'
work_mem = '8MB'
maintenance_work_mem = '512MB'
autovacuum_work_mem = '256MB'
temp_buffers = '16MB'
huge_pages = try
effective_io_concurrency = 200
maintenance_io_concurrency = 200
random_page_cost = 1.1
seq_page_cost = 1.0
default_statistics_target = 200

wal_compression = on
wal_buffers = -1
min_wal_size = '1GB'
max_wal_size = '4GB'
checkpoint_timeout = '15min'
checkpoint_completion_target = 0.9

autovacuum = on
autovacuum_max_workers = 3
autovacuum_naptime = '30s'
autovacuum_vacuum_scale_factor = 0.05
autovacuum_analyze_scale_factor = 0.02
autovacuum_vacuum_cost_limit = 2000
autovacuum_vacuum_cost_delay = '2ms'

shared_preload_libraries = 'pg_stat_statements'
pg_stat_statements.max = 5000
pg_stat_statements.track = 'all'
track_io_timing = on
track_activity_query_size = 4096
log_min_duration_statement = 1000
log_checkpoints = on
log_lock_waits = on
log_autovacuum_min_duration = 1000
deadlock_timeout = '1s'
idle_in_transaction_session_timeout = '5min'

jit = off
max_worker_processes = 4
max_parallel_workers = 2
max_parallel_workers_per_gather = 1
timezone = 'UTC'
log_timezone = 'UTC'
```

`/etc/postgresql/16/main/pg_hba.conf` 끝에 OKE 워커와 Tailscale 규칙을 추가한다.

```conf
hostssl all all 10.20.1.0/24 scram-sha-256
hostssl all all 100.64.0.0/10 scram-sha-256
```

```bash
sudo systemctl restart postgresql
sudo -u postgres psql -d postgres -c 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements;'
```

### 4. 운영체제 튜닝

`/etc/sysctl.d/99-postgresql.conf`를 다음과 같이 만든다.

```conf
vm.swappiness = 1
vm.dirty_background_bytes = 67108864
vm.dirty_bytes = 268435456
vm.dirty_expire_centisecs = 500
vm.dirty_writeback_centisecs = 100
vm.zone_reclaim_mode = 0
```

```bash
sudo sysctl --system
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
sudo systemctl enable --now fstrim.timer
```

`/etc/systemd/system/disable-thp.service`를 다음과 같이 만든다.

```ini
[Unit]
Description=Disable Transparent Huge Pages
DefaultDependencies=no
After=sysinit.target local-fs.target
Before=postgresql.service

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'echo never > /sys/kernel/mm/transparent_hugepage/enabled'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now disable-thp.service
sudo reboot
```

자동 보안 업데이트 시각을 옮긴다. 옮기는 이유는 [패치 시간대](../backup-and-recovery.md#패치-시간대)에 있다. `/etc/systemd/system/apt-daily-upgrade.timer.d/override.conf`를 다음과 같이 만든다.

```ini
[Timer]
OnCalendar=
OnCalendar=Mon *-*-* 04:00 Asia/Seoul
RandomizedDelaySec=0
```

```bash
sudo systemctl daemon-reload
sudo systemctl restart apt-daily-upgrade.timer
systemctl list-timers apt-daily-upgrade.timer
```

`/var/run/reboot-required`가 있으면 재부팅 시점을 따로 정한다.

### 5. 네트워크 제한

Ubuntu iptables로 PostgreSQL 접속을 워커 서브넷으로 제한한다. 보안 목록 대신 iptables를 쓰는 이유는 [Terraform과 수동 구성의 경계](../backup-and-recovery.md#terraform과-수동-구성의-경계)에 있다. 공인 IP의 5432는 열지 않는다.

같은 ACCEPT 규칙이 이미 있으면 다시 만들지 않는다. 다음 명령의 `5`는 현재 OCI Ubuntu 이미지 기준 위치다. 첫 명령의 출력에서 TCP REJECT 규칙의 번호를 확인하고, `5`를 그 번호로 바꾼다.

`10.20.1.0/24 -> TCP 5432` ACCEPT 규칙을 기본 REJECT 규칙보다 앞에 추가한다. 규칙은 영구 저장한다.

```bash
sudo iptables -L INPUT --line-numbers -n
sudo iptables -I INPUT 5 -p tcp -s 10.20.1.0/24 --dport 5432 \
  -m conntrack --ctstate NEW -j ACCEPT
sudo apt install -y iptables-persistent
sudo netfilter-persistent save
```

### 6. 관리자 역할

비밀번호는 명령행이나 저장소에 남지 않도록 `\password`로 입력한다.

```bash
sudo -u postgres psql
```

```sql
CREATE ROLE square_admin LOGIN SUPERUSER;
\password square_admin
```

`square_admin` 비밀번호는 노트북의 macOS 키체인에만 저장한다.

```bash
security add-generic-password -a square_admin -s squarek8s-postgresql -w
```

[서비스 DB 추가 런북](postgresql-service-db.md)의 1단계와 2단계를 따라 배포 대상 서비스의 DB, 역할, SSM 값을 모두 준비한다. 기존 DB와 역할은 다시 만들지 않는다. Datadog DBM 역할과 호스트 Agent는 이 런북의 7단계와 9단계에서 설정한다. DB와 SSM 값이 준비되면 7단계와 8단계를 수행한다.

### 7. Datadog DBM 역할

모니터링 역할은 한 번만 만든다. 모니터링할 DB마다 접속해 `datadog` 스키마, 권한, 실행 계획 수집 함수를 만든다. 대상 DB는 `garm`을 뺀 [README의 애플리케이션 DB](../../README.md#postgresql-적용-구성)와 `postgres`다.

`CREATE ROLE`과 `\password`는 첫 DB에서만 실행한다. `postgres` DB에서는 `pg_stat_statements` 확장 생성을 건너뛸 수 있다.

`<role>`은 접속한 DB를 소유한 서비스 역할로 바꾼다. `postgres` DB에서는 `square_datadog`을 쓴다. `explain_statement`는 소유자 권한으로 실행된다. 소유자가 superuser이면 앱 역할이 쿼리에 넣은 함수도 Agent가 실행 계획을 조회할 때 superuser 권한으로 실행된다.

```bash
sudo -u postgres psql -d square_notification
```

```sql
CREATE ROLE square_datadog LOGIN INHERIT;
\password square_datadog
GRANT pg_monitor TO square_datadog;
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
CREATE SCHEMA datadog;
GRANT USAGE ON SCHEMA datadog TO square_datadog;
GRANT USAGE ON SCHEMA public TO square_datadog;

CREATE OR REPLACE FUNCTION datadog.explain_statement(l_query text, OUT explain json)
 RETURNS SETOF json
 LANGUAGE plpgsql
 STRICT SECURITY DEFINER
 SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  curs refcursor;
  plan json;
BEGIN
  SET TRANSACTION READ ONLY;
  OPEN curs FOR EXECUTE pg_catalog.concat('EXPLAIN (FORMAT JSON) ', l_query);
  FETCH curs INTO plan;
  CLOSE curs;
  RETURN QUERY SELECT plan;
END;
$function$;

ALTER FUNCTION datadog.explain_statement(text) OWNER TO <role>;
REVOKE ALL ON FUNCTION datadog.explain_statement(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION datadog.explain_statement(text) TO square_datadog;
```

같은 비밀번호를 AWS SSM `/infrastructure/datadog/postgresql-password`에 저장한다. [Datadog 호스트 Agent](#9-datadog-호스트-agent) 단계의 호스트 Agent 설정이 이 값을 쓴다.

### 8. Tailscale subnet router

노트북에서 VCN 내부 주소로 접근하도록 이 인스턴스를 subnet router로 쓴다.

```bash
curl -fsSL https://tailscale.com/install.sh | sh
printf 'net.ipv4.ip_forward = 1\nnet.ipv6.conf.all.forwarding = 1\n' \
  | sudo tee /etc/sysctl.d/99-tailscale.conf
sudo sysctl -p /etc/sysctl.d/99-tailscale.conf
sudo tailscale up --hostname=squarek8s-db-router --advertise-routes=10.20.0.0/16
```

Tailscale 관리 콘솔에서 장치의 `10.20.0.0/16` route를 승인한다. 현재 장치의 MagicDNS 이름은 `db-router-01`이다.

### 9. Datadog 호스트 Agent

이 인스턴스의 Agent가 호스트 지표(CPU, 메모리, swap, `/var/lib/postgresql` 디스크)와 PostgreSQL 지표, DBM을 모두 수집한다. Datadog는 자체 호스팅 DB를 DB 호스트의 Agent로 모니터링하도록 안내한다. 호스트 이름은 `squarek8s-postgresql`이다.

GitOps 부트스트랩을 마치고 `datadog` 네임스페이스의 `datadog-secret`이 준비되면 다음 명령을 노트북의 저장소 루트에서 실행한다. API key는 화면에 출력하지 않고 클러스터 Secret에서 SSH 표준입력으로 넘긴다.

```bash
kubectl -n datadog get secret datadog-secret -o jsonpath='{.data.api-key}' | base64 -d \
  | ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip) '
      IFS= read -r DD_API_KEY || true
      export DD_API_KEY DD_SITE=us5.datadoghq.com DD_HOSTNAME=squarek8s-postgresql DD_HOST_TAGS="env:dev,service:postgresql"
      curl -fsSL https://install.datadoghq.com/scripts/install_script_agent7.sh -o /tmp/dd-install.sh
      sudo -E bash /tmp/dd-install.sh && rm -f /tmp/dd-install.sh'
```

이 호스트에는 트레이스를 보내는 애플리케이션이 없다. `/etc/datadog-agent/datadog.yaml` 끝에 다음 APM 비활성화 설정을 추가한다.

```yaml
apm_config:
  enabled: false
```

Agent를 재시작하고 상태를 확인한다.

```bash
sudo systemctl restart datadog-agent
sudo datadog-agent status | grep -E 'hostname:|API Key|\[(OK|ERROR)\]'
```

postgres 체크를 설정한다. 비밀번호는 화면에 출력하지 않고 SSM에서 SSH 표준입력으로 넘긴다. 비밀번호에 `"`나 `\`가 있으면 YAML 문자열에 맞게 이스케이프한다. `include`는 모니터링할 서비스 DB 목록과 같아야 한다. `square_datadog`이 접속할 수 없는 `garm`은 `ignore_databases`에 넣는다. 넣지 않으면 Agent가 `garm`의 쿼리를 볼 때마다 접속을 시도하고 거부당한다. 대신 `garm`의 크기와 접속 수 지표도 들어오지 않는다. `ignore_databases`는 기본값을 대체하므로 템플릿 DB도 함께 적는다. `dbname`에는 `pg_stat_statements` 확장이 있는 DB를 둔다.

```bash
aws ssm get-parameter --name /infrastructure/datadog/postgresql-password --with-decryption \
  --region ap-northeast-2 --query Parameter.Value --output text \
  | ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip) '
      IFS= read -r PGPW || true
      tmp=$(mktemp)
      cat > "$tmp" <<EOF
init_config:
instances:
  - host: 127.0.0.1
    port: 5432
    username: square_datadog
    password: "$PGPW"
    dbname: square_notification
    database_autodiscovery:
      enabled: true
      include:
        - square_notification$
        - honami$
        - potato_diary$
        - domain_prod$
    ignore_databases:
      - template0
      - template1
      - garm
    ssl: require
    dbm: true
    relations:
      - relation_regex: .*
    collect_bloat_metrics: true
    collect_wal_metrics: true
    data_directory: /var/lib/postgresql/16/main
    collect_checksum_metrics: true
EOF
      sudo install -o dd-agent -g dd-agent -m 600 "$tmp" /etc/datadog-agent/conf.d/postgres.d/conf.yaml
      rm -f "$tmp"
      sudo systemctl restart datadog-agent'
```

### 10. 볼륨 백업 점검

최신 정기 볼륨 백업의 나이를 15분마다 Datadog으로 보낸다. 호스트는 `terraform/backup.tf`의 권한으로 백업 목록만 조회한다. OCI API 키를 호스트에 두지 않는다.

저장소 루트에서 스크립트를 호스트로 보낸다.

```bash
ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip) \
  'sudo install -m 755 /dev/stdin /usr/local/bin/postgres-backup-age' < scripts/postgres-backup-age.sh
```

호스트에서 OCI CLI와 timer를 설치한다.

```bash
sudo apt-get install -y python3-venv
sudo python3 -m venv /opt/oci-cli
sudo /opt/oci-cli/bin/pip install 'oci-cli==3.99.1'
sudo ln -sfn /opt/oci-cli/bin/oci /usr/local/bin/oci

sudo tee /etc/systemd/system/postgres-backup-age.service >/dev/null <<'EOF'
[Unit]
Description=Report PostgreSQL volume backup age to Datadog
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
DynamicUser=yes
TimeoutStartSec=5min
ExecStart=/usr/local/bin/postgres-backup-age
EOF

sudo tee /etc/systemd/system/postgres-backup-age.timer >/dev/null <<'EOF'
[Unit]
Description=Report PostgreSQL volume backup age every 15 minutes

[Timer]
OnCalendar=*:0/15

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now postgres-backup-age.timer
sudo systemctl start postgres-backup-age.service
journalctl -u postgres-backup-age.service -n 5 --no-pager
```

인스턴스를 새로 만들면 `terraform apply` 뒤 권한이 적용되기까지 몇 분 걸릴 수 있다. 로그에 `latest scheduled backup`이 나오고 Datadog에 `squarek8s.postgres.backup_age_seconds`가 들어오면 정상이다. Agent가 꺼져 있어도 로그에는 오류가 나오지 않는다.

점검은 구획의 모든 정기 볼륨 백업 중 최신 하나를 본다. 다른 볼륨에도 백업 정책을 붙이면 PostgreSQL 백업이 멈춰도 알 수 없으므로, 그때는 스크립트가 볼륨을 구분하도록 고친다.

Datadog 모니터 `[squarek8s] PostgreSQL 볼륨 백업 30시간 초과 또는 점검 중단`이 이 지표를 본다. 모니터는 Git 밖에서 관리한다. 예약 백업은 몇 시간 늦게 시작할 수 있으므로 하루 주기에 6시간을 더한 값을 기준으로 쓴다. 다시 만들 때는 다음 값을 쓴다.

| 항목 | 값 |
|---|---|
| 쿼리 | `max(last_1h):max:squarek8s.postgres.backup_age_seconds{*} > 108000` |
| 옵션 | `on_missing_data: show_and_notify_no_data`, `require_full_window: false` |
| 메시지 | 이메일 규칙은 데이터 없음을 보내지 않으므로 메시지의 `is_no_data` 구간에 수신자를 직접 적는다 |
| 태그 | `notification:critical_email`, `scope:squarek8s` |

### 11. 매시간 덤프

역할과 모든 서비스 DB를 매시간 덤프해 비공개 버킷 `squarek8s-postgres-dumps`에 올린다. 버킷의 수명 주기 규칙이 30일이 지난 덤프를 지운다. 호스트에는 새 객체를 만드는 권한만 있다. 기존 덤프를 읽거나 덮어쓰거나 지울 수 없으므로, 덤프를 받을 때는 관리자 PC에서 `k8s-tf` 프로필을 쓴다. [볼륨 백업 점검](#10-볼륨-백업-점검) 단계의 OCI CLI를 함께 쓴다.

저장소 루트에서 스크립트를 호스트로 보낸다.

```bash
ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip) \
  'sudo install -m 755 /dev/stdin /usr/local/bin/postgres-dump' < scripts/postgres-dump.sh
```

호스트에서 timer를 설치하고 한 번 실행한다.

```bash
sudo tee /etc/systemd/system/postgres-dump.service >/dev/null <<'EOF'
[Unit]
Description=Upload PostgreSQL dumps to Object Storage
Wants=network-online.target
After=network-online.target postgresql@16-main.service

[Service]
Type=oneshot
User=postgres
PrivateTmp=yes
TimeoutStartSec=30min
ExecStart=/usr/local/bin/postgres-dump
EOF

sudo tee /etc/systemd/system/postgres-dump.timer >/dev/null <<'EOF'
[Unit]
Description=Upload PostgreSQL dumps every hour

[Timer]
OnCalendar=hourly

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now postgres-dump.timer
sudo systemctl start postgres-dump.service
journalctl -u postgres-dump.service -n 10 --no-pager
```

로그에 `globals.sql`과 모든 서비스 DB의 `uploaded` 줄이 나오면 정상이다. `terraform apply` 직후 몇 분은 `BucketNotFound`로 일부가 실패할 수 있다. DB 하나가 실패해도 나머지는 계속 올리고, 마지막에 실패한 DB 이름을 남기며 오류로 끝난다.

모두 성공할 때만 지표 `squarek8s.postgres.dump_success`를 보낸다. Datadog 모니터 `[squarek8s] PostgreSQL 논리 덤프 3시간 중단`이 이 지표를 본다. 다시 만들 때는 쿼리에 `sum(last_3h):default_zero(sum:squarek8s.postgres.dump_success{*}.as_count()) < 1`, 태그에 `notification:critical_email`과 `scope:squarek8s`를 쓴다.

## 검증

호스트에서 확인한다.

```bash
systemctl is-active postgresql
pg_isready -h 127.0.0.1 -p 5432
findmnt /var/lib/postgresql
cat /sys/kernel/mm/transparent_hugepage/enabled
systemctl list-timers apt-daily-upgrade.timer
free -h
sudo -u postgres psql -Atqc "SHOW shared_buffers; SHOW effective_cache_size; SHOW password_encryption;"
```

클러스터에서 확인한다.

```bash
kubectl get applications -n argocd
kubectl get rollout,pods -n prod
kubectl logs -n prod -l app.kubernetes.io/instance=notification-backend --tail=100
```

노트북에서 Tailscale 경로를 확인한다.

```bash
nc -vz 10.20.0.45 5432
PGPASSWORD=$(security find-generic-password -a square_admin -s squarek8s-postgresql -w) \
  psql "host=10.20.0.45 dbname=square_notification user=square_admin sslmode=require" -c 'SELECT 1'
```

정상 기준은 다음과 같다.

- PostgreSQL이 `active`다.
- `pg_isready`가 accepting connections를 출력한다.
- THP가 `[never]`다.
- `apt-daily-upgrade.timer`의 다음 실행이 일요일 19:00 UTC(월요일 04:00 KST)다.
- Tailscale 경유 접속이 성공한다.
- ArgoCD 앱이 모두 `Synced/Healthy`다.
- notification-backend 파드가 Ready다.
- 호스트의 `sudo datadog-agent status`에서 postgres 체크가 `[OK]`다.
- `systemctl list-timers 'postgres-*'`에 `postgres-backup-age.timer`와 `postgres-dump.timer`의 다음 실행 시각이 나온다.

## 관련 문서

- [새 클러스터 구축 런북](new-cluster.md)
- [서비스 DB 추가 런북](postgresql-service-db.md)
- [백업과 복구](../backup-and-recovery.md)
- [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리 기록](../incidents/2026-11-19-gitops-drift-and-node-cpu.md)은 Datadog 호스트 Agent 이전과 볼륨 백업 정책 도입을 다룬다.
