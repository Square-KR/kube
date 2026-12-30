# 저장소 에이전트 규칙

Square-KR의 OCI OKE 클러스터를 ArgoCD App-of-Apps로 운영하는 GitOps 저장소다. 현재 버전, 사양, 주소는 [README](README.md)의 "현재 구성"에 있다. 런북, 기록, backlog는 [문서 안내](docs/README.md)에 있다.

이 파일에는 검사로 막을 수 없는 규칙만 둔다. 구조와 컨벤션은 코드와 검사가 보여 준다. `validate` 워크플로(`.github/workflows/validate.yml`)가 PR마다 매니페스트, 불변 조건, 셸 스크립트, Terraform 형식, 문서를 검사한다. push 전에 같은 단계를 로컬에서 실행한다.

## 하위 문서

- 서비스 배포는 [projects/AGENTS.md](projects/AGENTS.md)를 따른다.
- 공통 chart 수정은 [charts/app/AGENTS.md](charts/app/AGENTS.md)를 따른다.
- 클러스터를 새로 만들면 [새 클러스터 구축](docs/runbooks/new-cluster.md) 런북을 따른다.
- PostgreSQL, Tailscale, DB 호스트 Datadog Agent는 Git 밖에서 호스트에 수동으로 구성한다. 절차는 [PostgreSQL 설치 런북](docs/runbooks/postgresql-install.md)에 있다.

## 불변 조건

바꾸면 장애로 이어지는 설정은 `scripts/check-invariants.sh`와 `scripts/check-repo-conventions.sh`가 검사한다. 각 설정을 지키는 이유는 설정 옆 주석에 있다. 검사가 닿지 않는 조건은 다음과 같다.

- 공개 LB는 [`envoy-bunny`](networking/gateway/envoy-bunny.yaml) 하나다. 80과 443은 Cloudflare IPv4에서만 받는다. 9443은 Bunny IPv4에서만 받고 [호스트별 키](networking/gateway/bunny.yaml)를 검증한다. EnvoyProxy의 Service는 `ClusterIP`로 유지한다. 8443은 외부에 열지 않는다. NSG와 security list에 `0.0.0.0/0` 허용 규칙을 넣지 않는다.
- PostgreSQL 원격 관리는 Tailscale subnet route로만 한다. OCI 콘솔에서도 공인 5432를 열지 않는다.

## 운영 가드레일

- Bunny 원본 주소는 AWS SSM의 `/infrastructure/bunny/origin/url`에 `SecureString`으로 저장한다. Git, 로그, 공개 DNS에 원본 IP를 남기지 않는다. 기존 CloudFront 원본 A 레코드를 복원하지 않는다.
- 비밀번호, 토큰, 개인 키를 YAML, Terraform, 스크립트, 문서에 넣지 않는다. 클러스터 시크릿은 ExternalSecret과 AWS SSM으로 넣는다. PostgreSQL 관리자 비밀번호는 로컬 macOS 키체인에 둔다.
- Terraform은 기존 OCI Object Storage backend의 state로 `plan`을 확인한 뒤 apply한다. 빈 state로 apply하지 않는다.
- `terraform destroy` 전에 PostgreSQL `pg_dump`와 Block Volume 영향을 확인한다.
- 운영 리소스를 `kubectl edit`이나 수동 생성으로 상시 고치지 않는다. Git에 커밋하고 ArgoCD로 sync한다. 작업 중에 임시로 만든 리소스는 작업이 끝나면 지우고 기록에 남긴다.

## 코드와 문서

- 주석은 코드만으로 알 수 없는 이유나 제약에만 한국어로 쓴다. 코드를 다시 말하는 주석, 변경 이력, 작업 상태는 쓰지 않는다.
- 커밋 메시지, PR, 문서는 [작성 규칙](docs/README.md#작성-규칙)과 [PR 템플릿](.github/pull_request_template.md)을 따른다.

## 함께 바꿀 것

다음 변경에는 Git 밖 작업이나 다른 파일 수정이 따른다.

| 바꾸는 것 | 함께 할 일 |
|---|---|
| OKE 버전이나 노드 이미지 | [OKE 업그레이드 런북](docs/runbooks/oke-upgrade.md)을 따르고 README "현재 구성"을 고친다 |
| 워커 노드 교체 | 새 노드의 부트 볼륨은 VPU 10이다. [워커 교체](docs/runbooks/oke-upgrade.md#4-워커-교체) 단계대로 OCI CLI로 120으로 올린다 |
| Envoy LB NSG 재생성 | [원본 접근 대역 갱신](docs/runbooks/bunny-origin-nsg.md)에 따라 `terraform output -raw bunny_lb_nsg_ids`를 `networking/gateway/envoy-bunny.yaml`의 NSG 어노테이션에 넣는다 |
| Envoy LB 재생성 | [원본과 DNS 변경](docs/runbooks/new-cluster.md#5-원본과-dns-변경)에 따라 SSM의 공용 원본 주소와 ArgoCD의 프록시 A 레코드를 갱신한다. 공개 앱의 CNAME은 유지한다 |
| Bunny 원본 IP 대역 | [원본 접근 대역 갱신](docs/runbooks/bunny-origin-nsg.md)에 따라 IPv4 목록을 갱신하고 Terraform plan과 apply를 수행한다 |
| OKE NAT 공인 IP 변경 | [CloudFront 관리 권한](docs/runbooks/cloudfront.md#관리-권한과-원본-대역)의 출발지 제한을 갱신한다 |
| Cloudflare IP 대역 | `terraform/main.tf`의 `cloudflare_ipv4_cidrs`를 고치고 apply한다 |
| 새 도메인 | [서비스 배포 규칙](projects/AGENTS.md)에 따라 Gateway 리스너와 라우트, 원본 인증을 확인한다. [Bunny 호스트 등록](charts/bunny/README.md)과 인증서 검증 후 DNS 전용 CNAME을 만든다. README "현재 구성"을 고친다 |
| Envoy Gateway 차트 버전 | ArgoCD는 `gateway.envoyproxy.io` CRD를 관리하지 않는다. 같은 버전의 CRD를 먼저 수동으로 적용한다 |
| Gateway API 버전 | Envoy Gateway가 그 버전을 지원하는지 먼저 확인한다 |
| ArgoCD 설정 | ArgoCD는 스스로를 관리하지 않는다. `bootstrap/argocd/values.yaml`을 고치고 `helm diff`로 확인한 뒤 `helmfile apply`를 실행한다 |
| 서비스 DB 추가 | PostgreSQL 런북의 [서비스 DB 추가](docs/runbooks/postgresql-service-db.md) 절차를 따른다 |
| Bastion 재생성 | [PostgreSQL 준비](docs/runbooks/new-cluster.md#3-postgresql-준비)에서 데이터 상태에 맞는 절차를 따른다. 공인 IP가 바뀔 수 있다 |

## 자주 쓰는 명령

```bash
export KUBECONFIG=~/.kube/oke-squarek8s
kubectl -n argocd patch app <app-name> -p '{"operation":{"sync":{}}}' --type merge

cd terraform && terraform init -backend-config=backend.hcl && terraform plan

ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip)
```
