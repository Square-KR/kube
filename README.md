# Square-KR Kubernetes

OCI OKE와 ArgoCD App-of-Apps로 운영하는 Kubernetes GitOps 저장소다. 저장소 규칙은 [AGENTS.md](AGENTS.md), 문서 목록과 템플릿은 [문서 안내](docs/README.md)에 있다.

## 현재 구성

버전·사양·주소의 기준 문서다. 바뀌면 이 표를 먼저 고친다.

| 구성 | 사양 |
|---|---|
| 리전 | OCI `ap-seoul-1`, AWS SSM은 `ap-northeast-2` |
| OKE | Basic Cluster, Kubernetes `v1.37.1`, Flannel Overlay |
| 워커 | `VM.Standard.A1.Flex` 2대, 각 1 OCPU / 8 GiB / 부트 50 GB 120 VPU (루트 파일시스템 약 30 GiB) |
| 네트워크 | VCN `10.20.0.0/16`, public subnet `10.20.0.0/24`, worker subnet `10.20.1.0/24`, Pod `10.244.0.0/16`, Service `10.96.0.0/16` |
| Bastion + PostgreSQL | `VM.Standard.A1.Flex` 1대, 2 OCPU / 8 GiB / 부트 50 GB 120 VPU, `10.20.0.45`, PostgreSQL 16 |
| PostgreSQL 데이터 | OCI Block Volume 50 GB 120 VPU, 매일 03:00 KST 증분 백업 7일·일요일 백업 4주 보존 |
| 인그레스 | Envoy Gateway, 프록시 2개(노드별 1개) + OCI Flexible Load Balancer 10~100 Mbps, Cloudflare IPv4만 허용하는 NSG |
| 도메인 | Cloudflare proxied `sqr.kr`, `*.sqr.kr`, `mllm.kr` |
| 모니터링 | Datadog `us5.datadoghq.com`. 클러스터 Agent(APM, 컨테이너 로그, OTEL)와 DB 호스트 Agent(호스트 지표, PostgreSQL DBM) |
| 원격 DB 관리 | Tailscale subnet router `10.20.0.0/16` |
| Terraform state | OCI Object Storage 원격 backend |
| 서비스 | `projects/*/*/values.yaml` 파일마다 Application `{service}-{env}`가 하나씩 있다 |

### PostgreSQL 적용 구성

2026-11-19에 호스트에서 확인한 값이다. 자동 보안 업데이트는 2026-12-02에 바꿨다.

| 항목 | 값 |
|---|---|
| 운영체제 | Ubuntu 24.04 LTS ARM64 |
| 인스턴스 | 2 OCPU / 8 GiB |
| PostgreSQL | 16 (Ubuntu 패키지) |
| 데이터 볼륨 | OCI Block Volume 50 GB, ext4, `/var/lib/postgresql` |
| 내부 주소 | `10.20.0.45:5432` |
| 접근 범위 | OKE 워커 서브넷 `10.20.1.0/24`, Tailscale `100.64.0.0/10` |
| 인증 | TLS + SCRAM-SHA-256 |
| 애플리케이션 DB | `square_notification`, `honami` |
| 애플리케이션 역할 | `notification_backend`, `honami` (각 DB 소유자) |
| 모니터링 역할 | `square_datadog` (`pg_monitor`, superuser 아님) |
| 백업 | Block Volume 백업 정책 `squarek8s-postgres-backup` (매일 03:00 KST 증분 7일, 일요일 백업 4주 보존) |
| 원격 관리자 역할 | `square_admin` (superuser, 비밀번호는 로컬 macOS 키체인 `squarek8s-postgresql`) |
| 자동 보안 업데이트 | `unattended-upgrades`, 매주 월요일 04:00 KST (`apt-daily-upgrade.timer` drop-in) |

## 운영 접속

```bash
ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip)
kubectl port-forward svc/argocd-server -n argocd 8080:443
security find-generic-password -a square_admin -s squarek8s-postgresql -w | pbcopy   # PostgreSQL 관리자 비밀번호를 클립보드로
nc -vz 10.20.0.45 5432                                                              # Tailscale 경유 DB 연결
kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath='{.data.password}' | base64 -d
```
