# 남은 일

새 항목은 우선순위에 맞는 위치에 추가한다. 끝난 항목은 지우고, 완료 내용은 커밋이나 기록에 남긴다.

| 우선순위 | 항목 | 내용 | 출처 |
|---|---|---|---|
| 높음 | Bunny 오탐 확인 | 기존 로그에서 Google 로그인, WebP 업로드, 결제 알림의 실패 기록을 확인한다. 공유 IP의 차단 사례는 두 콜백의 `GET` 예외와 대조해 WAF, Pull Zone별 요청 제한, 원본 앱 중 원인을 구분한다. 직접 요청은 공개 호스트의 HTTPS 응답과 HTTP 리디렉션 확인으로 한정한다 | [Bunny 운영 상태 확인](../charts/bunny/README.md#운영-상태-확인) |
| 높음 | Envoy 배포 여유 | 2026-12-31 기준 두 노드의 할당 가능 CPU는 각각 840m이고 요청량을 뺀 여유는 114m와 159m다. Envoy는 리비전별로 파드를 노드마다 분산해야 한다. 배포 전에 두 노드 각각에 새 파드 한 개분의 CPU 110m와 메모리 544Mi가 남는지 확인한다. 이전 파드가 종료되면 노드별 여유를 다시 계산한다 | [Envoy 배치 제약](../networking/gateway/envoy.yaml) |
| 높음 | `BestEffort` 파드의 `requests` | 2026-12-31 기준 `kube-system` 밖에 ArgoCD의 `application-controller`, `repo-server`, Redis와 Datadog 노드 Agent 2개, Cluster Agent까지 6개가 남았다. 새 공급자와 기동 구간을 포함해 변경 후 7일간 Datadog에서 컨테이너별 CPU P95와 메모리 P99를 구한다. 배포 중 파드 배치별로 Envoy 여유를 확보할 수 있을 때만 요청량을 단계별로 적용한다. 단일 Redis는 임시 저장소를 쓰고 준비 상태 검사가 없어 교체 전에 캐시 재구성 중 ArgoCD 가용성을 먼저 검증한다 | [노드 CPU 포화 기록](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 중간 | Bunny 원본 대역 감시 | 2026-12-31 기준 Terraform에 선언한 IPv4 대역은 한도 480개 중 454개다. 공식 목록과의 차이와 NSG별 교체 중 최대 규칙 수를 확인한다. 변경 감지 단계에서는 목록이나 인프라를 수정하지 않는다 | [원본 접근 대역 갱신](runbooks/bunny-origin-nsg.md) |
| 중간 | Bunny 호스트 등록 | 격리 환경에서 기존 Pull Zone ID와 `Shield`의 외부 ID를 대조한다. 호스트 연결 후 TLS 인증서를 발급하고 `managed` 전환 뒤 인증서와 HTTP 리디렉션을 확인한다. 새 Pull Zone 생성 절차는 별도로 검증한다 | [호스트 등록](../charts/bunny/README.md#호스트-등록) |
| 중간 | Bunny 공급자 포크 | 원본 저장소와 포크의 변경점을 대조한다. 다음 리비전 승인 전에 두 공급자의 ARM64 이미지와 CRD 차이를 확인하고 격리 환경에서 기존 리소스의 동기화를 시험한다 | [공급자 설치](../charts/bunny-platform/README.md) |
| 중간 | cert-manager 호환성 | 2026-12-31 기준 OKE `1.37.1`에서 쓰는 `1.21.3`과 업그레이드 후보 `1.22.0`의 지원 범위와 CRD 차이를 확인한다. 업그레이드 전후에 인증서 4개의 `Ready`와 갱신 시각을 대조한다 | [cert-manager Application](../system/cert-manager/application.yaml) |
| 중간 | OCI 보안 목록 | 2026-12-31 기준 현행 LB와 맞지 않는 NodePort 규칙은 워커 수신 3건과 공용 서브넷 송신 3건이다. 기존 Object Storage backend의 state가 비어 있지 않은지 확인한다. 두 보안 목록의 `ignore_changes`를 제외한 `terraform plan`에서 이 6건 외에 차이가 있으면 중단한다 | [보안 목록 선언](../terraform/main.tf) |
| 중간 | Envoy LB 설정 정리 계획 | `ClusterIP`에 남은 LB 어노테이션과 두 곳에 적은 Cloudflare NSG OCID의 참조를 추적한다. 공개 LB와 NSG 연결을 유지하도록 불변 조건 검사와 런북을 함께 고칠 범위만 정한다 | [EnvoyProxy](../networking/gateway/envoy.yaml), [불변 조건 검사](../scripts/check-invariants.sh) |
| 중간 | 임시 리소스 점검 | OCI와 클러스터의 임시 리소스, 로컬 작업 파일을 대조한다. 소유자와 사용처를 확인한 뒤 정리 후보를 구분한다. 소유자가 불분명하면 보존한다 | [운영 가드레일](../AGENTS.md#운영-가드레일) |
| 중간 | DB 호스트 Datadog 태그 | 호스트의 `env:dev` 태그가 운영 DB 지표에도 붙는 원인을 확인한다. 태그 수정 전후에 개발 DB와 운영 DB 지표가 환경별로 구분되는지 확인한다 | [DB 지표 수집 기록](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 중간 | 덤프 만료 확인 | `squarek8s-postgres-dumps`의 30일 만료 규칙이 실제로 지우는지 확인하지 않았다. 2027-01-26 이후 가장 오래된 덤프가 30일 안팎인지 목록으로 확인한다 | [PostgreSQL 백업과 복원 런북](runbooks/postgresql-backup.md#2-논리-백업) |
| 낮음 | 새 클러스터 구축 검증 | 격리 환경에서 DB 준비부터 GitOps 부트스트랩까지 시험하고 앱 동기화와 HTTPS 응답을 확인한다 | [새 클러스터 구축 런북](runbooks/new-cluster.md) |
| 낮음 | PostgreSQL 볼륨을 잃은 경우의 복원 | [볼륨을 잃은 경우](runbooks/postgresql-backup.md#볼륨을-잃은-경우)는 state 사본으로 `terraform plan`만 확인했다. DB 호스트를 새로 만들 때 백업에서 볼륨을 복원하고 DB별 접속과 복원 시점을 확인한다 | [모든 서비스 DB를 되돌리는 절차 시험](incidents/2026-12-25-postgresql-full-restore-test.md) |
| 낮음 | SELinux 모드 불일치 | 워커의 `/etc/selinux/config`는 `enforcing`인데 런타임은 `Permissive`다. Enforcing 전환은 hostPath를 쓰는 모든 워크로드를 검증한 뒤에 한다 | [워커 노드 DiskPressure](incidents/2026-09-10-disk-pressure.md) |
| 낮음 | ClusterSecretStore 범위 | 네임스페이스별로 `aws-ssm` 참조를 조사한다. 사용 범위를 좁힐 때 영향을 받는 `ExternalSecret` 목록을 확인한다 | [클러스터 구성 점검 기록](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | Gateway 라우트 범위 | 80과 443 리스너에 연결한 라우트의 네임스페이스를 대조한다. 허용 범위를 좁혀도 유지해야 할 연결을 정리한다 | [클러스터 구성 점검 기록](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | GitHub Actions 고정 | 태그로 참조하는 액션의 커밋 SHA를 확인한다. SHA 고정 후 기존 워크플로가 통과하는지 확인한다 | [클러스터 구성 점검 기록](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | OCI 네트워크 구성 | 2026-11-19 점검에서 남긴 네트워크 권장 사항을 현재 구성과 대조해 미해결 항목을 추린다 | [클러스터 구성 점검 기록](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
| 낮음 | AppProject 분리 | `default`를 쓰는 앱별로 소스와 대상 네임스페이스, 클러스터 리소스를 조사한다. 분리할 때 동기화가 막히는 앱을 확인한다 | [클러스터 구성 점검 기록](incidents/2026-11-19-gitops-drift-and-node-cpu.md) |
