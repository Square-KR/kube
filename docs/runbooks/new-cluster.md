# 새 클러스터 구축

## 목적과 범위

아래 순서대로 진행한다. OKE만 재생성하고 기존 PostgreSQL과 AWS SSM을 유지하는 경우 이 절차만으로 충분하다. PostgreSQL 인스턴스까지 새로 만들면 DB 역할·스키마·SSM 값은 별도로 복원해야 한다.

## 사전 조건

- OCI CLI `k8s-tf` 프로필
- Terraform, OCI CLI, `kubectl`, `helmfile`, `helm-diff` 플러그인
- 암호 없는 전용 SSH 키 `~/.ssh/squarek8s`, `~/.ssh/squarek8s.pub`
- OCI Object Storage의 Terraform state 버킷
- AWS SSM 접근 권한이 있는 액세스 키
- AWS SSM의 기존 인프라 시크릿
  - `/infrastructure/ghcr/username`
  - `/infrastructure/ghcr/token`
  - `/infrastructure/cloudflare/api-token`
  - `/infrastructure/datadog/api-key`
  - `/infrastructure/datadog/postgresql-password`

```bash
oci iam region list --profile k8s-tf >/dev/null
chmod 600 ~/.ssh/squarek8s
```

## 절차

### 1. OCI 인프라 생성

`terraform destroy`는 PostgreSQL Block Volume도 제거한다. 필요한 데이터는 먼저 `pg_dump`로 백업한다.

OKE Kubernetes 버전과 노드 이미지는 `terraform/main.tf`에 고정되어 있다. OCI에서 더 이상 지원하지 않으면 [OKE 업그레이드 런북](oke-upgrade.md)대로 올린다.

```bash
cd terraform
cp backend.hcl.example backend.hcl
cp terraform.tfvars.example terraform.tfvars
```

`backend.hcl`에는 state 버킷 정보를, `terraform.tfvars`에는 compartment OCID, 관리자 공인 IP `/32`, `~/.ssh/squarek8s.pub`를 설정한다.

```bash
terraform init -backend-config=backend.hcl
terraform plan -out=squarek8s.tfplan
terraform apply squarek8s.tfplan
```

기존 환경을 이어서 관리할 때는 반드시 기존 Object Storage state를 사용한다. 빈 state로 실행하면 동일 자원을 새로 만들려고 한다.

Envoy LoadBalancer NSG를 새로 만들었으면 OCID를 `networking/gateway/envoy.yaml`의 `oci.oraclecloud.com/oci-network-security-groups`에 반영하고 push한다. 이 값이 틀리면 LoadBalancer가 Cloudflare 트래픽을 받지 못한다.

```bash
terraform output -raw envoy_lb_nsg_id
```

### 2. kubeconfig 생성

```bash
$(terraform output -raw kubeconfig_command)
export KUBECONFIG=~/.kube/oke-squarek8s
kubectl get nodes
```

### 3. PostgreSQL 준비

[PostgreSQL 런북](postgresql-install.md)의 설치, 튜닝, 역할, 서비스 DB, Tailscale 절차를 수행하고, 기존 데이터가 있으면 애플리케이션을 배포하기 전에 복원한다. DB 역할·스키마·SSM 값은 Terraform이나 ArgoCD가 만들지 않는다.

### 4. GitOps 부트스트랩

저장소 루트에서 실행한다.

```bash
export KUBECONFIG=~/.kube/oke-squarek8s
export AWS_ACCESS_KEY_ID=...
export AWS_SECRET_ACCESS_KEY=...
./bootstrap.sh
```

### 5. DNS 변경

Bastion 공인 IP와 Envoy LoadBalancer IP는 재생성 시 바뀔 수 있다.

Envoy LoadBalancer의 공인 IP를 확인한 뒤 Cloudflare의 `sqr.kr`, `*.sqr.kr`, `mllm.kr` proxied A 레코드를 변경한다.

## 검증

```bash
kubectl get gateway -n infra
kubectl get applications -n argocd
kubectl get nodes
kubectl get pods -A
```

모든 ArgoCD Application이 `Synced/Healthy`이고 서비스 readiness probe가 성공하면 구축이 끝난다.

## 관련 문서

- [백업과 복구](../backup-and-recovery.md)
