# 서비스 제거

미검증이다. 실제로 수행해 보지 않은 절차다.

## 목적과 범위

`projects/{service}/{env}/`로 배포한 서비스 환경 하나를 클러스터와 외부 자원에서 지운다. 서비스 저장소와 GHCR 이미지는 다루지 않는다.

## 사전 조건

- `KUBECONFIG=~/.kube/oke-squarek8s`로 클러스터에 접속할 수 있다.
- AWS SSM 파라미터를 지울 권한이 있다.
- 서비스 DB를 지우면 [PostgreSQL 설치 런북](postgresql-install.md)에서 만든 관리자 역할로 접속할 수 있어야 한다.

## 절차

### 공개 호스트 제거 준비

공개 호스트가 없으면 [배포 정의 삭제](#1-배포-정의-삭제)부터 수행한다.

1. [Bunny Application](../../networking/bunny/application.yaml)에서 서비스의 Pull Zone과 호스트를 확인한다. Cloudflare에서 기존 CNAME의 대상과 프록시 상태, TTL을 기록한다. 루트 도메인은 CNAME 평탄화로 반환되는 A와 AAAA의 TTL도 기록한다. 다른 서비스가 사용하는 원본 주소와 인증서는 유지한다.
2. [Bunny 검사](../../charts/bunny/tests/check.py)와 [라우트 검사](../../scripts/check-bunny-routes.py)의 입력을 확인한다. 대상 프로젝트나 호스트를 검사에 사용하면 같은 PR에서 검사 범위를 유지하도록 입력을 조정한다.

### 1. 배포 정의 삭제

`projects/applicationset.yaml`은 `preserveResourcesOnDeletion: true`다. 그래서 Application이 지워져도 Rollout, Service, ExternalSecret, HTTPRoute는 클러스터에 남아 트래픽을 계속 받는다.

`projects/{service}/{env}/` 디렉터리를 지우는 PR을 준비한다. 서비스의 마지막 환경이면 `projects/{service}/` 디렉터리 전체를 지운다. 공개 호스트가 없으면 [저장소 검사](../../AGENTS.md) 후 PR을 병합한다.

#### Bunny를 쓰는 서비스

1. 같은 PR에서 [Bunny Application](../../networking/bunny/application.yaml)의 `fileParameters`와 `zones`에서 해당 서비스만 제거한다. [Gateway](../../networking/gateway/gateway.yaml)의 9443 리스너와 `cert-manager.io/ignore-tls-listeners`에서 해당 리스너만 지운다. [원본 인증 정책](../../networking/gateway/bunny-origin-auth.yaml)과 `ExternalSecret`도 해당 서비스만 제거한다.
2. [현재 구성](../../README.md#현재-구성)에서 해당 호스트를 제거한다.
3. [저장소 검사](../../AGENTS.md)를 통과한 뒤 Cloudflare에서 대상 CNAME을 지우면 와일드카드가 대신 응답할지 확인한다. 일치하는 와일드카드가 있거나 영향을 판단할 수 없으면 DNS 변경 전에 중단한다.
4. 이 단계부터 공개 요청이 중단된다. 대상의 DNS 전용 CNAME만 지운다. MX와 TXT, 다른 호스트의 레코드는 유지한다.
5. Cloudflare에서 삭제를 확인한다. 각 권한 DNS 서버에서 대상의 CNAME, A, AAAA를 조회한다. 루트 도메인은 평탄화 때문에 삭제 전에도 CNAME이 보이지 않을 수 있다. CNAME이나 주소가 남거나 조회에 실패하면 중단하고 [롤백](#롤백)한다.
6. 기록한 TTL 중 가장 긴 시간이 지난 뒤 외부에서 대상 앱이 HTTPS로 응답하지 않고 다른 서비스는 정상인지 확인한다. 검증에 실패하면 롤백한다. 검증을 마치면 PR을 병합한다.

### 2. Application 삭제 확인

```bash
kubectl -n argocd get application {service}-{env}
```

`NotFound`가 나와야 한다.

### 3. 남은 리소스 삭제

이 단계는 `{env}`의 `{service}`를 멈춘다.

```bash
kubectl -n {env} delete rollout,service,externalsecret,httproute -l app.kubernetes.io/instance={service}
```

`projects/{service}/{env}/`에 chart 밖의 매니페스트가 있었으면 그 리소스도 직접 지운다.

공개 호스트는 443과 9443 리스너에 대상 서비스의 `HTTPRoute`가 남아 있는지 확인한다. 라우트가 남았거나 다른 서비스에 영향이 있으면 외부 자원 정리를 중단한다.

### 4. 외부 자원 정리

삭제를 시작하기 전에 [롤백](#롤백) 여부를 결정한다. 공개 호스트는 권한 DNS에 CNAME, A, AAAA가 없고 다른 서비스가 정상인지 다시 확인한다.

- Bunny의 외부 리소스는 자동으로 삭제되지 않는다. 해당 서비스의 Crossplane 리소스를 정리한 뒤 Bunny에서 호스트와 전용 Pull Zone을 제거한다. `bunny` 네임스페이스에 남은 서비스 전용 `ExternalSecret`과 SSM `/infrastructure/bunny/origin/{service}/verify`를 정리한다. 공용 원본 주소와 공급자 인증 정보는 유지한다.
- SSM `/{env}/{service}/` 아래 파라미터를 지운다.
- 제거 이슈나 PR에 서비스 DB와 전용 역할이 모두 삭제 대상으로 명시된 경우에만 DB를 먼저 지우고 역할을 지운다.

## 검증

```bash
kubectl -n {env} get rollout,service,externalsecret,httproute -l app.kubernetes.io/instance={service}
```

`No resources found`가 나와야 한다. 공개 호스트는 다음 항목을 따로 확인한다.

- Cloudflare의 개별 CNAME과 Bunny의 대상 호스트가 없는지 확인한다.
- 각 권한 DNS 서버에서 대상의 CNAME, A, AAAA가 없고 기존 MX와 TXT는 유지되는지 확인한다. 기존 서비스 경로로 외부에서 HTTPS 요청을 보내 제거한 앱이 응답하지 않는지 확인한다. 다른 서비스의 정상 응답도 확인한다.

## 롤백

[외부 자원 정리](#4-외부-자원-정리) 단계에서 지운 Pull Zone, SSM 값과 서비스 DB는 PR로 복원할 수 없다. 삭제 전에 복구 여부를 결정한다.

[배포 정의 삭제](#1-배포-정의-삭제) PR을 병합했으면 Git 변경을 되돌린다. ArgoCD가 리소스를 복원했는지 확인한다. 비공개 서비스는 기존 접속 경로를 확인한다.

공개 호스트는 [Bunny 경로](../../charts/bunny/README.md)에서 호스트 이름을 유지한 채 Pull Zone으로 직접 연결해 HTTPS 응답을 확인한다. 기록한 CNAME과 프록시 상태, TTL을 복원한다. 권한 DNS와 외부 HTTPS 응답을 확인한다.

## 관련 문서

- [서비스 배포 규칙](../../projects/AGENTS.md)
- [서비스 DB 추가 런북](postgresql-service-db.md)
