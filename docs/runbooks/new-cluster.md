# 새 클러스터 구축

## 목적과 범위

OCI 인프라 생성부터 GitOps 부트스트랩과 DNS 변경까지 새 클러스터를 만든다. 절차는 아래 순서대로 진행한다. OKE만 다시 만들고 기존 PostgreSQL과 AWS SSM을 유지하면 이 런북만 수행한다. PostgreSQL 인스턴스까지 새로 만들면 DB 역할, 스키마, SSM 값도 따로 복원한다.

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

`terraform destroy`는 PostgreSQL Block Volume의 `prevent_destroy` 때문에 오류로 끝나고 아무 자원도 지우지 않는다. `-target`으로 다른 자원만 지우는 것은 막지 않는다. Block Volume까지 지울 때만 이 설정을 해제한다. 먼저 모든 서비스 DB를 [논리 백업](postgresql-backup.md#2-논리-백업) 단계대로 덤프해 DB 호스트 밖에 보관한다. 그다음 `terraform/main.tf`의 `oci_core_volume.postgres`에서 `prevent_destroy`를 지운다. OCI 콘솔과 OCI CLI로 지우는 것은 이 설정이 막지 못한다.

`terraform/main.tf`가 OKE Kubernetes 버전과 노드 이미지를 고정한다. OCI가 그 버전을 더 이상 지원하지 않으면 [OKE 업그레이드 런북](oke-upgrade.md)대로 올린다.

```bash
cd terraform
cp backend.hcl.example backend.hcl
cp terraform.tfvars.example terraform.tfvars
```

`backend.hcl`에 state 버킷 정보를 넣는다. `terraform.tfvars`에 compartment OCID, 관리자 공인 IP `/32`, `~/.ssh/squarek8s.pub`를 넣는다.

기존 환경을 이어서 관리하면 기존 Object Storage state를 쓴다. 빈 state로 실행하면 Terraform이 같은 자원을 새로 만들려고 한다.

```bash
terraform init -backend-config=backend.hcl
terraform plan -out=squarek8s.tfplan
terraform apply squarek8s.tfplan
```

Envoy LoadBalancer NSG의 OCID가 틀리면 LoadBalancer가 해당 CDN 트래픽을 받지 못한다. Terraform이 NSG를 새로 만들면 다음 명령으로 OCID를 확인한다. 두 값을 쉼표로 연결해 `networking/gateway/envoy.yaml`의 `oci.oraclecloud.com/oci-network-security-groups`에 넣는다. 변경을 push한다.

```bash
terraform output -raw envoy_lb_nsg_id
terraform output -raw cloudfront_nsg_id
```

OKE NAT 공인 IP가 바뀌면 [CloudFront 관리 권한](cloudfront.md#관리-권한과-원본-대역)의 출발지 제한을 갱신한다.

### 2. kubeconfig 생성

```bash
$(terraform output -raw kubeconfig_command)
export KUBECONFIG=~/.kube/oke-squarek8s
kubectl get nodes
```

### 3. PostgreSQL 준비

Terraform과 ArgoCD는 DB 역할, 스키마, SSM 값을 만들지 않는다.

[PostgreSQL 설치 런북](postgresql-install.md)의 설치, 튜닝, 역할, Tailscale 단계를 수행한다. 서비스 DB는 [서비스 DB 추가 런북](postgresql-service-db.md)으로 만든다. 기존 데이터가 있으면 서비스 DB를 만들지 않고, 애플리케이션을 배포하기 전에 [새 호스트에 복원](postgresql-backup.md#새-호스트에-복원)을 수행한다.

### 4. GitOps 부트스트랩

저장소 루트에서 실행한다.

```bash
export KUBECONFIG=~/.kube/oke-squarek8s
export AWS_ACCESS_KEY_ID=...
export AWS_SECRET_ACCESS_KEY=...
./bootstrap.sh
```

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

모든 ArgoCD Application이 `Synced/Healthy`이고 서비스 readiness probe가 성공하면 구축이 끝난다.

## 관련 문서

- [백업과 복구](../backup-and-recovery.md)
