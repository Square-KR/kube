# PROJECTS

## OVERVIEW

`projects/`는 서비스 배포 정의다. ApplicationSet `services` 하나가 `projects/{service}/{env}/values.yaml`마다 Application `{service}-{env}`를 만들고, 워크로드는 공통 chart `charts/app`으로 배포한다. 서비스나 환경을 추가할 때 이 디렉터리 밖의 파일은 고치지 않는다.

## SERVICES

| 서비스 | 환경 | 네임스페이스 | 외부 주소 | 비고 |
|---|---|---|---|---|
| `notification-backend` | `dev` | `dev` | 없음 (클러스터 내부 `notification-backend.dev.svc.cluster.local`) | |
| `honami` | `prod` | `prod` | `mllm.kr` | replicas 1 고정 |
| `potato-diary` | `prod` | `prod` | `potato-api-prod.sqr.kr` | 메모리 1Gi, replicas 2. 전환 중 4Gi 요청 |

## FILES

| 파일 | 역할 |
|---|---|
| `_application.yaml` | `projects/` 아래 `application.yaml`, `applicationset.yaml` 수집 |
| `applicationset.yaml` | 모든 서비스·환경의 ArgoCD Application 생성 |
| `{service}/values.yaml` | 선택. 서비스의 모든 환경에 공통인 chart 값 |
| `{service}/{env}/values.yaml` | 필수. 이 파일이 있으면 Application이 생긴다. 이미지 배포 워크플로가 `image.version`을 고친다 |
| `{service}/{env}/*.yaml` | 선택. chart가 만들지 않는 서비스 전용 매니페스트 |

## CONVENTIONS

- 서비스 이름은 디렉터리 이름, 환경 이름은 하위 디렉터리 이름이다. Helm `releaseName`은 서비스 이름, namespace는 환경 이름이다.
- Helm 값은 chart 기본값, `{service}/values.yaml`, `{service}/{env}/values.yaml` 순서로 덮는다. `values.yaml`에는 앞 단계와 다른 값만 쓴다.
- Application은 source 세 개를 묶는다: repo ref, `charts/app` Helm source, 환경 디렉터리(`directory.exclude: values.yaml`). Kustomize는 쓰지 않는다.
- ApplicationSet template의 Service `rollouts-pod-template-hash` 셀렉터와 Rollout `reloader.stakater.com/last-reloaded-from` 어노테이션 `ignoreDifferences`, `RespectIgnoreDifferences=true`를 유지한다. 빠지면 blue-green 전환과 시크릿 변경 후 자동 재시작이 selfHeal로 되돌려진다.
- ApplicationSet은 `preserveResourcesOnDeletion: true`이고 template에 finalizer가 없다. Application이 지워져도 배포된 리소스는 남는다. 모든 서비스를 한 ApplicationSet이 소유하므로 generator 경로를 잘못 바꿔 결과가 비어도 prod가 내려가지 않게 하려는 것이다.
- `managedNamespaceMetadata`에는 `square-kr.io/ghcr-pull-secret: "true"`와 Pod Security `enforce`·`audit`·`warn: restricted`를 둔다. `*-version` 라벨은 두지 않는다.
- ExternalSecret과 HTTPRoute는 chart가 만든다. 동작은 [charts/app/AGENTS.md](../charts/app/AGENTS.md)에 있다. SSM 값을 바꾸면 최대 1시간 안에 Secret이 갱신되고 Reloader가 재배포한다.
- 이미지는 `linux/arm64` manifest를 포함해야 한다. 서비스 저장소가 `deploy-image` `repository_dispatch`(`service`, `environment`, `version`)를 보내면 워크플로가 `image.version`을 커밋한다.

## 새 서비스·환경 추가

1. SSM `/{env}/{service}/`에 시크릿을 넣는다. DB가 필요하면 [PostgreSQL 런북](../docs/runbooks/postgresql.md#서비스-db-추가)의 서비스 DB 추가 절차를 먼저 한다.
2. `{service}/{env}/values.yaml`을 만든다. 최소 `image.version`이 필요하고, 외부 노출이 필요하면 `route.hostnames`와 `route.sectionName`을 넣는다. 새 도메인이면 Gateway listener와 Cloudflare 레코드도 확인한다.
3. `scripts/validate-manifests.sh`를 실행한다.
4. 위 SERVICES 표를 고친다.

## 서비스·환경 제거

`preserveResourcesOnDeletion` 때문에 디렉터리를 지워도 리소스는 남아 계속 트래픽을 받는다. 미검증이다.

1. `{service}/{env}/` 디렉터리를 지우고 머지한다. Application `{service}-{env}`가 사라졌는지 확인한다.
2. 남은 리소스를 지운다.

   ```bash
   kubectl -n {env} delete rollout,service,externalsecret,httproute -l app.kubernetes.io/instance={service}
   ```

3. SSM `/{env}/{service}/`, 서비스 DB, Cloudflare 레코드를 정리하고 SERVICES 표를 고친다.

## DO NOT

- 서비스별 pull secret을 만들지 않는다.
- 서비스마다 ApplicationSet이나 배포 템플릿을 복사하지 않는다.
- `values.yaml`에 시크릿 값을 넣지 않는다.
- `projects/*/*/`에 환경이 아닌 디렉터리를 두고 `values.yaml`을 넣지 않는다. Application이 생긴다.
- `kustomization.yaml`을 추가하지 않는다.
