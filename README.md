# Square-KR Kubernetes

OCI OKE와 ArgoCD App-of-Apps로 운영하는 Kubernetes GitOps 저장소다. 저장소 규칙은 [AGENTS.md](AGENTS.md), 문서 목록과 템플릿은 [문서 안내](docs/README.md)에 있다.

## 아키텍처

```mermaid
flowchart LR
    Public[공개 웹과 API] --> CF[CloudFront와 AWS WAF]
    Admin[운영 도구] --> Proxy[Cloudflare 프록시]
    CF -->|8443| LB[OCI Load Balancer]
    Proxy -->|80과 443| LB
    LB --> Envoy[OKE Envoy Gateway]
    Envoy --> Apps[서비스와 운영 도구]
    Apps --> DB[Bastion PostgreSQL]
    Git[Git] --> Argo[ArgoCD] --> Apps
    SSM[AWS SSM] --> ESO[External Secrets] --> Apps
```

## 운영 런북

- [새 클러스터 구축](docs/runbooks/new-cluster.md)과 [OKE 업그레이드](docs/runbooks/oke-upgrade.md)
- [서비스 시크릿 등록](docs/runbooks/service-secrets.md)과 [서비스 제거](docs/runbooks/remove-service.md)
- [PostgreSQL 설치](docs/runbooks/postgresql-install.md), [서비스 DB 추가](docs/runbooks/postgresql-service-db.md), [백업과 복원](docs/runbooks/postgresql-backup.md)
- [CloudFront 정책 변경과 복구](docs/runbooks/cloudfront.md), [GitHub Actions 러너 운영과 복구](docs/runbooks/garm.md)

## 현재 구성

버전, 사양, 주소의 기준 문서다. 값이 바뀌면 이 표를 먼저 고친다.

| 구성 | 사양 |
|---|---|
| 리전 | OCI `ap-seoul-1`, AWS SSM은 `ap-northeast-2` |
| OKE | Basic Cluster, Kubernetes `v1.37.1`, Flannel Overlay |
| 워커 | `VM.Standard.A1.Flex` 2대. 각 노드는 1 OCPU, 8 GiB 메모리, 부트 볼륨 50 GB 120 VPU이고 루트 파일시스템은 약 30 GiB다 |
| 워커 로그 보존 | `/var/log/messages`가 쌓이면 작은 루트 파일시스템에 DiskPressure가 난다. `terraform/worker-init.sh`가 node pool user_data로 보존 정책을 설치한다. 실행 중인 노드에는 `sudo bash -s -- --settings-only < terraform/worker-init.sh`로 적용한다. 배경은 [워커 노드 DiskPressure 기록](docs/incidents/2026-09-10-disk-pressure.md)에 있다 |
| 워커 이미지 정리 | 루트 파일시스템 사용률이 70%를 넘으면 kubelet이 쓰지 않는 이미지를 60%까지 지운다. 워커 로그 보존과 같은 스크립트로 설치하고 적용한다. 적용할 때 kubelet이 재시작한다. 배경은 [워커 노드 이미지 정리](docs/incidents/2026-12-25-worker-image-cleanup.md)에 있다 |
| 네트워크 | VCN `10.20.0.0/16`, public subnet `10.20.0.0/24`, worker subnet `10.20.1.0/24`, Pod `10.244.0.0/16`, Service `10.96.0.0/16` |
| Bastion과 PostgreSQL | `VM.Standard.A1.Flex` 1대, 2 OCPU, 8 GiB 메모리, 부트 볼륨 50 GB 120 VPU, 내부 주소 `10.20.0.45` |
| PostgreSQL 데이터 | OCI Block Volume 50 GB 120 VPU |
| PostgreSQL 백업 | Block Volume 백업 정책 `squarek8s-postgres-backup`. 매일 03:00 KST에 증분 백업하고 7일 보존한다. 일요일 백업은 4주 보존한다. 최신 백업이 30시간을 넘거나 점검이 끊기면 Datadog이 이메일로 알린다 |
| PostgreSQL 덤프 | 매시간 역할과 모든 서비스 DB를 비공개 버킷 `squarek8s-postgres-dumps`에 올리고 30일 보존한다. 3시간 동안 성공이 없으면 Datadog이 이메일로 알린다 |
| 인그레스 | Envoy Gateway 프록시 2개(노드별 1개), OCI Flexible Load Balancer 10~100 Mbps, Cloudflare 전용 80과 443, CloudFront 원본 전용 8443 |
| 도메인 | [CloudFront](docs/cloudfront-migration.md)에서 `sqr.kr`, `domain-api.sqr.kr`, `potato-api-prod.sqr.kr`, `mllm.kr` 처리. Cloudflare 프록시에서 `argocd.sqr.kr`, `garm.sqr.kr` 처리 |
| 엣지 정책 | [CloudFront 정책](docs/cloudfront-migration.md#프로젝트별-설정), ACK WAFv2 `1.11.0`, `cloudfront` 네임스페이스. [`cloudfront-policy` CronJob](docs/runbooks/cloudfront.md)이 2분마다 캐시와 함수를 확인한다 |
| 모니터링 | Datadog `us5.datadoghq.com`. 클러스터 Agent(APM, 컨테이너 로그, OTEL)와 DB 호스트 Agent(호스트 지표, PostgreSQL DBM) |
| 원격 DB 관리 | Tailscale subnet router `10.20.0.0/16` |
| Terraform state | OCI Object Storage 원격 backend |
| 서비스 | `projects/*/*/values.yaml` 파일마다 Application `{service}-{env}`가 하나씩 있다 |

### PostgreSQL 적용 구성

2026-11-19에 호스트에서 확인한 값이다. 자동 보안 업데이트 행은 2026-12-02, 애플리케이션 DB와 역할은 2026-12-25에 확인한 값이다. 인스턴스, 주소, 볼륨, 백업 정책은 위 표에 있다.

| 항목 | 값 |
|---|---|
| 운영체제 | Ubuntu 24.04 LTS ARM64 |
| PostgreSQL | 16, Ubuntu 패키지 |
| 데이터 디렉터리 | ext4 데이터 볼륨을 `/var/lib/postgresql`에 마운트 |
| 포트 | `5432` |
| 접근 범위 | OKE 워커 서브넷 `10.20.1.0/24`, Tailscale `100.64.0.0/10` |
| 인증 | TLS와 SCRAM-SHA-256 |
| 애플리케이션 DB | `square_notification`, `honami`, `potato_diary`, `domain_prod`, `garm`. `garm`은 `PUBLIC` 접속을 막는다 |
| 애플리케이션 역할 | `notification_backend`, `honami`, `potato_diary`, `domain_backend`, `garm`. 각 역할이 자기 DB를 소유한다 |
| 모니터링 역할 | `square_datadog`. `pg_monitor` 역할을 가지고 superuser가 아니다 |
| 원격 관리자 역할 | `square_admin`. superuser이고 비밀번호는 로컬 macOS 키체인 `squarek8s-postgresql`에 있다 |
| 자동 보안 업데이트 | `unattended-upgrades`, 매주 월요일 04:00 KST. `apt-daily-upgrade.timer` drop-in으로 설정한다 |

## 운영 접속

```bash
ssh -i ~/.ssh/squarek8s ubuntu@$(cd terraform && terraform output -raw bastion_public_ip)
kubectl port-forward svc/argocd-server -n argocd 8080:443
security find-generic-password -a square_admin -s squarek8s-postgresql -w | pbcopy   # PostgreSQL 관리자 비밀번호를 클립보드로
nc -vz 10.20.0.45 5432                                                              # Tailscale 경유 DB 연결
kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath='{.data.password}' | base64 -d
```
