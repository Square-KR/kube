# 서비스 배포 설정 표준화와 ApplicationSet 통합

| 항목 | 내용 |
|---|---|
| 일시 | 2026-12-19 13:11 ~ 13:46 KST |
| 유형 | 작업 |
| 대상 | `charts/app`, `projects/`, 서비스 `honami`, `potato-diary`, `notification-backend` |
| 상태 | 완료 |

## 요약

서비스마다 복사하던 ExternalSecret, HTTPRoute, 기본 values를 공통 chart로 옮겼다. 서비스별 ApplicationSet 3개는 `services` 하나로 합쳤다. 이제 새 서비스는 `projects/{service}/{env}/values.yaml` 하나로 배포된다. 통합 중 `projects` 앱의 include 패턴이 새 파일을 잡지 못해 auto-sync가 9분간 멈췄다. 서비스 중단은 없었다.

## 영향

- 13:33에 세 서비스가 한 번 blue-green 재배포됐다. Pod template에 `PORT`가 추가되고 notification-backend의 probe timeout이 바뀌었기 때문이다.
- 13:36 ~ 13:45 `projects` 앱이 `SyncError`로 auto-sync를 건너뛰었다. 이 동안 클러스터 상태는 13:36 이전 그대로였다.

## 타임라인

| 시각 (KST) | 내용 |
|---|---|
| 13:11 | #19 머지. 세 Application의 `resources-finalizer`가 빠진 것을 확인 |
| 13:33 | #18 머지. 세 Rollout이 `Healthy`, 외부 health check 200 |
| 13:36 | #21 머지. `projects` 앱이 `auto-sync will wipe out all resources`로 sync를 건너뜀 |
| 13:45 | #22 머지. `services` ApplicationSet 생성, 옛 ApplicationSet 3개 prune |
| 13:45 | 세 Application이 `services` 소유로 다시 생성되고 `Synced/Healthy` |

## 배경과 원인

- 서비스마다 ApplicationSet 78줄, ExternalSecret 19줄, HTTPRoute 25줄을 복사했다. 서비스마다 다른 값은 이름, 환경, 도메인뿐이었다.
- ApplicationSet 통합은 [정리 기록](2026-11-19-repo-and-cluster-cleanup.md)에서 `resources-finalizer` 때문에 미뤘다. ApplicationSet을 지우면 Application이 지워지고, finalizer가 있으면 Rollout과 Service까지 지워진다. 그래서 finalizer를 먼저 뺐다.
- SyncError 원인: ArgoCD는 directory include 패턴을 앱 경로 기준 상대 경로에 gobwas glob으로 맞춘다(v3.6.1 `reposerver/repository/repository.go`). `projects/applicationset.yaml`의 상대 경로는 `applicationset.yaml`이라 `**/{application,applicationset}.yaml`과 맞지 않았다. ArgoCD가 본 desired 상태가 ApplicationSet 0개였고, 전부 지우는 sync라서 auto-sync가 거부했다.

## 조치

| 커밋 | 내용 |
|---|---|
| `109c48a` | ApplicationSet template에서 finalizer 제거, `preserveResourcesOnDeletion: true` |
| `b340ea0` | chart가 ExternalSecret, HTTPRoute를 만들고 pull secret, 이미지 주소, `PORT`, health check 기본값을 채움. 서비스 파일 5개 삭제. 검증 스크립트가 환경 namespace로 렌더 |
| `6e1f444` | git files generator(`projects/*/*/values.yaml`)를 쓰는 `services` ApplicationSet 하나로 통합. 서비스 공통 `projects/{service}/values.yaml` 지원 |
| `d55d26d` | `projects` 앱 include를 `{application.yaml,applicationset.yaml,**/application.yaml,**/applicationset.yaml}`로 수정 |

## 검증

- 머지 전 변경 전후 chart 렌더링을 비교했다. 리소스 종류, 이름, namespace가 모두 같았다.
- 머지 전 클러스터 server-side dry-run으로 ExternalSecret, HTTPRoute, Rollout, 새 ApplicationSet을 확인했다.
- 머지 전 generator가 만들 Application을 스크립트로 계산해 클러스터 Application과 비교했다. 이름이 같았고, 차이는 서비스 공통 values 파일과 `component` 라벨 제거뿐이었다.
- include 패턴은 ArgoCD와 같은 `github.com/gobwas/glob` v0.2.3으로 현재 트리와 이전 트리에 맞춰 봤다.
- 13:46 확인 결과:
  - ApplicationSet은 `services`만 남았다.
  - 세 Application은 `services` 소유, finalizer 없음, `Synced/Healthy`다.
  - Pod는 13:33에 만든 것 그대로이고 재시작 0회다.
  - ExternalSecret은 모두 `SecretSynced`, HTTPRoute는 `Accepted`다.
  - `https://mllm.kr/api/health`, `https://potato-api-prod.sqr.kr/healthz`는 200이다.

## 결정 사항

- `preserveResourcesOnDeletion: true`를 계속 둔다. ApplicationSet 하나가 모든 서비스를 소유하므로, generator 결과가 비어도 리소스가 지워지지 않게 한다. 서비스를 내릴 때 남는 리소스는 [projects/AGENTS.md](../../projects/AGENTS.md)의 제거 절차로 지운다.
- Namespace 메타데이터는 별도 파일로 빼지 않고 ApplicationSet template의 `managedNamespaceMetadata`에 둔다. template이 하나라 중복이 없다.

## 후속 작업

- App-of-Apps include 패턴 검증
