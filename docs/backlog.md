# 남은 일

새 항목은 우선순위에 맞는 위치에 추가한다. 끝난 항목은 지우고, 완료 내용은 커밋이나 기록에 남긴다.

| 우선순위 | 항목 | 내용 | 출처 |
|---|---|---|---|
| 높음 | 시스템 파드 resource requests | `kube-system`을 제외한 시스템 컨테이너 대부분이 requests 없이 BestEffort로 실행된다. 스케줄러가 노드 여유를 판단하지 못해 한 노드에 몰릴 수 있다. 2026-11-19 kubelet 무응답의 배경이다 | [저장소와 클러스터 정리](incidents/2026-11-19-repo-and-cluster-cleanup.md) |
| 중간 | PostgreSQL 운영 볼륨 교체 절차 | 백업 내용은 별도 볼륨으로 검증했다. [운영 볼륨 복원](runbooks/postgresql-backup.md#3-운영-볼륨-복원) 단계의 볼륨 교체와 Terraform state 정렬은 수행하지 않았다. 구체적인 명령으로 정리하고 다운타임을 잡아 시험한다 | [PostgreSQL 볼륨 백업 복원 시험](incidents/2026-11-19-postgresql-restore-test.md) |
| 중간 | DB 호스트 Datadog 태그 | 호스트 Agent의 `env:dev` 태그가 prod `honami` DB 지표에도 붙는다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 중간 | prod honami 단일 레플리카 | replicas 1이라 노드 drain 때 약 1분 503이 난다. replicas 2와 노드별 분산을 검토한다. 새 노드의 이미지 pull 시간도 영향을 준다 | [OKE 1.37 업그레이드와 시스템 컴포넌트 정리](incidents/2026-11-19-oke-1.37-upgrade.md) |
| 중간 | cert-manager 1.22 | 1.21.3이 지원하는 Kubernetes는 1.33부터 1.36까지다. 1.37을 지원 목록에 올린 1.22가 나오면 올린다 | [OKE 1.37 업그레이드와 시스템 컴포넌트 정리](incidents/2026-11-19-oke-1.37-upgrade.md) |
| 중간 | OCI 보안 목록 잔여 규칙 | Cloud Controller가 예전에 추가한 NodePort 규칙(worker ingress 3건, public egress 3건)이 남아 있다. `terraform/main.tf`의 `ignore_changes`를 빼고 plan으로 삭제 범위를 확인한 뒤 정리한다 | [저장소와 클러스터 정리](incidents/2026-11-19-repo-and-cluster-cleanup.md) |
| 중간 | App-of-Apps include 패턴 검증 | `validate-manifests.sh`는 `_application.yaml`의 `directory.include`가 실제로 어떤 파일을 잡는지 확인하지 않는다. 2026-12-19에는 최상위 `applicationset.yaml`이 빠져 auto-sync가 멈췄다. ArgoCD와 같은 gobwas glob으로 패턴별 매칭 결과를 검사한다 | [서비스 배포 설정 표준화와 ApplicationSet 통합](incidents/2026-12-19-app-chart-standard.md) |
| 낮음 | SELinux 모드 불일치 | 워커의 `/etc/selinux/config`는 `enforcing`인데 런타임은 `Permissive`다. Enforcing 전환은 hostPath를 쓰는 모든 워크로드를 검증한 뒤에 한다 | [워커 노드 DiskPressure](incidents/2026-09-10-disk-pressure.md) |
| 낮음 | ArgoCD admin 계정 | `argocd-initial-admin-secret`이 남아 있고 admin 계정을 그대로 쓴다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | ClusterSecretStore 범위 | `aws-ssm`을 모든 네임스페이스가 쓸 수 있다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | Gateway route 허용 범위 | 모든 listener가 `allowedRoutes.namespaces.from: All`이다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | GitHub Actions 고정 | action을 태그로 참조한다. 커밋 SHA로 고정한다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | OCI 네트워크 구성 | 2026-11-19 점검에서 권장 사항과 다르다고 표시한 OCI 네트워크 구성을 항목별로 다시 검토한다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | AppProject 분리 | 모든 Application이 `default` AppProject를 쓴다 | [시크릿 자동 재시작 실패, 노드 CPU 포화, 시스템 구성 정리](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
