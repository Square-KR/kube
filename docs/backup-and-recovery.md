# 백업과 복구

## Terraform과 수동 구성의 경계

Terraform은 인스턴스, 볼륨, 볼륨 백업 정책, 덤프 버킷, 호스트의 백업 권한만 만든다. PostgreSQL 설치, 파일시스템, DB 계정, 스키마, Tailscale, Datadog 호스트 Agent, 백업 점검과 덤프 timer, SSM 값은 Terraform이 만들지 않는다. Bastion의 `ignore_changes`가 부트 이미지 변경을 무시하므로, 최신 Ubuntu 이미지가 나와도 Terraform이 부트 볼륨을 교체하지 않는다.

Object Storage의 Terraform state는 인프라 목록이고 PostgreSQL 데이터 백업이 아니다. PostgreSQL 내부 주소 `10.20.0.45`는 Terraform에 고정되어 있다.

OCI public security list는 VCN `10.20.0.0/16` 내부 트래픽을 모두 허용하고, 공인 인터넷에는 5432를 열지 않는다. PostgreSQL 접속을 워커 서브넷으로 제한하는 것은 호스트의 Ubuntu iptables다. Tailscale 트래픽은 Tailscale이 추가하는 `ts-input` 체인이 허용한다.

## PostgreSQL 백업 정책

Terraform의 `oci_core_volume_backup_policy.postgres`가 데이터 볼륨을 증분 백업한다. 백업 시각과 보존 기간은 [README 현재 구성](../README.md#현재-구성)에 있다. 백업은 볼륨 스냅샷이라, 복원하면 PostgreSQL이 WAL로 crash recovery를 거쳐 올라온다. 시점 복구(PITR)와 HA는 없다.

볼륨 백업은 하루 한 번이라 최대 약 24시간의 데이터를 잃는다. 그래서 DB 호스트가 매시간 모든 서비스 DB를 덤프해 Object Storage에 올린다. 덤프가 매시간 성공하면 잃는 데이터는 최대 약 1시간이다. 덤프가 실패하면 다음 정시까지 다시 시도하지 않고, 3시간 동안 성공이 없을 때 알린다. 그래서 알림 전에 최대 약 3시간까지 벌어질 수 있다. 그 사이의 주문은 결제사 기록과 대조한다. 호스트에는 새 덤프를 올리는 권한만 있어서, 호스트가 침해돼도 기존 덤프를 읽거나 덮어쓰거나 지울 수 없다.

백업 내용은 별도 볼륨으로 복원해 검증했다. 운영 데이터 디렉터리를 백업으로 바꾸는 복원은 [모든 서비스 DB를 되돌리는 절차 시험](incidents/2026-12-25-postgresql-full-restore-test.md)에서 수행했다. 볼륨 자체를 잃은 경우는 시험하지 않았다.

## 패치 시간대

`unattended-upgrades`가 PostgreSQL이 쓰는 라이브러리를 올리면 `needrestart`가 PostgreSQL을 재시작한다. `libsasl2`, `libicu74`, Kerberos가 그런 라이브러리의 예다. `postgresql-16` 패키지를 업데이트하면 패키지 스크립트가 PostgreSQL을 직접 재시작한다.

Ubuntu 기본 패치 시각은 매일 15:00~16:00 KST라 사용 중에 DB 연결이 끊긴다. 그래서 패치를 주 1회 백업(03:00 KST)이 끝난 새벽에 몰아서 적용한다. 커널 패치 뒤에는 자동으로 재부팅하지 않는다.
