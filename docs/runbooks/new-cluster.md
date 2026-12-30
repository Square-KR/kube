# 새 클러스터 구축

## 목적과 범위

OCI 인프라 생성부터 GitOps 부트스트랩과 DNS 변경까지 새 클러스터를 만든다. 전체 절차는 미검증이다. 사용 중인 PostgreSQL을 유지하거나 새 호스트의 데이터 상태에 맞게 준비한다.

## 사전 조건

- OCI CLI `k8s-tf` 프로필
- Terraform, OCI CLI, `kubectl`, `helmfile`, `helm-diff` 플러그인
- 암호 없는 전용 SSH 키 `~/.ssh/squarek8s`, `~/.ssh/squarek8s.pub`
- OCI Object Storage의 Terraform state 버킷
- 청구 통화 기준 월 예산 양의 정수 `ci_monthly_budget`과 경보 수신 이메일 주소 `ci_budget_recipient`
- AWS SSM 접근 권한이 있는 액세스 키와 서비스별 기존 SSM 값
- AWS SSM의 기존 인프라 시크릿
  - `/infrastructure/ghcr/username`
  - `/infrastructure/ghcr/token`
  - `/infrastructure/cloudflare/api-token`
  - `/infrastructure/cloudfront/sqr.kr/origin-key`
  - `/infrastructure/cloudfront/mllm.kr/origin-key`
  - `/infrastructure/cloudfront/controllers/waf`
  - `/infrastructure/cloudfront/controllers/distribution`
  - `/infrastructure/datadog/api-key`
  - `/infrastructure/datadog/postgresql-password`
- GARM을 운영할 때 필요한 AWS SSM 설정
  - `/infrastructure/garm/config.toml`
  - `/infrastructure/garm/oci.toml`
  - `/infrastructure/garm/oci.pem`
  - `/infrastructure/garm/webhook.conf`

```bash
oci iam region list --profile k8s-tf >/dev/null
chmod 600 ~/.ssh/squarek8s
```

## 절차

### 1. OCI 인프라 생성

`terraform destroy`는 PostgreSQL Block Volume의 `prevent_destroy` 때문에 오류로 끝나고 아무 자원도 지우지 않는다. `-target`으로 다른 자원만 지우는 것은 막지 않는다. Block Volume까지 지울 때만 이 설정을 해제한다. 먼저 모든 서비스 DB를 [논리 백업](postgresql-backup.md#2-논리-백업) 단계대로 덤프해 DB 호스트 밖에 보관한다. 그다음 `terraform/main.tf`의 `oci_core_volume.postgres`에서 `prevent_destroy`를 지운다. OCI 콘솔과 OCI CLI로 지우는 것은 이 설정이 막지 못한다.

`terraform/main.tf`가 OKE Kubernetes 버전과 노드 이미지를 고정한다. OCI가 그 버전을 더 이상 지원하지 않으면 [OKE 업그레이드 런북](oke-upgrade.md)대로 올린다.

`terraform/`에서 기존 `backend.hcl`과 `terraform.tfvars`를 사용한다. 없는 파일만 해당 `.example` 파일을 복사해 만든다. `backend.hcl`에 state 버킷 정보를 넣는다. `terraform.tfvars`의 compartment OCID, 관리자 공인 IP `/32`, SSH 공개 키 경로를 확인한다. CI 예산과 수신 주소는 Git 밖에서 Terraform에 전달한다. 적용 순서는 [CI 이미지 준비](../../terraform/ci-image/README.md#terraform-적용-순서)를 따른다.

기존 환경에는 기존 Object Storage state를 쓴다. 빈 state로 기존 환경에 apply하지 않는다. 새 node pool을 처음 만드는 plan에서는 기존 변수 파일의 값과 관계없이 `ci_garm_enabled = false`로 설정한다.

```bash
terraform init -backend-config=backend.hcl
terraform plan -out=squarek8s.tfplan
```

- **DB 호스트와 볼륨을 유지하는 경우**에는 인스턴스, 데이터 볼륨, 볼륨 연결의 삭제나 교체가 계획에 없는지 확인한다.
- **기존 볼륨을 새 호스트에 연결하는 경우**에는 교체 전에 기존 데이터 볼륨의 OCID와 파일시스템 UUID를 기록한다. plan에서 호스트와 볼륨 연결의 교체 범위를 확인하고 데이터 볼륨의 삭제나 교체가 있으면 중단한다. 이전 호스트의 `/etc/postgresql` 설정을 호스트 밖에 보존한다. apply 전에 이전 호스트의 PostgreSQL을 중지하고 데이터 볼륨의 마운트를 해제한다.

```bash
terraform apply squarek8s.tfplan
```

Envoy LoadBalancer NSG의 OCID가 틀리면 LoadBalancer가 해당 CDN 트래픽을 받지 못한다. Terraform이 NSG를 새로 만들면 다음 명령으로 OCID를 확인한다. 두 값을 쉼표로 연결해 `networking/gateway/envoy.yaml`의 `oci.oraclecloud.com/oci-network-security-groups`에 넣는다. 변경을 push한다.

```bash
terraform output -raw envoy_lb_nsg_id
terraform output -raw cloudfront_nsg_id
```

새 워커와 Bastion의 부트 볼륨은 [워커 교체](oke-upgrade.md#4-워커-교체)의 VPU 갱신 절차대로 처리한다. 각 인스턴스에 연결한 부트 볼륨만 대상으로 삼는다.

OKE NAT 공인 IP가 바뀌면 [CloudFront 관리 권한](cloudfront.md#관리-권한과-원본-대역)의 출발지 제한을 갱신한다.

### 2. kubeconfig 생성

```bash
$(terraform output -raw kubeconfig_command)
export KUBECONFIG=~/.kube/oke-squarek8s
kubectl get nodes
```

### 3. PostgreSQL 준비

| 데이터 상태 | 부트스트랩 전에 할 일 |
|---|---|
| 기존 PostgreSQL 호스트와 볼륨 유지 | 새 워커에서 기존 DB에 연결할 수 있는지 확인한다. 기존 DB 역할과 SSM 값을 유지한다 |
| 빈 볼륨으로 신규 설치 | [PostgreSQL 설치 런북](postgresql-install.md) 1단계부터 8단계까지 수행한다. 설치 런북 6단계에서 대상 서비스 DB, 역할, SSM 값을 모두 준비한 뒤 7단계로 넘어간다. 호스트 Agent 설치와 설정은 부트스트랩 뒤로 보류한다 |
| 기존 볼륨을 새 호스트에 연결 | [기존 볼륨 보존](postgresql-install.md#기존-볼륨-보존)을 따른다. 기존 DB 역할과 SSM 값을 유지한다 |
| 볼륨을 잃어 논리 덤프로 복원 | [새 호스트에 복원](postgresql-backup.md#새-호스트에-복원)을 따른다. 역할과 DB 복원을 마치고 접속을 확인한 뒤 이 런북의 4단계로 돌아온다 |

루트 Application이 서비스 앱을 자동으로 동기화한다. 운영 DB의 접속, 대상 DB와 역할, SSM 설정을 확인하기 전에는 `bootstrap.sh`를 실행하지 않는다. 복원 중 이미 실행 중인 서비스는 [서비스 DB 하나 되돌리기](postgresql-backup.md#3-서비스-db-하나-되돌리기)의 1단계대로 멈춘다.

### 4. GitOps 부트스트랩

ArgoCD가 Envoy Gateway를 동기화하기 전에 해당 차트와 같은 버전의 `gateway.envoyproxy.io` CRD를 수동으로 적용한다. [Envoy Gateway CRD 적용 기록](../incidents/2026-11-19-oke-1.37-upgrade.md#조치)의 적용 방식을 따른다.

저장소 루트에서 실행한다.

```bash
export KUBECONFIG=~/.kube/oke-squarek8s
export AWS_ACCESS_KEY_ID=...
export AWS_SECRET_ACCESS_KEY=...
./bootstrap.sh
```

새 DB 호스트는 `datadog` 네임스페이스의 `datadog-secret`이 준비된 뒤 [PostgreSQL 설치 런북](postgresql-install.md#9-datadog-호스트-agent) 9단계부터 수행한다.

GARM은 [컨트롤러 재구성](garm.md#3-컨트롤러-재구성)에 따라 시크릿과 인증서를 준비하고 ArgoCD에서 수동으로 sync한다. [CI 이미지 검증과 승인](../../terraform/ci-image/README.md#terraform-적용-순서)을 마친 뒤 `ci_runner_image_id`를 설정한다. 워커가 `ACTIVE` 상태가 된 뒤 `ci_garm_enabled`를 켜고 별도로 plan을 저장한다. [워커 교체](oke-upgrade.md#4-워커-교체)에 따라 워커별 송신 규칙을 검토하고 apply한다. 풀 주소를 확인한다. TLS를 확인한 뒤 풀을 연다.

### 5. DNS 변경

Bastion 공인 IP와 Envoy LoadBalancer IP는 다시 만들면 바뀔 수 있다.

Envoy LoadBalancer의 공인 IP를 확인한다. Cloudflare에서 운영 도구와 와일드카드의 프록시 A 레코드, DNS 전용 `origin-cf.sqr.kr`의 A 레코드를 그 IP로 바꾼다. [CloudFront 배포](../cloudfront-migration.md)의 공개 CNAME과 ACM 검증 레코드는 유지한다.

## 검증

```bash
kubectl get gateway -n infra
kubectl get applications -n argocd
kubectl get nodes
kubectl get pods -A
```

사용하는 ArgoCD Application이 모두 `Synced/Healthy`인지 확인한다. 서비스 readiness probe와 DB 읽기, 쓰기를 확인한다.

## 관련 문서

- [백업과 복구](../backup-and-recovery.md)
