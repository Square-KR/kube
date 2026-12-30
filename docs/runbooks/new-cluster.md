# 새 클러스터 구축

## 목적과 범위

OCI 인프라 생성부터 GitOps 부트스트랩과 DNS 변경까지 새 클러스터를 만든다. 전체 절차는 미검증이다.

## 사전 조건

- OCI CLI `k8s-tf` 프로필
- Terraform, OCI CLI, `kubectl`, `helmfile`, `helm-diff` 플러그인
- 암호 없는 전용 SSH 키 `~/.ssh/squarek8s`, `~/.ssh/squarek8s.pub`
- OCI Object Storage의 Terraform state 버킷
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

```bash
oci iam region list --profile k8s-tf >/dev/null
chmod 600 ~/.ssh/squarek8s
```

## 절차

### 1. OCI 인프라 생성

DB 인프라를 변경하기 전에 [논리 백업](postgresql-backup.md#2-논리-백업)을 DB 호스트 밖에 보관한다. PostgreSQL 데이터 볼륨의 `prevent_destroy` 설정을 유지한다.

`terraform/main.tf`가 OKE Kubernetes 버전과 노드 이미지를 고정한다. OCI가 그 버전을 더 이상 지원하지 않으면 [OKE 업그레이드 런북](oke-upgrade.md)대로 올린다.

`terraform/`에서 기존 `backend.hcl`과 `terraform.tfvars`를 사용한다. 없는 파일만 해당 `.example` 파일을 복사해 만든다. `backend.hcl`에 state 버킷 정보를 넣는다. `terraform.tfvars`의 compartment OCID, 관리자 공인 IP `/32`, SSH 공개 키 경로를 확인한다.

운영 인프라는 Object Storage의 기존 state로 관리한다. 아래 Terraform 명령은 `terraform/`에서 실행한다.

```bash
terraform init -backend-config=backend.hcl
terraform plan -out=squarek8s.tfplan
```

DB를 유지할 때는 plan에서 데이터 볼륨의 삭제나 교체가 없는지 확인한다.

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

`terraform/`에서 실행한다.

```bash
$(terraform output -raw kubeconfig_command)
export KUBECONFIG=~/.kube/oke-squarek8s
kubectl get nodes
```

### 3. PostgreSQL 준비

기존 데이터 볼륨은 포맷하거나 초기화하지 않는다. 데이터 상태에 맞는 절차 하나를 수행한다.

- 기존 DB 호스트가 계속 동작하면 새 워커에서 접속을 확인한다.
- 덤프로 복구하면 [새 호스트에 복원](postgresql-backup.md#새-호스트에-복원)을 따른다.
- 빈 볼륨에 새 DB를 구성하면 [PostgreSQL 설치 런북](postgresql-install.md)의 1단계부터 8단계까지 수행한다.

루트 Application이 서비스 앱을 자동으로 동기화한다. DB 접속, 역할과 SSM 값을 확인한 뒤 부트스트랩한다.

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

### 5. DNS 변경

Bastion과 Envoy LoadBalancer를 다시 만들면 공인 IP가 바뀔 수 있다.

Envoy LoadBalancer의 공인 IP를 확인한다. Cloudflare에서 [현재 구성](../../README.md#현재-구성)의 Envoy LB DNS 행에 지정한 A 레코드 두 개를 그 IP로 바꾼다. [CloudFront 배포](../cloudfront-migration.md)의 공개 CNAME과 ACM 검증 레코드는 유지한다.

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
