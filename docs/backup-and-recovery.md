# 백업과 복구

## Terraform과 수동 구성의 경계

Terraform은 인스턴스와 볼륨, 볼륨 백업 정책만 만들고 PostgreSQL 설치, 파일시스템, DB 계정, 스키마, Tailscale, Datadog 호스트 Agent와 SSM 값은 만들지 않는다. Bastion 부트 이미지는 `ignore_changes`로 고정되어 있어 최신 Ubuntu 이미지가 나와도 부트 볼륨이 교체되지 않는다.

Object Storage의 Terraform state는 인프라 목록이지 PostgreSQL 데이터 백업이 아니다. PostgreSQL 내부 주소 `10.20.0.45`는 Terraform에 고정되어 있다.

## PostgreSQL 백업 정책

Terraform의 `oci_core_volume_backup_policy.postgres`가 데이터 볼륨을 매일 03:00 KST에 증분 백업해 7일, 일요일 백업을 4주 보존한다. 볼륨 스냅샷이라 복원하면 PostgreSQL이 WAL로 crash recovery를 거쳐 올라온다. 논리 백업, 시점 복구(PITR), HA는 없다.

백업을 별도 볼륨으로 복원해 내용은 검증했지만 운영 볼륨을 교체하는 복원은 시험하지 않았다.

## 패치 시간대

`unattended-upgrades`가 PostgreSQL이 쓰는 라이브러리(`libsasl2`, `libicu74`, Kerberos 등)를 올리면 `needrestart`가 PostgreSQL을 재시작하고, `postgresql-16` 패키지 업데이트는 패키지 스크립트가 직접 재시작한다. Ubuntu 기본값은 매일 15:00~16:00 KST라 사용 중에 DB 연결이 끊기므로, 패치를 주 1회 백업(03:00 KST)이 끝난 새벽에 몰아서 적용한다.

## 워커 로그 보존

워커 루트 파일시스템은 약 30 GiB라 `/var/log/messages`가 쌓이면 DiskPressure가 난다. `terraform/worker-init.sh`가 node pool user_data로 보존 정책을 설치하고, 실행 중인 노드에는 `sudo bash -s -- --logs-only < terraform/worker-init.sh`로 적용한다. 배경은 [DiskPressure 기록](incidents/2026-09-10-disk-pressure.md)에 있다.
