# 남은 일

새 항목은 우선순위에 맞는 위치에 추가한다. 끝난 항목은 지우고, 완료 내용은 커밋이나 기록에 남긴다.

| 우선순위 | 항목 | 내용 | 출처 |
|---|---|---|---|
| 높음 | 시스템 파드 resource requests | `kube-system`을 제외한 시스템 컨테이너 대부분이 requests 없이 BestEffort로 실행된다. 스케줄러가 노드 여유를 판단하지 못해 한 노드에 몰릴 수 있다. 2026-11-19 kubelet 무응답의 배경이다 | [저장소와 클러스터 정리](incidents/2026-11-19-repo-and-cluster-cleanup.md) |
| 높음 | 개인정보 처리방침 대조 | `domain-frontend`와 `honami`의 Cloudflare 중계 설명을 실제 AWS 처리 경로와 대조한다 | [CloudFront 전환](incidents/2026-12-30-cloudfront-cutover.md) |
| 중간 | CloudFront 운영 검증 | DNS, HTTPS, 비로그인 요청은 검증했다. 테스트 계정과 샌드박스를 준비한 뒤 로그인, 업로드, 결제 알림을 검증한다 | [CloudFront 전환](incidents/2026-12-30-cloudfront-cutover.md) |
| 중간 | CloudFront 운영 관찰 | 트래픽이 쌓이면 WAF 오탐과 배포별 사용량을 확인한다 | [CloudFront 전환](incidents/2026-12-30-cloudfront-cutover.md) |
| 중간 | CloudFront 원본과 복구 경로 | 운영 검증을 마친 뒤 복구용 기존 앱 라우트의 유지 여부를 결정한다. AWS 원본 대역 변경을 감지할 방법을 정한다 | [CloudFront 전환](incidents/2026-12-30-cloudfront-cutover.md) |
| 중간 | DB 호스트 Datadog 태그 | 호스트 Agent의 `env:dev` 태그가 prod `honami` DB 지표에도 붙는다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 중간 | prod honami 단일 레플리카 | 노드 drain 중 약 1분 503을 반환했다. 학교 계정 수집기와 요청 제한이 프로세스 메모리에 상태를 저장한다. 상태 공유와 수집기 중복 실행 방지를 먼저 검증한다. 그 뒤 레플리카 2개와 노드 분산을 시험한다 | [OKE 1.37 업그레이드와 시스템 컴포넌트 정리](incidents/2026-11-19-oke-1.37-upgrade.md) |
| 중간 | cert-manager 1.22 | 1.21.3이 지원하는 Kubernetes는 1.33부터 1.36까지다. 1.37을 지원 목록에 올린 1.22가 나오면 올린다 | [OKE 1.37 업그레이드와 시스템 컴포넌트 정리](incidents/2026-11-19-oke-1.37-upgrade.md) |
| 중간 | OCI 보안 목록 잔여 규칙 | Cloud Controller가 예전에 추가한 NodePort 규칙(worker ingress 3건, public egress 3건)이 남아 있다. `terraform/main.tf`의 `ignore_changes`를 빼고 plan으로 삭제 범위를 확인한 뒤 정리한다 | [저장소와 클러스터 정리](incidents/2026-11-19-repo-and-cluster-cleanup.md) |
| 중간 | 덤프 만료 확인 | `squarek8s-postgres-dumps`의 30일 만료 규칙이 실제로 지우는지 확인하지 않았다. 2027-01-26 이후 가장 오래된 덤프가 30일 안팎인지 목록으로 확인한다 | [PostgreSQL 백업과 복원 런북](runbooks/postgresql-backup.md#2-논리-백업) |
| 낮음 | 새 클러스터 구축 검증 | 격리 환경에서 데이터 준비부터 부트스트랩까지 시험한다. 기존 볼륨을 새 호스트에 연결하는 경로와 새 호스트의 전체 덤프 복원은 미검증이다 | [새 클러스터 구축](runbooks/new-cluster.md) |
| 낮음 | PostgreSQL 볼륨을 잃은 경우의 복원 | [볼륨을 잃은 경우](runbooks/postgresql-backup.md#볼륨을-잃은-경우)는 state 사본으로 `terraform plan`만 확인했다. DB 호스트를 새로 만들 일이 있을 때 함께 시험한다 | [모든 서비스 DB를 되돌리는 절차 시험](incidents/2026-12-25-postgresql-full-restore-test.md) |
| 낮음 | SELinux 모드 불일치 | 워커의 `/etc/selinux/config`는 `enforcing`인데 런타임은 `Permissive`다. Enforcing 전환은 hostPath를 쓰는 모든 워크로드를 검증한 뒤에 한다 | [워커 노드 DiskPressure](incidents/2026-09-10-disk-pressure.md) |
| 낮음 | ArgoCD admin 계정 | `argocd-initial-admin-secret`이 남아 있고 admin 계정을 그대로 쓴다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | ClusterSecretStore 범위 | `aws-ssm`을 모든 네임스페이스가 쓸 수 있다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | Gateway route 허용 범위 | 80과 443의 listener가 `allowedRoutes.namespaces.from: All`이다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | GitHub Actions 고정 | action을 태그로 참조한다. 커밋 SHA로 고정한다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | OCI 네트워크 구성 | 2026-11-19 점검에서 권장 사항과 다르다고 표시한 OCI 네트워크 구성을 항목별로 다시 검토한다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | AppProject 분리 | 모든 Application이 `default` AppProject를 쓴다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
